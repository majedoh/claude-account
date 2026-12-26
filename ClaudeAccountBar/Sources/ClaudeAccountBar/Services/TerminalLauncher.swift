import AppKit
import Foundation

public struct AddAccountOptions: Sendable, Equatable {
    public var email: String?
    public var sso: Bool
    public var console: Bool

    public init(email: String? = nil, sso: Bool = false, console: Bool = false) {
        self.email = email
        self.sso = sso
        self.console = console
    }
}

public struct ClaudeLaunchConfiguration: Sendable, Equatable {
    public var workingDirectory: URL?
    public var dangerouslySkipPermissions: Bool
    public var continueLastSession: Bool
    public var additionalFlags: [String]
    public var targetKind: ProfileStorageKind
    public var realClaudeURL: URL?
    public var permissionMode: ClaudePermissionMode?
    public var modelFlag: String?
    public var fallbackModelFlag: String?
    public var effortLevel: ClaudeEffortLevel
    public var sessionMode: ClaudeSessionMode?
    public var forkSession: Bool
    public var remoteControlMode: RemoteControlLaunchMode
    public var chromeMode: ChromeIntegrationMode
    public var connectIDE: Bool
    public var safeMode: Bool
    public var bareMode: Bool
    public var verbose: Bool
    public var useWorktree: Bool
    public var prependRealClaudeDirToPathForDefault: Bool
    public var resumeSessionID: String?
    public var autoCompactMode: AutoCompactMode
    public var sessionName: String?
    public var appendSystemPrompt: String?
    public var agentName: String?
    public var additionalDirectories: [String]
    public var openInDesktop: Bool

    public init(
        workingDirectory: URL? = nil,
        dangerouslySkipPermissions: Bool = false,
        continueLastSession: Bool = false,
        additionalFlags: [String] = [],
        targetKind: ProfileStorageKind = .managed,
        realClaudeURL: URL? = nil,
        permissionMode: ClaudePermissionMode? = nil,
        modelFlag: String? = nil,
        fallbackModelFlag: String? = nil,
        effortLevel: ClaudeEffortLevel = .defaultEffort,
        sessionMode: ClaudeSessionMode? = nil,
        forkSession: Bool = false,
        remoteControlMode: RemoteControlLaunchMode = .followConfig,
        chromeMode: ChromeIntegrationMode = .defaultMode,
        connectIDE: Bool = false,
        safeMode: Bool = false,
        bareMode: Bool = false,
        verbose: Bool = false,
        useWorktree: Bool = false,
        prependRealClaudeDirToPathForDefault: Bool = false,
        resumeSessionID: String? = nil,
        autoCompactMode: AutoCompactMode = .defaultMode,
        sessionName: String? = nil,
        appendSystemPrompt: String? = nil,
        agentName: String? = nil,
        additionalDirectories: [String] = [],
        openInDesktop: Bool = false
    ) {
        self.workingDirectory = workingDirectory
        self.dangerouslySkipPermissions = dangerouslySkipPermissions
        self.continueLastSession = continueLastSession
        self.additionalFlags = additionalFlags
        self.targetKind = targetKind
        self.realClaudeURL = realClaudeURL
        self.permissionMode = permissionMode
        self.modelFlag = modelFlag
        self.fallbackModelFlag = fallbackModelFlag
        self.effortLevel = effortLevel
        self.sessionMode = sessionMode
        self.forkSession = forkSession
        self.remoteControlMode = remoteControlMode
        self.chromeMode = chromeMode
        self.connectIDE = connectIDE
        self.safeMode = safeMode
        self.bareMode = bareMode
        self.verbose = verbose
        self.useWorktree = useWorktree
        self.prependRealClaudeDirToPathForDefault = prependRealClaudeDirToPathForDefault
        self.resumeSessionID = resumeSessionID
        self.autoCompactMode = autoCompactMode
        self.sessionName = sessionName
        self.appendSystemPrompt = appendSystemPrompt
        self.agentName = agentName
        self.additionalDirectories = additionalDirectories
        self.openInDesktop = openInDesktop
    }
}

public enum ClaudeMaintenanceAction: String, Sendable, Equatable {
    case update
    case doctor

    public var displayName: String {
        switch self {
        case .update:
            return "Update Claude Code"
        case .doctor:
            return "Run Claude Doctor"
        }
    }
}

