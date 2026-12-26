import AppKit
import SwiftUI

private enum PopoverPage: Equatable {
    case roster
    case addAccount
    case removeProfile(AccountProfile)
}

/// Primary 3-zone card popover UI for `.window` menu bar style.
public struct MenuPopoverView: View {
    @Bindable public var viewModel: AppViewModel
    @Bindable public var settings: AppSettings

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var isListFocused: Bool
    @FocusState private var isSearchFieldFocused: Bool

    @State private var currentPage: PopoverPage = .roster
    @State private var activeTab: PopoverDefaultTab
    @State private var isSearchVisible = false
    @State private var searchQuery = ""
    @State private var selectedProfileIndex: Int?
    @State private var isPreviewHovered = false
    @State private var dismissedCooldownRecoveryKey: String?

    public init(viewModel: AppViewModel, settings: AppSettings) {
        self.viewModel = viewModel
        self.settings = settings
        self._activeTab = State(initialValue: settings.popoverDefaultTab)
    }

    private var shouldShowDiagnosticActionStrip: Bool {
        viewModel.hasAnyFailedUpdateMarker
            || (settings.remoteControlMode == .followConfig && !viewModel.profilesWithRemoteControlAtStartup.isEmpty)
    }

    private var orderedProfiles: [AccountProfile] {
        viewModel.orderedProfiles
    }

    private var filteredProfiles: [AccountProfile] {
        let query = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !query.isEmpty else {
            return orderedProfiles
        }
        return orderedProfiles.filter { profile in
            profileMatchesQuery(profile, query: query)
        }
    }

    private var filteredRecentSessions: [AccountRecentSessionItem] {
        let query = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let sessions = viewModel.allRecentSessions
        guard !query.isEmpty else {
            return sessions
        }
        return sessions.filter { item in
            sessionItemMatchesQuery(item, query: query)
        }
    }

    public var body: some View {
        Group {
            switch currentPage {
            case .roster:
                rosterPage
            case .addAccount:
                AddAccountInlineView(
                    viewModel: viewModel,
                    settings: settings,
                    onClose: {
                        currentPage = .roster
                        isListFocused = true
                        viewModel.onPopoverLayoutChanged?()
                    }
                )
            case .removeProfile(let profile):
                RemoveProfileInlineView(
                    profile: profile,
                    viewModel: viewModel,
                    onClose: {
                        currentPage = .roster
                        isListFocused = true
                        viewModel.onPopoverLayoutChanged?()
                    }
                )
            }
        }
        .frame(width: 408)
        .fixedSize(horizontal: false, vertical: true)
        .onAppear {
            syncInitialSelection()
            isListFocused = (currentPage == .roster && !isSearchVisible)
        }
        .onChange(of: settings.popoverDefaultTab) { _, newDefault in
            activeTab = newDefault
            viewModel.onPopoverLayoutChanged?()
        }
        .onChange(of: viewModel.snapshot.profiles) { _, _ in
            syncInitialSelection()
            viewModel.onPopoverLayoutChanged?()
        }
        .onChange(of: settings.profileSortOrder) { _, _ in
            syncInitialSelection()
            viewModel.onPopoverLayoutChanged?()
        }
        .onChange(of: settings.usageDisplayMode) { _, _ in
            viewModel.onPopoverLayoutChanged?()
        }
        .onChange(of: settings.popoverCardDensity) { _, _ in
            viewModel.onPopoverLayoutChanged?()
        }
        .onChange(of: settings.pinnedWorkingDirectoryPaths) { _, _ in
            viewModel.onPopoverLayoutChanged?()
        }
        .onChange(of: settings.workspaceRules) { _, _ in
            viewModel.onPopoverLayoutChanged?()
        }
        .onChange(of: viewModel.diagnosticsByProfile) { _, _ in
            viewModel.onPopoverLayoutChanged?()
        }
        .onChange(of: settings.remoteControlMode) { _, _ in
            viewModel.onPopoverLayoutChanged?()
        }
        .onChange(of: viewModel.bannerError) { _, _ in
            viewModel.onPopoverLayoutChanged?()
        }
        .onChange(of: viewModel.bannerNotice) { _, _ in
            viewModel.onPopoverLayoutChanged?()
        }
        .onChange(of: activeTab) { _, _ in
            viewModel.onPopoverLayoutChanged?()
        }
        .onChange(of: isSearchVisible) { _, _ in
            viewModel.onPopoverLayoutChanged?()
        }
        .onChange(of: searchQuery) { _, _ in
            syncInitialSelection()
            viewModel.onPopoverLayoutChanged?()
        }
        .onChange(of: currentPage) { _, newPage in
            isListFocused = (newPage == .roster && !isSearchVisible)
            viewModel.onPopoverLayoutChanged?()
        }
    }

    // MARK: - 3-Zone Card Roster Page

    private var rosterPage: some View {
        VStack(alignment: .leading, spacing: 0) {
            zone1Header
                .padding(.horizontal, 14)
                .padding(.top, 12)
                .padding(.bottom, 8)

            if isSearchVisible {
                searchBar
                    .padding(.horizontal, 12)
                    .padding(.bottom, 8)
            }

            if !viewModel.snapshot.health.isHealthy {
                healthAlertBanner
                    .padding(.horizontal, 12)
                    .padding(.bottom, 8)
            }

            if let snapshotError = viewModel.snapshot.errorMessage, !snapshotError.isEmpty {
                inlineToastBanner(text: snapshotError, isError: true, isSuccess: false, dismissible: false)
                    .padding(.horizontal, 12)
                    .padding(.bottom, 8)
            }

            if let bannerError = viewModel.bannerError {
                inlineToastBanner(text: bannerError, isError: true, isSuccess: false, dismissible: true)
                    .padding(.horizontal, 12)
                    .padding(.bottom, 8)
            } else if let bannerNotice = viewModel.bannerNotice {
                inlineToastBanner(
                    text: bannerNotice,
                    isError: false,
                    isSuccess: viewModel.bannerNoticeIsSuccess,
                    dismissible: true
                )
                .padding(.horizontal, 12)
                .padding(.bottom, 8)
            }

            if shouldShowDiagnosticActionStrip {
                diagnosticActionStrip
                    .padding(.horizontal, 12)
                    .padding(.bottom, 8)
            }

            if viewModel.isPopoverVisible {
                TimelineView(.periodic(from: .now, by: 30)) { timeline in
                    rosterTimelineContent(referenceDate: timeline.date)
                }
            } else {
                rosterTimelineContent(referenceDate: viewModel.snapshot.lastUpdated)
            }

            if activeTab == .accounts, !settings.pinnedWorkingDirectoryPaths.isEmpty {
                smartWorkspacesChipStrip
                    .padding(.top, 9)
            }

            zone3WorkspaceDock
                .padding(.horizontal, 12)
                .padding(.top, 10)
                .padding(.bottom, 12)
        }
        .background(keyboardShortcutBridges)
    }

    // MARK: - Zone 1: Header Switcher & Quick Actions

    private var zone1Header: some View {
        HStack(spacing: 6) {
            popoverTabSwitcher

            Spacer(minLength: 4)

            Button {
                toggleSearch()
            } label: {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle((isSearchVisible || !searchQuery.isEmpty) ? Color.accentColor : Color.secondary)
                    .frame(width: 26, height: 26)
                    .background(
                        (isSearchVisible || !searchQuery.isEmpty)
                            ? Color.accentColor.opacity(0.14)
                            : Color.primary.opacity(0.05),
                        in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .strokeBorder(
                                (isSearchVisible || !searchQuery.isEmpty) ? Color.accentColor.opacity(0.35) : Color.clear,
                                lineWidth: 0.75
                            )
                    )
                    .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
            }
            .buttonStyle(.plain)
            .help("Filter accounts, repos, and branches (⌘F)")
            .accessibilityLabel("Filter accounts, repos, and branches")

            Button {
                viewModel.clearBanners()
                currentPage = .addAccount
            } label: {
                HStack(spacing: 3.5) {
                    Image(systemName: "plus")
                        .font(.system(size: 10.5, weight: .semibold))
                    Text("Add")
                        .font(.system(size: 11.5, weight: .medium))
                }
                .foregroundStyle(.primary)
                .padding(.horizontal, 8)
                .padding(.vertical, 4.5)
                .background(Color.primary.opacity(0.065), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.09), lineWidth: 0.75)
                )
            }
            .buttonStyle(.plain)
            .help("Add a new Claude account")
            .accessibilityLabel("Add Claude account")

