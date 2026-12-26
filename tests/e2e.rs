use std::fs;
#[cfg(target_os = "macos")]
use std::fs::OpenOptions;
#[cfg(target_os = "macos")]
use std::io::ErrorKind;
#[cfg(target_os = "macos")]
use std::os::fd::AsRawFd;
use std::os::unix::fs::symlink;
use std::os::unix::fs::PermissionsExt;
use std::path::Path;
use std::path::PathBuf;
use std::process::{Child, Stdio};
use std::process::{Command, Output};
use std::time::{Duration, Instant};

#[cfg(target_os = "macos")]
const LOCK_EX: i32 = 2;
#[cfg(target_os = "macos")]
const LOCK_NB: i32 = 4;

#[cfg(target_os = "macos")]
unsafe extern "C" {
    fn flock(fd: i32, operation: i32) -> i32;
}

fn invoke(
    program: &Path,
    account_home: &Path,
    arguments: &[&str],
    environment: &[(&str, &str)],
) -> Output {
    let mut command = Command::new(program);
    command
        .env("CLAUDE_ACCOUNT_HOME", account_home)
        .env("ANTHROPIC_API_KEY", "must-not-leak")
        .args(arguments);
    for &(name, value) in environment {
        command.env(name, value);
    }
    command.output().unwrap()
}

fn run(program: &Path, account_home: &Path, arguments: &[&str]) -> Output {
    run_with_environment(program, account_home, arguments, &[])
}

fn run_with_environment(
    program: &Path,
    account_home: &Path,
    arguments: &[&str],
    environment: &[(&str, &str)],
) -> Output {
    let output = invoke(program, account_home, arguments, environment);

    assert!(
        output.status.success(),
        "command failed: {}\nstdout:\n{}\nstderr:\n{}",
        arguments.join(" "),
        String::from_utf8_lossy(&output.stdout),
        String::from_utf8_lossy(&output.stderr)
    );
    output
}

#[test]
fn complete_profile_lifecycle() {
    let temp = tempfile::tempdir().unwrap();
    let account_home = temp.path().join("account-home");
    let fake_claude = temp.path().join("real-claude");
    let calls = temp.path().join("calls.log");
    let binary = Path::new(env!("CARGO_BIN_EXE_claude-account"));

    fs::write(
        &fake_claude,
        format!(
            "#!/bin/sh\n\
             if [ \"$1\" = \"--version\" ]; then\n\
               printf '2.1.144 (Claude Code)\\n'\n\
               exit 0\n\
             fi\n\
             printf '%s|%s|%s\\n' \"$CLAUDE_CONFIG_DIR\" \"$ANTHROPIC_API_KEY\" \"$*\" >> '{}'\n\
             if [ \"$1 $2 $3\" = \"auth status --json\" ]; then\n\
               printf '{{\"loggedIn\":true}}\\n'\n\
               exit 0\n\
             fi\n\
             if [ \"$1\" = \"auth\" ]; then exit 0; fi\n\
             printf 'forwarded:%s|config:%s\\n' \"$*\" \"$CLAUDE_CONFIG_DIR\"\n",
            calls.display()
        ),
    )
    .unwrap();
    fs::set_permissions(&fake_claude, fs::Permissions::from_mode(0o755)).unwrap();

    let install = run(
        binary,
        &account_home,
        &["install", "--real", fake_claude.to_str().unwrap()],
    );
    let install_output = String::from_utf8(install.stdout).unwrap();
    assert!(install_output.contains("~/.zshrc"));
    assert!(install_output.contains("~/.bashrc"));
    let shim = account_home.join("bin/claude");
    assert!(shim.is_symlink());

    let first_add = run(&shim, &account_home, &["account", "add", "work"]);
    assert!(String::from_utf8_lossy(&first_add.stdout).contains("made it active"));
    let work_config: serde_json::Value =
        serde_json::from_slice(&fs::read(account_home.join("profiles/work/.claude.json")).unwrap())
            .unwrap();
    assert_eq!(work_config["hasCompletedOnboarding"], true);

    run(&shim, &account_home, &["account", "add", "personal"]);

    let profiles = run(&shim, &account_home, &["account", "list"]);
    let profiles = String::from_utf8(profiles.stdout).unwrap();
    assert!(profiles.contains("* work"));
    assert!(profiles.contains("  personal"));

    let current = run(&shim, &account_home, &["account", "current"]);
    assert_eq!(String::from_utf8(current.stdout).unwrap().trim(), "work");

    run(&shim, &account_home, &["account", "use", "personal"]);
    let current = run(&shim, &account_home, &["account", "current"]);
    assert_eq!(
        String::from_utf8(current.stdout).unwrap().trim(),
        "personal"
    );

    let forwarded = run(&shim, &account_home, &["fix this bug", "--model", "sonnet"]);
    let forwarded = String::from_utf8(forwarded.stdout).unwrap();
    assert!(forwarded.contains("forwarded:fix this bug --model sonnet"));
    assert!(forwarded.contains(account_home.join("profiles/personal").to_str().unwrap()));

    run(&shim, &account_home, &["account", "remove", "work"]);
    assert!(account_home.join("profiles/work").is_dir());

    run(
        &shim,
        &account_home,
        &[
            "account", "remove", "personal", "--force", "--purge", "--yes",
        ],
    );
    assert!(!account_home.join("profiles/personal").exists());

    let logged_calls = fs::read_to_string(calls).unwrap();
    assert!(logged_calls.contains("profiles/work||auth login"));
    assert!(logged_calls.contains("profiles/personal||auth login"));
    assert!(logged_calls.contains("profiles/personal||fix this bug --model sonnet"));
    assert!(
        !logged_calls.contains("must-not-leak"),
        "auth environment variable leaked to Claude"
    );
}

#[test]
fn help_names_supported_platforms() {
    let temp = tempfile::tempdir().unwrap();
    let binary = Path::new(env!("CARGO_BIN_EXE_claude-account"));

    let help = run(binary, temp.path(), &["--help"]);
    let help = String::from_utf8(help.stdout).unwrap();

    assert!(help.contains("Linux and macOS"));
}

#[test]
fn concurrent_use_waits_for_remove_and_cannot_reactivate_deleted_profile() {
    let temp = tempfile::tempdir().unwrap();
    let account_home = temp.path().join("account-home");
    let fake_claude = temp.path().join("real-claude");
    let remove_started = temp.path().join("remove-started");
    let release_remove = temp.path().join("release-remove");
    let binary = Path::new(env!("CARGO_BIN_EXE_claude-account"));

    fs::write(
        &fake_claude,
        format!(
            "#!/bin/sh\n\
             if [ \"$1\" = \"--version\" ]; then\n\
               printf '2.1.144 (Claude Code)\\n'\n\
               exit 0\n\
             fi\n\
             if [ \"$1 $2\" = \"auth logout\" ]; then\n\
               : > '{}'\n\
               attempts=0\n\
               while [ ! -e '{}' ] && [ \"$attempts\" -lt 500 ]; do\n\
                 attempts=$((attempts + 1))\n\
                 sleep 0.01\n\
               done\n\
               [ -e '{}' ] || exit 70\n\
               exit 0\n\
             fi\n\
             exit 0\n",
            remove_started.display(),
            release_remove.display(),
            release_remove.display()
        ),
    )
    .unwrap();
    fs::set_permissions(&fake_claude, fs::Permissions::from_mode(0o755)).unwrap();

    let shim = account_home.join("bin/claude");
    let work = account_home.join("profiles/work");
    let personal = account_home.join("profiles/personal");
    fs::create_dir_all(shim.parent().unwrap()).unwrap();
    fs::create_dir_all(&work).unwrap();
    fs::create_dir_all(&personal).unwrap();
    symlink(binary, &shim).unwrap();
    let state = serde_json::json!({
        "version": 1,
        "active": "personal",
        "real_claude": fake_claude,
        "profiles": {
            "personal": { "config_dir": personal, "created_at": 0 },
            "work": { "config_dir": work, "created_at": 0 }
        }
    });
    fs::write(
        account_home.join("state.json"),
        serde_json::to_vec_pretty(&state).unwrap(),
    )
    .unwrap();

    let removing = Command::new(&shim)
        .env("CLAUDE_ACCOUNT_HOME", &account_home)
        .args(["account", "remove", "work"])
        .stdout(Stdio::piped())
        .stderr(Stdio::piped())
        .spawn()
        .unwrap();
    let removing = ChildCleanupGuard::new(removing);
    let mut remove_release = FileReleaseGuard::new(release_remove);
    assert!(
        wait_until(Duration::from_secs(2), || remove_started.exists()),
        "remove did not reach Claude logout"
    );

    let selecting = Command::new(&shim)
        .env("CLAUDE_ACCOUNT_HOME", &account_home)
        .args(["account", "use", "work"])
        .stdout(Stdio::piped())
        .stderr(Stdio::piped())
        .spawn()
        .unwrap();
    let mut selecting = ChildCleanupGuard::new(selecting);
    std::thread::sleep(Duration::from_millis(100));
    assert!(
        selecting.try_wait().unwrap().is_none(),
        "account use did not wait for the in-progress removal"
    );

    remove_release.release();
    let remove_output = removing.wait_with_output_bounded(Duration::from_secs(3));
    assert!(
        remove_output.status.success(),
        "remove failed: {}",
        String::from_utf8_lossy(&remove_output.stderr)
    );
    let use_output = selecting.wait_with_output_bounded(Duration::from_secs(3));
    assert!(!use_output.status.success());
    assert!(String::from_utf8_lossy(&use_output.stderr).contains("profile `work` does not exist"));

    let final_state: serde_json::Value =
        serde_json::from_slice(&fs::read(account_home.join("state.json")).unwrap()).unwrap();
    assert_eq!(final_state["active"], "personal");
    assert!(final_state["profiles"].get("work").is_none());
}

