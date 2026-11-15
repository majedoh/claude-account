import Foundation
import Observation

public enum MenuBarStyleMode: String, CaseIterable, Codable, Sendable, Identifiable {
    case window
    case menu

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .window:
            return "Popover Window"
        case .menu:
            return "Classic Menu"
        }
    }
}

public enum MenuBarBadgeMode: String, CaseIterable, Codable, Sendable, Identifiable {
    case profileName
    case numberOnly
    case iconOnly

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .profileName:
            return "Profile Name"
        case .numberOnly:
            return "Number Only"
        case .iconOnly:
            return "Icon Only"
        }
    }
}

public enum PreferredTerminal: String, CaseIterable, Codable, Sendable, Identifiable {
    case terminalApp = "Terminal"
    case iterm2 = "iTerm2"
    case ghostty = "Ghostty"
    case warp = "Warp"

    public var id: String { rawValue }

    public var displayName: String { rawValue }

    public var bundleIdentifiers: [String] {
        switch self {
        case .terminalApp:
            return ["com.apple.Terminal"]
        case .iterm2:
            return ["com.googlecode.iterm2"]
        case .ghostty:
            return ["com.mitchellh.ghostty"]
        case .warp:
            return ["dev.warp.Warp-Stable", "dev.warp.Warp"]
        }
    }
}

@MainActor
@Observable
public final class AppSettings {
    private enum Keys {
        static let menuBarStyleMode = "ClaudeAccountBar.menuBarStyleMode"
        static let badgeMode = "ClaudeAccountBar.badgeMode"
        static let preferredTerminal = "ClaudeAccountBar.preferredTerminal"
        static let customManagerPath = "ClaudeAccountBar.customManagerPath"
        static let customAccountHomePath = "ClaudeAccountBar.customAccountHomePath"
        static let preserveAuthEnvironment = "ClaudeAccountBar.preserveAuthEnvironment"
        static let globalHotKeysEnabled = "ClaudeAccountBar.globalHotKeysEnabled"
        static let showSwitchNotifications = "ClaudeAccountBar.showSwitchNotifications"
        static let syncGlobalConfigEnabled = "ClaudeAccountBar.syncGlobalConfigEnabled"
        static let syncClaudeMD = "ClaudeAccountBar.syncClaudeMD"
        static let syncSettingsJSON = "ClaudeAccountBar.syncSettingsJSON"
        static let syncCommandsDir = "ClaudeAccountBar.syncCommandsDir"
        static let syncAgentsDir = "ClaudeAccountBar.syncAgentsDir"
        static let syncSkillsDir = "ClaudeAccountBar.syncSkillsDir"
        static let dangerouslySkipPermissions = "ClaudeAccountBar.dangerouslySkipPermissions"
        static let continueSessionOnLaunch = "ClaudeAccountBar.continueSessionOnLaunch"
        static let additionalClaudeFlags = "ClaudeAccountBar.additionalClaudeFlags"
        static let defaultWorkingDirectoryPath = "ClaudeAccountBar.defaultWorkingDirectoryPath"
        static let recentWorkingDirectoryPaths = "ClaudeAccountBar.recentWorkingDirectoryPaths"
        static let includeDefaultClaudeProfile = "ClaudeAccountBar.includeDefaultClaudeProfile"
        static let cachedProfileIdentities = "ClaudeAccountBar.cachedProfileIdentities"
    }

    private static let maxRecentWorkingDirectories = 8

    @ObservationIgnored
    private let defaults: UserDefaults

    @ObservationIgnored
    private let loginItemService: LoginItemService

    public var menuBarStyleMode: MenuBarStyleMode {
        didSet {
            defaults.set(menuBarStyleMode.rawValue, forKey: Keys.menuBarStyleMode)
        }
    }

    public var badgeMode: MenuBarBadgeMode {
        didSet {
            defaults.set(badgeMode.rawValue, forKey: Keys.badgeMode)
        }
    }

    public var preferredTerminal: PreferredTerminal {
        didSet {
            defaults.set(preferredTerminal.rawValue, forKey: Keys.preferredTerminal)
        }
    }

    public var customManagerPath: String {
        didSet {
            defaults.set(customManagerPath, forKey: Keys.customManagerPath)
        }
    }

    public var customAccountHomePath: String {
        didSet {
            defaults.set(customAccountHomePath, forKey: Keys.customAccountHomePath)
        }
    }

