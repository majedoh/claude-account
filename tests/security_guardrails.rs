use std::fs;
use std::path::Path;

fn repo_root() -> &'static Path {
    Path::new(env!("CARGO_MANIFEST_DIR"))
}

fn collect_rs_files(dir: &Path) -> Vec<std::path::PathBuf> {
    let mut files = Vec::new();
    for entry in fs::read_dir(dir).expect("read src dir") {
        let path = entry.expect("dir entry").path();
        if path.is_dir() {
            files.extend(collect_rs_files(&path));
        } else if path.extension().and_then(|e| e.to_str()) == Some("rs") {
            files.push(path);
        }
    }
    files.sort();
    files
}

#[test]
fn cargo_toml_keeps_strict_zero_new_runtime_dependencies() {
    let cargo_toml = fs::read_to_string(repo_root().join("Cargo.toml")).expect("read Cargo.toml");

    let forbidden_crates = [
        "reqwest",
        "ureq",
        "hyper",
        "curl",
        "isahc",
        "attohttpc",
        "surf",
        "tokio",
        "security-framework",
        "keyring",
        "api.anthropic.com",
    ];
    for pattern in forbidden_crates {
        assert!(
            !cargo_toml.contains(pattern),
            "Cargo.toml must not reference forbidden dependency/endpoint `{pattern}`"
        );
    }

    // Verify [dependencies] section contains only the 4 sanctioned crates.
    let deps_section = cargo_toml
        .split("[dependencies]")
        .nth(1)
        .expect("Cargo.toml must have [dependencies]")
        .split("[dev-dependencies]")
        .next()
        .unwrap();
    let allowed = ["anyhow", "clap", "serde", "serde_json"];
    for line in deps_section.lines() {
        let trimmed = line.trim();
        if trimmed.is_empty() || trimmed.starts_with('#') {
            continue;
        }
        let crate_name = trimmed
            .split('=')
            .next()
            .expect("dependency key")
            .trim();
        assert!(
            allowed.contains(&crate_name),
            "unexpected runtime dependency `{crate_name}` in Cargo.toml; allowed: {allowed:?}"
        );
    }
}

#[test]
fn src_files_enforce_tos_and_security_guardrails() {
    let src_files = collect_rs_files(&repo_root().join("src"));
    assert!(!src_files.is_empty(), "expected Rust source files in src/");

    let forbidden_patterns = [
        // Network / HTTP / sockets
        "std::net",
        "TcpStream",
        "TcpListener",
        "UdpSocket",
        "reqwest",
        "ureq",
        "hyper",
        "api.anthropic.com",
        "https://",
        "http://",
        // Keychain / Security framework / CLI
        "SecItem",
        "SecKeychain",
        "Security.framework",
        "/usr/bin/security",
        "security find-",
        "security add-",
        "security delete-",
        // Direct credential / token file access
        ".credentials.json",
        "credentials.json",
        "sk-ant-",
        "refresh_token",
        "access_token",
        "claudeAiOauth",
        // Shell string evaluation
        "sh -c",
        "zsh -c",
        "bash -c",
        "Command::new(\"sh\")",
        "Command::new(\"zsh\")",
        "Command::new(\"bash\")",
        "Command::new(\"/bin/sh\")",
        "Command::new(\"/bin/zsh\")",
        "Command::new(\"/bin/bash\")",
    ];

    for file in src_files {
        let contents = fs::read_to_string(&file).expect("read source file");
        for pattern in forbidden_patterns {
            assert!(
                !contents.contains(pattern),
                "forbidden security/ToS pattern `{pattern}` found in {}",
                file.display()
            );
        }
    }
}
