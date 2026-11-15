import Foundation

public enum ClaudeAccountError: Error, LocalizedError, Sendable, Equatable {
    case unsupportedStateVersion(Int)
    case malformedState(String)
    case caseCollision(first: String, second: String)
    case unsupportedApiProfile(name: String)
    case ambiguousDualState(primary: String, legacy: String)
    case managerNotFound
    case commandFailed(String)

    public var errorDescription: String? {
        switch self {
        case .unsupportedStateVersion(let version):
            return "Unsupported claude-account state version \(version). Expected version 1."
        case .malformedState(let detail):
            return "Failed to parse claude-account state: \(detail)"
        case .caseCollision(let first, let second):
            return "Profiles `\(first)` and `\(second)` differ only by letter case, which is not supported on macOS. Run `claude account resolve-case-collision \(second)` to fix."
        case .unsupportedApiProfile(let name):
            return "Profile `\(name)` uses unsupported API key authentication. This app supports OAuth profiles only and will not read API keys."
        case .ambiguousDualState(let primary, let legacy):
            return "Found claude-account state in both \(primary) and \(legacy). Set CLAUDE_ACCOUNT_HOME or configure a single state directory."
        case .managerNotFound:
            return "Could not locate the `claude-account` executable. Run `claude-account install` or set its path in Preferences."
        case .commandFailed(let message):
            return message
        }
    }
}

public struct ClaudeAccountPaths: Sendable, Equatable {
    public let configDir: URL
    public let dataDir: URL
    public let stateFileURL: URL
    public let profilesDirURL: URL
    public let shimDirURL: URL
    public let shimURL: URL
    public let defaultManagerURL: URL
    public let hasDualStateConflict: Bool

    private let conflictingLegacyStatePath: String?

    public init(
        configDir: URL,
        dataDir: URL,
        stateFileURL: URL? = nil,
        profilesDirURL: URL? = nil,
        shimDirURL: URL? = nil,
        shimURL: URL? = nil,
        defaultManagerURL: URL? = nil,
        hasDualStateConflict: Bool = false
    ) {
        self.init(
            configDir: configDir,
            dataDir: dataDir,
            stateFileURL: stateFileURL,
            profilesDirURL: profilesDirURL,
            shimDirURL: shimDirURL,
            shimURL: shimURL,
            defaultManagerURL: defaultManagerURL,
            hasDualStateConflict: hasDualStateConflict,
            conflictingLegacyStatePath: nil
        )
    }

    private init(
        configDir: URL,
        dataDir: URL,
        stateFileURL: URL?,
        profilesDirURL: URL?,
        shimDirURL: URL?,
        shimURL: URL?,
        defaultManagerURL: URL?,
        hasDualStateConflict: Bool,
        conflictingLegacyStatePath: String?
    ) {
        let resolvedShimDir = shimDirURL ?? dataDir.appendingPathComponent("bin", isDirectory: true)
        self.configDir = configDir
        self.dataDir = dataDir
        self.stateFileURL = stateFileURL ?? configDir.appendingPathComponent("state.json", isDirectory: false)
        self.profilesDirURL = profilesDirURL ?? dataDir.appendingPathComponent("profiles", isDirectory: true)
        self.shimDirURL = resolvedShimDir
        self.shimURL = shimURL ?? resolvedShimDir.appendingPathComponent("claude", isDirectory: false)
        self.defaultManagerURL = defaultManagerURL ?? dataDir.appendingPathComponent("libexec/claude-account", isDirectory: false)
        self.hasDualStateConflict = hasDualStateConflict
        self.conflictingLegacyStatePath = conflictingLegacyStatePath
    }

    public static func == (lhs: ClaudeAccountPaths, rhs: ClaudeAccountPaths) -> Bool {
        lhs.configDir == rhs.configDir
            && lhs.dataDir == rhs.dataDir
            && lhs.stateFileURL == rhs.stateFileURL
            && lhs.profilesDirURL == rhs.profilesDirURL
            && lhs.shimDirURL == rhs.shimDirURL
            && lhs.shimURL == rhs.shimURL
            && lhs.defaultManagerURL == rhs.defaultManagerURL
            && lhs.hasDualStateConflict == rhs.hasDualStateConflict
    }

