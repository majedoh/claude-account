import AppKit
import Foundation
import Observation
import UserNotifications

/// Coordinates profile discovery, switching, on-demand verification, global hotkeys,
/// terminal launching, config sync, and filesystem watching for the menu bar UI.
@MainActor
@Observable
public final class AppViewModel {
    public let settings: AppSettings

    public private(set) var snapshot: AccountSnapshot
    public private(set) var verifications: [String: AccountVerificationState] = [:]
    public private(set) var isLoading: Bool = false
    public private(set) var isSwitchingProfile: String?
    public private(set) var isVerifyingAny: Bool = false
    public var bannerError: String?
    public var bannerNotice: String?
    public private(set) var syncStatusMessage: String?
    public private(set) var lastSwitchedProfile: String?

    public var isHotKeyActive: Bool {
        hotKeyManager.isRegistered
    }

    public var currentPaths: ClaudeAccountPaths {
        ClaudeAccountPaths.resolve(customHomePath: settings.customAccountHomePath)
    }

    public var selectedSyncItems: Set<ConfigSyncItem> {
        var items: Set<ConfigSyncItem> = []
        if settings.syncClaudeMD { items.insert(.claudeMD) }
        if settings.syncSettingsJSON { items.insert(.settingsJSON) }
        if settings.syncCommandsDir { items.insert(.commands) }
        if settings.syncAgentsDir { items.insert(.agents) }
        return items
    }

    private let service: ClaudeAccountService
    private let configSyncService: ConfigSyncService
    private let terminalLauncher: TerminalLauncher
    private let hotKeyManager: GlobalHotKeyManager
    private var stateWatcher: StateFileWatcher?
    private var watchedDirectoryPath: String?
    private var hasStarted = false
    private var isRefreshing = false
    private var refreshPending = false
    private var notificationPermissionRequested = false

    public init(
        settings: AppSettings,
        service: ClaudeAccountService = ClaudeAccountService(),
        configSyncService: ConfigSyncService = ConfigSyncService(),
        terminalLauncher: TerminalLauncher = TerminalLauncher(),
        hotKeyManager: GlobalHotKeyManager? = nil
    ) {
        self.settings = settings
        self.service = service
        self.configSyncService = configSyncService
        self.terminalLauncher = terminalLauncher
        self.hotKeyManager = hotKeyManager ?? GlobalHotKeyManager()

        let initialPaths = ClaudeAccountPaths.resolve(customHomePath: settings.customAccountHomePath)
        self.snapshot = AccountSnapshot(
            profiles: [],
            activeProfileName: nil,
            realClaudeURL: nil,
            health: HealthCheckStatus(
                managerURL: nil,
                shimURL: initialPaths.shimURL,
                shimDirectoryURL: initialPaths.shimDirURL,
                realClaudeURL: nil,
                isShimAheadInPath: false,
                issues: []
            )
        )
    }

    public func start() {
        guard !hasStarted else { return }
        hasStarted = true

        hotKeyManager.onAction = { [weak self] action in
            Task { @MainActor [weak self] in
                self?.handleHotKey(action)
            }
        }
        hotKeyManager.setEnabled(settings.globalHotKeysEnabled)
        settings.refreshLaunchAtLoginStatus()
        restartWatcherIfNeeded()

        Task { @MainActor [weak self] in
            await self?.refresh()
        }
    }

    public func refresh() async {
        if isRefreshing {
            refreshPending = true
            return
        }

        isRefreshing = true
        if snapshot.profiles.isEmpty {
            isLoading = true
        }
        defer {
            isRefreshing = false
            isLoading = false
        }

        repeat {
            refreshPending = false
            restartWatcherIfNeeded()
            let paths = currentPaths
            let loaded = await service.loadSnapshot(
                paths: paths,
                customManagerPath: settings.customManagerPath,
                preserveAuthEnvironment: settings.preserveAuthEnvironment
            )
            snapshot = loaded
            pruneStaleVerifications(keeping: Set(loaded.profiles.map(\.name)))
            if settings.syncGlobalConfigEnabled && !loaded.profiles.isEmpty {
                applyConfigSyncQuietly(profiles: loaded.profiles)
            }
        } while refreshPending
    }

    public func switchToProfile(_ name: String, showHUD: Bool = true) async {
        do {
            try await performSwitch(to: name, showHUD: showHUD)
        } catch {
            bannerError = error.localizedDescription
        }
    }