public enum TerminalLaunchError: Error, LocalizedError, Sendable, Equatable {
    case invalidEmail(String)
    case invalidFlag(String)
    case invalidSessionIdentifier(String)
    case invalidArgumentValue(String)
    case workingDirectoryNotFound(String)
    case terminalLaunchFailed(String)

    public var errorDescription: String? {
        switch self {
        case .invalidEmail(let value):
            return "Invalid email address '\(value)'. Email addresses cannot contain spaces, control characters, or shell metacharacters."
        case .invalidFlag(let flag):
            return "Invalid Claude CLI flag '\(flag)'. Only ASCII letters, numbers, and . _ = : / @ - characters are allowed."
        case .invalidSessionIdentifier(let sessionID):
            return "Invalid Claude session identifier '\(sessionID)'. Use 1–128 ASCII letters, numbers, underscores, or hyphens (cannot start with '-')."
        case .invalidArgumentValue(let value):
            return "Invalid launch argument '\(value)'. Newlines and control characters are not allowed."
        case .workingDirectoryNotFound(let path):
            return "Working directory does not exist or is not a folder: \(path)"
        case .terminalLaunchFailed(let reason):
            return "Failed to launch terminal: \(reason)"
        }
    }
}

public struct TerminalLauncher: Sendable {
    private static let forbiddenEmailCharacters = CharacterSet(
        charactersIn: ";|&$`\\\"'<>(){}[]*?~!#^"
    ).union(.whitespacesAndNewlines).union(.controlCharacters)

    private let runner: any SubprocessRunning

    public init(runner: any SubprocessRunning = SubprocessRunner()) {
        self.runner = runner
    }

