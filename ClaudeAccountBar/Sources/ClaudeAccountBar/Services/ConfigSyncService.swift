import Foundation

public enum ConfigSyncItem: String, CaseIterable, Sendable, Identifiable {
    case claudeMD = "CLAUDE.md"
    case settingsJSON = "settings.json"
    case commands = "commands"
    case agents = "agents"
    case skills = "skills"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .claudeMD:
            return "CLAUDE.md"
        case .settingsJSON:
            return "settings.json"
        case .commands:
            return "commands/"
        case .agents:
            return "agents/"
        case .skills:
            return "skills/"
        }
    }

    public var isDirectory: Bool {
        switch self {
        case .claudeMD, .settingsJSON:
            return false
        case .commands, .agents, .skills:
            return true
        }
    }
}

public struct ConfigSyncReport: Sendable, Equatable {
    public let linkedItems: [String]
    public let skippedExistingItems: [String]
    public let missingSourceItems: [String]

    public init(
        linkedItems: [String],
        skippedExistingItems: [String],
        missingSourceItems: [String]
    ) {
        self.linkedItems = linkedItems
        self.skippedExistingItems = skippedExistingItems
        self.missingSourceItems = missingSourceItems
    }
}

public enum ConfigSyncError: Error, LocalizedError, Sendable, Equatable {
    case disallowedItem(String)
    case missingSymlinkTarget(item: String, targetPath: String)

    public var errorDescription: String? {
        switch self {
        case .disallowedItem(let name):
            return "Refused to sync disallowed config item '\(name)'."
        case .missingSymlinkTarget(let item, let targetPath):
            return "Cannot convert '\(item)' to an independent copy because source target is missing: \(targetPath)"
        }
    }
}

public struct ConfigSyncService: Sendable {
    private static let allowedItemNames: Set<String> = Set(ConfigSyncItem.allCases.map(\.rawValue))
    private static let forbiddenSubstrings: [String] = [
        "credential",
        "token",
        "secret",
        "auth",
        "keychain",
        "session",
        "lock",
        "oauth",
        "cookie"
    ]

    public let globalClaudeDir: URL

    public init(
        globalClaudeDir: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude")
    ) {
        self.globalClaudeDir = globalClaudeDir
    }

    public static func isAllowedItemName(_ name: String) -> Bool {
        guard !name.isEmpty,
              !name.hasPrefix("."),
              !name.contains("/"),
              !name.contains("\\"),
              !name.contains(".."),
              !name.contains("\0")
        else {
            return false
        }

        let lowercased = name.lowercased()
        for substring in forbiddenSubstrings where lowercased.contains(substring) {
            return false
        }

        return allowedItemNames.contains(name)
    }

    public func sync(items: Set<ConfigSyncItem>, toProfileDir profileDir: URL) throws -> ConfigSyncReport {
        let fm = FileManager.default
        try fm.createDirectory(at: profileDir, withIntermediateDirectories: true)

        var linkedItems: [String] = []
        var skippedExistingItems: [String] = []
        var missingSourceItems: [String] = []

        for item in ConfigSyncItem.allCases where items.contains(item) {
            guard Self.isAllowedItemName(item.rawValue) else {
                continue
            }

            let sourceURL = globalClaudeDir.appendingPathComponent(item.rawValue)
            let destinationURL = profileDir.appendingPathComponent(item.rawValue)

            guard fm.fileExists(atPath: sourceURL.path) else {
                missingSourceItems.append(item.rawValue)
                continue
            }

            switch inspectEntry(at: destinationURL, fileManager: fm) {
            case .missing:
                try fm.createSymbolicLink(at: destinationURL, withDestinationURL: sourceURL)
                linkedItems.append(item.rawValue)

            case .symlink(let currentDestination):
                guard isTargetInsideGlobalClaudeDir(currentDestination, relativeTo: destinationURL) else {
                    skippedExistingItems.append(item.rawValue)
                    continue
                }
                if currentDestination != sourceURL.path {
                    try fm.removeItem(at: destinationURL)
                    try fm.createSymbolicLink(at: destinationURL, withDestinationURL: sourceURL)
                }
                linkedItems.append(item.rawValue)

            case .nonSymlink:
                skippedExistingItems.append(item.rawValue)
            }
        }

        return ConfigSyncReport(
            linkedItems: linkedItems,
            skippedExistingItems: skippedExistingItems,
            missingSourceItems: missingSourceItems
        )
    }

    public func syncAll(items: Set<ConfigSyncItem>, profiles: [AccountProfile]) throws -> [String: ConfigSyncReport] {
        var reports: [String: ConfigSyncReport] = [:]
        for profile in profiles {
            reports[profile.name] = try sync(items: items, toProfileDir: profile.configDir)
        }
        return reports
    }

