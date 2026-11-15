import Foundation
import Observation
import ServiceManagement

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
    }

    @ObservationIgnored
    private let defaults: UserDefaults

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

    public private(set) var launchAtLogin: Bool = false
    public private(set) var launchAtLoginError: String?

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults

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

        refreshLaunchAtLoginStatus()
    }

    public func refreshLaunchAtLoginStatus() {
        let status = SMAppService.mainApp.status
        launchAtLogin = (status == .enabled || status == .requiresApproval)
    }

    public func setLaunchAtLogin(_ enabled: Bool) {
        launchAtLoginError = nil
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            refreshLaunchAtLoginStatus()
        } catch {
            launchAtLoginError = error.localizedDescription
            refreshLaunchAtLoginStatus()
        }
    }

    private static func bool(in defaults: UserDefaults, key: String, defaultValue: Bool) -> Bool {
        if let value = defaults.object(forKey: key) as? Bool {
            return value
        }
        return defaultValue
    }
}
