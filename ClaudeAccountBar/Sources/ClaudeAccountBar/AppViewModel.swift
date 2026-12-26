import AppKit
import Foundation
import Observation
import UniformTypeIdentifiers
import UserNotifications

public struct AccountRecentSessionItem: Sendable, Equatable, Identifiable {
    public var id: String { "\(profile.name)::\(session.sessionId)" }
    public let profile: AccountProfile
    public let session: RecentClaudeSession

    public init(profile: AccountProfile, session: RecentClaudeSession) {
        self.profile = profile
        self.session = session
    }
}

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
    public private(set) var diagnosticsByProfile: [String: ProfileDiagnostics] = [:]
    public var selectedSettingsSection: SettingsSidebarSection = .accounts
    public private(set) var isLoading: Bool = false
    public private(set) var isSwitchingProfile: String?
    public private(set) var isVerifyingAny: Bool = false
    public var bannerError: String?
    public var bannerNotice: String?
    public var bannerNoticeIsSuccess: Bool = false
    public private(set) var syncStatusMessage: String?
    public private(set) var lastSwitchedProfile: String?
    public var isPopoverVisible: Bool = false
    public private(set) var cachedDirectoryValidityByPath: [String: Bool] = [:]
    public private(set) var cachedGitBranchByPath: [String: String?] = [:]

    @ObservationIgnored
    public var onRequestClosePopover: (() -> Void)?
    @ObservationIgnored
    public var onRequestShowPopover: (() -> Void)?
    @ObservationIgnored
    public var onRequestOpenSettings: (() -> Void)?
    @ObservationIgnored
    public var onRequestOpenSettingsSection: ((SettingsSidebarSection?) -> Void)?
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

    public var orderedProfiles: [AccountProfile] {
        let profiles = snapshot.profiles
        let order = settings.profileSortOrder
        let sorted: [AccountProfile]
        if order.isEmpty {
            sorted = profiles
        } else {
            var rankByName: [String: Int] = [:]
            for (idx, name) in order.enumerated() where rankByName[name] == nil {
                rankByName[name] = idx
            }
            sorted = profiles.enumerated().sorted { lhs, rhs in
                switch (rankByName[lhs.element.name], rankByName[rhs.element.name]) {
                case let (leftRank?, rightRank?):
                    return leftRank < rightRank
                case (_?, nil):
                    return true
                case (nil, _?):
                    return false
                case (nil, nil):
                    return lhs.offset < rhs.offset
                }
            }.map(\.element)
        }
        return sorted.enumerated().map { offset, profile in
            let slotIndex = offset + 1
            return profile.index == slotIndex ? profile : profile.withIndex(slotIndex)
        }
    }

    public func availabilityState(
        for profile: AccountProfile,
        now: Date = Date()
    ) -> ProfileAvailabilityState {
        profile.availabilityState(
            verification: verifications[profile.name] ?? .unverified,
            usage: usageByProfile[profile.name],
            treatExhaustedWindowAsCooldown: settings.usageDisplayMode == .rolling5hWindow,
            now: now
        )
    }

    public func bestAvailableProfile(
        excluding excludedNames: Set<String> = [],
        now: Date = Date()
    ) -> AccountProfile? {
        let candidates = orderedProfiles.filter { profile in
            guard !excludedNames.contains(profile.name) else { return false }
            let state = availabilityState(for: profile, now: now)
            switch state {
            case .available, .active:
                return true
            case .activeCooldown, .cooldown, .disabled, .loggedOut, .authError:
                return false
            }
        }
        return candidates.min { lhs, rhs in
            if lhs.priority != rhs.priority {
                return lhs.priority < rhs.priority
            }
            return lhs.index < rhs.index
        }
    }

    public var allRecentSessions: [AccountRecentSessionItem] {
        var collected: [AccountRecentSessionItem] = []
        for profile in orderedProfiles {
            let sessions = usageByProfile[profile.name]?.recentSessions ?? []
            for session in sessions {
                collected.append(AccountRecentSessionItem(profile: profile, session: session))
            }
        }
        return collected.sorted { lhs, rhs in
            if lhs.session.lastActiveAt != rhs.session.lastActiveAt {
                return lhs.session.lastActiveAt > rhs.session.lastActiveAt
            }
            if lhs.profile.index != rhs.profile.index {
                return lhs.profile.index < rhs.profile.index
            }
            return lhs.session.sessionId < rhs.session.sessionId
        }
    }

    public func displayTitle(for profile: AccountProfile) -> String {
        settings.displayName(for: profile)
    }

    public func activeEmailPrefix(for profile: AccountProfile? = nil) -> String? {
        guard let target = profile ?? snapshot.activeProfile,
              case .verified(_, let email, _, _, _, _) = verifications[target.name],
              let rawEmail = email?.trimmingCharacters(in: .whitespacesAndNewlines),
              !rawEmail.isEmpty else {
            return nil
        }
        if let atIndex = rawEmail.firstIndex(of: "@") {
            let prefix = String(rawEmail[..<atIndex]).trimmingCharacters(in: .whitespacesAndNewlines)
            return prefix.isEmpty ? nil : prefix
        }
        return rawEmail
    }

    public var configuredWorkingDirectoryURL: URL? {
        let trimmed = settings.defaultWorkingDirectoryPath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let expanded = (trimmed as NSString).expandingTildeInPath
        return URL(fileURLWithPath: expanded, isDirectory: true)
    }

    public var isWorkingDirectoryValid: Bool {
        guard let url = configuredWorkingDirectoryURL else { return true }
        let key = url.standardizedFileURL.path
        if let cached = cachedDirectoryValidityByPath[key] {
            return cached
        }
        scheduleDirectoryMetadataProbeIfNeeded(for: url)
        return true
    }

    public var launchConfigurationError: String? {
        if !isWorkingDirectoryValid {
            return "Working folder not found: \(displayWorkingDirectory)"
        }
        do {
            let config = try resolvedLaunchConfiguration(
                for: snapshot.activeProfile,
                prependRealClaudeDirForDefault: true,
                allowDiskIO: false
            )
            if let dir = config.workingDirectory {
                let key = dir.standardizedFileURL.path
                if let valid = cachedDirectoryValidityByPath[key] {
                    if !valid {
                        return "Working folder not found: \(shortenedPath(dir.path))"
                    }
                } else {
                    scheduleDirectoryMetadataProbeIfNeeded(for: dir)
                }
            }
            try TerminalLauncher.validateLaunchArguments(config)
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    public var currentLaunchConfiguration: ClaudeLaunchConfiguration {
        if let resolved = try? resolvedLaunchConfiguration(
            for: snapshot.activeProfile,
            prependRealClaudeDirForDefault: true,
            allowDiskIO: false
        ) {
            return resolved
        }
        let activeProfile = snapshot.activeProfile
        return ClaudeLaunchConfiguration(
            workingDirectory: configuredWorkingDirectoryURL,
            dangerouslySkipPermissions: settings.permissionMode == .bypassPermissions,
            continueLastSession: settings.sessionMode == .continueLast,
            additionalFlags: [],
            targetKind: activeProfile?.storageKind ?? .managed,
            realClaudeURL: snapshot.realClaudeURL,
            permissionMode: settings.permissionMode,
            modelFlag: resolvedModelFlag(),
            fallbackModelFlag: nil,
            effortLevel: settings.effortLevel,
            sessionMode: settings.sessionMode,
            forkSession: settings.forkSessionOnResume,
            remoteControlMode: settings.remoteControlMode,
            chromeMode: settings.chromeMode,
            connectIDE: settings.connectIDEOnLaunch,
            safeMode: settings.safeModeOnLaunch,
            bareMode: settings.bareModeOnLaunch,
            verbose: settings.verboseOnLaunch,
            useWorktree: settings.worktreeOnLaunch,
            prependRealClaudeDirToPathForDefault: true,
            autoCompactMode: settings.autoCompactMode,
            openInDesktop: settings.openInClaudeDesktop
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
            let config = try resolvedLaunchConfiguration(
                for: snapshot.activeProfile,
                prependRealClaudeDirForDefault: true,
                allowDiskIO: false
            )
            let commandLine = try TerminalLauncher.buildClaudeCommandLine(
                paths: currentPaths,
                isShimInPath: true,
                configuration: config
            )
            return formatCommandForPreview(
                commandLine,
                workingDirectory: config.workingDirectory,
                realClaudeURL: config.realClaudeURL
            )
        } catch {
            return "Invalid configuration: \(error.localizedDescription)"
        }
    }

    public var hasAnyFailedUpdateMarker: Bool {
        diagnosticsByProfile.values.contains(where: \.lastUpdateFailed)
    }

    public var profilesWithRemoteControlAtStartup: [AccountProfile] {
        snapshot.profiles.filter { diagnosticsByProfile[$0.name]?.remoteControlAtStartupEnabled == true }
    }

    public func resolvedModelFlag(for override: ProfileLaunchOverride? = nil) -> String? {
        resolvedModelFlag(for: override?.modelChoice ?? settings.modelChoice, customName: nil)
    }

    private func resolvedModelFlag(for choice: ClaudeModelChoice, customName: String?) -> String? {
        switch choice {
        case .defaultModel:
            return nil
        case .custom:
            let source = customName ?? settings.customModelName
            let trimmed = source.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        case .opus, .sonnet, .fable, .haiku:
            return choice.cliValue
        }
    }

    public func resolvedLaunchConfiguration(
        for profile: AccountProfile?,
        workingDirectoryOverride: URL? = nil,
        sessionModeOverride: ClaudeSessionMode? = nil,
        safeModeOverride: Bool? = nil,
        prependRealClaudeDirForDefault: Bool = true,
        resumeSessionIDOverride: String? = nil,
        presetOverride: LaunchPreset? = nil,
        openInDesktopOverride: Bool? = nil,
        allowDiskIO: Bool = true
    ) throws -> ClaudeLaunchConfiguration {
        let parsedFlags = try TerminalLauncher.parseAdditionalFlags(settings.additionalClaudeFlags)
        let profileOverride = profile.flatMap { settings.override(for: $0.name) }

        let resolvedWorkingDirectory: URL?
        if let workingDirectoryOverride {
            resolvedWorkingDirectory = workingDirectoryOverride
        } else if let overridePath = profileOverride?.workingDirectoryPath?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !overridePath.isEmpty {
            let expanded = (overridePath as NSString).expandingTildeInPath
            resolvedWorkingDirectory = URL(fileURLWithPath: expanded, isDirectory: true)
        } else {
            resolvedWorkingDirectory = configuredWorkingDirectoryURL
        }

        let targetKind: ProfileStorageKind = profile?.storageKind ?? .managed
        let resolvedRealClaudeURL: URL?
        if targetKind == .systemDefault {
            if let cachedReal = snapshot.realClaudeURL {
                resolvedRealClaudeURL = cachedReal
            } else if allowDiskIO {
                resolvedRealClaudeURL = service.checkHealth(
                    paths: currentPaths,
                    customManagerPath: settings.customManagerPath
                ).realClaudeURL
            } else {
                resolvedRealClaudeURL = nil
            }
        } else {
            resolvedRealClaudeURL = snapshot.realClaudeURL
        }

        let ruleLookupPath = resolvedWorkingDirectory?.path ?? FileManager.default.homeDirectoryForCurrentUser.path
        let workspaceRule = settings.workspaceRule(for: ruleLookupPath)
        let allPresets = settings.allPresets
        let workspaceRulePreset = workspaceRule?.preferredPresetID.flatMap { id in
            allPresets.first(where: { $0.id == id })
        }
        let profilePreset = profileOverride?.defaultPresetID.flatMap { id in
            allPresets.first(where: { $0.id == id })
        }

        let effectivePermissionMode = presetOverride?.permissionMode
            ?? profileOverride?.permissionMode
            ?? workspaceRulePreset?.permissionMode
            ?? profilePreset?.permissionMode
            ?? settings.permissionMode

        let effectiveModelFlag: String?
        if let presetOverride {
            effectiveModelFlag = resolvedModelFlag(
                for: presetOverride.modelChoice,
                customName: presetOverride.customModelName
            )
        } else if let overrideChoice = profileOverride?.modelChoice {
            effectiveModelFlag = resolvedModelFlag(for: overrideChoice, customName: nil)
        } else if let workspaceRulePreset {
            effectiveModelFlag = resolvedModelFlag(
                for: workspaceRulePreset.modelChoice,
                customName: workspaceRulePreset.customModelName
            )
        } else if let profilePreset {
            effectiveModelFlag = resolvedModelFlag(
                for: profilePreset.modelChoice,
                customName: profilePreset.customModelName
            )
        } else {
            effectiveModelFlag = resolvedModelFlag(
                for: settings.modelChoice,
                customName: settings.customModelName
            )
        }

        let effectiveEffortLevel = presetOverride?.effortLevel
            ?? profileOverride?.effortLevel
            ?? workspaceRulePreset?.effortLevel
            ?? profilePreset?.effortLevel
            ?? settings.effortLevel

        let effectiveRemoteControlMode = presetOverride?.remoteControlMode
            ?? profileOverride?.remoteControlMode
            ?? workspaceRulePreset?.remoteControlMode
            ?? profilePreset?.remoteControlMode
            ?? settings.remoteControlMode

        let effectiveSafeMode = safeModeOverride
            ?? presetOverride?.safeMode
            ?? workspaceRulePreset?.safeMode
            ?? profilePreset?.safeMode
            ?? settings.safeModeOnLaunch

        let effectiveBareMode = presetOverride?.bareMode
            ?? workspaceRulePreset?.bareMode
            ?? profilePreset?.bareMode
            ?? settings.bareModeOnLaunch

        let effectiveUseWorktree = presetOverride?.useWorktree
            ?? workspaceRulePreset?.useWorktree
            ?? profilePreset?.useWorktree
            ?? settings.worktreeOnLaunch

        let effectiveAutoCompact = presetOverride?.autoCompactMode
            ?? workspaceRulePreset?.autoCompactMode
            ?? profilePreset?.autoCompactMode
            ?? settings.autoCompactMode

        let effectiveOpenInDesktop = openInDesktopOverride
            ?? presetOverride?.openInDesktop
            ?? workspaceRulePreset?.openInDesktop
            ?? profilePreset?.openInDesktop
            ?? settings.openInClaudeDesktop

        let effectiveSessionMode: ClaudeSessionMode
        if resumeSessionIDOverride != nil {
            effectiveSessionMode = .resumePicker
        } else {
            effectiveSessionMode = sessionModeOverride
                ?? presetOverride?.sessionMode
                ?? (workspaceRule?.autoContinue == true ? .continueLast : nil)
                ?? workspaceRulePreset?.sessionMode
                ?? profilePreset?.sessionMode
                ?? settings.sessionMode
        }

        let trimmedFallback = settings.fallbackModelName.trimmingCharacters(in: .whitespacesAndNewlines)
        let fallbackFlag = trimmedFallback.isEmpty ? nil : trimmedFallback

        let resolvedName = resolvedSessionName(
            workingDirectory: resolvedWorkingDirectory,
            profile: profile,
            allowDiskIO: allowDiskIO
        )
        let trimmedPrompt = settings.appendSystemPrompt.trimmingCharacters(in: CharacterSet(charactersIn: " "))
        let resolvedPrompt = trimmedPrompt.isEmpty ? nil : trimmedPrompt
        let trimmedAgent = settings.customAgentName.trimmingCharacters(in: CharacterSet(charactersIn: " "))
        let resolvedAgent = trimmedAgent.isEmpty ? nil : trimmedAgent
        let additionalDirs = workspaceRule?.additionalDirectories ?? []

        return ClaudeLaunchConfiguration(
            workingDirectory: resolvedWorkingDirectory,
            dangerouslySkipPermissions: effectivePermissionMode == .bypassPermissions,
            continueLastSession: effectiveSessionMode == .continueLast,
            additionalFlags: parsedFlags,
            targetKind: targetKind,
            realClaudeURL: resolvedRealClaudeURL,
            permissionMode: effectivePermissionMode,
            modelFlag: effectiveModelFlag,
            fallbackModelFlag: fallbackFlag,
            effortLevel: effectiveEffortLevel,
            sessionMode: effectiveSessionMode,
            forkSession: settings.forkSessionOnResume,
            remoteControlMode: effectiveRemoteControlMode,
            chromeMode: settings.chromeMode,
            connectIDE: settings.connectIDEOnLaunch,
            safeMode: effectiveSafeMode,
            bareMode: effectiveBareMode,
            verbose: settings.verboseOnLaunch,
            useWorktree: effectiveUseWorktree,
            prependRealClaudeDirToPathForDefault: prependRealClaudeDirForDefault,
            resumeSessionID: resumeSessionIDOverride,
            autoCompactMode: effectiveAutoCompact,
            sessionName: resolvedName,
            appendSystemPrompt: resolvedPrompt,
            agentName: resolvedAgent,
            additionalDirectories: additionalDirs,
            openInDesktop: effectiveOpenInDesktop
        )
    }

    private func resolvedSessionName(
        workingDirectory: URL?,
        profile: AccountProfile?,
        allowDiskIO: Bool = true
    ) -> String? {
        switch settings.sessionNamingMode {
        case .none:
            return nil
        case .custom:
            let trimmed = settings.customSessionName.trimmingCharacters(in: CharacterSet(charactersIn: " "))
            return trimmed.isEmpty ? nil : trimmed
        case .repoAndBranch:
            let homePath = FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL.path
            let repoName: String
            if let dirURL = workingDirectory {
                let stdPath = dirURL.standardizedFileURL.path
                if stdPath == homePath {
                    repoName = "Home"
                } else {
                    let leaf = dirURL.lastPathComponent
                    repoName = leaf.isEmpty ? shortenedPath(stdPath) : leaf
                }
            } else {
                repoName = "Home"
            }

            let branch = workingDirectory.flatMap { dirURL -> String? in
                let key = dirURL.standardizedFileURL.path
                if let cachedEntry = cachedGitBranchByPath[key] {
                    return cachedEntry ?? resolveUsageBranchName(for: dirURL, profile: profile, allowDiskIO: allowDiskIO)
                }
                if allowDiskIO {
                    let resolved = Self.resolveGitBranchNameSync(in: dirURL)
                    cachedGitBranchByPath[key] = resolved
                    return resolved ?? resolveUsageBranchName(for: dirURL, profile: profile, allowDiskIO: true)
                }
                scheduleDirectoryMetadataProbeIfNeeded(for: dirURL)
                return resolveUsageBranchName(for: dirURL, profile: profile, allowDiskIO: false)
            }
            if let branch, !branch.isEmpty {
                return "\(repoName) (\(branch))"
            }
            return repoName
        }
    }

    private nonisolated static func resolveGitBranchNameSync(in directoryURL: URL) -> String? {
        let fileManager = FileManager.default
        var current = directoryURL.standardizedFileURL
        for _ in 0..<8 {
            let headURL = current.appendingPathComponent(".git/HEAD", isDirectory: false)
            var isDir: ObjCBool = false
            if fileManager.fileExists(atPath: headURL.path, isDirectory: &isDir),
               !isDir.boolValue,
               let content = try? String(contentsOf: headURL, encoding: .utf8) {
                let line = content
                    .components(separatedBy: .newlines)
                    .first?
                    .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                let refPrefix = "ref: refs/heads/"
                if line.hasPrefix(refPrefix) {
                    let branch = String(line.dropFirst(refPrefix.count))
                        .trimmingCharacters(in: CharacterSet(charactersIn: " "))
                    if !branch.isEmpty,
                       branch.rangeOfCharacter(from: .newlines) == nil,
                       branch.rangeOfCharacter(from: .controlCharacters) == nil {
                        return branch
                    }
                }
                return nil
            }
            let parent = current.deletingLastPathComponent()
            if parent.path == current.path {
                break
            }
            current = parent
        }
        return nil
    }

    private func scheduleDirectoryMetadataProbeIfNeeded(for directoryURL: URL) {
        let stdURL = directoryURL.standardizedFileURL
        let key = stdURL.path
        guard !inFlightDirectoryProbes.contains(key) else { return }
        inFlightDirectoryProbes.insert(key)

        Task.detached(priority: .utility) { [weak self] in
            var isDirectory: ObjCBool = false
            let valid = FileManager.default.fileExists(atPath: key, isDirectory: &isDirectory) && isDirectory.boolValue
            let branch = valid ? Self.resolveGitBranchNameSync(in: stdURL) : nil
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.inFlightDirectoryProbes.remove(key)
                self.cachedDirectoryValidityByPath[key] = valid
                self.cachedGitBranchByPath[key] = branch
            }
        }
    }

    public func refreshWorkingDirectoryMetadataAsync() {
        var urlsToProbe: [URL] = []
        if let dir = configuredWorkingDirectoryURL {
            urlsToProbe.append(dir)
        }
        if let active = snapshot.activeProfile,
           let overridePath = settings.override(for: active.name)?.workingDirectoryPath?.trimmingCharacters(in: .whitespacesAndNewlines),
           !overridePath.isEmpty {
            let expanded = (overridePath as NSString).expandingTildeInPath
            urlsToProbe.append(URL(fileURLWithPath: expanded, isDirectory: true))
        }
        for url in urlsToProbe {
            let stdURL = url.standardizedFileURL
            let key = stdURL.path
            inFlightDirectoryProbes.insert(key)
            Task.detached(priority: .utility) { [weak self] in
                var isDirectory: ObjCBool = false
                let valid = FileManager.default.fileExists(atPath: key, isDirectory: &isDirectory) && isDirectory.boolValue
                let branch = valid ? Self.resolveGitBranchNameSync(in: stdURL) : nil
                await MainActor.run { [weak self] in
                    guard let self else { return }
                    self.inFlightDirectoryProbes.remove(key)
                    self.cachedDirectoryValidityByPath[key] = valid
                    self.cachedGitBranchByPath[key] = branch
                }
            }
        }
    }

    private func resolveUsageBranchName(
        for directoryURL: URL,
        profile: AccountProfile?,
        allowDiskIO: Bool = true
    ) -> String? {
        let targetPath = allowDiskIO
            ? directoryURL.resolvingSymlinksInPath().standardizedFileURL.path
            : directoryURL.standardizedFileURL.path
        let candidateSessions: [RecentClaudeSession]
        if let profile, let profileSessions = usageByProfile[profile.name]?.recentSessions {
            candidateSessions = profileSessions
        } else {
            candidateSessions = allRecentSessions.map(\.session)
        }
        for session in candidateSessions {
            let sessionURL = URL(fileURLWithPath: session.workingDirectoryPath, isDirectory: true)
            let sessionPath = allowDiskIO
                ? sessionURL.resolvingSymlinksInPath().standardizedFileURL.path
                : sessionURL.standardizedFileURL.path
            if sessionPath == targetPath,
               let branch = session.gitBranch?.trimmingCharacters(in: .whitespacesAndNewlines),
               !branch.isEmpty,
               branch.rangeOfCharacter(from: .newlines) == nil,
               branch.rangeOfCharacter(from: .controlCharacters) == nil {
                return branch
            }
        }
        return nil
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
    @ObservationIgnored
    private var inFlightDirectoryProbes: Set<String> = []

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
        let profilesSnapshot = snapshot.profiles
        diagnosticsByProfile = await Self.inspectProfileDiagnosticsDetached(for: profilesSnapshot)
        await refreshMetadata(for: snapshot.profiles, forceVerify: true)
    }

    public func switchToProfile(_ name: String, showHUD: Bool = true) async {
        do {
            try await performSwitch(to: name, showHUD: showHUD)
        } catch {
            bannerError = error.localizedDescription
        }
    }

    public func switchToNextAvailableProfile(
        markCurrentCooldownDuration: String? = nil,
        reason: String? = nil,
        showHUD: Bool = true
    ) async {
        let now = Date()
        let activeProfile = snapshot.activeProfile
        let excluded: Set<String> = activeProfile.map { [$0.name] } ?? []
        guard let target = bestAvailableProfile(excluding: excluded, now: now) else {
            bannerNotice = "No other available accounts right now (others are in cooldown, disabled, or logged out)."
            bannerNoticeIsSuccess = false
            return
        }

        if let activeProfile,
           !activeProfile.isSystemDefault,
           !target.isSystemDefault {
            let activeState = availabilityState(for: activeProfile, now: now)
            if markCurrentCooldownDuration != nil || activeState.isCooldown {
                bannerError = nil
                bannerNotice = nil
                bannerNoticeIsSuccess = false
                isSwitchingProfile = target.name
                defer { isSwitchingProfile = nil }

                do {
                    try pathSetupService.setDefaultModeBypass(false, paths: currentPaths)
                    _ = try await service.failover(
                        from: activeProfile.name,
                        to: target.name,
                        duration: markCurrentCooldownDuration,
                        kind: "manual",
                        reason: reason,
                        paths: currentPaths,
                        customManagerPath: settings.customManagerPath,
                        preserveAuthEnvironment: settings.preserveAuthEnvironment
                    )
                    lastSwitchedProfile = target.name
                    NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now)
                    await performRefresh(verifyStaleMetadata: false)
                    isSwitchingProfile = nil
                    if showHUD {
                        let hudLabel = displayTitle(for: snapshot.profiles.first(where: { $0.name == target.name }) ?? target)
                        SwitchHUDController.shared.show(
                            message: "Switched Claude Code → \(hudLabel)",
                            screen: activeScreenProvider?()
                        )
                        dispatchSwitchNotificationDetached(profileName: hudLabel)
                    }
                    return
                } catch {
                    // Gracefully fall back to standard `use` when running against an older CLI binary without `failover`.
                    isSwitchingProfile = nil
                }
            }
        }

        await switchToProfile(target.name, showHUD: showHUD)
    }

    public func markProfileCooldown(
        _ profile: AccountProfile,
        duration: String,
        kind: String = "manual",
        reason: String? = nil
    ) async {
        guard !profile.isSystemDefault else {
            bannerError = "Cooldowns can only be managed on isolated claude-account profiles."
            return
        }
        bannerError = nil
        bannerNotice = nil
        bannerNoticeIsSuccess = false
        do {
            try await service.setCooldown(
                profile: profile.name,
                duration: duration,
                kind: kind,
                reason: reason,
                paths: currentPaths,
                customManagerPath: settings.customManagerPath,
                preserveAuthEnvironment: settings.preserveAuthEnvironment
            )
            await performRefresh(verifyStaleMetadata: false)
            bannerNotice = "Marked '\(displayTitle(for: profile))' in cooldown for \(duration)."
            bannerNoticeIsSuccess = true
            onPopoverLayoutChanged?()
        } catch {
            bannerError = error.localizedDescription
        }
    }

    public func clearProfileCooldown(_ profile: AccountProfile) async {
        guard !profile.isSystemDefault else { return }
        bannerError = nil
        bannerNotice = nil
        bannerNoticeIsSuccess = false
        do {
            try await service.clearCooldown(
                profile: profile.name,
                paths: currentPaths,
                customManagerPath: settings.customManagerPath,
                preserveAuthEnvironment: settings.preserveAuthEnvironment
            )
            await performRefresh(verifyStaleMetadata: false)
            bannerNotice = "Cleared cooldown for '\(displayTitle(for: profile))'."
            bannerNoticeIsSuccess = true
            onPopoverLayoutChanged?()
        } catch {
            bannerError = error.localizedDescription
        }
    }

    public func cycleToNextProfile() {
        let profiles = orderedProfiles
        guard !profiles.isEmpty else { return }

        let now = Date()
        let currentIndex = profiles.firstIndex(where: \.isActive)
        if let start = currentIndex {
            for step in 1..<profiles.count {
                let candidate = profiles[(start + step) % profiles.count]
                if availabilityState(for: candidate, now: now).isSelectableForAutoSwitch {
                    Task { @MainActor [weak self] in
                        await self?.switchToProfile(candidate.name, showHUD: true)
                    }
                    return
                }
            }
        } else if let best = bestAvailableProfile(now: now) {
            Task { @MainActor [weak self] in
                await self?.switchToProfile(best.name, showHUD: true)
            }
            return
        }

        let nextIndex: Int
        if let currentIndex {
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
        workingDirectoryOverride: URL? = nil,
        sessionModeOverride: ClaudeSessionMode? = nil,
        safeModeOverride: Bool? = nil
    ) async {
        await performSwitchAndOpenTerminal(
            name: profile.name,
            workingDirectoryOverride: workingDirectoryOverride,
            sessionModeOverride: sessionModeOverride,
            safeModeOverride: safeModeOverride
        )
    }

    public func switchAndOpenTerminal(
        _ name: String,
        workingDirectoryOverride: URL? = nil
    ) async {
        await performSwitchAndOpenTerminal(
            name: name,
            workingDirectoryOverride: workingDirectoryOverride,
            sessionModeOverride: nil,
            safeModeOverride: nil
        )
    }

    public func resumeRecentSession(_ session: RecentClaudeSession, for profile: AccountProfile) async {
        let trimmedPath = session.workingDirectoryPath.trimmingCharacters(in: .whitespacesAndNewlines)
        let dirURL: URL?
        if trimmedPath.isEmpty {
            dirURL = nil
        } else {
            let expanded = (trimmedPath as NSString).expandingTildeInPath
            dirURL = URL(fileURLWithPath: expanded, isDirectory: true)
        }
        await performSwitchAndOpenTerminal(
            name: profile.name,
            workingDirectoryOverride: dirURL,
            sessionModeOverride: .resumePicker,
            safeModeOverride: nil,
            resumeSessionIDOverride: session.sessionId
        )
    }

    public func launchWorkspace(path: String, fallbackProfile: AccountProfile? = nil) async {
        let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            bannerError = "Workspace path cannot be empty."
            return
        }
        let expanded = (trimmed as NSString).expandingTildeInPath
        let directoryURL = URL(fileURLWithPath: expanded, isDirectory: true)
        let rule = settings.workspaceRule(for: expanded)

        let targetProfile: AccountProfile?
        if let preferredName = rule?.preferredProfileName?.trimmingCharacters(in: .whitespacesAndNewlines),
           !preferredName.isEmpty,
           let matched = snapshot.profiles.first(where: { $0.name == preferredName }) {
            targetProfile = matched
        } else {
            targetProfile = fallbackProfile ?? snapshot.activeProfile ?? orderedProfiles.first
        }

        guard let profile = targetProfile else {
            bannerError = "No Claude account profile is available to launch."
            return
        }

        await performSwitchAndOpenTerminal(
            name: profile.name,
            workingDirectoryOverride: directoryURL,
            sessionModeOverride: nil,
            safeModeOverride: nil
        )
    }

    public func switchAndOpenWithPreset(_ profile: AccountProfile, preset: LaunchPreset) async {
        await performSwitchAndOpenTerminal(
            name: profile.name,
            workingDirectoryOverride: nil,
            sessionModeOverride: nil,
            safeModeOverride: nil,
            presetOverride: preset
        )
    }

    public func switchAndOpenInDesktop(_ profile: AccountProfile) async {
        await performSwitchAndOpenTerminal(
            name: profile.name,
            workingDirectoryOverride: nil,
            sessionModeOverride: nil,
            safeModeOverride: nil,
            openInDesktopOverride: true
        )
    }

    public func moveProfile(_ profile: AccountProfile, direction: Int) {
        let allNames = orderedProfiles.map(\.name)
        settings.moveProfileInOrder(named: profile.name, direction: direction, allProfileNames: allNames)
        onPopoverLayoutChanged?()
    }

    public func exportConfigurationWithSavePanel() {
        onRequestClosePopover?()
        NSApp.activate(ignoringOtherApps: true)

        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "ClaudeAccountBar-Settings.json"
        panel.canCreateDirectories = true
        panel.prompt = "Export Settings"
        panel.message = "Export non-sensitive preferences, presets, profile aliases, and workspace rules."

        let response = panel.runModal()
        if response == .OK, let url = panel.url {
            do {
                let data = try settings.exportPortableConfigurationData()
                try data.write(to: url, options: .atomic)
                bannerError = nil
                bannerNotice = "Exported configuration to \(url.lastPathComponent)."
                bannerNoticeIsSuccess = true
            } catch {
                bannerError = "Could not export configuration: \(error.localizedDescription)"
            }
        }
    }

    public func importConfigurationWithOpenPanel() {
        onRequestClosePopover?()
        NSApp.activate(ignoringOtherApps: true)

        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = false
        panel.prompt = "Import Settings"
        panel.message = "Import a ClaudeAccountBar configuration JSON file."

        let response = panel.runModal()
        if response == .OK, let url = panel.url {
            do {
                let data = try Data(contentsOf: url)
                try settings.importPortableConfigurationData(data)
                hotKeyManager.setEnabled(settings.globalHotKeysEnabled)
                restartWatcherIfNeeded()
                bannerError = nil
                bannerNotice = "Imported configuration from \(url.lastPathComponent)."
                bannerNoticeIsSuccess = true
                Task { @MainActor [weak self] in
                    await self?.refresh()
                }
            } catch {
                bannerError = "Could not import configuration: \(error.localizedDescription)"
            }
        }
    }

    private func performSwitchAndOpenTerminal(
        name: String,
        workingDirectoryOverride: URL?,
        sessionModeOverride: ClaudeSessionMode?,
        safeModeOverride: Bool?,
        resumeSessionIDOverride: String? = nil,
        presetOverride: LaunchPreset? = nil,
        openInDesktopOverride: Bool? = nil
    ) async {
        bannerError = nil
        bannerNotice = nil
        bannerNoticeIsSuccess = false

        do {
            let existingProfile = snapshot.profiles.first(where: { $0.name == name })
            let provisionalProfile = existingProfile ?? AccountProfile(
                name: name,
                configDir: currentPaths.profilesDirURL.appendingPathComponent(name, isDirectory: true),
                createdAt: nil,
                isActive: false,
                index: 1,
                storageKind: name == AccountProfile.systemDefaultName ? .systemDefault : .managed
            )

            _ = try resolvedLaunchConfiguration(
                for: provisionalProfile,
                workingDirectoryOverride: workingDirectoryOverride,
                sessionModeOverride: sessionModeOverride,
                safeModeOverride: safeModeOverride,
                prependRealClaudeDirForDefault: true,
                resumeSessionIDOverride: resumeSessionIDOverride,
                presetOverride: presetOverride,
                openInDesktopOverride: openInDesktopOverride
            )

            let alreadyActive = snapshot.activeProfileName == name
                && (existingProfile?.isActive ?? false)
            if !alreadyActive {
                try await performSwitch(to: name, showHUD: true)
            }

            let targetProfile = snapshot.profiles.first(where: { $0.name == name }) ?? provisionalProfile
            let configuration = try resolvedLaunchConfiguration(
                for: targetProfile,
                workingDirectoryOverride: workingDirectoryOverride,
                sessionModeOverride: sessionModeOverride,
                safeModeOverride: safeModeOverride,
                prependRealClaudeDirForDefault: true,
                resumeSessionIDOverride: resumeSessionIDOverride,
                presetOverride: presetOverride,
                openInDesktopOverride: openInDesktopOverride
            )

            try await terminalLauncher.launchClaudeSession(
                terminal: settings.preferredTerminal,
                paths: currentPaths,
                isShimInPath: snapshot.health.isShimAheadInPath,
                configuration: configuration
            )

            let displayLabel = displayTitle(for: targetProfile)
            if let targetDirectory = configuration.workingDirectory {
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
        refreshWorkingDirectoryMetadataAsync()
    }

    public func clearWorkingDirectory() {
        settings.clearWorkingDirectory()
        refreshWorkingDirectoryMetadataAsync()
    }

    public func removeRecentWorkingDirectory(_ path: String) {
        settings.removeRecentWorkingDirectory(path)
    }

    public func clearRecentWorkingDirectories() {
        settings.clearRecentWorkingDirectories()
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

    public func openSettings(section: SettingsSidebarSection? = nil) {
        if let section {
            selectedSettingsSection = section
        }
        onRequestClosePopover?()
        if let onRequestOpenSettingsSection {
            onRequestOpenSettingsSection(section)
        } else {
            onRequestOpenSettings?()
        }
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
            diagnosticsByProfile.removeValue(forKey: name)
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
            diagnosticsByProfile = ClaudeAccountService.inspectProfileDiagnostics(for: snapshot.profiles)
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
            diagnosticsByProfile = ClaudeAccountService.inspectProfileDiagnostics(for: snapshot.profiles)
            syncStatusMessage = "Removed \(removedTotal) managed symlink(s). Local files were preserved."
        } catch {
            syncStatusMessage = "Cleanup failed: \(error.localizedDescription)"
        }
    }

    public func copyLaunchCommandPreview() {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(launchCommandPreview, forType: .string)
        bannerNotice = "Copied launch command to Clipboard."
        bannerNoticeIsSuccess = true
    }

    public func runClaudeUpdateInTerminal() async {
        await runMaintenanceActionInTerminal(.update)
    }

    public func runClaudeDoctorInTerminal() async {
        await runMaintenanceActionInTerminal(.doctor)
    }

    private func runMaintenanceActionInTerminal(_ action: ClaudeMaintenanceAction) async {
        bannerError = nil
        bannerNotice = nil
        bannerNoticeIsSuccess = false

        let resolvedRealClaudeURL = snapshot.realClaudeURL
            ?? service.checkHealth(
                paths: currentPaths,
                customManagerPath: settings.customManagerPath
            ).realClaudeURL

        do {
            try await terminalLauncher.launchMaintenanceAction(
                action,
                terminal: settings.preferredTerminal,
                realClaudeURL: resolvedRealClaudeURL
            )
            let verb = action == .update ? "update Claude Code" : "run claude doctor"
            bannerNotice = "Opened \(settings.preferredTerminal.displayName) to \(verb)."
            bannerNoticeIsSuccess = true
            onRequestClosePopover?()
        } catch {
            bannerError = error.localizedDescription
        }
    }

    public func clearStaleAutoUpdateWarnings() {
        bannerError = nil
        bannerNotice = nil
        bannerNoticeIsSuccess = false

        do {
            let removedCount = try ClaudeAccountService.clearFailedUpdateMarkers(for: snapshot.profiles)
            diagnosticsByProfile = ClaudeAccountService.inspectProfileDiagnostics(for: snapshot.profiles)
            if removedCount > 0 {
                bannerNotice = "Cleared \(removedCount) stale auto-update alert(s)."
                bannerNoticeIsSuccess = true
            } else {
                bannerNotice = "No failed auto-update markers found."
                bannerNoticeIsSuccess = false
            }
            onPopoverLayoutChanged?()
        } catch {
            bannerError = error.localizedDescription
        }
    }

    public func suppressRemoteControlStartup() {
        bannerError = nil
        settings.remoteControlMode = .forceOff
        bannerNotice = "Remote Control (/rc) suppressed at launch via --settings '{\"remoteControlAtStartup\":false}'."
        bannerNoticeIsSuccess = true
        onPopoverLayoutChanged?()
    }

    public func unlinkSettingsJSONToLocalCopy(for profile: AccountProfile) {
        bannerError = nil
        bannerNotice = nil
        bannerNoticeIsSuccess = false

        do {
            let converted = try configSyncService.materializeIndependentCopy(
                item: .settingsJSON,
                inProfileDir: profile.configDir
            )
            diagnosticsByProfile = ClaudeAccountService.inspectProfileDiagnostics(for: snapshot.profiles)
            if converted {
                let message = "Converted settings.json for '\(profile.displayTitle)' to an independent copy."
                syncStatusMessage = message
                bannerNotice = message
                bannerNoticeIsSuccess = true
            } else {
                let message = "settings.json for '\(profile.displayTitle)' is not a managed symlink."
                syncStatusMessage = message
                bannerNotice = message
                bannerNoticeIsSuccess = false
            }
            onPopoverLayoutChanged?()
        } catch {
            syncStatusMessage = "Conversion failed: \(error.localizedDescription)"
            bannerError = error.localizedDescription
        }
    }

    public func linkState(for item: ConfigSyncItem, profile: AccountProfile) -> ConfigItemLinkState {
        configSyncService.itemLinkState(item: item, inProfileDir: profile.configDir)
    }

    public func applyPreset(_ preset: LaunchPreset) {
        settings.applyPreset(preset)
        bannerNotice = "Applied preset '\(preset.name)'."
        bannerNoticeIsSuccess = true
        onPopoverLayoutChanged?()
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

            diagnosticsByProfile = await Self.inspectProfileDiagnosticsDetached(for: loaded.profiles)
            refreshWorkingDirectoryMetadataAsync()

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

    private nonisolated static func inspectProfileDiagnosticsDetached(
        for profiles: [AccountProfile]
    ) async -> [String: ProfileDiagnostics] {
        await Task.detached(priority: .utility) {
            ClaudeAccountService.inspectProfileDiagnostics(for: profiles)
        }.value
    }

    internal func handleHotKey(_ action: HotKeyAction) {
        let profiles = orderedProfiles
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
            let hudLabel: String = {
                if let switchedProfile = snapshot.profiles.first(where: { $0.name == name }) {
                    return displayTitle(for: switchedProfile)
                }
                return name == AccountProfile.systemDefaultName ? "Default (~/.claude)" : name
            }()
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

    private func formatCommandForPreview(
        _ commandLine: String,
        workingDirectory: URL?,
        realClaudeURL: URL?
    ) -> String {
        var display = commandLine
        let shimQuoted = "'" + currentPaths.shimURL.path.replacingOccurrences(of: "'", with: "'\\''") + "'"
        display = display.replacingOccurrences(of: shimQuoted, with: "claude")
        display = display.replacingOccurrences(of: currentPaths.shimURL.path, with: "claude")

        if let effectiveRealClaudeURL = realClaudeURL ?? snapshot.realClaudeURL {
            let realQuoted = "'" + effectiveRealClaudeURL.path.replacingOccurrences(of: "'", with: "'\\''") + "'"
            display = display.replacingOccurrences(of: realQuoted, with: "claude")
        }

        let homePath = FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL.path
        if let dirURL = workingDirectory {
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
        }

        // Preserve `--settings '{"remoteControlAtStartup":false}'` intact while shortening home paths.
        if homePath.count > 1 {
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