    public func switchAndOpenTerminal(_ name: String) async {
        do {
            try await performSwitch(to: name, showHUD: true)
            try await terminalLauncher.launchClaudeSession(
                terminal: settings.preferredTerminal,
                paths: currentPaths,
                isShimInPath: snapshot.health.isShimAheadInPath
            )
            bannerNotice = "Opened \(settings.preferredTerminal.displayName) for '\(name)'."
        } catch {
            bannerError = error.localizedDescription
        }
    }

    public func verifyProfile(_ name: String) async {
        guard let profile = snapshot.profiles.first(where: { $0.name == name }) else { return }
        verifications[name] = .checking
        let state = await service.verifyAuthStatus(
            for: profile,
            paths: currentPaths,
            realClaudeURL: snapshot.realClaudeURL,
            preserveAuthEnvironment: settings.preserveAuthEnvironment
        )
        verifications[name] = state
    }

    public func verifyAllProfiles() async {
        guard !isVerifyingAny else { return }
        let profiles = snapshot.profiles
        guard !profiles.isEmpty else {
            bannerNotice = "No profiles to verify."
            return
        }

        isVerifyingAny = true
        defer { isVerifyingAny = false }

        for profile in profiles {
            verifications[profile.name] = .checking
        }

        let paths = currentPaths
        let realClaudeURL = snapshot.realClaudeURL
        let preserveAuthEnv = settings.preserveAuthEnvironment

        for profile in profiles {
            let state = await service.verifyAuthStatus(
                for: profile,
                paths: paths,
                realClaudeURL: realClaudeURL,
                preserveAuthEnvironment: preserveAuthEnv
            )
            verifications[profile.name] = state
        }
    }

    @discardableResult
    public func launchAddAccount(name: String, options: AddAccountOptions) async -> Bool {
        bannerError = nil
        bannerNotice = nil

        do {
            let validated = try ProfileNameValidator.validate(
                name,
                existingNames: snapshot.profiles.map(\.name)
            )
            try await terminalLauncher.launchAddAccount(
                profileName: validated,
                options: options,
                terminal: settings.preferredTerminal,
                paths: currentPaths,
                isShimInPath: snapshot.health.isShimAheadInPath
            )
            bannerNotice = "Opened \(settings.preferredTerminal.displayName) to add '\(validated)'."
            return true
        } catch {
            bannerError = error.localizedDescription
            return false
        }
    }

    @discardableResult
    public func removeProfile(name: String, purge: Bool, force: Bool) async -> Bool {
        bannerError = nil
        bannerNotice = nil

        do {
            try await service.removeProfile(
                name: name,
                purge: purge,
                force: force,
                paths: currentPaths,
                customManagerPath: settings.customManagerPath,
                preserveAuthEnvironment: settings.preserveAuthEnvironment
            )
            verifications.removeValue(forKey: name)
            await refresh()
            bannerNotice = purge
                ? "Removed '\(name)' and deleted local profile data."
                : "Removed '\(name)' (local profile files kept)."
            return true
        } catch {
            bannerError = error.localizedDescription
            return false
        }
    }

    public func syncGlobalConfigNow() {
        let items = selectedSyncItems
        guard !items.isEmpty else {
            syncStatusMessage = "Select at least one config item to sync."
            return
        }
        guard !snapshot.profiles.isEmpty else {
            syncStatusMessage = "No profiles available to sync."
            return
        }

        do {
            let reports = try configSyncService.syncAll(items: items, profiles: snapshot.profiles)
            let linkedCount = reports.values.reduce(0) { $0 + $1.linkedItems.count }
            let skippedCount = reports.values.reduce(0) { $0 + $1.skippedExistingItems.count }
            syncStatusMessage = "Synced \(linkedCount) link(s) across \(reports.count) profile(s); skipped \(skippedCount) existing local item(s)."
        } catch {
            syncStatusMessage = "Sync failed: \(error.localizedDescription)"
        }
    }

    public func removeManagedConfigSymlinks() {
        guard !snapshot.profiles.isEmpty else {
            syncStatusMessage = "No profiles available."
            return
        }

        do {
            var removedTotal = 0
            for profile in snapshot.profiles {
                let removed = try configSyncService.removeManagedSymlinks(fromProfileDir: profile.configDir)
                removedTotal += removed.count
            }
            syncStatusMessage = "Removed \(removedTotal) managed symlink(s). Local files were preserved."
        } catch {
            syncStatusMessage = "Cleanup failed: \(error.localizedDescription)"
        }
    }

    public func copyPathExportSnippet() {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(snapshot.health.pathExportSnippet, forType: .string)
        bannerNotice = "Copied PATH export command to Clipboard."
    }

