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
    case emailPrefix
    case profileAndWorkspace
    case numberOnly
    case iconOnly

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .profileName:
            return "Alias / Profile Name"
        case .emailPrefix:
            return "Email Prefix"
        case .profileAndWorkspace:
            return "Profile + Workspace"
        case .numberOnly:
            return "Number Only"
        case .iconOnly:
            return "Icon Only"
        }
    }
}

public enum UsageDisplayMode: String, CaseIterable, Codable, Sendable, Identifiable {
    case activityAndWorkspace
    case dailyAndWeeklyVolume
    case minimalIdentity
    case rolling5hWindow

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .activityAndWorkspace:
            return "Activity & Last Workspace (No 5h Limits)"
        case .dailyAndWeeklyVolume:
            return "Today & 7-Day Volume"
        case .minimalIdentity:
            return "Minimal (Identity Only)"
        case .rolling5hWindow:
            return "5h Rolling Window (Capped Plans)"
        }
    }

    public var shortLabel: String {
        switch self {
        case .activityAndWorkspace:
            return "Activity + Repo"
        case .dailyAndWeeklyVolume:
            return "Today + 7d"
        case .minimalIdentity:
            return "Minimal"
        case .rolling5hWindow:
            return "5h Window"
        }
    }

    public var subtitle: String {
        switch self {
        case .activityAndWorkspace:
            return "Show today's turns, tokens, top model, and last active repo with 1-click resume."
        case .dailyAndWeeklyVolume:
            return "Show 24h and 7-day token totals without rolling limit meters."
        case .minimalIdentity:
            return "Show only account identity, plan badge, and quick launch actions."
        case .rolling5hWindow:
            return "Show 5-hour rolling load meter and reset countdown for capped plans."
        }
    }
}

public enum PopoverCardDensity: String, CaseIterable, Codable, Sendable, Identifiable {
    case comfortable
    case compact

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .comfortable:
            return "Comfortable"
        case .compact:
            return "Compact"
        }
    }
}

public enum PopoverDefaultTab: String, CaseIterable, Codable, Sendable, Identifiable {
    case accounts
    case recentSessions

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .accounts:
            return "Accounts"
        case .recentSessions:
            return "Recent Sessions"
        }
    }
}

public enum ProfileAccentPreset: String, CaseIterable, Codable, Sendable, Identifiable {
    case blue
    case indigo
    case purple
    case emerald
    case teal
    case amber
    case rose

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .blue:
            return "Blue"
        case .indigo:
            return "Indigo"
        case .purple:
            return "Purple"
        case .emerald:
            return "Emerald"
        case .teal:
            return "Teal"
        case .amber:
            return "Amber"
        case .rose:
            return "Rose"
        }
    }
}

public enum AutoCompactMode: String, CaseIterable, Codable, Sendable, Identifiable {
    case defaultMode = "default"
    case auto = "auto"
    case tokens100k = "100k"
    case tokens200k = "200k"
    case tokens500k = "500k"
    case tokens1M = "1M"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .defaultMode:
            return "Default"
        case .auto:
            return "Auto (--autocompact auto)"
        case .tokens100k:
            return "100K Tokens"
        case .tokens200k:
            return "200K Tokens"
        case .tokens500k:
            return "500K Tokens"
        case .tokens1M:
            return "1M Tokens"
        }
    }

    public var shortLabel: String {
        switch self {
        case .defaultMode:
            return "Default"
        case .auto:
            return "Auto"
        case .tokens100k:
            return "100K"
        case .tokens200k:
            return "200K"
        case .tokens500k:
            return "500K"
        case .tokens1M:
            return "1M"
        }
    }

    public var cliArguments: [String] {
        switch self {
        case .defaultMode:
            return []
        case .auto, .tokens100k, .tokens200k, .tokens500k, .tokens1M:
            return ["--autocompact", rawValue]
        }
    }
}

public enum SessionNamingMode: String, CaseIterable, Codable, Sendable, Identifiable {
    case none
    case repoAndBranch
    case custom

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .none:
            return "None"
        case .repoAndBranch:
            return "Folder + Branch"
        case .custom:
            return "Custom Name"
        }
    }

    public var shortLabel: String {
        switch self {
        case .none:
            return "Off"
        case .repoAndBranch:
            return "Auto Repo"
        case .custom:
            return "Custom"
        }
    }
}

public struct WorkspaceRule: Codable, Sendable, Equatable, Identifiable {
    public var id: String { folderPath }
    public var folderPath: String
    public var customLabel: String?
    public var preferredProfileName: String?
    public var preferredPresetID: String?
    public var autoContinue: Bool
    public var additionalDirectories: [String]

    private enum CodingKeys: String, CodingKey {
        case folderPath
        case customLabel
        case preferredProfileName
        case preferredPresetID
        case autoContinue
        case additionalDirectories
    }

    public init(
        folderPath: String,
        customLabel: String? = nil,
        preferredProfileName: String? = nil,
        preferredPresetID: String? = nil,
        autoContinue: Bool = false,
        additionalDirectories: [String] = []
    ) {
        self.folderPath = folderPath
        self.customLabel = customLabel
        self.preferredProfileName = preferredProfileName
        self.preferredPresetID = preferredPresetID
        self.autoContinue = autoContinue
        self.additionalDirectories = additionalDirectories
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.folderPath = try container.decode(String.self, forKey: .folderPath)
        self.customLabel = try container.decodeIfPresent(String.self, forKey: .customLabel)
        self.preferredProfileName = try container.decodeIfPresent(String.self, forKey: .preferredProfileName)
        self.preferredPresetID = try container.decodeIfPresent(String.self, forKey: .preferredPresetID)
        self.autoContinue = try container.decodeIfPresent(Bool.self, forKey: .autoContinue) ?? false
        self.additionalDirectories = try container.decodeIfPresent([String].self, forKey: .additionalDirectories) ?? []
    }

    public var isEmptyCustomization: Bool {
        let label = customLabel?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let profile = preferredProfileName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let preset = preferredPresetID?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let cleanDirs = additionalDirectories
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        return label.isEmpty && profile.isEmpty && preset.isEmpty && !autoContinue && cleanDirs.isEmpty
    }

    public var displayName: String {
        if let customLabel {
            let trimmed = customLabel.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                return trimmed
            }
        }
        let leaf = URL(fileURLWithPath: folderPath, isDirectory: true).lastPathComponent
        return leaf.isEmpty ? folderPath : leaf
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

public enum SettingsSidebarSection: String, CaseIterable, Codable, Sendable, Identifiable {
    case accounts
    case launchStudio
    case workspaces
    case appearanceAndShortcuts
    case configSync
    case diagnostics

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .accounts:
            return "Accounts & Telemetry"
        case .launchStudio:
            return "Launch Studio"
        case .workspaces:
            return "Workspaces"
        case .appearanceAndShortcuts:
            return "Menu & Shortcuts"
        case .configSync:
            return "Config Sync"
        case .diagnostics:
            return "Diagnostics"
        }
    }

    public var iconSymbol: String {
        switch self {
        case .accounts:
            return "person.2"
        case .launchStudio:
            return "slider.horizontal.3"
        case .workspaces:
            return "folder"
        case .appearanceAndShortcuts:
            return "menubar.rectangle"
        case .configSync:
            return "arrow.triangle.2.circlepath"
        case .diagnostics:
            return "stethoscope"
        }
    }
}

