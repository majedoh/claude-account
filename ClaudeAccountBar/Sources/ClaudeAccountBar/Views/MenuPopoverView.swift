import AppKit
import SwiftUI

/// Primary popover UI for `.window` menu bar style.
public struct MenuPopoverView: View {
    @Bindable public var viewModel: AppViewModel
    @Bindable public var settings: AppSettings

    @Environment(\.openSettings) private var openSettings
    @FocusState private var isListFocused: Bool

    @State private var isHealthExpanded = false
    @State private var selectedProfileIndex: Int?
    @State private var isShowingAddAccount = false
    @State private var profilePendingRemoval: AccountProfile?

    public init(viewModel: AppViewModel, settings: AppSettings) {
        self.viewModel = viewModel
        self.settings = settings
    }

    public var body: some View {
        ZStack {
            mainContent
                .opacity(isOverlayPresented ? 0.15 : 1.0)
                .allowsHitTesting(!isOverlayPresented)

            if isShowingAddAccount {
                AddAccountInlineView(
                    viewModel: viewModel,
                    settings: settings,
                    onClose: {
                        isShowingAddAccount = false
                        isListFocused = true
                    }
                )
                .transition(.opacity.combined(with: .scale(scale: 0.98)))
            } else if let target = profilePendingRemoval {
                RemoveProfileInlineView(
                    profile: target,
                    viewModel: viewModel,
                    onClose: {
                        profilePendingRemoval = nil
                        isListFocused = true
                    }
                )
                .transition(.opacity.combined(with: .scale(scale: 0.98)))
            }
        }
        .frame(width: 340)
        .frame(minHeight: isOverlayPresented ? 330 : nil)
        .background(.background)
        .animation(.easeInOut(duration: 0.15), value: isOverlayPresented)
        .onAppear {
            syncInitialSelection()
            isListFocused = !isOverlayPresented
        }
        .onChange(of: viewModel.snapshot.profiles) { _, _ in
            syncInitialSelection()
        }
    }

    private var isOverlayPresented: Bool {
        isShowingAddAccount || profilePendingRemoval != nil
    }

    private var mainContent: some View {
        VStack(alignment: .leading, spacing: 0) {
            headerSection
                .padding(.horizontal, 14)
                .padding(.top, 12)
                .padding(.bottom, 10)

            if isHealthExpanded && !viewModel.snapshot.health.isHealthy {
                healthDetailsSection
                    .padding(.horizontal, 12)
                    .padding(.bottom, 10)
            }

            if let snapshotError = viewModel.snapshot.errorMessage, !snapshotError.isEmpty {
                inlineBanner(text: snapshotError, isError: true, dismissible: false)
                    .padding(.horizontal, 12)
                    .padding(.bottom, 8)
            }

            if let bannerError = viewModel.bannerError {
                inlineBanner(text: bannerError, isError: true, dismissible: true)
                    .padding(.horizontal, 12)
                    .padding(.bottom, 8)
            } else if let bannerNotice = viewModel.bannerNotice {
                inlineBanner(text: bannerNotice, isError: false, dismissible: true)
                    .padding(.horizontal, 12)
                    .padding(.bottom, 8)
            }

            Divider()

            profilesSection
                .padding(.horizontal, 8)
                .padding(.vertical, 8)

            Divider()

            footerSection
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
        }
        .background(keyboardShortcutBridges)
    }