    public var preserveAuthEnvironment: Bool {
        didSet {
            defaults.set(preserveAuthEnvironment, forKey: Keys.preserveAuthEnvironment)
        }
    }

    public var globalHotKeysEnabled: Bool {
        didSet {
            defaults.set(globalHotKeysEnabled, forKey: Keys.globalHotKeysEnabled)
        }
    }

    public var showSwitchNotifications: Bool {
        didSet {
            defaults.set(showSwitchNotifications, forKey: Keys.showSwitchNotifications)
        }
    }

    public var syncGlobalConfigEnabled: Bool {
        didSet {
            defaults.set(syncGlobalConfigEnabled, forKey: Keys.syncGlobalConfigEnabled)
        }
    }

    public var syncClaudeMD: Bool {
        didSet {
            defaults.set(syncClaudeMD, forKey: Keys.syncClaudeMD)
        }
    }

    public var syncSettingsJSON: Bool {
        didSet {
            defaults.set(syncSettingsJSON, forKey: Keys.syncSettingsJSON)
        }
    }

    public var syncCommandsDir: Bool {
        didSet {
            defaults.set(syncCommandsDir, forKey: Keys.syncCommandsDir)
        }
    }

    public var syncAgentsDir: Bool {
        didSet {
            defaults.set(syncAgentsDir, forKey: Keys.syncAgentsDir)
        }
    }

    public var syncSkillsDir: Bool {
        didSet {
            defaults.set(syncSkillsDir, forKey: Keys.syncSkillsDir)
        }
    }

    public var dangerouslySkipPermissions: Bool {
        didSet {
            defaults.set(dangerouslySkipPermissions, forKey: Keys.dangerouslySkipPermissions)
        }
    }

    public var continueSessionOnLaunch: Bool {
        didSet {
            defaults.set(continueSessionOnLaunch, forKey: Keys.continueSessionOnLaunch)
        }
    }

    public var additionalClaudeFlags: String {
        didSet {
            defaults.set(additionalClaudeFlags, forKey: Keys.additionalClaudeFlags)
        }
    }

    public var defaultWorkingDirectoryPath: String {
        didSet {
            defaults.set(defaultWorkingDirectoryPath, forKey: Keys.defaultWorkingDirectoryPath)
        }
    }

    public var recentWorkingDirectoryPaths: [String] {
        didSet {
            defaults.set(recentWorkingDirectoryPaths, forKey: Keys.recentWorkingDirectoryPaths)
        }
    }

    public var includeDefaultClaudeProfile: Bool {
        didSet {
            defaults.set(includeDefaultClaudeProfile, forKey: Keys.includeDefaultClaudeProfile)
        }
    }

    public private(set) var launchAtLogin: Bool = false
    public private(set) var launchAtLoginError: String?
    public private(set) var loginItemMode: LoginItemRegistrationMode = .disabled

    public init(
        defaults: UserDefaults = .standard,
        loginItemService: LoginItemService = LoginItemService()
    ) {
        self.defaults = defaults
        self.loginItemService = loginItemService

        if let rawStyle = defaults.string(forKey: Keys.menuBarStyleMode),
           let style = MenuBarStyleMode(rawValue: rawStyle) {
            self.menuBarStyleMode = style
        } else {
            self.menuBarStyleMode = .window
        }

        if let rawBadge = defaults.string(forKey: Keys.badgeMode),
           let badge = MenuBarBadgeMode(rawValue: rawBadge) {
            self.badgeMode = badge
        } else {
            self.badgeMode = .profileName
        }

        if let rawTerminal = defaults.string(forKey: Keys.preferredTerminal),
           let terminal = PreferredTerminal(rawValue: rawTerminal) {
            self.preferredTerminal = terminal
        } else {
            self.preferredTerminal = .terminalApp
        }

        self.customManagerPath = defaults.string(forKey: Keys.customManagerPath) ?? ""
        self.customAccountHomePath = defaults.string(forKey: Keys.customAccountHomePath) ?? ""
        self.preserveAuthEnvironment = Self.bool(in: defaults, key: Keys.preserveAuthEnvironment, defaultValue: false)
        self.globalHotKeysEnabled = Self.bool(in: defaults, key: Keys.globalHotKeysEnabled, defaultValue: true)
        self.showSwitchNotifications = Self.bool(in: defaults, key: Keys.showSwitchNotifications, defaultValue: true)
        self.syncGlobalConfigEnabled = Self.bool(in: defaults, key: Keys.syncGlobalConfigEnabled, defaultValue: false)
        self.syncClaudeMD = Self.bool(in: defaults, key: Keys.syncClaudeMD, defaultValue: true)
        self.syncSettingsJSON = Self.bool(in: defaults, key: Keys.syncSettingsJSON, defaultValue: true)
        self.syncCommandsDir = Self.bool(in: defaults, key: Keys.syncCommandsDir, defaultValue: true)
        self.syncAgentsDir = Self.bool(in: defaults, key: Keys.syncAgentsDir, defaultValue: true)
        self.syncSkillsDir = Self.bool(in: defaults, key: Keys.syncSkillsDir, defaultValue: true)
        self.dangerouslySkipPermissions = Self.bool(in: defaults, key: Keys.dangerouslySkipPermissions, defaultValue: true)
        self.continueSessionOnLaunch = Self.bool(in: defaults, key: Keys.continueSessionOnLaunch, defaultValue: false)
        self.additionalClaudeFlags = defaults.string(forKey: Keys.additionalClaudeFlags) ?? ""
        self.defaultWorkingDirectoryPath = defaults.string(forKey: Keys.defaultWorkingDirectoryPath) ?? ""
        let storedRecents = defaults.stringArray(forKey: Keys.recentWorkingDirectoryPaths) ?? []
        self.recentWorkingDirectoryPaths = Array(storedRecents.prefix(Self.maxRecentWorkingDirectories))
        self.includeDefaultClaudeProfile = Self.bool(
            in: defaults,
            key: Keys.includeDefaultClaudeProfile,
            defaultValue: true
        )

        refreshLaunchAtLoginStatus()
    }

