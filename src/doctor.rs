use std::env;
use std::fs;
use std::os::unix::fs::{symlink, PermissionsExt};
use std::path::{Path, PathBuf};

use serde::Serialize;
use serde_json::{json, Value};

use crate::paths::AppPaths;
use crate::process;
use crate::state::{self, State};

const PROFILE_CONFIG_ITEMS: [&str; 5] = [
    "CLAUDE.md",
    "settings.json",
    "skills",
    "commands",
    "agents",
];
const MAX_UPDATE_RESULT_BYTES: u64 = 256 * 1024;

#[derive(Debug, Clone, Serialize)]
pub struct DoctorCheck {
    pub id: String,
    pub status: String,
    pub message: String,
    pub fixed: bool,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub details: Option<Value>,
}

#[derive(Debug, Clone, Serialize)]
pub struct DoctorReport {
    pub healthy: bool,
    pub error_count: usize,
    pub warning_count: usize,
    pub fixed_count: usize,
    pub checks: Vec<DoctorCheck>,
}

impl DoctorCheck {
    fn ok(id: impl Into<String>, message: impl Into<String>) -> Self {
        Self {
            id: id.into(),
            status: "ok".to_owned(),
            message: message.into(),
            fixed: false,
            details: None,
        }
    }

    fn fixed(id: impl Into<String>, message: impl Into<String>) -> Self {
        Self {
            id: id.into(),
            status: "ok".to_owned(),
            message: message.into(),
            fixed: true,
            details: None,
        }
    }

    fn warn(id: impl Into<String>, message: impl Into<String>, details: Option<Value>) -> Self {
        Self {
            id: id.into(),
            status: "warn".to_owned(),
            message: message.into(),
            fixed: false,
            details,
        }
    }

    fn error(id: impl Into<String>, message: impl Into<String>, details: Option<Value>) -> Self {
        Self {
            id: id.into(),
            status: "error".to_owned(),
            message: message.into(),
            fixed: false,
            details,
        }
    }
}

pub fn run_doctor(paths: &AppPaths, fix: bool) -> DoctorReport {
    let mut checks = Vec::new();

    // (a) Symlinks & PATH precedence
    check_shims_and_path(paths, fix, &mut checks);

    // (c) Dual-state conflict & case collisions (load state safely)
    check_dual_state(&mut checks);
    let state_opt = load_state_for_doctor(paths, &mut checks);

    // (b) real_claude & macOS >= 2.1.144
    check_real_claude(state_opt.as_ref(), &mut checks);

    // (d) 0700/0600 permissions
    check_permissions(paths, state_opt.as_ref(), fix, &mut checks);

    // (e) Broken symlinks inside profiles
    if let Some(state) = &state_opt {
        check_profile_symlinks(state, &mut checks);
    }

    // (f) .last-update-result.json failures
    check_update_results(paths, state_opt.as_ref(), fix, &mut checks);

    let error_count = checks.iter().filter(|c| c.status == "error").count();
    let warning_count = checks.iter().filter(|c| c.status == "warn").count();
    let fixed_count = checks.iter().filter(|c| c.fixed).count();

    DoctorReport {
        healthy: error_count == 0,
        error_count,
        warning_count,
        fixed_count,
        checks,
    }
}