#[cfg(target_os = "macos")]
#[test]
fn install_rejects_claude_without_profile_scoped_keychain_support() {
    let temp = tempfile::tempdir().unwrap();
    let account_home = temp.path().join("account-home");
    let fake_claude = temp.path().join("old-claude");
    let binary = Path::new(env!("CARGO_BIN_EXE_claude-account"));

    fs::write(
        &fake_claude,
        "#!/bin/sh\n\
         if [ \"$1\" = \"--version\" ]; then\n\
           printf '2.1.143 (Claude Code)\\n'\n\
         fi\n\
         exit 0\n",
    )
    .unwrap();
    fs::set_permissions(&fake_claude, fs::Permissions::from_mode(0o755)).unwrap();

    let output = Command::new(binary)
        .env("CLAUDE_ACCOUNT_HOME", &account_home)
        .args(["install", "--real", fake_claude.to_str().unwrap()])
        .output()
        .unwrap();

    assert!(!output.status.success());
    let error = String::from_utf8(output.stderr).unwrap();
    assert!(error.contains("2.1.144 or later"), "{error}");
}

#[cfg(target_os = "macos")]
#[test]
fn version_probe_timeout_terminates_direct_hang() {
    let temp = tempfile::tempdir().unwrap();
    let account_home = temp.path().join("account-home");
    let fake_claude = temp.path().join("hanging-claude");
    let probe_pid = temp.path().join("probe.pid");
    let binary = Path::new(env!("CARGO_BIN_EXE_claude-account"));

    fs::write(
        &fake_claude,
        format!(
            "#!/bin/sh\n\
             if [ \"$1\" = \"--version\" ]; then\n\
               printf '%s\\n' \"$$\" > '{}'\n\
               exec /bin/sleep 60\n\
             fi\n\
             exit 0\n",
            probe_pid.display()
        ),
    )
    .unwrap();
    fs::set_permissions(&fake_claude, fs::Permissions::from_mode(0o755)).unwrap();

    let mut probe_cleanup = ProcessCleanupGuard::new(probe_pid.clone());
    let (output, elapsed) = invoke_bounded(
        binary,
        &account_home,
        &["install", "--real", fake_claude.to_str().unwrap()],
        Duration::from_secs(5),
    );

    assert!(!output.status.success());
    let error = String::from_utf8(output.stderr).unwrap();
    assert!(
        error.contains("timed out querying Claude Code version"),
        "{error}"
    );
    assert!(error.contains("2.1.144 or later"), "{error}");

    let pid = probe_cleanup.pid();
    assert!(
        wait_until(Duration::from_secs(1), || !process_is_running(pid)),
        "direct version probe process {pid} remained alive after {elapsed:?}"
    );
    probe_cleanup.disarm();
}

#[cfg(target_os = "macos")]
#[test]
fn version_probe_timeout_covers_inherited_pipes_and_terminates_descendant() {
    let temp = tempfile::tempdir().unwrap();
    let account_home = temp.path().join("account-home");
    let fake_claude = temp.path().join("backgrounding-claude");
    let descendant_pid = temp.path().join("descendant.pid");
    let binary = Path::new(env!("CARGO_BIN_EXE_claude-account"));

    fs::write(
        &fake_claude,
        format!(
            "#!/bin/sh\n\
             if [ \"$1\" = \"--version\" ]; then\n\
               printf '2.1.144 (Claude Code)\\n'\n\
               /bin/sleep 60 2>/dev/null &\n\
               printf '%s\\n' \"$!\" > '{}'\n\
               exit 0\n\
             fi\n\
             exit 0\n",
            descendant_pid.display()
        ),
    )
    .unwrap();
    fs::set_permissions(&fake_claude, fs::Permissions::from_mode(0o755)).unwrap();

    let mut descendant_cleanup = ProcessCleanupGuard::new(descendant_pid.clone());
    let (output, elapsed) = invoke_bounded(
        binary,
        &account_home,
        &["install", "--real", fake_claude.to_str().unwrap()],
        Duration::from_secs(5),
    );

    assert!(!output.status.success());
    assert!(
        elapsed < Duration::from_secs(5),
        "version probe exceeded its bounded window: {elapsed:?}"
    );
    let error = String::from_utf8(output.stderr).unwrap();
    assert!(
        error.contains("timed out querying Claude Code version"),
        "{error}"
    );
    assert!(error.contains("2.1.144 or later"), "{error}");

    let pid = descendant_cleanup.pid();
    assert!(
        wait_until(Duration::from_secs(1), || !process_is_running(pid)),
        "version probe descendant {pid} remained alive after timeout"
    );
    descendant_cleanup.disarm();
}

#[cfg(target_os = "macos")]
#[test]
fn old_claude_is_rejected_before_every_credential_path() {
    let temp = tempfile::tempdir().unwrap();
    let account_home = temp.path().join("account-home");
    let fake_claude = temp.path().join("old-claude");
    let calls = temp.path().join("calls.log");
    let binary = Path::new(env!("CARGO_BIN_EXE_claude-account"));
    let shim = seed_installed_profile(&account_home, binary, &fake_claude, "work");

    fs::write(
        &fake_claude,
        format!(
            "#!/bin/sh\n\
             printf '%s\\n' \"$*\" >> '{}'\n\
             if [ \"$1\" = \"--version\" ]; then\n\
               printf '2.1.143 (Claude Code)\\n'\n\
             fi\n\
             exit 0\n",
            calls.display()
        ),
    )
    .unwrap();
    fs::set_permissions(&fake_claude, fs::Permissions::from_mode(0o755)).unwrap();

    for arguments in [
        &["account", "add", "personal"][..],
        &["forwarded", "command"][..],
        &["account", "remove", "work", "--force"][..],
    ] {
        let output = invoke(&shim, &account_home, arguments, &[]);
        assert!(
            !output.status.success(),
            "old Claude unexpectedly ran: {}",
            arguments.join(" ")
        );
        let error = String::from_utf8(output.stderr).unwrap();
        assert!(error.contains("2.1.144 or later"), "{error}");
    }

    let logged_calls = fs::read_to_string(calls).unwrap();
    assert_eq!(
        logged_calls.lines().collect::<Vec<_>>(),
        vec!["--version", "--version", "--version"]
    );
}

