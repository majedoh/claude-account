use std::collections::{BTreeMap, BTreeSet};
use std::env;
use std::fs::{self, OpenOptions};
use std::io::{ErrorKind, Write};
use std::os::unix::fs::{symlink, OpenOptionsExt, PermissionsExt};
use std::path::{Path, PathBuf};
use std::process::Stdio;
use std::time::{SystemTime, UNIX_EPOCH};

use anyhow::{bail, Context, Result};
use clap::{Args, Parser, Subcommand};
use serde::{Deserialize, Serialize};
use serde_json::{json, Map, Value};

use crate::doctor;
use crate::paths::AppPaths;
use crate::process::{self, VerifiedAuthStatus};
use crate::rotation::{self, EffectiveCooldown, FailoverError, FailoverOptions};
use crate::state::{
    self, CooldownSpec, HandoffSpec, Profile, ProfileReservation, ProfileSchedule, StateLock,
    WeeklyResetSpec,
};
use crate::time::{
    self, format_duration_human, format_rfc3339_utc, parse_duration, parse_rfc3339_u64,
    parse_weekly_spec, TimeZone,
};
use crate::transcript::{LatestSession, UsageWindows};

pub const EXIT_ERROR: i32 = 1;
pub const EXIT_USAGE: i32 = 2;
pub const EXIT_NO_ELIGIBLE: i32 = 3;
pub const EXIT_CAS_MISMATCH: i32 = 4;
pub const EXIT_DOCTOR_ERRORS: i32 = 5;

#[derive(Debug)]
pub struct CliError {
    pub exit_code: i32,
    pub code: &'static str,
    pub message: String,
    pub command: Option<&'static str>,
    pub data: Option<Value>,
    pub already_printed: bool,
}

impl CliError {
    pub fn general(message: impl Into<String>) -> Self {
        Self {
            exit_code: EXIT_ERROR,
            code: "error",
            message: message.into(),
            command: None,
            data: None,
            already_printed: false,
        }
    }

    pub fn from_anyhow(command: &'static str, err: anyhow::Error) -> Self {
        Self {
            exit_code: EXIT_ERROR,
            code: "error",
            message: format!("{err:#}"),
            command: Some(command),
            data: None,
            already_printed: false,
        }
    }

    pub fn no_eligible(command: &'static str, message: impl Into<String>, data: Value) -> Self {
        Self {
            exit_code: EXIT_NO_ELIGIBLE,
            code: "no_eligible_profile",
            message: message.into(),
            command: Some(command),
            data: Some(data),
            already_printed: false,
        }
    }

    pub fn cas_mismatch(command: &'static str, expected: &str, actual: Option<&str>) -> Self {
        let actual_display = actual.unwrap_or("<none>");
        Self {
            exit_code: EXIT_CAS_MISMATCH,
            code: "cas_mismatch",
            message: format!(
                "active profile mismatch: expected `{expected}`, found `{actual_display}`"
            ),
            command: Some(command),
            data: Some(json!({
                "expected": expected,
                "actual": actual,
            })),
            already_printed: false,
        }
    }

    pub fn doctor_errors(message: impl Into<String>, data: Value, already_printed: bool) -> Self {
        Self {
            exit_code: EXIT_DOCTOR_ERRORS,
            code: "doctor_errors",
            message: message.into(),
            command: Some("doctor"),
            data: Some(data),
            already_printed,
        }
    }
}

type CliResult = std::result::Result<(), CliError>;

fn print_json_ok<T: Serialize>(command: &str, data: &T) -> Result<()> {
    let envelope = json!({
        "schema_version": 1,
        "ok": true,
        "command": command,
        "data": data,
    });
    println!("{}", serde_json::to_string_pretty(&envelope)?);
    Ok(())
}

#[derive(Debug, Parser)]
#[command(
    name = "claude account",
    version,
    about = "Manage isolated Claude Code accounts across Linux and macOS"
)]
pub struct AccountCli {
    /// Emit machine-readable JSON output
    #[arg(long, global = true)]
    pub json: bool,

    #[command(subcommand)]
    command: AccountCommand,
}

#[derive(Debug, Subcommand)]
enum AccountCommand {
    /// Create a profile and open Claude Code's normal login flow
    Add {
        /// Profile name, such as work or personal
        name: String,
        /// Pre-fill the email address in Claude's login flow
        #[arg(long)]
        email: Option<String>,
        /// Force SSO authentication
        #[arg(long)]
        sso: bool,
        /// Authenticate with Anthropic Console instead of a subscription
        #[arg(long)]
        console: bool,
    },
    /// Select the profile used by future Claude processes
    Use { name: String },
    /// List registered profiles
    List,
    /// Print only the active profile name
    Current,
    /// Safely unregister one exact name from legacy case-colliding state
    ResolveCaseCollision {
        /// Exact profile name to unregister
        name: String,
    },
    /// Log out and unregister a profile
    Remove {
        name: String,
        /// Also delete settings, sessions, plugins, and history
        #[arg(long, requires = "yes")]
        purge: bool,
        /// Confirm permanent deletion with --purge
        #[arg(long)]
        yes: bool,
        /// Allow removing the active profile
        #[arg(long)]
        force: bool,
    },
    /// Install the transparent `claude` and `claude-account` shims
    Install {
        /// Absolute path to the real Claude Code executable
        #[arg(long)]
        real: Option<PathBuf>,
    },
    /// Show detailed status, cooldowns, reset schedules, and local transcript usage
    Status {
        /// Skip scanning local JSONL transcripts
        #[arg(long)]
        no_transcripts: bool,
        /// Invoke `claude auth status --json` per profile (allowlisted fields only)
        #[arg(long)]
        verify_auth: bool,
    },
    /// Recommend the next best eligible profile (alias: next)
    #[command(visible_alias = "next")]
    Recommend {
        /// Exclude one or more profiles from consideration
        #[arg(long = "exclude")]
        excludes: Vec<String>,
        /// Atomically switch active profile to the recommended profile
        #[arg(long)]
        switch: bool,
        /// Compare-and-swap guard: only switch if this profile is currently active
        #[arg(long, requires = "switch")]
        if_active: Option<String>,
        /// Skip scanning local JSONL transcripts
        #[arg(long)]
        no_transcripts: bool,
    },
    /// Atomically mark a profile in cooldown and switch to the next eligible profile
    Failover {
        /// Profile to mark in cooldown (defaults to current active profile)
        #[arg(long)]
        from: Option<String>,
        /// Compare-and-swap guard: fail with exit 4 unless this profile is currently active
        #[arg(long)]
        if_active: Option<String>,
        /// Explicitly choose the replacement profile instead of auto-ranking
        #[arg(long)]
        to: Option<String>,
        /// Cooldown duration (e.g. 5h, 30m, 2d, 1h30m)
        #[arg(long = "for", conflicts_with = "until")]
        for_duration: Option<String>,
        /// Cooldown expiry timestamp in RFC 3339 format
        #[arg(long, conflicts_with = "for_duration")]
        until: Option<String>,
        /// Cooldown kind: weekly, 5h, or manual
        #[arg(long)]
        kind: Option<String>,
        /// Optional human-readable reason for the cooldown
        #[arg(long)]
        reason: Option<String>,
        /// Skip scanning local JSONL transcripts
        #[arg(long)]
        no_transcripts: bool,
    },
    /// Manage per-profile cooldown windows
    Cooldown {
        #[command(subcommand)]
        action: CooldownAction,
    },
    /// Manage per-profile reset schedules, priority, enabled state, and labels
    Schedule {
        #[command(subcommand)]
        action: ScheduleAction,
    },
    /// Manage global configuration such as default timezone
    Config {
        #[command(subcommand)]
        action: ConfigAction,
    },
    /// Manage generic workspace handoff metadata
    Handoff {
        #[command(subcommand)]
        action: HandoffAction,
    },
    /// Execute Claude pinned to a specific or auto-selected profile without mutating global active
    Exec(ExecArgs),
    /// Print profile isolation environment variables (never prints credentials)
    Env {
        /// Target profile name (defaults to active profile)
        name: Option<String>,
        /// Emit POSIX shell export/unset statements
        #[arg(long)]
        sh: bool,
    },
    /// Audit installation, PATH, permissions, symlinks, and platform health
    Doctor {
        /// Automatically repair safe local items (cli symlink, permissions, failed update markers)
        #[arg(long)]
        fix: bool,
    },
}

#[derive(Debug, Subcommand)]
enum CooldownAction {
    /// Set a cooldown window on a profile
    Set {
        name: String,
        /// Cooldown duration (e.g. 5h, 30m, 2d, 1h30m)
        #[arg(long = "for", conflicts_with = "until", required_unless_present = "until")]
        for_duration: Option<String>,
        /// Cooldown expiry timestamp in RFC 3339 format
        #[arg(long, conflicts_with = "for_duration", required_unless_present = "for_duration")]
        until: Option<String>,
        /// Cooldown kind: weekly, 5h, or manual
        #[arg(long)]
        kind: Option<String>,
        /// Optional human-readable reason
        #[arg(long)]
        reason: Option<String>,
    },
    /// Clear a manual cooldown on a profile
    Clear { name: String },
    /// List active cooldowns across profiles
    List {
        /// Skip scanning local JSONL transcripts
        #[arg(long)]
        no_transcripts: bool,
    },
}