            Button {
                Task { await viewModel.refreshAllMetadata() }
            } label: {
                Group {
                    if viewModel.isVerifyingAny || viewModel.isLoading {
                        ProgressView()
                            .controlSize(.mini)
                    } else {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(width: 26, height: 26)
                .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
            }
            .buttonStyle(.plain)
            .disabled(viewModel.isVerifyingAny)
            .help("Refresh accounts, identity & activity")
            .accessibilityLabel("Refresh accounts, identity, and activity")

            Button {
                viewModel.openSettings()
            } label: {
                Image(systemName: "gearshape")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(width: 26, height: 26)
                    .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                    .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
            }
            .buttonStyle(.plain)
            .help("Preferences… (⌘,)")
            .accessibilityLabel("Open Preferences")
        }
    }

    private var popoverTabSwitcher: some View {
        HStack(spacing: 3) {
            tabPillButton(
                tab: .accounts,
                title: "Accounts",
                count: orderedProfiles.count
            )
            tabPillButton(
                tab: .recentSessions,
                title: "Recent",
                count: viewModel.allRecentSessions.count
            )
        }
        .padding(2.5)
        .background(Color.primary.opacity(0.055), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.075), lineWidth: 0.75)
        )
    }

    private func tabPillButton(tab: PopoverDefaultTab, title: String, count: Int) -> some View {
        let isSelected = activeTab == tab

        return Button {
            if reduceMotion {
                activeTab = tab
            } else {
                withAnimation(.easeInOut(duration: 0.14)) {
                    activeTab = tab
                }
            }
        } label: {
            HStack(spacing: 4.5) {
                Text(title)
                    .font(.system(size: 11.5, weight: isSelected ? .semibold : .medium))
                    .foregroundStyle(isSelected ? .primary : .secondary)

                Text("\(count)")
                    .font(.system(size: 10, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1)
                    .background(
                        (isSelected ? Color.accentColor.opacity(0.15) : Color.primary.opacity(0.07)),
                        in: Capsule()
                    )
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(isSelected ? Color(nsColor: .controlBackgroundColor) : Color.clear)
            )
            .shadow(color: isSelected ? Color.black.opacity(0.07) : Color.clear, radius: 1.5, x: 0, y: 1)
            .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private var searchBar: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)

            TextField("Filter accounts, repos, or branches…", text: $searchQuery)
                .textFieldStyle(.plain)
                .font(.system(size: 12))
                .focused($isSearchFieldFocused)
                .onKeyPress(.escape) {
                    closeSearch()
                    return .handled
                }

            if !searchQuery.isEmpty {
                Button {
                    searchQuery = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("Clear filter")
                .accessibilityLabel("Clear search filter")
            }

            Button {
                closeSearch()
            } label: {
                Text("Done")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.primary.opacity(0.055))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(isSearchFieldFocused ? Color.accentColor.opacity(0.55) : Color.primary.opacity(0.09), lineWidth: 0.9)
        )
    }

    private var healthAlertBanner: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .top, spacing: 7) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 12))
                    .foregroundStyle(.orange)
                    .padding(.top, 1)

                VStack(alignment: .leading, spacing: 2) {
                    if let firstIssue = viewModel.snapshot.health.issues.first {
                        Text(firstIssue.title)
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(.primary)
                        Text(firstIssue.remediation)
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if viewModel.snapshot.health.issues.count > 1 {
                        Text("+ \(viewModel.snapshot.health.issues.count - 1) additional health notice(s) in Diagnostics")
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                    }
                }
            }

            HStack(spacing: 6) {
                if viewModel.hasShimPathIssue {
                    Button {
                        viewModel.configureShellPathAutomatically()
                    } label: {
                        Label("Fix PATH", systemImage: "wand.and.stars")
                            .font(.system(size: 11, weight: .semibold))
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                }

                Button {
                    viewModel.copyPathExportSnippet()
                } label: {
                    Text("Copy PATH")
                        .font(.system(size: 11, weight: .medium))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Spacer(minLength: 0)

                Button("Diagnostics…") {
                    viewModel.openSettings(section: .diagnostics)
                }
                .buttonStyle(.plain)
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(Color.accentColor)
            }
        }
        .padding(9)
        .background(.orange.opacity(0.09), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(.orange.opacity(0.28), lineWidth: 0.75)
        )
    }

    // MARK: - Diagnostic Action Pill Strip

    private var diagnosticActionStrip: some View {
        let hasUpdateAlert = viewModel.hasAnyFailedUpdateMarker
        let hasRemoteControlRisk = settings.remoteControlMode == .followConfig
            && !viewModel.profilesWithRemoteControlAtStartup.isEmpty

        return HStack(spacing: 6) {
            if hasUpdateAlert {
                HStack(spacing: 5) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 10))
                        .foregroundStyle(.orange)

                    Text("Auto-update alert")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)

                    Button("Update") {
                        Task { await viewModel.runClaudeUpdateInTerminal() }
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.orange)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 2)
                    .background(Color.orange.opacity(0.16), in: Capsule())

                    Button("Dismiss") {
                        viewModel.clearStaleAutoUpdateWarnings()
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 2)
                    .background(Color.primary.opacity(0.07), in: Capsule())
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Color.orange.opacity(0.10), in: Capsule())
                .overlay(Capsule().strokeBorder(Color.orange.opacity(0.28), lineWidth: 0.75))
            }

            if hasRemoteControlRisk {
                HStack(spacing: 5) {
                    if !hasUpdateAlert {
                        Image(systemName: "antenna.radiowaves.left.and.right")
                            .font(.system(size: 10))
                            .foregroundStyle(.orange)

                        Text("Startup /rc active")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                    }

                    Button("Mute /rc") {
                        viewModel.suppressRemoteControlStartup()
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.orange)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color.orange.opacity(0.16), in: Capsule())
                }
                .padding(.horizontal, 7)
                .padding(.vertical, 4)
                .background(Color.orange.opacity(0.09), in: Capsule())
                .overlay(Capsule().strokeBorder(Color.orange.opacity(0.24), lineWidth: 0.75))
                .help("Prevent remoteControlAtStartup /rc startup errors at launch")
            }

            Spacer(minLength: 2)

            Button {
                viewModel.openSettings(section: .diagnostics)
            } label: {
                HStack(spacing: 3) {
                    Image(systemName: "stethoscope")
                        .font(.system(size: 10))
                    Text("Diagnostics")
                        .font(.system(size: 10, weight: .medium))
                }
                .foregroundStyle(Color.accentColor)
                .padding(.horizontal, 6)
                .padding(.vertical, 4)
                .background(Color.accentColor.opacity(0.10), in: Capsule())
            }
            .buttonStyle(.plain)
            .help("Open Claude Code Diagnostics in Preferences")
        }
    }

    // MARK: - Cooldown Recovery Strip

    private func rosterTimelineContent(referenceDate: Date) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if let recovery = activeCooldownRecoveryContext(at: referenceDate) {
                cooldownRecoveryStrip(
                    active: recovery.active,
                    remaining: recovery.remaining,
                    bestAvailable: recovery.bestAvailable,
                    dismissKey: recovery.dismissKey
                )
                .padding(.horizontal, 12)
                .padding(.bottom, 8)
            }

            Group {
                switch activeTab {
                case .accounts:
                    zone2AccountCards(referenceDate: referenceDate)
                case .recentSessions:
                    zone2RecentSessions(referenceDate: referenceDate)
                }
            }
            .padding(.horizontal, 12)
        }
    }

    private func activeCooldownRecoveryContext(
        at now: Date
    ) -> (active: AccountProfile, remaining: String, bestAvailable: AccountProfile, dismissKey: String)? {
        guard let active = orderedProfiles.first(where: \.isActive) else {
            return nil
        }
        let state = viewModel.availabilityState(for: active, now: now)
        guard case .activeCooldown(let until, _) = state,
              let remaining = ProfileAvailabilityState.formatCountdown(until: until, now: now),
              let bestAvailable = viewModel.bestAvailableProfile(excluding: [active.name], now: now) else {
            return nil
        }
        let dismissKey = "\(active.name):\(Int(until.timeIntervalSince1970))"
        guard dismissedCooldownRecoveryKey != dismissKey else {
            return nil
        }
        return (active: active, remaining: remaining, bestAvailable: bestAvailable, dismissKey: dismissKey)
    }

    private func cooldownRecoveryStrip(
        active: AccountProfile,
        remaining: String,
        bestAvailable: AccountProfile,
        dismissKey: String
    ) -> some View {
        let bestName = viewModel.displayTitle(for: bestAvailable)

        return HStack(spacing: 6) {
            Image(systemName: "clock.badge.exclamationmark")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.orange)

            Text("Active account in cooldown (\(remaining))")
                .font(.system(size: 10.5, weight: .medium))
                .monospacedDigit()
                .foregroundStyle(.primary)
                .lineLimit(1)
                .truncationMode(.tail)

            Spacer(minLength: 2)

            Button {
                Task {
                    await viewModel.switchToNextAvailableProfile()
                }
            } label: {
                Text("Switch to \(bestName)")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3.5)
                    .background(Color.orange, in: Capsule())
            }
            .buttonStyle(.plain)
            .help("Switch active Claude Code profile from \(viewModel.displayTitle(for: active)) to \(bestName)")
            .accessibilityLabel("Switch to \(bestName)")

            Button {
                dismissedCooldownRecoveryKey = dismissKey
                viewModel.onPopoverLayoutChanged?()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 18, height: 18)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Dismiss cooldown recovery suggestion")
            .accessibilityLabel("Dismiss cooldown suggestion")
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 6)
        .background(Color.orange.opacity(0.11), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(Color.orange.opacity(0.30), lineWidth: 0.75)
        )
    }

    // MARK: - Zone 2: Account Cards

    @ViewBuilder
    private func zone2AccountCards(referenceDate: Date) -> some View {
        if viewModel.isLoading && orderedProfiles.isEmpty {
            HStack(spacing: 8) {
                ProgressView()
                    .controlSize(.small)
                Text("Loading accounts…")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 24)
        } else if orderedProfiles.isEmpty {
            VStack(spacing: 8) {
                Image(systemName: "person.crop.circle.badge.plus")
                    .font(.system(size: 26))
                    .foregroundStyle(.secondary)
                Text("No Claude Code accounts yet")
                    .font(.system(size: 13, weight: .semibold))
                Text("Add a profile to switch between isolated Claude logins cleanly.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 12)

                Button {
                    currentPage = .addAccount
                } label: {
                    Label("Add Account…", systemImage: "plus")
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .padding(.top, 2)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 18)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color.primary.opacity(0.035))
            )
        } else if filteredProfiles.isEmpty {
            emptyFilterState(message: "No accounts match \"\(searchQuery)\".")
        } else {
            let inlineLimit = settings.popoverCardDensity == .compact ? 6 : 4
            if filteredProfiles.count <= inlineLimit {
                profileCardsStack(referenceDate: referenceDate)
                    .focusable()
                    .focused($isListFocused)
                    .focusEffectDisabled()
                    .onKeyPress(.upArrow) {
                        moveSelection(delta: -1)
                        return .handled
                    }
                    .onKeyPress(.downArrow) {
                        moveSelection(delta: 1)
                        return .handled
                    }
                    .onKeyPress(.return) {
                        activateSelectedProfile()
                        return .handled
                    }
            } else {
                ScrollView {
                    profileCardsStack(referenceDate: referenceDate)
                }
                .frame(height: 340)
                .focusable()
                .focused($isListFocused)
                .focusEffectDisabled()
                .onKeyPress(.upArrow) {
                    moveSelection(delta: -1)
                    return .handled
                }
                .onKeyPress(.downArrow) {
                    moveSelection(delta: 1)
                    return .handled
                }
                .onKeyPress(.return) {
                    activateSelectedProfile()
                    return .handled
                }
            }
        }
    }

    private func profileCardsStack(referenceDate: Date) -> some View {
        let spacing: CGFloat = settings.popoverCardDensity == .compact ? 6 : 8

        return VStack(spacing: spacing) {
            ForEach(Array(filteredProfiles.enumerated()), id: \.element.id) { idx, profile in
                let override = settings.override(for: profile.name)
                let hasOverride = override != nil
                let hasDiagnosticAlert = viewModel.diagnosticsByProfile[profile.name]?.lastUpdateFailed == true
                let availability = viewModel.availabilityState(for: profile, now: referenceDate)

                AccountRowView(
                    profile: profile,
                    verification: viewModel.verifications[profile.name] ?? .unverified,
                    usage: viewModel.usageByProfile[profile.name],
                    availability: availability,
                    referenceDate: referenceDate,
                    isSwitching: viewModel.isSwitchingProfile == profile.name,
                    isKeyboardSelected: selectedProfileIndex == idx,
                    hasOverride: hasOverride,
                    hasDiagnosticAlert: hasDiagnosticAlert,
                    pinnedFolders: settings.pinnedWorkingDirectoryPaths,
                    override: override,
                    usageDisplayMode: settings.usageDisplayMode,
                    cardDensity: settings.popoverCardDensity,
                    presets: settings.allPresets,
                    workspaceRules: settings.workspaceRules,
                    onSwitch: {
                        selectedProfileIndex = idx
                        Task { await viewModel.switchToProfile(profile.name) }
                    },
                    onSwitchAndOpenTerminal: {
                        selectedProfileIndex = idx
                        Task { await viewModel.switchAndOpenTerminal(profile) }
                    },
                    onChooseFolderAndLaunch: {
                        selectedProfileIndex = idx
                        Task { await viewModel.switchAndChooseFolder(profile) }
                    },
                    onVerify: {
                        Task { await viewModel.verifyProfile(profile.name) }
                    },
                    onRevealInFinder: {
                        viewModel.revealProfileInFinder(profile)
                    },
                    onRequestRemove: {
                        guard !profile.isSystemDefault else { return }
                        viewModel.clearBanners()
                        currentPage = .removeProfile(profile)
                    },
                    onOpenNewSession: {
                        selectedProfileIndex = idx
                        Task {
                            await viewModel.switchAndOpenTerminal(
                                profile,
                                sessionModeOverride: .newSession
                            )
                        }
                    },
                    onContinueLast: {
                        selectedProfileIndex = idx
                        Task {
                            await viewModel.switchAndOpenTerminal(
                                profile,
                                sessionModeOverride: .continueLast
                            )
                        }
                    },
                    onOpenResumePicker: {
                        selectedProfileIndex = idx
                        Task {
                            await viewModel.switchAndOpenTerminal(
                                profile,
                                sessionModeOverride: .resumePicker
                            )
                        }
                    },
                    onOpenSafeMode: {
                        selectedProfileIndex = idx
                        Task {
                            await viewModel.switchAndOpenTerminal(
                                profile,
                                safeModeOverride: true
                            )
                        }
                    },
                    onOpenInPinnedFolder: { folderPath in
                        selectedProfileIndex = idx
                        let folderURL = URL(fileURLWithPath: folderPath, isDirectory: true)
                        Task {
                            await viewModel.switchAndOpenTerminal(
                                profile,
                                workingDirectoryOverride: folderURL
                            )
                        }
                    },
                    onResumeRecentSession: { session in
                        selectedProfileIndex = idx
                        Task {
                            await viewModel.resumeRecentSession(session, for: profile)
                        }
                    },
                    onOpenWithPreset: { preset in
                        selectedProfileIndex = idx
                        Task {
                            await viewModel.switchAndOpenWithPreset(profile, preset: preset)
                        }
                    },
                    onOpenInDesktop: {
                        selectedProfileIndex = idx
                        Task {
                            await viewModel.switchAndOpenInDesktop(profile)
                        }
                    },
                    onConfigureInPreferences: {
                        viewModel.openSettings(section: .accounts)
                    },
                    onSwitchToNextAvailable: {
                        Task {
                            await viewModel.switchToNextAvailableProfile()
                        }
                    },
                    onMarkCooldown: { duration in
                        Task {
                            await viewModel.markProfileCooldown(profile, duration: duration)
                        }
                    },
                    onClearCooldown: {
                        Task {
                            await viewModel.clearProfileCooldown(profile)
                        }
                    }
                )
            }
        }
    }

    // MARK: - Zone 2 (Recent Tab): Cross-Account Recent Sessions

    @ViewBuilder
    private func zone2RecentSessions(referenceDate: Date) -> some View {
        if viewModel.allRecentSessions.isEmpty {
            VStack(spacing: 8) {
                Image(systemName: "clock.arrow.circlepath")
                    .font(.system(size: 26))
                    .foregroundStyle(.secondary)
                Text("No recent Claude Code sessions")
                    .font(.system(size: 13, weight: .semibold))
                Text("Recent local transcripts with valid session IDs appear here across all accounts for 1-click resume.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 14)

                Button("Switch to Accounts") {
                    activeTab = .accounts
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .padding(.top, 2)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 20)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color.primary.opacity(0.035))
            )
        } else if filteredRecentSessions.isEmpty {
            emptyFilterState(message: "No sessions match \"\(searchQuery)\".")
        } else if filteredRecentSessions.count <= 4 {
            recentSessionsStack(referenceDate: referenceDate)
        } else {
            ScrollView {
                recentSessionsStack(referenceDate: referenceDate)
            }
            .frame(height: 332)
        }
    }

    private func recentSessionsStack(referenceDate: Date) -> some View {
        VStack(spacing: settings.popoverCardDensity == .compact ? 6 : 8) {
            ForEach(filteredRecentSessions) { item in
                RecentSessionCardView(
                    item: item,
                    accountTitle: viewModel.displayTitle(for: item.profile),
                    override: settings.override(for: item.profile.name),
                    isCompact: settings.popoverCardDensity == .compact,
                    referenceDate: referenceDate,
                    onResume: {
                        Task {
                            await viewModel.resumeRecentSession(item.session, for: item.profile)
                        }
                    },
                    onOpenNewHere: {
                        let folderURL = URL(fileURLWithPath: item.session.workingDirectoryPath, isDirectory: true)
                        Task {
                            await viewModel.switchAndOpenTerminal(
                                item.profile,
                                workingDirectoryOverride: folderURL,
                                sessionModeOverride: .newSession
                            )
                        }
                    },
                    onSwitchAccount: {
                        Task {
                            await viewModel.switchToProfile(item.profile.name)
                        }
                    },
                    onRevealFolder: {
                        NSWorkspace.shared.activateFileViewerSelecting([
                            URL(fileURLWithPath: item.session.workingDirectoryPath, isDirectory: true)
                        ])
                    }
                )
            }
        }
    }

    private func emptyFilterState(message: String) -> some View {
        VStack(spacing: 8) {
            Image(systemName: "line.3.horizontal.decrease.circle")
                .font(.system(size: 24))
                .foregroundStyle(.secondary)
            Text(message)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Button("Clear Search") {
                searchQuery = ""
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 22)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.primary.opacity(0.035))
        )
    }

    // MARK: - Smart Workspaces 1-Click Chips

    private var smartWorkspacesChipStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(settings.pinnedWorkingDirectoryPaths, id: \.self) { path in
                    SmartWorkspaceChipButton(
                        path: path,
                        rule: settings.workspaceRule(for: path),
                        preferredAccountLabel: settings.workspaceRule(for: path)?.preferredProfileName.flatMap { name in
                            orderedProfiles.first(where: { $0.name == name }).map { viewModel.displayTitle(for: $0) } ?? name
                        },
                        isActiveDir: path == settings.defaultWorkingDirectoryPath,
                        onLaunch: {
                            let fallback = viewModel.snapshot.activeProfile ?? orderedProfiles.first
                            Task {
                                await viewModel.launchWorkspace(path: path, fallbackProfile: fallback)
                            }
                        },
                        onSelectAsActiveFolder: {
                            viewModel.selectRecentWorkingDirectory(path)
                        },
                        onConfigure: {
                            viewModel.openSettings(section: .workspaces)
                        }
                    )
                }
            }
            .padding(.horizontal, 12)
        }
    }

    // MARK: - Zone 3: Launch Control Deck

    private var zone3WorkspaceDock: some View {
        VStack(alignment: .leading, spacing: 9) {
            folderContextRow
            quickControlPillsRow
            Divider()
                .opacity(0.45)
            previewFooterRow
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.primary.opacity(0.045))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.085), lineWidth: 0.75)
        )
    }

    private var folderContextRow: some View {
        let currentDir = settings.defaultWorkingDirectoryPath.trimmingCharacters(in: .whitespacesAndNewlines)
        let hasExplicitDir = !currentDir.isEmpty
        let isPinned = hasExplicitDir && settings.isWorkingDirectoryPinned(currentDir)
        let activeRule = hasExplicitDir ? settings.workspaceRule(for: currentDir) : nil

        return HStack(spacing: 7) {
            Image(systemName: viewModel.isWorkingDirectoryValid ? "folder.fill" : "exclamationmark.triangle.fill")
                .font(.system(size: 13.5))
                .foregroundStyle(viewModel.isWorkingDirectoryValid ? Color.accentColor : Color.orange)
                .frame(width: 18, height: 18)

            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 5) {
                    Text(activeRule?.displayName ?? viewModel.workingDirectoryBasename)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(viewModel.isWorkingDirectoryValid ? AnyShapeStyle(.primary) : AnyShapeStyle(Color.orange))
                        .lineLimit(1)
                        .truncationMode(.middle)

                    if let activeRule, !activeRule.additionalDirectories.isEmpty {
                        Text("+\(activeRule.additionalDirectories.count) dir")
                            .font(.system(size: 9, weight: .semibold, design: .rounded))
                            .foregroundStyle(Color.accentColor)
                            .padding(.horizontal, 4.5)
                            .padding(.vertical, 1)
                            .background(Color.accentColor.opacity(0.13), in: Capsule())
                    }
                }

                if !viewModel.workingDirectoryParentDisplay.isEmpty {
                    Text(viewModel.workingDirectoryParentDisplay)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
            .help(hasExplicitDir ? settings.defaultWorkingDirectoryPath : "Home Directory (~)")

            Spacer(minLength: 4)

            if hasExplicitDir {
                Button {
                    settings.togglePinnedWorkingDirectory(currentDir)
                } label: {
                    Image(systemName: isPinned ? "star.fill" : "star")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(isPinned ? Color.yellow : Color.secondary)
                        .frame(width: 22, height: 22)
                        .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                }
                .buttonStyle(.plain)
                .help(isPinned ? "Unpin current workspace" : "Pin current workspace")
                .accessibilityLabel(isPinned ? "Unpin current workspace" : "Pin current workspace")
            }

            Menu {
                if !settings.pinnedWorkingDirectoryPaths.isEmpty {
                    Section("Smart Workspaces") {
                        ForEach(settings.pinnedWorkingDirectoryPaths, id: \.self) { pinnedPath in
                            let rule = settings.workspaceRule(for: pinnedPath)
                            let label = rule?.displayName ?? URL(fileURLWithPath: pinnedPath).lastPathComponent
                            Button {
                                viewModel.selectRecentWorkingDirectory(pinnedPath)
                            } label: {
                                if pinnedPath == settings.defaultWorkingDirectoryPath {
                                    Label("\(label) — \(viewModel.shortenedPath(pinnedPath))", systemImage: "checkmark")
                                } else {
                                    Label("\(label) — \(viewModel.shortenedPath(pinnedPath))", systemImage: "star.fill")
                                }
                            }
                        }
                    }
                }

                if !settings.recentWorkingDirectoryPaths.isEmpty {
                    Section("Recent Folders") {
                        ForEach(settings.recentWorkingDirectoryPaths.prefix(8), id: \.self) { recentPath in
                            Button {
                                viewModel.selectRecentWorkingDirectory(recentPath)
                            } label: {
                                if recentPath == settings.defaultWorkingDirectoryPath {
                                    Label(viewModel.shortenedPath(recentPath), systemImage: "checkmark")
                                } else {
                                    Text(viewModel.shortenedPath(recentPath))
                                }
                            }
                        }
                    }
                }

                if settings.pinnedWorkingDirectoryPaths.isEmpty && settings.recentWorkingDirectoryPaths.isEmpty {
                    Text("No pinned or recent folders")
                }

                Divider()

                Button("Use Home (~)") {
                    viewModel.clearWorkingDirectory()
                }
                .disabled(!hasExplicitDir)

                Button("Manage Smart Workspaces…") {
                    viewModel.openSettings(section: .workspaces)
                }

                Button("Clear Recent Folders") {
                    viewModel.clearRecentWorkingDirectories()
                    viewModel.clearWorkingDirectory()
                }
                .disabled(settings.recentWorkingDirectoryPaths.isEmpty && !hasExplicitDir)
            } label: {
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(width: 22, height: 22)
                    .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("Smart Workspaces & Recent Folders")
            .accessibilityLabel("Smart Workspaces and Recent Folders")

            Button("Choose…") {
                _ = viewModel.chooseWorkingDirectory(reopenPopoverAfter: true)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
    }

    private var quickControlPillsRow: some View {
        HStack(spacing: 6) {
            permissionControlPill
            modelEffortControlPill
            sessionControlPill
            Spacer(minLength: 2)
            runtimeMaintenancePill
        }
    }

    private var permissionControlPill: some View {
        let mode = settings.permissionMode
        let tint = permissionTint(for: mode)

        return Menu {
            Section("Permission Mode") {
                ForEach(ClaudePermissionMode.allCases) { option in
                    Button {
                        settings.permissionMode = option
                    } label: {
                        if settings.permissionMode == option {
                            Label(option.displayName, systemImage: "checkmark")
                        } else {
                            Label(option.displayName, systemImage: option.iconSymbol)
                        }
                    }
                }
            }
            Divider()
            Button("Open Launch Studio…") {
                viewModel.openSettings(section: .launchStudio)
            }
        } label: {
            pillLabel(
                icon: mode.iconSymbol,
                text: mode.shortLabel,
                tint: tint,
                isEmphasized: mode != .standard,
                showChevron: true
            )
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help(mode.cliDescription)
    }

    private var modelEffortControlPill: some View {
        let isCustomActive = settings.modelChoice != .defaultModel || settings.effortLevel != .defaultEffort

        return Menu {
            Section("Model") {
                ForEach(ClaudeModelChoice.allCases) { choice in
                    Button {
                        settings.modelChoice = choice
                    } label: {
                        let title = (choice == .custom && !settings.customModelName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                            ? "Custom (\(settings.customModelName.trimmingCharacters(in: .whitespacesAndNewlines)))"
                            : choice.displayName
                        if settings.modelChoice == choice {
                            Label(title, systemImage: "checkmark")
                        } else {
                            Text(title)
                        }
                    }
                }
            }

            Section("Reasoning Effort") {
                ForEach(ClaudeEffortLevel.allCases) { effort in
                    Button {
                        settings.effortLevel = effort
                    } label: {
                        if settings.effortLevel == effort {
                            Label(effort.displayName, systemImage: "checkmark")
                        } else {
                            Text(effort.displayName)
                        }
                    }
                }
            }

            Section("Workflow Presets") {
                ForEach(settings.allPresets) { preset in
                    Button {
                        viewModel.applyPreset(preset)
                    } label: {
                        Label(preset.name, systemImage: preset.iconSymbol)
                    }
                }
            }

            Divider()
            Button("Open Launch Studio…") {
                viewModel.openSettings(section: .launchStudio)
            }
        } label: {
            pillLabel(
                icon: "cpu",
                text: modelEffortPillTitle,
                tint: isCustomActive ? Color.accentColor : Color.secondary,
                isEmphasized: isCustomActive,
                showChevron: true
            )
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Select Claude model, reasoning effort, or a Launch Preset")
    }

    private var sessionControlPill: some View {
        let isEmphasized = settings.sessionMode != .newSession || settings.worktreeOnLaunch || settings.forkSessionOnResume
        let labelText = settings.worktreeOnLaunch
            ? "\(settings.sessionMode.shortLabel) · WT"
            : settings.sessionMode.shortLabel

        return Menu {
            Section("Session Continuity") {
                ForEach(ClaudeSessionMode.allCases) { mode in
                    Button {
                        settings.sessionMode = mode
                    } label: {
                        if settings.sessionMode == mode {
                            Label(mode.displayName, systemImage: "checkmark")
                        } else {
                            Label(mode.displayName, systemImage: mode.iconSymbol)
                        }
                    }
                }
            }
            Divider()
            Button {
                settings.forkSessionOnResume.toggle()
            } label: {
                if settings.forkSessionOnResume {
                    Label("Fork Session (--fork-session)", systemImage: "checkmark")
                } else {
                    Text("Fork Session (--fork-session)")
                }
            }

            Button {
                settings.worktreeOnLaunch.toggle()
            } label: {
                if settings.worktreeOnLaunch {
                    Label("Isolated Git Worktree (--worktree)", systemImage: "checkmark")
                } else {
                    Text("Isolated Git Worktree (--worktree)")
                }
            }
        } label: {
            pillLabel(
                icon: settings.sessionMode.iconSymbol,
                text: labelText,
                tint: isEmphasized ? Color.accentColor : Color.secondary,
                isEmphasized: isEmphasized,
                showChevron: true
            )
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Session continuity & Git worktree flags")
    }

    private var runtimeMaintenancePill: some View {
        let badgeTitle: String?
        let badgeTint: Color
        if settings.openInClaudeDesktop {
            badgeTitle = "Desktop"
            badgeTint = .purple
        } else if settings.remoteControlMode == .forceOff {
            badgeTitle = "RC Off"
            badgeTint = .teal
        } else if settings.safeModeOnLaunch {
            badgeTitle = "Safe"
            badgeTint = .orange
        } else if settings.remoteControlMode == .forceOn {
            badgeTitle = "RC On"
            badgeTint = .indigo
        } else if settings.autoCompactMode != .defaultMode {
            badgeTitle = settings.autoCompactMode.shortLabel
            badgeTint = .accentColor
        } else {
            badgeTitle = nil
            badgeTint = .secondary
        }

        return Menu {
            Menu("Auto-Compact (--autocompact)") {
                ForEach(AutoCompactMode.allCases) { mode in
                    Button {
                        settings.autoCompactMode = mode
                    } label: {
                        if settings.autoCompactMode == mode {
                            Label(mode.displayName, systemImage: "checkmark")
                        } else {
                            Text(mode.displayName)
                        }
                    }
                }
            }

            Menu("Remote Control (/rc)") {
                ForEach(RemoteControlLaunchMode.allCases) { mode in
                    Button {
                        settings.remoteControlMode = mode
                    } label: {
                        if settings.remoteControlMode == mode {
                            Label(mode.displayName, systemImage: "checkmark")
                        } else {
                            Text(mode.displayName)
                        }
                    }
                }
            }

            Menu("Chrome Integration") {
                ForEach(ChromeIntegrationMode.allCases) { mode in
                    Button {
                        settings.chromeMode = mode
                    } label: {
                        if settings.chromeMode == mode {
                            Label(mode.displayName, systemImage: "checkmark")
                        } else {
                            Text(mode.displayName)
                        }
                    }
                }
            }

            Divider()

            toggleMenuButton("Open in Claude Desktop (--desktop)", isOn: settings.openInClaudeDesktop) {
                settings.openInClaudeDesktop.toggle()
            }
            toggleMenuButton("Safe Mode (--safe-mode)", isOn: settings.safeModeOnLaunch) {
                settings.safeModeOnLaunch.toggle()
            }
            toggleMenuButton("Bare Minimal Mode (--bare)", isOn: settings.bareModeOnLaunch) {
                settings.bareModeOnLaunch.toggle()
            }
            toggleMenuButton("IDE Auto-Connect (--ide)", isOn: settings.connectIDEOnLaunch) {
                settings.connectIDEOnLaunch.toggle()
            }
            toggleMenuButton("Verbose Logs (--verbose)", isOn: settings.verboseOnLaunch) {
                settings.verboseOnLaunch.toggle()
            }
            toggleMenuButton("Isolated Git Worktree (--worktree)", isOn: settings.worktreeOnLaunch) {
                settings.worktreeOnLaunch.toggle()
            }

            Divider()

            Button("Update Claude Code") {
                Task { await viewModel.runClaudeUpdateInTerminal() }
            }
            Button("Run Claude Doctor") {
                Task { await viewModel.runClaudeDoctorInTerminal() }
            }
            Button("Open Launch Studio…") {
                viewModel.openSettings(section: .launchStudio)
            }
        } label: {
            if let badgeTitle {
                pillLabel(
                    icon: "ellipsis",
                    text: badgeTitle,
                    tint: badgeTint,
                    isEmphasized: true,
                    showChevron: false
                )
            } else {
                Image(systemName: "ellipsis")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(Color.primary.opacity(0.06), in: Capsule())
                    .overlay(Capsule().strokeBorder(Color.primary.opacity(0.085), lineWidth: 0.75))
            }
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Context threshold, Desktop mode, Remote Control (/rc), and maintenance")
        .accessibilityLabel("More runtime and maintenance options")
    }

    private var previewFooterRow: some View {
        HStack(spacing: 8) {
            Button {
                viewModel.copyLaunchCommandPreview()
            } label: {
                HStack(spacing: 5) {
                    Text(viewModel.launchCommandPreview)
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(viewModel.launchConfigurationError == nil ? Color.secondary : Color.red)
                        .lineLimit(1)
                        .truncationMode(.tail)

                    if isPreviewHovered {
                        Text("Copy")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(Color.accentColor)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1.5)
                            .background(Color.accentColor.opacity(0.14), in: Capsule())
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { hovering in
                isPreviewHovered = hovering
            }
            .help("Click to copy launch command:\n\(viewModel.launchCommandPreview)")

            Button("Quit") {
                NSApplication.shared.terminate(nil)
            }
            .buttonStyle(.plain)
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 4)
            .help("Quit ClaudeAccountBar (⌘Q)")
        }
    }

    // MARK: - Helpers & Filtering

    private func profileMatchesQuery(_ profile: AccountProfile, query: String) -> Bool {
        if profile.name.lowercased().contains(query)
            || profile.displayTitle.lowercased().contains(query)
            || viewModel.displayTitle(for: profile).lowercased().contains(query) {
            return true
        }
        if let customName = settings.override(for: profile.name)?.customDisplayName?.lowercased(),
           customName.contains(query) {
            return true
        }
        if case .verified(_, let email, let planTier, _, _, _) = viewModel.verifications[profile.name] {
            if let email, email.lowercased().contains(query) {
                return true
            }
            if let formattedPlan = CachedProfileIdentity.formatPlanTier(planTier)?.lowercased(),
               formattedPlan.contains(query) {
                return true
            }
        }
        if let sessions = viewModel.usageByProfile[profile.name]?.recentSessions {
            for session in sessions {
                if session.projectName.lowercased().contains(query)
                    || session.workingDirectoryPath.lowercased().contains(query)
                    || (session.gitBranch?.lowercased().contains(query) ?? false) {
                    return true
                }
            }
        }
        return false
    }

    private func sessionItemMatchesQuery(_ item: AccountRecentSessionItem, query: String) -> Bool {
        if item.session.projectName.lowercased().contains(query)
            || item.session.workingDirectoryPath.lowercased().contains(query)
            || (item.session.gitBranch?.lowercased().contains(query) ?? false)
            || item.profile.name.lowercased().contains(query)
            || viewModel.displayTitle(for: item.profile).lowercased().contains(query) {
            return true
        }
        if let model = RecentClaudeSession.formatModelDisplayName(item.session.modelName)?.lowercased(),
           model.contains(query) {
            return true
        }
        if case .verified(_, let email, _, _, _, _) = viewModel.verifications[item.profile.name],
           let email, email.lowercased().contains(query) {
            return true
        }
        return false
    }

    private func toggleSearch() {
        if isSearchVisible {
            closeSearch()
        } else {
            isSearchVisible = true
            DispatchQueue.main.async {
                isSearchFieldFocused = true
            }
        }
    }

    private func closeSearch() {
        searchQuery = ""
        isSearchVisible = false
        isSearchFieldFocused = false
        isListFocused = (currentPage == .roster)
    }

    private func pillLabel(
        icon: String,
        text: String,
        tint: Color,
        isEmphasized: Bool,
        showChevron: Bool
    ) -> some View {
        HStack(spacing: 4) {
            Image(systemName: icon)
                .font(.system(size: 9.5, weight: .semibold))
            Text(text)
                .font(.system(size: 10.5, weight: isEmphasized ? .semibold : .medium))
                .lineLimit(1)
            if showChevron {
                Image(systemName: "chevron.down")
                    .font(.system(size: 7.5, weight: .bold))
                    .opacity(0.75)
            }
        }
        .foregroundStyle(isEmphasized ? tint : Color.secondary)
        .padding(.horizontal, 8)
        .padding(.vertical, 4.5)
        .background(
            Capsule()
                .fill(isEmphasized ? tint.opacity(0.14) : Color.primary.opacity(0.06))
        )
        .overlay(
            Capsule()
                .strokeBorder(
                    isEmphasized ? tint.opacity(0.35) : Color.primary.opacity(0.085),
                    lineWidth: 0.75
                )
        )
    }

    @ViewBuilder
    private func toggleMenuButton(_ title: String, isOn: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            if isOn {
                Label(title, systemImage: "checkmark")
            } else {
                Text(title)
            }
        }
    }

    private var modelEffortPillTitle: String {
        let modelPart: String
        switch settings.modelChoice {
        case .defaultModel:
            modelPart = "Default"
        case .custom:
            let custom = settings.customModelName.trimmingCharacters(in: .whitespacesAndNewlines)
            modelPart = custom.isEmpty ? "Custom" : String(custom.prefix(12))
        case .opus, .sonnet, .fable, .haiku:
            modelPart = settings.modelChoice.shortLabel
        }

        if settings.effortLevel == .defaultEffort {
            return modelPart
        }
        if settings.modelChoice == .defaultModel {
            return settings.effortLevel.shortLabel
        }
        return "\(modelPart) · \(settings.effortLevel.shortLabel)"
    }

    private func permissionTint(for mode: ClaudePermissionMode) -> Color {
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
            return .secondary
        }
    }

    private var keyboardShortcutBridges: some View {
        Group {
            if currentPage == .roster {
                ForEach(Array(orderedProfiles.prefix(9)), id: \.id) { profile in
                    if let digit = "\(profile.index)".first {
                        Button("") {
                            Task { await viewModel.switchToProfile(profile.name) }
                        }
                        .keyboardShortcut(KeyEquivalent(digit), modifiers: .command)
                    }
                }
                Button("") {
                    toggleSearch()
                }
                .keyboardShortcut("f", modifiers: .command)

                Button("") {
                    viewModel.openSettings()
                }
                .keyboardShortcut(",", modifiers: .command)
            }
        }
        .frame(width: 0, height: 0)
        .opacity(0)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func inlineToastBanner(
        text: String,
        isError: Bool,
        isSuccess: Bool,
        dismissible: Bool
    ) -> some View {
        let tint: Color = isError ? .red : (isSuccess ? .green : .accentColor)
        let iconName = isError
            ? "exclamationmark.circle.fill"
            : (isSuccess ? "checkmark.circle.fill" : "info.circle.fill")

        return HStack(alignment: .top, spacing: 6) {
            Image(systemName: iconName)
                .font(.system(size: 11.5))
                .foregroundStyle(tint)
                .padding(.top, 1)

            Text(text)
                .font(.system(size: 11))
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)

            Spacer(minLength: 4)

            if dismissible {
                Button {
                    viewModel.clearBanners()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Dismiss banner")
            }
        }
        .padding(8)
        .background(
            tint.opacity(0.11),
            in: RoundedRectangle(cornerRadius: 8, style: .continuous)
        )
    }

    private func syncInitialSelection() {
        let profiles = filteredProfiles
        guard !profiles.isEmpty else {
            selectedProfileIndex = nil
            return
        }
        if let activeIdx = profiles.firstIndex(where: \.isActive) {
            selectedProfileIndex = activeIdx
        } else if let current = selectedProfileIndex, current < profiles.count {
            selectedProfileIndex = current
        } else {
            selectedProfileIndex = 0
        }
    }

    private func moveSelection(delta: Int) {
        let count = filteredProfiles.count
        guard count > 0 else { return }
        let current = selectedProfileIndex ?? 0
        selectedProfileIndex = (current + delta + count) % count
    }

    private func activateSelectedProfile() {
        guard let idx = selectedProfileIndex,
              idx >= 0,
              idx < filteredProfiles.count else { return }
        let profile = filteredProfiles[idx]
        Task { await viewModel.switchToProfile(profile.name) }
    }
}

// MARK: - Smart Workspaces Chip

private struct SmartWorkspaceChipButton: View {
    let path: String
    let rule: WorkspaceRule?
    let preferredAccountLabel: String?
    let isActiveDir: Bool
    let onLaunch: () -> Void
    let onSelectAsActiveFolder: () -> Void
    let onConfigure: () -> Void

    @State private var isHovered = false

    private var labelText: String {
        if let rule, !rule.displayName.isEmpty {
            return rule.displayName
        }
        let leaf = URL(fileURLWithPath: path, isDirectory: true).lastPathComponent
        return leaf.isEmpty ? path : leaf
    }

    var body: some View {
        Button(action: onLaunch) {
            HStack(spacing: 5) {
                Image(systemName: rule?.isEmptyCustomization == false ? "bolt.fill" : "star.fill")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(isActiveDir ? Color.accentColor : Color.yellow)

                Text(labelText)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)

                if let preferredAccountLabel, !preferredAccountLabel.isEmpty {
                    Text("· \(preferredAccountLabel)")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                if rule?.autoContinue == true {
                    Image(systemName: "arrow.uturn.forward")
                        .font(.system(size: 8.5, weight: .semibold))
                        .foregroundStyle(Color.accentColor)
                }
            }
            .padding(.horizontal, 8.5)
            .padding(.vertical, 4.5)
            .background(
                Capsule()
                    .fill(isHovered ? Color.accentColor.opacity(0.14) : (isActiveDir ? Color.accentColor.opacity(0.08) : Color.primary.opacity(0.055)))
            )
            .overlay(
                Capsule()
                    .strokeBorder(
                        isHovered ? Color.accentColor.opacity(0.42) : (isActiveDir ? Color.accentColor.opacity(0.28) : Color.primary.opacity(0.09)),
                        lineWidth: 0.75
                    )
            )
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            isHovered = hovering
        }
        .help("1-Click Smart Workspace Launch: \(labelText)\n\(path)")
        .contextMenu {
            Button("Launch Workspace") {
                onLaunch()
            }
            Button("Set as Active Folder") {
                onSelectAsActiveFolder()
            }
            Divider()
            Button("Configure Workspace Rule…") {
                onConfigure()
            }
        }
    }
}

// MARK: - Recent Session Card

private struct RecentSessionCardView: View {
    let item: AccountRecentSessionItem
    let accountTitle: String
    let override: ProfileLaunchOverride?
    let isCompact: Bool
    let referenceDate: Date
    let onResume: () -> Void
    let onOpenNewHere: () -> Void
    let onSwitchAccount: () -> Void
    let onRevealFolder: () -> Void

    @State private var isHovered = false

    private var accentColor: Color {
        override?.accentPreset?.tintColor ?? Color.accentColor
    }

    private var modelBadgeText: String? {
        RecentClaudeSession.formatModelDisplayName(item.session.modelName)
    }

    var body: some View {
        HStack(spacing: 9) {
            ProfileAvatarView(
                profile: item.profile,
                accentPreset: override?.accentPreset,
                customIconSymbol: override?.customIconSymbol,
                size: isCompact ? 26 : 30
            )

            VStack(alignment: .leading, spacing: isCompact ? 2 : 3.5) {
                HStack(spacing: 5) {
                    Text(item.session.projectName)
                        .font(.system(size: isCompact ? 12 : 12.5, weight: .semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .truncationMode(.middle)

                    if let branch = item.session.gitBranch, !branch.isEmpty {
                        HStack(spacing: 2.5) {
                            Image(systemName: "arrow.triangle.branch")
                                .font(.system(size: 8.5, weight: .semibold))
                            Text(branch)
                                .font(.system(size: 9.5, weight: .medium))
                                .lineLimit(1)
                                .truncationMode(.tail)
                        }
                        .foregroundStyle(.teal)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1.5)
                        .background(Color.teal.opacity(0.13), in: Capsule())
                    }
                }

                HStack(spacing: 5) {
                    Text(accountTitle)
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(accentColor)
                        .lineLimit(1)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1.5)
                        .background(accentColor.opacity(0.13), in: Capsule())

                    if let modelBadgeText {
                        Text(modelBadgeText)
                            .font(.system(size: 9.5, weight: .medium, design: .rounded))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1.5)
                            .background(Color.primary.opacity(0.06), in: Capsule())
                    }

                    Text(RecentClaudeSession.formatRelativeAge(from: item.session.lastActiveAt, now: referenceDate))
                        .font(.system(size: 10, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .lineLimit(1)

                    if item.session.turnCount > 1 {
                        Text("· \(item.session.turnCount)t")
                            .font(.system(size: 9.5))
                            .monospacedDigit()
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
                    }
                }
            }

            Spacer(minLength: 4)

            if isHovered {
                Button(action: onResume) {
                    Label("Resume", systemImage: "play.fill")
                        .font(.system(size: 11, weight: .semibold))
                }
                .buttonStyle(.borderedProminent)
                .tint(accentColor)
                .controlSize(isCompact ? .small : .regular)
            } else {
                Button(action: onResume) {
                    Label("Resume", systemImage: "play.fill")
                        .font(.system(size: 11, weight: .semibold))
                }
                .buttonStyle(.bordered)
                .controlSize(isCompact ? .small : .regular)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, isCompact ? 7 : 9)
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(isHovered ? Color.primary.opacity(0.08) : Color.primary.opacity(0.045))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(
                    isHovered ? accentColor.opacity(0.4) : Color.primary.opacity(0.085),
                    lineWidth: isHovered ? 1.0 : 0.75
                )
        )
        .onHover { hovering in
            isHovered = hovering
        }
        .help("\(item.session.workingDirectoryPath)\nSession: \(item.session.sessionId)\nClick Resume to launch Claude Code with --resume")
        .contextMenu {
            Button("Resume Session (--resume)") {
                onResume()
            }
            Button("Open New Session Here") {
                onOpenNewHere()
            }
            Button("Switch to \(accountTitle)") {
                onSwitchAccount()
            }
            Divider()
            Button("Reveal Folder in Finder") {
                onRevealFolder()
            }
        }
    }
}

/// Add Account form presented cleanly as its own popover page or standalone window.
public struct AddAccountInlineView: View {
    public let viewModel: AppViewModel
    public let settings: AppSettings
    public let onClose: () -> Void

    @FocusState private var isProfileNameFocused: Bool

    @State private var profileName = ""
    @State private var email = ""
    @State private var useSSO = false
    @State private var useConsole = false
    @State private var isSubmitting = false

    public init(viewModel: AppViewModel, settings: AppSettings, onClose: @escaping () -> Void) {
        self.viewModel = viewModel
        self.settings = settings
        self.onClose = onClose
    }

    private var validationResult: Result<String, Error> {
        viewModel.validateNewProfileName(profileName)
    }

    private var isValidName: Bool {
        if case .success = validationResult { return true }
        return false
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Button {
                    viewModel.clearBanners()
                    onClose()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 11, weight: .semibold))
                        Text("Back")
                            .font(.system(size: 12))
                    }
                    .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)

                Spacer()

                Text("Add Claude Account")
                    .font(.system(size: 14, weight: .semibold))

                Spacer()

                Button {
                    viewModel.clearBanners()
                    onClose()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Close Add Account")
            }

            VStack(alignment: .leading, spacing: 4) {
                Text("Profile Name")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.secondary)

                TextField("e.g. work, personal-2", text: $profileName)
                    .textFieldStyle(.roundedBorder)
                    .focused($isProfileNameFocused)
                    .onSubmit {
                        if isValidName && !isSubmitting {
                            submit()
                        }
                    }

                validationFeedback
            }

            VStack(alignment: .leading, spacing: 4) {
                Text("Email (optional)")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.secondary)

                TextField("you@example.com", text: $email)
                    .textFieldStyle(.roundedBorder)
            }

            VStack(alignment: .leading, spacing: 6) {
                Toggle("Use enterprise SSO (--sso)", isOn: $useSSO)
                    .toggleStyle(.checkbox)
                    .font(.system(size: 12))

                Toggle("Use Anthropic Console billing (--console)", isOn: $useConsole)
                    .toggleStyle(.checkbox)
                    .font(.system(size: 12))
            }

            Text("Launches \(settings.preferredTerminal.displayName) to complete the official `claude account add` login flow.")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            if let bannerError = viewModel.bannerError {
                Text(bannerError)
                    .font(.system(size: 11))
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack {
                Button("Cancel") {
                    viewModel.clearBanners()
                    onClose()
                }
                .keyboardShortcut(.cancelAction)

                Spacer()

                Button {
                    submit()
                } label: {
                    if isSubmitting {
                        ProgressView()
                            .controlSize(.small)
                    } else {
                        Text("Open in \(settings.preferredTerminal.displayName)")
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(!isValidName || isSubmitting)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(16)
        .onAppear {
            DispatchQueue.main.async {
                isProfileNameFocused = true
            }
        }
    }

    @ViewBuilder
    private var validationFeedback: some View {
        let trimmed = profileName.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            Text("1–32 ASCII characters: letters, numbers, '-' or '_'.")
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
        } else {
            switch validationResult {
            case .success(let validSlug):
                HStack(spacing: 4) {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                    Text("Valid profile name: \(validSlug)")
                        .foregroundStyle(.green)
                }
                .font(.system(size: 10.5))
            case .failure(let error):
                HStack(spacing: 4) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.red)
                    Text(error.localizedDescription)
                        .foregroundStyle(.red)
                }
                .font(.system(size: 10.5))
            }
        }
    }

    private func submit() {
        isSubmitting = true
        let trimmedEmail = email.trimmingCharacters(in: .whitespacesAndNewlines)
        let options = AddAccountOptions(
            email: trimmedEmail.isEmpty ? nil : trimmedEmail,
            sso: useSSO,
            console: useConsole
        )
        Task {
            let launched = await viewModel.launchAddAccount(name: profileName, options: options)
            isSubmitting = false
            if launched {
                onClose()
            }
        }
    }
}

/// Remove profile confirmation page presented cleanly in the popover or a standalone window.
public struct RemoveProfileInlineView: View {
    public let profile: AccountProfile
    public let viewModel: AppViewModel
    public let onClose: () -> Void

    @State private var purgeData = false
    @State private var confirmForceActive = false
    @State private var isRemoving = false

    public init(profile: AccountProfile, viewModel: AppViewModel, onClose: @escaping () -> Void) {
        self.profile = profile
        self.viewModel = viewModel
        self.onClose = onClose
    }

    private var canSubmit: Bool {
        !profile.isSystemDefault && (!profile.isActive || confirmForceActive) && !isRemoving
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Image(systemName: "trash.circle.fill")
                    .font(.system(size: 18))
                    .foregroundStyle(.red)
                Text("Remove '\(viewModel.displayTitle(for: profile))'?")
                    .font(.system(size: 14, weight: .semibold))
                Spacer()
                Button {
                    onClose()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Close Remove Profile")
            }

            if profile.isSystemDefault {
                Text("The Default (~/.claude) profile represents your system Claude Code folder and cannot be removed. You can hide it in Preferences → Accounts & Telemetry.")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                HStack {
                    Spacer()
                    Button("Close") {
                        onClose()
                    }
                    .keyboardShortcut(.cancelAction)
                }
            } else {
                Text("Logs out via official Claude Code and unregisters this profile. Local settings and session history stay intact unless purge is selected.")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                if profile.isActive {
                    VStack(alignment: .leading, spacing: 6) {
                        Label("This is currently your active profile.", systemImage: "exclamationmark.triangle.fill")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(.orange)

                        Toggle("Confirm removing active profile (--force)", isOn: $confirmForceActive)
                            .toggleStyle(.checkbox)
                            .font(.system(size: 12))
                    }
                    .padding(8)
                    .background(.orange.opacity(0.10), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                }

                Toggle("Also permanently delete profile data (--purge)", isOn: $purgeData)
                    .toggleStyle(.checkbox)
                    .font(.system(size: 12, weight: purgeData ? .semibold : .regular))
                    .foregroundStyle(purgeData ? .red : .primary)

                if purgeData {
                    Text("Warning: --purge permanently deletes this profile's settings, sessions, plugins, and history.")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.red)
                        .fixedSize(horizontal: false, vertical: true)
                }

                if let bannerError = viewModel.bannerError {
                    Text(bannerError)
                        .font(.system(size: 11))
                        .foregroundStyle(.red)
                        .fixedSize(horizontal: false, vertical: true)
                }

                HStack {
                    Button("Cancel") {
                        onClose()
                    }
                    .keyboardShortcut(.cancelAction)

                    Spacer()

                    Button(role: .destructive) {
                        isRemoving = true
                        Task {
                            let ok = await viewModel.removeProfile(
                                name: profile.name,
                                purge: purgeData,
                                force: profile.isActive && confirmForceActive
                            )
                            isRemoving = false
                            if ok {
                                onClose()
                            }
                        }
                    } label: {
                        if isRemoving {
                            ProgressView()
                                .controlSize(.small)
                        } else {
                            Text(purgeData ? "Remove & Purge" : "Remove Profile")
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.red)
                    .disabled(!canSubmit)
                }
            }
        }
        .padding(16)
    }
}