public enum ClaudePermissionMode: String, CaseIterable, Codable, Sendable, Identifiable {
    case bypassPermissions
    case auto
    case acceptEdits
    case plan
    case dontAsk
    case standard

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .bypassPermissions:
            return "Bypass All"
        case .auto:
            return "Auto Mode"
        case .acceptEdits:
            return "Accept Edits"
        case .plan:
            return "Plan Mode"
        case .dontAsk:
            return "Don't Ask"
        case .standard:
            return "Standard"
        }
    }

    public var shortLabel: String {
        switch self {
        case .bypassPermissions:
            return "Bypass"
        case .auto:
            return "Auto"
        case .acceptEdits:
            return "Edits"
        case .plan:
            return "Plan"
        case .dontAsk:
            return "Don't Ask"
        case .standard:
            return "Standard"
        }
    }

    public var iconSymbol: String {
        switch self {
        case .bypassPermissions:
            return "bolt.shield"
        case .auto:
            return "sparkles"
        case .acceptEdits:
            return "pencil.and.outline"
        case .plan:
            return "map"
        case .dontAsk:
            return "nosign"
        case .standard:
            return "checkmark.shield"
        }
    }

    public var cliDescription: String {
        switch self {
        case .bypassPermissions:
            return "Skip all permission prompts (--dangerously-skip-permissions)"
        case .auto:
            return "Classifier-checked autonomous mode (--permission-mode auto)"
        case .acceptEdits:
            return "Auto-approve file edits; ask on shell tools (--permission-mode acceptEdits)"
        case .plan:
            return "Read-only planning & architecture mode (--permission-mode plan)"
        case .dontAsk:
            return "Deny unapproved tools without prompting (--permission-mode dontAsk)"
        case .standard:
            return "Standard interactive permission prompts (no flag)"
        }
    }

    public var cliArguments: [String] {
        switch self {
        case .bypassPermissions:
            return ["--dangerously-skip-permissions"]
        case .auto:
            return ["--permission-mode", "auto"]
        case .acceptEdits:
            return ["--permission-mode", "acceptEdits"]
        case .plan:
            return ["--permission-mode", "plan"]
        case .dontAsk:
            return ["--permission-mode", "dontAsk"]
        case .standard:
            return []
        }
    }
}

public enum ClaudeModelChoice: String, CaseIterable, Codable, Sendable, Identifiable {
    case defaultModel = "default"
    case opus
    case sonnet
    case fable
    case haiku
    case custom

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .defaultModel:
            return "Default"
        case .opus:
            return "Opus"
        case .sonnet:
            return "Sonnet"
        case .fable:
            return "Fable"
        case .haiku:
            return "Haiku"
        case .custom:
            return "Custom"
        }
    }

    public var shortLabel: String {
        displayName
    }

    public var cliValue: String? {
        switch self {
        case .defaultModel, .custom:
            return nil
        case .opus:
            return "opus"
        case .sonnet:
            return "sonnet"
        case .fable:
            return "fable"
        case .haiku:
            return "haiku"
        }
    }
}

public enum ClaudeEffortLevel: String, CaseIterable, Codable, Sendable, Identifiable {
    case defaultEffort = "default"
    case low
    case medium
    case high
    case xhigh
    case max

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .defaultEffort:
            return "Default"
        case .low:
            return "Low"
        case .medium:
            return "Medium"
        case .high:
            return "High"
        case .xhigh:
            return "X-High"
        case .max:
            return "Max"
        }
    }

    public var shortLabel: String {
        switch self {
        case .defaultEffort:
            return "Default"
        case .low:
            return "Low"
        case .medium:
            return "Med"
        case .high:
            return "High"
        case .xhigh:
            return "XHigh"
        case .max:
            return "Max"
        }
    }

    public var cliValue: String? {
        switch self {
        case .defaultEffort:
            return nil
        case .low:
            return "low"
        case .medium:
            return "medium"
        case .high:
            return "high"
        case .xhigh:
            return "xhigh"
        case .max:
            return "max"
        }
    }
}

public enum ClaudeSessionMode: String, CaseIterable, Codable, Sendable, Identifiable {
    case newSession = "new"
    case continueLast = "continue"
    case resumePicker = "resume"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .newSession:
            return "New Session"
        case .continueLast:
            return "Continue Last"
        case .resumePicker:
            return "Resume Picker"
        }
    }

    public var shortLabel: String {
        switch self {
        case .newSession:
            return "New"
        case .continueLast:
            return "Continue"
        case .resumePicker:
            return "Resume"
        }
    }

    public var iconSymbol: String {
        switch self {
        case .newSession:
            return "plus.message"
        case .continueLast:
            return "arrow.uturn.forward.circle"
        case .resumePicker:
            return "clock.arrow.circlepath"
        }
    }

    public var cliArguments: [String] {
        switch self {
        case .newSession:
            return []
        case .continueLast:
            return ["--continue"]
        case .resumePicker:
            return ["--resume"]
        }
    }
}

public enum RemoteControlLaunchMode: String, CaseIterable, Codable, Sendable, Identifiable {
    case followConfig
    case forceOff
    case forceOn

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .followConfig:
            return "Follow settings.json"
        case .forceOff:
            return "Off — Prevent /rc Error"
        case .forceOn:
            return "Always On"
        }
    }

    public var shortLabel: String {
        switch self {
        case .followConfig:
            return "Follow Config"
        case .forceOff:
            return "RC Off"
        case .forceOn:
            return "RC On"
        }
    }
}

public enum ChromeIntegrationMode: String, CaseIterable, Codable, Sendable, Identifiable {
    case defaultMode = "default"
    case enabled
    case disabled

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .defaultMode:
            return "Default"
        case .enabled:
            return "Enable (--chrome)"
        case .disabled:
            return "Disable (--no-chrome)"
        }
    }

    public var cliArguments: [String] {
        switch self {
        case .defaultMode:
            return []
        case .enabled:
            return ["--chrome"]
        case .disabled:
            return ["--no-chrome"]
        }
    }
}

public struct LaunchPreset: Codable, Sendable, Equatable, Identifiable {
    public var id: String
    public var name: String
    public var subtitle: String
    public var iconSymbol: String
    public var isBuiltIn: Bool
    public var permissionMode: ClaudePermissionMode
    public var modelChoice: ClaudeModelChoice
    public var customModelName: String
    public var effortLevel: ClaudeEffortLevel
    public var sessionMode: ClaudeSessionMode
    public var remoteControlMode: RemoteControlLaunchMode
    public var safeMode: Bool
    public var bareMode: Bool
    public var useWorktree: Bool
    public var autoCompactMode: AutoCompactMode
    public var openInDesktop: Bool

    private enum CodingKeys: String, CodingKey {
        case id
        case name
        case subtitle
        case iconSymbol
        case isBuiltIn
        case permissionMode
        case modelChoice
        case customModelName
        case effortLevel
        case sessionMode
        case remoteControlMode
        case safeMode
        case bareMode
        case useWorktree
        case autoCompactMode
        case openInDesktop
    }

    public init(
        id: String = UUID().uuidString,
        name: String,
        subtitle: String = "",
        iconSymbol: String = "bolt.fill",
        isBuiltIn: Bool = false,
        permissionMode: ClaudePermissionMode = .bypassPermissions,
        modelChoice: ClaudeModelChoice = .defaultModel,
        customModelName: String = "",
        effortLevel: ClaudeEffortLevel = .defaultEffort,
        sessionMode: ClaudeSessionMode = .newSession,
        remoteControlMode: RemoteControlLaunchMode = .followConfig,
        safeMode: Bool = false,
        bareMode: Bool = false,
        useWorktree: Bool = false,
        autoCompactMode: AutoCompactMode = .defaultMode,
        openInDesktop: Bool = false
    ) {
        self.id = id
        self.name = name
        self.subtitle = subtitle
        self.iconSymbol = iconSymbol
        self.isBuiltIn = isBuiltIn
        self.permissionMode = permissionMode
        self.modelChoice = modelChoice
        self.customModelName = customModelName
        self.effortLevel = effortLevel
        self.sessionMode = sessionMode
        self.remoteControlMode = remoteControlMode
        self.safeMode = safeMode
        self.bareMode = bareMode
        self.useWorktree = useWorktree
        self.autoCompactMode = autoCompactMode
        self.openInDesktop = openInDesktop
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try container.decode(String.self, forKey: .id)
        self.name = try container.decode(String.self, forKey: .name)
        self.subtitle = try container.decodeIfPresent(String.self, forKey: .subtitle) ?? ""
        self.iconSymbol = try container.decodeIfPresent(String.self, forKey: .iconSymbol) ?? "bolt.fill"
        self.isBuiltIn = try container.decodeIfPresent(Bool.self, forKey: .isBuiltIn) ?? false
        self.permissionMode = try container.decodeIfPresent(ClaudePermissionMode.self, forKey: .permissionMode) ?? .bypassPermissions
        self.modelChoice = try container.decodeIfPresent(ClaudeModelChoice.self, forKey: .modelChoice) ?? .defaultModel
        self.customModelName = try container.decodeIfPresent(String.self, forKey: .customModelName) ?? ""
        self.effortLevel = try container.decodeIfPresent(ClaudeEffortLevel.self, forKey: .effortLevel) ?? .defaultEffort
        self.sessionMode = try container.decodeIfPresent(ClaudeSessionMode.self, forKey: .sessionMode) ?? .newSession
        self.remoteControlMode = try container.decodeIfPresent(RemoteControlLaunchMode.self, forKey: .remoteControlMode) ?? .followConfig
        self.safeMode = try container.decodeIfPresent(Bool.self, forKey: .safeMode) ?? false
        self.bareMode = try container.decodeIfPresent(Bool.self, forKey: .bareMode) ?? false
        self.useWorktree = try container.decodeIfPresent(Bool.self, forKey: .useWorktree) ?? false
        self.autoCompactMode = try container.decodeIfPresent(AutoCompactMode.self, forKey: .autoCompactMode) ?? .defaultMode
        self.openInDesktop = try container.decodeIfPresent(Bool.self, forKey: .openInDesktop) ?? false
    }