#[derive(Debug, Subcommand)]
enum ScheduleAction {
    /// Configure weekly reset schedule, priority, enabled state, or label for a profile
    Set {
        name: String,
        /// Weekly reset day and time, e.g. "sunday 13:00"
        #[arg(long, conflicts_with = "clear_weekly")]
        weekly: Option<String>,
        /// Clear the weekly reset schedule while keeping other fields
        #[arg(long)]
        clear_weekly: bool,
        /// Timezone for the weekly reset (IANA name or ±HH:MM offset)
        #[arg(long, allow_hyphen_values = true)]
        tz: Option<String>,
        /// Whether this profile is subject to a rolling 5-hour window
        #[arg(long)]
        has_5h_window: Option<bool>,
        /// Scheduling priority (lower values are preferred first, default 0)
        #[arg(long, allow_hyphen_values = true)]
        priority: Option<i32>,
        /// Whether this profile is eligible for recommendations and failover
        #[arg(long)]
        enabled: Option<bool>,
        /// Optional display label for this profile
        #[arg(long, conflicts_with = "clear_label")]
        label: Option<String>,
        /// Clear the profile display label
        #[arg(long)]
        clear_label: bool,
    },
    /// Clear all schedule settings for a profile
    Clear { name: String },
}

#[derive(Debug, Subcommand)]
enum ConfigAction {
    /// Update global configuration settings
    Set {
        /// Default timezone (IANA name such as UTC or America/Los_Angeles, or ±HH:MM offset)
        #[arg(long, allow_hyphen_values = true)]
        timezone: String,
    },
    /// Show global configuration settings
    Show,
}

#[derive(Debug, Subcommand)]
enum HandoffAction {
    /// Create or update a named handoff specification
    Set {
        id: String,
        /// Absolute working directory path
        #[arg(long)]
        cwd: PathBuf,
        /// Optional absolute path to a handoff state file
        #[arg(long)]
        state_file: Option<PathBuf>,
        /// Optional absolute path to a resume prompt file
        #[arg(long)]
        resume_prompt: Option<PathBuf>,
        /// Optional extra launch arguments (may be repeated)
        #[arg(long = "launch-arg", allow_hyphen_values = true)]
        launch_args: Vec<String>,
    },
    /// List configured handoffs
    List,
    /// Show a single handoff specification
    Show { id: String },
    /// Remove a handoff specification
    Remove { id: String },
}

#[derive(Debug, Args)]
struct ExecArgs {
    /// Profile to run with (does not mutate global active profile)
    #[arg(long, conflicts_with = "auto")]
    profile: Option<String>,
    /// Auto-select the best eligible profile without mutating global active profile
    #[arg(long, conflicts_with = "profile")]
    auto: bool,
    /// Working directory for the spawned Claude process
    #[arg(long)]
    cwd: Option<PathBuf>,
    /// Resume a specific session ID
    #[arg(long, conflicts_with = "continue_session")]
    resume: Option<String>,
    /// Continue the most recent session
    #[arg(long = "continue", conflicts_with = "resume")]
    continue_session: bool,
    /// Print the resolved execution plan without spawning Claude
    #[arg(long)]
    dry_run: bool,
    /// Skip scanning local JSONL transcripts when using --auto
    #[arg(long)]
    no_transcripts: bool,
    /// Trailing arguments forwarded to Claude Code
    #[arg(last = true)]
    claude_args: Vec<String>,
}

impl AccountCli {
    pub fn run(self, paths: &AppPaths) -> CliResult {
        let json_mode = self.json;
        match self.command {
            AccountCommand::Add {
                name,
                email,
                sso,
                console,
            } => add(paths, &name, email.as_deref(), sso, console, json_mode)
                .map_err(|e| CliError::from_anyhow("add", e)),
            AccountCommand::Use { name } => use_profile(paths, &name, json_mode)
                .map_err(|e| CliError::from_anyhow("use", e)),
            AccountCommand::List => {
                list(paths, json_mode).map_err(|e| CliError::from_anyhow("list", e))
            }
            AccountCommand::Current => {
                current(paths, json_mode).map_err(|e| CliError::from_anyhow("current", e))
            }
            AccountCommand::ResolveCaseCollision { name } => {
                resolve_case_collision(paths, &name, json_mode)
                    .map_err(|e| CliError::from_anyhow("resolve-case-collision", e))
            }
            AccountCommand::Remove {
                name,
                purge,
                yes: _,
                force,
            } => remove(paths, &name, purge, force, json_mode)
                .map_err(|e| CliError::from_anyhow("remove", e)),
            AccountCommand::Install { real } => install(paths, real.as_deref(), json_mode)
                .map_err(|e| CliError::from_anyhow("install", e)),
            AccountCommand::Status {
                no_transcripts,
                verify_auth,
            } => status(paths, !no_transcripts, verify_auth, json_mode)
                .map_err(|e| CliError::from_anyhow("status", e)),
            AccountCommand::Recommend {
                excludes,
                switch,
                if_active,
                no_transcripts,
            } => recommend(
                paths,
                &excludes,
                switch,
                if_active.as_deref(),
                !no_transcripts,
                json_mode,
            ),
            AccountCommand::Failover {
                from,
                if_active,
                to,
                for_duration,
                until,
                kind,
                reason,
                no_transcripts,
            } => failover(
                paths,
                from.as_deref(),
                if_active.as_deref(),
                to.as_deref(),
                for_duration.as_deref(),
                until.as_deref(),
                kind.as_deref(),
                reason.as_deref(),
                !no_transcripts,
                json_mode,
            ),
            AccountCommand::Cooldown { action } => cooldown_cmd(paths, action, json_mode)
                .map_err(|e| CliError::from_anyhow("cooldown", e)),
            AccountCommand::Schedule { action } => schedule_cmd(paths, action, json_mode)
                .map_err(|e| CliError::from_anyhow("schedule", e)),
            AccountCommand::Config { action } => config_cmd(paths, action, json_mode)
                .map_err(|e| CliError::from_anyhow("config", e)),
            AccountCommand::Handoff { action } => handoff_cmd(paths, action, json_mode)
                .map_err(|e| CliError::from_anyhow("handoff", e)),
            AccountCommand::Exec(args) => exec_cmd(paths, args, json_mode),
            AccountCommand::Env { name, sh } => {
                env_cmd(paths, name.as_deref(), sh, json_mode)
                    .map_err(|e| CliError::from_anyhow("env", e))
            }
            AccountCommand::Doctor { fix } => doctor_cmd(paths, fix, json_mode),
        }
    }
}

fn add(
    paths: &AppPaths,
    name: &str,
    email: Option<&str>,
    sso: bool,
    console: bool,
    json_mode: bool,
) -> Result<()> {
    validate_profile_name(name)?;
    let _profile_reservation = ProfileReservation::acquire(paths, name)?;
    let current_executable = env::current_exe().context("failed to locate this executable")?;
    let initial_real_claude = {
        let _state_lock = StateLock::acquire(paths)?;
        let state = state::load(paths)?;
        if state.profiles.contains_key(name) {
            bail!("profile `{name}` already exists");
        }
        validate_new_profile_name(&state, name)?;
        state.real_claude.clone()
    };

    let real_claude =
        process::resolve_real_claude(initial_real_claude.as_deref(), &current_executable, paths)?;
    process::validate_platform_support(&real_claude)?;
    state::ensure_private_dir(&paths.profiles_dir)?;
    let profile_dir = paths.profile_dir(name);
    state::ensure_private_dir(&profile_dir)?;

    if !json_mode {
        println!("Logging in profile `{name}` using Claude Code...");
    }
    let mut login = process::managed_command(&real_claude, &profile_dir);
    login.args(["auth", "login"]);
    if let Some(email) = email {
        login.args(["--email", email]);
    }
    if sso {
        login.arg("--sso");
    }
    if console {
        login.arg("--console");
    }
    let login_status = login.status().context("failed to start Claude login")?;
    if !login_status.success() {
        bail!(
            "Claude login failed for `{name}`; the profile directory was preserved so you can retry"
        );
    }

    let verification = process::managed_command(&real_claude, &profile_dir)
        .args(["auth", "status", "--json"])
        .stdout(Stdio::piped())
        .stderr(Stdio::inherit())
        .output()
        .context("failed to verify Claude login")?;
    if !verification.status.success() {
        bail!("Claude did not report a valid login for profile `{name}`");
    }
    let auth_status: AuthStatus = serde_json::from_slice(&verification.stdout)
        .context("Claude returned an invalid response from `auth status --json`")?;
    if !auth_status.logged_in {
        bail!("Claude did not report a valid login for profile `{name}`");
    }

    complete_claude_onboarding(&profile_dir)?;

    let first_profile;
    {
        let _state_lock = StateLock::acquire(paths)?;
        let mut state = state::load(paths)?;
        if state.profiles.contains_key(name) {
            bail!("profile `{name}` was added by another process");
        }
        validate_new_profile_name(&state, name)?;

        first_profile = state.profiles.is_empty();
        if state.real_claude == initial_real_claude {
            state.real_claude = Some(real_claude);
        }
        let mut profile = Profile::new(profile_dir.clone());
        if first_profile {
            profile.last_used_at = Some(time::now_epoch());
            state.active = Some(name.to_owned());
        }
        state.profiles.insert(name.to_owned(), profile);
        state::save(paths, &state)?;
    }

    if json_mode {
        print_json_ok(
            "add",
            &json!({
                "name": name,
                "active": first_profile,
                "config_dir": profile_dir,
            }),
        )?;
    } else if first_profile {
        println!("Added `{name}` and made it active.");
    } else {
        println!("Added `{name}`. Activate it with `claude account use {name}`.");
    }
    Ok(())
}

