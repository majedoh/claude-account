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

    @FocusState private var isListFocused: Bool

    @State private var currentPage: PopoverPage = .roster
    @State private var selectedProfileIndex: Int?

    public init(viewModel: AppViewModel, settings: AppSettings) {
        self.viewModel = viewModel
        self.settings = settings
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
        .frame(width: 384)
        .fixedSize(horizontal: false, vertical: true)
        .onAppear {
            syncInitialSelection()
            isListFocused = (currentPage == .roster)
        }
        .onChange(of: viewModel.snapshot.profiles) { _, _ in
            syncInitialSelection()
            viewModel.onPopoverLayoutChanged?()
        }
        .onChange(of: currentPage) { _, newPage in
            isListFocused = (newPage == .roster)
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

            zone2AccountCards
                .padding(.horizontal, 12)

            zone3WorkspaceDock
                .padding(.horizontal, 12)
                .padding(.top, 10)
                .padding(.bottom, 12)
        }
        .background(keyboardShortcutBridges)
    }

    // MARK: - Zone 1: Minimal Airy Header

    private var zone1Header: some View {
        HStack(spacing: 8) {
            HStack(spacing: 6) {
                Text("Claude Accounts")
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(.primary)

                Text("\(viewModel.snapshot.profiles.count)")
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1.5)
                    .background(Color.primary.opacity(0.075), in: Capsule())
            }

            Spacer(minLength: 6)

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
                .padding(.vertical, 4)
                .background(Color.primary.opacity(0.065), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.09), lineWidth: 0.75)
                )
            }
            .buttonStyle(.plain)
            .help("Add a new Claude account")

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
            .help("Refresh accounts, identity & usage")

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
        }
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
                        Text("+ \(viewModel.snapshot.health.issues.count - 1) additional health notice(s) in Preferences")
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
            }
        }
        .padding(9)
        .background(.orange.opacity(0.09), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(.orange.opacity(0.28), lineWidth: 0.75)
        )
    }

    // MARK: - Zone 2: Airy Account Cards

    @ViewBuilder
    private var zone2AccountCards: some View {
        if viewModel.isLoading && viewModel.snapshot.profiles.isEmpty {
            HStack(spacing: 8) {
                ProgressView()
                    .controlSize(.small)
                Text("Loading accounts…")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 24)
        } else if viewModel.snapshot.profiles.isEmpty {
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
        } else if viewModel.snapshot.profiles.count <= 5 {
            profileCardsStack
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
                profileCardsStack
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

    private var profileCardsStack: some View {
        VStack(spacing: 8) {
            ForEach(Array(viewModel.snapshot.profiles.enumerated()), id: \.element.id) { idx, profile in
                AccountRowView(
                    profile: profile,
                    verification: viewModel.verifications[profile.name] ?? .unverified,
                    usage: viewModel.usageByProfile[profile.name],
                    isSwitching: viewModel.isSwitchingProfile == profile.name,
                    isKeyboardSelected: selectedProfileIndex == idx,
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
                    }
                )
            }
        }
    }

    // MARK: - Zone 3: Sleek Workspace & Launch Dock

    private var zone3WorkspaceDock: some View {
        VStack(alignment: .leading, spacing: 9) {
            folderContextRow
            quickOptionsRow
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(Color.primary.opacity(0.045))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.75)
        )
    }

    private var folderContextRow: some View {
        HStack(spacing: 8) {
            Image(systemName: viewModel.isWorkingDirectoryValid ? "folder.fill" : "exclamationmark.triangle.fill")
                .font(.system(size: 13.5))
                .foregroundStyle(viewModel.isWorkingDirectoryValid ? Color.accentColor : Color.orange)
                .frame(width: 20, height: 20)

            VStack(alignment: .leading, spacing: 1) {
                Text(viewModel.workingDirectoryBasename)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(viewModel.isWorkingDirectoryValid ? AnyShapeStyle(.primary) : AnyShapeStyle(Color.orange))
                    .lineLimit(1)
                    .truncationMode(.middle)

                if !viewModel.workingDirectoryParentDisplay.isEmpty {
                    Text(viewModel.workingDirectoryParentDisplay)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
            .help(settings.defaultWorkingDirectoryPath.isEmpty ? "Home Directory (~)" : settings.defaultWorkingDirectoryPath)

            Spacer(minLength: 4)

            Menu {
                if settings.recentWorkingDirectoryPaths.isEmpty {
                    Text("No recent folders")
                } else {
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
                    Divider()
                }

                Button("Use Home (~)") {
                    viewModel.clearWorkingDirectory()
                }
                .disabled(settings.defaultWorkingDirectoryPath.isEmpty)

                Button("Clear Recent Folders") {
                    for path in settings.recentWorkingDirectoryPaths {
                        viewModel.removeRecentWorkingDirectory(path)
                    }
                    viewModel.clearWorkingDirectory()
                }
                .disabled(settings.recentWorkingDirectoryPaths.isEmpty && settings.defaultWorkingDirectoryPath.isEmpty)
            } label: {
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(width: 22, height: 22)
                    .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .help("Recent Folders")

            Button("Choose…") {
                _ = viewModel.chooseWorkingDirectory(reopenPopoverAfter: true)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
    }

    private var quickOptionsRow: some View {
        HStack(spacing: 6) {
            Button {
                settings.dangerouslySkipPermissions.toggle()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "bolt.fill")
                        .font(.system(size: 9.5, weight: .semibold))
                    Text("Skip Permissions")
                        .font(.system(size: 10.5, weight: settings.dangerouslySkipPermissions ? .semibold : .medium))
                }
                .foregroundStyle(settings.dangerouslySkipPermissions ? Color.orange : Color.secondary)
                .padding(.horizontal, 8)
                .padding(.vertical, 4.5)
                .background(
                    Capsule()
                        .fill(
                            settings.dangerouslySkipPermissions
                                ? Color.orange.opacity(0.15)
                                : Color.primary.opacity(0.06)
                        )
                )
                .overlay(
                    Capsule()
                        .strokeBorder(
                            settings.dangerouslySkipPermissions
                                ? Color.orange.opacity(0.35)
                                : Color.primary.opacity(0.08),
                            lineWidth: 0.75
                        )
                )
            }
            .buttonStyle(.plain)
            .help("Passes --dangerously-skip-permissions • Preview: \(viewModel.launchCommandPreview)")

            Button {
                settings.continueSessionOnLaunch.toggle()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "arrow.uturn.backward")
                        .font(.system(size: 9.5, weight: .semibold))
                    Text("Continue")
                        .font(.system(size: 10.5, weight: settings.continueSessionOnLaunch ? .semibold : .medium))
                }
                .foregroundStyle(settings.continueSessionOnLaunch ? Color.accentColor : Color.secondary)
                .padding(.horizontal, 8)
                .padding(.vertical, 4.5)
                .background(
                    Capsule()
                        .fill(
                            settings.continueSessionOnLaunch
                                ? Color.accentColor.opacity(0.16)
                                : Color.primary.opacity(0.06)
                        )
                )
                .overlay(
                    Capsule()
                        .strokeBorder(
                            settings.continueSessionOnLaunch
                                ? Color.accentColor.opacity(0.38)
                                : Color.primary.opacity(0.08),
                            lineWidth: 0.75
                        )
                )
            }
            .buttonStyle(.plain)
            .help("Resumes last conversation in folder (--continue)")

            if !settings.additionalClaudeFlags.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Button {
                    viewModel.openSettings()
                } label: {
                    Text("+flags")
                        .font(.system(size: 10, weight: .semibold, design: .rounded))
                        .foregroundStyle(Color.accentColor)
                        .padding(.horizontal, 6.5)
                        .padding(.vertical, 4.5)
                        .background(Color.accentColor.opacity(0.13), in: Capsule())
                }
                .buttonStyle(.plain)
                .help("Edit Additional CLI Flags in Preferences")
            }

            Spacer(minLength: 4)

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

    private var keyboardShortcutBridges: some View {
        Group {
            if currentPage == .roster {
                ForEach(Array(viewModel.snapshot.profiles.prefix(9)), id: \.id) { profile in
                    if let digit = "\(profile.index)".first {
                        Button("") {
                            Task { await viewModel.switchToProfile(profile.name) }
                        }
                        .keyboardShortcut(KeyEquivalent(digit), modifiers: .command)
                    }
                }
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
            }
        }
        .padding(8)
        .background(
            tint.opacity(0.11),
            in: RoundedRectangle(cornerRadius: 8, style: .continuous)
        )
    }

    private func syncInitialSelection() {
        let profiles = viewModel.snapshot.profiles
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
        let count = viewModel.snapshot.profiles.count
        guard count > 0 else { return }
        let current = selectedProfileIndex ?? 0
        selectedProfileIndex = (current + delta + count) % count
    }

    private func activateSelectedProfile() {
        guard let idx = selectedProfileIndex,
              idx >= 0,
              idx < viewModel.snapshot.profiles.count else { return }
        let profile = viewModel.snapshot.profiles[idx]
        Task { await viewModel.switchToProfile(profile.name) }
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
                Text("Remove '\(profile.displayTitle)'?")
                    .font(.system(size: 14, weight: .semibold))
                Spacer()
                Button {
                    onClose()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }

            if profile.isSystemDefault {
                Text("The Default (~/.claude) profile represents your system Claude Code folder and cannot be removed. You can hide it in Preferences → General.")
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