fn check_shims_and_path(paths: &AppPaths, fix: bool, checks: &mut Vec<DoctorCheck>) {
    let installed_ok = process::validate_executable(&paths.installed_executable).is_ok();
    let installed_canon = fs::canonicalize(&paths.installed_executable).ok();

    if installed_ok {
        checks.push(DoctorCheck::ok(
            "installed_executable",
            format!(
                "installed executable present at {}",
                paths.installed_executable.display()
            ),
        ));
    } else {
        checks.push(DoctorCheck::error(
            "installed_executable",
            format!(
                "installed executable missing or not executable at {}; run `claude-account install`",
                paths.installed_executable.display()
            ),
            None,
        ));
    }

    // bin/claude symlink
    let claude_shim_ok = is_managed_symlink(&paths.shim, installed_canon.as_deref());
    if claude_shim_ok {
        checks.push(DoctorCheck::ok(
            "shim_claude",
            format!("claude shim symlink is valid: {}", paths.shim.display()),
        ));
    } else {
        checks.push(DoctorCheck::error(
            "shim_claude",
            format!(
                "claude shim missing or does not point to {}; run `claude-account install`",
                paths.installed_executable.display()
            ),
            None,
        ));
    }

    // bin/claude-account symlink (auto-fixable when installed_executable exists and target isn't non-managed)
    let cli_shim_ok = is_managed_symlink(&paths.cli_shim, installed_canon.as_deref());
    if cli_shim_ok {
        checks.push(DoctorCheck::ok(
            "shim_cli",
            format!(
                "claude-account shim symlink is valid: {}",
                paths.cli_shim.display()
            ),
        ));
    } else if fix && installed_ok {
        match repair_cli_shim(paths) {
            Ok(()) => checks.push(DoctorCheck::fixed(
                "shim_cli",
                format!(
                    "repaired claude-account symlink at {}",
                    paths.cli_shim.display()
                ),
            )),
            Err(err) => checks.push(DoctorCheck::error(
                "shim_cli",
                format!("failed to repair {}: {err}", paths.cli_shim.display()),
                None,
            )),
        }
    } else {
        checks.push(DoctorCheck::error(
            "shim_cli",
            format!(
                "claude-account shim missing or stale at {}; run `claude-account doctor --fix` or `claude-account install`",
                paths.cli_shim.display()
            ),
            None,
        ));
    }

    // PATH precedence for both `claude` and `claude-account`
    let claude_on_path = find_first_on_path("claude");
    let cli_on_path = find_first_on_path("claude-account");
    let claude_matches = path_matches(&claude_on_path, &paths.shim);
    let cli_matches = path_matches(&cli_on_path, &paths.cli_shim);

    if claude_matches && cli_matches {
        checks.push(DoctorCheck::ok(
            "path_precedence",
            format!(
                "PATH resolves both `claude` and `claude-account` to {}",
                paths.shim_dir.display()
            ),
        ));
    } else {
        checks.push(DoctorCheck::warn(
            "path_precedence",
            format!(
                "PATH does not resolve both shims to {}; prepend `export PATH=\"{}:$PATH\"`",
                paths.shim_dir.display(),
                paths.shim_dir.display()
            ),
            Some(json!({
                "expected_shim_dir": paths.shim_dir,
                "claude_resolved": claude_on_path,
                "claude_account_resolved": cli_on_path,
            })),
        ));
    }
}

fn is_managed_symlink(shim_path: &Path, installed_canon: Option<&Path>) -> bool {
    let Some(expected) = installed_canon else {
        return false;
    };
    let Ok(meta) = fs::symlink_metadata(shim_path) else {
        return false;
    };
    if !meta.file_type().is_symlink() {
        return false;
    }
    fs::canonicalize(shim_path)
        .map(|actual| actual == expected)
        .unwrap_or(false)
}

fn repair_cli_shim(paths: &AppPaths) -> anyhow::Result<()> {
    if let Ok(meta) = fs::symlink_metadata(&paths.cli_shim) {
        if !meta.file_type().is_symlink() {
            anyhow::bail!("refusing to replace non-symlink file");
        }
    }
    state::ensure_private_dir(&paths.shim_dir)?;
    let tmp = paths
        .cli_shim
        .with_extension(format!("tmp.{}", std::process::id()));
    let _ = fs::remove_file(&tmp);
    symlink(&paths.installed_executable, &tmp)?;
    fs::rename(&tmp, &paths.cli_shim)?;
    Ok(())
}

fn find_first_on_path(binary_name: &str) -> Option<PathBuf> {
    let path_var = env::var_os("PATH")?;
    for dir in env::split_paths(&path_var) {
        let candidate = if dir.as_os_str().is_empty() {
            env::current_dir().ok()?.join(binary_name)
        } else {
            dir.join(binary_name)
        };
        if process::validate_executable(&candidate).is_ok() {
            return Some(candidate);
        }
    }
    None
}

fn path_matches(found: &Option<PathBuf>, expected: &Path) -> bool {
    let Some(found_path) = found else {
        return false;
    };
    if found_path == expected {
        return true;
    }
    match (fs::canonicalize(found_path), fs::canonicalize(expected)) {
        (Ok(a), Ok(b)) => a == b,
        _ => false,
    }
}

fn check_dual_state(checks: &mut Vec<DoctorCheck>) {
    #[cfg(target_os = "macos")]
    {
        if env::var_os("CLAUDE_ACCOUNT_HOME").is_none() {
            if let Some(home) = env::var_os("HOME").map(PathBuf::from) {
                let app_support = home.join("Library/Application Support/claude-account/state.json");
                let xdg = home.join(".config/claude-account/state.json");
                if app_support.exists() && xdg.exists() {
                    checks.push(DoctorCheck::error(
                        "dual_state",
                        format!(
                            "conflicting state files exist at both {} and {}",
                            app_support.display(),
                            xdg.display()
                        ),
                        None,
                    ));
                    return;
                }
            }
        }
    }
    checks.push(DoctorCheck::ok(
        "dual_state",
        "no conflicting state installations detected",
    ));
}