    public func isTerminalInstalled(_ terminal: PreferredTerminal) -> Bool {
        terminalLauncher.isInstalled(terminal)
    }

    public func updateHotKeysEnabled(_ enabled: Bool) {
        settings.globalHotKeysEnabled = enabled
        hotKeyManager.setEnabled(enabled)
    }

    public func setLaunchAtLogin(_ enabled: Bool) {
        settings.setLaunchAtLogin(enabled)
    }

    public func handlePathsChanged() {
        restartWatcherIfNeeded()
        Task { @MainActor [weak self] in
            await self?.refresh()
        }
    }

    public func handleConfigSyncSettingChanged() {
        if settings.syncGlobalConfigEnabled && !snapshot.profiles.isEmpty {
            syncGlobalConfigNow()
        }
    }

    public func clearBanners() {
        bannerError = nil
        bannerNotice = nil
    }

    private func handleHotKey(_ action: HotKeyAction) {
        let profiles = snapshot.profiles
        guard !profiles.isEmpty else { return }

        switch action {
        case .switchToIndex(let index):
            guard let target = profiles.first(where: { $0.index == index }) else { return }
            Task { @MainActor [weak self] in
                await self?.switchToProfile(target.name, showHUD: true)
            }
        case .cycleNext:
            let nextIndex: Int
            if let currentIndex = profiles.firstIndex(where: \.isActive) {
                nextIndex = (currentIndex + 1) % profiles.count
            } else {
                nextIndex = 0
            }
            let target = profiles[nextIndex]
            Task { @MainActor [weak self] in
                await self?.switchToProfile(target.name, showHUD: true)
            }
        }
    }

    private func performSwitch(to name: String, showHUD: Bool) async throws {
        guard isSwitchingProfile == nil else { return }

        bannerError = nil
        bannerNotice = nil
        isSwitchingProfile = name
        defer { isSwitchingProfile = nil }

        try await service.switchAccount(
            to: name,
            paths: currentPaths,
            customManagerPath: settings.customManagerPath,
            preserveAuthEnvironment: settings.preserveAuthEnvironment
        )

        lastSwitchedProfile = name
        NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now)
        await refresh()

        if showHUD {
            SwitchHUDController.shared.show(message: "Switched Claude Code → \(name)")
            await postSwitchNotificationIfSupported(profileName: name)
        }
    }

    private func restartWatcherIfNeeded() {
        let directoryURL = currentPaths.stateFileURL.deletingLastPathComponent()
        let fileName = currentPaths.stateFileURL.lastPathComponent
        guard watchedDirectoryPath != directoryURL.path || stateWatcher == nil else { return }

        stateWatcher?.stop()
        watchedDirectoryPath = directoryURL.path

        let watcher = StateFileWatcher(
            directoryURL: directoryURL,
            stateFileName: fileName,
            debounceInterval: 0.10
        ) { [weak self] in
            Task { @MainActor [weak self] in
                await self?.refresh()
            }
        }
        stateWatcher = watcher
        watcher.start()
    }

    private func pruneStaleVerifications(keeping validNames: Set<String>) {
        verifications = verifications.filter { validNames.contains($0.key) }
    }

    private func applyConfigSyncQuietly(profiles: [AccountProfile]) {
        let items = selectedSyncItems
        guard !items.isEmpty else { return }
        do {
            let reports = try configSyncService.syncAll(items: items, profiles: profiles)
            let linkedCount = reports.values.reduce(0) { $0 + $1.linkedItems.count }
            if linkedCount > 0 {
                syncStatusMessage = "Auto-synced \(linkedCount) global config link(s)."
            }
        } catch {
            syncStatusMessage = "Auto-sync warning: \(error.localizedDescription)"
        }
    }

    private func postSwitchNotificationIfSupported(profileName: String) async {
        guard settings.showSwitchNotifications,
              Bundle.main.bundleIdentifier != nil,
              Bundle.main.bundleURL.pathExtension == "app" else {
            return
        }

        let center = UNUserNotificationCenter.current()
        if !notificationPermissionRequested {
            notificationPermissionRequested = true
            _ = try? await center.requestAuthorization(options: [.alert])
        }

        let notificationSettings = await center.notificationSettings()
        let status = notificationSettings.authorizationStatus
        guard status == .authorized || status == .provisional else {
            return
        }

        let content = UNMutableNotificationContent()
        content.title = "Switched Claude Code → \(profileName)"
        content.body = "Applies to newly opened Claude sessions"

        let request = UNNotificationRequest(
            identifier: "com.claudeaccountbar.switch",
            content: content,
            trigger: nil
        )
        try? await center.add(request)
    }
}
