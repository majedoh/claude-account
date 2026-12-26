# ClaudeAccountBar

A native macOS Menu Bar companion app for [`claude-account`](../README.md) (v1.5.0), built with Swift 6, AppKit (`NSStatusItem` / `NSPopover`), and SwiftUI with zero third-party dependencies.

> [!IMPORTANT]
> This is an independent community project. It is not made, endorsed, or supported by Anthropic. Claude and Claude Code are products of Anthropic.

## Features (v1.5.0)

- **Live Cooldown / Reset Engine & Passive Rate-Limit Detection:** Shares `state.json` v1 cooldown, priority, schedule, and enabled metadata with `claude-account` (plus passive local JSONL detection of Claude Code's synthetic `rate_limit` reset messages — zero network, zero credentials).
  - **Unified Semantic Status Pills & Live Countdowns:** Every account card displays a crisp trailing status pill (`ACTIVE`, `AVAILABLE`, `COOLDOWN · 1h 12m` with `.monospacedDigit()`, `DISABLED`, `LOGGED OUT`, `AUTH ERROR`). A lightweight `TimelineView` ticks every 30s only while the popover is open (zero background wakeups) and auto-transitions expired cooldowns back to `AVAILABLE`.
  - **1-Click Recovery & Smart Switching:** When the active account enters cooldown and another account is available, an inline dismissible recovery strip offers 1-click switching (`Switch to <account>`). Right-click menus, card context menus, `⌥`-Click, and `⌃⌥⌘N` skip cooling-down, disabled, and logged-out accounts, plus expose 1-click **Cooldown → Mark 1h / 2h / 5h / Clear Cooldown** actions delegated directly to the `claude-account` CLI.
  - **Amber Menu Bar Cooldown Indicator & Order-Consistent Shortcuts:** Menu bar status dot turns amber when the active profile is in cooldown (with tooltip `Cooldown · resets in Xh Ym`), and `⌘1`–`⌘9`, `⌃⌥⌘1`–`⌃⌥⌘9`, and avatar indices stay synchronized with custom account order.

- **Calm No-5h-Limits Telemetry & Session Discovery:** Purely local, read-only inspection of `<configDir>/stats-cache.json`, `<configDir>/projects/**/*.jsonl` (trailing 2 MB window, strictly skipping dotfiles, symlinks, `.key` files, and `sessions/`), and git `HEAD` branch metadata:
  - **4 Telemetry Display Modes (Default: `Workspace & Activity`):** Designed to eliminate rolling 5-hour quota anxiety by default — shows your active project folder, git branch, relative session age, and Today / 7d volume with **zero `(5h)` labels, reset countdowns, or 5h bars**. Switch anytime between **Workspace & Activity** (Default), **Daily & Weekly Volume**, **Minimal Identity**, or opt-in **Rolling 5h Window** in Preferences → Accounts & Telemetry.
- **1-Click Session Resume & Popover Filter:**
  - **Accounts / Recent Switcher:** Toggle smoothly between your ordered **Accounts** deck and a cross-account **Recent** sessions feed (default tab configurable via **Default Popover View**), plus instant `⌘F` filtering across accounts, repositories, and branches.
  - **1-Click `--resume` Everywhere:** Click the **Last Active Workspace & Branch** pill right on any account card, use the upgraded `▾` split launch menu (`Open New Session`, `Continue Last`, `Recent Sessions ▸`, `Smart Workspaces ▸`, `Launch With Preset ▸`, `Open in Claude Desktop`), or resume from Preferences and the Classic/Right-Click **Recent Sessions** submenu.
- **Account Customization & Ordering:** Personalize every profile in **Preferences → Accounts & Telemetry** with custom display nicknames (retaining a subtle raw slug pill when aliased), 7 gradient **Accent Color Swatches**, custom SF Symbol avatars, per-account **Default Preset** & **Permission Mode** overrides, and `↑` / `↓` account ordering reflected across the popover and menu bar.
- **Smart Workspaces:** Upgrade pinned project folders into per-repository rules (`WorkspaceRule`) with custom labels, auto-switched preferred account, preferred workflow preset, auto-`--continue`, companion `--add-dir` folders, and 1-click launch chips in the popover and **Preferences → Workspaces**.
- **Deep CLI Launch Studio & Portable JSON Backup:** Full control over how Claude Code sessions start — right from the `408pt` popover footer deck or the `840×620` sidebar **Launch Studio** in Preferences:
  - **6 Permission Modes:** `Bypass All` (`--dangerously-skip-permissions`), `Auto Mode` (`--permission-mode auto`), `Accept Edits`, `Plan Mode`, `Don't Ask`, and `Standard`.
  - **Model & Reasoning Effort:** Quick-select `Default`, `Opus`, `Sonnet`, `Fable`, `Haiku`, or a validated `Custom` model + `--fallback-model`, paired with `--effort` (`Default`, `Low`, `Medium`, `High`, `X-High`, `Max`).
  - **Session Continuity & Context Intelligence:** Switch between `New Session`, `Continue Last` (`--continue`), and `Resume Picker` (`--resume`), plus `--fork-session`, `--worktree`, `--autocompact` (`Default`, `Auto`, `100k`, `200k`, `500k`, `1M`), `--name` (auto `repo-branch` or custom), `--agent`, `--append-system-prompt`, and `--desktop`.
  - **Workflow Presets & Portable Configuration Backup:** 4 built-in presets (**Fast Autonomous**, **Deep Architecture**, **Resume Flow**, **Clean Safe Debug**), custom saved presets, per-profile overrides, and credential-free **Export JSON… / Import JSON…** backup of presets, account themes, Launch Studio flags, and Smart Workspaces.
  - **Runtime & Stability Controls:** Guarded Remote Control (`/rc`) launch behavior (`Follow settings.json`, `Off — Prevent /rc Error` via `--settings '{"remoteControlAtStartup":false}'`, or `Always On` via `--remote-control`), `--chrome` / `--no-chrome`, `--ide`, `--safe-mode`, `--bare`, `--verbose`, validated additional CLI flags, and clickable 1-line CLI preview (`Copy` / `Reset Defaults`).
- **Local Non-Credential Diagnostics & Maintenance:**
  - Read-only inspection of `<configDir>/.last-update-result.json` (`outcome`, `status`, `version_from`, `timestamp`) and `<configDir>/settings.json` (`remoteControlAtStartup` boolean and symlink status only) surfaces auto-update failures and `/rc` startup risk directly in the popover and **Diagnostics** sidebar section.
  - One-click terminal actions for `claude update` and `claude doctor`, clearing stale failed update markers, muting `/rc` startup flags, and converting `settings.json` managed symlinks into independent per-profile copies (`materializeIndependentCopy`) so profiles don't collide.
- **First-Class `Default (~/.claude)` Integration:** Keep your original `~/.claude` configuration, MCP servers, and plugins alongside isolated `claude-account` profiles. Switching to `Default` activates a lightweight `.use-default-claude` bypass marker, and interactive `▶ Open` Default launches prepend the official `claude` binary's directory to `PATH` after unsetting `CLAUDE_CONFIG_DIR` and `CLAUDE_SECURESTORAGE_CONFIG_DIR` so sessions run the official `~/.local/bin/claude` directly instead of the shim. You can toggle visibility anytime in Preferences → Accounts & Telemetry.
- **Zero-Click Automatic Identity Caching:** Automatically discovers and caches non-sensitive profile metadata (`email`, formatted subscription tier such as `Max 20×` / `Pro`, organization, login state) via `claude auth status --json` so account cards render in `0ms` on launch, with background revalidation (`120s` TTL or `↻` refresh).
- **Native Menu Bar Host, 5 Badge Modes & Popover Density:** Crisp Retina `18×18` vector template menu bar icon, optional green/gray active status dot, **5 badge modes** (`Profile Name`, `Email Prefix`, `Profile + Workspace`, `Number Only`, `Icon Only`), plus **Comfortable** / **Compact** card density. Classic and Right-Click menus expose **Recent Sessions ▸**, **Smart Workspaces ▸**, **Launch Presets**, **Permission Mode**, **Model**, **Remote Control (`/rc`)**, and **Maintenance** submenus.
- **One-Click Conditional PATH Setup (`zsh` / `bash` / `fish`) & Legacy Upgrade:** Automatically configures or upgrades `# Added by ClaudeAccountBar` shell blocks in `~/.zshrc`, `~/.bashrc` / `~/.bash_profile`, or `~/.config/fish/config.fish` (`fish_add_path --prepend`) to the conditional bypass form without touching shell configs if you have never opted in.
- **Terminal Integration:** Launch straight into **Terminal**, **iTerm2**, **Ghostty**, or **Warp** from any account card (`▶ Open`, `▾` menu, `⌥`-Click card, or right-click **Open in Folder…**).
- **Global Hotkeys (No Accessibility Permissions Required):** Powered by Carbon `RegisterEventHotKey` (`⌃⌥⌘1`–`⌃⌥⌘9` and `⌃⌥⌘N`, plus `⌥`-Click on the menu bar icon).
- **Instant Multi-Monitor Feedback:** Non-activating translucent HUD (`SwitchHUDController`) positioned on your active display, macOS trackpad haptics, and optional `UserNotifications` alerts when authorized.
- **Non-Credential Global Config Sync:** Optionally symlink allowlisted items (`CLAUDE.md`, `settings.json`, `commands/`, `agents/`, `skills/`) from `~/.claude` into managed profile directories without overwriting existing local files, with live per-profile link state inspection (`Managed Symlink`, `Independent Copy`, `Not Present`).

## Security & Anthropic ToS Guardrails

`ClaudeAccountBar` preserves the exact security boundary of `claude-account` and complies strictly with Anthropic's Terms of Service:

1. **Zero Credential or Keychain Access:** Never reads macOS Keychain items, `.credentials.json`, OAuth access/refresh tokens, `.key` files, `sessions/`, or API keys. Profile authentication, token refresh, and Keychain isolation (`CLAUDE_CONFIG_DIR` + `CLAUDE_SECURESTORAGE_CONFIG_DIR`) remain strictly delegated to `claude-account` and the official `claude` executable.
2. **Zero Direct Network Access (Enforced by Entitlements):** `ClaudeAccountBar.entitlements` explicitly disables all app networking:
   - `com.apple.security.network.client` = `false`
   - `com.apple.security.network.server` = `false`
   No HTTP client, socket API, analytics, or remote telemetry exists in the target.
3. **Offline Read-Only Usage & Diagnostics Inspection:** `LocalUsageService` reads only non-sensitive turn counts, token counts, and timestamps from `<configDir>/stats-cache.json` and non-hidden `<configDir>/projects/**/*.jsonl` files (never dotfiles, symlinks, `.key` files, or `sessions/`). `ClaudeAccountService.inspectProfileDiagnostics(for:)` reads only `.last-update-result.json` (`outcome`, `status`, `version_from`, `timestamp`) and the `remoteControlAtStartup` boolean in `settings.json` via strict `Decodable` allowlists (never `env`, tokens, or credentials).
4. **No Background Polling:** State changes are observed through kernel filesystem events (`DispatchSource`), and `claude auth status --json` refreshes only on startup/stale TTL (`>120s`) or explicit user action (`↻` / context menu).
5. **Direct Subprocess Execution (No Shell Interpolation):** All commands invoke `Foundation.Process` with explicit argument arrays (`standardInput = FileHandle.nullDevice`, timeout protection) and never invoke shell `-c` evaluation. Additional CLI flags, model identifiers, and fallback models are strictly allowlist-validated before launching terminals. Inherited `ANTHROPIC_API_KEY`, `ANTHROPIC_AUTH_TOKEN`, and `CLAUDE_CODE_OAUTH_TOKEN` variables are stripped by default unless **Preserve Auth Env Vars** (`CLAUDE_ACCOUNT_PRESERVE_AUTH_ENV=1`) is explicitly enabled.
6. **Strict Non-Credential Config Sync Allowlist:** Config Sync only symlinks `CLAUDE.md`, `settings.json`, `commands`, `agents`, and `skills` into managed profiles. Any credential, session, lock, auth, or token filename is blocked, and existing per-profile files are never overwritten.

## Requirements

- macOS 14.0 (Sonoma) or later
- Swift 6 toolchain (Xcode 16+ or macOS Command Line Tools)
- [`claude-account`](../README.md) installed (or custom path configured in Preferences → Diagnostics)
- Official Claude Code CLI `2.1.144` or later (for profile-scoped Keychain isolation on macOS)

## Keyboard & Mouse Shortcuts

| Scope | Shortcut | Action |
| --- | --- | --- |
| Global | `⌃⌥⌘1` – `⌃⌥⌘9` | Switch to account 1–9 |
| Global | `⌃⌥⌘N` | Cycle to next account |
| Menu Bar Icon | `⌥` + Left-Click | Cycle to next account |
| Menu Bar Icon | Right-Click | Quick menu (Accounts, Recent Sessions, Smart Workspaces, Launch Presets, Permission Mode, Model, Remote Control, Maintenance, Preferences, Quit) |
| Popover / Menu | `⌘1` – `⌘9` | Switch to account 1–9 |
| Popover | `⌘F` | Toggle quick search/filter across accounts, repos & branches |
| Popover | `↑` / `↓` + `Return` | Navigate and switch account |
| Popover | `⌘,` | Open Preferences |
| Popover Card | `⌥` + Click / `▶ Open` / `▾` | Launch Claude Code, continue, 1-click resume session, launch workspace, preset, or Claude Desktop |

## Zero-Terminal `.app` & `.dmg` Installation

From `ClaudeAccountBar/`:

```bash
./scripts/build-app.sh --install --dmg
```

This single command:
1. Compiles the release `arm64` binary (`ClaudeAccountBar` v1.5.0, build `7`).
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
- `--version` — prints `ClaudeAccountBar 1.5.0` and exits
- `--self-test-exit` — initializes AppKit host, settings, and status bar controller cleanly and exits `0`
- `--launched-at-login` — starts silently in the menu bar without opening the popover automatically

## Testing

Run the Swift test suite (state parser, local usage telemetry & session discovery, `UsageDisplayMode` calm formatting, local profile diagnostics, `ConfigItemLinkState` & `materializeIndependentCopy`, Launch Studio settings/presets/`--autocompact`/`--name`/`--agent`/`--append-system-prompt`/`--desktop`/overrides/Smart Workspaces (`WorkspaceRule`), `PortableAppConfiguration` JSON export/import, `TerminalLauncher` commands, `Default (~/.claude)` bypass & `PATH` precedence, path resolution, validator, subprocess isolation, LaunchAgent service, PATH setup service, config sync allowlist, file watcher, and static security/entitlement guardrails):

```bash
swift test
```

## Storage & Paths

By default, `ClaudeAccountBar` resolves `claude-account` paths in the same order as the Rust CLI:

- Native macOS root: `~/Library/Application Support/claude-account/`
- Legacy XDG fallback (only when native `state.json` does not exist): `$XDG_CONFIG_HOME/claude-account` and `$XDG_DATA_HOME/claude-account`
- Explicit override: `CLAUDE_ACCOUNT_HOME` (or **Custom `CLAUDE_ACCOUNT_HOME`** in Preferences → Diagnostics)

If both native and legacy `state.json` files exist simultaneously, `ClaudeAccountBar` fails closed and prompts you to configure `CLAUDE_ACCOUNT_HOME` explicitly.
