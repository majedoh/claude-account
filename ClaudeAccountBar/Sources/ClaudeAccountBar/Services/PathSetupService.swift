import Foundation

public struct PathSetupResult: Sendable, Equatable {
    public let modifiedFileURL: URL
    public let alreadyConfigured: Bool
    public let exportLine: String

    public init(modifiedFileURL: URL, alreadyConfigured: Bool, exportLine: String) {
        self.modifiedFileURL = modifiedFileURL
        self.alreadyConfigured = alreadyConfigured
        self.exportLine = exportLine
    }
}

public struct PathSetupService: Sendable {
    public static let defaultBypassMarkerFilename = ".use-default-claude"
    private static let markerComment = "# Added by ClaudeAccountBar"

    public let homeDirectory: URL

    public init(homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser) {
        self.homeDirectory = homeDirectory
    }

    public func bypassMarkerURL(for paths: ClaudeAccountPaths) -> URL {
        paths.configDir.appendingPathComponent(Self.defaultBypassMarkerFilename, isDirectory: false)
    }

    public func isDefaultModeBypassActive(paths: ClaudeAccountPaths) -> Bool {
        let fm = FileManager.default
        let markerURL = bypassMarkerURL(for: paths)
        guard fm.fileExists(atPath: markerURL.path) else {
            return false
        }
        guard fm.fileExists(atPath: paths.stateFileURL.path) else {
            return true
        }
        guard let markerAttrs = try? fm.attributesOfItem(atPath: markerURL.path),
              let markerDate = markerAttrs[.modificationDate] as? Date,
              let stateAttrs = try? fm.attributesOfItem(atPath: paths.stateFileURL.path),
              let stateDate = stateAttrs[.modificationDate] as? Date else {
            return true
        }
        return !(stateDate > markerDate)
    }

    public func setDefaultModeBypass(_ active: Bool, paths: ClaudeAccountPaths) throws {
        let fm = FileManager.default
        let markerURL = bypassMarkerURL(for: paths)
        if active {
            try fm.createDirectory(at: paths.configDir, withIntermediateDirectories: true)
            try Data().write(to: markerURL, options: .atomic)
        } else if fm.fileExists(atPath: markerURL.path) {
            try fm.removeItem(at: markerURL)
        }
    }