    public static let builtInPresets: [LaunchPreset] = [
        LaunchPreset(
            id: "builtin.fast-autonomous",
            name: "Fast Autonomous",
            subtitle: "Bypass permissions · Sonnet · High effort",
            iconSymbol: "bolt.fill",
            isBuiltIn: true,
            permissionMode: .bypassPermissions,
            modelChoice: .sonnet,
            customModelName: "",
            effortLevel: .high,
            sessionMode: .newSession,
            remoteControlMode: .forceOff,
            safeMode: false,
            bareMode: false,
            useWorktree: false
        ),
        LaunchPreset(
            id: "builtin.deep-architecture",
            name: "Deep Architecture",
            subtitle: "Plan mode · Opus · Max effort",
            iconSymbol: "brain.head.profile",
            isBuiltIn: true,
            permissionMode: .plan,
            modelChoice: .opus,
            customModelName: "",
            effortLevel: .max,
            sessionMode: .newSession,
            remoteControlMode: .forceOff,
            safeMode: false,
            bareMode: false,
            useWorktree: false
        ),
        LaunchPreset(
            id: "builtin.resume-flow",
            name: "Resume Flow",
            subtitle: "Bypass permissions · Resume picker",
            iconSymbol: "clock.arrow.circlepath",
            isBuiltIn: true,
            permissionMode: .bypassPermissions,
            modelChoice: .defaultModel,
            customModelName: "",
            effortLevel: .defaultEffort,
            sessionMode: .resumePicker,
            remoteControlMode: .forceOff,
            safeMode: false,
            bareMode: false,
            useWorktree: false
        ),
        LaunchPreset(
            id: "builtin.clean-safe-debug",
            name: "Clean Safe Debug",
            subtitle: "Standard prompts · Safe mode (no custom plugins)",
            iconSymbol: "cross.case.fill",
            isBuiltIn: true,
            permissionMode: .standard,
            modelChoice: .defaultModel,
            customModelName: "",
            effortLevel: .defaultEffort,
            sessionMode: .newSession,
            remoteControlMode: .forceOff,
            safeMode: true,
            bareMode: false,
            useWorktree: false
        )
    ]
}

public struct ProfileLaunchOverride: Codable, Sendable, Equatable, Identifiable {
    public var id: String { profileName }
    public var profileName: String
    public var workingDirectoryPath: String?
    public var remoteControlMode: RemoteControlLaunchMode?
    public var modelChoice: ClaudeModelChoice?
    public var effortLevel: ClaudeEffortLevel?
    public var customDisplayName: String?
    public var accentPreset: ProfileAccentPreset?
    public var customIconSymbol: String?
    public var permissionMode: ClaudePermissionMode?
    public var defaultPresetID: String?

    public init(
        profileName: String,
        workingDirectoryPath: String? = nil,
        remoteControlMode: RemoteControlLaunchMode? = nil,
        modelChoice: ClaudeModelChoice? = nil,
        effortLevel: ClaudeEffortLevel? = nil,
        customDisplayName: String? = nil,
        accentPreset: ProfileAccentPreset? = nil,
        customIconSymbol: String? = nil,
        permissionMode: ClaudePermissionMode? = nil,
        defaultPresetID: String? = nil
    ) {
        self.profileName = profileName
        self.workingDirectoryPath = workingDirectoryPath
        self.remoteControlMode = remoteControlMode
        self.modelChoice = modelChoice
        self.effortLevel = effortLevel
        self.customDisplayName = customDisplayName
        self.accentPreset = accentPreset
        self.customIconSymbol = customIconSymbol
        self.permissionMode = permissionMode
        self.defaultPresetID = defaultPresetID
    }

    public var isEmpty: Bool {
        let trimmedDir = workingDirectoryPath?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let trimmedDisplay = customDisplayName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let trimmedIcon = customIconSymbol?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let trimmedPreset = defaultPresetID?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmedDir.isEmpty
            && remoteControlMode == nil
            && modelChoice == nil
            && effortLevel == nil
            && trimmedDisplay.isEmpty
            && accentPreset == nil
            && trimmedIcon.isEmpty
            && permissionMode == nil
            && trimmedPreset.isEmpty
    }
}

public enum PortableConfigurationError: Error, LocalizedError, Sendable, Equatable {
    case unsupportedFormatVersion(Int)

    public var errorDescription: String? {
        switch self {
        case .unsupportedFormatVersion(let version):
            return "Unsupported configuration format version \(version)."
        }
    }
}

public struct PortableAppConfiguration: Codable, Sendable, Equatable {
    public static let currentFormatVersion = 1

    public var formatVersion: Int
    public var menuBarStyleMode: MenuBarStyleMode
    public var badgeMode: MenuBarBadgeMode
    public var preferredTerminal: PreferredTerminal
    public var usageDisplayMode: UsageDisplayMode
    public var popoverCardDensity: PopoverCardDensity
    public var popoverDefaultTab: PopoverDefaultTab
    public var showMenuBarStatusDot: Bool
    public var preserveAuthEnvironment: Bool
    public var globalHotKeysEnabled: Bool
    public var showSwitchNotifications: Bool
    public var includeDefaultClaudeProfile: Bool
    public var syncGlobalConfigEnabled: Bool
    public var syncClaudeMD: Bool
    public var syncSettingsJSON: Bool
    public var syncCommandsDir: Bool
    public var syncAgentsDir: Bool
    public var syncSkillsDir: Bool
    public var permissionMode: ClaudePermissionMode
    public var modelChoice: ClaudeModelChoice
    public var customModelName: String
    public var fallbackModelName: String
    public var effortLevel: ClaudeEffortLevel
    public var sessionMode: ClaudeSessionMode
    public var forkSessionOnResume: Bool
    public var remoteControlMode: RemoteControlLaunchMode
    public var chromeMode: ChromeIntegrationMode
    public var connectIDEOnLaunch: Bool
    public var safeModeOnLaunch: Bool
    public var bareModeOnLaunch: Bool
    public var verboseOnLaunch: Bool
    public var worktreeOnLaunch: Bool
    public var autoCompactMode: AutoCompactMode
    public var sessionNamingMode: SessionNamingMode
    public var customSessionName: String
    public var appendSystemPrompt: String
    public var customAgentName: String
    public var openInClaudeDesktop: Bool
    public var additionalClaudeFlags: String
    public var pinnedWorkingDirectoryPaths: [String]
    public var customPresets: [LaunchPreset]
    public var profileOverrides: [String: ProfileLaunchOverride]
    public var profileSortOrder: [String]
    public var workspaceRules: [String: WorkspaceRule]

    private enum CodingKeys: String, CodingKey {
        case formatVersion
        case menuBarStyleMode
        case badgeMode
        case preferredTerminal
        case usageDisplayMode
        case popoverCardDensity
        case popoverDefaultTab
        case showMenuBarStatusDot
        case preserveAuthEnvironment
        case globalHotKeysEnabled
        case showSwitchNotifications
        case includeDefaultClaudeProfile
        case syncGlobalConfigEnabled
        case syncClaudeMD
        case syncSettingsJSON
        case syncCommandsDir
        case syncAgentsDir
        case syncSkillsDir
        case permissionMode
        case modelChoice
        case customModelName
        case fallbackModelName
        case effortLevel
        case sessionMode
        case forkSessionOnResume
        case remoteControlMode
        case chromeMode
        case connectIDEOnLaunch
        case safeModeOnLaunch
        case bareModeOnLaunch
        case verboseOnLaunch
        case worktreeOnLaunch
        case autoCompactMode
        case sessionNamingMode
        case customSessionName
        case appendSystemPrompt
        case customAgentName
        case openInClaudeDesktop
        case additionalClaudeFlags
        case pinnedWorkingDirectoryPaths
        case customPresets
        case profileOverrides
        case profileSortOrder
        case workspaceRules
    }