    public func removeManagedSymlinks(fromProfileDir profileDir: URL) throws -> [String] {
        let fm = FileManager.default
        guard fm.fileExists(atPath: profileDir.path) else {
            return []
        }

        var removedItems: [String] = []
        for item in ConfigSyncItem.allCases {
            guard Self.isAllowedItemName(item.rawValue) else {
                continue
            }

            let destinationURL = profileDir.appendingPathComponent(item.rawValue)
            guard case let .symlink(currentDestination) = inspectEntry(at: destinationURL, fileManager: fm),
                  isTargetInsideGlobalClaudeDir(currentDestination, relativeTo: destinationURL)
            else {
                continue
            }

            try fm.removeItem(at: destinationURL)
            removedItems.append(item.rawValue)
        }
        return removedItems
    }

    public func itemLinkState(item: ConfigSyncItem, inProfileDir profileDir: URL) -> ConfigItemLinkState {
        guard Self.isAllowedItemName(item.rawValue) else {
            return .notPresent
        }

        let destinationURL = profileDir.appendingPathComponent(item.rawValue)
        switch inspectEntry(at: destinationURL, fileManager: FileManager.default) {
        case .missing:
            return .notPresent
        case .nonSymlink:
            return .independentCopy
        case .symlink(let currentDestination):
            if isTargetInsideGlobalClaudeDir(currentDestination, relativeTo: destinationURL) {
                return .managedSymlink
            }
            return .otherSymlink
        }
    }

    @discardableResult
    public func materializeIndependentCopy(item: ConfigSyncItem, inProfileDir profileDir: URL) throws -> Bool {
        guard Self.isAllowedItemName(item.rawValue) else {
            throw ConfigSyncError.disallowedItem(item.rawValue)
        }

        let fm = FileManager.default
        let destinationURL = profileDir.appendingPathComponent(item.rawValue)
        guard case let .symlink(currentDestination) = inspectEntry(at: destinationURL, fileManager: fm),
              isTargetInsideGlobalClaudeDir(currentDestination, relativeTo: destinationURL) else {
            return false
        }

        let targetURL: URL
        if currentDestination.hasPrefix("/") {
            targetURL = URL(fileURLWithPath: currentDestination)
        } else {
            targetURL = destinationURL.deletingLastPathComponent().appendingPathComponent(currentDestination)
        }

        let resolvedSourceURL = targetURL.standardizedFileURL.resolvingSymlinksInPath()
        guard fm.fileExists(atPath: resolvedSourceURL.path) else {
            throw ConfigSyncError.missingSymlinkTarget(item: item.rawValue, targetPath: targetURL.path)
        }

        let stagingURL = profileDir.appendingPathComponent(".\(item.rawValue).copy-\(UUID().uuidString)")
        defer {
            try? fm.removeItem(at: stagingURL)
        }

        try fm.copyItem(at: resolvedSourceURL, to: stagingURL)
        try fm.removeItem(at: destinationURL)
        do {
            try fm.moveItem(at: stagingURL, to: destinationURL)
        } catch {
            try? fm.createSymbolicLink(at: destinationURL, withDestinationURL: targetURL)
            throw error
        }

        return true
    }

    private enum DestinationEntry {
        case missing
        case symlink(destinationPath: String)
        case nonSymlink
    }

    private func inspectEntry(at url: URL, fileManager: FileManager) -> DestinationEntry {
        do {
            let attributes = try fileManager.attributesOfItem(atPath: url.path)
            if let fileType = attributes[.type] as? FileAttributeType, fileType == .typeSymbolicLink {
                let target = try fileManager.destinationOfSymbolicLink(atPath: url.path)
                return .symlink(destinationPath: target)
            }
            return .nonSymlink
        } catch {
            return .missing
        }
    }

    private func isTargetInsideGlobalClaudeDir(_ targetPath: String, relativeTo symlinkURL: URL) -> Bool {
        guard !targetPath.isEmpty else { return false }

        let resolvedTargetURL: URL
        if targetPath.hasPrefix("/") {
            resolvedTargetURL = URL(fileURLWithPath: targetPath)
        } else {
            resolvedTargetURL = symlinkURL.deletingLastPathComponent().appendingPathComponent(targetPath)
        }

        let leaf = resolvedTargetURL.lastPathComponent
        guard !leaf.isEmpty, leaf != ".", leaf != ".." else {
            return false
        }

        let canonicalGlobalDir = globalClaudeDir
            .standardizedFileURL
            .resolvingSymlinksInPath()
            .path

        let canonicalTargetParent = resolvedTargetURL
            .deletingLastPathComponent()
            .standardizedFileURL
            .resolvingSymlinksInPath()
            .path

        let canonicalTarget = URL(fileURLWithPath: canonicalTargetParent)
            .appendingPathComponent(leaf)
            .standardizedFileURL
            .path

        let requiredPrefix = canonicalGlobalDir == "/" ? "/" : canonicalGlobalDir + "/"
        return canonicalTarget.hasPrefix(requiredPrefix)
    }
}