    private var headerSection: some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 7) {
                    Circle()
                        .fill(statusDotColor)
                        .frame(width: 8, height: 8)

                    Text(activeHeaderTitle)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                }

                Text("Applies to newly opened Claude sessions")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 6)

            if !viewModel.snapshot.health.isHealthy {
                Button {
                    withAnimation(.easeInOut(duration: 0.15)) {
                        isHealthExpanded.toggle()
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 10))
                        Text("Health (\(viewModel.snapshot.health.issues.count))")
                            .font(.system(size: 11, weight: .medium))
                    }
                    .foregroundStyle(.orange)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(.orange.opacity(0.14), in: Capsule())
                }
                .buttonStyle(.plain)
                .help("Inspect setup health issues")
            }

            Button {
                Task { await viewModel.refresh() }
            } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(width: 24, height: 24)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Refresh profiles")
        }
    }

    private var healthDetailsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(viewModel.snapshot.health.issues) { issue in
                VStack(alignment: .leading, spacing: 2) {
                    Text(issue.title)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(.primary)
                    Text(issue.remediation)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            HStack(spacing: 8) {
                Button {
                    viewModel.copyPathExportSnippet()
                } label: {
                    Label("Copy PATH export", systemImage: "doc.on.doc")
                        .font(.system(size: 11, weight: .medium))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Spacer()
            }
        }
        .padding(10)
        .background(.orange.opacity(0.08), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(.orange.opacity(0.25), lineWidth: 0.75)
        )
    }

    @ViewBuilder
    private var profilesSection: some View {
        if viewModel.isLoading && viewModel.snapshot.profiles.isEmpty {
            HStack(spacing: 8) {
                ProgressView()
                    .controlSize(.small)
                Text("Loading profiles…")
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
                Text("No Claude Code profiles yet")
                    .font(.system(size: 13, weight: .semibold))
                Text("Add a profile to isolate Claude logins and switch cleanly.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 12)

                Button {
                    isShowingAddAccount = true
                } label: {
                    Label("Add Account…", systemImage: "plus")
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .padding(.top, 4)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 20)
        } else {
            ScrollView {
                LazyVStack(spacing: 2) {
                    ForEach(Array(viewModel.snapshot.profiles.enumerated()), id: \.element.id) { idx, profile in
                        AccountRowView(
                            profile: profile,
                            verification: viewModel.verifications[profile.name] ?? .unverified,
                            isSwitching: viewModel.isSwitchingProfile == profile.name,
                            isKeyboardSelected: selectedProfileIndex == idx,
                            onSwitch: {
                                selectedProfileIndex = idx
                                Task { await viewModel.switchToProfile(profile.name) }
                            },
                            onSwitchAndOpenTerminal: {
                                selectedProfileIndex = idx
                                Task { await viewModel.switchAndOpenTerminal(profile.name) }
                            },
                            onVerify: {
                                Task { await viewModel.verifyProfile(profile.name) }
                            },
                            onRequestRemove: {
                                profilePendingRemoval = profile
                            }
                        )
                    }
                }
            }
            .frame(maxHeight: 280)
            .focusable()
            .focused($isListFocused)
            .focusEffectDisabled()
            .onKeyPress(.upArrow) {
                guard !isOverlayPresented else { return .ignored }
                moveSelection(delta: -1)
                return .handled
            }
            .onKeyPress(.downArrow) {
                guard !isOverlayPresented else { return .ignored }
                moveSelection(delta: 1)
                return .handled
            }
            .onKeyPress(.return) {
                guard !isOverlayPresented else { return .ignored }
                activateSelectedProfile()
                return .handled
            }
        }
    }

    private var footerSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Button {
                    isShowingAddAccount = true
                } label: {
                    Label("Add Account…", systemImage: "plus")
                        .font(.system(size: 12, weight: .medium))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Spacer()

                Button {
                    Task { await viewModel.verifyAllProfiles() }
                } label: {
                    if viewModel.isVerifyingAny {
                        HStack(spacing: 4) {
                            ProgressView()
                                .controlSize(.mini)
                            Text("Verifying…")
                                .font(.system(size: 12))
                        }
                    } else {
                        Label("Verify Auth Status", systemImage: "checkmark.shield")
                            .font(.system(size: 12, weight: .medium))
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(viewModel.isVerifyingAny || viewModel.snapshot.profiles.isEmpty)
            }

            Divider()

            HStack {
                Toggle(
                    "Launch at Login",
                    isOn: Binding(
                        get: { settings.launchAtLogin },
                        set: { viewModel.setLaunchAtLogin($0) }
                    )
                )
                .toggleStyle(.checkbox)
                .font(.system(size: 12))

                Spacer()

                Button("Preferences…") {
                    NSApp.activate(ignoringOtherApps: true)
                    openSettings()
                }
                .buttonStyle(.plain)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)

                Text("·")
                    .foregroundStyle(.quaternary)

                Button("Quit") {
                    NSApplication.shared.terminate(nil)
                }
                .buttonStyle(.plain)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
            }

            if let launchError = settings.launchAtLoginError {
                Text(launchError)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.orange)
            }
        }
    }

    private var keyboardShortcutBridges: some View {
        Group {
            if !isOverlayPresented {
                ForEach(Array(viewModel.snapshot.profiles.prefix(9)), id: \.id) { profile in
                    if let digit = "\(profile.index)".first {
                        Button("") {
                            Task { await viewModel.switchToProfile(profile.name) }
                        }
                        .keyboardShortcut(KeyEquivalent(digit), modifiers: .command)
                    }
                }
            }
        }
        .frame(width: 0, height: 0)
        .opacity(0)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func inlineBanner(text: String, isError: Bool, dismissible: Bool) -> some View {
        HStack(alignment: .top, spacing: 6) {
            Image(systemName: isError ? "exclamationmark.circle.fill" : "info.circle.fill")
                .font(.system(size: 11.5))
                .foregroundStyle(isError ? .red : .accentColor)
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
            (isError ? Color.red : Color.accentColor).opacity(0.10),
            in: RoundedRectangle(cornerRadius: 7, style: .continuous)
        )
    }

    private var activeHeaderTitle: String {
        if let active = viewModel.snapshot.activeProfileName {
            return active
        }
        return viewModel.snapshot.profiles.isEmpty ? "No Profiles" : "No Active Profile"
    }

    private var statusDotColor: Color {
        if viewModel.snapshot.activeProfileName != nil {
            return .green
        }
        return viewModel.snapshot.profiles.isEmpty ? .gray : .orange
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

/// Reusable Add Account form presented inline in the popover (or in a window from classic menu mode).
public struct AddAccountInlineView: View {
    public let viewModel: AppViewModel
    public let settings: AppSettings
    public let onClose: () -> Void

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
        Result {
            try ProfileNameValidator.validate(
                profileName,
                existingNames: viewModel.snapshot.profiles.map(\.name)
            )
        }
    }

    private var isValidName: Bool {
        if case .success = validationResult { return true }
        return false
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Add Claude Account")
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

            VStack(alignment: .leading, spacing: 4) {
                Text("Profile Name")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.secondary)

                TextField("e.g. work, personal-2", text: $profileName)
                    .textFieldStyle(.roundedBorder)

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

            HStack {
                Button("Cancel") {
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
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(.separator, lineWidth: 0.75)
        )
        .padding(12)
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

/// Inline confirmation card for removing a profile with explicit active-profile warning
/// and an OFF-by-default destructive `--purge` option.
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
        (!profile.isActive || confirmForceActive) && !isRemoving
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Image(systemName: "trash.circle.fill")
                    .font(.system(size: 18))
                    .foregroundStyle(.red)
                Text("Remove '\(profile.name)'?")
                    .font(.system(size: 14, weight: .semibold))
                Spacer()
            }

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
        .padding(16)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(.separator, lineWidth: 0.75)
        )
        .padding(12)
    }
}

/// Classic macOS `.menu` mode content with full feature parity.
public struct MenuBarClassicMenuContent: View {
    @Bindable public var viewModel: AppViewModel
    @Bindable public var settings: AppSettings

    @Environment(\.openSettings) private var openSettings

    public init(viewModel: AppViewModel, settings: AppSettings) {
        self.viewModel = viewModel
        self.settings = settings
    }

    public var body: some View {
        Group {
            Text(activeSummaryLine)
            Text("Applies to newly opened Claude sessions")

            if !viewModel.snapshot.health.isHealthy {
                Divider()
                Menu("Health Check (\(viewModel.snapshot.health.issues.count) issue(s))") {
                    ForEach(viewModel.snapshot.health.issues) { issue in
                        Text(issue.title)
                    }
                    Divider()
                    Button("Copy PATH export") {
                        viewModel.copyPathExportSnippet()
                    }
                    Button("Refresh") {
                        Task { await viewModel.refresh() }
                    }
                }
            }

            if let errorMessage = viewModel.snapshot.errorMessage {
                Divider()
                Text("Error: \(errorMessage)")
            }

            Divider()

            if viewModel.snapshot.profiles.isEmpty {
                Text("No Claude Code profiles yet")
            } else {
                ForEach(viewModel.snapshot.profiles) { profile in
                    let title = profileMenuTitle(for: profile)
                    if profile.index >= 1 && profile.index <= 9,
                       let digit = "\(profile.index)".first {
                        Button(title) {
                            Task { await viewModel.switchToProfile(profile.name) }
                        }
                        .keyboardShortcut(KeyEquivalent(digit), modifiers: .command)
                    } else {
                        Button(title) {
                            Task { await viewModel.switchToProfile(profile.name) }
                        }
                    }
                }

                Menu("Switch & Open Terminal") {
                    ForEach(viewModel.snapshot.profiles) { profile in
                        Button("\(profile.index). \(profile.name)") {
                            Task { await viewModel.switchAndOpenTerminal(profile.name) }
                        }
                    }
                }
            }

            Divider()

            Button("Add Account…") {
                AddAccountWindowController.shared.show(viewModel: viewModel, settings: settings)
            }

            if !viewModel.snapshot.profiles.isEmpty {
                Menu("Remove Profile") {
                    ForEach(viewModel.snapshot.profiles) { profile in
                        Button("\(profile.name)\(profile.isActive ? " (active)" : "")…") {
                            presentClassicRemoveConfirmation(for: profile)
                        }
                    }
                }
            }

            Button("Verify Auth Status") {
                Task { await viewModel.verifyAllProfiles() }
            }
            .disabled(viewModel.snapshot.profiles.isEmpty || viewModel.isVerifyingAny)

            Button("Refresh") {
                Task { await viewModel.refresh() }
            }

            Divider()

            Toggle(
                "Launch at Login",
                isOn: Binding(
                    get: { settings.launchAtLogin },
                    set: { viewModel.setLaunchAtLogin($0) }
                )
            )

            Button("Preferences…") {
                NSApp.activate(ignoringOtherApps: true)
                openSettings()
            }

            Divider()

            Button("Quit ClaudeAccountBar") {
                NSApplication.shared.terminate(nil)
            }
            .keyboardShortcut("q", modifiers: .command)
        }
    }

    private var activeSummaryLine: String {
        if let active = viewModel.snapshot.activeProfileName {
            return "Active: \(active)"
        }
        return "Active: None"
    }

    private func profileMenuTitle(for profile: AccountProfile) -> String {
        let prefix = profile.isActive ? "✓ " : "    "
        var suffix = ""
        if let state = viewModel.verifications[profile.name] {
            switch state {
            case .verified(let loggedIn, let email, _, _, _, _):
                suffix = loggedIn ? " (\(email ?? "logged in"))" : " (logged out)"
            case .failed:
                suffix = " (verify failed)"
            case .checking:
                suffix = " (checking…)"
            case .unverified:
                break
            }
        }
        return "\(prefix)\(profile.index). \(profile.name)\(suffix)"
    }

    private func presentClassicRemoveConfirmation(for profile: AccountProfile) {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Remove '\(profile.name)'?"
        alert.informativeText = profile.isActive
            ? "This is currently the active profile and will be removed with --force. Local files are kept unless you check --purge below."
            : "Logs out via Claude Code and unregisters this profile. Local files are kept unless you check --purge below."

        let purgeCheckbox = NSButton(
            checkboxWithTitle: "Also permanently delete profile data (--purge)",
            target: nil,
            action: nil
        )
        purgeCheckbox.state = .off
        alert.accessoryView = purgeCheckbox

        alert.addButton(withTitle: "Remove")
        alert.addButton(withTitle: "Cancel")

        let response = alert.runModal()
        guard response == .alertFirstButtonReturn else { return }

        let shouldPurge = purgeCheckbox.state == .on
        Task {
            await viewModel.removeProfile(
                name: profile.name,
                purge: shouldPurge,
                force: profile.isActive
            )
        }
    }
}

/// Hosts `AddAccountInlineView` in a lightweight window when triggered from classic `.menu` mode.
@MainActor
private final class AddAccountWindowController {
    static let shared = AddAccountWindowController()

    private var window: NSWindow?

    private init() {}

    func show(viewModel: AppViewModel, settings: AppSettings) {
        let contentView = AddAccountInlineView(
            viewModel: viewModel,
            settings: settings,
            onClose: { [weak self] in
                self?.window?.close()
            }
        )
        .frame(width: 340)

        let hostingController = NSHostingController(rootView: contentView)

        if let existing = window {
            existing.contentViewController = hostingController
            existing.center()
            NSApp.activate(ignoringOtherApps: true)
            existing.makeKeyAndOrderFront(nil)
            return
        }

        let created = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 340, height: 320),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        created.title = "Add Claude Account"
        created.isReleasedWhenClosed = false
        created.contentViewController = hostingController
        created.center()
        self.window = created

        NSApp.activate(ignoringOtherApps: true)
        created.makeKeyAndOrderFront(nil)
    }
}