    public func isInstalled(_ terminal: PreferredTerminal) -> Bool {
        terminal.bundleIdentifiers.contains { bundleID in
            NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) != nil
        }
    }

    public static func parseAdditionalFlags(_ raw: String) throws -> [String] {
        guard raw.rangeOfCharacter(from: .newlines) == nil else {
            throw TerminalLaunchError.invalidFlag(raw)
        }
        for scalar in raw.unicodeScalars {
            if CharacterSet.controlCharacters.contains(scalar) && scalar.value != 0x09 {
                throw TerminalLaunchError.invalidFlag(raw)
            }
        }

        let tokens = raw
            .split(whereSeparator: { $0 == " " || $0 == "\t" })
            .map(String.init)

        for token in tokens {
            try validateFlagToken(token)
        }
        return tokens
    }

    public static func buildClaudeCommandLine(
        paths: ClaudeAccountPaths,
        isShimInPath: Bool,
        configuration: ClaudeLaunchConfiguration
    ) throws -> String {
        try validateWorkingDirectory(configuration.workingDirectory)
        let validatedFlags = try validatedClaudeArguments(configuration: configuration)
        let formattedFlags = validatedFlags.map(formatShellArgument)

        if configuration.targetKind == .systemDefault {
            let claudeURL = try validateRealClaudeExecutable(configuration.realClaudeURL)
            var prefix = "unset CLAUDE_CONFIG_DIR CLAUDE_SECURESTORAGE_CONFIG_DIR; "
            if configuration.prependRealClaudeDirToPathForDefault {
                let realDir = claudeURL.deletingLastPathComponent().path
                prefix += "export PATH=\(posixSingleQuote(realDir)):\"$PATH\"; "
            }
            if let workingDirectory = configuration.workingDirectory {
                prefix += "cd \(posixSingleQuote(workingDirectory.path)) && "
            }
            let commandTokens = [posixSingleQuote(claudeURL.path)] + formattedFlags
            return prefix + commandTokens.joined(separator: " ")
        }

        try validateExecutablePath(paths.shimURL.path)

        var prefix = ""
        if !isShimInPath {
            prefix += "export PATH=\(posixSingleQuote(paths.shimDirURL.path)):\"$PATH\"; "
        }
        if let workingDirectory = configuration.workingDirectory {
            prefix += "cd \(posixSingleQuote(workingDirectory.path)) && "
        }

        let commandTokens = [posixSingleQuote(paths.shimURL.path)] + formattedFlags
        return prefix + commandTokens.joined(separator: " ")
    }

    public static func buildMaintenanceCommandLine(
        action: ClaudeMaintenanceAction,
        realClaudeURL: URL?
    ) throws -> String {
        let claudeURL = try validateRealClaudeExecutable(realClaudeURL)
        let realDir = claudeURL.deletingLastPathComponent().path
        return "unset CLAUDE_CONFIG_DIR CLAUDE_SECURESTORAGE_CONFIG_DIR; export PATH=\(posixSingleQuote(realDir)):\"$PATH\"; \(posixSingleQuote(claudeURL.path)) \(action.rawValue)"
    }

    public static func buildGhosttyArguments(
        paths: ClaudeAccountPaths,
        configuration: ClaudeLaunchConfiguration
    ) throws -> [String] {
        try validateWorkingDirectory(configuration.workingDirectory)
        let validatedFlags = try validatedClaudeArguments(configuration: configuration)

        if configuration.targetKind == .systemDefault {
            let claudeURL = try validateRealClaudeExecutable(configuration.realClaudeURL)
            var arguments: [String] = []
            if let workingDirectory = configuration.workingDirectory {
                arguments.append("--working-directory=\(workingDirectory.path)")
            }
            arguments.append(contentsOf: [
                "-e",
                "/usr/bin/env",
                "-u",
                "CLAUDE_CONFIG_DIR",
                "-u",
                "CLAUDE_SECURESTORAGE_CONFIG_DIR",
                claudeURL.path
            ])
            arguments.append(contentsOf: validatedFlags)
            return arguments
        }

        try validateExecutablePath(paths.shimURL.path)

        var arguments: [String] = []
        if let workingDirectory = configuration.workingDirectory {
            arguments.append("--working-directory=\(workingDirectory.path)")
        }
        arguments.append("-e")
        arguments.append(paths.shimURL.path)
        arguments.append(contentsOf: validatedFlags)
        return arguments
    }

    public func launchAddAccount(
        profileName: String,
        options: AddAccountOptions = AddAccountOptions(),
        terminal: PreferredTerminal,
        paths: ClaudeAccountPaths,
        isShimInPath: Bool
    ) async throws {
        let validatedName = try ProfileNameValidator.validate(profileName)
        let validatedEmail = try Self.validateEmail(options.email)

        var arguments = ["account", "add", validatedName]
        if let validatedEmail {
            arguments.append(contentsOf: ["--email", validatedEmail])
        }
        if options.sso {
            arguments.append("--sso")
        }
        if options.console {
            arguments.append("--console")
        }

        let executablePath = resolveAddAccountExecutable(paths: paths, isShimInPath: isShimInPath)
        try await launch(executablePath: executablePath, arguments: arguments, terminal: terminal)
    }

    public func launchClaudeSession(
        terminal: PreferredTerminal,
        paths: ClaudeAccountPaths,
        isShimInPath: Bool,
        configuration: ClaudeLaunchConfiguration = ClaudeLaunchConfiguration()
    ) async throws {
        let commandLine = try Self.buildClaudeCommandLine(
            paths: paths,
            isShimInPath: isShimInPath,
            configuration: configuration
        )
        let ghosttyArguments = try Self.buildGhosttyArguments(
            paths: paths,
            configuration: configuration
        )
        try await dispatchTerminalLaunch(
            terminal: terminal,
            commandLine: commandLine,
            ghosttyArguments: ghosttyArguments
        )
    }

    public func launchMaintenanceAction(
        _ action: ClaudeMaintenanceAction,
        terminal: PreferredTerminal,
        realClaudeURL: URL?
    ) async throws {
        let claudeURL = try Self.validateRealClaudeExecutable(realClaudeURL)
        let commandLine = try Self.buildMaintenanceCommandLine(action: action, realClaudeURL: claudeURL)
        let ghosttyArguments = [
            "-e",
            "/usr/bin/env",
            "-u",
            "CLAUDE_CONFIG_DIR",
            "-u",
            "CLAUDE_SECURESTORAGE_CONFIG_DIR",
            claudeURL.path,
            action.rawValue
        ]
        try await dispatchTerminalLaunch(
            terminal: terminal,
            commandLine: commandLine,
            ghosttyArguments: ghosttyArguments
        )
    }

    private func resolveAddAccountExecutable(paths: ClaudeAccountPaths, isShimInPath: Bool) -> String {
        let fm = FileManager.default
        if fm.isExecutableFile(atPath: paths.shimURL.path) {
            return paths.shimURL.path
        }
        if fm.isExecutableFile(atPath: paths.defaultManagerURL.path) {
            return paths.defaultManagerURL.path
        }
        return isShimInPath ? paths.shimURL.path : paths.defaultManagerURL.path
    }

    private func launch(
        executablePath: String,
        arguments: [String],
        terminal: PreferredTerminal
    ) async throws {
        try Self.validateExecutablePath(executablePath)
        let commandLine = Self.buildPOSIXCommandLine(executablePath: executablePath, arguments: arguments)
        let ghosttyArguments = ["-e", executablePath] + arguments
        try await dispatchTerminalLaunch(
            terminal: terminal,
            commandLine: commandLine,
            ghosttyArguments: ghosttyArguments
        )
    }

    private func dispatchTerminalLaunch(
        terminal: PreferredTerminal,
        commandLine: String,
        ghosttyArguments: [String]
    ) async throws {
        let resolvedTerminal = isInstalled(terminal) ? terminal : .terminalApp
        switch resolvedTerminal {
        case .terminalApp:
            try await launchInTerminalApp(commandLine: commandLine)
        case .iterm2:
            try await launchInITerm2(commandLine: commandLine)
        case .ghostty:
            try await runLauncherCommand(
                executableURL: URL(fileURLWithPath: "/usr/bin/open"),
                arguments: ["-na", "Ghostty", "--args"] + ghosttyArguments
            )
        case .warp:
            try await launchInWarp(commandLine: commandLine)
        }
    }

    private func launchInTerminalApp(commandLine: String) async throws {
        let escaped = Self.escapeForAppleScriptString(commandLine)
        let script = """
        tell application "Terminal"
            do script "\(escaped)"
            activate
        end tell
        """
        try await runLauncherCommand(
            executableURL: URL(fileURLWithPath: "/usr/bin/osascript"),
            arguments: ["-e", script]
        )
    }

    private func launchInITerm2(commandLine: String) async throws {
        let escaped = Self.escapeForAppleScriptString(commandLine)
        let script = """
        tell application id "com.googlecode.iterm2"
            activate
            if (count of windows) = 0 then
                set targetWindow to (create window with default profile)
                tell current session of targetWindow
                    write text "\(escaped)"
                end tell
            else
                tell current window
                    set targetTab to (create tab with default profile)
                    tell current session of targetTab
                        write text "\(escaped)"
                    end tell
                end tell
            end if
        end tell
        """
        try await runLauncherCommand(
            executableURL: URL(fileURLWithPath: "/usr/bin/osascript"),
            arguments: ["-e", script]
        )
    }

    private func launchInWarp(commandLine: String) async throws {
        let scriptURL = try writeWarpCommandScript(commandLine: commandLine)
        do {
            try await runLauncherCommand(
                executableURL: URL(fileURLWithPath: "/usr/bin/open"),
                arguments: ["-a", "Warp", scriptURL.path]
            )
        } catch {
            try? FileManager.default.removeItem(at: scriptURL)
            throw error
        }
    }

    private func runLauncherCommand(executableURL: URL, arguments: [String]) async throws {
        let command = SubprocessCommand(
            executableURL: executableURL,
            arguments: arguments,
            timeout: .seconds(10)
        )
        do {
            let result = try await runner.run(command)
            guard result.succeeded else {
                let message = result.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
                throw TerminalLaunchError.terminalLaunchFailed(
                    message.isEmpty ? "Process exited with status \(result.exitCode)." : message
                )
            }
        } catch let error as TerminalLaunchError {
            throw error
        } catch {
            throw TerminalLaunchError.terminalLaunchFailed(error.localizedDescription)
        }
    }

    private func writeWarpCommandScript(commandLine: String) throws -> URL {
        let scriptURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("claude-account-\(UUID().uuidString).command", isDirectory: false)
        let contents = """
        #!/bin/zsh
        \(commandLine)
        status=$?
        rm -f -- "$0"
        if [ "$status" -ne 0 ]; then
          echo ""
          echo "Command exited with status $status."
        fi
        exec "${SHELL:-/bin/zsh}" -l
        """
        let data = Data(contents.utf8)
        let created = FileManager.default.createFile(
            atPath: scriptURL.path,
            contents: data,
            attributes: [.posixPermissions: NSNumber(value: 0o700)]
        )
        guard created else {
            throw TerminalLaunchError.terminalLaunchFailed("Could not create temporary launcher script for Warp.")
        }
        try FileManager.default.setAttributes([.posixPermissions: NSNumber(value: 0o700)], ofItemAtPath: scriptURL.path)
        return scriptURL
    }

    internal static func validateLaunchArguments(_ configuration: ClaudeLaunchConfiguration) throws {
        try validateWorkingDirectory(configuration.workingDirectory)
        _ = try validatedClaudeArguments(configuration: configuration)
    }

    private static func validateWorkingDirectory(_ workingDirectory: URL?) throws {
        guard let workingDirectory else { return }
        guard workingDirectory.path.rangeOfCharacter(from: .controlCharacters) == nil else {
            throw TerminalLaunchError.workingDirectoryNotFound(workingDirectory.path)
        }
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: workingDirectory.path, isDirectory: &isDirectory),
              isDirectory.boolValue else {
            throw TerminalLaunchError.workingDirectoryNotFound(workingDirectory.path)
        }
    }

    private static func validatedClaudeArguments(configuration: ClaudeLaunchConfiguration) throws -> [String] {
        var flags: [String] = []

        if let permissionMode = configuration.permissionMode {
            flags.append(contentsOf: permissionMode.cliArguments)
        } else if configuration.dangerouslySkipPermissions {
            flags.append("--dangerously-skip-permissions")
        }

        if let rawModel = configuration.modelFlag?.trimmingCharacters(in: .whitespacesAndNewlines),
           !rawModel.isEmpty {
            try validateFlagToken(rawModel)
            flags.append(contentsOf: ["--model", rawModel])
        }

        if let rawFallback = configuration.fallbackModelFlag?.trimmingCharacters(in: .whitespacesAndNewlines),
           !rawFallback.isEmpty {
            try validateFlagToken(rawFallback)
            flags.append(contentsOf: ["--fallback-model", rawFallback])
        }

        if let effortValue = configuration.effortLevel.cliValue {
            flags.append(contentsOf: ["--effort", effortValue])
        }

        flags.append(contentsOf: configuration.autoCompactMode.cliArguments)

        let effectiveSessionMode = configuration.sessionMode
            ?? (configuration.continueLastSession ? .continueLast : .newSession)
        if let rawSessionID = configuration.resumeSessionID {
            guard RecentClaudeSession.isValidSessionIdentifier(rawSessionID) else {
                throw TerminalLaunchError.invalidSessionIdentifier(rawSessionID)
            }
            flags.append(contentsOf: ["--resume", rawSessionID])
            if configuration.forkSession {
                flags.append("--fork-session")
            }
        } else {
            flags.append(contentsOf: effectiveSessionMode.cliArguments)
            if configuration.forkSession && (effectiveSessionMode == .continueLast || effectiveSessionMode == .resumePicker) {
                flags.append("--fork-session")
            }
        }

        if let cleanName = try validateSingleLineArgumentValue(configuration.sessionName) {
            flags.append(contentsOf: ["--name", cleanName])
        }

        if let cleanAgent = try validateAgentName(configuration.agentName) {
            flags.append(contentsOf: ["--agent", cleanAgent])
        }

        if let cleanPrompt = try validateSingleLineArgumentValue(configuration.appendSystemPrompt) {
            flags.append(contentsOf: ["--append-system-prompt", cleanPrompt])
        }

        for rawDirectory in configuration.additionalDirectories {
            if let validatedDir = try validateAdditionalDirectory(rawDirectory) {
                flags.append(contentsOf: ["--add-dir", validatedDir])
            }
        }

        switch configuration.remoteControlMode {
        case .followConfig:
            break
        case .forceOff:
            flags.append(contentsOf: ["--settings", #"{"remoteControlAtStartup":false}"#])
        case .forceOn:
            flags.append("--remote-control")
        }

        flags.append(contentsOf: configuration.chromeMode.cliArguments)
        if configuration.connectIDE {
            flags.append("--ide")
        }
        if configuration.safeMode {
            flags.append("--safe-mode")
        }
        if configuration.bareMode {
            flags.append("--bare")
        }
        if configuration.verbose {
            flags.append("--verbose")
        }
        if configuration.useWorktree {
            flags.append("--worktree")
        }
        if configuration.openInDesktop {
            flags.append("--desktop")
        }

        for flag in configuration.additionalFlags {
            try validateFlagToken(flag)
            flags.append(flag)
        }
        return flags
    }

    private static func validateSingleLineArgumentValue(_ rawValue: String?) throws -> String? {
        guard let rawValue else { return nil }
        if rawValue.rangeOfCharacter(from: .newlines) != nil ||
            rawValue.rangeOfCharacter(from: .controlCharacters) != nil {
            throw TerminalLaunchError.invalidArgumentValue(rawValue)
        }
        let trimmed = rawValue.trimmingCharacters(in: CharacterSet(charactersIn: " "))
        return trimmed.isEmpty ? nil : trimmed
    }

    private static func validateAgentName(_ rawValue: String?) throws -> String? {
        guard let cleaned = try validateSingleLineArgumentValue(rawValue) else {
            return nil
        }
        guard !cleaned.hasPrefix("-"), isSimpleSafeShellToken(cleaned) else {
            throw TerminalLaunchError.invalidFlag(cleaned)
        }
        return cleaned
    }

    private static func validateAdditionalDirectory(_ rawDirectory: String) throws -> String? {
        if rawDirectory.rangeOfCharacter(from: .newlines) != nil ||
            rawDirectory.rangeOfCharacter(from: .controlCharacters) != nil {
            throw TerminalLaunchError.invalidArgumentValue(rawDirectory)
        }
        let trimmed = rawDirectory.trimmingCharacters(in: CharacterSet(charactersIn: " \t"))
        guard !trimmed.isEmpty else {
            return nil
        }
        let expanded = (trimmed as NSString).expandingTildeInPath
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: expanded, isDirectory: &isDirectory),
              isDirectory.boolValue else {
            throw TerminalLaunchError.workingDirectoryNotFound(expanded)
        }
        return expanded
    }

    private static func validateFlagToken(_ token: String) throws {
        guard isSimpleSafeShellToken(token) else {
            throw TerminalLaunchError.invalidFlag(token)
        }
    }

    private static func isSimpleSafeShellToken(_ token: String) -> Bool {
        guard !token.isEmpty else {
            return false
        }
        for scalar in token.unicodeScalars {
            let value = scalar.value
            let isAllowed = (0x30...0x39).contains(value)
                || (0x41...0x5A).contains(value)
                || (0x61...0x7A).contains(value)
                || value == 0x2E // .
                || value == 0x5F // _
                || value == 0x3D // =
                || value == 0x3A // :
                || value == 0x2F // /
                || value == 0x40 // @
                || value == 0x2D // -
            if !isAllowed {
                return false
            }
        }
        return true
    }

    private static func formatShellArgument(_ token: String) -> String {
        isSimpleSafeShellToken(token) ? token : posixSingleQuote(token)
    }

    private static func validateEmail(_ rawEmail: String?) throws -> String? {
        guard let rawEmail, !rawEmail.isEmpty else {
            return nil
        }
        guard !rawEmail.hasPrefix("-"),
              rawEmail.rangeOfCharacter(from: forbiddenEmailCharacters) == nil
        else {
            throw TerminalLaunchError.invalidEmail(rawEmail)
        }
        let parts = rawEmail.split(separator: "@", omittingEmptySubsequences: false)
        guard parts.count == 2, !parts[0].isEmpty, !parts[1].isEmpty else {
            throw TerminalLaunchError.invalidEmail(rawEmail)
        }
        return rawEmail
    }

    private static func validateExecutablePath(_ path: String) throws {
        guard !path.isEmpty,
              path.rangeOfCharacter(from: .controlCharacters) == nil
        else {
            throw TerminalLaunchError.terminalLaunchFailed("Executable path contains invalid control characters.")
        }
    }

    private static func validateRealClaudeExecutable(_ url: URL?) throws -> URL {
        guard let url else {
            throw TerminalLaunchError.terminalLaunchFailed("Could not find official Claude Code executable.")
        }
        try validateExecutablePath(url.path)
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory),
              !isDirectory.boolValue,
              FileManager.default.isExecutableFile(atPath: url.path) else {
            throw TerminalLaunchError.terminalLaunchFailed("Could not find official Claude Code executable.")
        }
        return url
    }

    private static func buildPOSIXCommandLine(executablePath: String, arguments: [String]) -> String {
        ([executablePath] + arguments)
            .map(posixSingleQuote)
            .joined(separator: " ")
    }

    private static func posixSingleQuote(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    private static func escapeForAppleScriptString(_ value: String) -> String {
        value
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
    }
}
