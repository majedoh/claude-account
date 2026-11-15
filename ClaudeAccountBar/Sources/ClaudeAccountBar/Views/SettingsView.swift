import AppKit
import SwiftUI

/// Native macOS Preferences window with General, Launch & Workspace, Config Sync, and Setup & Security tabs.
public struct SettingsView: View {
    @Bindable public var viewModel: AppViewModel
    @Bindable public var settings: AppSettings

    public init(viewModel: AppViewModel, settings: AppSettings) {
        self.viewModel = viewModel
        self.settings = settings
    }

    public var body: some View {
        TabView {
            generalTab
                .tabItem {
                    Label("General", systemImage: "gearshape")
                }

            launchAndWorkspaceTab
                .tabItem {
                    Label("Launch & Workspace", systemImage: "folder.badge.gearshape")
                }

            configSyncTab
                .tabItem {
                    Label("Config Sync", systemImage: "arrow.triangle.2.circlepath")
                }

            setupAndSecurityTab
                .tabItem {
                    Label("Setup & Security", systemImage: "lock.shield")
                }
        }
        .frame(width: 560, height: 540)
    }

    // MARK: - General Tab

    private var generalTab: some View {
        Form {
            Section("Accounts") {
                Toggle(
                    "Include Default (~/.claude) Account",
                    isOn: Binding(
                        get: { settings.includeDefaultClaudeProfile },
                        set: { newValue in
                            settings.includeDefaultClaudeProfile = newValue
                            viewModel.handleIncludeDefaultChanged()
                        }
                    )
                )

                Text("Shows your original ~/.claude environment alongside isolated profiles so you can switch back and forth without altering existing MCPs or settings.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }

            Section("Menu Bar Appearance") {
                Picker("Menu Bar Style", selection: $settings.menuBarStyleMode) {
                    ForEach(MenuBarStyleMode.allCases) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }
                .pickerStyle(.segmented)

                Picker("Menu Bar Badge", selection: $settings.badgeMode) {
                    ForEach(MenuBarBadgeMode.allCases) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }
            }

            Section("Terminal Integration") {
                Picker("Preferred Terminal", selection: $settings.preferredTerminal) {
                    ForEach(PreferredTerminal.allCases) { terminal in
                        Text(
                            viewModel.isTerminalInstalled(terminal)
                                ? terminal.displayName
                                : "\(terminal.displayName) (Not installed)"
                        )
                        .tag(terminal)
                    }
                }

                HStack(spacing: 12) {
                    ForEach(PreferredTerminal.allCases) { terminal in
                        let installed = viewModel.isTerminalInstalled(terminal)
                        HStack(spacing: 4) {
                            Circle()
                                .fill(installed ? Color.green : Color.secondary.opacity(0.35))
                                .frame(width: 6, height: 6)
                            Text(terminal.displayName)
                                .font(.system(size: 11))
                                .foregroundStyle(installed ? .primary : .secondary)
                        }
                    }
                }
            }

            Section("Startup, Shortcuts & Notifications") {
                Toggle(
                    "Launch at Login",
                    isOn: Binding(
                        get: { settings.launchAtLogin },
                        set: { viewModel.setLaunchAtLogin($0) }
                    )
                )

                HStack(alignment: .center, spacing: 8) {
                    Text("Login Item Status")
                        .foregroundStyle(.secondary)
                    Spacer()
                    switch settings.loginItemMode {
                    case .launchAgent:
                        Label("Active (LaunchAgent)", systemImage: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                    case .smAppService:
                        Label("Active (SMAppService)", systemImage: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                    case .disabled:
                        Text("Disabled")
                            .foregroundStyle(.secondary)
                    }
                }
                .font(.system(size: 12))

                Text("~/Library/LaunchAgents/com.claudeaccountbar.app.plist")
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)

                if let launchError = settings.launchAtLoginError {
                    Text(launchError)
                        .font(.system(size: 11))
                        .foregroundStyle(.orange)
                }

                Toggle(
                    "Enable Global Hotkeys (⌃⌥⌘1–9, ⌃⌥⌘N)",
                    isOn: Binding(
                        get: { settings.globalHotKeysEnabled },
                        set: { viewModel.updateHotKeysEnabled($0) }
                    )
                )

                HStack {
                    Text("Hotkey Status")
                        .foregroundStyle(.secondary)
                    Spacer()
                    if !settings.globalHotKeysEnabled {
                        Text("Disabled")
                            .foregroundStyle(.secondary)
                    } else if viewModel.isHotKeyActive {
                        Label("Active (no Accessibility prompt required)", systemImage: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                    } else {
                        Label("Unavailable", systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                    }
                }
                .font(.system(size: 12))

                Toggle("Show Switch HUD & System Notifications", isOn: $settings.showSwitchNotifications)
            }

            Section("Authentication Environment") {
                Toggle("Preserve Auth Env Vars (ANTHROPIC_*)", isOn: $settings.preserveAuthEnvironment)

                Text("By default, ANTHROPIC_API_KEY, ANTHROPIC_AUTH_TOKEN, and CLAUDE_CODE_OAUTH_TOKEN are stripped from child commands so the selected profile always wins. Enable only if you intentionally override profile authentication.")
                    .font(.system(size: 11))
                    .foregroundStyle(settings.preserveAuthEnvironment ? .orange : .secondary)
            }
        }
        .formStyle(.grouped)
    }

    // MARK: - Launch & Workspace Tab

    private var launchAndWorkspaceTab: some View {
        Form {
            Section("Claude Launch Flags") {
                Toggle("--dangerously-skip-permissions (default ON)", isOn: $settings.dangerouslySkipPermissions)

                Text("Passes --dangerously-skip-permissions when launching Claude Code sessions from ClaudeAccountBar.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)

                Toggle("Resume last conversation (--continue)", isOn: $settings.continueSessionOnLaunch)
            }

            Section("Default Working Directory") {
                HStack(spacing: 8) {
                    Image(systemName: viewModel.isWorkingDirectoryValid ? "folder.fill" : "exclamationmark.triangle.fill")
                        .foregroundStyle(viewModel.isWorkingDirectoryValid ? Color.accentColor : Color.orange)

                    Text(viewModel.displayWorkingDirectory)
                        .font(.system(size: 12, design: .monospaced))
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .textSelection(.enabled)

                    Spacer()

                    Button("Choose…") {
                        _ = viewModel.chooseWorkingDirectory(reopenPopoverAfter: false)
                    }

                    Button("Clear") {
                        viewModel.clearWorkingDirectory()
                    }
                    .disabled(settings.defaultWorkingDirectoryPath.isEmpty)
                }

                if !viewModel.isWorkingDirectoryValid {
                    Text("This directory does not currently exist on disk. Choose another folder or clear to use Home (~).")
                        .font(.system(size: 11))
                        .foregroundStyle(.orange)
                }
            }

            Section("Recent Folders") {
                if settings.recentWorkingDirectoryPaths.isEmpty {
                    Text("No recent folders recorded yet. Choose a folder above or from the menu bar popover.")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(settings.recentWorkingDirectoryPaths, id: \.self) { recentPath in
                        HStack(spacing: 8) {
                            Button {
                                viewModel.selectRecentWorkingDirectory(recentPath)
                            } label: {
                                HStack(spacing: 6) {
                                    Image(systemName: recentPath == settings.defaultWorkingDirectoryPath ? "checkmark.circle.fill" : "folder")
                                        .foregroundStyle(recentPath == settings.defaultWorkingDirectoryPath ? Color.green : Color.secondary)
                                    Text(viewModel.shortenedPath(recentPath))
                                        .font(.system(size: 12))
                                        .foregroundStyle(.primary)
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)

                            Button {
                                viewModel.removeRecentWorkingDirectory(recentPath)
                            } label: {
                                Image(systemName: "xmark.circle")
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                            .help("Remove from Recent Folders")
                        }
                    }
                }
            }

            Section("Additional CLI Flags & Live Preview") {
                TextField("e.g. --model opus --verbose", text: $settings.additionalClaudeFlags)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 12, design: .monospaced))

                flagValidationStatus

                VStack(alignment: .leading, spacing: 4) {
                    Text("Live Command Preview")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)

                    Text(viewModel.launchCommandPreview)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(viewModel.launchConfigurationError == nil ? Color.primary : Color.red)
                        .textSelection(.enabled)
                        .padding(8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(Color.primary.opacity(0.05))
                        )

                    if !viewModel.snapshot.health.isShimAheadInPath {
                        Text("Note: PATH export is automatically prepended until PATH setup is fixed.")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .formStyle(.grouped)
    }

    @ViewBuilder
    private var flagValidationStatus: some View {
        let trimmed = settings.additionalClaudeFlags.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            Text("Space-separated flags using safe ASCII tokens (letters, numbers, ., _, =, :, /, @, -).")
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
        } else {
            switch Result(catching: { try TerminalLauncher.parseAdditionalFlags(trimmed) }) {
            case .success(let flags):
                Label("Valid (\(flags.count) flag token\(flags.count == 1 ? "" : "s"))", systemImage: "checkmark.circle.fill")
                    .font(.system(size: 11))
                    .foregroundStyle(.green)
            case .failure(let error):
                Label(error.localizedDescription, systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 11))
                    .foregroundStyle(.red)
            }
        }
    }

    // MARK: - Config Sync Tab

    private var configSyncTab: some View {
        Form {
            Section {
                Toggle(
                    "Sync Global Config Across Profiles",
                    isOn: Binding(
                        get: { settings.syncGlobalConfigEnabled },
                        set: { newValue in
                            settings.syncGlobalConfigEnabled = newValue
                            viewModel.handleConfigSyncSettingChanged()
                        }
                    )
                )
            } header: {
                Text("Global ~/.claude Symlink Sync")
            } footer: {
                Text("Links selected non-credential configuration files from ~/.claude into each managed profile directory. Existing per-profile files are never overwritten.")
            }

            Section("Allowlisted Items") {
                Toggle("CLAUDE.md", isOn: $settings.syncClaudeMD)
                Toggle("settings.json", isOn: $settings.syncSettingsJSON)
                Toggle("commands/", isOn: $settings.syncCommandsDir)
                Toggle("agents/", isOn: $settings.syncAgentsDir)
                Toggle("skills/", isOn: $settings.syncSkillsDir)
            }
            .disabled(!settings.syncGlobalConfigEnabled)

            Section("Actions") {
                HStack(spacing: 10) {
                    Button("Sync Selected Config Files Now") {
                        viewModel.syncGlobalConfigNow()
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(viewModel.managedProfiles.isEmpty)

                    Button("Remove Managed Symlinks") {
                        viewModel.removeManagedConfigSymlinks()
                    }
                    .buttonStyle(.bordered)
                    .disabled(viewModel.managedProfiles.isEmpty)
                }

                if let syncStatus = viewModel.syncStatusMessage {
                    Text(syncStatus)
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                }
            }

            Section("Strict Exclusion Boundary") {
                Label(
                    "Credential files, session locks, authentication caches, and token files are strictly excluded and never symlinked or read.",
                    systemImage: "hand.raised.fill"
                )
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }

    // MARK: - Setup & Security Tab

    private var setupAndSecurityTab: some View {
        Form {
            Section {
                if viewModel.snapshot.profiles.isEmpty {
                    Text("No accounts discovered yet.")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(viewModel.snapshot.profiles) { profile in
                        telemetryAccountRow(for: profile)
                    }
                }
            } header: {
                Text("Accounts & Offline Telemetry")
            } footer: {
                Text("Turn and token counts are computed locally from stats-cache.json and projects/*.jsonl transcripts with zero Keychain, token, or network access.")
            }

            Section("Installation & Health Check") {
                healthRow(
                    title: "claude-account CLI",
                    value: viewModel.snapshot.health.managerURL?.path ?? "Not found",
                    ok: viewModel.snapshot.health.managerURL != nil
                )
                healthRow(
                    title: "claude shim",
                    value: viewModel.snapshot.health.shimURL.path,
                    ok: FileManager.default.isExecutableFile(atPath: viewModel.snapshot.health.shimURL.path)
                )
                healthRow(
                    title: "state.json",
                    value: viewModel.currentPaths.stateFileURL.path,
                    ok: FileManager.default.fileExists(atPath: viewModel.currentPaths.stateFileURL.path)
                )
                healthRow(
                    title: "Profiles directory",
                    value: viewModel.currentPaths.profilesDirURL.path,
                    ok: FileManager.default.fileExists(atPath: viewModel.currentPaths.profilesDirURL.path)
                )
                healthRow(
                    title: "Official claude CLI",
                    value: viewModel.snapshot.health.realClaudeURL?.path ?? "Not found",
                    ok: viewModel.snapshot.health.realClaudeURL != nil
                )
                healthRow(
                    title: "PATH order",
                    value: viewModel.snapshot.health.isShimAheadInPath
                        ? "Shim directory is ahead in PATH"
                        : "Shim directory is NOT ahead in PATH",
                    ok: viewModel.snapshot.health.isShimAheadInPath
                )

                if !viewModel.snapshot.health.issues.isEmpty {
                    ForEach(viewModel.snapshot.health.issues) { issue in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(issue.title)
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundStyle(.orange)
                            Text(issue.remediation)
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                        }
                    }
                }

                HStack(spacing: 8) {
                    Button("Fix PATH (~/\(viewModel.recommendedShellConfigFilename))") {
                        viewModel.configureShellPathAutomatically()
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)

                    Button("Copy PATH Export") {
                        viewModel.copyPathExportSnippet()
                    }
                    .controlSize(.small)

                    Button("Re-check Health") {
                        Task { await viewModel.refreshAllMetadata() }
                    }
                    .controlSize(.small)
                }

                if let bannerNotice = viewModel.bannerNotice {
                    Text(bannerNotice)
                        .font(.system(size: 11))
                        .foregroundStyle(viewModel.bannerNoticeIsSuccess ? .green : .secondary)
                }
                if let bannerError = viewModel.bannerError {
                    Text(bannerError)
                        .font(.system(size: 11))
                        .foregroundStyle(.red)
                }
            }

            Section("Custom Path Overrides") {
                HStack {
                    TextField("Custom claude-account path (optional)", text: $settings.customManagerPath)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit {
                            viewModel.handlePathsChanged()
                        }

                    Button("Browse…") {
                        if let path = choosePath(canChooseDirectories: false, canChooseFiles: true) {
                            settings.customManagerPath = path
                            viewModel.handlePathsChanged()
                        }
                    }
                }

                HStack {
                    TextField("Custom CLAUDE_ACCOUNT_HOME (optional)", text: $settings.customAccountHomePath)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit {
                            viewModel.handlePathsChanged()
                        }

                    Button("Browse…") {
                        if let path = choosePath(canChooseDirectories: true, canChooseFiles: false) {
                            settings.customAccountHomePath = path
                            viewModel.handlePathsChanged()
                        }
                    }
                }

                Button("Apply & Refresh") {
                    viewModel.handlePathsChanged()
                }
            }

            Section("ToS & Security Compliance") {
                VStack(alignment: .leading, spacing: 6) {
                    guaranteeRow("Zero Network Access: App entitlements disable both client and server networking.")
                    guaranteeRow("Zero Credential or Keychain Access: Never reads Keychain entries or local token files; delegates auth exclusively to official Claude Code.")
                    guaranteeRow("Direct Argument Execution: Invokes processes via explicit argument arrays without shell evaluation.")
                    guaranteeRow("Zero Background Polling: Watches state.json via kernel events and computes usage locally from transcript files.")
                }
                .padding(.vertical, 2)
            }
        }
        .formStyle(.grouped)
    }

    private func telemetryAccountRow(for profile: AccountProfile) -> some View {
        let verification = viewModel.verifications[profile.name] ?? .unverified
        let usage = viewModel.usageByProfile[profile.name]

        let emailText: String?
        let planText: String?
        if case .verified(let loggedIn, let email, let planTier, _, _, _) = verification, loggedIn {
            emailText = email
            planText = CachedProfileIdentity.formatPlanTier(planTier)
        } else {
            emailText = nil
            planText = nil
        }

        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text(emailText ?? profile.displayTitle)
                    .font(.system(size: 12, weight: .semibold))
                    .lineLimit(1)

                if let planText {
                    Text(planText)
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(Color.accentColor)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1.5)
                        .background(Color.accentColor.opacity(0.14), in: Capsule())
                }

                Text(profile.displayTitle)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)

                Spacer()

                if profile.isActive {
                    Text("Active")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.green)
                }
            }

            if let usage {
                let tok5h = AccountUsageSummary.formatCompactCount(usage.tokens5h)
                let tok24h = AccountUsageSummary.formatCompactCount(usage.tokens24h)
                let hist = AccountUsageSummary.formatCompactCount(usage.totalHistoricalMessages)
                Text("5h: \(usage.turns5h) turns (\(tok5h) tok) · 24h: \(usage.turns24h) turns (\(tok24h) tok) · All-time: \(hist) msgs")
                    .font(.system(size: 11))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            } else {
                Text("Usage telemetry pending…")
                    .font(.system(size: 11))
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(.vertical, 2)
    }

    private func healthRow(title: String, value: String, ok: Bool) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                .foregroundStyle(ok ? .green : .orange)
                .font(.system(size: 12))
                .padding(.top, 2)

            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.system(size: 12, weight: .medium))
                Text(value)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }
        }
    }

    private func guaranteeRow(_ text: String) -> some View {
        HStack(alignment: .top, spacing: 6) {
            Image(systemName: "checkmark.shield.fill")
                .foregroundStyle(.green)
                .font(.system(size: 11))
                .padding(.top, 2)
            Text(text)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
        }
    }

    private func choosePath(canChooseDirectories: Bool, canChooseFiles: Bool) -> String? {
        NSApp.activate(ignoringOtherApps: true)
        let panel = NSOpenPanel()
        panel.canChooseDirectories = canChooseDirectories
        panel.canChooseFiles = canChooseFiles
        panel.allowsMultipleSelection = false
        panel.showsHiddenFiles = true
        return panel.runModal() == .OK ? panel.url?.path : nil
    }
}