#[derive(Debug, Deserialize)]
struct AuthStatus {
    #[serde(rename = "loggedIn")]
    logged_in: bool,
}

fn complete_claude_onboarding(profile_dir: &Path) -> Result<()> {
    let config_path = profile_dir.join(".claude.json");
    let mut config = match fs::read(&config_path) {
        Ok(contents) => serde_json::from_slice::<Value>(&contents)
            .with_context(|| format!("failed to parse {}", config_path.display()))?,
        Err(error) if error.kind() == ErrorKind::NotFound => Value::Object(Map::new()),
        Err(error) => {
            return Err(error).with_context(|| format!("failed to read {}", config_path.display()));
        }
    };
    let config = config
        .as_object_mut()
        .with_context(|| format!("{} must contain a JSON object", config_path.display()))?;
    config.insert("hasCompletedOnboarding".to_owned(), Value::Bool(true));

    let nonce = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .unwrap_or_default()
        .as_nanos();
    let temporary = profile_dir.join(format!(".claude.json.tmp.{}.{}", std::process::id(), nonce));
    let result = (|| -> Result<()> {
        let mut file = OpenOptions::new()
            .create_new(true)
            .write(true)
            .mode(0o600)
            .open(&temporary)
            .with_context(|| format!("failed to create {}", temporary.display()))?;
        serde_json::to_writer_pretty(&mut file, &config)
            .context("failed to serialize Claude onboarding state")?;
        file.write_all(b"\n")
            .context("failed to finish Claude onboarding state")?;
        file.sync_all()
            .context("failed to sync Claude onboarding state")?;
        fs::rename(&temporary, &config_path)
            .with_context(|| format!("failed to update {}", config_path.display()))?;
        fs::set_permissions(&config_path, fs::Permissions::from_mode(0o600))
            .with_context(|| format!("failed to protect {}", config_path.display()))?;
        Ok(())
    })();

    if result.is_err() {
        let _ = fs::remove_file(&temporary);
    }
    result
}

fn use_profile(paths: &AppPaths, name: &str, json_mode: bool) -> Result<()> {
    validate_profile_name(name)?;
    let _profile_reservation = ProfileReservation::acquire(paths, name)?;
    let _lock = StateLock::acquire(paths)?;
    let mut state = state::load(paths)?;
    let Some(profile) = state.profiles.get_mut(name) else {
        bail!("profile `{name}` does not exist");
    };
    let now = time::now_epoch();
    profile.last_used_at = Some(now);
    let config_dir = profile.config_dir.clone();
    state.active = Some(name.to_owned());
    state::save(paths, &state)?;
    if json_mode {
        print_json_ok(
            "use",
            &json!({
                "active": name,
                "config_dir": config_dir,
                "last_used_at": now,
            }),
        )?;
    } else {
        println!("Now using `{name}` for new Claude processes.");
    }
    Ok(())
}

fn list(paths: &AppPaths, json_mode: bool) -> Result<()> {
    let state = state::load(paths)?;
    if json_mode {
        let profiles: Vec<Value> = state
            .profiles
            .iter()
            .map(|(name, p)| {
                json!({
                    "name": name,
                    "active": state.active.as_deref() == Some(name.as_str()),
                    "enabled": p.enabled,
                    "priority": p.priority,
                    "label": p.label,
                    "config_dir": p.config_dir,
                })
            })
            .collect();
        print_json_ok(
            "list",
            &json!({
                "active": state.active,
                "profiles": profiles,
            }),
        )?;
        return Ok(());
    }

    if state.profiles.is_empty() {
        println!("No profiles. Add one with `claude account add NAME`.");
        return Ok(());
    }
    for name in state.profiles.keys() {
        let marker = if state.active.as_deref() == Some(name) {
            "*"
        } else {
            " "
        };
        println!("{marker} {name}");
    }
    Ok(())
}

fn current(paths: &AppPaths, json_mode: bool) -> Result<()> {
    let state = state::load(paths)?;
    match state.active {
        Some(name) => {
            if json_mode {
                let config_dir = state.profiles.get(&name).map(|p| &p.config_dir);
                print_json_ok(
                    "current",
                    &json!({
                        "active": name,
                        "config_dir": config_dir,
                    }),
                )?;
            } else {
                println!("{name}");
            }
            Ok(())
        }
        None => bail!("no active profile"),
    }
}

fn resolve_case_collision(paths: &AppPaths, name: &str, json_mode: bool) -> Result<()> {
    validate_profile_name(name)?;
    let _profile_reservation = ProfileReservation::acquire(paths, name)?;
    let _lock = StateLock::acquire(paths)?;
    let mut state = state::load_for_case_collision_resolution(paths)?;
    let profile = state
        .profiles
        .get(name)
        .cloned()
        .with_context(|| format!("profile `{name}` does not exist"))?;
    state
        .case_colliding_profile_name(name)
        .with_context(|| format!("profile `{name}` does not have a case-colliding sibling"))?;

    state.profiles.remove(name);
    let removed_was_active = state.active.as_deref() == Some(name);
    if removed_was_active {
        state.active = None;
    }
    let remaining_case_variants: Vec<String> = state
        .profiles
        .keys()
        .filter(|existing| existing.eq_ignore_ascii_case(name))
        .cloned()
        .collect();
    state::save(paths, &state)?;

    if json_mode {
        print_json_ok(
            "resolve-case-collision",
            &json!({
                "unregistered": name,
                "config_dir": profile.config_dir,
                "removed_was_active": removed_was_active,
                "remaining_variants": remaining_case_variants,
                "active": state.active,
            }),
        )?;
        return Ok(());
    }

    println!("Unregistered exact profile name `{name}` from account state.");
    println!(
        "Local data and credentials were preserved; Claude logout was not run and {} was not deleted.",
        profile.config_dir.display()
    );
    if let [survivor] = remaining_case_variants.as_slice() {
        println!("`{survivor}` remains registered.");
        if removed_was_active {
            println!(
                "Finish recovery with `claude account use {survivor}` if it should be active."
            );
        } else if state.active.as_deref() == Some(survivor.as_str()) {
            println!("`{survivor}` remains active; normal commands can resume.");
        } else {
            println!(
                "Normal commands can resume. Run `claude account use {survivor}` to activate the surviving profile."
            );
        }
    } else {
        let next = &remaining_case_variants[0];
        println!(
            "Case-colliding profiles still remain. Run `claude account resolve-case-collision {next}` again, leaving exactly one spelling registered."
        );
    }
    Ok(())
}

fn remove(paths: &AppPaths, name: &str, purge: bool, force: bool, json_mode: bool) -> Result<()> {
    remove_with_purge(paths, name, purge, force, json_mode, |path| {
        fs::remove_dir_all(path).with_context(|| format!("failed to purge {}", path.display()))
    })
}