#[cfg(target_os = "macos")]
#[test]
fn managed_children_force_profile_scoped_secure_storage() {
    let temp = tempfile::tempdir().unwrap();
    let account_home = temp.path().join("account-home");
    let fake_claude = temp.path().join("real-claude");
    let calls = temp.path().join("calls.log");
    let inherited_shared_dir = temp.path().join("shared-secure-storage");
    let binary = Path::new(env!("CARGO_BIN_EXE_claude-account"));

    fs::write(
        &fake_claude,
        format!(
            "#!/bin/sh\n\
             if [ \"$1\" = \"--version\" ]; then\n\
               printf '2.1.144 (Claude Code)\\n'\n\
               exit 0\n\
             fi\n\
             printf '%s|%s|%s\\n' \"$CLAUDE_CONFIG_DIR\" \"$CLAUDE_SECURESTORAGE_CONFIG_DIR\" \"$*\" >> '{}'\n\
             if [ \"$1 $2 $3\" = \"auth status --json\" ]; then\n\
               printf '{{\"loggedIn\":true}}\\n'\n\
             fi\n\
             exit 0\n",
            calls.display()
        ),
    )
    .unwrap();
    fs::set_permissions(&fake_claude, fs::Permissions::from_mode(0o755)).unwrap();

    run(
        binary,
        &account_home,
        &["install", "--real", fake_claude.to_str().unwrap()],
    );
    let shim = account_home.join("bin/claude");
    let shared = inherited_shared_dir.to_str().unwrap();
    let preserve_and_shared = [
        ("CLAUDE_ACCOUNT_PRESERVE_AUTH_ENV", "1"),
        ("CLAUDE_SECURESTORAGE_CONFIG_DIR", shared),
    ];
    run_with_environment(
        &shim,
        &account_home,
        &["account", "add", "work"],
        &preserve_and_shared,
    );
    run_with_environment(
        &shim,
        &account_home,
        &["forwarded", "command"],
        &[
            ("CLAUDE_ACCOUNT_PRESERVE_AUTH_ENV", "1"),
            ("CLAUDE_SECURESTORAGE_CONFIG_DIR", ""),
        ],
    );
    run_with_environment(
        &shim,
        &account_home,
        &["account", "remove", "work", "--force"],
        &preserve_and_shared,
    );

    let profile_dir = account_home.join("profiles/work");
    let expected = profile_dir.to_str().unwrap();
    let logged_calls = fs::read_to_string(calls).unwrap();
    assert_eq!(
        logged_calls.lines().collect::<Vec<_>>(),
        vec![
            format!("{expected}|{expected}|auth login"),
            format!("{expected}|{expected}|auth status --json"),
            format!("{expected}|{expected}|forwarded command"),
            format!("{expected}|{expected}|auth logout"),
        ]
    );
}

#[cfg(target_os = "macos")]
#[test]
fn concurrent_case_variant_adds_start_only_one_login() {
    let temp = tempfile::tempdir().unwrap();
    let account_home = temp.path().join("account-home");
    let fake_claude = temp.path().join("real-claude");
    let login_calls = temp.path().join("login-calls.log");
    let first_login_started = temp.path().join("first-login-started");
    let release_login = temp.path().join("release-login");
    let binary = Path::new(env!("CARGO_BIN_EXE_claude-account"));

    fs::write(
        &fake_claude,
        format!(
            "#!/bin/sh\n\
             if [ \"$1\" = \"--version\" ]; then\n\
               printf '2.1.144 (Claude Code)\\n'\n\
               exit 0\n\
             fi\n\
             if [ \"$1 $2\" = \"auth login\" ]; then\n\
               printf '%s\\n' \"$CLAUDE_CONFIG_DIR\" >> '{}'\n\
               : > '{}'\n\
               attempts=0\n\
               while [ ! -e '{}' ] && [ \"$attempts\" -lt 500 ]; do\n\
                 attempts=$((attempts + 1))\n\
                 sleep 0.01\n\
               done\n\
               [ -e '{}' ] || exit 70\n\
               exit 0\n\
             fi\n\
             if [ \"$1 $2 $3\" = \"auth status --json\" ]; then\n\
               printf '{{\"loggedIn\":true}}\\n'\n\
             fi\n\
             exit 0\n",
            login_calls.display(),
            first_login_started.display(),
            release_login.display(),
            release_login.display()
        ),
    )
    .unwrap();
    fs::set_permissions(&fake_claude, fs::Permissions::from_mode(0o755)).unwrap();

    run(
        binary,
        &account_home,
        &["install", "--real", fake_claude.to_str().unwrap()],
    );

    let first = Command::new(binary)
        .env("CLAUDE_ACCOUNT_HOME", &account_home)
        .env("ANTHROPIC_API_KEY", "must-not-leak")
        .args(["account", "add", "Work"])
        .stdout(Stdio::piped())
        .stderr(Stdio::piped())
        .spawn()
        .unwrap();
    let first = ChildCleanupGuard::new(first);
    let mut login_release = FileReleaseGuard::new(release_login.clone());
    assert!(
        wait_until(Duration::from_secs(2), || first_login_started.exists()),
        "first add did not reach auth login"
    );

    let reservation_file = account_home.join("profile-reservations/work.lock");
    assert_exclusively_locked(&reservation_file);

    let second = Command::new(binary)
        .env("CLAUDE_ACCOUNT_HOME", &account_home)
        .env("ANTHROPIC_API_KEY", "must-not-leak")
        .args(["account", "add", "work"])
        .stdout(Stdio::piped())
        .stderr(Stdio::piped())
        .spawn()
        .unwrap();
    let second = ChildCleanupGuard::new(second);

    login_release.release();
    let first_output = first.wait_with_output_bounded(Duration::from_secs(3));
    let second_output = second.wait_with_output_bounded(Duration::from_secs(3));

    let logged_logins = fs::read_to_string(&login_calls).unwrap();
    assert_eq!(
        logged_logins.lines().collect::<Vec<_>>(),
        vec![account_home.join("profiles/Work").to_str().unwrap()]
    );
    assert!(
        first_output.status.success(),
        "first add failed: {}",
        String::from_utf8_lossy(&first_output.stderr)
    );
    assert!(!second_output.status.success());
    let second_error = String::from_utf8(second_output.stderr).unwrap();
    assert!(
        second_error.contains("differs only by letter case"),
        "{second_error}"
    );
    assert!(
        reservation_file.is_file(),
        "reservation file was removed after add completed"
    );

    let profiles = run(binary, &account_home, &["account", "list"]);
    assert_eq!(String::from_utf8(profiles.stdout).unwrap().trim(), "* Work");
}

#[cfg(target_os = "macos")]
fn assert_exclusively_locked(path: &Path) {
    let file = OpenOptions::new()
        .read(true)
        .write(true)
        .open(path)
        .unwrap_or_else(|error| panic!("failed to open reservation {}: {error}", path.display()));
    let result = unsafe { flock(file.as_raw_fd(), LOCK_EX | LOCK_NB) };
    assert_eq!(result, -1, "reservation {} was not locked", path.display());
    assert_eq!(
        std::io::Error::last_os_error().kind(),
        ErrorKind::WouldBlock,
        "reservation {} failed for an unexpected reason",
        path.display()
    );
    assert_eq!(
        fs::metadata(path).unwrap().permissions().mode() & 0o777,
        0o600
    );
    assert_eq!(
        fs::metadata(path.parent().unwrap())
            .unwrap()
            .permissions()
            .mode()
            & 0o777,
        0o700
    );
}

