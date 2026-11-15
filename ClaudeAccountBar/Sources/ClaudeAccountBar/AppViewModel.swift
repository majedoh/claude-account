import AppKit
import Foundation
import Observation
import UserNotifications

/// Coordinates profile discovery, switching, local usage telemetry, identity caching,
/// global hotkeys, terminal launching, config sync, PATH repair, and filesystem watching.
@MainActor
@Observable
public final class AppViewModel {
    public enum ProfileValidationError: Error, LocalizedError, Equatable {
        case reservedDefaultName

        public var errorDescription: String? {
            switch self {
            case .reservedDefaultName:
                return "Profile name 'Default' is reserved for ~/.claude. Choose another name such as 'work' or 'personal'."
            }
        }
    }

    public let settings: AppSettings

    public private(set) var snapshot: AccountSnapshot
    public private(set) var verifications: [String: AccountVerificationState] = [:]
    public private(set) var usageByProfile: [String: AccountUsageSummary] = [:]
    public private(set) var isLoading: Bool = false
    public private(set) var isSwitchingProfile: String?
    public private(set) var isVerifyingAny: Bool = false
    public var bannerError: String?
    public var bannerNotice: String?
    public var bannerNoticeIsSuccess: Bool = false
    public private(set) var syncStatusMessage: String?
    public private(set) var lastSwitchedProfile: String?