    public func targetStartupFileURL(
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> URL {
        let shell = (environment["SHELL"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if shell.hasSuffix("fish") {
            return homeDirectory.appendingPathComponent(".config/fish/config.fish", isDirectory: false)
        }
        if shell.hasSuffix("bash") {
            let bashrcURL = homeDirectory.appendingPathComponent(".bashrc", isDirectory: false)
            if FileManager.default.fileExists(atPath: bashrcURL.path) {
                return bashrcURL
            }
            return homeDirectory.appendingPathComponent(".bash_profile", isDirectory: false)
        }
        return homeDirectory.appendingPathComponent(".zshrc", isDirectory: false)
    }

    public func configureShellPath(
        shimDirURL: URL,
        bypassMarkerURL: URL? = nil,
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) throws -> PathSetupResult {
        let fm = FileManager.default
        let targetURL = targetStartupFileURL(environment: environment)
        let isFish = targetURL.lastPathComponent == "config.fish"
        let resolvedBypassURL = bypassMarkerURL
            ?? shimDirURL.deletingLastPathComponent().appendingPathComponent(
                Self.defaultBypassMarkerFilename,
                isDirectory: false
            )
        let rawShim = shimDirURL.path
        let escapedShim = Self.escapeForDoubleQuotes(rawShim)
        let rawBypass = resolvedBypassURL.path
        let escapedBypass = Self.escapeForDoubleQuotes(rawBypass)
        let exportLine = isFish
            ? "if not test -f \"\(escapedBypass)\"; fish_add_path --prepend \"\(escapedShim)\"; end"
            : "[ ! -f \"\(escapedBypass)\" ] && export PATH=\"\(escapedShim):$PATH\""

        let existingContents: String
        if fm.fileExists(atPath: targetURL.path) {
            existingContents = try String(contentsOf: targetURL, encoding: .utf8)
        } else {
            existingContents = ""
        }

        if Self.hasConditionalExport(
            in: existingContents,
            isFish: isFish,
            exactExportLine: exportLine,
            rawShim: rawShim,
            escapedShim: escapedShim,
            rawBypass: rawBypass,
            escapedBypass: escapedBypass
        ) {
            return PathSetupResult(
                modifiedFileURL: targetURL,
                alreadyConfigured: true,
                exportLine: exportLine
            )
        }

        let updatedContents: String
        if let upgraded = Self.upgradingLegacyBlockIfPresent(
            in: existingContents,
            isFish: isFish,
            replacementExportLine: exportLine,
            rawShim: rawShim,
            escapedShim: escapedShim
        ) {
            updatedContents = upgraded
        } else {
            let addition = "\(Self.markerComment)\n\(exportLine)\n"
            if existingContents.isEmpty {
                updatedContents = addition
            } else if existingContents.hasSuffix("\n") {
                updatedContents = existingContents + addition
            } else {
                updatedContents = existingContents + "\n" + addition
            }
        }

        try fm.createDirectory(at: targetURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(updatedContents.utf8).write(to: targetURL, options: .atomic)

        return PathSetupResult(
            modifiedFileURL: targetURL,
            alreadyConfigured: false,
            exportLine: exportLine
        )
    }

    private static func hasConditionalExport(
        in contents: String,
        isFish: Bool,
        exactExportLine: String,
        rawShim: String,
        escapedShim: String,
        rawBypass: String,
        escapedBypass: String
    ) -> Bool {
        guard !contents.isEmpty else { return false }

        for lineSubseq in contents.split(whereSeparator: \.isNewline) {
            let trimmed = lineSubseq.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty, !trimmed.hasPrefix("#") else {
                continue
            }
            if trimmed == exactExportLine {
                return true
            }
            if isFish {
                if trimmed.contains("not test -f"),
                   (trimmed.contains(rawBypass) || trimmed.contains(escapedBypass)),
                   trimmed.contains("fish_add_path"),
                   (trimmed.contains(rawShim) || trimmed.contains(escapedShim)) {
                    return true
                }
            } else if trimmed.contains("[ ! -f"),
                      (trimmed.contains(rawBypass) || trimmed.contains(escapedBypass)),
                      trimmed.contains("PATH="),
                      (trimmed.contains(rawShim) || trimmed.contains(escapedShim)) {
                return true
            }
        }

        return false
    }

    private static func upgradingLegacyBlockIfPresent(
        in contents: String,
        isFish: Bool,
        replacementExportLine: String,
        rawShim: String,
        escapedShim: String
    ) -> String? {
        guard !contents.isEmpty else { return nil }

        let lineEnding = contents.contains("\r\n") ? "\r\n" : "\n"
        var lines = contents.components(separatedBy: lineEnding)
        var didUpgrade = false

        for idx in 0..<lines.count {
            let currentTrimmed = lines[idx].trimmingCharacters(in: .whitespaces)
            guard currentTrimmed == markerComment, idx + 1 < lines.count else {
                continue
            }
            let nextTrimmed = lines[idx + 1].trimmingCharacters(in: .whitespaces)
            if isFish {
                if !nextTrimmed.contains("not test -f"),
                   nextTrimmed.contains("fish_add_path"),
                   (nextTrimmed.contains(rawShim)
                    || nextTrimmed.contains(escapedShim)
                    || nextTrimmed.contains("claude-account/bin")) {
                    lines[idx + 1] = replacementExportLine
                    didUpgrade = true
                }
            } else if !nextTrimmed.contains("[ ! -f"),
                      nextTrimmed.contains("PATH="),
                      (nextTrimmed.contains(rawShim)
                       || nextTrimmed.contains(escapedShim)
                       || nextTrimmed.contains("claude-account/bin")) {
                lines[idx + 1] = replacementExportLine
                didUpgrade = true
            }
        }

        guard didUpgrade else { return nil }
        var result = lines.joined(separator: lineEnding)
        if !result.hasSuffix(lineEnding) {
            result += lineEnding
        }
        return result
    }

    private static func escapeForDoubleQuotes(_ path: String) -> String {
        path
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "$", with: "\\$")
            .replacingOccurrences(of: "`", with: "\\`")
    }
}