    public init(
        formatVersion: Int = PortableAppConfiguration.currentFormatVersion,
        menuBarStyleMode: MenuBarStyleMode = .window,
        badgeMode: MenuBarBadgeMode = .profileName,
        preferredTerminal: PreferredTerminal = .terminalApp,
        usageDisplayMode: UsageDisplayMode = .activityAndWorkspace,
        popoverCardDensity: PopoverCardDensity = .comfortable,
        popoverDefaultTab: PopoverDefaultTab = .accounts,
        showMenuBarStatusDot: Bool = true,
        preserveAuthEnvironment: Bool = false,
        globalHotKeysEnabled: Bool = true,
        showSwitchNotifications: Bool = true,
        includeDefaultClaudeProfile: Bool = true,
        syncGlobalConfigEnabled: Bool = false,
        syncClaudeMD: Bool = true,
        syncSettingsJSON: Bool = true,
        syncCommandsDir: Bool = true,
        syncAgentsDir: Bool = true,
        syncSkillsDir: Bool = true,
        permissionMode: ClaudePermissionMode = .bypassPermissions,
        modelChoice: ClaudeModelChoice = .defaultModel,
        customModelName: String = "",
        fallbackModelName: String = "",
        effortLevel: ClaudeEffortLevel = .defaultEffort,
        sessionMode: ClaudeSessionMode = .newSession,
        forkSessionOnResume: Bool = false,
        remoteControlMode: RemoteControlLaunchMode = .followConfig,
        chromeMode: ChromeIntegrationMode = .defaultMode,
        connectIDEOnLaunch: Bool = false,
        safeModeOnLaunch: Bool = false,
        bareModeOnLaunch: Bool = false,
        verboseOnLaunch: Bool = false,
        worktreeOnLaunch: Bool = false,
        autoCompactMode: AutoCompactMode = .defaultMode,
        sessionNamingMode: SessionNamingMode = .none,
        customSessionName: String = "",
        appendSystemPrompt: String = "",
        customAgentName: String = "",
        openInClaudeDesktop: Bool = false,
        additionalClaudeFlags: String = "",
        pinnedWorkingDirectoryPaths: [String] = [],
        customPresets: [LaunchPreset] = [],
        profileOverrides: [String: ProfileLaunchOverride] = [:],
        profileSortOrder: [String] = [],
        workspaceRules: [String: WorkspaceRule] = [:]
    ) {
        self.formatVersion = formatVersion
        self.menuBarStyleMode = menuBarStyleMode
        self.badgeMode = badgeMode
        self.preferredTerminal = preferredTerminal
        self.usageDisplayMode = usageDisplayMode
        self.popoverCardDensity = popoverCardDensity
        self.popoverDefaultTab = popoverDefaultTab
        self.showMenuBarStatusDot = showMenuBarStatusDot
        self.preserveAuthEnvironment = preserveAuthEnvironment
        self.globalHotKeysEnabled = globalHotKeysEnabled
        self.showSwitchNotifications = showSwitchNotifications
        self.includeDefaultClaudeProfile = includeDefaultClaudeProfile
        self.syncGlobalConfigEnabled = syncGlobalConfigEnabled
        self.syncClaudeMD = syncClaudeMD
        self.syncSettingsJSON = syncSettingsJSON
        self.syncCommandsDir = syncCommandsDir
        self.syncAgentsDir = syncAgentsDir
        self.syncSkillsDir = syncSkillsDir
        self.permissionMode = permissionMode
        self.modelChoice = modelChoice
        self.customModelName = customModelName
        self.fallbackModelName = fallbackModelName
        self.effortLevel = effortLevel
        self.sessionMode = sessionMode
        self.forkSessionOnResume = forkSessionOnResume
        self.remoteControlMode = remoteControlMode
        self.chromeMode = chromeMode
        self.connectIDEOnLaunch = connectIDEOnLaunch
        self.safeModeOnLaunch = safeModeOnLaunch
        self.bareModeOnLaunch = bareModeOnLaunch
        self.verboseOnLaunch = verboseOnLaunch
        self.worktreeOnLaunch = worktreeOnLaunch
        self.autoCompactMode = autoCompactMode
        self.sessionNamingMode = sessionNamingMode
        self.customSessionName = customSessionName
        self.appendSystemPrompt = appendSystemPrompt
        self.customAgentName = customAgentName
        self.openInClaudeDesktop = openInClaudeDesktop
        self.additionalClaudeFlags = additionalClaudeFlags
        self.pinnedWorkingDirectoryPaths = pinnedWorkingDirectoryPaths
        self.customPresets = customPresets
        self.profileOverrides = profileOverrides
        self.profileSortOrder = profileSortOrder
        self.workspaceRules = workspaceRules
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.formatVersion = try container.decode(Int.self, forKey: .formatVersion)
        self.menuBarStyleMode = try container.decodeIfPresent(MenuBarStyleMode.self, forKey: .menuBarStyleMode) ?? .window
        self.badgeMode = try container.decodeIfPresent(MenuBarBadgeMode.self, forKey: .badgeMode) ?? .profileName
        self.preferredTerminal = try container.decodeIfPresent(PreferredTerminal.self, forKey: .preferredTerminal) ?? .terminalApp
        self.usageDisplayMode = try container.decodeIfPresent(UsageDisplayMode.self, forKey: .usageDisplayMode) ?? .activityAndWorkspace
        self.popoverCardDensity = try container.decodeIfPresent(PopoverCardDensity.self, forKey: .popoverCardDensity) ?? .comfortable
        self.popoverDefaultTab = try container.decodeIfPresent(PopoverDefaultTab.self, forKey: .popoverDefaultTab) ?? .accounts
        self.showMenuBarStatusDot = try container.decodeIfPresent(Bool.self, forKey: .showMenuBarStatusDot) ?? true
        self.preserveAuthEnvironment = try container.decodeIfPresent(Bool.self, forKey: .preserveAuthEnvironment) ?? false
        self.globalHotKeysEnabled = try container.decodeIfPresent(Bool.self, forKey: .globalHotKeysEnabled) ?? true
        self.showSwitchNotifications = try container.decodeIfPresent(Bool.self, forKey: .showSwitchNotifications) ?? true
        self.includeDefaultClaudeProfile = try container.decodeIfPresent(Bool.self, forKey: .includeDefaultClaudeProfile) ?? true
        self.syncGlobalConfigEnabled = try container.decodeIfPresent(Bool.self, forKey: .syncGlobalConfigEnabled) ?? false
        self.syncClaudeMD = try container.decodeIfPresent(Bool.self, forKey: .syncClaudeMD) ?? true
        self.syncSettingsJSON = try container.decodeIfPresent(Bool.self, forKey: .syncSettingsJSON) ?? true
        self.syncCommandsDir = try container.decodeIfPresent(Bool.self, forKey: .syncCommandsDir) ?? true
        self.syncAgentsDir = try container.decodeIfPresent(Bool.self, forKey: .syncAgentsDir) ?? true
        self.syncSkillsDir = try container.decodeIfPresent(Bool.self, forKey: .syncSkillsDir) ?? true
        self.permissionMode = try container.decodeIfPresent(ClaudePermissionMode.self, forKey: .permissionMode) ?? .bypassPermissions
        self.modelChoice = try container.decodeIfPresent(ClaudeModelChoice.self, forKey: .modelChoice) ?? .defaultModel
        self.customModelName = try container.decodeIfPresent(String.self, forKey: .customModelName) ?? ""
        self.fallbackModelName = try container.decodeIfPresent(String.self, forKey: .fallbackModelName) ?? ""
        self.effortLevel = try container.decodeIfPresent(ClaudeEffortLevel.self, forKey: .effortLevel) ?? .defaultEffort
        self.sessionMode = try container.decodeIfPresent(ClaudeSessionMode.self, forKey: .sessionMode) ?? .newSession
        self.forkSessionOnResume = try container.decodeIfPresent(Bool.self, forKey: .forkSessionOnResume) ?? false
        self.remoteControlMode = try container.decodeIfPresent(RemoteControlLaunchMode.self, forKey: .remoteControlMode) ?? .followConfig
        self.chromeMode = try container.decodeIfPresent(ChromeIntegrationMode.self, forKey: .chromeMode) ?? .defaultMode
        self.connectIDEOnLaunch = try container.decodeIfPresent(Bool.self, forKey: .connectIDEOnLaunch) ?? false
        self.safeModeOnLaunch = try container.decodeIfPresent(Bool.self, forKey: .safeModeOnLaunch) ?? false
        self.bareModeOnLaunch = try container.decodeIfPresent(Bool.self, forKey: .bareModeOnLaunch) ?? false
        self.verboseOnLaunch = try container.decodeIfPresent(Bool.self, forKey: .verboseOnLaunch) ?? false
        self.worktreeOnLaunch = try container.decodeIfPresent(Bool.self, forKey: .worktreeOnLaunch) ?? false
        self.autoCompactMode = try container.decodeIfPresent(AutoCompactMode.self, forKey: .autoCompactMode) ?? .defaultMode
        self.sessionNamingMode = try container.decodeIfPresent(SessionNamingMode.self, forKey: .sessionNamingMode) ?? .none
        self.customSessionName = try container.decodeIfPresent(String.self, forKey: .customSessionName) ?? ""
        self.appendSystemPrompt = try container.decodeIfPresent(String.self, forKey: .appendSystemPrompt) ?? ""
        self.customAgentName = try container.decodeIfPresent(String.self, forKey: .customAgentName) ?? ""
        self.openInClaudeDesktop = try container.decodeIfPresent(Bool.self, forKey: .openInClaudeDesktop) ?? false
        self.additionalClaudeFlags = try container.decodeIfPresent(String.self, forKey: .additionalClaudeFlags) ?? ""
        self.pinnedWorkingDirectoryPaths = try container.decodeIfPresent([String].self, forKey: .pinnedWorkingDirectoryPaths) ?? []
        self.customPresets = try container.decodeIfPresent([LaunchPreset].self, forKey: .customPresets) ?? []
        self.profileOverrides = try container.decodeIfPresent([String: ProfileLaunchOverride].self, forKey: .profileOverrides) ?? [:]
        self.profileSortOrder = try container.decodeIfPresent([String].self, forKey: .profileSortOrder) ?? []
        self.workspaceRules = try container.decodeIfPresent([String: WorkspaceRule].self, forKey: .workspaceRules) ?? [:]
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
        static let permissionMode = "ClaudeAccountBar.permissionMode"
        static let modelChoice = "ClaudeAccountBar.modelChoice"
        static let customModelName = "ClaudeAccountBar.customModelName"
        static let fallbackModelName = "ClaudeAccountBar.fallbackModelName"
        static let effortLevel = "ClaudeAccountBar.effortLevel"
        static let sessionMode = "ClaudeAccountBar.sessionMode"
        static let forkSessionOnResume = "ClaudeAccountBar.forkSessionOnResume"
        static let remoteControlMode = "ClaudeAccountBar.remoteControlMode"
        static let chromeMode = "ClaudeAccountBar.chromeMode"
        static let connectIDEOnLaunch = "ClaudeAccountBar.connectIDEOnLaunch"
        static let safeModeOnLaunch = "ClaudeAccountBar.safeModeOnLaunch"
        static let bareModeOnLaunch = "ClaudeAccountBar.bareModeOnLaunch"
        static let verboseOnLaunch = "ClaudeAccountBar.verboseOnLaunch"
        static let worktreeOnLaunch = "ClaudeAccountBar.worktreeOnLaunch"
        static let pinnedWorkingDirectoryPaths = "ClaudeAccountBar.pinnedWorkingDirectoryPaths"
        static let customPresets = "ClaudeAccountBar.customPresets"
        static let profileOverrides = "ClaudeAccountBar.profileOverrides"
        static let usageDisplayMode = "ClaudeAccountBar.usageDisplayMode"
        static let popoverCardDensity = "ClaudeAccountBar.popoverCardDensity"
        static let popoverDefaultTab = "ClaudeAccountBar.popoverDefaultTab"
        static let showMenuBarStatusDot = "ClaudeAccountBar.showMenuBarStatusDot"
        static let autoCompactMode = "ClaudeAccountBar.autoCompactMode"
        static let sessionNamingMode = "ClaudeAccountBar.sessionNamingMode"
        static let customSessionName = "ClaudeAccountBar.customSessionName"
        static let appendSystemPrompt = "ClaudeAccountBar.appendSystemPrompt"
        static let customAgentName = "ClaudeAccountBar.customAgentName"
        static let openInClaudeDesktop = "ClaudeAccountBar.openInClaudeDesktop"
        static let profileSortOrder = "ClaudeAccountBar.profileSortOrder"
        static let workspaceRules = "ClaudeAccountBar.workspaceRules"
    }