fn remove_with_purge(
    paths: &AppPaths,
    name: &str,
    purge: bool,
    force: bool,
    json_mode: bool,
    purge_directory: impl FnOnce(&Path) -> Result<()>,
) -> Result<()> {
    validate_profile_name(name)?;
    let _profile_reservation = ProfileReservation::acquire(paths, name)?;
    let (profile, real_claude) = {
        let _lock = StateLock::acquire(paths)?;
        let state = state::load(paths)?;
        let profile = state
            .profiles
            .get(name)
            .cloned()
            .with_context(|| format!("profile `{name}` does not exist"))?;
        let real_claude = state
            .real_claude
            .clone()
            .context("real Claude executable is not configured")?;
        let is_active = state.active.as_deref() == Some(name);
        if is_active && !force {
            bail!(
                "`{name}` is active; switch profiles first, or pass --force to leave no active profile"
            );
        }
        (profile, real_claude)
    };

    process::validate_platform_support(&real_claude)?;
    if !json_mode {
        println!("Logging out profile `{name}`...");
    }
    let logout_status = process::managed_command(&real_claude, &profile.config_dir)
        .args(["auth", "logout"])
        .status()
        .context("failed to start Claude logout")?;
    if !logout_status.success() {
        bail!("Claude logout failed; profile `{name}` was not removed");
    }

    {
        let _lock = StateLock::acquire(paths)?;
        let mut state = state::load(paths)?;
        state.profiles.remove(name);
        if state.active.as_deref() == Some(name) {
            state.active = None;
        }
        state::save(paths, &state)?;
    }

    if purge {
        let expected = paths.profile_dir(name);
        if profile.config_dir != expected {
            bail!(
                "refusing to purge unexpected directory {}; expected {}",
                profile.config_dir.display(),
                expected.display()
            );
        }
        let metadata = fs::symlink_metadata(&expected)
            .with_context(|| format!("failed to inspect {}", expected.display()))?;
        if metadata.file_type().is_symlink() || !metadata.is_dir() {
            bail!("refusing to purge a symlink or non-directory");
        }
        purge_directory(&expected)?;
    }

    if json_mode {
        print_json_ok(
            "remove",
            &json!({
                "removed": name,
                "purged": purge,
                "config_dir": profile.config_dir,
            }),
        )?;
    } else if purge {
        println!("Removed `{name}` and permanently deleted its local data.");
    } else {
        println!(
            "Removed `{name}`. Its non-credential data remains at {}.",
            profile.config_dir.display()
        );
    }
    Ok(())
}

fn install(paths: &AppPaths, explicit_real: Option<&Path>, json_mode: bool) -> Result<()> {
    let current_executable = env::current_exe().context("failed to locate this executable")?;
    let configured = {
        let _lock = StateLock::acquire(paths)?;
        state::load(paths)?.real_claude
    };
    let real_claude = match explicit_real {
        Some(path) => {
            if !path.is_absolute() {
                bail!("--real must be an absolute path");
            }
            process::validate_executable(path)?;
            path.to_path_buf()
        }
        None => process::resolve_real_claude(configured.as_deref(), &current_executable, paths)?,
    };
    process::validate_platform_support(&real_claude)?;

    state::ensure_private_dir(&paths.data_dir)?;
    state::ensure_private_dir(&paths.profiles_dir)?;
    state::ensure_private_dir(&paths.shim_dir)?;
    let libexec_dir = paths
        .installed_executable
        .parent()
        .context("invalid installation path")?;
    state::ensure_private_dir(libexec_dir)?;

    let same_executable = fs::canonicalize(&current_executable).ok()
        == fs::canonicalize(&paths.installed_executable).ok();
    if !same_executable {
        let temporary = paths
            .installed_executable
            .with_extension(format!("tmp.{}", std::process::id()));
        let _ = fs::remove_file(&temporary);
        let mut destination = OpenOptions::new()
            .create_new(true)
            .write(true)
            .mode(0o755)
            .open(&temporary)
            .with_context(|| format!("failed to create {}", temporary.display()))?;
        let mut source = fs::File::open(&current_executable)
            .with_context(|| format!("failed to open {}", current_executable.display()))?;
        std::io::copy(&mut source, &mut destination).context("failed to install executable")?;
        destination
            .sync_all()
            .context("failed to sync executable")?;
        fs::set_permissions(&temporary, fs::Permissions::from_mode(0o755))?;
        fs::rename(&temporary, &paths.installed_executable)
            .context("failed to activate installed executable")?;
    }

    install_managed_symlink(&paths.shim, &paths.installed_executable, "Claude shim")?;
    install_managed_symlink(
        &paths.cli_shim,
        &paths.installed_executable,
        "claude-account shim",
    )?;

    {
        let _lock = StateLock::acquire(paths)?;
        let mut state = state::load(paths)?;
        state.real_claude = Some(real_claude.clone());
        state::save(paths, &state)?;
    }

    if json_mode {
        print_json_ok(
            "install",
            &json!({
                "real_claude": real_claude,
                "installed_executable": paths.installed_executable,
                "shim": paths.shim,
                "cli_shim": paths.cli_shim,
                "shim_dir": paths.shim_dir,
            }),
        )?;
        return Ok(());
    }

    println!("Installed claude-account.");
    println!("Real Claude: {}", real_claude.display());
    println!("Shim: {}", paths.shim.display());
    println!("CLI shim: {}", paths.cli_shim.display());
    println!();
    println!(
        "Add this line to your shell startup file (for example, ~/.zshrc or ~/.bashrc), then open a new terminal:"
    );
    println!("export PATH=\"{}:$PATH\"", paths.shim_dir.display());
    Ok(())
}

fn install_managed_symlink(link_path: &Path, target: &Path, label: &str) -> Result<()> {
    if let Ok(metadata) = fs::symlink_metadata(link_path) {
        let points_to_us = metadata.file_type().is_symlink()
            && fs::canonicalize(link_path).ok() == fs::canonicalize(target).ok();
        if !points_to_us {
            bail!(
                "refusing to replace existing non-managed path {}",
                link_path.display()
            );
        }
    }

    let temporary = link_path.with_extension(format!("tmp.{}", std::process::id()));
    let _ = fs::remove_file(&temporary);
    symlink(target, &temporary).with_context(|| format!("failed to create {label}"))?;
    fs::rename(&temporary, link_path).with_context(|| format!("failed to activate {label}"))?;
    Ok(())
}

#[derive(Debug, Serialize)]
struct StatusProfileEntry {
    name: String,
    active: bool,
    enabled: bool,
    status: String,
    ready: bool,
    priority: i32,
    #[serde(skip_serializing_if = "Option::is_none")]
    label: Option<String>,
    config_dir: PathBuf,
    created_at: u64,
    #[serde(skip_serializing_if = "Option::is_none")]
    last_used_at: Option<u64>,
    has_5h_window: bool,
    #[serde(skip_serializing_if = "Option::is_none")]
    schedule: Option<ProfileSchedule>,
    #[serde(skip_serializing_if = "Option::is_none")]
    cooldown: Option<CooldownSpec>,
    #[serde(skip_serializing_if = "Option::is_none")]
    effective_cooldown: Option<EffectiveCooldown>,
    #[serde(skip_serializing_if = "Option::is_none")]
    next_weekly_reset: Option<u64>,
    #[serde(skip_serializing_if = "Option::is_none")]
    next_weekly_reset_rfc3339: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    usage: Option<UsageWindows>,
    #[serde(skip_serializing_if = "Option::is_none")]
    latest_session: Option<LatestSession>,
    #[serde(skip_serializing_if = "Option::is_none")]
    auth: Option<VerifiedAuthStatus>,
}

fn status(
    paths: &AppPaths,
    scan_transcripts: bool,
    verify_auth: bool,
    json_mode: bool,
) -> Result<()> {
    let state = state::load(paths)?;
    let now = time::now_epoch();
    let transcripts = rotation::collect_transcripts(&state, scan_transcripts, now);
    let rec = rotation::recommend_from_state(&state, &transcripts, &BTreeSet::new(), now);

    let real_claude_for_auth = if verify_auth {
        let rc = state
            .real_claude
            .as_deref()
            .context("real Claude executable is not configured; cannot run --verify-auth")?;
        process::validate_executable(rc)?;
        process::validate_platform_support(rc)?;
        Some(rc.to_path_buf())
    } else {
        None
    };

    let mut profiles_out = Vec::with_capacity(state.profiles.len());
    for (name, profile) in &state.profiles {
        let summary = transcripts.get(name);
        let eff_cd = rotation::compute_effective_cooldown(profile, summary, now);
        let next_reset =
            rotation::next_weekly_reset_for_profile(profile, state.timezone.as_deref(), now);
        let readiness = if !profile.enabled {
            "disabled"
        } else if eff_cd.is_some() {
            "cooled_down"
        } else {
            "ready"
        };

        let auth = if let Some(rc) = &real_claude_for_auth {
            match process::query_auth_status_allowlisted(rc, &profile.config_dir) {
                Ok(v) => Some(v),
                Err(_) => Some(VerifiedAuthStatus {
                    logged_in: false,
                    auth_method: None,
                    plan_tier: None,
                    login_expires_at: None,
                }),
            }
        } else {
            None
        };

        profiles_out.push(StatusProfileEntry {
            name: name.clone(),
            active: state.active.as_deref() == Some(name.as_str()),
            enabled: profile.enabled,
            status: readiness.to_owned(),
            ready: readiness == "ready",
            priority: profile.priority,
            label: profile.label.clone(),
            config_dir: profile.config_dir.clone(),
            created_at: profile.created_at,
            last_used_at: profile.last_used_at,
            has_5h_window: profile.schedule.as_ref().is_some_and(|s| s.has_5h_window),
            schedule: profile.schedule.clone(),
            cooldown: profile.cooldown.clone(),
            effective_cooldown: eff_cd,
            next_weekly_reset: next_reset,
            next_weekly_reset_rfc3339: next_reset.map(format_rfc3339_utc),
            usage: summary.map(|s| s.usage.clone()),
            latest_session: summary.and_then(|s| s.latest_session.clone()),
            auth,
        });
    }

    if json_mode {
        print_json_ok(
            "status",
            &json!({
                "now": now,
                "now_rfc3339": format_rfc3339_utc(now),
                "timezone": state.timezone.as_deref().unwrap_or("UTC"),
                "active": state.active,
                "recommended": rec.recommended,
                "next_available_at": rec.next_available_at,
                "next_available_at_rfc3339": rec.next_available_at_rfc3339,
                "next_available_profile": rec.next_available_profile,
                "profiles": profiles_out,
            }),
        )?;
        return Ok(());
    }

    if profiles_out.is_empty() {
        println!("No profiles. Add one with `claude account add NAME`.");
        return Ok(());
    }
    for entry in &profiles_out {
        let marker = if entry.active { "*" } else { " " };
        let state_label = match (&entry.effective_cooldown, entry.enabled) {
            (_, false) => "disabled".to_owned(),
            (Some(cd), true) => format!(
                "cooldown ({}, resets in {})",
                cd.source,
                format_duration_human(cd.remaining_secs)
            ),
            (None, true) => "ready".to_owned(),
        };
        let label_suffix = entry
            .label
            .as_deref()
            .map(|l| format!(" [{l}]"))
            .unwrap_or_default();
        println!(
            "{marker} {}{label_suffix}  status={state_label}  priority={}",
            entry.name, entry.priority
        );
    }
    if let Some(rec_name) = &rec.recommended {
        println!("Recommended: {rec_name}");
    } else if let Some(ts) = rec.next_available_at {
        println!(
            "No eligible profile. Next available: {} at {}",
            rec.next_available_profile.as_deref().unwrap_or("unknown"),
            format_rfc3339_utc(ts)
        );
    }
    Ok(())
}