#[cfg(target_os = "macos")]
#[test]
fn add_login_allows_unrelated_state_updates_and_merges_them() {
    let temp = tempfile::tempdir().unwrap();
    let account_home = temp.path().join("account-home");
    let initial_claude = temp.path().join("initial-claude");
    let replacement_claude = temp.path().join("replacement-claude");
    let login_started = temp.path().join("login-started");
    let release_login = temp.path().join("release-login");
    let binary = Path::new(env!("CARGO_BIN_EXE_claude-account"));

    fs::write(
        &initial_claude,
        format!(
            "#!/bin/sh\n\
             if [ \"$1\" = \"--version\" ]; then\n\
               printf '2.1.144 (Claude Code)\\n'\n\
               exit 0\n\
             fi\n\
             if [ \"$1 $2\" = \"auth login\" ]; then\n\
               : > '{}'\n\
               attempts=0\n\
               while [ ! -e '{}' ] && [ \"$attempts\" -lt 500 ]; do\n\
                 attempts=$((attempts + 1))\n\
                 sleep 0.01\n\
               done\n\
               [ -e '{}' ] || exit 70\n\
               exit 0\n\
             fi\n\
             if [ \"$1 $2 $3\" = \"auth status --json\" ]; then\n\
               printf '{{\"loggedIn\":true}}\\n'\n\
             fi\n\
             exit 0\n",
            login_started.display(),
            release_login.display(),
            release_login.display()
        ),
    )
    .unwrap();
    fs::write(
        &replacement_claude,
        "#!/bin/sh\n\
         if [ \"$1\" = \"--version\" ]; then\n\
           printf '2.1.144 (Claude Code)\\n'\n\
         fi\n\
         exit 0\n",
    )
    .unwrap();
    for fake in [&initial_claude, &replacement_claude] {
        fs::set_permissions(fake, fs::Permissions::from_mode(0o755)).unwrap();
    }

    run(
        binary,
        &account_home,
        &["install", "--real", initial_claude.to_str().unwrap()],
    );
    let work_dir = account_home.join("profiles/work");
    let personal_dir = account_home.join("profiles/personal");
    fs::create_dir_all(&work_dir).unwrap();
    fs::create_dir_all(&personal_dir).unwrap();
    let state_file = account_home.join("state.json");
    let mut seeded: serde_json::Value =
        serde_json::from_slice(&fs::read(&state_file).unwrap()).unwrap();
    seeded["active"] = serde_json::json!("work");
    seeded["profiles"] = serde_json::json!({
        "personal": { "config_dir": personal_dir, "created_at": 0 },
        "work": { "config_dir": work_dir, "created_at": 0 }
    });
    fs::write(&state_file, serde_json::to_vec_pretty(&seeded).unwrap()).unwrap();

    let add = Command::new(binary)
        .env("CLAUDE_ACCOUNT_HOME", &account_home)
        .env("ANTHROPIC_API_KEY", "must-not-leak")
        .args(["account", "add", "new"])
        .stdout(Stdio::piped())
        .stderr(Stdio::piped())
        .spawn()
        .unwrap();
    let add = ChildCleanupGuard::new(add);
    let mut login_release = FileReleaseGuard::new(release_login);
    assert!(
        wait_until(Duration::from_secs(2), || login_started.exists()),
        "add did not reach auth login"
    );

    let (use_output, _) = invoke_bounded(
        binary,
        &account_home,
        &["account", "use", "personal"],
        Duration::from_secs(2),
    );
    assert!(
        use_output.status.success(),
        "account use failed: {}",
        String::from_utf8_lossy(&use_output.stderr)
    );
    let (install_output, _) = invoke_bounded(
        binary,
        &account_home,
        &["install", "--real", replacement_claude.to_str().unwrap()],
        Duration::from_secs(3),
    );
    assert!(
        install_output.status.success(),
        "concurrent install failed: {}",
        String::from_utf8_lossy(&install_output.stderr)
    );

    login_release.release();
    let add_output = add.wait_with_output_bounded(Duration::from_secs(3));
    assert!(
        add_output.status.success(),
        "add failed: {}",
        String::from_utf8_lossy(&add_output.stderr)
    );

    let final_state: serde_json::Value =
        serde_json::from_slice(&fs::read(state_file).unwrap()).unwrap();
    assert_eq!(final_state["active"], "personal");
    assert!(final_state["profiles"].get("work").is_some());
    assert!(final_state["profiles"].get("personal").is_some());
    assert!(final_state["profiles"].get("new").is_some());
    assert_eq!(
        final_state["real_claude"],
        serde_json::json!(replacement_claude)
    );
}

#[cfg(target_os = "macos")]
#[test]
fn remove_purge_serializes_case_variant_add_until_deletion_finishes() {
    let temp = tempfile::tempdir().unwrap();
    let account_home = temp.path().join("account-home");
    let fake_claude = temp.path().join("real-claude");
    let remove_started = temp.path().join("remove-started");
    let release_remove = temp.path().join("release-remove");
    let login_started = temp.path().join("login-started");
    let events = temp.path().join("events.log");
    let binary = Path::new(env!("CARGO_BIN_EXE_claude-account"));

    fs::write(
        &fake_claude,
        format!(
            "#!/bin/sh\n\
             if [ \"$1\" = \"--version\" ]; then\n\
               printf '2.1.144 (Claude Code)\\n'\n\
               exit 0\n\
             fi\n\
             if [ \"$1 $2\" = \"auth logout\" ]; then\n\
               printf 'logout\\n' >> '{}'\n\
               : > '{}'\n\
               attempts=0\n\
               while [ ! -e '{}' ] && [ \"$attempts\" -lt 500 ]; do\n\
                 attempts=$((attempts + 1))\n\
                 sleep 0.01\n\
               done\n\
               [ -e '{}' ] || exit 70\n\
               exit 0\n\
             fi\n\
             if [ \"$1 $2\" = \"auth login\" ]; then\n\
               printf 'login\\n' >> '{}'\n\
               : > '{}'\n\
               exit 0\n\
             fi\n\
             if [ \"$1 $2 $3\" = \"auth status --json\" ]; then\n\
               printf '{{\"loggedIn\":true}}\\n'\n\
             fi\n\
             exit 0\n",
            events.display(),
            remove_started.display(),
            release_remove.display(),
            release_remove.display(),
            events.display(),
            login_started.display()
        ),
    )
    .unwrap();
    fs::set_permissions(&fake_claude, fs::Permissions::from_mode(0o755)).unwrap();

    let shim = seed_installed_profile(&account_home, binary, &fake_claude, "Work");
    let old_data = account_home.join("profiles/Work/old-data");
    fs::write(&old_data, b"remove me\n").unwrap();

    let removing = Command::new(&shim)
        .env("CLAUDE_ACCOUNT_HOME", &account_home)
        .args(["account", "remove", "Work", "--force", "--purge", "--yes"])
        .stdout(Stdio::piped())
        .stderr(Stdio::piped())
        .spawn()
        .unwrap();
    let removing = ChildCleanupGuard::new(removing);
    let mut remove_release = FileReleaseGuard::new(release_remove);
    assert!(
        wait_until(Duration::from_secs(2), || remove_started.exists()),
        "remove did not reach logout"
    );

    let reservation_file = account_home.join("profile-reservations/work.lock");
    assert_exclusively_locked(&reservation_file);

    let adding = Command::new(&shim)
        .env("CLAUDE_ACCOUNT_HOME", &account_home)
        .args(["account", "add", "work"])
        .stdout(Stdio::piped())
        .stderr(Stdio::piped())
        .spawn()
        .unwrap();
    let mut adding = ChildCleanupGuard::new(adding);
    std::thread::sleep(Duration::from_millis(100));
    assert!(
        adding.try_wait().unwrap().is_none(),
        "case-variant add did not wait for removal"
    );
    assert!(
        !login_started.exists(),
        "case-variant add reached login before removal finished"
    );

    remove_release.release();
    let remove_output = removing.wait_with_output_bounded(Duration::from_secs(3));
    assert!(
        remove_output.status.success(),
        "remove failed: {}",
        String::from_utf8_lossy(&remove_output.stderr)
    );
    let add_output = adding.wait_with_output_bounded(Duration::from_secs(3));
    assert!(
        add_output.status.success(),
        "add failed: {}",
        String::from_utf8_lossy(&add_output.stderr)
    );

    assert_eq!(fs::read_to_string(&events).unwrap(), "logout\nlogin\n");
    assert!(!old_data.exists(), "purge left old profile data behind");
    assert!(login_started.exists());
    let state: serde_json::Value =
        serde_json::from_slice(&fs::read(account_home.join("state.json")).unwrap()).unwrap();
    assert_eq!(state["active"], "work");
    assert!(state["profiles"].get("Work").is_none());
    assert!(state["profiles"].get("work").is_some());
}