    var resolvedLegacyConflictStatePath: String {
        if let conflictingLegacyStatePath {
            return conflictingLegacyStatePath
        }
        return FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".config/claude-account/state.json", isDirectory: false)
            .path
    }

    public static func resolve(
        customHomePath: String = "",
        environment: [String: String] = ProcessInfo.processInfo.environment,
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> ClaudeAccountPaths {
        let appDirectory = "claude-account"
        let trimmedCustom = customHomePath.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedCustom.isEmpty {
            let expanded = expandTilde(trimmedCustom, homeDirectory: homeDirectory)
            if expanded.hasPrefix("/") {
                let root = URL(fileURLWithPath: expanded, isDirectory: true)
                return ClaudeAccountPaths(configDir: root, dataDir: root)
            }
        }

        if let envHome = environment["CLAUDE_ACCOUNT_HOME"]?.trimmingCharacters(in: .whitespacesAndNewlines),
           !envHome.isEmpty,
           envHome.hasPrefix("/") {
            let root = URL(fileURLWithPath: envHome, isDirectory: true)
            return ClaudeAccountPaths(configDir: root, dataDir: root)
        }

        let xdgConfigRoot = environment["XDG_CONFIG_HOME"]
            .flatMap { path -> URL? in
                let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
                guard trimmed.hasPrefix("/") else { return nil }
                return URL(fileURLWithPath: trimmed, isDirectory: true)
                    .appendingPathComponent(appDirectory, isDirectory: true)
            }
        let xdgDataRoot = environment["XDG_DATA_HOME"]
            .flatMap { path -> URL? in
                let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
                guard trimmed.hasPrefix("/") else { return nil }
                return URL(fileURLWithPath: trimmed, isDirectory: true)
                    .appendingPathComponent(appDirectory, isDirectory: true)
            }

        if let xdgConfigRoot, let xdgDataRoot {
            return ClaudeAccountPaths(configDir: xdgConfigRoot, dataDir: xdgDataRoot)
        }

        let applicationSupport = homeDirectory
            .appendingPathComponent("Library/Application Support", isDirectory: true)
            .appendingPathComponent(appDirectory, isDirectory: true)
        let legacyConfig = homeDirectory
            .appendingPathComponent(".config", isDirectory: true)
            .appendingPathComponent(appDirectory, isDirectory: true)
        let legacyData = homeDirectory
            .appendingPathComponent(".local/share", isDirectory: true)
            .appendingPathComponent(appDirectory, isDirectory: true)

        let nativeStateExists = FileManager.default.fileExists(
            atPath: applicationSupport.appendingPathComponent("state.json", isDirectory: false).path
        )
        let legacyStateURL = legacyConfig.appendingPathComponent("state.json", isDirectory: false)
        let legacyStateExists = FileManager.default.fileExists(atPath: legacyStateURL.path)

        if nativeStateExists && legacyStateExists {
            return ClaudeAccountPaths(
                configDir: xdgConfigRoot ?? applicationSupport,
                dataDir: xdgDataRoot ?? applicationSupport,
                stateFileURL: nil,
                profilesDirURL: nil,
                shimDirURL: nil,
                shimURL: nil,
                defaultManagerURL: nil,
                hasDualStateConflict: true,
                conflictingLegacyStatePath: legacyStateURL.path
            )
        }

        if !nativeStateExists && legacyStateExists {
            return ClaudeAccountPaths(
                configDir: xdgConfigRoot ?? legacyConfig,
                dataDir: xdgDataRoot ?? legacyData
            )
        }

        return ClaudeAccountPaths(
            configDir: xdgConfigRoot ?? applicationSupport,
            dataDir: xdgDataRoot ?? applicationSupport
        )
    }

    private static func expandTilde(_ path: String, homeDirectory: URL) -> String {
        if path == "~" {
            return homeDirectory.path
        }
        if path.hasPrefix("~/") {
            return homeDirectory.appendingPathComponent(String(path.dropFirst(2))).path
        }
        return path
    }
}

public final class ClaudeAccountService: Sendable {
    private let runner: any SubprocessRunning

    public init(runner: any SubprocessRunning = SubprocessRunner()) {
        self.runner = runner
    }

    // MARK: - Parsers

    public static func parseStateData(_ data: Data) throws -> ClaudeAccountStateFile {
        let decoder = JSONDecoder()

        let versionProbe: RawVersionProbe
        do {
            versionProbe = try decoder.decode(RawVersionProbe.self, from: data)
        } catch {
            throw ClaudeAccountError.malformedState(error.localizedDescription)
        }

        let version = versionProbe.version ?? 1
        guard version == 1 else {
            throw ClaudeAccountError.unsupportedStateVersion(version)
        }

        let rawState: RawStateFile
        do {
            rawState = try decoder.decode(RawStateFile.self, from: data)
        } catch let error as ClaudeAccountError {
            throw error
        } catch {
            throw ClaudeAccountError.malformedState(error.localizedDescription)
        }

        let rawProfiles = rawState.profiles ?? [:]
        let sortedNames = rawProfiles.keys.sorted {
            $0.utf8.lexicographicallyPrecedes($1.utf8)
        }

        for name in sortedNames {
            if let rawProfile = rawProfiles[name], rawProfile.authKind == .unsupportedApi {
                throw ClaudeAccountError.unsupportedApiProfile(name: name)
            }
        }

        var seenLowercased: [String: String] = [:]
        seenLowercased.reserveCapacity(sortedNames.count)
        for name in sortedNames {
            let lowered = ProfileNameValidator.asciiLowercased(name)
            if let existing = seenLowercased[lowered], existing != name {
                throw ClaudeAccountError.caseCollision(first: existing, second: name)
            }
            seenLowercased[lowered] = name
        }

        let profiles: [AccountProfile] = sortedNames.enumerated().compactMap { offset, name in
            guard let rawProfile = rawProfiles[name] else { return nil }
            let createdAt = rawProfile.createdAt.map { Date(timeIntervalSince1970: TimeInterval($0)) }
            return AccountProfile(
                name: name,
                configDir: URL(fileURLWithPath: rawProfile.configDir, isDirectory: true),
                createdAt: createdAt,
                isActive: rawState.active == name,
                index: offset + 1,
                authKind: rawProfile.authKind
            )
        }

        let realClaudeURL: URL? = rawState.realClaude.flatMap { path in
            let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : URL(fileURLWithPath: trimmed, isDirectory: false)
        }

        return ClaudeAccountStateFile(
            version: version,
            active: rawState.active,
            realClaude: realClaudeURL,
            profiles: profiles
        )
    }

