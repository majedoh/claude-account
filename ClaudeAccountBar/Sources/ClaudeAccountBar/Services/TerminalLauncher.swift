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

public enum TerminalLaunchError: Error, LocalizedError, Sendable, Equatable {
    case invalidEmail(String)
    case terminalLaunchFailed(String)

    public var errorDescription: String? {
        switch self {
        case .invalidEmail(let value):
            return "Invalid email address '\(value)'. Email addresses cannot contain spaces, control characters, or shell metacharacters."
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
        isShimInPath _: Bool
    ) async throws {
        try await launch(executablePath: paths.shimURL.path, arguments: [], terminal: terminal)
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

        let resolvedTerminal = isInstalled(terminal) ? terminal : .terminalApp
        switch resolvedTerminal {
        case .terminalApp:
            let commandLine = Self.buildPOSIXCommandLine(executablePath: executablePath, arguments: arguments)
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

        case .iterm2:
            let commandLine = Self.buildPOSIXCommandLine(executablePath: executablePath, arguments: arguments)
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

        case .ghostty:
            let openArgs = ["-na", "Ghostty", "--args", "-e", executablePath] + arguments
            try await runLauncherCommand(
                executableURL: URL(fileURLWithPath: "/usr/bin/open"),
                arguments: openArgs
            )

        case .warp:
            let commandLine = Self.buildPOSIXCommandLine(executablePath: executablePath, arguments: arguments)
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