fn load_state_for_doctor(paths: &AppPaths, checks: &mut Vec<DoctorCheck>) -> Option<State> {
    match state::load_for_case_collision_resolution(paths) {
        Ok(state) => {
            #[cfg(target_os = "macos")]
            {
                let mut collisions = Vec::new();
                for name in state.profiles.keys() {
                    if let Some(other) = state.case_colliding_profile_name(name) {
                        collisions.push(format!("{name} <-> {other}"));
                    }
                }
                if !collisions.is_empty() {
                    checks.push(DoctorCheck::error(
                        "case_collisions",
                        format!("case-colliding profiles found: {}", collisions.join(", ")),
                        Some(json!({ "collisions": collisions })),
                    ));
                } else {
                    checks.push(DoctorCheck::ok(
                        "case_collisions",
                        "no profile case collisions found",
                    ));
                }
            }
            #[cfg(not(target_os = "macos"))]
            {
                checks.push(DoctorCheck::ok(
                    "case_collisions",
                    "case collision check passed",
                ));
            }
            Some(state)
        }
        Err(err) => {
            checks.push(DoctorCheck::error(
                "state_file",
                format!("failed to load state: {err}"),
                None,
            ));
            None
        }
    }
}

fn check_real_claude(state: Option<&State>, checks: &mut Vec<DoctorCheck>) {
    let real_claude = state.and_then(|s| s.real_claude.as_deref());
    let Some(path) = real_claude else {
        checks.push(DoctorCheck::error(
            "real_claude",
            "real Claude executable is not configured; run `claude-account install`",
            None,
        ));
        return;
    };

    if let Err(err) = process::validate_executable(path) {
        checks.push(DoctorCheck::error(
            "real_claude",
            format!("real Claude executable invalid: {err}"),
            Some(json!({ "path": path })),
        ));
        return;
    }

    if let Err(err) = process::validate_platform_support(path) {
        checks.push(DoctorCheck::error(
            "real_claude_version",
            format!("Claude platform support check failed: {err}"),
            Some(json!({ "path": path })),
        ));
        return;
    }

    checks.push(DoctorCheck::ok(
        "real_claude",
        format!("real Claude executable verified: {}", path.display()),
    ));
}

fn check_permissions(
    paths: &AppPaths,
    state: Option<&State>,
    fix: bool,
    checks: &mut Vec<DoctorCheck>,
) {
    let mut dirs_to_check: Vec<(&str, PathBuf)> = vec![
        ("perm_config_dir", paths.config_dir.clone()),
        ("perm_data_dir", paths.data_dir.clone()),
        ("perm_profiles_dir", paths.profiles_dir.clone()),
    ];
    if let Some(st) = state {
        for (name, profile) in &st.profiles {
            dirs_to_check.push(("perm_profile_dir", profile.config_dir.clone()));
            let _ = name;
        }
    }

    let mut bad_dirs: Vec<String> = Vec::new();
    let mut fixed_any = false;
    let mut fix_errors: Vec<String> = Vec::new();

    for (_id, dir) in dirs_to_check {
        let Ok(meta) = fs::symlink_metadata(&dir) else {
            continue;
        };
        if meta.file_type().is_symlink() || !meta.is_dir() {
            continue;
        }
        let mode = meta.permissions().mode() & 0o777;
        if mode != 0o700 {
            if fix {
                match fs::set_permissions(&dir, fs::Permissions::from_mode(0o700)) {
                    Ok(()) => fixed_any = true,
                    Err(err) => fix_errors.push(format!("{}: {err}", dir.display())),
                }
            } else {
                bad_dirs.push(format!("{} ({:04o})", dir.display(), mode));
            }
        }
    }

    // Check state.json 0600
    let mut state_file_bad = None;
    if let Ok(meta) = fs::symlink_metadata(&paths.state_file) {
        if !meta.file_type().is_symlink() && meta.is_file() {
            let mode = meta.permissions().mode() & 0o777;
            if mode != 0o600 {
                if fix {
                    match fs::set_permissions(&paths.state_file, fs::Permissions::from_mode(0o600))
                    {
                        Ok(()) => fixed_any = true,
                        Err(err) => {
                            fix_errors.push(format!("{}: {err}", paths.state_file.display()))
                        }
                    }
                } else {
                    state_file_bad = Some(format!("{} ({:04o})", paths.state_file.display(), mode));
                }
            }
        }
    }

    if let Some(bad_state) = state_file_bad {
        bad_dirs.push(bad_state);
    }

    if !fix_errors.is_empty() {
        checks.push(DoctorCheck::error(
            "permissions",
            format!("failed to fix permissions: {}", fix_errors.join("; ")),
            None,
        ));
    } else if !bad_dirs.is_empty() {
        checks.push(DoctorCheck::error(
            "permissions",
            format!(
                "insecure permissions detected (expected 0700 dirs / 0600 state.json): {}; run `claude-account doctor --fix`",
                bad_dirs.join(", ")
            ),
            Some(json!({ "paths": bad_dirs })),
        ));
    } else if fixed_any {
        checks.push(DoctorCheck::fixed(
            "permissions",
            "tightened directory permissions to 0700 and state.json to 0600",
        ));
    } else {
        checks.push(DoctorCheck::ok(
            "permissions",
            "directory (0700) and state file (0600) permissions are private",
        ));
    }
}