    public static func parseListOutput(_ output: String) -> (profiles: [String], active: String?) {
        var profiles: [String] = []
        var active: String?

        for rawLine in output.split(whereSeparator: \.isNewline) {
            let line = String(rawLine).replacingOccurrences(of: "\r", with: "")
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || trimmed.hasPrefix("No profiles") {
                continue
            }

            if line.hasPrefix("* ") {
                let name = String(line.dropFirst(2)).trimmingCharacters(in: .whitespaces)
                if !name.isEmpty, !name.contains(where: \.isWhitespace) {
                    profiles.append(name)
                    active = name
                }
            } else if line.hasPrefix("  ") {
                let name = String(line.dropFirst(2)).trimmingCharacters(in: .whitespaces)
                if !name.isEmpty, !name.contains(where: \.isWhitespace) {
                    profiles.append(name)
                }
            } else if trimmed.hasPrefix("*") {
                let name = String(trimmed.dropFirst()).trimmingCharacters(in: .whitespaces)
                if !name.isEmpty, !name.contains(where: \.isWhitespace) {
                    profiles.append(name)
                    active = name
                }
            }
        }

        return (profiles: profiles, active: active)
    }

    public static func parseAuthStatusOutput(
        _ stdout: String
    ) -> (loggedIn: Bool, email: String?, planTier: String?, orgName: String?, authMethod: String?)? {
        let trimmed = stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        let decoder = JSONDecoder()
        if let directData = trimmed.data(using: .utf8),
           let decoded = try? decoder.decode(AllowlistedAuthStatus.self, from: directData) {
            return normalize(decoded)
        }

        for line in trimmed.split(whereSeparator: \.isNewline).reversed() {
            let candidate = String(line).trimmingCharacters(in: .whitespaces)
            guard candidate.hasPrefix("{"), candidate.hasSuffix("}"),
                  let lineData = candidate.data(using: .utf8),
                  let decoded = try? decoder.decode(AllowlistedAuthStatus.self, from: lineData) else {
                continue
            }
            return normalize(decoded)
        }

        return nil
    }

    // MARK: - Executable & Health Resolution