#[cfg(target_os = "macos")]
#[test]
fn legacy_case_collision_fails_closed_until_explicit_resolution() {
    let temp = tempfile::tempdir().unwrap();
    let account_home = temp.path().join("account-home");
    let fake_claude = temp.path().join("real-claude");
    let calls = temp.path().join("calls.log");
    let binary = Path::new(env!("CARGO_BIN_EXE_claude-account"));
    let shim = seed_legacy_case_collision(&account_home, binary, &fake_claude, &calls, "work");
    let preserved_data = account_home.join("profiles/Work/preserve-me");

    for arguments in [
        &["account", "list"][..],
        &["account", "current"][..],
        &["account", "use", "Work"][..],
        &["account", "add", "personal"][..],
        &["account", "remove", "work", "--force"][..],
        &["forwarded", "command"][..],
    ] {
        let output = invoke(&shim, &account_home, arguments, &[]);
        assert!(
            !output.status.success(),
            "case-colliding state unexpectedly allowed: {}",
            arguments.join(" ")
        );
        let error = String::from_utf8(output.stderr).unwrap();
        assert!(
            error.contains("claude account resolve-case-collision"),
            "{error}"
        );
    }
    assert!(!account_home.join("profiles/personal").exists());
    assert!(!calls.exists(), "normal commands invoked fake Claude");

    let recovery = run(
        &shim,
        &account_home,
        &["account", "resolve-case-collision", "work"],
    );
    let recovery_output = String::from_utf8(recovery.stdout).unwrap();
    assert!(
        recovery_output.contains("Local data and credentials were preserved"),
        "{recovery_output}"
    );
    assert!(
        recovery_output.contains("`Work` remains registered"),
        "{recovery_output}"
    );
    assert!(
        recovery_output.contains("claude account use Work"),
        "{recovery_output}"
    );
    assert_eq!(fs::read_to_string(&preserved_data).unwrap(), "keep\n");
    assert!(!calls.exists(), "recovery invoked fake Claude");

    let state: serde_json::Value =
        serde_json::from_slice(&fs::read(account_home.join("state.json")).unwrap()).unwrap();
    assert!(state["profiles"].get("work").is_none());
    assert!(state["profiles"].get("Work").is_some());
    assert!(state["active"].is_null());

    let profiles = run(&shim, &account_home, &["account", "list"]);
    assert_eq!(String::from_utf8(profiles.stdout).unwrap(), "  Work\n");
    run(&shim, &account_home, &["account", "use", "Work"]);
    let current = run(&shim, &account_home, &["account", "current"]);
    assert_eq!(String::from_utf8(current.stdout).unwrap().trim(), "Work");
    assert!(
        !calls.exists(),
        "post-recovery state access invoked fake Claude"
    );
}

#[cfg(target_os = "macos")]
#[test]
fn resolve_case_collision_preserves_a_different_active_profile() {
    let temp = tempfile::tempdir().unwrap();
    let account_home = temp.path().join("account-home");
    let fake_claude = temp.path().join("real-claude");
    let calls = temp.path().join("calls.log");
    let binary = Path::new(env!("CARGO_BIN_EXE_claude-account"));
    seed_legacy_case_collision(&account_home, binary, &fake_claude, &calls, "Work");

    let recovery = run(binary, &account_home, &["resolve-case-collision", "work"]);

    let output = String::from_utf8(recovery.stdout).unwrap();
    assert!(output.contains("`Work` remains active"), "{output}");
    let state: serde_json::Value =
        serde_json::from_slice(&fs::read(account_home.join("state.json")).unwrap()).unwrap();
    assert_eq!(state["active"], "Work");
    assert!(state["profiles"].get("work").is_none());
    assert!(state["profiles"].get("Work").is_some());
    assert!(!calls.exists(), "recovery invoked fake Claude");
    assert_eq!(
        fs::read_to_string(account_home.join("profiles/Work/preserve-me")).unwrap(),
        "keep\n"
    );
}

#[cfg(target_os = "macos")]
#[test]
fn resolve_case_collision_refuses_a_non_colliding_profile() {
    let temp = tempfile::tempdir().unwrap();
    let account_home = temp.path().join("account-home");
    let fake_claude = temp.path().join("real-claude");
    let binary = Path::new(env!("CARGO_BIN_EXE_claude-account"));
    seed_installed_profile(&account_home, binary, &fake_claude, "work");

    let output = invoke(
        binary,
        &account_home,
        &["resolve-case-collision", "work"],
        &[],
    );

    assert!(!output.status.success());
    let error = String::from_utf8(output.stderr).unwrap();
    assert!(
        error.contains("does not have a case-colliding sibling"),
        "{error}"
    );
    let state: serde_json::Value =
        serde_json::from_slice(&fs::read(account_home.join("state.json")).unwrap()).unwrap();
    assert!(state["profiles"].get("work").is_some());
    assert_eq!(state["active"], "work");
    assert!(account_home.join("profiles/work").is_dir());
}

fn wait_until(timeout: Duration, predicate: impl Fn() -> bool) -> bool {
    let started = Instant::now();
    while started.elapsed() < timeout {
        if predicate() {
            return true;
        }
        std::thread::sleep(Duration::from_millis(10));
    }
    predicate()
}

#[cfg(target_os = "macos")]
fn invoke_bounded(
    program: &Path,
    account_home: &Path,
    arguments: &[&str],
    timeout: Duration,
) -> (Output, Duration) {
    let child = Command::new(program)
        .env("CLAUDE_ACCOUNT_HOME", account_home)
        .env("ANTHROPIC_API_KEY", "must-not-leak")
        .args(arguments)
        .stdout(Stdio::piped())
        .stderr(Stdio::piped())
        .spawn()
        .unwrap();
    let mut child = ChildCleanupGuard::new(child);
    let started = Instant::now();
    let completed = loop {
        if child.try_wait().unwrap().is_some() {
            break true;
        }
        if started.elapsed() >= timeout {
            break false;
        }
        std::thread::sleep(Duration::from_millis(10));
    };
    let elapsed = started.elapsed();

    assert!(
        completed,
        "command did not terminate within {timeout:?}; cleanup guard terminated it"
    );

    (child.wait_with_output(), elapsed)
}

struct ChildCleanupGuard {
    child: Option<Child>,
}

impl ChildCleanupGuard {
    fn new(child: Child) -> Self {
        Self { child: Some(child) }
    }

    fn try_wait(&mut self) -> std::io::Result<Option<std::process::ExitStatus>> {
        self.child.as_mut().unwrap().try_wait()
    }

    #[cfg(target_os = "macos")]
    fn wait_with_output(mut self) -> Output {
        self.child.take().unwrap().wait_with_output().unwrap()
    }

    fn wait_with_output_bounded(mut self, timeout: Duration) -> Output {
        let started = Instant::now();
        while self.try_wait().unwrap().is_none() {
            assert!(
                started.elapsed() < timeout,
                "child did not terminate within {timeout:?}; cleanup guard terminated it"
            );
            std::thread::sleep(Duration::from_millis(10));
        }
        self.child.take().unwrap().wait_with_output().unwrap()
    }
}

impl Drop for ChildCleanupGuard {
    fn drop(&mut self) {
        if let Some(child) = self.child.as_mut() {
            let _ = child.kill();
            let _ = child.wait();
        }
    }
}

struct FileReleaseGuard {
    path: PathBuf,
    released: bool,
}