fn recommend(
    paths: &AppPaths,
    excludes: &[String],
    switch: bool,
    if_active: Option<&str>,
    scan_transcripts: bool,
    json_mode: bool,
) -> CliResult {
    for name in excludes {
        validate_profile_name(name).map_err(|e| CliError::from_anyhow("recommend", e))?;
    }
    if let Some(expected) = if_active {
        validate_profile_name(expected).map_err(|e| CliError::from_anyhow("recommend", e))?;
    }
    let excluded: BTreeSet<String> = excludes.iter().cloned().collect();
    let now = time::now_epoch();

    let mut result = if switch {
        let _lock =
            StateLock::acquire(paths).map_err(|e| CliError::from_anyhow("recommend", e))?;
        let mut state = state::load(paths).map_err(|e| CliError::from_anyhow("recommend", e))?;
        if let Some(expected) = if_active {
            if state.active.as_deref() != Some(expected) {
                return Err(CliError::cas_mismatch(
                    "recommend",
                    expected,
                    state.active.as_deref(),
                ));
            }
        }
        let transcripts = rotation::collect_transcripts(&state, scan_transcripts, now);
        let mut rec = rotation::recommend_from_state(&state, &transcripts, &excluded, now);
        if let Some(ref chosen) = rec.recommended {
            state.active = Some(chosen.clone());
            if let Some(profile) = state.profiles.get_mut(chosen) {
                profile.last_used_at = Some(now);
            }
            state::save(paths, &state).map_err(|e| CliError::from_anyhow("recommend", e))?;
            rec.active = Some(chosen.clone());
            rec.switched = true;
        }
        rec
    } else {
        let state = state::load(paths).map_err(|e| CliError::from_anyhow("recommend", e))?;
        let transcripts = rotation::collect_transcripts(&state, scan_transcripts, now);
        rotation::recommend_from_state(&state, &transcripts, &excluded, now)
    };

    if result.recommended.is_none() {
        let msg = match (&result.next_available_profile, result.next_available_at) {
            (Some(profile), Some(ts)) => format!(
                "no eligible profile available; next available is `{profile}` at {}",
                format_rfc3339_utc(ts)
            ),
            _ => "no eligible profile available".to_owned(),
        };
        let data = serde_json::to_value(&result).unwrap_or(Value::Null);
        return Err(CliError::no_eligible("recommend", msg, data));
    }

    if json_mode {
        print_json_ok("recommend", &result).map_err(|e| CliError::from_anyhow("recommend", e))?;
    } else {
        let chosen = result.recommended.take().unwrap_or_default();
        if result.switched {
            println!("Switched to `{chosen}`.");
        } else {
            println!("{chosen}");
        }
    }
    Ok(())
}

#[allow(clippy::too_many_arguments)]
fn failover(
    paths: &AppPaths,
    from: Option<&str>,
    if_active: Option<&str>,
    to: Option<&str>,
    for_duration: Option<&str>,
    until: Option<&str>,
    kind: Option<&str>,
    reason: Option<&str>,
    scan_transcripts: bool,
    json_mode: bool,
) -> CliResult {
    if let Some(name) = from {
        validate_profile_name(name).map_err(|e| CliError::from_anyhow("failover", e))?;
    }
    if let Some(name) = if_active {
        validate_profile_name(name).map_err(|e| CliError::from_anyhow("failover", e))?;
    }
    if let Some(name) = to {
        validate_profile_name(name).map_err(|e| CliError::from_anyhow("failover", e))?;
    }
    if let Some(k) = kind {
        validate_cooldown_kind(k).map_err(|e| CliError::from_anyhow("failover", e))?;
    }

    let duration_secs = match for_duration {
        Some(d) => Some(parse_duration(d).map_err(|e| CliError::from_anyhow("failover", e))?),
        None => None,
    };
    let until_epoch = match until {
        Some(u) => Some(parse_rfc3339_u64(u).map_err(|e| CliError::from_anyhow("failover", e))?),
        None => None,
    };

    let options = FailoverOptions {
        from,
        if_active,
        to,
        duration_secs,
        until_epoch,
        kind,
        reason,
        scan_transcripts,
        now_epoch: time::now_epoch(),
    };

    let outcome = match rotation::execute_failover(paths, &options) {
        Ok(res) => res,
        Err(FailoverError::CasMismatch { expected, actual }) => {
            return Err(CliError::cas_mismatch(
                "failover",
                &expected,
                actual.as_deref(),
            ));
        }
        Err(FailoverError::Other(err)) => return Err(CliError::from_anyhow("failover", err)),
    };

    if outcome.to.is_none() {
        let msg = match (&outcome.next_available_profile, outcome.next_available_at) {
            (Some(profile), Some(ts)) => format!(
                "recorded cooldown for `{}` until {}, but no replacement profile is eligible; next available is `{profile}` at {}",
                outcome.from,
                outcome.cooldown_until_rfc3339,
                format_rfc3339_utc(ts)
            ),
            _ => format!(
                "recorded cooldown for `{}` until {}, but no replacement profile is eligible",
                outcome.from, outcome.cooldown_until_rfc3339
            ),
        };
        let data = serde_json::to_value(&outcome).unwrap_or(Value::Null);
        return Err(CliError::no_eligible("failover", msg, data));
    }

    if json_mode {
        print_json_ok("failover", &outcome).map_err(|e| CliError::from_anyhow("failover", e))?;
    } else {
        println!(
            "Failed over from `{}` (cooldown until {}) to `{}`.",
            outcome.from,
            outcome.cooldown_until_rfc3339,
            outcome.to.as_deref().unwrap_or("")
        );
    }
    Ok(())
}

