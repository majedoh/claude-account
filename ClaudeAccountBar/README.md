# ClaudeAccountBar

A native macOS Menu Bar companion app for [`claude-account`](../README.md) (v1.2.0), built with Swift 6, AppKit (`NSStatusItem` / `NSPopover`), and SwiftUI with zero third-party dependencies.

> [!IMPORTANT]
> This is an independent community project. It is not made, endorsed, or supported by Anthropic. Claude and Claude Code are products of Anthropic.

## Features (v1.2.0)

- **First-Class `Default (~/.claude)` Integration:** Keep your original `~/.claude` configuration, MCP servers, and plugins alongside isolated `claude-account` profiles. Switching to `Default` activates a lightweight `.use-default-claude` bypass marker so conditional shell `PATH` hooks (`[ ! -f ... ] && export PATH=...`) and `▶ Open` terminal launches invoke the official `claude` binary directly with `CLAUDE_CONFIG_DIR` and `CLAUDE_SECURESTORAGE_CONFIG_DIR` unset. You can toggle visibility anytime in Preferences → General.
- **Zero-Click Automatic Identity Caching:** Automatically discovers and caches non-sensitive profile metadata (`email`, formatted subscription tier such as `Max 20×` / `Pro`, organization, login state) via `claude auth status --json` so account cards render in `0ms` on launch, with background revalidation (`120s` TTL or `↻` refresh).
- **Offline 5h / 24h Local Usage Gauges:** Purely local, read-only inspection of `<configDir>/stats-cache.json` and `<configDir>/projects/**/*.jsonl` (trailing 2 MB window, strictly skipping dotfiles, symlinks, `.key` files, and `sessions/`). Each account card displays a rolling 5-hour readiness indicator or color-coded load bar (`Ready · 0 turns (5h)` or `<turns> · <tokens> tok (5h)`) with full 5h reset countdown, 24h totals, and all-time message counts on hover and in Preferences → Setup & Security.
- **Redesigned 3-Zone Card Popover (`384pt`):**
  - **Zone 1 (Header):** Account count capsule, `+ Add`, `↻` refresh, `⚙` Preferences, and contextual `Fix PATH` alert only when needed.
  - **Zone 2 (Account Cards):** Distinct avatar squircles (`sparkles` gradient for `Default`, indexed teal/slate badge for managed profiles), active leading accent bar + `● ACTIVE` pill, `⌘1`–`⌘9` keyboard hints, and prominent `▶ Open` primary CTA buttons.
  - **Zone 3 (Workspace & Launch Dock):** Folder context showing folder basename + muted parent path, Recent Folders dropdown, `Choose…` picker, compact **`Skip Permissions`** and **`Continue`** option pills (with full CLI preview on hover), and `Quit`.
- **Native Menu Bar Host & Classic Menu Mode:** Crisp Retina `18×18` vector template menu bar icon plus active profile name (`Default`, `account1`, etc.), `1`–`9` index badge, or icon-only mode (never `"None"`). Right-click and Classic Menu items display email, plan tier, and 5h readiness inline.
- **One-Click Conditional PATH Setup & Legacy Upgrade:** Automatically upgrades legacy `# Added by ClaudeAccountBar` shell blocks in `~/.zshrc` / `~/.bashrc` to the conditional bypass form without touching shell configs if you have never opted in.
- **Terminal Integration:** Launch straight into **Terminal**, **iTerm2**, **Ghostty**, or **Warp** from any account card (`▶ Open`, `⌥`-Click card, or right-click **Switch & Open in Folder…**).
- **Global Hotkeys (No Accessibility Permissions Required):** Powered by Carbon `RegisterEventHotKey` (`⌃⌥⌘1`–`⌃⌥⌘9` and `⌃⌥⌘N`, plus `⌥`-Click on the menu bar icon).
- **Instant Multi-Monitor Feedback:** Non-activating translucent HUD (`SwitchHUDController`) positioned on your active display, macOS trackpad haptics, and optional `UserNotifications` alerts when authorized.
- **Non-Credential Global Config Sync:** Optionally symlink allowlisted items (`CLAUDE.md`, `settings.json`, `commands/`, `agents/`, `skills/`) from `~/.claude` into managed profile directories without overwriting existing local files.

## Security & Anthropic ToS Guardrails

`ClaudeAccountBar` preserves the exact security boundary of `claude-account` and complies strictly with Anthropic's Terms of Service:

1. **Zero Credential or Keychain Access:** Never reads macOS Keychain items, `.credentials.json`, OAuth access/refresh tokens, `.key` files, `sessions/`, or API keys. Profile authentication, token refresh, and Keychain isolation (`CLAUDE_CONFIG_DIR` + `CLAUDE_SECURESTORAGE_CONFIG_DIR`) remain strictly delegated to `claude-account` and the official `claude` executable.
2. **Zero Direct Network Access (Enforced by Entitlements):** `ClaudeAccountBar.entitlements` explicitly disables all app networking:
   - `com.apple.security.network.client` = `false`
   - `com.apple.security.network.server` = `false`
   No HTTP client, socket API, analytics, or remote telemetry exists in the target.