impl FileReleaseGuard {
    fn new(path: PathBuf) -> Self {
        Self {
            path,
            released: false,
        }
    }

    fn release(&mut self) {
        fs::write(&self.path, b"release\n").unwrap();
        self.released = true;
    }
}

impl Drop for FileReleaseGuard {
    fn drop(&mut self) {
        if !self.released {
            let _ = fs::write(&self.path, b"release\n");
        }
    }
}

#[cfg(target_os = "macos")]
struct ProcessCleanupGuard {
    pid_file: PathBuf,
    pid: Option<u32>,
    armed: bool,
}

#[cfg(target_os = "macos")]
impl ProcessCleanupGuard {
    fn new(pid_file: PathBuf) -> Self {
        Self {
            pid_file,
            pid: None,
            armed: true,
        }
    }

    fn pid(&mut self) -> u32 {
        if let Some(pid) = self.pid {
            return pid;
        }

        let pid = self
            .wait_for_recorded_pid(Duration::from_secs(1))
            .unwrap_or_else(|| {
                panic!(
                    "process did not record a valid pid in {}",
                    self.pid_file.display()
                )
            });
        self.pid = Some(pid);
        pid
    }

    fn wait_for_recorded_pid(&self, timeout: Duration) -> Option<u32> {
        let started = Instant::now();
        loop {
            if let Some(pid) = fs::read_to_string(&self.pid_file)
                .ok()
                .and_then(|value| value.trim().parse().ok())
            {
                return Some(pid);
            }
            if started.elapsed() >= timeout {
                return None;
            }
            std::thread::sleep(Duration::from_millis(10));
        }
    }

    fn disarm(&mut self) {
        self.armed = false;
    }
}

#[cfg(target_os = "macos")]
impl Drop for ProcessCleanupGuard {
    fn drop(&mut self) {
        if !self.armed {
            return;
        }

        let pid = self
            .pid
            .or_else(|| self.wait_for_recorded_pid(Duration::from_millis(250)));
        if let Some(pid) = pid {
            let _ = Command::new("/bin/kill")
                .args(["-KILL", &pid.to_string()])
                .stdout(Stdio::null())
                .stderr(Stdio::null())
                .status();
            let _ = wait_until(Duration::from_secs(1), || !process_is_running(pid));
        }
    }
}

#[cfg(target_os = "macos")]
fn process_is_running(pid: u32) -> bool {
    Command::new("/bin/kill")
        .args(["-0", &pid.to_string()])
        .stdout(Stdio::null())
        .stderr(Stdio::null())
        .status()
        .map(|status| status.success())
        .unwrap_or(false)
}

#[cfg(target_os = "macos")]
fn seed_installed_profile(
    account_home: &Path,
    binary: &Path,
    fake_claude: &Path,
    profile_name: &str,
) -> std::path::PathBuf {
    let shim = account_home.join("bin/claude");
    let profile_dir = account_home.join("profiles").join(profile_name);
    fs::create_dir_all(shim.parent().unwrap()).unwrap();
    fs::create_dir_all(&profile_dir).unwrap();
    symlink(binary, &shim).unwrap();
    let mut profiles = serde_json::Map::new();
    profiles.insert(
        profile_name.to_owned(),
        serde_json::json!({
            "config_dir": profile_dir,
            "created_at": 0
        }),
    );
    let state = serde_json::json!({
        "version": 1,
        "active": profile_name,
        "real_claude": fake_claude,
        "profiles": profiles
    });
    fs::write(
        account_home.join("state.json"),
        serde_json::to_vec_pretty(&state).unwrap(),
    )
    .unwrap();
    shim
}

#[cfg(target_os = "macos")]
fn seed_legacy_case_collision(
    account_home: &Path,
    binary: &Path,
    fake_claude: &Path,
    calls: &Path,
    active_profile: &str,
) -> std::path::PathBuf {
    let shim = account_home.join("bin/claude");
    let work_upper = account_home.join("profiles/Work");
    let work_lower = account_home.join("profiles/work");
    fs::create_dir_all(shim.parent().unwrap()).unwrap();
    fs::create_dir_all(&work_upper).unwrap();
    fs::write(work_upper.join("preserve-me"), "keep\n").unwrap();
    symlink(binary, &shim).unwrap();
    fs::write(
        fake_claude,
        format!(
            "#!/bin/sh\nprintf '%s\\n' \"$*\" >> '{}'\nexit 89\n",
            calls.display()
        ),
    )
    .unwrap();
    fs::set_permissions(fake_claude, fs::Permissions::from_mode(0o755)).unwrap();
    let state = serde_json::json!({
        "version": 1,
        "active": active_profile,
        "real_claude": fake_claude,
        "profiles": {
            "Work": {
                "config_dir": work_upper,
                "created_at": 0
            },
            "work": {
                "config_dir": work_lower,
                "created_at": 0
            }
        }
    });
    fs::write(
        account_home.join("state.json"),
        serde_json::to_vec_pretty(&state).unwrap(),
    )
    .unwrap();
    shim
}


fn write_fake_claude_script(path: &Path) {
    fs::write(
        path,
        "#!/bin/sh\n\
         if [ \"$1\" = \"--version\" ]; then\n\
           printf '2.1.144 (Claude Code)\\n'\n\
           exit 0\n\
         fi\n\
         if [ \"$1 $2 $3\" = \"auth status --json\" ]; then\n\
           printf '{\"loggedIn\":true,\"authMethod\":\"oauth\",\"subscriptionType\":\"max\",\"loginExpiresAt\":\"2099-01-01T00:00:00Z\",\"accessToken\":\"must-not-appear\",\"email\":\"hidden@example.invalid\"}\\n'\n\
           exit 0\n\
         fi\n\
         if [ \"$1\" = \"auth\" ]; then exit 0; fi\n\
         printf 'exec-ok:%s\\n' \"$*\"\n",
    )
    .unwrap();
    fs::set_permissions(path, fs::Permissions::from_mode(0o755)).unwrap();
}

#[test]
fn concurrent_failover_cas_storm_switches_once() {
    let temp = tempfile::tempdir().unwrap();
    let account_home = temp.path().join("account-home");
    let fake_claude = temp.path().join("real-claude");
    let binary = Path::new(env!("CARGO_BIN_EXE_claude-account"));
    write_fake_claude_script(&fake_claude);

    run(
        binary,
        &account_home,
        &["install", "--real", fake_claude.to_str().unwrap()],
    );
    run(binary, &account_home, &["add", "a"]);
    run(binary, &account_home, &["add", "b"]);
    run(binary, &account_home, &["add", "c"]);

    // Spawn 8 parallel failover --if-active a --for 5h --json processes.
    let mut children: Vec<Child> = Vec::new();
    for _ in 0..8 {
        let child = Command::new(binary)
            .env("CLAUDE_ACCOUNT_HOME", &account_home)
            .args(["failover", "--if-active", "a", "--for", "5h", "--json"])
            .stdout(Stdio::piped())
            .stderr(Stdio::piped())
            .spawn()
            .unwrap();
        children.push(child);
    }

    let mut succeeded = 0usize;
    let mut cas_mismatches = 0usize;
    for child in children {
        let output = child.wait_with_output().unwrap();
        let code = output.status.code().unwrap_or(-1);
        let parsed: serde_json::Value = serde_json::from_slice(&output.stdout).unwrap_or_else(|e| {
            panic!(
                "expected JSON stdout (exit {code}): {e}\nstdout={}\nstderr={}",
                String::from_utf8_lossy(&output.stdout),
                String::from_utf8_lossy(&output.stderr)
            )
        });
        assert_eq!(parsed["schema_version"], 1);
        match code {
            0 => {
                succeeded += 1;
                assert_eq!(parsed["ok"], true);
                assert_eq!(parsed["command"], "failover");
                assert_eq!(parsed["data"]["from"], "a");
                assert_eq!(parsed["data"]["to"], "b");
            }
            4 => {
                cas_mismatches += 1;
                assert_eq!(parsed["ok"], false);
                assert_eq!(parsed["error"]["code"], "cas_mismatch");
            }
            other => panic!("unexpected exit code {other}: {parsed}"),
        }
    }

    assert_eq!(succeeded, 1, "exactly 1 worker should win CAS failover");
    assert_eq!(cas_mismatches, 7, "7 workers should hit exit 4 cas_mismatch");

    // Verify state.json is valid and `b` is active (never skipped to `c`).
    let state_json: serde_json::Value =
        serde_json::from_slice(&fs::read(account_home.join("state.json")).unwrap()).unwrap();
    assert_eq!(state_json["version"], 1);
    assert_eq!(state_json["active"], "b");
    assert!(state_json["profiles"]["a"]["cooldown"]["until"]
        .as_u64()
        .is_some());
}