    public func loadCachedIdentities() -> [String: CachedProfileIdentity] {
        guard let data = defaults.data(forKey: Keys.cachedProfileIdentities) else {
            return [:]
        }
        return (try? JSONDecoder().decode([String: CachedProfileIdentity].self, from: data)) ?? [:]
    }

    public func saveCachedIdentities(_ identities: [String: CachedProfileIdentity]) {
        guard let data = try? JSONEncoder().encode(identities) else {
            return
        }
        defaults.set(data, forKey: Keys.cachedProfileIdentities)
    }

    public func recordWorkingDirectory(_ path: String) {
        let normalized = Self.normalizeDirectoryPath(path)
        guard !normalized.isEmpty else { return }

        var updated = recentWorkingDirectoryPaths.filter {
            Self.normalizeDirectoryPath($0) != normalized
        }
        updated.insert(normalized, at: 0)
        if updated.count > Self.maxRecentWorkingDirectories {
            updated = Array(updated.prefix(Self.maxRecentWorkingDirectories))
        }
        recentWorkingDirectoryPaths = updated
        defaultWorkingDirectoryPath = normalized
    }

    public func clearWorkingDirectory() {
        defaultWorkingDirectoryPath = ""
    }

    public func removeRecentWorkingDirectory(_ path: String) {
        let normalized = Self.normalizeDirectoryPath(path)
        recentWorkingDirectoryPaths.removeAll { entry in
            entry == path || (!normalized.isEmpty && Self.normalizeDirectoryPath(entry) == normalized)
        }
        let currentDefaultNormalized = Self.normalizeDirectoryPath(defaultWorkingDirectoryPath)
        if defaultWorkingDirectoryPath == path || (!normalized.isEmpty && currentDefaultNormalized == normalized) {
            defaultWorkingDirectoryPath = ""
        }
    }

    public func refreshLaunchAtLoginStatus() {
        let status = loginItemService.currentStatus()
        launchAtLogin = status.isEnabled
        loginItemMode = status.mode
    }

    public func setLaunchAtLogin(_ enabled: Bool) {
        launchAtLoginError = nil
        do {
            let status = try loginItemService.setEnabled(enabled)
            launchAtLogin = status.isEnabled
            loginItemMode = status.mode
        } catch {
            launchAtLoginError = error.localizedDescription
            refreshLaunchAtLoginStatus()
        }
    }

    private static func normalizeDirectoryPath(_ rawPath: String) -> String {
        let trimmed = rawPath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        let expanded = (trimmed as NSString).expandingTildeInPath
        return URL(fileURLWithPath: expanded, isDirectory: true).standardizedFileURL.path
    }

    private static func bool(in defaults: UserDefaults, key: String, defaultValue: Bool) -> Bool {
        if let value = defaults.object(forKey: key) as? Bool {
            return value
        }
        return defaultValue
    }
}