fn check_profile_symlinks(state: &State, checks: &mut Vec<DoctorCheck>) {
    let mut broken: Vec<String> = Vec::new();

    for (name, profile) in &state.profiles {
        for item in PROFILE_CONFIG_ITEMS {
            let item_path = profile.config_dir.join(item);
            if let Ok(meta) = fs::symlink_metadata(&item_path) {
                if meta.file_type().is_symlink() && fs::metadata(&item_path).is_err() {
                    broken.push(format!("{name}/{item}"));
                }
            }
        }
    }

    if broken.is_empty() {
        checks.push(DoctorCheck::ok(
            "profile_symlinks",
            "no broken symlinks found inside registered profiles",
        ));
    } else {
        checks.push(DoctorCheck::warn(
            "profile_symlinks",
            format!("broken symlinks detected: {}", broken.join(", ")),
            Some(json!({ "broken": broken })),
        ));
    }
}

fn check_update_results(
    paths: &AppPaths,
    state: Option<&State>,
    fix: bool,
    checks: &mut Vec<DoctorCheck>,
) {
    let mut candidates = vec![paths.data_dir.join(".last-update-result.json")];
    if let Some(st) = state {
        for profile in st.profiles.values() {
            candidates.push(profile.config_dir.join(".last-update-result.json"));
        }
    }

    let mut failed_files: Vec<PathBuf> = Vec::new();
    for path in candidates {
        let Ok(meta) = fs::symlink_metadata(&path) else {
            continue;
        };
        if meta.file_type().is_symlink() || !meta.is_file() || meta.len() > MAX_UPDATE_RESULT_BYTES
        {
            continue;
        }
        let Ok(bytes) = fs::read(&path) else {
            continue;
        };
        if is_failed_update_result(&bytes) {
            failed_files.push(path);
        }
    }

    if failed_files.is_empty() {
        checks.push(DoctorCheck::ok(
            "update_markers",
            "no failed .last-update-result.json markers detected",
        ));
        return;
    }

    if fix {
        let mut remaining = Vec::new();
        for file in &failed_files {
            if fs::remove_file(file).is_err() {
                remaining.push(file.display().to_string());
            }
        }
        if remaining.is_empty() {
            checks.push(DoctorCheck::fixed(
                "update_markers",
                format!(
                    "removed {} failed .last-update-result.json marker(s)",
                    failed_files.len()
                ),
            ));
        } else {
            checks.push(DoctorCheck::warn(
                "update_markers",
                format!("could not remove update markers: {}", remaining.join(", ")),
                None,
            ));
        }
    } else {
        let paths_str: Vec<String> = failed_files
            .iter()
            .map(|p| p.display().to_string())
            .collect();
        checks.push(DoctorCheck::warn(
            "update_markers",
            format!(
                "failed .last-update-result.json marker(s) found: {}; run `claude-account doctor --fix` to clear",
                paths_str.join(", ")
            ),
            Some(json!({ "files": paths_str })),
        ));
    }
}

fn is_failed_update_result(bytes: &[u8]) -> bool {
    let Ok(val) = serde_json::from_slice::<Value>(bytes) else {
        return true;
    };
    if val.get("success").and_then(Value::as_bool) == Some(false) {
        return true;
    }
    if val.get("ok").and_then(Value::as_bool) == Some(false) {
        return true;
    }
    if let Some(status) = val.get("status").and_then(Value::as_str) {
        let lower = status.to_ascii_lowercase();
        if lower == "failed" || lower == "error" || lower == "failure" {
            return true;
        }
    }
    if let Some(err) = val.get("error") {
        if !err.is_null() && err.as_str().map_or(true, |s| !s.is_empty()) {
            return true;
        }
    }
    false
}