#[test]
fn install_path_and_doctor_json_and_fix_oracle() {
    let temp = tempfile::tempdir().unwrap();
    let account_home = temp.path().join("account-home");
    let fake_claude = temp.path().join("real-claude");
    let binary = Path::new(env!("CARGO_BIN_EXE_claude-account"));
    write_fake_claude_script(&fake_claude);

    let install_out = run(
        binary,
        &account_home,
        &["install", "--real", fake_claude.to_str().unwrap(), "--json"],
    );
    let install_json: serde_json::Value = serde_json::from_slice(&install_out.stdout).unwrap();
    assert_eq!(install_json["ok"], true);
    assert_eq!(install_json["command"], "install");

    let bin_dir = account_home.join("bin");
    assert!(bin_dir.join("claude").is_symlink());
    assert!(bin_dir.join("claude-account").is_symlink());
    assert_eq!(
        fs::metadata(account_home.join("profiles"))
            .unwrap()
            .permissions()
            .mode()
            & 0o777,
        0o700
    );

    let existing_path = std::env::var("PATH").unwrap_or_default();
    let prepended_path = format!("{}:{existing_path}", bin_dir.display());

    // Healthy doctor --json oracle with <home>/bin prepended to PATH.
    let doc_ok = run_with_environment(
        &bin_dir.join("claude-account"),
        &account_home,
        &["doctor", "--json"],
        &[("PATH", &prepended_path)],
    );
    let doc_json: serde_json::Value = serde_json::from_slice(&doc_ok.stdout).unwrap();
    assert_eq!(doc_json["ok"], true);
    assert_eq!(doc_json["data"]["healthy"], true);
    assert_eq!(doc_json["data"]["error_count"], 0);
    let checks = doc_json["data"]["checks"].as_array().unwrap();
    assert!(checks
        .iter()
        .any(|c| c["id"] == "path_precedence" && c["status"] == "ok"));

    // Introduce safe-to-fix drift: remove bin/claude-account, loosen profiles/ to 0755, add failed update marker.
    fs::remove_file(bin_dir.join("claude-account")).unwrap();
    fs::set_permissions(
        account_home.join("profiles"),
        fs::Permissions::from_mode(0o755),
    )
    .unwrap();
    fs::write(
        account_home.join(".last-update-result.json"),
        r#"{"success":false,"error":"simulated failure"}"#,
    )
    .unwrap();

    let doc_bad = invoke(
        binary,
        &account_home,
        &["doctor", "--json"],
        &[("PATH", &prepended_path)],
    );
    assert_eq!(doc_bad.status.code(), Some(5));
    let bad_json: serde_json::Value = serde_json::from_slice(&doc_bad.stdout).unwrap();
    assert_eq!(bad_json["ok"], false);
    assert_eq!(bad_json["error"]["code"], "doctor_errors");
    assert_eq!(bad_json["data"]["healthy"], false);

    // Run doctor --fix --json -> repairs symlink, permissions, and update marker; exits 0!
    let doc_fixed = run_with_environment(
        binary,
        &account_home,
        &["doctor", "--fix", "--json"],
        &[("PATH", &prepended_path)],
    );
    let fixed_json: serde_json::Value = serde_json::from_slice(&doc_fixed.stdout).unwrap();
    assert_eq!(fixed_json["ok"], true);
    assert_eq!(fixed_json["data"]["healthy"], true);
    assert!(fixed_json["data"]["fixed_count"].as_u64().unwrap() >= 3);
    assert!(bin_dir.join("claude-account").is_symlink());
    assert_eq!(
        fs::metadata(account_home.join("profiles"))
            .unwrap()
            .permissions()
            .mode()
            & 0o777,
        0o700
    );
    assert!(!account_home.join(".last-update-result.json").exists());
}

#[test]
fn passive_jsonl_rate_limit_drives_status_and_automatic_failover() {
    let temp = tempfile::tempdir().unwrap();
    let account_home = temp.path().join("account-home");
    let fake_claude = temp.path().join("real-claude");
    let binary = Path::new(env!("CARGO_BIN_EXE_claude-account"));
    write_fake_claude_script(&fake_claude);

    run(
        binary,
        &account_home,
        &["install", "--real", fake_claude.to_str().unwrap()],
    );
    run(binary, &account_home, &["add", "alpha"]);
    run(binary, &account_home, &["add", "beta"]);

    // Seed an anonymized future weekly rate_limit record inside alpha's local JSONL.
    let project_dir = account_home.join("profiles/alpha/projects/sample");
    fs::create_dir_all(&project_dir).unwrap();
    fs::write(
        project_dir.join("session.jsonl"),
        concat!(
            r#"{"type":"assistant","error":"rate_limit","isApiErrorMessage":true,"#,
            r#""timestamp":"2099-05-10T09:00:00Z","sessionId":"sess-99","cwd":"/workspace/sample","gitBranch":"main","#,
            r#""message":{"model":"<synthetic>","content":[{"type":"text","text":"You've hit your weekly limit · resets May 17, 2099 at 1:00 PM (UTC)"}]}}"#,
            "\n"
        ),
    )
    .unwrap();

    let st = run(binary, &account_home, &["status", "--json"]);
    let st_json: serde_json::Value = serde_json::from_slice(&st.stdout).unwrap();
    assert_eq!(st_json["data"]["active"], "alpha");
    assert_eq!(st_json["data"]["recommended"], "beta");
    let alpha_entry = st_json["data"]["profiles"]
        .as_array()
        .unwrap()
        .iter()
        .find(|p| p["name"] == "alpha")
        .unwrap();
    assert_eq!(alpha_entry["status"], "cooled_down");
    assert_eq!(alpha_entry["effective_cooldown"]["source"], "jsonl");
    assert_eq!(
        alpha_entry["effective_cooldown"]["until_rfc3339"],
        "2099-05-17T13:00:00Z"
    );

    // Failover without --for or --until automatically derives cooldown from JSONL!
    let fo = run(binary, &account_home, &["failover", "--json"]);
    let fo_json: serde_json::Value = serde_json::from_slice(&fo.stdout).unwrap();
    assert_eq!(fo_json["data"]["from"], "alpha");
    assert_eq!(fo_json["data"]["to"], "beta");
    assert_eq!(
        fo_json["data"]["cooldown_until_rfc3339"],
        "2099-05-17T13:00:00Z"
    );
}

