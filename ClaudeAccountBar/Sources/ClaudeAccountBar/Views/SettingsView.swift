import AppKit
import SwiftUI

/// Native Raycast / Apple System Settings split-view Preferences experience.
public struct SettingsView: View {
    @Bindable public var viewModel: AppViewModel
    @Bindable public var settings: AppSettings

    @State private var expandedOverrideProfiles: Set<String> = []
    @State private var expandedSmartWorkspaces: Set<String> = []
    @State private var newPresetName: String = ""

    public init(viewModel: AppViewModel, settings: AppSettings) {
        self.viewModel = viewModel
        self.settings = settings
    }

    private var diagnosticsAttentionNeeded: Bool {
        !viewModel.snapshot.health.isHealthy || viewModel.hasAnyFailedUpdateMarker
    }

    public var body: some View {
        HStack(spacing: 0) {
            sidebarPane
                .frame(width: 210)
                .frame(maxHeight: .infinity)

            Divider()

            detailPane
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(minWidth: 740, idealWidth: 840, minHeight: 500, idealHeight: 620)
    }

    // MARK: - Split Sidebar

    private var sidebarPane: some View {
        ZStack {
            SidebarVisualEffect()

            VStack(alignment: .leading, spacing: 14) {
                sidebarHeaderBadge

                VStack(alignment: .leading, spacing: 4) {
                    ForEach(SettingsSidebarSection.allCases) { section in
                        SidebarNavButton(
                            section: section,
                            isSelected: viewModel.selectedSettingsSection == section,
                            showAttentionBadge: section == .diagnostics && diagnosticsAttentionNeeded
                        ) {
                            viewModel.selectedSettingsSection = section
                        }
                    }
                }

                Spacer(minLength: 8)

                sidebarFooter
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 14)
        }
    }

    private var sidebarHeaderBadge: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 9) {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [
                                Color(red: 0.22, green: 0.44, blue: 0.96),
                                Color(red: 0.14, green: 0.66, blue: 0.78)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .frame(width: 28, height: 28)
                    .overlay {
                        Image(systemName: "terminal.fill")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(.white)
                    }

                VStack(alignment: .leading, spacing: 1) {
                    Text("ClaudeAccountBar")
                        .font(.system(size: 12.5, weight: .semibold))
                        .lineLimit(1)

                    HStack(spacing: 4) {
                        Text("v1.5.0")
                            .font(.system(size: 9.5, weight: .semibold, design: .rounded))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(Color.primary.opacity(0.08), in: Capsule())
                    }
                }
            }

            activeSidebarProfilePill
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.primary.opacity(0.05))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.75)
        )
    }

    private var activeSidebarProfilePill: some View {
        let active = viewModel.snapshot.activeProfile
        let title = active.map { viewModel.displayTitle(for: $0) } ?? "No active profile"
        let plan = active.flatMap { planTierText(for: $0.name) }

        return HStack(spacing: 5) {
            Circle()
                .fill(active != nil ? Color.green : Color.secondary.opacity(0.5))
                .frame(width: 6, height: 6)

            Text(title)
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(.primary)
                .lineLimit(1)
                .truncationMode(.middle)

            if let plan {
                Spacer(minLength: 2)
                Text(plan)
                    .font(.system(size: 9, weight: .bold, design: .rounded))
                    .foregroundStyle(Color.accentColor)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1)
                    .background(Color.accentColor.opacity(0.14), in: Capsule())
            }
        }
    }

    private var sidebarFooter: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button {
                launchActiveOrFirstProfile()
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "play.fill")
                        .font(.system(size: 10, weight: .semibold))
                    Text("Launch Active Session")
                        .font(.system(size: 11.5, weight: .semibold))
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 4)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.regular)
            .disabled(viewModel.snapshot.profiles.isEmpty)

            HStack(spacing: 5) {
                Image(systemName: "checkmark.shield.fill")
                    .font(.system(size: 10))
                    .foregroundStyle(.green)
                Text("Offline · ToS Safe · v1.5.0")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .center)
        }
    }

    // MARK: - Detail Canvas

    private var detailPane: some View {
        VStack(alignment: .leading, spacing: 0) {
            detailHeaderBar
            Divider()

            if let bannerError = viewModel.bannerError {
                settingsToastBanner(text: bannerError, isError: true, isSuccess: false)
                    .padding(.horizontal, 20)
                    .padding(.top, 12)
            } else if let bannerNotice = viewModel.bannerNotice {
                settingsToastBanner(text: bannerNotice, isError: false, isSuccess: viewModel.bannerNoticeIsSuccess)
                    .padding(.horizontal, 20)
                    .padding(.top, 12)
            }

            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    switch viewModel.selectedSettingsSection {
                    case .accounts:
                        accountsPage
                    case .launchStudio:
                        launchStudioPage
                    case .workspaces:
                        workspacesPage
                    case .appearanceAndShortcuts:
                        appearanceAndShortcutsPage
                    case .configSync:
                        configSyncPage
                    case .diagnostics:
                        diagnosticsPage
                    }
                }
                .padding(20)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private var detailHeaderBar: some View {
        let section = viewModel.selectedSettingsSection
        return HStack(spacing: 10) {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.accentColor.opacity(0.14))
                .frame(width: 30, height: 30)
                .overlay {
                    Image(systemName: section.iconSymbol)
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(Color.accentColor)
                }

            VStack(alignment: .leading, spacing: 1) {
                Text(section.displayName)
                    .font(.system(size: 15, weight: .semibold))
                Text(sectionSubtitle(for: section))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            headerQuickAction(for: section)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 13)
    }

    @ViewBuilder
    private func headerQuickAction(for section: SettingsSidebarSection) -> some View {
        switch section {
        case .accounts:
            HStack(spacing: 8) {
                Button {
                    Task { await viewModel.refreshAllMetadata() }
                } label: {
                    Label(viewModel.isVerifyingAny ? "Refreshing…" : "Refresh", systemImage: "arrow.clockwise")
                        .font(.system(size: 11.5, weight: .medium))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(viewModel.isVerifyingAny)

                Button {
                    viewModel.openAddAccount()
                } label: {
                    Label("Add Account…", systemImage: "plus")
                        .font(.system(size: 11.5, weight: .semibold))
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            }
        case .launchStudio:
            Button("Reset Defaults") {
                settings.resetLaunchControlsToDefaults()
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        case .workspaces:
            Button {
                _ = viewModel.chooseWorkingDirectory(reopenPopoverAfter: false)
            } label: {
                Label("Choose Folder…", systemImage: "folder.badge.plus")
                    .font(.system(size: 11.5, weight: .medium))
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        case .appearanceAndShortcuts:
            EmptyView()
        case .configSync:
            Button("Sync Now") {
                viewModel.syncGlobalConfigNow()
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
            .disabled(viewModel.managedProfiles.isEmpty)
        case .diagnostics:
            Button {
                Task { await viewModel.refreshAllMetadata() }
            } label: {
                Label("Re-check Health", systemImage: "arrow.clockwise")
                    .font(.system(size: 11.5, weight: .medium))
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(viewModel.isVerifyingAny)
        }
    }

    // MARK: - 1. Accounts & Telemetry Page

    private static let curatedAccountIcons: [String] = [
        "terminal.fill",
        "sparkles",
        "briefcase.fill",
        "hammer.fill",
        "cpu",
        "bolt.fill",
        "flask.fill",
        "brain.head.profile",
        "globe",
        "person.crop.circle.fill"
    ]

    @ViewBuilder
    private var accountsPage: some View {
        SettingsSectionCard(
            title: "Telemetry Display Mode",
            subtitle: "Choose what local offline activity appears on account cards & menus. Avoids 5-hour limit pressure unless explicitly enabled."
        ) {
            VStack(alignment: .leading, spacing: 10) {
                LazyVGrid(
                    columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 2),
                    spacing: 10
                ) {
                    ForEach(UsageDisplayMode.allCases) { mode in
                        OptionTileButton(
                            title: mode == .activityAndWorkspace ? "\(mode.displayName) (Default)" : mode.displayName,
                            subtitle: mode.subtitle,
                            iconSymbol: usageDisplayIconSymbol(for: mode),
                            isSelected: settings.usageDisplayMode == mode,
                            tint: mode == .rolling5hWindow ? .orange : .accentColor
                        ) {
                            settings.usageDisplayMode = mode
                        }
                    }
                }

                HStack(spacing: 6) {
                    Image(systemName: settings.usageDisplayMode == .rolling5hWindow ? "gauge.with.dots.needle.33percent" : "checkmark.shield.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(settings.usageDisplayMode == .rolling5hWindow ? Color.orange : Color.green)
                    Text(
                        settings.usageDisplayMode == .rolling5hWindow
                            ? "Rolling 5-hour window progress bars and reset countdowns are visible."
                            : "Calm mode active: zero (5h) labels, reset countdowns, or quota gauges appear in the popover or menu bar."
                    )
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                }
            }
        }

        SettingsSectionCard(
            title: "Profile Discovery",
            subtitle: "Manage your Default (~/.claude) environment and isolated claude-account profiles."
        ) {
            VStack(alignment: .leading, spacing: 10) {
                Toggle(
                    isOn: Binding(
                        get: { settings.includeDefaultClaudeProfile },
                        set: { newValue in
                            settings.includeDefaultClaudeProfile = newValue
                            viewModel.handleIncludeDefaultChanged()
                        }
                    )
                ) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Show Default (~/.claude) Profile")
                            .font(.system(size: 12.5, weight: .medium))
                        Text("Lets you switch seamlessly between your system ~/.claude config and managed profiles.")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                }
                .toggleStyle(.switch)

                Divider()
                    .opacity(0.45)

                HStack(spacing: 10) {
                    Button {
                        viewModel.openAddAccount()
                    } label: {
                        Label("Add Account…", systemImage: "plus")
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.regular)

                    Button {
                        Task { await viewModel.refreshAllMetadata() }
                    } label: {
                        Label("Verify All Identities", systemImage: "checkmark.seal")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.regular)
                    .disabled(viewModel.isVerifyingAny)
                }
            }
        }

        let orderedProfiles = viewModel.orderedProfiles
        if orderedProfiles.isEmpty {
            SettingsSectionCard(
                title: "No Accounts Found",
                subtitle: "Create a managed profile or enable Default (~/.claude) above."
            ) {
                Text("Click '+ Add Account…' to launch the official `claude account add` login workflow in \(settings.preferredTerminal.displayName).")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
        } else {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("Discovered Accounts (\(orderedProfiles.count))")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text("Use ↑ / ↓ to reorder popover & menu slots")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.tertiary)
                }

                ForEach(Array(orderedProfiles.enumerated()), id: \.element.id) { index, profile in
                    settingsAccountCard(for: profile, index: index, total: orderedProfiles.count)
                }
            }
        }
    }

    private func settingsAccountCard(for profile: AccountProfile, index: Int, total: Int) -> some View {
        let verification = viewModel.verifications[profile.name] ?? .unverified
        let usage = viewModel.usageByProfile[profile.name]
        let diagnostics = viewModel.diagnosticsByProfile[profile.name]
        let currentOverride = settings.override(for: profile.name)
        let isExpanded = expandedOverrideProfiles.contains(profile.name)

        let email = verifiedEmailText(from: verification)
        let plan = planTierText(for: profile.name)
        let customAlias = currentOverride?.customDisplayName?.trimmingCharacters(in: .whitespacesAndNewlines)
        let isAliased = (customAlias?.isEmpty == false)
        let headerTitle = isAliased ? (customAlias ?? profile.displayTitle) : (email ?? viewModel.displayTitle(for: profile))
        let accentTint = currentOverride?.accentPreset?.tintColor ?? .accentColor

        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 10) {
                ProfileAvatarView(
                    profile: profile,
                    accentPreset: currentOverride?.accentPreset,
                    customIconSymbol: currentOverride?.customIconSymbol,
                    size: 32,
                    statusDotColor: profile.isActive ? .green : nil
                )

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(headerTitle)
                            .font(.system(size: 13, weight: .semibold))
                            .lineLimit(1)
                            .truncationMode(.middle)

                        if isAliased {
                            StatusPill(text: profile.displayTitle, tint: .secondary)
                        }

                        if let plan {
                            StatusPill(text: plan.uppercased(), tint: accentTint)
                        }

                        if profile.isActive {
                            StatusPill(text: "ACTIVE", tint: .green, dotColor: .green)
                        }

                        if currentOverride != nil {
                            StatusPill(text: "Customized", tint: currentOverride?.accentPreset?.tintColor ?? .indigo)
                        }
                    }

                    HStack(spacing: 4) {
                        if isAliased, let email {
                            Text(email)
                                .font(.system(size: 10.5))
                                .foregroundStyle(.secondary)
                            Text("·")
                                .font(.system(size: 10.5))
                                .foregroundStyle(.tertiary)
                        } else if email == nil {
                            Text(profile.displayTitle)
                                .font(.system(size: 10.5, design: .monospaced))
                                .foregroundStyle(.secondary)
                            Text("·")
                                .font(.system(size: 10.5))
                                .foregroundStyle(.tertiary)
                        }

                        Text(viewModel.shortenedPath(profile.configDir.path))
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }

                Spacer(minLength: 6)

                HStack(spacing: 5) {
                    HStack(spacing: 2) {
                        Button {
                            viewModel.moveProfile(profile, direction: -1)
                        } label: {
                            Image(systemName: "arrow.up")
                                .font(.system(size: 10, weight: .semibold))
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .disabled(index == 0)
                        .help("Move Account Up")

                        Button {
                            viewModel.moveProfile(profile, direction: 1)
                        } label: {
                            Image(systemName: "arrow.down")
                                .font(.system(size: 10, weight: .semibold))
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .disabled(index >= total - 1)
                        .help("Move Account Down")
                    }

                    Button {
                        Task { await viewModel.switchAndOpenTerminal(profile) }
                    } label: {
                        Label("Open", systemImage: "play.fill")
                            .font(.system(size: 11, weight: .semibold))
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)

                    Button {
                        Task { await viewModel.verifyProfile(profile.name) }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help("Refresh Identity & Usage")

                    Button {
                        viewModel.revealProfileInFinder(profile)
                    } label: {
                        Image(systemName: "folder")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help("Reveal in Finder")

                    if !profile.isSystemDefault {
                        Button(role: .destructive) {
                            viewModel.openRemoveProfile(profile)
                        } label: {
                            Image(systemName: "trash")
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .help("Remove Profile…")
                    }
                }
            }

            if let usage {
                usageTelemetrySummaryRow(for: usage, profile: profile)
            } else {
                Text("Local usage telemetry pending…")
                    .font(.system(size: 11))
                    .foregroundStyle(.tertiary)
            }

            if let diagnostics, diagnostics.lastUpdateFailed || diagnostics.remoteControlAtStartupEnabled {
                HStack(spacing: 8) {
                    if diagnostics.lastUpdateFailed {
                        Button {
                            viewModel.selectedSettingsSection = .diagnostics
                        } label: {
                            StatusPill(
                                text: "Auto-update failed (\(diagnostics.lastUpdateStatus ?? "error"))",
                                tint: .orange,
                                icon: "exclamationmark.triangle.fill"
                            )
                        }
                        .buttonStyle(.plain)
                    }

                    if diagnostics.remoteControlAtStartupEnabled {
                        StatusPill(
                            text: diagnostics.isSettingsSymlinked
                                ? "remoteControlAtStartup (symlinked)"
                                : "remoteControlAtStartup in settings.json",
                            tint: .indigo,
                            icon: "antenna.radiowaves.left.and.right"
                        )
                    }
                }
            }

            Divider()
                .opacity(0.45)

            Button {
                withAnimation(.easeInOut(duration: 0.16)) {
                    if isExpanded {
                        expandedOverrideProfiles.remove(profile.name)
                    } else {
                        expandedOverrideProfiles.insert(profile.name)
                    }
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.secondary)
                    Text("Customize Account & Launch Overrides")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.primary)
                    if let currentOverride {
                        Text(overrideSummaryText(currentOverride))
                            .font(.system(size: 10.5))
                            .foregroundStyle(.indigo)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    } else {
                        Text("Nickname, swatch, icon, default preset & overrides")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.tertiary)
                    }
                    Spacer()
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if isExpanded {
                perAccountOverridesEditor(for: profile)
                    .padding(.top, 4)
            }
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(profile.isActive ? accentTint.opacity(0.08) : Color.primary.opacity(0.035))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(
                    profile.isActive ? accentTint.opacity(0.55) : Color.primary.opacity(0.09),
                    lineWidth: profile.isActive ? 1.4 : 0.75
                )
        )
    }

    private func usageTelemetrySummaryRow(for usage: AccountUsageSummary, profile: AccountProfile) -> some View {
        let tok5h = AccountUsageSummary.formatCompactCount(usage.tokens5h)
        let tok24h = AccountUsageSummary.formatCompactCount(usage.tokens24h)
        let tok7d = AccountUsageSummary.formatCompactCount(usage.tokens7d)
        let hist = AccountUsageSummary.formatCompactCount(usage.totalHistoricalMessages)
        let tint = usageTint(for: usage)
        let clamped = min(1.0, max(0.0, usage.loadFraction))

        return VStack(alignment: .leading, spacing: 7) {
            if settings.usageDisplayMode == .rolling5hWindow {
                HStack(spacing: 8) {
                    GeometryReader { proxy in
                        ZStack(alignment: .leading) {
                            Capsule()
                                .fill(Color.primary.opacity(0.10))
                            Capsule()
                                .fill(tint)
                                .frame(width: max(usage.turns5h > 0 ? 6 : 0, proxy.size.width * clamped))
                        }
                    }
                    .frame(width: 96, height: 6)

                    Text("5h: \(usage.turns5h) turns (\(tok5h) tok)")
                        .font(.system(size: 11, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(.primary)

                    if let countdown = usage.resetCountdownText() {
                        StatusPill(text: countdown, tint: tint)
                    }

                    Spacer(minLength: 0)
                }
            }

            HStack(spacing: 8) {
                Text("Today: \(usage.turns24h)t (\(tok24h)) · 7d: \(usage.turns7d)t (\(tok7d)) · All-time: \(usage.totalSessions) sessions (\(hist) msgs)")
                    .font(.system(size: 10.5))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .lineLimit(2)

                Spacer(minLength: 4)

                if let topModel = RecentClaudeSession.formatModelDisplayName(usage.topModelName) {
                    StatusPill(
                        text: topModel,
                        tint: .purple,
                        icon: "cpu"
                    )
                }
            }

            if !usage.recentSessions.isEmpty {
                VStack(alignment: .leading, spacing: 5) {
                    Text("Recent Sessions (1-Click Resume)")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.tertiary)

                    ForEach(Array(usage.recentSessions.prefix(3))) { session in
                        HStack(spacing: 7) {
                            Image(systemName: "folder.fill")
                                .font(.system(size: 10))
                                .foregroundStyle(.secondary)

                            Text(session.projectName)
                                .font(.system(size: 11, weight: .semibold))
                                .lineLimit(1)
                                .truncationMode(.middle)

                            if let branch = session.gitBranch, !branch.isEmpty {
                                HStack(spacing: 2.5) {
                                    Image(systemName: "arrow.triangle.branch")
                                        .font(.system(size: 8.5, weight: .semibold))
                                    Text(branch)
                                        .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                }
                                .foregroundStyle(.teal)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1.5)
                                .background(Color.teal.opacity(0.11), in: Capsule())
                            }

                            if let model = RecentClaudeSession.formatModelDisplayName(session.modelName) {
                                Text(model)
                                    .font(.system(size: 9.5, weight: .medium))
                                    .foregroundStyle(.secondary)
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 1.5)
                                    .background(Color.primary.opacity(0.07), in: Capsule())
                            }

                            Spacer(minLength: 4)

                            Text("\(RecentClaudeSession.formatRelativeAge(from: session.lastActiveAt)) · \(session.turnCount)t")
                                .font(.system(size: 10))
                                .monospacedDigit()
                                .foregroundStyle(.tertiary)

                            Button {
                                Task {
                                    await viewModel.resumeRecentSession(session, for: profile)
                                }
                            } label: {
                                Label("Resume", systemImage: "play.circle.fill")
                                    .font(.system(size: 10.5, weight: .semibold))
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.mini)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(Color.primary.opacity(0.03))
                        )
                    }
                }
            }
        }
    }

    private func perAccountOverridesEditor(for profile: AccountProfile) -> some View {
        let overrideValue = settings.override(for: profile.name) ?? ProfileLaunchOverride(profileName: profile.name)
        let overrideDir = overrideValue.workingDirectoryPath?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text("Nickname")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(width: 120, alignment: .leading)

                TextField(
                    "Optional friendly display name (e.g. Work Engineering)…",
                    text: Binding(
                        get: { settings.override(for: profile.name)?.customDisplayName ?? "" },
                        set: { newValue in
                            var updated = settings.override(for: profile.name) ?? ProfileLaunchOverride(profileName: profile.name)
                            updated.customDisplayName = newValue
                            settings.setOverride(updated, for: profile.name)
                        }
                    )
                )
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 11.5))

                if !(overrideValue.customDisplayName?.isEmpty ?? true) {
                    Button("Clear") {
                        var updated = overrideValue
                        updated.customDisplayName = nil
                        settings.setOverride(updated, for: profile.name)
                    }
                    .controlSize(.small)
                }
            }

            HStack(spacing: 8) {
                Text("Accent Swatch")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(width: 120, alignment: .leading)

                HStack(spacing: 7) {
                    ForEach(ProfileAccentPreset.allCases) { preset in
                        let isSelected = overrideValue.accentPreset == preset
                        Button {
                            var updated = settings.override(for: profile.name) ?? ProfileLaunchOverride(profileName: profile.name)
                            updated.accentPreset = (isSelected ? nil : preset)
                            settings.setOverride(updated, for: profile.name)
                        } label: {
                            Circle()
                                .fill(
                                    LinearGradient(
                                        colors: preset.gradientColors,
                                        startPoint: .topLeading,
                                        endPoint: .bottomTrailing
                                    )
                                )
                                .frame(width: 20, height: 20)
                                .overlay {
                                    if isSelected {
                                        Image(systemName: "checkmark")
                                            .font(.system(size: 9.5, weight: .bold))
                                            .foregroundStyle(.white)
                                    }
                                }
                                .overlay {
                                    Circle()
                                        .strokeBorder(
                                            isSelected ? Color.primary.opacity(0.65) : Color.white.opacity(0.25),
                                            lineWidth: isSelected ? 1.5 : 0.75
                                        )
                                }
                        }
                        .buttonStyle(.plain)
                        .help(preset.displayName)
                    }

                    if overrideValue.accentPreset != nil {
                        Button("Auto") {
                            var updated = overrideValue
                            updated.accentPreset = nil
                            settings.setOverride(updated, for: profile.name)
                        }
                        .controlSize(.mini)
                    }
                }

                Spacer()
            }

            HStack(alignment: .center, spacing: 8) {
                Text("Avatar Icon")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(width: 120, alignment: .leading)

                HStack(spacing: 5) {
                    ForEach(Self.curatedAccountIcons, id: \.self) { symbol in
                        let isSelected = overrideValue.customIconSymbol == symbol
                        let activeTint = overrideValue.accentPreset?.tintColor ?? .accentColor
                        Button {
                            var updated = settings.override(for: profile.name) ?? ProfileLaunchOverride(profileName: profile.name)
                            updated.customIconSymbol = (isSelected ? nil : symbol)
                            settings.setOverride(updated, for: profile.name)
                        } label: {
                            Image(systemName: symbol)
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundStyle(isSelected ? activeTint : .secondary)
                                .frame(width: 24, height: 24)
                                .background(
                                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                                        .fill(isSelected ? activeTint.opacity(0.16) : Color.primary.opacity(0.05))
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                                        .strokeBorder(isSelected ? activeTint.opacity(0.6) : Color.clear, lineWidth: 1)
                                )
                        }
                        .buttonStyle(.plain)
                    }

                    if overrideValue.customIconSymbol != nil {
                        Button("Default") {
                            var updated = overrideValue
                            updated.customIconSymbol = nil
                            settings.setOverride(updated, for: profile.name)
                        }
                        .controlSize(.mini)
                    }
                }

                Spacer()
            }

            Divider()
                .opacity(0.45)

            HStack(spacing: 8) {
                Text("Default Preset")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(width: 120, alignment: .leading)

                Picker(
                    "Default Preset",
                    selection: Binding<String?>(
                        get: { settings.override(for: profile.name)?.defaultPresetID },
                        set: { newValue in
                            var updated = settings.override(for: profile.name) ?? ProfileLaunchOverride(profileName: profile.name)
                            updated.defaultPresetID = newValue
                            settings.setOverride(updated, for: profile.name)
                        }
                    )
                ) {
                    Text("None (Use Global Controls)").tag(String?.none)
                    Divider()
                    ForEach(settings.allPresets) { preset in
                        Text(preset.name).tag(String?.some(preset.id))
                    }
                }
                .labelsHidden()
                .frame(maxWidth: 250, alignment: .leading)

                Spacer()
            }

            HStack(spacing: 8) {
                Text("Working Folder")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(width: 120, alignment: .leading)

                Text(overrideDir.isEmpty ? "Inherit Global (\(viewModel.workingDirectoryBasename))" : viewModel.shortenedPath(overrideDir))
                    .font(.system(size: 11.5, design: overrideDir.isEmpty ? .default : .monospaced))
                    .foregroundStyle(overrideDir.isEmpty ? .secondary : .primary)
                    .lineLimit(1)
                    .truncationMode(.middle)

                Spacer()

                Button("Choose…") {
                    if let path = choosePath(canChooseDirectories: true, canChooseFiles: false) {
                        var updated = overrideValue
                        updated.workingDirectoryPath = path
                        settings.setOverride(updated, for: profile.name)
                    }
                }
                .controlSize(.small)

                if !overrideDir.isEmpty {
                    Button("Clear") {
                        var updated = overrideValue
                        updated.workingDirectoryPath = nil
                        settings.setOverride(updated, for: profile.name)
                    }
                    .controlSize(.small)
                }
            }

            HStack(spacing: 8) {
                Text("Permission Mode")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(width: 120, alignment: .leading)

                Picker(
                    "Permission Mode",
                    selection: Binding<ClaudePermissionMode?>(
                        get: { settings.override(for: profile.name)?.permissionMode },
                        set: { newValue in
                            var updated = settings.override(for: profile.name) ?? ProfileLaunchOverride(profileName: profile.name)
                            updated.permissionMode = newValue
                            settings.setOverride(updated, for: profile.name)
                        }
                    )
                ) {
                    Text("Inherit Global (\(settings.permissionMode.shortLabel))").tag(ClaudePermissionMode?.none)
                    Divider()
                    ForEach(ClaudePermissionMode.allCases) { mode in
                        Text(mode.displayName).tag(ClaudePermissionMode?.some(mode))
                    }
                }
                .labelsHidden()
                .frame(maxWidth: 250, alignment: .leading)

                Spacer()
            }

            HStack(spacing: 8) {
                Text("Model Override")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(width: 120, alignment: .leading)

                Picker(
                    "Model Override",
                    selection: Binding<ClaudeModelChoice?>(
                        get: { settings.override(for: profile.name)?.modelChoice },
                        set: { newValue in
                            var updated = settings.override(for: profile.name) ?? ProfileLaunchOverride(profileName: profile.name)
                            updated.modelChoice = newValue
                            settings.setOverride(updated, for: profile.name)
                        }
                    )
                ) {
                    Text("Inherit Global (\(settings.modelChoice.shortLabel))").tag(ClaudeModelChoice?.none)
                    Divider()
                    ForEach(ClaudeModelChoice.allCases) { choice in
                        Text(choice.displayName).tag(ClaudeModelChoice?.some(choice))
                    }
                }
                .labelsHidden()
                .frame(maxWidth: 250, alignment: .leading)

                Spacer()
            }

            HStack(spacing: 8) {
                Text("Effort Override")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(width: 120, alignment: .leading)

                Picker(
                    "Effort Override",
                    selection: Binding<ClaudeEffortLevel?>(
                        get: { settings.override(for: profile.name)?.effortLevel },
                        set: { newValue in
                            var updated = settings.override(for: profile.name) ?? ProfileLaunchOverride(profileName: profile.name)
                            updated.effortLevel = newValue
                            settings.setOverride(updated, for: profile.name)
                        }
                    )
                ) {
                    Text("Inherit Global (\(settings.effortLevel.shortLabel))").tag(ClaudeEffortLevel?.none)
                    Divider()
                    ForEach(ClaudeEffortLevel.allCases) { level in
                        Text(level.displayName).tag(ClaudeEffortLevel?.some(level))
                    }
                }
                .labelsHidden()
                .frame(maxWidth: 250, alignment: .leading)

                Spacer()
            }

            HStack(spacing: 8) {
                Text("Remote Control (/rc)")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(width: 120, alignment: .leading)

                Picker(
                    "Remote Control Override",
                    selection: Binding<RemoteControlLaunchMode?>(
                        get: { settings.override(for: profile.name)?.remoteControlMode },
                        set: { newValue in
                            var updated = settings.override(for: profile.name) ?? ProfileLaunchOverride(profileName: profile.name)
                            updated.remoteControlMode = newValue
                            settings.setOverride(updated, for: profile.name)
                        }
                    )
                ) {
                    Text("Inherit Global (\(settings.remoteControlMode.shortLabel))").tag(RemoteControlLaunchMode?.none)
                    Divider()
                    ForEach(RemoteControlLaunchMode.allCases) { mode in
                        Text(mode.displayName).tag(RemoteControlLaunchMode?.some(mode))
                    }
                }
                .labelsHidden()
                .frame(maxWidth: 250, alignment: .leading)

                Spacer()

                if settings.override(for: profile.name) != nil {
                    Button("Reset Account Customization") {
                        settings.setOverride(nil, for: profile.name)
                    }
                    .controlSize(.small)
                }
            }
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.primary.opacity(0.035))
        )
    }

    // MARK: - 2. Launch Studio Page

    @ViewBuilder
    private var launchStudioPage: some View {
        liveCommandPreviewCard
        workflowPresetsCard
        permissionModeGridCard
        modelAndEffortCard
        sessionAndWorktreeCard
        contextAndSessionIntelligenceCard
        runtimeAndStabilityCard
        portableBackupCard
    }

    private var contextAndSessionIntelligenceCard: some View {
        SettingsSectionCard(
            title: "Context & Session Intelligence",
            subtitle: "Configure automatic compaction (--autocompact), session naming (--name), active subagent, system prompt additions, and Claude Desktop launch."
        ) {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 7) {
                    Text("Context Auto-Compact (--autocompact)")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(.secondary)

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(AutoCompactMode.allCases) { mode in
                                SegmentedPillButton(
                                    title: mode.displayName,
                                    isSelected: settings.autoCompactMode == mode,
                                    tint: .accentColor
                                ) {
                                    settings.autoCompactMode = mode
                                }
                            }
                        }
                    }

                    Text("Controls compaction threshold passed at launch (\(settings.autoCompactMode.cliArguments.isEmpty ? "CLI default" : settings.autoCompactMode.cliArguments.joined(separator: " "))).")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                }

                Divider()
                    .opacity(0.45)

                VStack(alignment: .leading, spacing: 7) {
                    Text("Session Naming (--name)")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(.secondary)

                    HStack(spacing: 6) {
                        ForEach(SessionNamingMode.allCases) { mode in
                            SegmentedPillButton(
                                title: mode.displayName,
                                isSelected: settings.sessionNamingMode == mode,
                                tint: .teal
                            ) {
                                settings.sessionNamingMode = mode
                            }
                        }
                    }

                    if settings.sessionNamingMode == .custom {
                        HStack(spacing: 8) {
                            TextField("Custom session name (e.g. sprint-review-api)", text: $settings.customSessionName)
                                .textFieldStyle(.roundedBorder)
                                .font(.system(size: 12, design: .monospaced))

                            if !settings.customSessionName.isEmpty {
                                Button("Clear") {
                                    settings.customSessionName = ""
                                }
                                .controlSize(.small)
                            }
                        }
                    } else if settings.sessionNamingMode == .repoAndBranch {
                        Text("Automatically derives a safe session title from the active folder & git branch.")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                    }
                }

                Divider()
                    .opacity(0.45)

                VStack(alignment: .leading, spacing: 10) {
                    VStack(alignment: .leading, spacing: 5) {
                        Text("Active Agent (--agent)")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(.secondary)

                        HStack(spacing: 8) {
                            TextField("Optional agent name (e.g. reviewer, security-auditor)", text: $settings.customAgentName)
                                .textFieldStyle(.roundedBorder)
                                .font(.system(size: 12, design: .monospaced))

                            if !settings.customAgentName.isEmpty {
                                Button("Clear") {
                                    settings.customAgentName = ""
                                }
                                .controlSize(.small)
                            }
                        }
                    }

                    VStack(alignment: .leading, spacing: 5) {
                        Text("Append System Prompt (--append-system-prompt)")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(.secondary)

                        HStack(spacing: 8) {
                            TextField("Extra system instructions passed via --append-system-prompt…", text: $settings.appendSystemPrompt)
                                .textFieldStyle(.roundedBorder)
                                .font(.system(size: 12))

                            if !settings.appendSystemPrompt.isEmpty {
                                Button("Clear") {
                                    settings.appendSystemPrompt = ""
                                }
                                .controlSize(.small)
                            }
                        }
                    }
                }

                Divider()
                    .opacity(0.45)

                Toggle("Open Session in Claude Desktop (--desktop)", isOn: $settings.openInClaudeDesktop)
                    .toggleStyle(.switch)
                    .font(.system(size: 12.5))
            }
        }
    }

    private var portableBackupCard: some View {
        SettingsSectionCard(
            title: "Portable Configuration Backup",
            subtitle: "Export or import presets, custom account themes, launch studio settings, and Smart Workspaces as JSON. Credentials and OAuth tokens are never included."
        ) {
            HStack(spacing: 10) {
                Button {
                    viewModel.exportConfigurationWithSavePanel()
                } label: {
                    Label("Export JSON…", systemImage: "square.and.arrow.up")
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.regular)

                Button {
                    viewModel.importConfigurationWithOpenPanel()
                } label: {
                    Label("Import JSON…", systemImage: "square.and.arrow.down")
                }
                .buttonStyle(.bordered)
                .controlSize(.regular)

                Spacer()
            }
        }
    }

    private var liveCommandPreviewCard: some View {
        SettingsSectionCard(
            title: "Live Launch Command",
            subtitle: "Preview of the exact arguments passed to Claude Code for the active profile."
        ) {
            VStack(alignment: .leading, spacing: 10) {
                Text(viewModel.launchCommandPreview)
                    .font(.system(size: 11.5, design: .monospaced))
                    .foregroundStyle(viewModel.launchConfigurationError == nil ? Color.white.opacity(0.92) : Color.red)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
                    .background(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .fill(Color.black.opacity(0.76))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.12), lineWidth: 0.75)
                    )

                if let configError = viewModel.launchConfigurationError {
                    Label(configError, systemImage: "exclamationmark.triangle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(.red)
                } else if !viewModel.snapshot.health.isShimAheadInPath {
                    Text("Note: PATH export is prepended automatically at launch until shell PATH setup is fixed.")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                }

                HStack(spacing: 8) {
                    Button {
                        viewModel.copyLaunchCommandPreview()
                    } label: {
                        Label("Copy", systemImage: "doc.on.doc")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)

                    Button {
                        launchActiveOrFirstProfile()
                    } label: {
                        Label("Launch Active", systemImage: "play.fill")
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .disabled(viewModel.snapshot.profiles.isEmpty)

                    Spacer()

                    Button("Reset Defaults") {
                        settings.resetLaunchControlsToDefaults()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }
        }
    }

    private var workflowPresetsCard: some View {
        SettingsSectionCard(
            title: "Workflow Presets",
            subtitle: "One-click launch configurations across permissions, model, effort, and session continuity."
        ) {
            VStack(alignment: .leading, spacing: 12) {
                LazyVGrid(
                    columns: [GridItem(.adaptive(minimum: 185), spacing: 10)],
                    spacing: 10
                ) {
                    ForEach(settings.allPresets) { preset in
                        presetTile(preset)
                    }
                }

                Divider()
                    .opacity(0.45)

                HStack(spacing: 8) {
                    TextField("Save current configuration as preset…", text: $newPresetName)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit {
                            savePresetIfValid()
                        }

                    Button {
                        savePresetIfValid()
                    } label: {
                        Label("Save Preset", systemImage: "plus")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.regular)
                    .disabled(newPresetName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }

    private func presetTile(_ preset: LaunchPreset) -> some View {
        let isMatched = presetMatchesCurrent(preset)

        return ZStack(alignment: .topTrailing) {
            OptionTileButton(
                title: preset.name,
                subtitle: preset.subtitle,
                iconSymbol: preset.iconSymbol,
                isSelected: isMatched,
                tint: .accentColor
            ) {
                viewModel.applyPreset(preset)
            }

            if !preset.isBuiltIn {
                Button {
                    settings.deleteCustomPreset(id: preset.id)
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                        .background(Circle().fill(Color(nsColor: .windowBackgroundColor)))
                }
                .buttonStyle(.plain)
                .offset(x: -6, y: 6)
                .help("Delete custom preset")
            }
        }
    }

    private var permissionModeGridCard: some View {
        SettingsSectionCard(
            title: "Permission Mode",
            subtitle: "Controls Claude Code tool approval behavior on launch."
        ) {
            LazyVGrid(
                columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 3),
                spacing: 10
            ) {
                ForEach(ClaudePermissionMode.allCases) { mode in
                    OptionTileButton(
                        title: mode.displayName,
                        subtitle: mode.cliDescription,
                        iconSymbol: mode.iconSymbol,
                        isSelected: settings.permissionMode == mode,
                        tint: permissionTileTint(for: mode)
                    ) {
                        settings.permissionMode = mode
                    }
                }
            }
        }
    }

    private var modelAndEffortCard: some View {
        SettingsSectionCard(
            title: "Model & Reasoning Effort",
            subtitle: "Pin an explicit Claude model, fallback model, or reasoning depth."
        ) {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 7) {
                    Text("Model")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(.secondary)

                    HStack(spacing: 6) {
                        ForEach(ClaudeModelChoice.allCases) { choice in
                            SegmentedPillButton(
                                title: choice.displayName,
                                isSelected: settings.modelChoice == choice,
                                tint: .accentColor
                            ) {
                                settings.modelChoice = choice
                            }
                        }
                    }
                }

                if settings.modelChoice == .custom {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Custom Model Identifier (--model)")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(.secondary)
                        TextField("e.g. claude-opus-4-6", text: $settings.customModelName)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 12, design: .monospaced))
                    }
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text("Fallback Model (optional, --fallback-model)")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.secondary)
                    TextField("e.g. sonnet", text: $settings.fallbackModelName)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 12, design: .monospaced))
                }

                Divider()
                    .opacity(0.45)

                VStack(alignment: .leading, spacing: 7) {
                    Text("Reasoning Effort (--effort)")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(.secondary)

                    HStack(spacing: 6) {
                        ForEach(ClaudeEffortLevel.allCases) { effort in
                            SegmentedPillButton(
                                title: effort.displayName,
                                isSelected: settings.effortLevel == effort,
                                tint: .indigo
                            ) {
                                settings.effortLevel = effort
                            }
                        }
                    }
                }
            }
        }
    }

    private var sessionAndWorktreeCard: some View {
        SettingsSectionCard(
            title: "Session Continuity & Git Worktree",
            subtitle: "Choose whether new terminal sessions start fresh, continue, or open the picker."
        ) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    ForEach(ClaudeSessionMode.allCases) { mode in
                        OptionTileButton(
                            title: mode.displayName,
                            subtitle: sessionSubtitle(for: mode),
                            iconSymbol: mode.iconSymbol,
                            isSelected: settings.sessionMode == mode,
                            tint: .accentColor
                        ) {
                            settings.sessionMode = mode
                        }
                    }
                }

                Divider()
                    .opacity(0.45)

                Toggle(isOn: $settings.forkSessionOnResume) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Fork Session on Resume (--fork-session)")
                            .font(.system(size: 12.5, weight: .medium))
                        Text("Creates a new session ID instead of mutating the original conversation history.")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                }
                .toggleStyle(.switch)

                Toggle(isOn: $settings.worktreeOnLaunch) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Isolated Git Worktree (--worktree)")
                            .font(.system(size: 12.5, weight: .medium))
                        Text("Starts Claude Code in a separate Git worktree for parallel tasks.")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                }
                .toggleStyle(.switch)
            }
        }
    }

    private var runtimeAndStabilityCard: some View {
        let rcProfiles = viewModel.profilesWithRemoteControlAtStartup

        return SettingsSectionCard(
            title: "Runtime, Remote Control & Stability",
            subtitle: "Prevent startup /rc crashes, configure Chrome/IDE bridges, or pass extra CLI flags."
        ) {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 7) {
                    Text("Remote Control (/rc) at Startup")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(.secondary)

                    HStack(spacing: 6) {
                        ForEach(RemoteControlLaunchMode.allCases) { mode in
                            SegmentedPillButton(
                                title: mode.displayName,
                                isSelected: settings.remoteControlMode == mode,
                                tint: mode == .forceOff ? .teal : (mode == .forceOn ? .indigo : .accentColor)
                            ) {
                                settings.remoteControlMode = mode
                            }
                        }
                    }

                    if !rcProfiles.isEmpty {
                        HStack(spacing: 8) {
                            Image(systemName: "info.circle.fill")
                                .foregroundStyle(settings.remoteControlMode == .followConfig ? .orange : .teal)
                            Text(
                                settings.remoteControlMode == .followConfig
                                    ? "remoteControlAtStartup is enabled in settings.json for \(rcProfiles.map(\.displayTitle).joined(separator: ", ")). Switch to 'Off' to prevent /rc startup errors."
                                    : "remoteControlAtStartup detected in \(rcProfiles.map(\.displayTitle).joined(separator: ", ")), currently overridden at launch."
                            )
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)

                            Spacer(minLength: 4)

                            if settings.remoteControlMode == .followConfig {
                                Button("Set Off") {
                                    viewModel.suppressRemoteControlStartup()
                                }
                                .buttonStyle(.borderedProminent)
                                .tint(.orange)
                                .controlSize(.small)
                            }
                        }
                        .padding(9)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill((settings.remoteControlMode == .followConfig ? Color.orange : Color.teal).opacity(0.09))
                        )
                    }
                }

                VStack(alignment: .leading, spacing: 7) {
                    Text("Chrome Integration")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(.secondary)

                    HStack(spacing: 6) {
                        ForEach(ChromeIntegrationMode.allCases) { mode in
                            SegmentedPillButton(
                                title: mode.displayName,
                                isSelected: settings.chromeMode == mode,
                                tint: .accentColor
                            ) {
                                settings.chromeMode = mode
                            }
                        }
                    }
                }

                Divider()
                    .opacity(0.45)

                VStack(alignment: .leading, spacing: 8) {
                    Toggle("IDE Auto-Connect (--ide)", isOn: $settings.connectIDEOnLaunch)
                    Toggle("Safe Mode (--safe-mode) — disable third-party plugins & custom hooks", isOn: $settings.safeModeOnLaunch)
                    Toggle("Bare Minimal Mode (--bare) — skip hooks, plugins & MCP discovery", isOn: $settings.bareModeOnLaunch)
                    Toggle("Verbose Logs (--verbose)", isOn: $settings.verboseOnLaunch)
                }
                .toggleStyle(.switch)
                .font(.system(size: 12.5))

                Divider()
                    .opacity(0.45)

                VStack(alignment: .leading, spacing: 5) {
                    Text("Additional CLI Flags")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(.secondary)

                    TextField("e.g. --max-turns 20 --append-system-prompt-file prompt.md", text: $settings.additionalClaudeFlags)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 12, design: .monospaced))

                    flagValidationStatus
                }
            }
        }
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

    // MARK: - 3. Workspaces Page

    @ViewBuilder
    private var workspacesPage: some View {
        let currentDir = settings.defaultWorkingDirectoryPath.trimmingCharacters(in: .whitespacesAndNewlines)
        let hasExplicitDir = !currentDir.isEmpty
        let isPinned = hasExplicitDir && settings.isWorkingDirectoryPinned(currentDir)

        SettingsSectionCard(
            title: "Active Working Directory",
            subtitle: "Default project directory when opening Claude Code from the popover or classic menu."
        ) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill((viewModel.isWorkingDirectoryValid ? Color.accentColor : Color.orange).opacity(0.14))
                        .frame(width: 36, height: 36)
                        .overlay {
                            Image(systemName: viewModel.isWorkingDirectoryValid ? "folder.fill" : "exclamationmark.triangle.fill")
                                .font(.system(size: 16))
                                .foregroundStyle(viewModel.isWorkingDirectoryValid ? Color.accentColor : Color.orange)
                        }

                    VStack(alignment: .leading, spacing: 2) {
                        Text(viewModel.workingDirectoryBasename)
                            .font(.system(size: 13.5, weight: .semibold))
                        Text(viewModel.displayWorkingDirectory)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .textSelection(.enabled)
                    }

                    Spacer(minLength: 8)

                    if hasExplicitDir {
                        Button {
                            settings.togglePinnedWorkingDirectory(currentDir)
                        } label: {
                            Label(isPinned ? "Pinned" : "Pin", systemImage: isPinned ? "star.fill" : "star")
                        }
                        .buttonStyle(.bordered)
                        .tint(isPinned ? .yellow : .secondary)
                        .controlSize(.small)
                    }

                    Button("Choose Folder…") {
                        _ = viewModel.chooseWorkingDirectory(reopenPopoverAfter: false)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)

                    Button("Use Home (~)") {
                        viewModel.clearWorkingDirectory()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(!hasExplicitDir)
                }

                if !viewModel.isWorkingDirectoryValid {
                    Label("This directory does not currently exist on disk. Choose another folder or reset to Home (~).", systemImage: "exclamationmark.triangle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(.orange)
                }
            }
        }

        SettingsSectionCard(
            title: "Smart Workspaces",
            subtitle: "Per-repository rules with custom labels, preferred accounts, workflow presets, --continue, and companion --add-dir folders.",
            trailing: AnyView(
                Button {
                    if let path = choosePath(canChooseDirectories: true, canChooseFiles: false) {
                        if !settings.isWorkingDirectoryPinned(path) {
                            settings.togglePinnedWorkingDirectory(path)
                        }
                        expandedSmartWorkspaces.insert(path)
                    }
                } label: {
                    Label("Pin Folder…", systemImage: "plus")
                }
                .controlSize(.small)
            )
        ) {
            if settings.pinnedWorkingDirectoryPaths.isEmpty {
                Text("No Smart Workspaces pinned yet. Click 'Pin Folder…' or star any recent folder below to configure per-repo launch rules.")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
            } else {
                VStack(spacing: 10) {
                    ForEach(settings.pinnedWorkingDirectoryPaths, id: \.self) { pinnedPath in
                        smartWorkspaceCard(for: pinnedPath)
                    }
                }
            }
        }

        SettingsSectionCard(
            title: "Recent Folders",
            subtitle: "Recently selected repositories and project roots.",
            trailing: AnyView(
                Button("Clear Recent") {
                    viewModel.clearRecentWorkingDirectories()
                }
                .controlSize(.small)
                .disabled(settings.recentWorkingDirectoryPaths.isEmpty)
            )
        ) {
            if settings.recentWorkingDirectoryPaths.isEmpty {
                Text("No recent folders recorded yet.")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
            } else {
                VStack(spacing: 8) {
                    ForEach(settings.recentWorkingDirectoryPaths, id: \.self) { recentPath in
                        workspaceRow(path: recentPath, isPinnedSection: false)
                    }
                }
            }
        }
    }

    private func smartWorkspaceCard(for path: String) -> some View {
        let isCurrent = path == settings.defaultWorkingDirectoryPath
        let rule = settings.workspaceRule(for: path)
        let leaf = URL(fileURLWithPath: path, isDirectory: true).lastPathComponent
        let title = rule?.displayName ?? (leaf.isEmpty ? path : leaf)
        let isExpanded = expandedSmartWorkspaces.contains(path)
        let preferredProfile = rule?.preferredProfileName.flatMap { name in
            viewModel.orderedProfiles.first(where: { $0.name == name })
        }
        let preferredPreset = rule?.preferredPresetID.flatMap { id in
            settings.allPresets.first(where: { $0.id == id })
        }

        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 9) {
                Button {
                    viewModel.selectRecentWorkingDirectory(path)
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: isCurrent ? "checkmark.circle.fill" : "star.fill")
                            .foregroundStyle(isCurrent ? Color.green : Color.yellow)
                            .frame(width: 16)

                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text(title)
                                    .font(.system(size: 12.5, weight: .semibold))
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)

                                if let rule, rule.customLabel != nil, !leaf.isEmpty {
                                    StatusPill(text: leaf, tint: .secondary)
                                }

                                if let preferredProfile {
                                    StatusPill(
                                        text: viewModel.displayTitle(for: preferredProfile),
                                        tint: .indigo,
                                        icon: "person.fill"
                                    )
                                } else if let preferredName = rule?.preferredProfileName {
                                    StatusPill(text: preferredName, tint: .indigo, icon: "person.fill")
                                }

                                if let preferredPreset {
                                    StatusPill(text: preferredPreset.name, tint: .blue, icon: preferredPreset.iconSymbol)
                                }

                                if rule?.autoContinue == true {
                                    StatusPill(text: "--continue", tint: .teal)
                                }

                                if let extraCount = rule?.additionalDirectories.count, extraCount > 0 {
                                    StatusPill(text: "+\(extraCount) --add-dir", tint: .purple)
                                }
                            }

                            Text(viewModel.shortenedPath(path))
                                .font(.system(size: 10.5, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }

                        Spacer()
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                Button {
                    Task {
                        await viewModel.launchWorkspace(
                            path: path,
                            fallbackProfile: viewModel.snapshot.activeProfile ?? viewModel.orderedProfiles.first
                        )
                    }
                } label: {
                    Label("Launch", systemImage: "play.fill")
                        .font(.system(size: 10.5, weight: .semibold))
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .disabled(viewModel.orderedProfiles.isEmpty)

                Button {
                    withAnimation(.easeInOut(duration: 0.16)) {
                        if isExpanded {
                            expandedSmartWorkspaces.remove(path)
                        } else {
                            expandedSmartWorkspaces.insert(path)
                        }
                    }
                } label: {
                    Image(systemName: isExpanded ? "chevron.up" : "slider.horizontal.3")
                        .font(.system(size: 11, weight: .medium))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("Configure Smart Workspace Rules")

                Button {
                    settings.togglePinnedWorkingDirectory(path)
                } label: {
                    Image(systemName: "star.fill")
                        .foregroundStyle(Color.yellow)
                }
                .buttonStyle(.plain)
                .help("Unpin Smart Workspace")
            }

            if isExpanded {
                smartWorkspaceRuleEditor(for: path)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(isCurrent ? Color.accentColor.opacity(0.08) : Color.primary.opacity(0.03))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(isCurrent ? Color.accentColor.opacity(0.35) : Color.primary.opacity(0.08), lineWidth: 0.75)
        )
    }

    private func smartWorkspaceRuleEditor(for path: String) -> some View {
        let currentRule = settings.workspaceRule(for: path) ?? WorkspaceRule(folderPath: path)

        return VStack(alignment: .leading, spacing: 9) {
            Divider()
                .opacity(0.45)

            HStack(spacing: 8) {
                Text("Custom Label")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(width: 125, alignment: .leading)

                TextField(
                    "Optional workspace label (e.g. Core API, Mobile App)…",
                    text: Binding(
                        get: { settings.workspaceRule(for: path)?.customLabel ?? "" },
                        set: { newValue in
                            var updated = settings.workspaceRule(for: path) ?? WorkspaceRule(folderPath: path)
                            updated.customLabel = newValue
                            settings.setWorkspaceRule(updated, for: path)
                        }
                    )
                )
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 11.5))
            }

            HStack(spacing: 8) {
                Text("Preferred Account")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(width: 125, alignment: .leading)

                Picker(
                    "Preferred Account",
                    selection: Binding<String?>(
                        get: { settings.workspaceRule(for: path)?.preferredProfileName },
                        set: { newValue in
                            var updated = settings.workspaceRule(for: path) ?? WorkspaceRule(folderPath: path)
                            updated.preferredProfileName = newValue
                            settings.setWorkspaceRule(updated, for: path)
                        }
                    )
                ) {
                    Text("Use Currently Active Account").tag(String?.none)
                    Divider()
                    ForEach(viewModel.orderedProfiles) { profile in
                        Text(viewModel.displayTitle(for: profile)).tag(String?.some(profile.name))
                    }
                }
                .labelsHidden()
                .frame(maxWidth: 250, alignment: .leading)

                Spacer()
            }

            HStack(spacing: 8) {
                Text("Preferred Preset")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(width: 125, alignment: .leading)

                Picker(
                    "Preferred Preset",
                    selection: Binding<String?>(
                        get: { settings.workspaceRule(for: path)?.preferredPresetID },
                        set: { newValue in
                            var updated = settings.workspaceRule(for: path) ?? WorkspaceRule(folderPath: path)
                            updated.preferredPresetID = newValue
                            settings.setWorkspaceRule(updated, for: path)
                        }
                    )
                ) {
                    Text("Use Current Launch Settings").tag(String?.none)
                    Divider()
                    ForEach(settings.allPresets) { preset in
                        Text(preset.name).tag(String?.some(preset.id))
                    }
                }
                .labelsHidden()
                .frame(maxWidth: 250, alignment: .leading)

                Spacer()
            }

            Toggle(
                "Auto-continue last session (--continue) on workspace launch",
                isOn: Binding(
                    get: { settings.workspaceRule(for: path)?.autoContinue ?? false },
                    set: { newValue in
                        var updated = settings.workspaceRule(for: path) ?? WorkspaceRule(folderPath: path)
                        updated.autoContinue = newValue
                        settings.setWorkspaceRule(updated, for: path)
                    }
                )
            )
            .toggleStyle(.switch)
            .font(.system(size: 11.5))

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Companion Folders (--add-dir)")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.secondary)

                    Spacer()

                    Button {
                        if let extraPath = choosePath(canChooseDirectories: true, canChooseFiles: false) {
                            var updated = settings.workspaceRule(for: path) ?? WorkspaceRule(folderPath: path)
                            updated.additionalDirectories.append(extraPath)
                            settings.setWorkspaceRule(updated, for: path)
                        }
                    } label: {
                        Label("Add Folder…", systemImage: "folder.badge.plus")
                    }
                    .controlSize(.small)

                    if !currentRule.isEmptyCustomization {
                        Button("Reset Rule") {
                            settings.setWorkspaceRule(nil, for: path)
                        }
                        .controlSize(.small)
                    }
                }

                if currentRule.additionalDirectories.isEmpty {
                    Text("No companion directories attached. Add shared libs or docs folders passed via --add-dir.")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.tertiary)
                } else {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(currentRule.additionalDirectories, id: \.self) { extraDir in
                            HStack(spacing: 6) {
                                Image(systemName: "folder")
                                    .font(.system(size: 10))
                                    .foregroundStyle(.purple)
                                Text(viewModel.shortenedPath(extraDir))
                                    .font(.system(size: 10.5, design: .monospaced))
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                Spacer()
                                Button {
                                    var updated = currentRule
                                    updated.additionalDirectories.removeAll { $0 == extraDir }
                                    settings.setWorkspaceRule(updated, for: path)
                                } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .foregroundStyle(.secondary)
                                }
                                .buttonStyle(.plain)
                                .help("Remove companion directory")
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                        }
                    }
                }
            }
        }
        .padding(.top, 4)
    }

    private func workspaceRow(path: String, isPinnedSection: Bool) -> some View {
        let isCurrent = path == settings.defaultWorkingDirectoryPath
        let isPinned = settings.isWorkingDirectoryPinned(path)
        let leaf = URL(fileURLWithPath: path, isDirectory: true).lastPathComponent

        return HStack(spacing: 9) {
            Button {
                viewModel.selectRecentWorkingDirectory(path)
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: isCurrent ? "checkmark.circle.fill" : (isPinnedSection ? "star.fill" : "folder"))
                        .foregroundStyle(isCurrent ? Color.green : (isPinnedSection ? Color.yellow : Color.secondary))
                        .frame(width: 16)

                    VStack(alignment: .leading, spacing: 1) {
                        Text(leaf.isEmpty ? path : leaf)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                        Text(viewModel.shortenedPath(path))
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    Spacer()
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if isPinnedSection {
                Button {
                    Task {
                        await viewModel.launchWorkspace(
                            path: path,
                            fallbackProfile: viewModel.snapshot.activeProfile ?? viewModel.orderedProfiles.first
                        )
                    }
                } label: {
                    Label("Open Here", systemImage: "play.fill")
                        .font(.system(size: 10.5, weight: .semibold))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(viewModel.orderedProfiles.isEmpty)
            }

            Button {
                settings.togglePinnedWorkingDirectory(path)
            } label: {
                Image(systemName: isPinned ? "star.fill" : "star")
                    .foregroundStyle(isPinned ? Color.yellow : Color.secondary)
            }
            .buttonStyle(.plain)
            .help(isPinned ? "Unpin folder" : "Pin folder")

            if !isPinnedSection {
                Button {
                    viewModel.removeRecentWorkingDirectory(path)
                } label: {
                    Image(systemName: "xmark.circle")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("Remove from Recent Folders")
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(isCurrent ? Color.accentColor.opacity(0.08) : Color.primary.opacity(0.03))
        )
    }

    // MARK: - 4. Menu & Shortcuts Page

    @ViewBuilder
    private var appearanceAndShortcutsPage: some View {
        SettingsSectionCard(
            title: "Menu Bar Style",
            subtitle: "Choose between the interactive popover card deck or a classic AppKit dropdown menu."
        ) {
            HStack(spacing: 12) {
                ForEach(MenuBarStyleMode.allCases) { mode in
                    OptionTileButton(
                        title: mode.displayName,
                        subtitle: mode == .window
                            ? "Rich 408pt card popover with live usage & launch deck"
                            : "Compact native NSMenu dropdown for keyboard-first switching",
                        iconSymbol: mode == .window ? "macwindow.on.rectangle" : "list.bullet.rectangle",
                        isSelected: settings.menuBarStyleMode == mode,
                        tint: .accentColor
                    ) {
                        settings.menuBarStyleMode = mode
                    }
                }
            }
        }

        SettingsSectionCard(
            title: "Menu Bar Badge",
            subtitle: "Customize how the active profile and optional workspace or status dot appear in the macOS menu bar."
        ) {
            VStack(alignment: .leading, spacing: 12) {
                LazyVGrid(
                    columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 3),
                    spacing: 10
                ) {
                    ForEach(MenuBarBadgeMode.allCases) { mode in
                        OptionTileButton(
                            title: mode.displayName,
                            subtitle: badgePreviewText(for: mode),
                            iconSymbol: badgeIconSymbol(for: mode),
                            isSelected: settings.badgeMode == mode,
                            tint: .accentColor
                        ) {
                            settings.badgeMode = mode
                        }
                    }
                }

                Divider()
                    .opacity(0.45)

                Toggle("Show Active Status Dot in Menu Bar", isOn: $settings.showMenuBarStatusDot)
                    .toggleStyle(.switch)
            }
        }

        SettingsSectionCard(
            title: "Popover Layout & Density",
            subtitle: "Customize card spacing and whether the menu bar popover opens to Accounts or Recent Sessions."
        ) {
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Popover Card Density")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(.secondary)

                    HStack(spacing: 10) {
                        ForEach(PopoverCardDensity.allCases) { density in
                            OptionTileButton(
                                title: density.displayName,
                                subtitle: density == .comfortable
                                    ? "Spacious cards with metadata badges & session resume bar"
                                    : "Tighter vertical density for switching between many profiles",
                                iconSymbol: density == .comfortable ? "rectangle.expand.vertical" : "rectangle.compress.vertical",
                                isSelected: settings.popoverCardDensity == density,
                                tint: .accentColor
                            ) {
                                settings.popoverCardDensity = density
                            }
                        }
                    }
                }

                VStack(alignment: .leading, spacing: 6) {
                    Text("Default Popover View")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(.secondary)

                    HStack(spacing: 10) {
                        ForEach(PopoverDefaultTab.allCases) { tab in
                            OptionTileButton(
                                title: tab.displayName,
                                subtitle: tab == .accounts
                                    ? "Opens to your ordered account deck & quick launch controls"
                                    : "Opens directly to cross-account recent Claude sessions",
                                iconSymbol: tab == .accounts ? "person.2.fill" : "clock.arrow.circlepath",
                                isSelected: settings.popoverDefaultTab == tab,
                                tint: .teal
                            ) {
                                settings.popoverDefaultTab = tab
                            }
                        }
                    }
                }
            }
        }

        SettingsSectionCard(
            title: "Preferred Terminal App",
            subtitle: "Used when launching Claude sessions, adding accounts, or running maintenance commands."
        ) {
            LazyVGrid(
                columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 2),
                spacing: 10
            ) {
                ForEach(PreferredTerminal.allCases) { terminal in
                    let installed = viewModel.isTerminalInstalled(terminal)
                    OptionTileButton(
                        title: terminal.displayName,
                        subtitle: installed ? "Installed on this Mac" : "Not installed",
                        iconSymbol: "apple.terminal",
                        isSelected: settings.preferredTerminal == terminal,
                        tint: installed ? .accentColor : .secondary,
                        statusDotColor: installed ? .green : .gray.opacity(0.45)
                    ) {
                        settings.preferredTerminal = terminal
                    }
                }
            }
        }

        SettingsSectionCard(
            title: "Startup, Alerts & Global Hotkeys",
            subtitle: "Background LaunchAgent registration, switch HUD, and Carbon global shortcuts."
        ) {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Toggle(
                        "Launch at Login",
                        isOn: Binding(
                            get: { settings.launchAtLogin },
                            set: { viewModel.setLaunchAtLogin($0) }
                        )
                    )
                    .toggleStyle(.switch)

                    Spacer()

                    loginItemBadge
                }

                Text("~/Library/LaunchAgents/com.claudeaccountbar.app.plist")
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)

                if let launchError = settings.launchAtLoginError {
                    Text(launchError)
                        .font(.system(size: 11))
                        .foregroundStyle(.orange)
                }

                Divider()
                    .opacity(0.45)

                Toggle("Show Switch HUD & System Notifications", isOn: $settings.showSwitchNotifications)
                    .toggleStyle(.switch)

                Divider()
                    .opacity(0.45)

                HStack {
                    Toggle(
                        "Enable Global Hotkeys",
                        isOn: Binding(
                            get: { settings.globalHotKeysEnabled },
                            set: { viewModel.updateHotKeysEnabled($0) }
                        )
                    )
                    .toggleStyle(.switch)

                    Spacer()

                    if !settings.globalHotKeysEnabled {
                        StatusPill(text: "Disabled", tint: .secondary)
                    } else if viewModel.isHotKeyActive {
                        StatusPill(text: "Active (No Accessibility Prompt)", tint: .green, dotColor: .green)
                    } else {
                        StatusPill(text: "Unavailable", tint: .orange, icon: "exclamationmark.triangle.fill")
                    }
                }

                VStack(alignment: .leading, spacing: 8) {
                    hotkeyLegendRow(keys: ["⌃", "⌥", "⌘", "1–9"], label: "Switch directly to profile slot 1–9")
                    hotkeyLegendRow(keys: ["⌃", "⌥", "⌘", "N"], label: "Cycle to the next profile")
                }
                .padding(.top, 2)
            }
        }
    }

    @ViewBuilder
    private var loginItemBadge: some View {
        switch settings.loginItemMode {
        case .launchAgent:
            StatusPill(text: "Active (LaunchAgent)", tint: .green, dotColor: .green)
        case .smAppService:
            StatusPill(text: "Active (SMAppService)", tint: .green, dotColor: .green)
        case .disabled:
            StatusPill(text: "Disabled", tint: .secondary)
        }
    }

    private func hotkeyLegendRow(keys: [String], label: String) -> some View {
        HStack(spacing: 8) {
            HStack(spacing: 4) {
                ForEach(keys, id: \.self) { key in
                    KeycapBadge(label: key)
                }
            }
            Text(label)
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
            Spacer()
        }
    }

    // MARK: - 5. Config Sync Page

    @ViewBuilder
    private var configSyncPage: some View {
        let symlinkedSettingsProfiles = viewModel.managedProfiles.filter {
            viewModel.linkState(for: .settingsJSON, profile: $0) == .managedSymlink
        }

        SettingsSectionCard(
            title: "Global ~/.claude Symlink Sync",
            subtitle: "Share non-credential rules, commands, agents, and skills into managed profile directories without overwriting local files."
        ) {
            VStack(alignment: .leading, spacing: 12) {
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
                .toggleStyle(.switch)

                HStack(spacing: 8) {
                    Button("Sync Now") {
                        viewModel.syncGlobalConfigNow()
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .disabled(viewModel.managedProfiles.isEmpty)

                    Button("Remove Managed Symlinks") {
                        viewModel.removeManagedConfigSymlinks()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(viewModel.managedProfiles.isEmpty)
                }

                Button {
                    convertAllSettingsJSONSymlinks(symlinkedSettingsProfiles)
                } label: {
                    Label("Convert settings.json Symlinks to Independent Copies", systemImage: "doc.on.doc")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(symlinkedSettingsProfiles.isEmpty)
                .help("Materializes a per-profile copy of settings.json so profiles do not share remoteControlAtStartup.")

                if let syncStatus = viewModel.syncStatusMessage {
                    Text(syncStatus)
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .padding(8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
            }
        }

        SettingsSectionCard(
            title: "Allowlisted Config Items",
            subtitle: "Live symlink and copy status across each managed profile."
        ) {
            VStack(spacing: 10) {
                configSyncItemRow(
                    item: .claudeMD,
                    binding: $settings.syncClaudeMD,
                    description: "Shared system instructions and project guidelines."
                )
                configSyncItemRow(
                    item: .settingsJSON,
                    binding: $settings.syncSettingsJSON,
                    description: "Claude Code preferences. Independent copies prevent profiles from colliding on remoteControlAtStartup."
                )
                configSyncItemRow(
                    item: .commands,
                    binding: $settings.syncCommandsDir,
                    description: "Custom slash commands directory."
                )
                configSyncItemRow(
                    item: .agents,
                    binding: $settings.syncAgentsDir,
                    description: "Custom subagent definitions directory."
                )
                configSyncItemRow(
                    item: .skills,
                    binding: $settings.syncSkillsDir,
                    description: "Reusable skill bundles directory."
                )
            }
        }

        SettingsSectionCard(
            title: "Zero-Credential Exclusion Shield",
            subtitle: "Strict allowlist enforced by ConfigSyncService."
        ) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "hand.raised.fill")
                    .font(.system(size: 16))
                    .foregroundStyle(.green)
                    .padding(.top, 2)

                Text("Credential files, session locks, authentication caches, and token files are strictly excluded and never symlinked, copied, or read.")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func configSyncItemRow(
        item: ConfigSyncItem,
        binding: Binding<Bool>,
        description: String
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top) {
                Toggle(isOn: binding) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.displayName)
                            .font(.system(size: 12.5, weight: .semibold, design: .monospaced))
                        Text(description)
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                }
                .toggleStyle(.checkbox)
                .disabled(!settings.syncGlobalConfigEnabled)

                Spacer()
            }

            if viewModel.managedProfiles.isEmpty {
                Text("No managed profiles discovered yet.")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.tertiary)
                    .padding(.leading, 22)
            } else {
                LazyVGrid(
                    columns: [GridItem(.adaptive(minimum: 180), spacing: 6)],
                    alignment: .leading,
                    spacing: 6
                ) {
                    ForEach(viewModel.managedProfiles) { profile in
                        let linkState = viewModel.linkState(for: item, profile: profile)
                        HStack(spacing: 6) {
                            Text(profile.name)
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundStyle(.primary)
                                .lineLimit(1)

                            StatusPill(text: linkState.displayName, tint: linkStateTint(linkState))

                            if item == .settingsJSON && linkState == .managedSymlink {
                                Button("Unlink") {
                                    viewModel.unlinkSettingsJSONToLocalCopy(for: profile)
                                }
                                .buttonStyle(.plain)
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(Color.accentColor)
                            }
                        }
                        .padding(.horizontal, 7)
                        .padding(.vertical, 4)
                        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    }
                }
                .padding(.leading, 22)
            }
        }
        .padding(11)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(Color.primary.opacity(0.03))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.07), lineWidth: 0.75)
        )
    }

    // MARK: - 6. Diagnostics Page

    @ViewBuilder
    private var diagnosticsPage: some View {
        claudeMaintenanceCard
        installationAndPathCard
        customPathsAndHygieneCard
        complianceShieldCard
    }

    private var claudeMaintenanceCard: some View {
        let rcProfiles = viewModel.profilesWithRemoteControlAtStartup

        return SettingsSectionCard(
            title: "Claude Code Maintenance",
            subtitle: "Resolve auto-update alerts (.last-update-result.json) and startup Remote Control (/rc) errors."
        ) {
            VStack(alignment: .leading, spacing: 12) {
                if viewModel.orderedProfiles.isEmpty {
                    Text("No Claude Code profiles discovered yet.")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                } else {
                    VStack(spacing: 8) {
                        ForEach(viewModel.orderedProfiles) { profile in
                            let diag = viewModel.diagnosticsByProfile[profile.name]
                            profileDiagnosticRow(profile: profile, diagnostics: diag)
                        }
                    }
                }

                Divider()
                    .opacity(0.45)

                HStack(spacing: 8) {
                    Button {
                        Task { await viewModel.runClaudeUpdateInTerminal() }
                    } label: {
                        Label("Update Claude Code", systemImage: "arrow.down.circle")
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)

                    Button {
                        Task { await viewModel.runClaudeDoctorInTerminal() }
                    } label: {
                        Label("Run Claude Doctor", systemImage: "stethoscope")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)

                    Button("Clear Stale Update Alert") {
                        viewModel.clearStaleAutoUpdateWarnings()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(!viewModel.hasAnyFailedUpdateMarker)

                    Button {
                        viewModel.suppressRemoteControlStartup()
                    } label: {
                        if settings.remoteControlMode == .forceOff {
                            Label("Remote Control: Off", systemImage: "checkmark.circle.fill")
                        } else {
                            Text("Set Remote Control → Off")
                        }
                    }
                    .buttonStyle(.bordered)
                    .tint(settings.remoteControlMode == .forceOff ? .teal : .orange)
                    .controlSize(.small)
                    .disabled(settings.remoteControlMode == .forceOff && rcProfiles.isEmpty)
                }
            }
        }
    }

    private func profileDiagnosticRow(profile: AccountProfile, diagnostics: ProfileDiagnostics?) -> some View {
        let updateFailed = diagnostics?.lastUpdateFailed ?? false
        let rcEnabled = diagnostics?.remoteControlAtStartupEnabled ?? false

        return HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(viewModel.displayTitle(for: profile))
                    .font(.system(size: 12, weight: .semibold))
                Text(viewModel.shortenedPath(profile.configDir.path))
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

            Spacer(minLength: 8)

            if updateFailed, let diagnostics {
                let statusPart = diagnostics.lastUpdateStatus ?? "failed"
                let versionPart = diagnostics.lastUpdateVersionFrom.map { " on \($0)" } ?? ""
                StatusPill(
                    text: "Auto-update failed: \(statusPart)\(versionPart)",
                    tint: .orange,
                    icon: "exclamationmark.triangle.fill"
                )
            } else {
                StatusPill(text: "Updater OK", tint: .green, dotColor: .green)
            }

            if rcEnabled {
                StatusPill(
                    text: diagnostics?.isSettingsSymlinked == true ? "/rc startup (symlink)" : "/rc startup",
                    tint: settings.remoteControlMode == .forceOff ? .teal : .indigo,
                    icon: "antenna.radiowaves.left.and.right"
                )
            } else {
                StatusPill(text: "/rc clean", tint: .secondary)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(updateFailed ? Color.orange.opacity(0.08) : Color.primary.opacity(0.03))
        )
    }

    private var installationAndPathCard: some View {
        SettingsSectionCard(
            title: "Installation & PATH Health",
            subtitle: "Verifies the claude-account CLI, shim order in PATH, state.json, and official Claude Code."
        ) {
            VStack(alignment: .leading, spacing: 10) {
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
                    Divider()
                        .opacity(0.45)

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
                    .buttonStyle(.bordered)
                    .controlSize(.small)

                    Button("Re-check Health") {
                        Task { await viewModel.refreshAllMetadata() }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
                .padding(.top, 2)
            }
        }
    }

    private var customPathsAndHygieneCard: some View {
        SettingsSectionCard(
            title: "Custom Paths & Environment Hygiene",
            subtitle: "Override binary/state locations or control whether inherited authentication env vars are stripped."
        ) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    TextField("Custom claude-account path (optional)", text: $settings.customManagerPath)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 12, design: .monospaced))
                        .onSubmit {
                            viewModel.handlePathsChanged()
                        }

                    Button("Browse…") {
                        if let path = choosePath(canChooseDirectories: false, canChooseFiles: true) {
                            settings.customManagerPath = path
                            viewModel.handlePathsChanged()
                        }
                    }
                    .controlSize(.small)
                }

                HStack(spacing: 8) {
                    TextField("Custom CLAUDE_ACCOUNT_HOME (optional)", text: $settings.customAccountHomePath)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 12, design: .monospaced))
                        .onSubmit {
                            viewModel.handlePathsChanged()
                        }

                    Button("Browse…") {
                        if let path = choosePath(canChooseDirectories: true, canChooseFiles: false) {
                            settings.customAccountHomePath = path
                            viewModel.handlePathsChanged()
                        }
                    }
                    .controlSize(.small)
                }

                HStack {
                    Button("Apply & Refresh") {
                        viewModel.handlePathsChanged()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)

                    Spacer()
                }

                Divider()
                    .opacity(0.45)

                Toggle("Preserve Auth Env Vars (ANTHROPIC_*)", isOn: $settings.preserveAuthEnvironment)
                    .toggleStyle(.switch)

                Text("By default, ANTHROPIC_API_KEY, ANTHROPIC_AUTH_TOKEN, and CLAUDE_CODE_OAUTH_TOKEN are stripped from child commands so the selected profile always wins. Enable only if you intentionally override profile authentication.")
                    .font(.system(size: 11))
                    .foregroundStyle(settings.preserveAuthEnvironment ? .orange : .secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var complianceShieldCard: some View {
        SettingsSectionCard(
            title: "Anthropic ToS Compliance Shield",
            subtitle: "Architectural guarantees verified by SecurityGuardrailTests and app entitlements."
        ) {
            LazyVGrid(
                columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 2),
                spacing: 10
            ) {
                compliancePillar(
                    icon: "wifi.slash",
                    title: "Zero Networking Frameworks",
                    detail: "App entitlements explicitly disable both network client and server access."
                )
                compliancePillar(
                    icon: "lock.shield",
                    title: "Zero Keychain or Token Files",
                    detail: "Delegates auth exclusively to official Claude Code without reading token files."
                )
                compliancePillar(
                    icon: "terminal",
                    title: "Direct Argument Arrays",
                    detail: "Invokes subprocesses via explicit argument arrays without shell evaluation."
                )
                compliancePillar(
                    icon: "waveform.path.ecg",
                    title: "Local Filesystem Telemetry",
                    detail: "Watches state.json via kernel events and reads local transcript summaries offline."
                )
            }
        }
    }

    private func compliancePillar(icon: String, title: String, detail: String) -> some View {
        HStack(alignment: .top, spacing: 9) {
            Image(systemName: icon)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.green)
                .frame(width: 22, height: 22)

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 12, weight: .semibold))
                Text(detail)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.green.opacity(0.06), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(Color.green.opacity(0.20), lineWidth: 0.75)
        )
    }

    // MARK: - Helpers

    private func usageDisplayIconSymbol(for mode: UsageDisplayMode) -> String {
        switch mode {
        case .activityAndWorkspace:
            return "folder.badge.gearshape"
        case .dailyAndWeeklyVolume:
            return "chart.bar.fill"
        case .minimalIdentity:
            return "person.crop.circle"
        case .rolling5hWindow:
            return "gauge.with.dots.needle.33percent"
        }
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

    private func settingsToastBanner(text: String, isError: Bool, isSuccess: Bool) -> some View {
        let tint: Color = isError ? .red : (isSuccess ? .green : .accentColor)
        let icon = isError ? "exclamationmark.circle.fill" : (isSuccess ? "checkmark.circle.fill" : "info.circle.fill")

        return HStack(spacing: 8) {
            Image(systemName: icon)
                .foregroundStyle(tint)
            Text(text)
                .font(.system(size: 11.5))
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer()
            Button {
                viewModel.clearBanners()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(tint.opacity(0.11), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    private func verifiedEmailText(from verification: AccountVerificationState) -> String? {
        if case .verified(_, let email, _, _, _, _) = verification,
           let email,
           !email.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return email
        }
        return nil
    }

    private func planTierText(for profileName: String) -> String? {
        guard let verification = viewModel.verifications[profileName],
              case .verified(let loggedIn, _, let planTier, _, _, _) = verification,
              loggedIn else {
            return nil
        }
        return CachedProfileIdentity.formatPlanTier(planTier)
    }

    private func usageTint(for summary: AccountUsageSummary) -> Color {
        switch summary.loadLevel {
        case .fresh, .light:
            return .green
        case .moderate:
            return .blue
        case .heavy:
            return .orange
        }
    }

    private func linkStateTint(_ state: ConfigItemLinkState) -> Color {
        switch state {
        case .managedSymlink:
            return .blue
        case .independentCopy:
            return .green
        case .otherSymlink:
            return .purple
        case .notPresent:
            return .secondary
        }
    }

    private func permissionTileTint(for mode: ClaudePermissionMode) -> Color {
        switch mode {
        case .bypassPermissions:
            return .orange
        case .auto:
            return .blue
        case .acceptEdits:
            return .indigo
        case .plan:
            return .purple
        case .dontAsk:
            return .red
        case .standard:
            return .accentColor
        }
    }

    private func sessionSubtitle(for mode: ClaudeSessionMode) -> String {
        switch mode {
        case .newSession:
            return "Starts a clean session"
        case .continueLast:
            return "Passes --continue (-c)"
        case .resumePicker:
            return "Opens picker (--resume)"
        }
    }

    private func badgePreviewText(for mode: MenuBarBadgeMode) -> String {
        switch mode {
        case .profileName:
            return "Shows [>_ work]"
        case .emailPrefix:
            return "Shows [>_ alice]"
        case .profileAndWorkspace:
            return "Shows [>_ work · app]"
        case .numberOnly:
            return "Shows [>_ 1]"
        case .iconOnly:
            return "Icon only [>_]"
        }
    }

    private func badgeIconSymbol(for mode: MenuBarBadgeMode) -> String {
        switch mode {
        case .profileName:
            return "textformat"
        case .emailPrefix:
            return "at"
        case .profileAndWorkspace:
            return "folder.badge.person.crop"
        case .numberOnly:
            return "number.square"
        case .iconOnly:
            return "terminal"
        }
    }

    private func overrideSummaryText(_ override: ProfileLaunchOverride) -> String {
        var parts: [String] = []
        if let nickname = override.customDisplayName, !nickname.isEmpty {
            parts.append("\"\(nickname)\"")
        }
        if let accent = override.accentPreset {
            parts.append(accent.displayName)
        }
        if override.customIconSymbol != nil {
            parts.append("Icon")
        }
        if let presetID = override.defaultPresetID,
           let preset = settings.allPresets.first(where: { $0.id == presetID }) {
            parts.append(preset.name)
        }
        if let dir = override.workingDirectoryPath, !dir.isEmpty {
            parts.append(URL(fileURLWithPath: dir).lastPathComponent)
        }
        if let permission = override.permissionMode {
            parts.append(permission.shortLabel)
        }
        if let model = override.modelChoice {
            parts.append(model.shortLabel)
        }
        if let effort = override.effortLevel {
            parts.append(effort.shortLabel)
        }
        if let rc = override.remoteControlMode {
            parts.append(rc.shortLabel)
        }
        return parts.isEmpty ? "Custom" : "(\(parts.joined(separator: " · ")))"
    }

    private func presetMatchesCurrent(_ preset: LaunchPreset) -> Bool {
        settings.permissionMode == preset.permissionMode
            && settings.modelChoice == preset.modelChoice
            && settings.customModelName.trimmingCharacters(in: .whitespacesAndNewlines) == preset.customModelName
            && settings.effortLevel == preset.effortLevel
            && settings.sessionMode == preset.sessionMode
            && settings.remoteControlMode == preset.remoteControlMode
            && settings.safeModeOnLaunch == preset.safeMode
            && settings.bareModeOnLaunch == preset.bareMode
            && settings.worktreeOnLaunch == preset.useWorktree
            && settings.autoCompactMode == preset.autoCompactMode
            && settings.openInClaudeDesktop == preset.openInDesktop
    }

    private func sectionSubtitle(for section: SettingsSidebarSection) -> String {
        switch section {
        case .accounts:
            return "Telemetry display mode, account ordering, custom avatars/aliases, and 1-click session resume."
        case .launchStudio:
            return "Permissions, models, context compaction, session naming, presets, and portable JSON backup."
        case .workspaces:
            return "Default project folder, Smart Workspace rules, companion --add-dir folders, and recent history."
        case .appearanceAndShortcuts:
            return "Menu bar badge & status dot, popover density, preferred terminal app, login item, and hotkeys."
        case .configSync:
            return "Selective non-credential symlink sync and per-profile settings.json isolation."
        case .diagnostics:
            return "Updater recovery, Remote Control (/rc) control, PATH repair, and ToS guarantees."
        }
    }

    private func savePresetIfValid() {
        let trimmed = newPresetName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if settings.saveCurrentAsPreset(name: trimmed) != nil {
            newPresetName = ""
        }
    }

    private func launchActiveOrFirstProfile() {
        guard let target = viewModel.snapshot.activeProfile ?? viewModel.orderedProfiles.first else {
            return
        }
        Task {
            await viewModel.switchAndOpenTerminal(target)
        }
    }

    private func convertAllSettingsJSONSymlinks(_ profiles: [AccountProfile]) {
        for profile in profiles {
            viewModel.unlinkSettingsJSONToLocalCopy(for: profile)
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

// MARK: - Reusable Native macOS Settings Chrome

private struct SidebarVisualEffect: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .sidebar
        view.blendingMode = .withinWindow
        view.state = .followsWindowActiveState
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {}
}

private struct SidebarNavButton: View {
    let section: SettingsSidebarSection
    let isSelected: Bool
    let showAttentionBadge: Bool
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: section.iconSymbol)
                    .font(.system(size: 12.5, weight: isSelected ? .semibold : .medium))
                    .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
                    .frame(width: 18)

                Text(section.displayName)
                    .font(.system(size: 12, weight: isSelected ? .semibold : .medium))
                    .foregroundStyle(isSelected ? Color.primary : Color.primary.opacity(0.86))
                    .lineLimit(1)

                Spacer(minLength: 4)

                if showAttentionBadge {
                    Circle()
                        .fill(Color.orange)
                        .frame(width: 7, height: 7)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(
                        isSelected
                            ? Color.accentColor.opacity(0.16)
                            : (isHovered ? Color.primary.opacity(0.055) : Color.clear)
                    )
            )
            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            isHovered = hovering
        }
    }
}

private struct SettingsSectionCard<Content: View>: View {
    let title: String
    let subtitle: String?
    let trailing: AnyView?
    @ViewBuilder let content: Content

    init(
        title: String,
        subtitle: String? = nil,
        trailing: AnyView? = nil,
        @ViewBuilder content: () -> Content
    ) {
        self.title = title
        self.subtitle = subtitle
        self.trailing = trailing
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.primary)

                    if let subtitle, !subtitle.isEmpty {
                        Text(subtitle)
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                Spacer(minLength: 8)

                if let trailing {
                    trailing
                }
            }

            content
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.primary.opacity(0.035))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.085), lineWidth: 0.75)
        )
    }
}