    private static let maxRecentWorkingDirectories = 8

    @ObservationIgnored
    private let defaults: UserDefaults

    @ObservationIgnored
    private let loginItemService: LoginItemService

    @ObservationIgnored
    private var isSyncingPermissionMode = false

    @ObservationIgnored
    private var isSyncingSessionMode = false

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
            guard !isSyncingPermissionMode else { return }
            isSyncingPermissionMode = true
            if dangerouslySkipPermissions {
                if permissionMode != .bypassPermissions {
                    permissionMode = .bypassPermissions
                }
            } else if permissionMode == .bypassPermissions {
                permissionMode = .standard
            }
            isSyncingPermissionMode = false
        }
    }

    public var permissionMode: ClaudePermissionMode {
        didSet {
            defaults.set(permissionMode.rawValue, forKey: Keys.permissionMode)
            guard !isSyncingPermissionMode else { return }
            isSyncingPermissionMode = true
            let shouldSkip = (permissionMode == .bypassPermissions)
            if dangerouslySkipPermissions != shouldSkip {
                dangerouslySkipPermissions = shouldSkip
            }
            isSyncingPermissionMode = false
        }
    }

    public var modelChoice: ClaudeModelChoice {
        didSet {
            defaults.set(modelChoice.rawValue, forKey: Keys.modelChoice)
        }
    }

    public var customModelName: String {
        didSet {
            defaults.set(customModelName, forKey: Keys.customModelName)
        }
    }

    public var fallbackModelName: String {
        didSet {
            defaults.set(fallbackModelName, forKey: Keys.fallbackModelName)
        }
    }

    public var effortLevel: ClaudeEffortLevel {
        didSet {
            defaults.set(effortLevel.rawValue, forKey: Keys.effortLevel)
        }
    }

    public var continueSessionOnLaunch: Bool {
        didSet {
            defaults.set(continueSessionOnLaunch, forKey: Keys.continueSessionOnLaunch)
            guard !isSyncingSessionMode else { return }
            isSyncingSessionMode = true
            if continueSessionOnLaunch {
                if sessionMode != .continueLast {
                    sessionMode = .continueLast
                }
            } else if sessionMode == .continueLast {
                sessionMode = .newSession
            }
            isSyncingSessionMode = false
        }
    }

    public var sessionMode: ClaudeSessionMode {
        didSet {
            defaults.set(sessionMode.rawValue, forKey: Keys.sessionMode)
            guard !isSyncingSessionMode else { return }
            isSyncingSessionMode = true
            let shouldContinue = (sessionMode == .continueLast)
            if continueSessionOnLaunch != shouldContinue {
                continueSessionOnLaunch = shouldContinue
            }
            isSyncingSessionMode = false
        }
    }

    public var forkSessionOnResume: Bool {
        didSet {
            defaults.set(forkSessionOnResume, forKey: Keys.forkSessionOnResume)
        }
    }

    public var remoteControlMode: RemoteControlLaunchMode {
        didSet {
            defaults.set(remoteControlMode.rawValue, forKey: Keys.remoteControlMode)
        }
    }

    public var chromeMode: ChromeIntegrationMode {
        didSet {
            defaults.set(chromeMode.rawValue, forKey: Keys.chromeMode)
        }
    }

    public var connectIDEOnLaunch: Bool {
        didSet {
            defaults.set(connectIDEOnLaunch, forKey: Keys.connectIDEOnLaunch)
        }
    }

    public var safeModeOnLaunch: Bool {
        didSet {
            defaults.set(safeModeOnLaunch, forKey: Keys.safeModeOnLaunch)
        }
    }

    public var bareModeOnLaunch: Bool {
        didSet {
            defaults.set(bareModeOnLaunch, forKey: Keys.bareModeOnLaunch)
        }
    }

    public var verboseOnLaunch: Bool {
        didSet {
            defaults.set(verboseOnLaunch, forKey: Keys.verboseOnLaunch)
        }
    }

    public var worktreeOnLaunch: Bool {
        didSet {
            defaults.set(worktreeOnLaunch, forKey: Keys.worktreeOnLaunch)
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

    public var pinnedWorkingDirectoryPaths: [String] {
        didSet {
            defaults.set(pinnedWorkingDirectoryPaths, forKey: Keys.pinnedWorkingDirectoryPaths)
        }
    }

    public var customPresets: [LaunchPreset] {
        didSet {
            if let data = try? JSONEncoder().encode(customPresets) {
                defaults.set(data, forKey: Keys.customPresets)
            }
        }
    }

    public var profileOverrides: [String: ProfileLaunchOverride] {
        didSet {
            if let data = try? JSONEncoder().encode(profileOverrides) {
                defaults.set(data, forKey: Keys.profileOverrides)
            }
        }
    }

    public var includeDefaultClaudeProfile: Bool {
        didSet {
            defaults.set(includeDefaultClaudeProfile, forKey: Keys.includeDefaultClaudeProfile)
        }
    }

    public var usageDisplayMode: UsageDisplayMode {
        didSet {
            defaults.set(usageDisplayMode.rawValue, forKey: Keys.usageDisplayMode)
        }
    }

    public var popoverCardDensity: PopoverCardDensity {
        didSet {
            defaults.set(popoverCardDensity.rawValue, forKey: Keys.popoverCardDensity)
        }
    }

    public var popoverDefaultTab: PopoverDefaultTab {
        didSet {
            defaults.set(popoverDefaultTab.rawValue, forKey: Keys.popoverDefaultTab)
        }
    }

    public var showMenuBarStatusDot: Bool {
        didSet {
            defaults.set(showMenuBarStatusDot, forKey: Keys.showMenuBarStatusDot)
        }
    }

    public var autoCompactMode: AutoCompactMode {
        didSet {
            defaults.set(autoCompactMode.rawValue, forKey: Keys.autoCompactMode)
        }
    }

    public var sessionNamingMode: SessionNamingMode {
        didSet {
            defaults.set(sessionNamingMode.rawValue, forKey: Keys.sessionNamingMode)
        }
    }

    public var customSessionName: String {
        didSet {
            defaults.set(customSessionName, forKey: Keys.customSessionName)
        }
    }

    public var appendSystemPrompt: String {
        didSet {
            defaults.set(appendSystemPrompt, forKey: Keys.appendSystemPrompt)
        }
    }

    public var customAgentName: String {
        didSet {
            defaults.set(customAgentName, forKey: Keys.customAgentName)
        }
    }

    public var openInClaudeDesktop: Bool {
        didSet {
            defaults.set(openInClaudeDesktop, forKey: Keys.openInClaudeDesktop)
        }
    }

    public var profileSortOrder: [String] {
        didSet {
            defaults.set(profileSortOrder, forKey: Keys.profileSortOrder)
        }
    }

    public var workspaceRules: [String: WorkspaceRule] {
        didSet {
            if let data = try? JSONEncoder().encode(workspaceRules) {
                defaults.set(data, forKey: Keys.workspaceRules)
            }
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

        let storedSkipPermissions = Self.bool(in: defaults, key: Keys.dangerouslySkipPermissions, defaultValue: true)
        if let rawPermission = defaults.string(forKey: Keys.permissionMode),
           let permission = ClaudePermissionMode(rawValue: rawPermission) {
            self.permissionMode = permission
            self.dangerouslySkipPermissions = (permission == .bypassPermissions)
        } else {
            self.dangerouslySkipPermissions = storedSkipPermissions
            self.permissionMode = storedSkipPermissions ? .bypassPermissions : .standard
        }

        if let rawModel = defaults.string(forKey: Keys.modelChoice),
           let model = ClaudeModelChoice(rawValue: rawModel) {
            self.modelChoice = model
        } else {
            self.modelChoice = .defaultModel
        }
        self.customModelName = defaults.string(forKey: Keys.customModelName) ?? ""
        self.fallbackModelName = defaults.string(forKey: Keys.fallbackModelName) ?? ""

        if let rawEffort = defaults.string(forKey: Keys.effortLevel),
           let effort = ClaudeEffortLevel(rawValue: rawEffort) {
            self.effortLevel = effort
        } else {
            self.effortLevel = .defaultEffort
        }

        let storedContinueSession = Self.bool(in: defaults, key: Keys.continueSessionOnLaunch, defaultValue: false)
        if let rawSession = defaults.string(forKey: Keys.sessionMode),
           let session = ClaudeSessionMode(rawValue: rawSession) {
            self.sessionMode = session
            self.continueSessionOnLaunch = (session == .continueLast)
        } else {
            self.continueSessionOnLaunch = storedContinueSession
            self.sessionMode = storedContinueSession ? .continueLast : .newSession
        }

        self.forkSessionOnResume = Self.bool(in: defaults, key: Keys.forkSessionOnResume, defaultValue: false)

        if let rawRemoteControl = defaults.string(forKey: Keys.remoteControlMode),
           let remoteControl = RemoteControlLaunchMode(rawValue: rawRemoteControl) {
            self.remoteControlMode = remoteControl
        } else {
            self.remoteControlMode = .followConfig
        }

        if let rawChrome = defaults.string(forKey: Keys.chromeMode),
           let chrome = ChromeIntegrationMode(rawValue: rawChrome) {
            self.chromeMode = chrome
        } else {
            self.chromeMode = .defaultMode
        }

        self.connectIDEOnLaunch = Self.bool(in: defaults, key: Keys.connectIDEOnLaunch, defaultValue: false)
        self.safeModeOnLaunch = Self.bool(in: defaults, key: Keys.safeModeOnLaunch, defaultValue: false)
        self.bareModeOnLaunch = Self.bool(in: defaults, key: Keys.bareModeOnLaunch, defaultValue: false)
        self.verboseOnLaunch = Self.bool(in: defaults, key: Keys.verboseOnLaunch, defaultValue: false)
        self.worktreeOnLaunch = Self.bool(in: defaults, key: Keys.worktreeOnLaunch, defaultValue: false)

        self.additionalClaudeFlags = defaults.string(forKey: Keys.additionalClaudeFlags) ?? ""
        self.defaultWorkingDirectoryPath = defaults.string(forKey: Keys.defaultWorkingDirectoryPath) ?? ""
        let storedRecents = defaults.stringArray(forKey: Keys.recentWorkingDirectoryPaths) ?? []
        self.recentWorkingDirectoryPaths = Array(storedRecents.prefix(Self.maxRecentWorkingDirectories))
        self.pinnedWorkingDirectoryPaths = defaults.stringArray(forKey: Keys.pinnedWorkingDirectoryPaths) ?? []

        if let presetData = defaults.data(forKey: Keys.customPresets),
           let decodedPresets = try? JSONDecoder().decode([LaunchPreset].self, from: presetData) {
            self.customPresets = decodedPresets
        } else {
            self.customPresets = []
        }

        if let overrideData = defaults.data(forKey: Keys.profileOverrides),
           let decodedOverrides = try? JSONDecoder().decode([String: ProfileLaunchOverride].self, from: overrideData) {
            self.profileOverrides = decodedOverrides.filter { !$0.value.isEmpty }
        } else {
            self.profileOverrides = [:]
        }

        self.includeDefaultClaudeProfile = Self.bool(
            in: defaults,
            key: Keys.includeDefaultClaudeProfile,
            defaultValue: true
        )

        if let rawUsageMode = defaults.string(forKey: Keys.usageDisplayMode),
           let usageMode = UsageDisplayMode(rawValue: rawUsageMode) {
            self.usageDisplayMode = usageMode
        } else {
            self.usageDisplayMode = .activityAndWorkspace
        }

        if let rawDensity = defaults.string(forKey: Keys.popoverCardDensity),
           let density = PopoverCardDensity(rawValue: rawDensity) {
            self.popoverCardDensity = density
        } else {
            self.popoverCardDensity = .comfortable
        }

        if let rawDefaultTab = defaults.string(forKey: Keys.popoverDefaultTab),
           let defaultTab = PopoverDefaultTab(rawValue: rawDefaultTab) {
            self.popoverDefaultTab = defaultTab
        } else {
            self.popoverDefaultTab = .accounts
        }

        self.showMenuBarStatusDot = Self.bool(
            in: defaults,
            key: Keys.showMenuBarStatusDot,
            defaultValue: true
        )

        if let rawAutoCompact = defaults.string(forKey: Keys.autoCompactMode),
           let compact = AutoCompactMode(rawValue: rawAutoCompact) {
            self.autoCompactMode = compact
        } else {
            self.autoCompactMode = .defaultMode
        }

        if let rawSessionNaming = defaults.string(forKey: Keys.sessionNamingMode),
           let naming = SessionNamingMode(rawValue: rawSessionNaming) {
            self.sessionNamingMode = naming
        } else {
            self.sessionNamingMode = .none
        }

        self.customSessionName = defaults.string(forKey: Keys.customSessionName) ?? ""
        self.appendSystemPrompt = defaults.string(forKey: Keys.appendSystemPrompt) ?? ""
        self.customAgentName = defaults.string(forKey: Keys.customAgentName) ?? ""
        self.openInClaudeDesktop = Self.bool(
            in: defaults,
            key: Keys.openInClaudeDesktop,
            defaultValue: false
        )
        self.profileSortOrder = defaults.stringArray(forKey: Keys.profileSortOrder) ?? []

        if let rulesData = defaults.data(forKey: Keys.workspaceRules),
           let decodedRules = try? JSONDecoder().decode([String: WorkspaceRule].self, from: rulesData) {
            var normalizedRules: [String: WorkspaceRule] = [:]
            for (key, var rule) in decodedRules where !rule.isEmptyCustomization {
                let normalizedKey = Self.normalizeDirectoryPath(rule.folderPath.isEmpty ? key : rule.folderPath)
                guard !normalizedKey.isEmpty else { continue }
                rule.folderPath = normalizedKey
                normalizedRules[normalizedKey] = rule
            }
            self.workspaceRules = normalizedRules
        } else {
            self.workspaceRules = [:]
        }

        refreshLaunchAtLoginStatus()
    }

    public var allPresets: [LaunchPreset] {
        LaunchPreset.builtInPresets + customPresets
    }

    public func applyPreset(_ preset: LaunchPreset) {
        permissionMode = preset.permissionMode
        modelChoice = preset.modelChoice
        customModelName = preset.customModelName
        effortLevel = preset.effortLevel
        sessionMode = preset.sessionMode
        remoteControlMode = preset.remoteControlMode
        safeModeOnLaunch = preset.safeMode
        bareModeOnLaunch = preset.bareMode
        worktreeOnLaunch = preset.useWorktree
        autoCompactMode = preset.autoCompactMode
        openInClaudeDesktop = preset.openInDesktop
    }

    @discardableResult
    public func saveCurrentAsPreset(name: String, iconSymbol: String = "star.fill") -> LaunchPreset? {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else { return nil }

        let trimmedCustomModel = customModelName.trimmingCharacters(in: .whitespacesAndNewlines)
        let modelSummary = (modelChoice == .custom && !trimmedCustomModel.isEmpty)
            ? trimmedCustomModel
            : modelChoice.shortLabel
        let parts = [
            permissionMode.shortLabel,
            modelSummary,
            effortLevel == .defaultEffort ? nil : "\(effortLevel.shortLabel) effort",
            sessionMode.shortLabel
        ].compactMap { $0 }

        let preset = LaunchPreset(
            id: "custom.\(UUID().uuidString)",
            name: trimmedName,
            subtitle: parts.joined(separator: " · "),
            iconSymbol: iconSymbol,
            isBuiltIn: false,
            permissionMode: permissionMode,
            modelChoice: modelChoice,
            customModelName: trimmedCustomModel,
            effortLevel: effortLevel,
            sessionMode: sessionMode,
            remoteControlMode: remoteControlMode,
            safeMode: safeModeOnLaunch,
            bareMode: bareModeOnLaunch,
            useWorktree: worktreeOnLaunch,
            autoCompactMode: autoCompactMode,
            openInDesktop: openInClaudeDesktop
        )
        customPresets.append(preset)
        return preset
    }

    public func deleteCustomPreset(id: String) {
        customPresets.removeAll { $0.id == id && !$0.isBuiltIn }
    }

    public func resetLaunchControlsToDefaults() {
        permissionMode = .bypassPermissions
        modelChoice = .defaultModel
        customModelName = ""
        fallbackModelName = ""
        effortLevel = .defaultEffort
        sessionMode = .newSession
        forkSessionOnResume = false
        remoteControlMode = .followConfig
        chromeMode = .defaultMode
        connectIDEOnLaunch = false
        safeModeOnLaunch = false
        bareModeOnLaunch = false
        verboseOnLaunch = false
        worktreeOnLaunch = false
        autoCompactMode = .defaultMode
        sessionNamingMode = .none
        customSessionName = ""
        appendSystemPrompt = ""
        customAgentName = ""
        openInClaudeDesktop = false
        additionalClaudeFlags = ""
    }

    public func togglePinnedWorkingDirectory(_ path: String) {
        let normalized = Self.normalizeDirectoryPath(path)
        guard !normalized.isEmpty else { return }

        if isWorkingDirectoryPinned(normalized) {
            removePinnedWorkingDirectory(normalized)
        } else {
            pinnedWorkingDirectoryPaths.append(normalized)
        }
    }

    public func isWorkingDirectoryPinned(_ path: String) -> Bool {
        let normalized = Self.normalizeDirectoryPath(path)
        guard !normalized.isEmpty else { return false }
        return pinnedWorkingDirectoryPaths.contains { Self.normalizeDirectoryPath($0) == normalized }
    }

    public func removePinnedWorkingDirectory(_ path: String) {
        let normalized = Self.normalizeDirectoryPath(path)
        pinnedWorkingDirectoryPaths.removeAll { entry in
            entry == path || (!normalized.isEmpty && Self.normalizeDirectoryPath(entry) == normalized)
        }
    }

    public func clearRecentWorkingDirectories() {
        recentWorkingDirectoryPaths = []
    }

    public func override(for profileName: String) -> ProfileLaunchOverride? {
        guard let entry = profileOverrides[profileName], !entry.isEmpty else {
            return nil
        }
        return entry
    }

    public func setOverride(_ override: ProfileLaunchOverride?, for profileName: String) {
        guard var override, !override.isEmpty else {
            profileOverrides.removeValue(forKey: profileName)
            return
        }
        override.profileName = profileName
        if let rawDir = override.workingDirectoryPath {
            let normalized = Self.normalizeDirectoryPath(rawDir)
            override.workingDirectoryPath = normalized.isEmpty ? nil : normalized
        }
        if let rawDisplay = override.customDisplayName {
            let trimmed = rawDisplay.trimmingCharacters(in: .whitespacesAndNewlines)
            override.customDisplayName = trimmed.isEmpty ? nil : trimmed
        }
        if let rawSymbol = override.customIconSymbol {
            let trimmed = rawSymbol.trimmingCharacters(in: .whitespacesAndNewlines)
            override.customIconSymbol = trimmed.isEmpty ? nil : trimmed
        }
        if let rawPresetID = override.defaultPresetID {
            let trimmed = rawPresetID.trimmingCharacters(in: .whitespacesAndNewlines)
            override.defaultPresetID = trimmed.isEmpty ? nil : trimmed
        }
        if override.isEmpty {
            profileOverrides.removeValue(forKey: profileName)
        } else {
            profileOverrides[profileName] = override
        }
    }

    public func workspaceRule(for folderPath: String) -> WorkspaceRule? {
        let normalized = Self.normalizeDirectoryPath(folderPath)
        guard !normalized.isEmpty,
              let rule = workspaceRules[normalized],
              !rule.isEmptyCustomization else {
            return nil
        }
        return rule
    }

    public func setWorkspaceRule(_ rule: WorkspaceRule?, for folderPath: String) {
        let normalized = Self.normalizeDirectoryPath(folderPath)
        guard !normalized.isEmpty else { return }
        guard var updated = rule else {
            workspaceRules.removeValue(forKey: normalized)
            return
        }

        updated.folderPath = normalized
        if let label = updated.customLabel {
            let trimmed = label.trimmingCharacters(in: .whitespacesAndNewlines)
            updated.customLabel = trimmed.isEmpty ? nil : trimmed
        }
        if let profile = updated.preferredProfileName {
            let trimmed = profile.trimmingCharacters(in: .whitespacesAndNewlines)
            updated.preferredProfileName = trimmed.isEmpty ? nil : trimmed
        }
        if let presetID = updated.preferredPresetID {
            let trimmed = presetID.trimmingCharacters(in: .whitespacesAndNewlines)
            updated.preferredPresetID = trimmed.isEmpty ? nil : trimmed
        }

        var seenDirs: Set<String> = []
        var cleanDirs: [String] = []
        for rawDir in updated.additionalDirectories {
            let normalizedExtra = Self.normalizeDirectoryPath(rawDir)
            if !normalizedExtra.isEmpty && seenDirs.insert(normalizedExtra).inserted {
                cleanDirs.append(normalizedExtra)
            }
        }
        updated.additionalDirectories = cleanDirs

        if updated.isEmptyCustomization {
            workspaceRules.removeValue(forKey: normalized)
        } else {
            workspaceRules[normalized] = updated
        }
    }

    public func moveProfileInOrder(
        named profileName: String,
        direction: Int,
        allProfileNames: [String]
    ) {
        guard direction != 0 else { return }
        let knownSet = Set(allProfileNames)
        var ordered: [String] = []
        var seen: Set<String> = []

        for existing in profileSortOrder where knownSet.contains(existing) && seen.insert(existing).inserted {
            ordered.append(existing)
        }
        for name in allProfileNames where seen.insert(name).inserted {
            ordered.append(name)
        }

        guard let currentIndex = ordered.firstIndex(of: profileName) else { return }
        let step = direction < 0 ? -1 : 1
        let targetIndex = currentIndex + step
        if targetIndex >= 0 && targetIndex < ordered.count {
            ordered.swapAt(currentIndex, targetIndex)
        }
        let trailingUnknown = profileSortOrder.filter { !seen.contains($0) }
        profileSortOrder = ordered + trailingUnknown
    }

    public func displayName(for profile: AccountProfile) -> String {
        if let custom = override(for: profile.name)?.customDisplayName?.trimmingCharacters(in: .whitespacesAndNewlines),
           !custom.isEmpty {
            return custom
        }
        return profile.displayTitle
    }

    public func shortBadgeLabel(for profile: AccountProfile) -> String {
        if let custom = override(for: profile.name)?.customDisplayName?.trimmingCharacters(in: .whitespacesAndNewlines),
           !custom.isEmpty {
            return custom
        }
        return profile.name
    }

    public func exportPortableConfigurationData() throws -> Data {
        let payload = PortableAppConfiguration(
            formatVersion: PortableAppConfiguration.currentFormatVersion,
            menuBarStyleMode: menuBarStyleMode,
            badgeMode: badgeMode,
            preferredTerminal: preferredTerminal,
            usageDisplayMode: usageDisplayMode,
            popoverCardDensity: popoverCardDensity,
            popoverDefaultTab: popoverDefaultTab,
            showMenuBarStatusDot: showMenuBarStatusDot,
            preserveAuthEnvironment: preserveAuthEnvironment,
            globalHotKeysEnabled: globalHotKeysEnabled,
            showSwitchNotifications: showSwitchNotifications,
            includeDefaultClaudeProfile: includeDefaultClaudeProfile,
            syncGlobalConfigEnabled: syncGlobalConfigEnabled,
            syncClaudeMD: syncClaudeMD,
            syncSettingsJSON: syncSettingsJSON,
            syncCommandsDir: syncCommandsDir,
            syncAgentsDir: syncAgentsDir,
            syncSkillsDir: syncSkillsDir,
            permissionMode: permissionMode,
            modelChoice: modelChoice,
            customModelName: customModelName,
            fallbackModelName: fallbackModelName,
            effortLevel: effortLevel,
            sessionMode: sessionMode,
            forkSessionOnResume: forkSessionOnResume,
            remoteControlMode: remoteControlMode,
            chromeMode: chromeMode,
            connectIDEOnLaunch: connectIDEOnLaunch,
            safeModeOnLaunch: safeModeOnLaunch,
            bareModeOnLaunch: bareModeOnLaunch,
            verboseOnLaunch: verboseOnLaunch,
            worktreeOnLaunch: worktreeOnLaunch,
            autoCompactMode: autoCompactMode,
            sessionNamingMode: sessionNamingMode,
            customSessionName: customSessionName,
            appendSystemPrompt: appendSystemPrompt,
            customAgentName: customAgentName,
            openInClaudeDesktop: openInClaudeDesktop,
            additionalClaudeFlags: additionalClaudeFlags,
            pinnedWorkingDirectoryPaths: pinnedWorkingDirectoryPaths,
            customPresets: customPresets,
            profileOverrides: profileOverrides,
            profileSortOrder: profileSortOrder,
            workspaceRules: workspaceRules
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(payload)
    }

    public func importPortableConfigurationData(_ data: Data) throws {
        let decoder = JSONDecoder()
        let config = try decoder.decode(PortableAppConfiguration.self, from: data)
        guard config.formatVersion == PortableAppConfiguration.currentFormatVersion else {
            throw PortableConfigurationError.unsupportedFormatVersion(config.formatVersion)
        }

        menuBarStyleMode = config.menuBarStyleMode
        badgeMode = config.badgeMode
        preferredTerminal = config.preferredTerminal
        usageDisplayMode = config.usageDisplayMode
        popoverCardDensity = config.popoverCardDensity
        popoverDefaultTab = config.popoverDefaultTab
        showMenuBarStatusDot = config.showMenuBarStatusDot
        preserveAuthEnvironment = config.preserveAuthEnvironment
        globalHotKeysEnabled = config.globalHotKeysEnabled
        showSwitchNotifications = config.showSwitchNotifications
        includeDefaultClaudeProfile = config.includeDefaultClaudeProfile
        syncGlobalConfigEnabled = config.syncGlobalConfigEnabled
        syncClaudeMD = config.syncClaudeMD
        syncSettingsJSON = config.syncSettingsJSON
        syncCommandsDir = config.syncCommandsDir
        syncAgentsDir = config.syncAgentsDir
        syncSkillsDir = config.syncSkillsDir
        permissionMode = config.permissionMode
        modelChoice = config.modelChoice
        customModelName = config.customModelName
        fallbackModelName = config.fallbackModelName
        effortLevel = config.effortLevel
        sessionMode = config.sessionMode
        forkSessionOnResume = config.forkSessionOnResume
        remoteControlMode = config.remoteControlMode
        chromeMode = config.chromeMode
        connectIDEOnLaunch = config.connectIDEOnLaunch
        safeModeOnLaunch = config.safeModeOnLaunch
        bareModeOnLaunch = config.bareModeOnLaunch
        verboseOnLaunch = config.verboseOnLaunch
        worktreeOnLaunch = config.worktreeOnLaunch
        autoCompactMode = config.autoCompactMode
        sessionNamingMode = config.sessionNamingMode
        customSessionName = config.customSessionName
        appendSystemPrompt = config.appendSystemPrompt
        customAgentName = config.customAgentName
        openInClaudeDesktop = config.openInClaudeDesktop
        additionalClaudeFlags = config.additionalClaudeFlags

        var seenPinned: Set<String> = []
        var cleanPinned: [String] = []
        for path in config.pinnedWorkingDirectoryPaths {
            let normalized = Self.normalizeDirectoryPath(path)
            if !normalized.isEmpty && seenPinned.insert(normalized).inserted {
                cleanPinned.append(normalized)
            }
        }
        pinnedWorkingDirectoryPaths = cleanPinned

        customPresets = config.customPresets.filter { !$0.isBuiltIn }

        var cleanOverrides: [String: ProfileLaunchOverride] = [:]
        for (name, var override) in config.profileOverrides {
            override.profileName = name
            if let rawDir = override.workingDirectoryPath {
                let normalized = Self.normalizeDirectoryPath(rawDir)
                override.workingDirectoryPath = normalized.isEmpty ? nil : normalized
            }
            if !override.isEmpty {
                cleanOverrides[name] = override
            }
        }
        profileOverrides = cleanOverrides

        profileSortOrder = config.profileSortOrder

        var cleanRules: [String: WorkspaceRule] = [:]
        for (key, var rule) in config.workspaceRules {
            let normalizedKey = Self.normalizeDirectoryPath(rule.folderPath.isEmpty ? key : rule.folderPath)
            guard !normalizedKey.isEmpty else { continue }
            rule.folderPath = normalizedKey
            var seenAdd: Set<String> = []
            rule.additionalDirectories = rule.additionalDirectories
                .map(Self.normalizeDirectoryPath)
                .filter { !$0.isEmpty && seenAdd.insert($0).inserted }
            if !rule.isEmptyCustomization {
                cleanRules[normalizedKey] = rule
            }
        }
        workspaceRules = cleanRules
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
