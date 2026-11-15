import AppKit
import SwiftUI

/// Native macOS Preferences window with General, Config Sync, and Paths & Security tabs.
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

            configSyncTab
                .tabItem {
                    Label("Config Sync", systemImage: "arrow.triangle.2.circlepath")
                }

            pathsAndSecurityTab
                .tabItem {
                    Label("Paths & Security", systemImage: "lock.shield")
                }
        }
        .frame(width: 500, height: 450)
    }

    private var generalTab: some View {
        Form {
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

                HStack(spacing: 10) {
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

            Section("Shortcuts & Feedback") {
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

                Toggle("Show Switch HUD & Notifications", isOn: $settings.showSwitchNotifications)

                Toggle(
                    "Launch at Login",
                    isOn: Binding(
                        get: { settings.launchAtLogin },
                        set: { viewModel.setLaunchAtLogin($0) }
                    )
                )

                if let launchError = settings.launchAtLoginError {
                    Text(launchError)
                        .font(.system(size: 11))
                        .foregroundStyle(.orange)
                }
            }
        }
        .formStyle(.grouped)
    }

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
                Text("Links selected non-credential configuration files from ~/.claude into each profile directory. Existing per-profile files are never overwritten.")
            }

            Section("Allowlisted Items") {
                Toggle("CLAUDE.md", isOn: $settings.syncClaudeMD)
                Toggle("settings.json", isOn: $settings.syncSettingsJSON)
                Toggle("commands/", isOn: $settings.syncCommandsDir)
                Toggle("agents/", isOn: $settings.syncAgentsDir)
            }
            .disabled(!settings.syncGlobalConfigEnabled)

            Section("Actions") {
                HStack(spacing: 10) {
                    Button("Sync Now") {
                        viewModel.syncGlobalConfigNow()
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(viewModel.snapshot.profiles.isEmpty)

                    Button("Remove Managed Symlinks") {
                        viewModel.removeManagedConfigSymlinks()
                    }
                    .buttonStyle(.bordered)
                    .disabled(viewModel.snapshot.profiles.isEmpty)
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

    private var pathsAndSecurityTab: some View {
        Form {
            Section("Health Check") {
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
                    title: "PATH order",
                    value: viewModel.snapshot.health.isShimAheadInPath
                        ? "Shim directory is ahead in PATH"
                        : "Shim directory is NOT ahead in PATH",
                    ok: viewModel.snapshot.health.isShimAheadInPath
                )
                healthRow(
                    title: "Official claude CLI",
                    value: viewModel.snapshot.health.realClaudeURL?.path ?? "Not found",
                    ok: viewModel.snapshot.health.realClaudeURL != nil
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

                    Button("Copy PATH Export Snippet") {
                        viewModel.copyPathExportSnippet()
                    }
                    .controlSize(.small)
                }
            }

            Section("Custom Paths") {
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

            Section("Environment & ToS Security Guarantees") {
                Toggle("Preserve ANTHROPIC_* Auth Env", isOn: $settings.preserveAuthEnvironment)

                Text("Warning: By default, ANTHROPIC_API_KEY, ANTHROPIC_AUTH_TOKEN, and CLAUDE_CODE_OAUTH_TOKEN are stripped from child commands so the selected profile always wins. Enable only if you intentionally override profile authentication.")
                    .font(.system(size: 11))
                    .foregroundStyle(settings.preserveAuthEnvironment ? .orange : .secondary)

                VStack(alignment: .leading, spacing: 6) {
                    guaranteeRow("Zero Network Access: App entitlements disable both client and server networking.")
                    guaranteeRow("Zero Credential or Keychain Access: Never reads Keychain entries or local token files; delegates auth exclusively to official Claude Code.")
                    guaranteeRow("No Shell Interpolation: Executes processes via direct argument arrays without shell evaluation.")
                    guaranteeRow("On-Demand Verification Only: Watches state.json via kernel events with zero background polling.")
                }
                .padding(.top, 4)
            }
        }
        .formStyle(.grouped)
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
        let panel = NSOpenPanel()
        panel.canChooseDirectories = canChooseDirectories
        panel.canChooseFiles = canChooseFiles
        panel.allowsMultipleSelection = false
        panel.showsHiddenFiles = true
        return panel.runModal() == .OK ? panel.url?.path : nil
    }
}