3. **Offline Read-Only Usage Telemetry:** `LocalUsageService` reads only non-sensitive turn counts, token counts, and timestamps from `<configDir>/stats-cache.json` and non-hidden `<configDir>/projects/**/*.jsonl` files (never dotfiles, symlinks, `.key` files, or `sessions/`).
4. **No Background Polling:** State changes are observed through kernel filesystem events (`DispatchSource`), and `claude auth status --json` refreshes only on startup/stale TTL (`>120s`) or explicit user action (`↻` / context menu).
5. **Direct Subprocess Execution (No Shell Interpolation):** All commands invoke `Foundation.Process` with explicit argument arrays (`standardInput = FileHandle.nullDevice`, timeout protection) and never invoke shell `-c` evaluation. Additional CLI flags are strictly allowlist-validated before launching terminals. Inherited `ANTHROPIC_API_KEY`, `ANTHROPIC_AUTH_TOKEN`, and `CLAUDE_CODE_OAUTH_TOKEN` variables are stripped by default unless **Preserve Auth Env Vars** (`CLAUDE_ACCOUNT_PRESERVE_AUTH_ENV=1`) is explicitly enabled.
6. **Strict Non-Credential Config Sync Allowlist:** Config Sync only symlinks `CLAUDE.md`, `settings.json`, `commands`, `agents`, and `skills` into managed profiles. Any credential, session, lock, auth, or token filename is blocked, and existing per-profile files are never overwritten.

## Requirements

- macOS 14.0 (Sonoma) or later
- Swift 6 toolchain (Xcode 16+ or macOS Command Line Tools)
- [`claude-account`](../README.md) installed (or custom path configured in Preferences → Setup & Security)
- Official Claude Code CLI `2.1.144` or later (for profile-scoped Keychain isolation on macOS)

## Keyboard & Mouse Shortcuts

| Scope | Shortcut | Action |
| --- | --- | --- |
| Global | `⌃⌥⌘1` – `⌃⌥⌘9` | Switch to account 1–9 |
| Global | `⌃⌥⌘N` | Cycle to next account |
| Menu Bar Icon | `⌥` + Left-Click | Cycle to next account |
| Menu Bar Icon | Right-Click | Quick menu (Accounts + Identity/Readiness, Switch & Open, Folder, Login, Preferences, Quit) |
| Popover / Menu | `⌘1` – `⌘9` | Switch to account 1–9 |
| Popover | `↑` / `↓` + `Return` | Navigate and switch account |
| Popover | `⌘,` | Open Preferences |
| Popover Card | `⌥` + Click / `▶ Open` | Switch account and launch Claude Code in selected folder |

## Zero-Terminal `.app` & `.dmg` Installation

From `ClaudeAccountBar/`:

```bash
./scripts/build-app.sh --install --dmg
```

This single command:
1. Compiles the release `arm64` binary (`ClaudeAccountBar` v1.2.0, build `3`).
2. Generates a native macOS squircle `AppIcon.icns` and assembles `build/ClaudeAccountBar.app` (`LSUIElement = true`, `LSMultipleInstancesProhibited = true`).
3. Signs the app bundle with `ClaudeAccountBar.entitlements` and verifies `codesign --verify --deep --strict`.
4. Packages a distributable disk image at `dist/ClaudeAccountBar.dmg` (with an `Applications` drag-and-drop symlink).
5. Installs to `/Applications/ClaudeAccountBar.app`, registers with LaunchServices, creates `~/Library/LaunchAgents/com.claudeaccountbar.app.plist`, and launches the app cleanly in your menu bar.

Additional script flags:
- `./scripts/build-app.sh` — build & sign `build/ClaudeAccountBar.app` only
- `--install` — install to `/Applications/ClaudeAccountBar.app`
- `--dmg` — generate `dist/ClaudeAccountBar.dmg`
- `--no-launch-agent` — skip writing `~/Library/LaunchAgents/com.claudeaccountbar.app.plist` during `--install`
- `--no-open` — skip launching `/Applications/ClaudeAccountBar.app` after `--install`

Supported binary CLI flags:
- `--version` — prints `ClaudeAccountBar 1.2.0` and exits
- `--self-test-exit` — initializes AppKit host, settings, and status bar controller cleanly and exits `0`
- `--launched-at-login` — starts silently in the menu bar without opening the popover automatically

## Testing

Run the Swift test suite (state parser, local usage telemetry, `Default (~/.claude)` bypass & launch commands, path resolution, validator, subprocess isolation, LaunchAgent service, PATH setup service, config sync allowlist, file watcher, and static security/entitlement guardrails):

```bash
swift test
```

## Storage & Paths

By default, `ClaudeAccountBar` resolves `claude-account` paths in the same order as the Rust CLI:

- Native macOS root: `~/Library/Application Support/claude-account/`
- Legacy XDG fallback (only when native `state.json` does not exist): `$XDG_CONFIG_HOME/claude-account` and `$XDG_DATA_HOME/claude-account`
- Explicit override: `CLAUDE_ACCOUNT_HOME` (or **Custom `CLAUDE_ACCOUNT_HOME`** in Preferences → Setup & Security)

If both native and legacy `state.json` files exist simultaneously, `ClaudeAccountBar` fails closed and prompts you to configure `CLAUDE_ACCOUNT_HOME` explicitly.