private struct OptionTileButton: View {
    let title: String
    let subtitle: String
    let iconSymbol: String
    let isSelected: Bool
    let tint: Color
    var statusDotColor: Color? = nil
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Image(systemName: iconSymbol)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(isSelected ? tint : Color.secondary)

                    if let statusDotColor {
                        Circle()
                            .fill(statusDotColor)
                            .frame(width: 6.5, height: 6.5)
                    }

                    Spacer(minLength: 2)

                    if isSelected {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 12.5))
                            .foregroundStyle(tint)
                    }
                }

                Text(title)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)

                Text(subtitle)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(10)
            .frame(maxWidth: .infinity, minHeight: 74, alignment: .topLeading)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(
                        isSelected
                            ? tint.opacity(0.13)
                            : (isHovered ? Color.primary.opacity(0.065) : Color.primary.opacity(0.03))
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(
                        isSelected ? tint.opacity(0.65) : Color.primary.opacity(0.09),
                        lineWidth: isSelected ? 1.4 : 0.75
                    )
            )
            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            isHovered = hovering
        }
    }
}

private struct SegmentedPillButton: View {
    let title: String
    let isSelected: Bool
    let tint: Color
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 11.5, weight: isSelected ? .semibold : .medium))
                .foregroundStyle(isSelected ? tint : Color.primary.opacity(0.85))
                .lineLimit(1)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(
                            isSelected
                                ? tint.opacity(0.15)
                                : (isHovered ? Color.primary.opacity(0.06) : Color.primary.opacity(0.035))
                        )
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(
                            isSelected ? tint.opacity(0.55) : Color.primary.opacity(0.09),
                            lineWidth: isSelected ? 1.25 : 0.75
                        )
                )
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            isHovered = hovering
        }
    }
}

private struct StatusPill: View {
    let text: String
    let tint: Color
    var dotColor: Color? = nil
    var icon: String? = nil

    var body: some View {
        HStack(spacing: 4) {
            if let dotColor {
                Circle()
                    .fill(dotColor)
                    .frame(width: 5.5, height: 5.5)
            } else if let icon {
                Image(systemName: icon)
                    .font(.system(size: 9, weight: .semibold))
            }

            Text(text)
                .font(.system(size: 10, weight: .semibold, design: .rounded))
                .lineLimit(1)
        }
        .foregroundStyle(tint)
        .padding(.horizontal, 6.5)
        .padding(.vertical, 2.5)
        .background(tint.opacity(0.13), in: Capsule())
    }
}

private struct KeycapBadge: View {
    let label: String

    var body: some View {
        Text(label)
            .font(.system(size: 11, weight: .semibold, design: .rounded))
            .foregroundStyle(.primary)
            .padding(.horizontal, 6.5)
            .padding(.vertical, 3)
            .background(
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(Color.primary.opacity(0.07))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.16), lineWidth: 0.75)
            )
    }
}