    @ObservationIgnored
    public var onRequestClosePopover: (() -> Void)?
    @ObservationIgnored
    public var onRequestShowPopover: (() -> Void)?
    @ObservationIgnored
    public var onRequestOpenSettings: (() -> Void)?
    @ObservationIgnored
    public var onRequestOpenAddAccount: (() -> Void)?
    @ObservationIgnored
    public var onRequestOpenRemoveProfile: ((AccountProfile) -> Void)?
    @ObservationIgnored
    public var activeScreenProvider: (() -> NSScreen?)?
    @ObservationIgnored
    public var onPopoverLayoutChanged: (() -> Void)?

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
        if settings.syncSkillsDir { items.insert(.skills) }
        return items
    }

    public var managedProfiles: [AccountProfile] {
        snapshot.profiles.filter { !$0.isSystemDefault }
    }

    public var configuredWorkingDirectoryURL: URL? {
        let trimmed = settings.defaultWorkingDirectoryPath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let expanded = (trimmed as NSString).expandingTildeInPath
        return URL(fileURLWithPath: expanded, isDirectory: true)
    }

    public var isWorkingDirectoryValid: Bool {
        guard let url = configuredWorkingDirectoryURL else { return true }
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory)
            && isDirectory.boolValue
    }

    public var launchConfigurationError: String? {
        if !isWorkingDirectoryValid {
            return "Working folder not found: \(displayWorkingDirectory)"
        }
        do {
            _ = try TerminalLauncher.parseAdditionalFlags(settings.additionalClaudeFlags)
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    public var currentLaunchConfiguration: ClaudeLaunchConfiguration {
        let flags = (try? TerminalLauncher.parseAdditionalFlags(settings.additionalClaudeFlags)) ?? []
        let activeProfile = snapshot.activeProfile
        return ClaudeLaunchConfiguration(
            workingDirectory: configuredWorkingDirectoryURL,
            dangerouslySkipPermissions: settings.dangerouslySkipPermissions,
            continueLastSession: settings.continueSessionOnLaunch,
            additionalFlags: flags,
            targetKind: activeProfile?.storageKind ?? .managed,
            realClaudeURL: snapshot.realClaudeURL
        )
    }

    public var displayWorkingDirectory: String {
        let trimmed = settings.defaultWorkingDirectoryPath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "Home (~)" }
        return shortenedPath(trimmed)
    }

    public var workingDirectoryBasename: String {
        guard let url = configuredWorkingDirectoryURL else {
            return "Home (~)"
        }
        let standardizedPath = url.standardizedFileURL.path
        let homePath = FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL.path
        if standardizedPath == homePath {
            return "Home (~)"
        }
        let leaf = url.lastPathComponent
        return leaf.isEmpty ? standardizedPath : leaf
    }

    public var workingDirectoryParentDisplay: String {
        guard let url = configuredWorkingDirectoryURL else {
            return ""
        }
        let standardizedPath = url.standardizedFileURL.path
        let homePath = FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL.path
        if standardizedPath == homePath {
            return ""
        }
        let parentPath = url.deletingLastPathComponent().standardizedFileURL.path
        return shortenedPath(parentPath)
    }

    public var launchCommandPreview: String {
        do {
            let parsedFlags = try TerminalLauncher.parseAdditionalFlags(settings.additionalClaudeFlags)
            let activeProfile = snapshot.activeProfile
            let targetKind = activeProfile?.storageKind ?? .managed
            let config = ClaudeLaunchConfiguration(
                workingDirectory: configuredWorkingDirectoryURL,
                dangerouslySkipPermissions: settings.dangerouslySkipPermissions,
                continueLastSession: settings.continueSessionOnLaunch,
                additionalFlags: parsedFlags,
                targetKind: targetKind,
                realClaudeURL: snapshot.realClaudeURL
            )
            let commandLine = try TerminalLauncher.buildClaudeCommandLine(
                paths: currentPaths,
                isShimInPath: true,
                configuration: config
            )
            return formatCommandForPreview(commandLine)
        } catch {
            return "Invalid configuration: \(error.localizedDescription)"
        }
    }

    public var recommendedShellConfigFilename: String {
        pathSetupService.targetStartupFileURL().lastPathComponent
    }

    public var hasShimPathIssue: Bool {
        snapshot.health.issues.contains { issue in
            if case .shimNotAheadInPath = issue { return true }
            return false
        }
    }

    private let service: ClaudeAccountService
    private let configSyncService: ConfigSyncService
    private let terminalLauncher: TerminalLauncher
    private let hotKeyManager: GlobalHotKeyManager
    private let pathSetupService: PathSetupService
    private let localUsageService = LocalUsageService()
    private var stateWatcher: StateFileWatcher?
    private var watchedDirectoryPath: String?
    private var hasStarted = false
    private var isRefreshing = false
    private var refreshPending = false
    private var activeVerificationCount = 0

    public init(
        settings: AppSettings,
        service: ClaudeAccountService = ClaudeAccountService(),
        configSyncService: ConfigSyncService = ConfigSyncService(),
        terminalLauncher: TerminalLauncher = TerminalLauncher(),
        hotKeyManager: GlobalHotKeyManager? = nil,
        pathSetupService: PathSetupService = PathSetupService()
    ) {
        self.settings = settings
        self.service = service
        self.configSyncService = configSyncService
        self.terminalLauncher = terminalLauncher
        self.hotKeyManager = hotKeyManager ?? GlobalHotKeyManager()
        self.pathSetupService = pathSetupService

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

        // Preload cached non-sensitive identities so email and plan badges appear in 0ms.
        self.verifications = settings.loadCachedIdentities().mapValues(\.toVerificationState)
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
        upgradeLegacyShellPathIfNeeded()
        restartWatcherIfNeeded()

        Task { @MainActor [weak self] in
            await self?.refresh()
        }
    }

    public func refresh() async {
        await performRefresh(verifyStaleMetadata: true)
    }

    public func refreshUsageOnly() async {
        await computeUsage(for: snapshot.profiles)
        onPopoverLayoutChanged?()
    }

    public func refreshAllMetadata() async {
        await performRefresh(verifyStaleMetadata: false)
        await refreshMetadata(for: snapshot.profiles, forceVerify: true)
    }

    public func switchToProfile(_ name: String, showHUD: Bool = true) async {
        do {
            try await performSwitch(to: name, showHUD: showHUD)
        } catch {
            bannerError = error.localizedDescription
        }
    }

    public func cycleToNextProfile() {
        let profiles = snapshot.profiles
        guard !profiles.isEmpty else { return }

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

    public func switchAndOpenTerminal(
        _ profile: AccountProfile,
        workingDirectoryOverride: URL? = nil
    ) async {
        await switchAndOpenTerminal(
            profile.name,
            workingDirectoryOverride: workingDirectoryOverride
        )
    }

    public func switchAndOpenTerminal(
        _ name: String,
        workingDirectoryOverride: URL? = nil
    ) async {
        bannerError = nil
        bannerNotice = nil
        bannerNoticeIsSuccess = false

        do {
            let parsedFlags = try TerminalLauncher.parseAdditionalFlags(settings.additionalClaudeFlags)
            let targetDirectory = workingDirectoryOverride ?? configuredWorkingDirectoryURL

            let existingProfile = snapshot.profiles.first(where: { $0.name == name })
            let alreadyActive = snapshot.activeProfileName == name
                && (existingProfile?.isActive ?? false)
            if !alreadyActive {
                try await performSwitch(to: name, showHUD: true)
            }

            let targetProfile = snapshot.profiles.first(where: { $0.name == name }) ?? existingProfile
            let targetKind: ProfileStorageKind = targetProfile?.storageKind
                ?? (name == AccountProfile.systemDefaultName ? .systemDefault : .managed)

            let resolvedRealClaudeURL: URL?
            if targetKind == .systemDefault {
                resolvedRealClaudeURL = snapshot.realClaudeURL
                    ?? service.checkHealth(
                        paths: currentPaths,
                        customManagerPath: settings.customManagerPath
                    ).realClaudeURL
            } else {
                resolvedRealClaudeURL = snapshot.realClaudeURL
            }

            let configuration = ClaudeLaunchConfiguration(
                workingDirectory: targetDirectory,
                dangerouslySkipPermissions: settings.dangerouslySkipPermissions,
                continueLastSession: settings.continueSessionOnLaunch,
                additionalFlags: parsedFlags,
                targetKind: targetKind,
                realClaudeURL: resolvedRealClaudeURL
            )

            try await terminalLauncher.launchClaudeSession(
                terminal: settings.preferredTerminal,
                paths: currentPaths,
                isShimInPath: snapshot.health.isShimAheadInPath,
                configuration: configuration
            )

            let displayLabel = targetProfile?.displayTitle ?? name
            if let targetDirectory {
                bannerNotice = "Launched \(settings.preferredTerminal.displayName) for '\(displayLabel)' in \(shortenedPath(targetDirectory.path))."
            } else {
                bannerNotice = "Launched \(settings.preferredTerminal.displayName) for '\(displayLabel)'."
            }
            bannerNoticeIsSuccess = true
            onRequestClosePopover?()
        } catch {
            bannerError = error.localizedDescription
        }
    }

    public func switchAndChooseFolder(_ profile: AccountProfile) async {
        guard let chosenURL = chooseWorkingDirectory(reopenPopoverAfter: false) else {
            return
        }
        await switchAndOpenTerminal(profile, workingDirectoryOverride: chosenURL)
    }

    @discardableResult
    public func chooseWorkingDirectory(reopenPopoverAfter: Bool = true) -> URL? {
        onRequestClosePopover?()
        NSApp.activate(ignoringOtherApps: true)

        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = true
        panel.prompt = "Select Folder"
        panel.message = "Choose a working directory for newly launched Claude Code sessions."

        if isWorkingDirectoryValid {
            panel.directoryURL = configuredWorkingDirectoryURL ?? FileManager.default.homeDirectoryForCurrentUser
        } else {
            panel.directoryURL = FileManager.default.homeDirectoryForCurrentUser
        }

        let response = panel.runModal()
        var chosenURL: URL?
        if response == .OK, let url = panel.url {
            settings.recordWorkingDirectory(url.path)
            chosenURL = url
        }

        if reopenPopoverAfter {
            DispatchQueue.main.async { [weak self] in
                self?.onRequestShowPopover?()
            }
        }

        return chosenURL
    }

    public func selectRecentWorkingDirectory(_ path: String) {
        settings.recordWorkingDirectory(path)
    }

    public func clearWorkingDirectory() {
        settings.clearWorkingDirectory()
    }

    public func removeRecentWorkingDirectory(_ path: String) {
        settings.removeRecentWorkingDirectory(path)
    }

    public func shortenedPath(_ path: String) -> String {
        let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "~" }
        let expanded = (trimmed as NSString).expandingTildeInPath
        let homePath = FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL.path
        if expanded == homePath {
            return "~"
        }
        if expanded.hasPrefix(homePath + "/") {
            return "~/" + String(expanded.dropFirst(homePath.count + 1))
        }
        return expanded
    }

    public func configureShellPathAutomatically() {
        bannerError = nil
        bannerNotice = nil
        bannerNoticeIsSuccess = false

        do {
            let paths = currentPaths
            let result = try pathSetupService.configureShellPath(
                shimDirURL: snapshot.health.shimDirectoryURL,
                bypassMarkerURL: pathSetupService.bypassMarkerURL(for: paths)
            )
            let filename = result.modifiedFileURL.lastPathComponent
            if result.alreadyConfigured {
                bannerNotice = "PATH export is already present in \(filename). New terminals will pick it up automatically."
            } else {
                bannerNotice = "Configured PATH export in \(filename). New terminals will pick it up automatically."
            }
            bannerNoticeIsSuccess = true
            Task { @MainActor [weak self] in
                await self?.refresh()
            }
        } catch {
            bannerError = error.localizedDescription
        }
    }

    public func revealProfileInFinder(_ profile: AccountProfile) {
        let fm = FileManager.default
        if fm.fileExists(atPath: profile.configDir.path) {
            NSWorkspace.shared.activateFileViewerSelecting([profile.configDir])
        } else {
            let parent = profile.configDir.deletingLastPathComponent()
            if fm.fileExists(atPath: parent.path) {
                NSWorkspace.shared.activateFileViewerSelecting([parent])
            } else {
                bannerError = "Profile folder does not exist on disk: \(profile.configDir.path)"
            }
        }
    }

    public func openSettings() {
        onRequestClosePopover?()
        onRequestOpenSettings?()
    }

    public func openAddAccount() {
        clearBanners()
        onRequestClosePopover?()
        onRequestOpenAddAccount?()
    }

    public func openRemoveProfile(_ profile: AccountProfile) {
        guard !profile.isSystemDefault else {
            bannerError = "The Default (~/.claude) profile cannot be removed. You can hide it in Preferences → General."
            return
        }
        clearBanners()
        onRequestClosePopover?()
        onRequestOpenRemoveProfile?(profile)
    }

    public func verifyProfile(_ name: String) async {
        guard let profile = snapshot.profiles.first(where: { $0.name == name }) else { return }
        await refreshMetadata(for: [profile], forceVerify: true)
    }

    public func verifyAllProfiles() async {
        guard !isVerifyingAny else { return }
        let profiles = snapshot.profiles
        guard !profiles.isEmpty else {
            bannerNotice = "No profiles to verify."
            bannerNoticeIsSuccess = false
            return
        }
        await refreshMetadata(for: profiles, forceVerify: true)
    }

    public func validateNewProfileName(_ candidate: String) -> Result<String, Error> {
        let existingManagedNames = snapshot.profiles
            .filter { !$0.isSystemDefault }
            .map(\.name)
        return Result {
            let validated = try ProfileNameValidator.validate(
                candidate,
                existingNames: existingManagedNames
            )
            if validated.lowercased() == AccountProfile.systemDefaultName.lowercased() {
                throw ProfileValidationError.reservedDefaultName
            }
            return validated
        }
    }

    @discardableResult
    public func launchAddAccount(name: String, options: AddAccountOptions) async -> Bool {
        bannerError = nil
        bannerNotice = nil
        bannerNoticeIsSuccess = false

        do {
            let validated = try validateNewProfileName(name).get()
            try await terminalLauncher.launchAddAccount(
                profileName: validated,
                options: options,
                terminal: settings.preferredTerminal,
                paths: currentPaths,
                isShimInPath: snapshot.health.isShimAheadInPath
            )
            bannerNotice = "Opened \(settings.preferredTerminal.displayName) to add '\(validated)'."
            bannerNoticeIsSuccess = true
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
        bannerNoticeIsSuccess = false

        let targetProfile = snapshot.profiles.first(where: { $0.name == name })
        if targetProfile?.isSystemDefault == true
            || name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == AccountProfile.systemDefaultName.lowercased() {
            bannerError = "The Default (~/.claude) profile cannot be removed. You can hide it in Preferences → General."
            return false
        }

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
            usageByProfile.removeValue(forKey: name)
            persistCachedIdentities()
            await refresh()
            bannerNotice = purge
                ? "Removed '\(name)' and deleted local profile data."
                : "Removed '\(name)' (local profile files kept)."
            bannerNoticeIsSuccess = true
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
        let targets = managedProfiles
        guard !targets.isEmpty else {
            syncStatusMessage = "No managed profiles available to sync."
            return
        }

        do {
            let reports = try configSyncService.syncAll(items: items, profiles: targets)
            let linkedCount = reports.values.reduce(0) { $0 + $1.linkedItems.count }
            let skippedCount = reports.values.reduce(0) { $0 + $1.skippedExistingItems.count }
            syncStatusMessage = "Synced \(linkedCount) link(s) across \(reports.count) profile(s); skipped \(skippedCount) existing local item(s)."
        } catch {
            syncStatusMessage = "Sync failed: \(error.localizedDescription)"
        }
    }

    public func removeManagedConfigSymlinks() {
        let targets = managedProfiles
        guard !targets.isEmpty else {
            syncStatusMessage = "No managed profiles available."
            return
        }

        do {
            var removedTotal = 0
            for profile in targets {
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
        bannerNoticeIsSuccess = false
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

    public func handleIncludeDefaultChanged() {
        Task { @MainActor [weak self] in
            await self?.refresh()
        }
    }

    public func handleConfigSyncSettingChanged() {
        if settings.syncGlobalConfigEnabled && !managedProfiles.isEmpty {
            syncGlobalConfigNow()
        }
    }

    public func clearBanners() {
        bannerError = nil
        bannerNotice = nil
        bannerNoticeIsSuccess = false
    }

    private func performRefresh(verifyStaleMetadata: Bool) async {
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

            let defaultBypassActive = pathSetupService.isDefaultModeBypassActive(paths: paths)
            if !defaultBypassActive {
                let markerURL = pathSetupService.bypassMarkerURL(for: paths)
                if FileManager.default.fileExists(atPath: markerURL.path) {
                    try? pathSetupService.setDefaultModeBypass(false, paths: paths)
                }
            }

            let loaded = await service.loadSnapshot(
                paths: paths,
                customManagerPath: settings.customManagerPath,
                preserveAuthEnvironment: settings.preserveAuthEnvironment,
                includeDefaultProfile: settings.includeDefaultClaudeProfile,
                defaultModeActive: defaultBypassActive
            )
            snapshot = loaded

            let validNames = Set(loaded.profiles.map(\.name))
            pruneStaleVerifications(keeping: validNames)
            usageByProfile = usageByProfile.filter { validNames.contains($0.key) }

            let managed = loaded.profiles.filter { !$0.isSystemDefault }
            if settings.syncGlobalConfigEnabled && !managed.isEmpty {
                applyConfigSyncQuietly(profiles: managed)
            }

            if verifyStaleMetadata {
                await refreshMetadata(for: loaded.profiles, forceVerify: false)
            } else {
                await computeUsage(for: loaded.profiles)
                onPopoverLayoutChanged?()
            }
        } while refreshPending
    }

    private func refreshMetadata(for profiles: [AccountProfile], forceVerify: Bool) async {
        guard !profiles.isEmpty else {
            usageByProfile = [:]
            onPopoverLayoutChanged?()
            return
        }

        await computeUsage(for: profiles)
        onPopoverLayoutChanged?()

        let now = Date()
        let staleCutoff = now.addingTimeInterval(-120)
        let profilesToVerify = profiles.filter { profile in
            if forceVerify {
                return true
            }
            guard let state = verifications[profile.name] else {
                return true
            }
            switch state {
            case .unverified, .failed:
                return true
            case .checking:
                return false
            case .verified(_, _, _, _, _, let checkedAt):
                return checkedAt < staleCutoff
            }
        }

        guard !profilesToVerify.isEmpty else {
            persistCachedIdentities()
            onPopoverLayoutChanged?()
            return
        }

        activeVerificationCount += 1
        isVerifyingAny = true
        defer {
            activeVerificationCount = max(0, activeVerificationCount - 1)
            isVerifyingAny = activeVerificationCount > 0
        }

        for profile in profilesToVerify {
            if case .verified = verifications[profile.name] {
                // Keep cached identity visible while revalidating in background.
            } else {
                verifications[profile.name] = .checking
            }
        }

        let paths = currentPaths
        let realClaudeURL = snapshot.realClaudeURL
        let preserveAuthEnv = settings.preserveAuthEnvironment
        let accountService = service

        let verifiedResults = await withTaskGroup(of: (String, AccountVerificationState).self) { group in
            for profile in profilesToVerify {
                group.addTask {
                    let state = await accountService.verifyAuthStatus(
                        for: profile,
                        paths: paths,
                        realClaudeURL: realClaudeURL,
                        preserveAuthEnvironment: preserveAuthEnv
                    )
                    return (profile.name, state)
                }
            }
            var collected: [(String, AccountVerificationState)] = []
            for await item in group {
                collected.append(item)
            }
            return collected
        }

        for (name, state) in verifiedResults {
            verifications[name] = state
        }

        await computeUsage(for: profiles)
        persistCachedIdentities()
        onPopoverLayoutChanged?()
    }

    private func computeUsage(for profiles: [AccountProfile]) async {
        guard !profiles.isEmpty else {
            usageByProfile = [:]
            return
        }

        let currentVerifications = verifications
        let usageService = localUsageService
        let now = Date()

        let computed = await withTaskGroup(of: (String, AccountUsageSummary).self) { group in
            for profile in profiles {
                let knownPlanTier = Self.planTier(from: currentVerifications[profile.name])
                group.addTask {
                    let summary = await usageService.summarizeUsage(
                        configDir: profile.configDir,
                        planTier: knownPlanTier,
                        now: now
                    )
                    return (profile.name, summary)
                }
            }
            var map: [String: AccountUsageSummary] = [:]
            for await (name, summary) in group {
                map[name] = summary
            }
            return map
        }

        for (name, summary) in computed {
            usageByProfile[name] = summary
        }
    }

    private func persistCachedIdentities() {
        var cached: [String: CachedProfileIdentity] = [:]
        for (name, state) in verifications {
            if let identity = CachedProfileIdentity.from(state) {
                cached[name] = identity
            }
        }
        settings.saveCachedIdentities(cached)
    }

    private static func planTier(from state: AccountVerificationState?) -> String? {
        guard let state else { return nil }
        if case .verified(_, _, let planTier, _, _, _) = state {
            return planTier
        }
        return nil
    }

    private func upgradeLegacyShellPathIfNeeded() {
        let rcURL = pathSetupService.targetStartupFileURL()
        guard FileManager.default.fileExists(atPath: rcURL.path),
              let contents = try? String(contentsOf: rcURL, encoding: .utf8),
              contents.contains("# Added by ClaudeAccountBar") else {
            return
        }
        let paths = currentPaths
        _ = try? pathSetupService.configureShellPath(
            shimDirURL: paths.shimDirURL,
            bypassMarkerURL: pathSetupService.bypassMarkerURL(for: paths)
        )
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
            cycleToNextProfile()
        }
    }

    private func performSwitch(to name: String, showHUD: Bool) async throws {
        guard isSwitchingProfile == nil else { return }

        bannerError = nil
        bannerNotice = nil
        bannerNoticeIsSuccess = false
        isSwitchingProfile = name
        defer { isSwitchingProfile = nil }

        let paths = currentPaths
        if name == AccountProfile.systemDefaultName {
            try pathSetupService.setDefaultModeBypass(true, paths: paths)
        } else {
            try pathSetupService.setDefaultModeBypass(false, paths: paths)
            try await service.switchAccount(
                to: name,
                paths: paths,
                customManagerPath: settings.customManagerPath,
                preserveAuthEnvironment: settings.preserveAuthEnvironment
            )
        }

        lastSwitchedProfile = name
        NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now)
        await performRefresh(verifyStaleMetadata: false)
        isSwitchingProfile = nil

        if showHUD {
            let hudLabel = name == AccountProfile.systemDefaultName ? "Default (~/.claude)" : name
            SwitchHUDController.shared.show(
                message: "Switched Claude Code → \(hudLabel)",
                screen: activeScreenProvider?()
            )
            dispatchSwitchNotificationDetached(profileName: hudLabel)
        }

        let currentProfiles = snapshot.profiles
        Task { @MainActor [weak self] in
            await self?.refreshMetadata(for: currentProfiles, forceVerify: false)
        }
    }

    private func formatCommandForPreview(_ commandLine: String) -> String {
        var display = commandLine
        let shimQuoted = "'" + currentPaths.shimURL.path.replacingOccurrences(of: "'", with: "'\\''") + "'"
        display = display.replacingOccurrences(of: shimQuoted, with: "claude")
        display = display.replacingOccurrences(of: currentPaths.shimURL.path, with: "claude")

        if let realClaudeURL = snapshot.realClaudeURL {
            let realQuoted = "'" + realClaudeURL.path.replacingOccurrences(of: "'", with: "'\\''") + "'"
            display = display.replacingOccurrences(of: realQuoted, with: "claude")
        }

        let homePath = FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL.path
        if let dirURL = configuredWorkingDirectoryURL {
            let fullDirPath = dirURL.standardizedFileURL.path
            let quotedDir = "'" + fullDirPath.replacingOccurrences(of: "'", with: "'\\''") + "'"
            let prettyDir = shortenedPath(fullDirPath)
            let safeBareSet = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "/._-~"))
            let replacementDir: String
            if prettyDir.unicodeScalars.allSatisfy({ safeBareSet.contains($0) }) {
                replacementDir = prettyDir
            } else {
                replacementDir = "'" + prettyDir.replacingOccurrences(of: "'", with: "'\\''") + "'"
            }
            display = display.replacingOccurrences(of: "cd \(quotedDir)", with: "cd \(replacementDir)")
            display = display.replacingOccurrences(of: homePath, with: "~")
        }
        return display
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

    private func dispatchSwitchNotificationDetached(profileName: String) {
        guard settings.showSwitchNotifications,
              Bundle.main.bundleIdentifier != nil,
              Bundle.main.bundleURL.pathExtension == "app" else {
            return
        }

        Task.detached {
            let center = UNUserNotificationCenter.current()
            let notificationSettings = await center.notificationSettings()
            guard notificationSettings.authorizationStatus == .authorized else {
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
}
