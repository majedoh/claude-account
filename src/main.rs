mod account;
mod doctor;
mod paths;
mod process;
mod rotation;
mod state;
mod time;
mod transcript;

use std::env;
use std::ffi::OsString;
use std::path::Path;

use clap::error::ErrorKind;
use clap::Parser;
use serde_json::json;

use account::{AccountCli, CliError, EXIT_ERROR, EXIT_USAGE};
use paths::AppPaths;

fn main() {
    let exit_code = run();
    if exit_code != 0 {
        std::process::exit(exit_code);
    }
}

fn run() -> i32 {
    let mut arguments = env::args_os();
    let invoked_as = arguments
        .next()
        .unwrap_or_else(|| OsString::from("claude-account"));
    let mut remaining: Vec<OsString> = arguments.collect();
    let program_name = Path::new(&invoked_as)
        .file_name()
        .and_then(|name| name.to_str())
        .unwrap_or("claude-account");

    let is_claude_shim = program_name == "claude";
    let is_account_invocation = if is_claude_shim {
        if remaining.first().and_then(|arg| arg.to_str()) == Some("account") {
            remaining.remove(0);
            true
        } else {
            false
        }
    } else {
        if remaining.first().and_then(|arg| arg.to_str()) == Some("account") {
            remaining.remove(0);
        }
        true
    };

    let want_json = is_account_invocation && wants_json_flag(&remaining);

    let paths = match AppPaths::discover() {
        Ok(paths) => paths,
        Err(error) => {
            emit_error(&CliError::general(format!("{error:#}")), want_json);
            return EXIT_ERROR;
        }
    };

    if !is_account_invocation {
        if let Err(error) = process::exec_active_profile(&paths, &remaining) {
            eprintln!("error: {error:#}");
            return EXIT_ERROR;
        }
        return 0;
    }

    let bin_label = if is_claude_shim {
        "claude account"
    } else {
        "claude-account"
    };
    let cli = match AccountCli::try_parse_from(
        std::iter::once(OsString::from(bin_label)).chain(remaining),
    ) {
        Ok(cli) => cli,
        Err(err) => {
            if matches!(
                err.kind(),
                ErrorKind::DisplayHelp | ErrorKind::DisplayVersion
            ) {
                let _ = err.print();
                return 0;
            }
            if want_json {
                let envelope = json!({
                    "schema_version": 1,
                    "ok": false,
                    "error": {
                        "code": "usage_error",
                        "message": err.to_string().trim(),
                    }
                });
                println!("{}", serde_json::to_string_pretty(&envelope).unwrap_or_default());
            } else {
                let _ = err.print();
            }
            return EXIT_USAGE;
        }
    };

    let json_mode = cli.json;
    match cli.run(&paths) {
        Ok(()) => 0,
        Err(err) => {
            emit_error(&err, json_mode);
            err.exit_code
        }
    }
}

fn wants_json_flag(args: &[OsString]) -> bool {
    for arg in args {
        if arg == "--" {
            break;
        }
        if arg == "--json" {
            return true;
        }
    }
    false
}

fn emit_error(err: &CliError, json_mode: bool) {
    if json_mode {
        let mut envelope = serde_json::Map::new();
        envelope.insert("schema_version".to_owned(), json!(1));
        envelope.insert("ok".to_owned(), json!(false));
        if let Some(cmd) = err.command {
            envelope.insert("command".to_owned(), json!(cmd));
        }
        if let Some(data) = &err.data {
            envelope.insert("data".to_owned(), data.clone());
        }
        envelope.insert(
            "error".to_owned(),
            json!({
                "code": err.code,
                "message": err.message,
            }),
        );
        println!(
            "{}",
            serde_json::to_string_pretty(&serde_json::Value::Object(envelope)).unwrap_or_default()
        );
    } else if !err.already_printed {
        eprintln!("error: {}", err.message);
    }
}