fn cooldown_cmd(paths: &AppPaths, action: CooldownAction, json_mode: bool) -> Result<()> {
    match action {
        CooldownAction::Set {
            name,
            for_duration,
            until,
            kind,
            reason,
        } => {
            validate_profile_name(&name)?;
            if let Some(k) = kind.as_deref() {
                validate_cooldown_kind(k)?;
            }
            let now = time::now_epoch();
            let until_epoch = if let Some(dur) = for_duration {
                now.checked_add(parse_duration(&dur)?)
                    .context("cooldown timestamp overflow")?
            } else if let Some(ts) = until {
                let parsed = parse_rfc3339_u64(&ts)?;
                if parsed <= now {
                    bail!("--until timestamp must be in the future");
                }
                parsed
            } else {
                bail!("pass either --for <DURATION> or --until <RFC3339>");
            };

            let spec = CooldownSpec {
                until: until_epoch,
                kind: Some(kind.unwrap_or_else(|| "manual".to_owned())),
                reason,
                set_at: Some(now),
            };

            {
                let _lock = StateLock::acquire(paths)?;
                let mut state = state::load(paths)?;
                let profile = state
                    .profiles
                    .get_mut(&name)
                    .with_context(|| format!("profile `{name}` does not exist"))?;
                profile.cooldown = Some(spec.clone());
                state::save(paths, &state)?;
            }

            if json_mode {
                print_json_ok(
                    "cooldown.set",
                    &json!({
                        "profile": name,
                        "cooldown": spec,
                        "until_rfc3339": format_rfc3339_utc(until_epoch),
                        "remaining_secs": until_epoch.saturating_sub(now),
                    }),
                )?;
            } else {
                println!(
                    "Set cooldown on `{name}` until {} ({}).",
                    format_rfc3339_utc(until_epoch),
                    format_duration_human(until_epoch.saturating_sub(now))
                );
            }
            Ok(())
        }
        CooldownAction::Clear { name } => {
            validate_profile_name(&name)?;
            let cleared;
            {
                let _lock = StateLock::acquire(paths)?;
                let mut state = state::load(paths)?;
                let profile = state
                    .profiles
                    .get_mut(&name)
                    .with_context(|| format!("profile `{name}` does not exist"))?;
                cleared = profile.cooldown.take().is_some();
                state::save(paths, &state)?;
            }
            if json_mode {
                print_json_ok(
                    "cooldown.clear",
                    &json!({
                        "profile": name,
                        "cleared": cleared,
                    }),
                )?;
            } else if cleared {
                println!("Cleared cooldown on `{name}`.");
            } else {
                println!("No manual cooldown was set on `{name}`.");
            }
            Ok(())
        }
        CooldownAction::List { no_transcripts } => {
            let state = state::load(paths)?;
            let now = time::now_epoch();
            let transcripts = rotation::collect_transcripts(&state, !no_transcripts, now);
            let mut entries = Vec::new();
            for (name, profile) in &state.profiles {
                if let Some(cd) =
                    rotation::compute_effective_cooldown(profile, transcripts.get(name), now)
                {
                    entries.push(json!({
                        "profile": name,
                        "until": cd.until,
                        "until_rfc3339": cd.until_rfc3339,
                        "source": cd.source,
                        "kind": cd.kind,
                        "reason": cd.reason,
                        "remaining_secs": cd.remaining_secs,
                    }));
                }
            }
            if json_mode {
                print_json_ok(
                    "cooldown.list",
                    &json!({
                        "now": now,
                        "cooldowns": entries,
                    }),
                )?;
            } else if entries.is_empty() {
                println!("No active cooldowns.");
            } else {
                for item in &entries {
                    println!(
                        "{}  until={}  source={}  remaining={}",
                        item["profile"].as_str().unwrap_or(""),
                        item["until_rfc3339"].as_str().unwrap_or(""),
                        item["source"].as_str().unwrap_or(""),
                        format_duration_human(item["remaining_secs"].as_u64().unwrap_or(0)),
                    );
                }
            }
            Ok(())
        }
    }
}

fn schedule_cmd(paths: &AppPaths, action: ScheduleAction, json_mode: bool) -> Result<()> {
    match action {
        ScheduleAction::Set {
            name,
            weekly,
            clear_weekly,
            tz,
            has_5h_window,
            priority,
            enabled,
            label,
            clear_label,
        } => {
            validate_profile_name(&name)?;
            if weekly.is_none()
                && !clear_weekly
                && tz.is_none()
                && has_5h_window.is_none()
                && priority.is_none()
                && enabled.is_none()
                && label.is_none()
                && !clear_label
            {
                bail!("no fields specified; pass at least one option such as --weekly, --tz, --has-5h-window, --priority, --enabled, or --label");
            }

            if let Some(ref tz_spec) = tz {
                TimeZone::parse(tz_spec)?;
            }
            let parsed_weekly = match weekly.as_deref() {
                Some(spec) => Some(parse_weekly_spec(spec)?),
                None => None,
            };
            if let Some(ref lbl) = label {
                validate_no_control_chars(lbl, "--label")?;
            }

            let updated_profile = {
                let _lock = StateLock::acquire(paths)?;
                let mut state = state::load(paths)?;
                let profile = state
                    .profiles
                    .get_mut(&name)
                    .with_context(|| format!("profile `{name}` does not exist"))?;

                if let Some(p) = priority {
                    profile.priority = p;
                }
                if let Some(en) = enabled {
                    profile.enabled = en;
                }
                if clear_label {
                    profile.label = None;
                } else if let Some(lbl) = label {
                    profile.label = Some(lbl);
                }

                if parsed_weekly.is_some()
                    || clear_weekly
                    || tz.is_some()
                    || has_5h_window.is_some()
                {
                    let mut sched = profile.schedule.clone().unwrap_or_default();
                    if clear_weekly {
                        sched.weekly_reset = None;
                    } else if let Some((weekday, hour, minute)) = parsed_weekly {
                        let resolved_tz = tz
                            .clone()
                            .or_else(|| sched.weekly_reset.as_ref().and_then(|w| w.tz.clone()));
                        sched.weekly_reset = Some(WeeklyResetSpec {
                            weekday: weekday.as_str().to_owned(),
                            hour,
                            minute,
                            tz: resolved_tz,
                        });
                    } else if let Some(tz_val) = tz {
                        let Some(ref mut w) = sched.weekly_reset else {
                            bail!("--tz requires --weekly or an existing weekly reset schedule");
                        };
                        w.tz = Some(tz_val);
                    }
                    if let Some(h5) = has_5h_window {
                        sched.has_5h_window = h5;
                    }
                    if sched.weekly_reset.is_none() && !sched.has_5h_window {
                        profile.schedule = None;
                    } else {
                        profile.schedule = Some(sched);
                    }
                }

                let snapshot = profile.clone();
                state::save(paths, &state)?;
                snapshot
            };

            if json_mode {
                print_json_ok(
                    "schedule.set",
                    &json!({
                        "profile": name,
                        "label": updated_profile.label,
                        "priority": updated_profile.priority,
                        "enabled": updated_profile.enabled,
                        "schedule": updated_profile.schedule,
                    }),
                )?;
            } else {
                println!("Updated schedule settings for `{name}`.");
            }
            Ok(())
        }
        ScheduleAction::Clear { name } => {
            validate_profile_name(&name)?;
            {
                let _lock = StateLock::acquire(paths)?;
                let mut state = state::load(paths)?;
                let profile = state
                    .profiles
                    .get_mut(&name)
                    .with_context(|| format!("profile `{name}` does not exist"))?;
                profile.schedule = None;
                state::save(paths, &state)?;
            }
            if json_mode {
                print_json_ok(
                    "schedule.clear",
                    &json!({
                        "profile": name,
                        "schedule": null,
                    }),
                )?;
            } else {
                println!("Cleared schedule for `{name}`.");
            }
            Ok(())
        }
    }
}

fn config_cmd(paths: &AppPaths, action: ConfigAction, json_mode: bool) -> Result<()> {
    match action {
        ConfigAction::Set { timezone } => {
            let parsed = TimeZone::parse(&timezone)?;
            let canonical = parsed.name().to_owned();
            {
                let _lock = StateLock::acquire(paths)?;
                let mut state = state::load(paths)?;
                state.timezone = Some(canonical.clone());
                state::save(paths, &state)?;
            }
            if json_mode {
                print_json_ok(
                    "config.set",
                    &json!({
                        "timezone": canonical,
                    }),
                )?;
            } else {
                println!("Set default timezone to `{canonical}`.");
            }
            Ok(())
        }
        ConfigAction::Show => {
            let state = state::load(paths)?;
            let tz = state.timezone.as_deref().unwrap_or("UTC");
            if json_mode {
                print_json_ok(
                    "config.show",
                    &json!({
                        "timezone": tz,
                        "real_claude": state.real_claude,
                        "active": state.active,
                    }),
                )?;
            } else {
                println!("timezone={tz}");
                if let Some(rc) = state.real_claude {
                    println!("real_claude={}", rc.display());
                }
            }
            Ok(())
        }
    }
}

