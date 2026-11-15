# ClaudeAccountBar

A native, lightweight macOS Menu Bar companion app for [`claude-account`](../README.md), written in Swift 6 and SwiftUI with zero third-party dependencies.

> [!IMPORTANT]
> This is an independent community project. It is not made, endorsed, or supported by Anthropic. Claude and Claude Code are products of Anthropic.

## Features

- **Menu Bar Account Switcher:** Switch active `claude-account` profiles in a single click or with `⌘1`–`⌘9` (plus Up/Down/Return keyboard navigation inside the popover).
- **Dual Menu Bar Modes:** Choose between a modern SwiftUI popover (`Window` mode, default) or a native macOS dropdown (`Menu` mode) in Preferences.
- **Customizable Menu Bar Badge:** Show the active profile name alongside the terminal glyph, a compact `1`–`9` index badge, or the icon only.
- **Global Hotkeys (No Accessibility Permissions Required):** Powered by Carbon `RegisterEventHotKey`:
  - `⌃⌥⌘1` – `⌃⌥⌘9`: Switch directly to profile `1`–`9`.
  - `⌃⌥⌘N`: Cycle to the next profile.
- **Instant Feedback:** Translucent HUD banner (`SwitchHUDController`), subtle macOS trackpad haptics, and optional native `UserNotifications` alerts when running from `.app`.
- **Switch & Open Terminal:** `Option`-click any profile (or choose **Switch & Open Terminal**) to switch profiles and launch a new Claude session in **Terminal**, **iTerm2**, **Ghostty**, or **Warp**.
- **Add & Remove Profiles Safely:**
  - `+ Add Account…` validates profile slugs locally and opens your preferred terminal to run the official `claude account add` login flow.
  - Profile removal explicitly warns before removing the active profile (`--force`) and keeps `--purge` (`--purge --yes`) behind an OFF-by-default destructive confirmation checkbox.
- **Real-Time State Sync:** Watches `state.json` (and its parent directory across atomic replacements) via `DispatchSource` with zero background polling.
- **On-Demand Auth Verification & Health Checks:** Run `claude auth status --json` strictly on demand (never in the background), surface installation/PATH issues, and copy the `export PATH=...` snippet in one click.
- **Optional Non-Credential Config Sync:** Optionally symlink allowlisted global configuration items (`CLAUDE.md`, `settings.json`, `commands/`, `agents/`) from `~/.claude` into profile directories without overwriting local profile files.
- **Launch at Login:** Native `SMAppService.mainApp` integration.

## Security & Anthropic ToS Guardrails

`ClaudeAccountBar` is built to preserve the exact security boundary of `claude-account` and comply with Anthropic's Terms of Service:

1. **Zero Credential or Keychain Access:** Never reads macOS Keychain items, `.credentials.json`, OAuth access/refresh tokens, or API keys. Profile authentication, token refresh, and Keychain isolation (`CLAUDE_CONFIG_DIR` + `CLAUDE_SECURESTORAGE_CONFIG_DIR`) remain strictly delegated to `claude-account` and the official `claude` executable.
2. **Zero Direct Network Access (Enforced by Entitlements):** `ClaudeAccountBar.entitlements` explicitly disables all app networking:
   - `com.apple.security.network.client` = `false`
   - `com.apple.security.network.server` = `false`
   No HTTP client, socket API, analytics, or telemetry exists in the target.
3. **No Background Polling:** State changes are observed through kernel filesystem events (`DispatchSource`), and `Verify Auth Status` executes only on explicit user action.
4. **Direct Subprocess Execution (No Shell Interpolation):** All commands invoke `Foundation.Process` with explicit argument arrays (`standardInput = FileHandle.nullDevice`, timeout protection) and never invoke shell `-c` evaluation. Inherited `ANTHROPIC_API_KEY`, `ANTHROPIC_AUTH_TOKEN`, and `CLAUDE_CODE_OAUTH_TOKEN` variables are stripped by default unless the user explicitly enables **Preserve ANTHROPIC_* Auth Env** (`CLAUDE_ACCOUNT_PRESERVE_AUTH_ENV=1`).
5. **Strict Non-Credential Config Sync Allowlist:** Config Sync only symlinks `CLAUDE.md`, `settings.json`, `commands`, and `agents`. Any credential, session, lock, auth, or token filename is blocked, and existing per-profile files are never overwritten.

## Requirements

- macOS 14.0 (Sonoma) or later
- Swift 6 toolchain (Xcode 16+ or macOS Command Line Tools)
- [`claude-account`](../README.md) installed (or custom path configured in Preferences → Paths & Security)
- Official Claude Code CLI `2.1.144` or later (for profile-scoped Keychain isolation on macOS)

## Keyboard Shortcuts

| Scope | Shortcut | Action |
| --- | --- | --- |
| Global | `⌃⌥⌘1` – `⌃⌥⌘9` | Switch to profile 1–9 |
| Global | `⌃⌥⌘N` | Cycle to next profile |
| Popover / Menu | `⌘1` – `⌘9` | Switch to profile 1–9 |
| Popover | `↑` / `↓` + `Return` | Navigate and switch profile |
| Popover | `⌥` + Click row | Switch profile and open terminal |

## Build & Install

From `ClaudeAccountBar/`:

```bash
./scripts/build-app.sh
```

This builds a release `arm64` binary, assembles `build/ClaudeAccountBar.app` (`LSUIElement = true` menu-bar-only app), ad-hoc codesigns it with `ClaudeAccountBar.entitlements`, and runs `codesign --verify --deep --strict`.

To build and copy to `/Applications/ClaudeAccountBar.app`:

```bash
./scripts/build-app.sh --install
```

## Testing

Run the Swift test suite (state parser, path resolution, validator, subprocess isolation, config sync allowlist, file watcher, and static security/entitlement guardrails):

```bash
swift test
```

## Storage & Paths

By default, `ClaudeAccountBar` resolves `claude-account` paths in the same order as the Rust CLI:

- Native macOS root: `~/Library/Application Support/claude-account/`
- Legacy XDG fallback (only when native `state.json` does not exist): `$XDG_CONFIG_HOME/claude-account` and `$XDG_DATA_HOME/claude-account`
- Explicit override: `CLAUDE_ACCOUNT_HOME` (or **Custom CLAUDE_ACCOUNT_HOME** in Preferences → Paths & Security)

If both native and legacy `state.json` files exist simultaneously, `ClaudeAccountBar` fails closed and prompts you to set `CLAUDE_ACCOUNT_HOME` explicitly.