#[test]
fn json_envelopes_exit_codes_exec_dry_run_handoffs_schedule_and_cooldown_crud() {
    let temp = tempfile::tempdir().unwrap();
    let account_home = temp.path().join("account-home");
    let fake_claude = temp.path().join("real-claude");
    let work_dir = temp.path().join("workspace");
    fs::create_dir_all(&work_dir).unwrap();
    let binary = Path::new(env!("CARGO_BIN_EXE_claude-account"));
    write_fake_claude_script(&fake_claude);

    run(
        binary,
        &account_home,
        &["install", "--real", fake_claude.to_str().unwrap()],
    );
    run(binary, &account_home, &["add", "alpha"]);
    run(binary, &account_home, &["add", "beta"]);

    // Global config timezone
    let cfg = run(
        binary,
        &account_home,
        &["config", "set", "--timezone", "UTC", "--json"],
    );
    let cfg_json: serde_json::Value = serde_json::from_slice(&cfg.stdout).unwrap();
    assert_eq!(cfg_json["data"]["timezone"], "UTC");

    // Schedule set / clear
    let sched = run(
        binary,
        &account_home,
        &[
            "schedule",
            "set",
            "alpha",
            "--weekly",
            "sunday 13:00",
            "--tz",
            "UTC",
            "--has-5h-window",
            "true",
            "--priority",
            "1",
            "--label",
            "Primary",
            "--json",
        ],
    );
    let sched_json: serde_json::Value = serde_json::from_slice(&sched.stdout).unwrap();
    assert_eq!(sched_json["data"]["label"], "Primary");
    assert_eq!(sched_json["data"]["priority"], 1);
    assert_eq!(
        sched_json["data"]["schedule"]["weekly_reset"]["weekday"],
        "sunday"
    );
    assert_eq!(sched_json["data"]["schedule"]["has_5h_window"], true);

    // Handoff CRUD
    let state_md = work_dir.join("STATE.md");
    let resume_md = work_dir.join("RESUME.md");
    run(
        binary,
        &account_home,
        &[
            "handoff",
            "set",
            "default",
            "--cwd",
            work_dir.to_str().unwrap(),
            "--state-file",
            state_md.to_str().unwrap(),
            "--resume-prompt",
            resume_md.to_str().unwrap(),
            "--launch-arg",
            "--verbose",
            "--json",
        ],
    );
    let show_h = run(
        binary,
        &account_home,
        &["handoff", "show", "default", "--json"],
    );
    let show_h_json: serde_json::Value = serde_json::from_slice(&show_h.stdout).unwrap();
    assert_eq!(
        show_h_json["data"]["handoff"]["cwd"],
        work_dir.to_str().unwrap()
    );
    assert_eq!(show_h_json["data"]["handoff"]["launch_args"][0], "--verbose");

    // Relative path rejected for handoff
    let bad_h = invoke(
        binary,
        &account_home,
        &["handoff", "set", "bad", "--cwd", "relative/path", "--json"],
        &[],
    );
    assert_eq!(bad_h.status.code(), Some(1));

    // Plain-text list and current remain 100% backward-compatible with schedules/handoffs present!
    let plain_list = String::from_utf8(run(binary, &account_home, &["list"]).stdout).unwrap();
    assert_eq!(plain_list, "* alpha\n  beta\n");
    let plain_current =
        String::from_utf8(run(binary, &account_home, &["current"]).stdout).unwrap();
    assert_eq!(plain_current, "alpha\n");

    // exec --dry-run --json does NOT mutate global active!
    let dry = run(
        binary,
        &account_home,
        &[
            "exec",
            "--profile",
            "beta",
            "--cwd",
            work_dir.to_str().unwrap(),
            "--resume",
            "sess-42",
            "--dry-run",
            "--json",
            "--",
            "--model",
            "sonnet",
        ],
    );
    let dry_json: serde_json::Value = serde_json::from_slice(&dry.stdout).unwrap();
    assert_eq!(dry_json["ok"], true);
    assert_eq!(dry_json["command"], "exec");
    assert_eq!(dry_json["data"]["profile"], "beta");
    assert_eq!(
        dry_json["data"]["argv"],
        serde_json::json!(["--resume", "sess-42", "--model", "sonnet"])
    );
    assert_eq!(
        dry_json["data"]["env_set"]["CLAUDE_CONFIG_DIR"],
        account_home.join("profiles/beta").to_str().unwrap()
    );
    assert!(dry_json["data"]["env_unset"]
        .as_array()
        .unwrap()
        .iter()
        .any(|v| v == "ANTHROPIC_API_KEY"));
    // Active is still alpha!
    let still_alpha = String::from_utf8(run(binary, &account_home, &["current"]).stdout).unwrap();
    assert_eq!(still_alpha.trim(), "alpha");

    // env --sh emits POSIX single-quoted exports and unsets
    let env_sh =
        String::from_utf8(run(binary, &account_home, &["env", "beta", "--sh"]).stdout).unwrap();
    assert!(env_sh.contains("export CLAUDE_CONFIG_DIR='"));
    assert!(env_sh.contains("unset ANTHROPIC_API_KEY"));

    // status --verify-auth --json exposes ONLY allowlisted non-secret fields
    let st = run(
        binary,
        &account_home,
        &["status", "--verify-auth", "--json"],
    );
    let st_raw = String::from_utf8(st.stdout).unwrap();
    assert!(!st_raw.contains("must-not-appear"));
    assert!(!st_raw.contains("hidden@example.invalid"));
    let st_json: serde_json::Value = serde_json::from_str(&st_raw).unwrap();
    assert_eq!(st_json["data"]["profiles"][0]["auth"]["logged_in"], true);
    assert_eq!(st_json["data"]["profiles"][0]["auth"]["plan_tier"], "max");

    // Cooldown set/list/clear + exit 3 when all cooled down
    run(
        binary,
        &account_home,
        &[
            "cooldown",
            "set",
            "alpha",
            "--for",
            "2h",
            "--kind",
            "5h",
            "--reason",
            "limit hit",
            "--json",
        ],
    );
    run(
        binary,
        &account_home,
        &["cooldown", "set", "beta", "--for", "1h", "--json"],
    );

    let cd_list = run(binary, &account_home, &["cooldown", "list", "--json"]);
    let cd_list_json: serde_json::Value = serde_json::from_slice(&cd_list.stdout).unwrap();
    assert_eq!(
        cd_list_json["data"]["cooldowns"].as_array().unwrap().len(),
        2
    );

    // Recommend exits 3 when all eligible profiles are in cooldown, reporting beta as earliest next_available_profile.
    let rec_none = invoke(binary, &account_home, &["recommend", "--json"], &[]);
    assert_eq!(rec_none.status.code(), Some(3));
    let rec_none_json: serde_json::Value = serde_json::from_slice(&rec_none.stdout).unwrap();
    assert_eq!(rec_none_json["ok"], false);
    assert_eq!(rec_none_json["error"]["code"], "no_eligible_profile");
    assert_eq!(rec_none_json["data"]["next_available_profile"], "beta");
    assert!(rec_none_json["data"]["next_available_at"]
        .as_u64()
        .is_some());

    // Failover with no replacement still persists cooldown and exits 3!
    let fo_none = invoke(
        binary,
        &account_home,
        &["failover", "--from", "alpha", "--for", "3h", "--json"],
        &[],
    );
    assert_eq!(fo_none.status.code(), Some(3));
    let fo_none_json: serde_json::Value = serde_json::from_slice(&fo_none.stdout).unwrap();
    assert_eq!(fo_none_json["data"]["from"], "alpha");
    assert!(fo_none_json["data"]["to"].is_null());
    assert_eq!(fo_none_json["data"]["next_available_profile"], "beta");
    assert!(fo_none_json["data"]["handoffs"]["default"].is_object());

    // Usage error with --json exits 2 with JSON error envelope.
    let usage_err = invoke(binary, &account_home, &["--json", "cooldown", "set"], &[]);
    assert_eq!(usage_err.status.code(), Some(2));
    let usage_json: serde_json::Value = serde_json::from_slice(&usage_err.stdout).unwrap();
    assert_eq!(usage_json["ok"], false);
    assert_eq!(usage_json["error"]["code"], "usage_error");

    // Clean up cooldowns, schedule, handoff
    run(
        binary,
        &account_home,
        &["cooldown", "clear", "beta", "--json"],
    );
    run(
        binary,
        &account_home,
        &["schedule", "clear", "alpha", "--json"],
    );
    run(
        binary,
        &account_home,
        &["handoff", "remove", "default", "--json"],
    );
    let h_list = run(binary, &account_home, &["handoff", "list", "--json"]);
    let h_list_json: serde_json::Value = serde_json::from_slice(&h_list.stdout).unwrap();
    assert!(h_list_json["data"]["handoffs"]
        .as_object()
        .unwrap()
        .is_empty());
}