fn handoff_cmd(paths: &AppPaths, action: HandoffAction, json_mode: bool) -> Result<()> {
    match action {
        HandoffAction::Set {
            id,
            cwd,
            state_file,
            resume_prompt,
            launch_args,
        } => {
            validate_handoff_id(&id)?;
            validate_absolute_clean_path(&cwd, "--cwd")?;
            if let Some(ref sf) = state_file {
                validate_absolute_clean_path(sf, "--state-file")?;
            }
            if let Some(ref rp) = resume_prompt {
                validate_absolute_clean_path(rp, "--resume-prompt")?;
            }
            for arg in &launch_args {
                validate_no_control_chars(arg, "--launch-arg")?;
            }

            let spec = HandoffSpec {
                cwd,
                state_file,
                resume_prompt,
                launch_args,
            };

            {
                let _lock = StateLock::acquire(paths)?;
                let mut state = state::load(paths)?;
                state.handoffs.insert(id.clone(), spec.clone());
                state::save(paths, &state)?;
            }

            if json_mode {
                print_json_ok(
                    "handoff.set",
                    &json!({
                        "id": id,
                        "handoff": spec,
                    }),
                )?;
            } else {
                println!("Saved handoff `{id}`.");
            }
            Ok(())
        }
        HandoffAction::List => {
            let state = state::load(paths)?;
            if json_mode {
                print_json_ok(
                    "handoff.list",
                    &json!({
                        "handoffs": state.handoffs,
                    }),
                )?;
            } else if state.handoffs.is_empty() {
                println!("No handoffs configured.");
            } else {
                for (id, spec) in &state.handoffs {
                    println!("{id}  cwd={}", spec.cwd.display());
                }
            }
            Ok(())
        }
        HandoffAction::Show { id } => {
            validate_handoff_id(&id)?;
            let state = state::load(paths)?;
            let spec = state
                .handoffs
                .get(&id)
                .with_context(|| format!("handoff `{id}` does not exist"))?;
            if json_mode {
                print_json_ok(
                    "handoff.show",
                    &json!({
                        "id": id,
                        "handoff": spec,
                    }),
                )?;
            } else {
                println!("id={id}");
                println!("cwd={}", spec.cwd.display());
                if let Some(sf) = &spec.state_file {
                    println!("state_file={}", sf.display());
                }
                if let Some(rp) = &spec.resume_prompt {
                    println!("resume_prompt={}", rp.display());
                }
                if !spec.launch_args.is_empty() {
                    println!("launch_args={}", spec.launch_args.join(" "));
                }
            }
            Ok(())
        }
        HandoffAction::Remove { id } => {
            validate_handoff_id(&id)?;
            {
                let _lock = StateLock::acquire(paths)?;
                let mut state = state::load(paths)?;
                if state.handoffs.remove(&id).is_none() {
                    bail!("handoff `{id}` does not exist");
                }
                state::save(paths, &state)?;
            }
            if json_mode {
                print_json_ok(
                    "handoff.remove",
                    &json!({
                        "removed": id,
                    }),
                )?;
            } else {
                println!("Removed handoff `{id}`.");
            }
            Ok(())
        }
    }
}

fn exec_cmd(paths: &AppPaths, args: ExecArgs, json_mode: bool) -> CliResult {
    let state = state::load(paths).map_err(|e| CliError::from_anyhow("exec", e))?;
    let profile_name = if let Some(explicit) = args.profile {
        validate_profile_name(&explicit).map_err(|e| CliError::from_anyhow("exec", e))?;
        explicit
    } else if args.auto {
        let now = time::now_epoch();
        let transcripts = rotation::collect_transcripts(&state, !args.no_transcripts, now);
        let rec = rotation::recommend_from_state(&state, &transcripts, &BTreeSet::new(), now);
        match rec.recommended {
            Some(name) => name,
            None => {
                let data = serde_json::to_value(&rec).unwrap_or(Value::Null);
                return Err(CliError::no_eligible(
                    "exec",
                    "no eligible profile available for --auto",
                    data,
                ));
            }
        }
    } else {
        state
            .active
            .clone()
            .ok_or_else(|| {
                CliError::from_anyhow(
                    "exec",
                    anyhow::anyhow!(
                        "no active profile; pass --profile NAME, --auto, or run `claude account use NAME`"
                    ),
                )
            })?
    };

    let profile = state.profiles.get(&profile_name).ok_or_else(|| {
        CliError::from_anyhow(
            "exec",
            anyhow::anyhow!("profile `{profile_name}` does not exist"),
        )
    })?;
    let real_claude = state.real_claude.as_deref().ok_or_else(|| {
        CliError::from_anyhow(
            "exec",
            anyhow::anyhow!("real Claude executable is not configured; run `claude-account install`"),
        )
    })?;

    let plan = process::build_exec_plan(
        &profile_name,
        &profile.config_dir,
        real_claude,
        args.cwd.as_deref(),
        args.resume.as_deref(),
        args.continue_session,
        &args.claude_args,
    )
    .map_err(|e| CliError::from_anyhow("exec", e))?;

    if args.dry_run {
        if json_mode {
            print_json_ok("exec", &plan).map_err(|e| CliError::from_anyhow("exec", e))?;
        } else {
            println!("profile={}", plan.profile);
            println!("executable={}", plan.executable.display());
            if let Some(cwd) = &plan.cwd {
                println!("cwd={}", cwd.display());
            }
            println!("argv={}", plan.argv.join(" "));
        }
        return Ok(());
    }

    process::exec_profile(&plan, &profile.config_dir)
        .map_err(|e| CliError::from_anyhow("exec", e))
}

fn env_cmd(paths: &AppPaths, name: Option<&str>, _sh: bool, json_mode: bool) -> Result<()> {
    let state = state::load(paths)?;
    let profile_name = match name {
        Some(n) => {
            validate_profile_name(n)?;
            n.to_owned()
        }
        None => state
            .active
            .clone()
            .context("no active profile; pass a profile name or run `claude account use NAME`")?,
    };
    let profile = state
        .profiles
        .get(&profile_name)
        .with_context(|| format!("profile `{profile_name}` does not exist"))?;

    let (env_set, env_unset): (BTreeMap<String, String>, Vec<String>) =
        process::profile_env_vars(&profile.config_dir);

    if json_mode {
        print_json_ok(
            "env",
            &json!({
                "profile": profile_name,
                "config_dir": profile.config_dir,
                "env_set": env_set,
                "env_unset": env_unset,
            }),
        )?;
        return Ok(());
    }

    for (key, value) in &env_set {
        println!("export {key}={}", posix_single_quote(value));
    }
    for key in &env_unset {
        println!("unset {key}");
    }
    Ok(())
}

fn posix_single_quote(value: &str) -> String {
    let mut out = String::with_capacity(value.len() + 2);
    out.push('\'');
    for ch in value.chars() {
        if ch == '\'' {
            out.push_str("'\\''");
        } else {
            out.push(ch);
        }
    }
    out.push('\'');
    out
}

fn doctor_cmd(paths: &AppPaths, fix: bool, json_mode: bool) -> CliResult {
    let report = doctor::run_doctor(paths, fix);

    if json_mode {
        if report.healthy {
            print_json_ok("doctor", &report).map_err(|e| CliError::from_anyhow("doctor", e))?;
            return Ok(());
        }
        let data = serde_json::to_value(&report).unwrap_or(Value::Null);
        return Err(CliError::doctor_errors(
            format!("doctor found {} error(s)", report.error_count),
            data,
            false,
        ));
    }

    for check in &report.checks {
        let tag = if check.fixed {
            "FIXED"
        } else {
            match check.status.as_str() {
                "ok" => "OK",
                "warn" => "WARN",
                _ => "ERROR",
            }
        };
        println!("[{tag}] {}: {}", check.id, check.message);
    }
    println!(
        "Summary: healthy={}, errors={}, warnings={}, fixed={}",
        report.healthy, report.error_count, report.warning_count, report.fixed_count
    );

    if report.healthy {
        Ok(())
    } else {
        Err(CliError::doctor_errors(
            format!("doctor found {} error(s)", report.error_count),
            Value::Null,
            true,
        ))
    }
}

fn validate_new_profile_name(state: &state::State, name: &str) -> Result<()> {
    #[cfg(target_os = "macos")]
    if let Some(existing) = state.case_colliding_profile_name(name) {
        bail!(
            "profile `{name}` differs only by letter case from existing profile `{existing}`; choose another name on macOS"
        );
    }

    #[cfg(not(target_os = "macos"))]
    let _ = (state, name);

    Ok(())
}

fn validate_profile_name(name: &str) -> Result<()> {
    let mut characters = name.chars();
    let first = characters.next().context("profile name cannot be empty")?;
    if !first.is_ascii_alphanumeric()
        || !characters.all(|character| {
            character.is_ascii_alphanumeric() || character == '-' || character == '_'
        })
        || name.len() > 32
    {
        bail!(
            "invalid profile name `{name}`; use 1-32 letters, numbers, hyphens, or underscores, \
             starting with a letter or number"
        );
    }
    Ok(())
}

fn validate_handoff_id(id: &str) -> Result<()> {
    let mut chars = id.chars();
    let first = chars.next().context("handoff id cannot be empty")?;
    if !first.is_ascii_alphanumeric()
        || !chars.all(|c| c.is_ascii_alphanumeric() || c == '-' || c == '_')
        || id.len() > 64
    {
        bail!(
            "invalid handoff id `{id}`; use 1-64 letters, numbers, hyphens, or underscores, starting with a letter or number"
        );
    }
    Ok(())
}

fn validate_cooldown_kind(kind: &str) -> Result<()> {
    match kind {
        "weekly" | "5h" | "manual" => Ok(()),
        other => bail!("invalid cooldown kind `{other}`; expected `weekly`, `5h`, or `manual`"),
    }
}

fn validate_no_control_chars(value: &str, flag: &str) -> Result<()> {
    if value.chars().any(|c| c.is_control()) {
        bail!("{flag} must not contain control characters or newlines");
    }
    Ok(())
}