    public func resolveManagerExecutable(
        paths: ClaudeAccountPaths,
        customManagerPath: String = "",
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> URL? {
        let trimmedCustom = customManagerPath.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedCustom.isEmpty {
            let expanded = (trimmedCustom as NSString).expandingTildeInPath
            let url = URL(fileURLWithPath: expanded, isDirectory: false)
            return Self.isExecutableRegularFile(url) ? url : nil
        }

        if Self.isExecutableRegularFile(paths.defaultManagerURL) {
            return paths.defaultManagerURL
        }

        if let pathValue = environment["PATH"] {
            for component in pathValue.split(separator: ":") {
                let dirPath = String(component)
                guard !dirPath.isEmpty else { continue }
                let candidate = URL(fileURLWithPath: dirPath, isDirectory: true)
                    .appendingPathComponent("claude-account", isDirectory: false)
                if Self.isExecutableRegularFile(candidate) {
                    return candidate
                }
            }
        }

        return nil
    }

    public func checkHealth(
        paths: ClaudeAccountPaths,
        customManagerPath: String = "",
        stateFile: ClaudeAccountStateFile? = nil,
        environment: [String: String] = ProcessInfo.processInfo.environment,
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> HealthCheckStatus {
        var issues: [HealthIssue] = []

        if paths.hasDualStateConflict {
            let error = ClaudeAccountError.ambiguousDualState(
                primary: paths.stateFileURL.path,
                legacy: paths.resolvedLegacyConflictStatePath
            )
            issues.append(.stateIssue(message: error.localizedDescription))
        }

        let managerURL = resolveManagerExecutable(
            paths: paths,
            customManagerPath: customManagerPath,
            environment: environment
        )
        if managerURL == nil {
            let trimmedCustom = customManagerPath.trimmingCharacters(in: .whitespacesAndNewlines)
            let expected = trimmedCustom.isEmpty
                ? paths.defaultManagerURL.path
                : (trimmedCustom as NSString).expandingTildeInPath
            issues.append(.managerMissing(expectedPath: expected))
        }

        if !Self.isExecutableRegularFile(paths.shimURL) {
            issues.append(.shimMissing(expectedPath: paths.shimURL.path))
        }

        let isShimAhead = Self.checkShimAheadInPath(
            paths: paths,
            environment: environment,
            homeDirectory: homeDirectory
        )
        if !isShimAhead {
            issues.append(.shimNotAheadInPath(shimDir: paths.shimDirURL.path))
        }

        let realClaudeURL = Self.resolveRealClaudeExecutable(
            configured: stateFile?.realClaude,
            paths: paths,
            managerURL: managerURL,
            environment: environment,
            homeDirectory: homeDirectory
        )
        if realClaudeURL == nil {
            issues.append(.realClaudeMissing)
        }

        return HealthCheckStatus(
            managerURL: managerURL,
            shimURL: paths.shimURL,
            shimDirectoryURL: paths.shimDirURL,
            realClaudeURL: realClaudeURL,
            isShimAheadInPath: isShimAhead,
            issues: issues
        )
    }

    // MARK: - CLI Cross-Checking & Snapshot

    public func fetchCurrentProfileCLI(
        paths: ClaudeAccountPaths,
        managerURL: URL,
        preserveAuthEnvironment: Bool = false
    ) async throws -> String? {
        if paths.hasDualStateConflict {
            throw ClaudeAccountError.ambiguousDualState(
                primary: paths.stateFileURL.path,
                legacy: paths.resolvedLegacyConflictStatePath
            )
        }

        let arguments = managerURL.lastPathComponent == "claude"
            ? ["account", "current"]
            : ["current"]

        let command = SubprocessCommand(
            executableURL: managerURL,
            arguments: arguments,
            environmentOverrides: Self.homeEnvironmentOverrides(for: paths),
            preserveAuthEnvironment: preserveAuthEnvironment,
            timeout: .seconds(5)
        )

        let result = try await runner.run(command)
        if result.succeeded {
            let trimmed = result.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        }

        let combined = (result.stderr + "\n" + result.stdout).lowercased()
        if combined.contains("no active profile") {
            return nil
        }

        throw ClaudeAccountError.commandFailed(Self.failureMessage(from: result))
    }

    public func fetchProfileListCLI(
        paths: ClaudeAccountPaths,
        managerURL: URL,
        preserveAuthEnvironment: Bool = false
    ) async throws -> [String] {
        if paths.hasDualStateConflict {
            throw ClaudeAccountError.ambiguousDualState(
                primary: paths.stateFileURL.path,
                legacy: paths.resolvedLegacyConflictStatePath
            )
        }

        let arguments = managerURL.lastPathComponent == "claude"
            ? ["account", "list"]
            : ["list"]

        let command = SubprocessCommand(
            executableURL: managerURL,
            arguments: arguments,
            environmentOverrides: Self.homeEnvironmentOverrides(for: paths),
            preserveAuthEnvironment: preserveAuthEnvironment,
            timeout: .seconds(5)
        )

        let result = try await runner.run(command)
        guard result.succeeded else {
            throw ClaudeAccountError.commandFailed(Self.failureMessage(from: result))
        }

        return Self.parseListOutput(result.stdout).profiles
    }

    public func loadSnapshot(
        paths: ClaudeAccountPaths,
        customManagerPath: String = "",
        preserveAuthEnvironment: Bool = false,
        includeDefaultProfile: Bool = false,
        defaultModeActive: Bool = false,
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
    ) async -> AccountSnapshot {
        if paths.hasDualStateConflict {
            let error = ClaudeAccountError.ambiguousDualState(
                primary: paths.stateFileURL.path,
                legacy: paths.resolvedLegacyConflictStatePath
            )
            let health = checkHealth(
                paths: paths,
                customManagerPath: customManagerPath,
                stateFile: nil,
                homeDirectory: homeDirectory
            )
            return AccountSnapshot(
                profiles: [],
                activeProfileName: nil,
                realClaudeURL: health.realClaudeURL,
                health: health,
                lastUpdated: Date(),
                errorMessage: error.localizedDescription
            )
        }

        let stateFileURL = paths.stateFileURL
        let parsedStateFile: ClaudeAccountStateFile?

        if FileManager.default.fileExists(atPath: stateFileURL.path) {
            do {
                let data = try Data(contentsOf: stateFileURL)
                parsedStateFile = try Self.parseStateData(data)
            } catch {
                let baseHealth = checkHealth(
                    paths: paths,
                    customManagerPath: customManagerPath,
                    stateFile: nil,
                    homeDirectory: homeDirectory
                )
                let message = error.localizedDescription
                var updatedIssues = baseHealth.issues
                updatedIssues.append(.stateIssue(message: message))
                let updatedHealth = HealthCheckStatus(
                    managerURL: baseHealth.managerURL,
                    shimURL: baseHealth.shimURL,
                    shimDirectoryURL: baseHealth.shimDirectoryURL,
                    realClaudeURL: baseHealth.realClaudeURL,
                    isShimAheadInPath: baseHealth.isShimAheadInPath,
                    issues: updatedIssues
                )
                return AccountSnapshot(
                    profiles: [],
                    activeProfileName: nil,
                    realClaudeURL: updatedHealth.realClaudeURL,
                    health: updatedHealth,
                    lastUpdated: Date(),
                    errorMessage: message
                )
            }
        } else {
            parsedStateFile = nil
        }

        let health = checkHealth(
            paths: paths,
            customManagerPath: customManagerPath,
            stateFile: parsedStateFile,
            homeDirectory: homeDirectory
        )

        var cliNames: [String] = []
        var cliCurrent: String?

        if let managerURL = health.managerURL {
            cliNames = (try? await fetchProfileListCLI(
                paths: paths,
                managerURL: managerURL,
                preserveAuthEnvironment: preserveAuthEnvironment
            )) ?? []

            cliCurrent = try? await fetchCurrentProfileCLI(
                paths: paths,
                managerURL: managerURL,
                preserveAuthEnvironment: preserveAuthEnvironment
            )
        }

        let stateProfilesByName = Dictionary(
            uniqueKeysWithValues: (parsedStateFile?.profiles ?? []).map { ($0.name, $0) }
        )
        let resolvedManagedActive: String? = {
            if let cliCurrent, !cliCurrent.isEmpty {
                return cliCurrent
            }
            return parsedStateFile?.active
        }()

        let resolvedRealClaude = health.realClaudeURL ?? parsedStateFile?.realClaude
        let defaultClaudeDir = homeDirectory.appendingPathComponent(".claude", isDirectory: true)
        let shouldIncludeDefault = includeDefaultProfile && (
            FileManager.default.fileExists(atPath: defaultClaudeDir.path) || resolvedRealClaude != nil
        )

        var mergedNameSet = Set(stateProfilesByName.keys).union(cliNames)
        if shouldIncludeDefault {
            mergedNameSet.remove(AccountProfile.systemDefaultName)
        }
        let mergedNames = mergedNameSet.sorted { $0.utf8.lexicographicallyPrecedes($1.utf8) }

        if shouldIncludeDefault {
            let effectiveDefaultActive = defaultModeActive || (resolvedManagedActive == nil)
            let defaultProfile = AccountProfile(
                name: AccountProfile.systemDefaultName,
                configDir: defaultClaudeDir,
                createdAt: nil,
                isActive: effectiveDefaultActive,
                index: 1,
                authKind: .oauth,
                storageKind: .systemDefault
            )
            let managedProfiles: [AccountProfile] = mergedNames.enumerated().map { offset, name in
                let isManagedActive = !effectiveDefaultActive && (resolvedManagedActive == name)
                if let existing = stateProfilesByName[name] {
                    return AccountProfile(
                        name: existing.name,
                        configDir: existing.configDir,
                        createdAt: existing.createdAt,
                        isActive: isManagedActive,
                        index: offset + 2,
                        authKind: existing.authKind,
                        storageKind: .managed
                    )
                } else {
                    return AccountProfile(
                        name: name,
                        configDir: paths.profilesDirURL.appendingPathComponent(name, isDirectory: true),
                        createdAt: nil,
                        isActive: isManagedActive,
                        index: offset + 2,
                        authKind: .oauth,
                        storageKind: .managed
                    )
                }
            }
            return AccountSnapshot(
                profiles: [defaultProfile] + managedProfiles,
                activeProfileName: effectiveDefaultActive ? AccountProfile.systemDefaultName : resolvedManagedActive,
                realClaudeURL: resolvedRealClaude,
                health: health,
                lastUpdated: Date(),
                errorMessage: nil
            )
        }

        let mergedProfiles: [AccountProfile] = mergedNames.enumerated().map { offset, name in
            if let existing = stateProfilesByName[name] {
                return AccountProfile(
                    name: existing.name,
                    configDir: existing.configDir,
                    createdAt: existing.createdAt,
                    isActive: resolvedManagedActive == existing.name,
                    index: offset + 1,
                    authKind: existing.authKind,
                    storageKind: .managed
                )
            } else {
                return AccountProfile(
                    name: name,
                    configDir: paths.profilesDirURL.appendingPathComponent(name, isDirectory: true),
                    createdAt: nil,
                    isActive: resolvedManagedActive == name,
                    index: offset + 1,
                    authKind: .oauth,
                    storageKind: .managed
                )
            }
        }

        return AccountSnapshot(
            profiles: mergedProfiles,
            activeProfileName: resolvedManagedActive,
            realClaudeURL: resolvedRealClaude,
            health: health,
            lastUpdated: Date(),
            errorMessage: nil
        )
    }

    public func switchAccount(
        to name: String,
        paths: ClaudeAccountPaths,
        customManagerPath: String = "",
        preserveAuthEnvironment: Bool = false
    ) async throws {
        if paths.hasDualStateConflict {
            throw ClaudeAccountError.ambiguousDualState(
                primary: paths.stateFileURL.path,
                legacy: paths.resolvedLegacyConflictStatePath
            )
        }
        let validatedName = try ProfileNameValidator.validate(name)

        guard let managerURL = resolveManagerExecutable(
            paths: paths,
            customManagerPath: customManagerPath
        ) else {
            throw ClaudeAccountError.managerNotFound
        }

        let arguments = managerURL.lastPathComponent == "claude"
            ? ["account", "use", validatedName]
            : ["use", validatedName]

        let command = SubprocessCommand(
            executableURL: managerURL,
            arguments: arguments,
            environmentOverrides: Self.homeEnvironmentOverrides(for: paths),
            preserveAuthEnvironment: preserveAuthEnvironment,
            timeout: .seconds(10)
        )

        let result = try await runner.run(command)
        guard result.succeeded else {
            throw ClaudeAccountError.commandFailed(Self.failureMessage(from: result))
        }
    }

    public func verifyAuthStatus(
        for profile: AccountProfile,
        paths: ClaudeAccountPaths,
        realClaudeURL: URL?,
        preserveAuthEnvironment: Bool = false
    ) async -> AccountVerificationState {
        if profile.authKind == .unsupportedApi {
            return .failed(
                message: ClaudeAccountError.unsupportedApiProfile(name: profile.name).localizedDescription,
                checkedAt: Date()
            )
        }

        let command: SubprocessCommand
        if profile.isSystemDefault {
            guard let officialURL = Self.resolveOfficialClaudeForDefaultProfile(
                realClaudeURL: realClaudeURL,
                paths: paths
            ) else {
                return .failed(
                    message: "Could not locate official Claude Code executable.",
                    checkedAt: Date()
                )
            }
            command = SubprocessCommand(
                executableURL: officialURL,
                arguments: ["auth", "status", "--json"],
                environmentOverrides: [:],
                removedEnvironmentKeys: ["CLAUDE_CONFIG_DIR", "CLAUDE_SECURESTORAGE_CONFIG_DIR"],
                preserveAuthEnvironment: preserveAuthEnvironment,
                timeout: .seconds(10)
            )
        } else {
            let executableURL = realClaudeURL ?? paths.shimURL
            command = SubprocessCommand(
                executableURL: executableURL,
                arguments: ["auth", "status", "--json"],
                environmentOverrides: [
                    "CLAUDE_CONFIG_DIR": profile.configDir.path,
                    "CLAUDE_SECURESTORAGE_CONFIG_DIR": profile.configDir.path
                ],
                preserveAuthEnvironment: preserveAuthEnvironment,
                timeout: .seconds(10)
            )
        }

        do {
            let result = try await runner.run(command)
            let now = Date()
            if let parsed = Self.parseAuthStatusOutput(result.stdout) {
                return .verified(
                    loggedIn: parsed.loggedIn,
                    email: parsed.email,
                    planTier: parsed.planTier,
                    orgName: parsed.orgName,
                    authMethod: parsed.authMethod,
                    checkedAt: now
                )
            }
            if !result.succeeded {
                return .failed(message: Self.failureMessage(from: result), checkedAt: now)
            }
            return .failed(
                message: "Could not parse status JSON from claude auth status --json.",
                checkedAt: now
            )
        } catch {
            return .failed(message: error.localizedDescription, checkedAt: Date())
        }
    }

    public func removeProfile(
        name: String,
        purge: Bool,
        force: Bool,
        paths: ClaudeAccountPaths,
        customManagerPath: String = "",
        preserveAuthEnvironment: Bool = false
    ) async throws {
        if paths.hasDualStateConflict {
            throw ClaudeAccountError.ambiguousDualState(
                primary: paths.stateFileURL.path,
                legacy: paths.resolvedLegacyConflictStatePath
            )
        }
        let validatedName = try ProfileNameValidator.validate(name)

        guard let managerURL = resolveManagerExecutable(
            paths: paths,
            customManagerPath: customManagerPath
        ) else {
            throw ClaudeAccountError.managerNotFound
        }

        var arguments = managerURL.lastPathComponent == "claude"
            ? ["account", "remove", validatedName]
            : ["remove", validatedName]
        if purge {
            arguments.append("--purge")
            arguments.append("--yes")
        }
        if force {
            arguments.append("--force")
        }

        let command = SubprocessCommand(
            executableURL: managerURL,
            arguments: arguments,
            environmentOverrides: Self.homeEnvironmentOverrides(for: paths),
            preserveAuthEnvironment: preserveAuthEnvironment,
            timeout: .seconds(15)
        )

        let result = try await runner.run(command)
        guard result.succeeded else {
            throw ClaudeAccountError.commandFailed(Self.failureMessage(from: result))
        }
    }

    // MARK: - Helpers

    private static func normalize(
        _ decoded: AllowlistedAuthStatus
    ) -> (loggedIn: Bool, email: String?, planTier: String?, orgName: String?, authMethod: String?) {
        let email = nilIfBlank(decoded.email)
        let planTier = [decoded.planTier, decoded.subscriptionType, decoded.plan]
            .compactMap(nilIfBlank)
            .first
        let orgName = nilIfBlank(decoded.orgName)
        let authMethod = nilIfBlank(decoded.authMethod)
        return (
            loggedIn: decoded.loggedIn,
            email: email,
            planTier: planTier,
            orgName: orgName,
            authMethod: authMethod
        )
    }

    private static func nilIfBlank(_ value: String?) -> String? {
        guard let value else { return nil }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private static func failureMessage(from result: SubprocessResult) -> String {
        let stderr = result.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
        if !stderr.isEmpty {
            return stderr
        }
        let stdout = result.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        if !stdout.isEmpty {
            return stdout
        }
        return "Command failed with exit code \(result.exitCode)."
    }

    private static func homeEnvironmentOverrides(for paths: ClaudeAccountPaths) -> [String: String] {
        if paths.configDir == paths.dataDir {
            let defaultNative = FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent("Library/Application Support/claude-account", isDirectory: true)
            if canonicalPath(paths.configDir) != canonicalPath(defaultNative) {
                return ["CLAUDE_ACCOUNT_HOME": paths.configDir.path]
            }
            return [:]
        }

        let home = FileManager.default.homeDirectoryForCurrentUser
        let defaultLegacyConfig = home.appendingPathComponent(".config/claude-account", isDirectory: true)
        let defaultLegacyData = home.appendingPathComponent(".local/share/claude-account", isDirectory: true)
        if canonicalPath(paths.configDir) != canonicalPath(defaultLegacyConfig)
            || canonicalPath(paths.dataDir) != canonicalPath(defaultLegacyData) {
            var overrides: [String: String] = [:]
            if paths.configDir.lastPathComponent == "claude-account" {
                overrides["XDG_CONFIG_HOME"] = paths.configDir.deletingLastPathComponent().path
            }
            if paths.dataDir.lastPathComponent == "claude-account" {
                overrides["XDG_DATA_HOME"] = paths.dataDir.deletingLastPathComponent().path
            }
            return overrides
        }
        return [:]
    }

    private static func isExecutableRegularFile(_ url: URL) -> Bool {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory),
              !isDirectory.boolValue else {
            return false
        }
        return FileManager.default.isExecutableFile(atPath: url.path)
    }

    private static func canonicalPath(_ url: URL) -> String {
        url.resolvingSymlinksInPath().standardizedFileURL.path
    }

    private static func expandPathComponent(_ raw: String, homeDirectory: URL) -> String {
        if raw == "~" {
            return homeDirectory.path
        }
        if raw.hasPrefix("~/") {
            return homeDirectory.appendingPathComponent(String(raw.dropFirst(2))).path
        }
        return raw
    }

    private static func checkShimAheadInPath(
        paths: ClaudeAccountPaths,
        environment: [String: String],
        homeDirectory: URL
    ) -> Bool {
        let canonicalShimDir = canonicalPath(paths.shimDirURL)
        let canonicalShim = canonicalPath(paths.shimURL)

        if let pathValue = environment["PATH"] {
            var sawOtherClaude = false
            for rawEntry in pathValue.split(separator: ":") {
                let entry = expandPathComponent(String(rawEntry), homeDirectory: homeDirectory)
                guard !entry.isEmpty else { continue }
                let entryURL = URL(fileURLWithPath: entry, isDirectory: true)
                if canonicalPath(entryURL) == canonicalShimDir {
                    if !sawOtherClaude {
                        return true
                    }
                    break
                }
                let candidateClaude = entryURL.appendingPathComponent("claude", isDirectory: false)
                if isExecutableRegularFile(candidateClaude),
                   canonicalPath(candidateClaude) != canonicalShim {
                    sawOtherClaude = true
                }
            }
        }

        return isShimPrependedInShellProfiles(
            shimDirURL: paths.shimDirURL,
            homeDirectory: homeDirectory
        )
    }

    private static func isShimPrependedInShellProfiles(
        shimDirURL: URL,
        homeDirectory: URL
    ) -> Bool {
        let relativeRCFiles = [
            ".zshrc",
            ".zprofile",
            ".bashrc",
            ".bash_profile",
            ".profile",
            ".config/fish/config.fish"
        ]

        let shimPath = shimDirURL.path
        let canonicalShimPath = canonicalPath(shimDirURL)
        let homePath = homeDirectory.path
        var candidateTokens: [String] = [shimPath]
        if canonicalShimPath != shimPath {
            candidateTokens.append(canonicalShimPath)
        }
        if shimPath.hasPrefix(homePath + "/") {
            let relative = String(shimPath.dropFirst(homePath.count))
            candidateTokens.append("$HOME" + relative)
            candidateTokens.append("${HOME}" + relative)
            candidateTokens.append("~" + relative)
        }

        for relativeRC in relativeRCFiles {
            let rcURL = homeDirectory.appendingPathComponent(relativeRC, isDirectory: false)
            guard let contents = try? String(contentsOf: rcURL, encoding: .utf8) else {
                continue
            }
            for rawLine in contents.split(whereSeparator: \.isNewline) {
                let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
                if trimmed.isEmpty || trimmed.hasPrefix("#") {
                    continue
                }
                for token in candidateTokens {
                    if relativeRC.hasSuffix("config.fish"),
                       trimmed.contains(token),
                       trimmed.contains("fish_add_path"),
                       !trimmed.contains("--append"),
                       !trimmed.contains(" -a") {
                        return true
                    }
                    if let pathAssignRange = trimmed.range(of: "PATH="),
                       let tokenRange = trimmed.range(
                           of: token,
                           range: pathAssignRange.upperBound..<trimmed.endIndex
                       ) {
                        let restRange = pathAssignRange.upperBound..<trimmed.endIndex
                        if let pathVarRange = trimmed.range(of: "$PATH", range: restRange)
                            ?? trimmed.range(of: "${PATH}", range: restRange) {
                            if tokenRange.lowerBound < pathVarRange.lowerBound {
                                return true
                            }
                        } else {
                            return true
                        }
                    }
                }
            }
        }

        return false
    }

    private static func resolveOfficialClaudeForDefaultProfile(
        realClaudeURL: URL?,
        paths: ClaudeAccountPaths,
        environment: [String: String] = ProcessInfo.processInfo.environment,
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> URL? {
        let excludedTargets = Set(
            [paths.shimURL, paths.defaultManagerURL].map(canonicalPath)
        )
        if let realClaudeURL, !excludedTargets.contains(canonicalPath(realClaudeURL)) {
            return realClaudeURL
        }
        return resolveRealClaudeExecutable(
            configured: nil,
            paths: paths,
            managerURL: nil,
            environment: environment,
            homeDirectory: homeDirectory
        )
    }

    private static func resolveRealClaudeExecutable(
        configured: URL?,
        paths: ClaudeAccountPaths,
        managerURL: URL?,
        environment: [String: String],
        homeDirectory: URL
    ) -> URL? {
        let excludedTargets = Set(
            [paths.shimURL, paths.defaultManagerURL, managerURL]
                .compactMap { $0 }
                .map(canonicalPath)
        )

        func isValidRealClaude(_ url: URL) -> Bool {
            guard isExecutableRegularFile(url) else { return false }
            return !excludedTargets.contains(canonicalPath(url))
        }

        if let explicit = environment["CLAUDE_ACCOUNT_REAL_CLAUDE"]?.trimmingCharacters(in: .whitespacesAndNewlines),
           !explicit.isEmpty {
            let url = URL(fileURLWithPath: expandPathComponent(explicit, homeDirectory: homeDirectory), isDirectory: false)
            if isValidRealClaude(url) {
                return url
            }
        }

        if let configured, isValidRealClaude(configured) {
            return configured
        }

        if let pathValue = environment["PATH"] {
            for rawEntry in pathValue.split(separator: ":") {
                let entry = expandPathComponent(String(rawEntry), homeDirectory: homeDirectory)
                guard !entry.isEmpty else { continue }
                let candidate = URL(fileURLWithPath: entry, isDirectory: true)
                    .appendingPathComponent("claude", isDirectory: false)
                if isValidRealClaude(candidate) {
                    return candidate
                }
            }
        }

        let localBinCandidate = homeDirectory.appendingPathComponent(".local/bin/claude", isDirectory: false)
        if isValidRealClaude(localBinCandidate) {
            return localBinCandidate
        }

        if canonicalPath(homeDirectory) == canonicalPath(FileManager.default.homeDirectoryForCurrentUser) {
            let systemFallbacks = [
                URL(fileURLWithPath: "/opt/homebrew/bin/claude", isDirectory: false),
                URL(fileURLWithPath: "/usr/local/bin/claude", isDirectory: false)
            ]
            for candidate in systemFallbacks where isValidRealClaude(candidate) {
                return candidate
            }
        }

        return nil
    }
}

private struct RawVersionProbe: Decodable {
    let version: Int?

    enum CodingKeys: String, CodingKey {
        case version
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        if container.contains(.version) {
            self.version = try container.decode(Int.self, forKey: .version)
        } else {
            self.version = nil
        }
    }
}

private struct RawStateFile: Decodable {
    let active: String?
    let realClaude: String?
    let profiles: [String: RawProfile]?

    enum CodingKeys: String, CodingKey {
        case active
        case realClaude = "real_claude"
        case profiles
    }
}

private struct RawProfile: Decodable {
    let configDir: String
    let createdAt: UInt64?
    let authKind: ProfileAuthKind

    enum CodingKeys: String, CodingKey {
        case configDir = "config_dir"
        case createdAt = "created_at"
        case authentication
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.configDir = try container.decode(String.self, forKey: .configDir)
        self.createdAt = try container.decodeIfPresent(UInt64.self, forKey: .createdAt)
        if let rawAuth = try container.decodeIfPresent(String.self, forKey: .authentication) {
            switch rawAuth {
            case "oauth", "o_auth":
                self.authKind = .oauth
            case "api":
                self.authKind = .unsupportedApi
            default:
                throw ClaudeAccountError.malformedState("unsupported profile authentication `\(rawAuth)`")
            }
        } else {
            self.authKind = .oauth
        }
    }
}

private struct AllowlistedAuthStatus: Decodable {
    let loggedIn: Bool
    let email: String?
    let subscriptionType: String?
    let plan: String?
    let planTier: String?
    let orgName: String?
    let authMethod: String?

    enum CodingKeys: String, CodingKey {
        case loggedIn
        case email
        case subscriptionType
        case plan
        case planTier
        case orgName
        case authMethod
    }
}