fn validate_absolute_clean_path(path: &Path, flag: &str) -> Result<()> {
    let s = path
        .to_str()
        .with_context(|| format!("{flag} must be valid UTF-8"))?;
    validate_no_control_chars(s, flag)?;
    if !path.is_absolute() {
        bail!("{flag} must be an absolute path: {}", path.display());
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;
    #[cfg(target_os = "macos")]
    use std::os::fd::AsRawFd;

    #[cfg(target_os = "macos")]
    const LOCK_EX: i32 = 2;
    #[cfg(target_os = "macos")]
    const LOCK_NB: i32 = 4;

    #[cfg(target_os = "macos")]
    unsafe extern "C" {
        fn flock(fd: i32, operation: i32) -> i32;
    }

    #[test]
    fn profile_name_validation_blocks_path_traversal() {
        for invalid in ["", "../work", ".work", "work space", "work/personal"] {
            assert!(validate_profile_name(invalid).is_err(), "{invalid}");
        }
        for valid in ["work", "personal-2", "team_account"] {
            assert!(validate_profile_name(valid).is_ok(), "{valid}");
        }
    }

    #[test]
    fn add_uses_an_isolated_config_directory() {
        let temp = tempfile::tempdir().unwrap();
        let paths = AppPaths::from_roots(temp.path().join("config"), temp.path().join("data"));
        let fake_claude = temp.path().join("claude-real");
        let log = temp.path().join("calls.log");
        let mut script = fs::File::create(&fake_claude).unwrap();
        writeln!(
            script,
            "#!/bin/sh\n\
             if [ \"$1\" = \"--version\" ]; then\n\
               printf '2.1.144 (Claude Code)\\n'\n\
               exit 0\n\
             fi\n\
             printf '%s|%s\\n' \"$CLAUDE_CONFIG_DIR\" \"$*\" >> '{}'\n\
             if [ \"$1 $2 $3\" = \"auth status --json\" ]; then\n\
               printf '{{\"loggedIn\":true}}\\n'\n\
             fi\n\
             exit 0",
            log.display()
        )
        .unwrap();
        drop(script);
        fs::set_permissions(&fake_claude, fs::Permissions::from_mode(0o755)).unwrap();

        {
            let _lock = StateLock::acquire(&paths).unwrap();
            let mut initial = state::load(&paths).unwrap();
            initial.real_claude = Some(fake_claude);
            state::save(&paths, &initial).unwrap();
        }

        add(&paths, "work", None, false, false, false).unwrap();
        let calls = fs::read_to_string(log).unwrap();
        let expected = paths.profile_dir("work").display().to_string();
        assert!(calls.contains(&format!("{expected}|auth login")));
        assert!(calls.contains(&format!("{expected}|auth status --json")));
        let claude_config: Value = serde_json::from_slice(
            &fs::read(paths.profile_dir("work").join(".claude.json")).unwrap(),
        )
        .unwrap();
        assert_eq!(claude_config["hasCompletedOnboarding"], true);
        assert_eq!(state::load(&paths).unwrap().active.as_deref(), Some("work"));
        assert_eq!(
            fs::metadata(&paths.profiles_dir)
                .unwrap()
                .permissions()
                .mode()
                & 0o777,
            0o700
        );
    }

    #[test]
    fn onboarding_update_preserves_existing_claude_state() {
        let temp = tempfile::tempdir().unwrap();
        let profile = temp.path().join("profile");
        state::ensure_private_dir(&profile).unwrap();
        let config_path = profile.join(".claude.json");
        fs::write(
            &config_path,
            r#"{"existing":{"setting":"preserved"},"hasCompletedOnboarding":false}"#,
        )
        .unwrap();

        complete_claude_onboarding(&profile).unwrap();

        let updated: Value = serde_json::from_slice(&fs::read(&config_path).unwrap()).unwrap();
        assert_eq!(updated["existing"]["setting"], "preserved");
        assert_eq!(updated["hasCompletedOnboarding"], true);
        assert_eq!(
            fs::metadata(config_path).unwrap().permissions().mode() & 0o777,
            0o600
        );
    }

    #[test]
    fn add_rejects_successful_command_that_reports_logged_out() {
        let temp = tempfile::tempdir().unwrap();
        let paths = AppPaths::from_roots(temp.path().join("config"), temp.path().join("data"));
        let fake_claude = temp.path().join("claude-real");
        fs::write(
            &fake_claude,
            "#!/bin/sh\n\
             if [ \"$1\" = \"--version\" ]; then\n\
               printf '2.1.144 (Claude Code)\\n'\n\
               exit 0\n\
             fi\n\
             if [ \"$1 $2 $3\" = \"auth status --json\" ]; then\n\
               printf '{\"loggedIn\":false}\\n'\n\
             fi\n\
             exit 0\n",
        )
        .unwrap();
        fs::set_permissions(&fake_claude, fs::Permissions::from_mode(0o755)).unwrap();

        {
            let _lock = StateLock::acquire(&paths).unwrap();
            let mut initial = state::load(&paths).unwrap();
            initial.real_claude = Some(fake_claude);
            state::save(&paths, &initial).unwrap();
        }

        let error = add(&paths, "work", None, false, false, false).unwrap_err();
        assert!(error.to_string().contains("did not report a valid login"));
        assert!(!state::load(&paths).unwrap().profiles.contains_key("work"));
        assert!(!paths.profile_dir("work").join(".claude.json").exists());
    }

    #[cfg(target_os = "macos")]
    #[test]
    fn add_rejects_profile_name_that_differs_only_by_case() {
        let temp = tempfile::tempdir().unwrap();
        let paths = AppPaths::from_roots(temp.path().join("config"), temp.path().join("data"));
        let fake_claude = temp.path().join("claude-real");
        fs::write(
            &fake_claude,
            "#!/bin/sh\n\
             if [ \"$1\" = \"--version\" ]; then\n\
               printf '2.1.144 (Claude Code)\\n'\n\
               exit 0\n\
             fi\n\
             if [ \"$1 $2 $3\" = \"auth status --json\" ]; then\n\
               printf '{\"loggedIn\":true}\\n'\n\
             fi\n\
             exit 0\n",
        )
        .unwrap();
        fs::set_permissions(&fake_claude, fs::Permissions::from_mode(0o755)).unwrap();

        {
            let _lock = StateLock::acquire(&paths).unwrap();
            let mut initial = state::load(&paths).unwrap();
            initial.real_claude = Some(fake_claude);
            initial
                .profiles
                .insert("Work".to_owned(), Profile::new(paths.profile_dir("Work")));
            initial.active = Some("Work".to_owned());
            state::save(&paths, &initial).unwrap();
        }

        let error = add(&paths, "work", None, false, false, false).unwrap_err();
        assert!(error.to_string().contains("differs only by letter case"));
        assert_eq!(state::load(&paths).unwrap().profiles.len(), 1);
    }

    #[cfg(target_os = "macos")]
    #[test]
    fn remove_holds_profile_reservation_during_purge() {
        let temp = tempfile::tempdir().unwrap();
        let paths = AppPaths::from_roots(temp.path().join("config"), temp.path().join("data"));
        let fake_claude = temp.path().join("claude-real");
        fs::write(
            &fake_claude,
            "#!/bin/sh\n\
             if [ \"$1\" = \"--version\" ]; then\n\
               printf '2.1.144 (Claude Code)\\n'\n\
             fi\n\
             exit 0\n",
        )
        .unwrap();
        fs::set_permissions(&fake_claude, fs::Permissions::from_mode(0o755)).unwrap();

        let profile_dir = paths.profile_dir("Work");
        state::ensure_private_dir(&profile_dir).unwrap();
        fs::write(profile_dir.join("old-data"), b"remove me\n").unwrap();
        {
            let _lock = StateLock::acquire(&paths).unwrap();
            let mut initial = state::load(&paths).unwrap();
            initial.real_claude = Some(fake_claude);
            initial
                .profiles
                .insert("Work".to_owned(), Profile::new(profile_dir.clone()));
            initial.active = Some("Work".to_owned());
            state::save(&paths, &initial).unwrap();
        }

        let reservation_path = paths.profile_reservations_dir.join("work.lock");
        let mut observed_purge = false;
        remove_with_purge(&paths, "Work", true, true, false, |purge_path| {
            observed_purge = true;
            assert_eq!(purge_path, profile_dir);
            assert!(!state::load(&paths).unwrap().profiles.contains_key("Work"));

            let reservation = OpenOptions::new()
                .read(true)
                .write(true)
                .open(&reservation_path)
                .unwrap();
            let result = unsafe { flock(reservation.as_raw_fd(), LOCK_EX | LOCK_NB) };
            assert_eq!(result, -1, "profile reservation was released before purge");
            assert_eq!(
                std::io::Error::last_os_error().kind(),
                ErrorKind::WouldBlock
            );

            fs::remove_dir_all(purge_path)?;
            Ok(())
        })
        .unwrap();
        assert!(observed_purge);

        let reservation = OpenOptions::new()
            .read(true)
            .write(true)
            .open(reservation_path)
            .unwrap();
        assert_eq!(
            unsafe { flock(reservation.as_raw_fd(), LOCK_EX | LOCK_NB) },
            0,
            "profile reservation remained locked after remove returned"
        );
    }
}
