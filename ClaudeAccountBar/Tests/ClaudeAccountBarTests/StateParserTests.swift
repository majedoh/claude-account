import Darwin
import Foundation
import os
import XCTest
@testable import ClaudeAccountBar

final class StateParserTests: XCTestCase {

    // MARK: - Helpers

    private func makeTempDirectory(prefix: String = "ClaudeAccountBarTests") throws -> URL {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(prefix)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        addTeardownBlock {
            try? FileManager.default.removeItem(at: base)
        }
        return base
    }

    private func makeExecutableFile(at url: URL, content: String = "#!/bin/sh\nexit 0\n") throws {
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        let data = Data(content.utf8)
        try data.write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
    }

    // MARK: - state.json Parsing

    func testParseValidStateV1SortsProfilesAndMapsFields() throws {
        let json = """
        {
          "version": 1,
          "active": "work",
          "real_claude": "/opt/homebrew/bin/claude",
          "profiles": {
            "work": {
              "config_dir": "/tmp/profiles/work",
              "created_at": 1700000000,
              "authentication": "oauth"
            },
            "alpha": {
              "config_dir": "/tmp/profiles/alpha",
              "created_at": 1700000100,
              "authentication": "o_auth"
            },
            "personal": {
              "config_dir": "/tmp/profiles/personal",
              "created_at": 1700000200
            }
          }
        }
        """

        let state = try ClaudeAccountService.parseStateData(Data(json.utf8))

        XCTAssertEqual(state.version, 1)
        XCTAssertEqual(state.active, "work")
        XCTAssertEqual(state.realClaude?.path, "/opt/homebrew/bin/claude")
        XCTAssertEqual(state.profiles.map(\.name), ["alpha", "personal", "work"])
        XCTAssertEqual(state.profiles.map(\.index), [1, 2, 3])
        XCTAssertEqual(state.profiles.map(\.isActive), [false, false, true])

        let alpha = state.profiles[0]
        XCTAssertEqual(alpha.configDir.path, "/tmp/profiles/alpha")
        XCTAssertEqual(alpha.createdAt, Date(timeIntervalSince1970: 1_700_000_100))
        XCTAssertEqual(alpha.authKind, .oauth)

        let personal = state.profiles[1]
        XCTAssertEqual(personal.authKind, .oauth)

        let work = state.profiles[2]
        XCTAssertEqual(work.createdAt, Date(timeIntervalSince1970: 1_700_000_000))
        XCTAssertEqual(work.authKind, .oauth)
    }

    func testParseEmptyProfilesState() throws {
        let json = """
        {
          "version": 1,
          "active": null,
          "real_claude": null,
          "profiles": {}
        }
        """

        let state = try ClaudeAccountService.parseStateData(Data(json.utf8))

        XCTAssertEqual(state.version, 1)
        XCTAssertNil(state.active)
        XCTAssertNil(state.realClaude)
        XCTAssertTrue(state.profiles.isEmpty)
    }

    func testParseStateRejectsUnsupportedVersion() {
        let json = """
        {
          "version": 2,
          "active": null,
          "profiles": {}
        }
        """

        XCTAssertThrowsError(try ClaudeAccountService.parseStateData(Data(json.utf8))) { error in
            XCTAssertEqual(error as? ClaudeAccountError, .unsupportedStateVersion(2))
        }
    }

    func testParseStateRejectsMalformedJSON() {
        let invalidData = Data("{ not valid json".utf8)

        XCTAssertThrowsError(try ClaudeAccountService.parseStateData(invalidData)) { error in
            guard case ClaudeAccountError.malformedState = error else {
                XCTFail("Expected .malformedState, got \(error)")
                return
            }
        }
    }

    func testParseStateRejectsUnsupportedApiProfile() {
        let json = """
        {
          "version": 1,
          "active": "gateway",
          "profiles": {
            "gateway": {
              "config_dir": "/tmp/profiles/gateway",
              "created_at": 1700000000,
              "authentication": "api"
            }
          }
        }
        """

        XCTAssertThrowsError(try ClaudeAccountService.parseStateData(Data(json.utf8))) { error in
            XCTAssertEqual(error as? ClaudeAccountError, .unsupportedApiProfile(name: "gateway"))
        }
    }

    func testParseStateRejectsCaseCollision() {
        let json = """
        {
          "version": 1,
          "active": "work",
          "profiles": {
            "work": {
              "config_dir": "/tmp/profiles/work",
              "created_at": 1700000000
            },
            "Work": {
              "config_dir": "/tmp/profiles/Work",
              "created_at": 1700000010
            }
          }
        }
        """

        XCTAssertThrowsError(try ClaudeAccountService.parseStateData(Data(json.utf8))) { error in
            guard case let ClaudeAccountError.caseCollision(first, second) = error else {
                XCTFail("Expected .caseCollision, got \(error)")
                return
            }
            XCTAssertEqual(Set([first, second]), Set(["work", "Work"]))
        }
    }

    // MARK: - Path Resolution & Health

    func testPathsResolveNativeApplicationSupportByDefault() throws {
        let home = try makeTempDirectory(prefix: "home-native")

        let paths = ClaudeAccountPaths.resolve(
            customHomePath: "",
            environment: [:],
            homeDirectory: home
        )

        let expectedRoot = home.appendingPathComponent("Library/Application Support/claude-account", isDirectory: true)
        XCTAssertEqual(paths.configDir.standardizedFileURL, expectedRoot.standardizedFileURL)
        XCTAssertEqual(paths.dataDir.standardizedFileURL, expectedRoot.standardizedFileURL)
        XCTAssertEqual(
            paths.stateFileURL.standardizedFileURL,
            expectedRoot.appendingPathComponent("state.json").standardizedFileURL
        )
        XCTAssertFalse(paths.hasDualStateConflict)
    }

    func testPathsResolveEnvironmentAndCustomHomeOverrides() throws {
        let home = try makeTempDirectory(prefix: "home-override")
        let envRoot = try makeTempDirectory(prefix: "env-root")
        let customRoot = try makeTempDirectory(prefix: "custom-root")

        let envPaths = ClaudeAccountPaths.resolve(
            customHomePath: "",
            environment: ["CLAUDE_ACCOUNT_HOME": envRoot.path],
            homeDirectory: home
        )
        XCTAssertEqual(envPaths.configDir.standardizedFileURL, envRoot.standardizedFileURL)
        XCTAssertEqual(envPaths.dataDir.standardizedFileURL, envRoot.standardizedFileURL)
        XCTAssertEqual(
            envPaths.stateFileURL.standardizedFileURL,
            envRoot.appendingPathComponent("state.json").standardizedFileURL
        )
        XCTAssertFalse(envPaths.hasDualStateConflict)

        let customPaths = ClaudeAccountPaths.resolve(
            customHomePath: customRoot.path,
            environment: ["CLAUDE_ACCOUNT_HOME": envRoot.path],
            homeDirectory: home
        )
        XCTAssertEqual(customPaths.configDir.standardizedFileURL, customRoot.standardizedFileURL)
        XCTAssertEqual(customPaths.dataDir.standardizedFileURL, customRoot.standardizedFileURL)
        XCTAssertFalse(customPaths.hasDualStateConflict)
    }

    func testPathsResolveFallsBackToXDGLegacyWhenApplicationSupportMissing() throws {
        let home = try makeTempDirectory(prefix: "home-legacy")
        let legacyConfig = home.appendingPathComponent(".config/claude-account", isDirectory: true)
        let legacyData = home.appendingPathComponent(".local/share/claude-account", isDirectory: true)
        try FileManager.default.createDirectory(at: legacyConfig, withIntermediateDirectories: true)
        try Data("{\"version\":1,\"profiles\":{}}\n".utf8)
            .write(to: legacyConfig.appendingPathComponent("state.json"))

        let paths = ClaudeAccountPaths.resolve(
            customHomePath: "",
            environment: [:],
            homeDirectory: home
        )

        XCTAssertEqual(paths.configDir.standardizedFileURL, legacyConfig.standardizedFileURL)
        XCTAssertEqual(paths.dataDir.standardizedFileURL, legacyData.standardizedFileURL)
        XCTAssertEqual(
            paths.stateFileURL.standardizedFileURL,
            legacyConfig.appendingPathComponent("state.json").standardizedFileURL
        )
        XCTAssertFalse(paths.hasDualStateConflict)
    }

    func testPathsResolveDetectsDualStateConflict() throws {
        let home = try makeTempDirectory(prefix: "home-conflict")
        let nativeDir = home.appendingPathComponent("Library/Application Support/claude-account", isDirectory: true)
        let legacyDir = home.appendingPathComponent(".config/claude-account", isDirectory: true)
        try FileManager.default.createDirectory(at: nativeDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: legacyDir, withIntermediateDirectories: true)
        try Data("{\"version\":1,\"profiles\":{}}\n".utf8)
            .write(to: nativeDir.appendingPathComponent("state.json"))
        try Data("{\"version\":1,\"profiles\":{}}\n".utf8)
            .write(to: legacyDir.appendingPathComponent("state.json"))

        let paths = ClaudeAccountPaths.resolve(
            customHomePath: "",
            environment: [:],
            homeDirectory: home
        )

        XCTAssertTrue(paths.hasDualStateConflict)

        let service = ClaudeAccountService(runner: MockSubprocessRunner())
        let health = service.checkHealth(
            paths: paths,
            customManagerPath: "",
            stateFile: nil,
            environment: [:],
            homeDirectory: home
        )
        XCTAssertFalse(health.isHealthy)
    }

    // MARK: - Output Parsers

    func testParseListOutput() {
        let sample = """
          alpha
        * work
          personal
        """
        let parsed = ClaudeAccountService.parseListOutput(sample)
        XCTAssertEqual(parsed.profiles, ["alpha", "work", "personal"])
        XCTAssertEqual(parsed.active, "work")

        let emptySample = "No profiles. Add one with `claude account add NAME`.\n"
        let emptyParsed = ClaudeAccountService.parseListOutput(emptySample)
        XCTAssertTrue(emptyParsed.profiles.isEmpty)
        XCTAssertNil(emptyParsed.active)
    }

    func testParseAuthStatusOutput() {
        let json = #"{"loggedIn":true,"email":"a@b.com","subscriptionType":"max","orgName":"Acme","authMethod":"claude.ai"}"#
        let parsed = ClaudeAccountService.parseAuthStatusOutput(json)

        XCTAssertNotNil(parsed)
        XCTAssertEqual(parsed?.loggedIn, true)
        XCTAssertEqual(parsed?.email, "a@b.com")
        XCTAssertEqual(parsed?.planTier, "max")
        XCTAssertEqual(parsed?.orgName, "Acme")
        XCTAssertEqual(parsed?.authMethod, "claude.ai")

        XCTAssertNil(ClaudeAccountService.parseAuthStatusOutput("not json"))
    }

    // MARK: - ProfileNameValidator

    func testProfileNameValidatorAcceptsValidNames() throws {
        XCTAssertEqual(try ProfileNameValidator.validate("work"), "work")
        XCTAssertEqual(try ProfileNameValidator.validate("personal-2"), "personal-2")
        XCTAssertEqual(try ProfileNameValidator.validate("team_account"), "team_account")
    }

    func testProfileNameValidatorRejectsInvalidNamesAndCollisions() {
        XCTAssertThrowsError(try ProfileNameValidator.validate("")) { error in
            XCTAssertEqual(error as? ProfileNameValidationError, .empty)
        }

        for candidate in ["../work", ".work", "work space", "work/personal", "-bad"] {
            XCTAssertThrowsError(
                try ProfileNameValidator.validate(candidate),
                "Expected validation failure for \(candidate)"
            ) { error in
                XCTAssertTrue(error is ProfileNameValidationError)
            }
        }

        let tooLong = String(repeating: "a", count: 33)
        XCTAssertThrowsError(try ProfileNameValidator.validate(tooLong)) { error in
            XCTAssertEqual(error as? ProfileNameValidationError, .tooLong(maxLength: 32))
        }

        XCTAssertThrowsError(try ProfileNameValidator.validate("work", existingNames: ["work"])) { error in
            XCTAssertEqual(error as? ProfileNameValidationError, .alreadyExists(existingName: "work"))
        }

        XCTAssertThrowsError(try ProfileNameValidator.validate("Work", existingNames: ["work"])) { error in
            XCTAssertEqual(error as? ProfileNameValidationError, .caseCollision(existingName: "work"))
        }
    }

    // MARK: - SubprocessRunner & Mock Verification

    func testSubprocessBuildEnvironmentStripsAndPreservesAuthVariables() {
        XCTAssertEqual(
            SubprocessRunner.strippedAuthEnvKeys,
            ["ANTHROPIC_API_KEY", "ANTHROPIC_AUTH_TOKEN", "CLAUDE_CODE_OAUTH_TOKEN"]
        )

        let base = [
            "PATH": "/usr/bin:/bin",
            "ANTHROPIC_API_KEY": "secret-api-key",
            "ANTHROPIC_AUTH_TOKEN": "secret-auth-token",
            "CLAUDE_CODE_OAUTH_TOKEN": "secret-oauth-token",
            "CLAUDE_CONFIG_DIR": "/tmp/stale-config",
            "CLAUDE_SECURESTORAGE_CONFIG_DIR": "/tmp/stale-secure"
        ]
        let overrides = [
            "CLAUDE_CONFIG_DIR": "/tmp/profiles/work",
            "CLAUDE_SECURESTORAGE_CONFIG_DIR": "/tmp/profiles/work"
        ]

        let strippedEnv = SubprocessRunner.buildEnvironment(
            base: base,
            overrides: overrides,
            preserveAuthEnvironment: false
        )
        XCTAssertNil(strippedEnv["ANTHROPIC_API_KEY"])
        XCTAssertNil(strippedEnv["ANTHROPIC_AUTH_TOKEN"])
        XCTAssertNil(strippedEnv["CLAUDE_CODE_OAUTH_TOKEN"])
        XCTAssertNil(strippedEnv["CLAUDE_ACCOUNT_PRESERVE_AUTH_ENV"])
        XCTAssertEqual(strippedEnv["PATH"], "/usr/bin:/bin")
        XCTAssertEqual(strippedEnv["CLAUDE_CONFIG_DIR"], "/tmp/profiles/work")
        XCTAssertEqual(strippedEnv["CLAUDE_SECURESTORAGE_CONFIG_DIR"], "/tmp/profiles/work")

        let preservedEnv = SubprocessRunner.buildEnvironment(
            base: base,
            overrides: overrides,
            preserveAuthEnvironment: true
        )
        XCTAssertEqual(preservedEnv["ANTHROPIC_API_KEY"], "secret-api-key")
        XCTAssertEqual(preservedEnv["ANTHROPIC_AUTH_TOKEN"], "secret-auth-token")
        XCTAssertEqual(preservedEnv["CLAUDE_CODE_OAUTH_TOKEN"], "secret-oauth-token")
        XCTAssertEqual(preservedEnv["CLAUDE_ACCOUNT_PRESERVE_AUTH_ENV"], "1")
        XCTAssertEqual(preservedEnv["CLAUDE_CONFIG_DIR"], "/tmp/profiles/work")
        XCTAssertEqual(preservedEnv["CLAUDE_SECURESTORAGE_CONFIG_DIR"], "/tmp/profiles/work")
    }

    func testSubprocessRunnerTimeoutThrowsTimedOut() async {
        let runner = SubprocessRunner()
        let command = SubprocessCommand(
            executableURL: URL(fileURLWithPath: "/bin/sleep"),
            arguments: ["5"],
            timeout: .milliseconds(150)
        )

        do {
            _ = try await runner.run(command)
            XCTFail("Expected SubprocessError.timedOut")
        } catch let error as SubprocessError {
            guard case .timedOut = error else {
                XCTFail("Expected .timedOut, got \(error)")
                return
            }
        } catch {
            XCTFail("Unexpected error type: \(error)")
        }
    }

    func testServiceCommandsWithMockSubprocessRunner() async throws {
        let root = try makeTempDirectory(prefix: "service-mock")
        let fakeManager = root.appendingPathComponent("libexec/claude-account")
        let fakeRealClaude = root.appendingPathComponent("bin/real-claude")
        try makeExecutableFile(at: fakeManager)
        try makeExecutableFile(at: fakeRealClaude)

        let paths = ClaudeAccountPaths.resolve(
            customHomePath: root.path,
            environment: [:],
            homeDirectory: root
        )

        let mock = MockSubprocessRunner { command in
            if command.arguments == ["auth", "status", "--json"] {
                return SubprocessResult(
                    exitCode: 0,
                    stdout: #"{"loggedIn":true,"email":"a@b.com","subscriptionType":"max"}"#,
                    stderr: "",
                    timedOut: false
                )
            }
            return SubprocessResult(exitCode: 0, stdout: "", stderr: "", timedOut: false)
        }
        let service = ClaudeAccountService(runner: mock)

        try await service.switchAccount(
            to: "work",
            paths: paths,
            customManagerPath: fakeManager.path,
            preserveAuthEnvironment: false
        )

        try await service.removeProfile(
            name: "work",
            purge: true,
            force: true,
            paths: paths,
            customManagerPath: fakeManager.path,
            preserveAuthEnvironment: false
        )

        try await service.removeProfile(
            name: "personal",
            purge: false,
            force: false,
            paths: paths,
            customManagerPath: fakeManager.path,
            preserveAuthEnvironment: false
        )

        let workDir = paths.profilesDirURL.appendingPathComponent("work", isDirectory: true)
        let profile = AccountProfile(
            name: "work",
            configDir: workDir,
            createdAt: Date(timeIntervalSince1970: 1_700_000_000),
            isActive: true,
            index: 1
        )
        let verification = await service.verifyAuthStatus(
            for: profile,
            paths: paths,
            realClaudeURL: fakeRealClaude,
            preserveAuthEnvironment: false
        )

        let recorded = mock.recordedCommands
        XCTAssertEqual(recorded.count, 4)

        XCTAssertEqual(recorded[0].executableURL.standardizedFileURL, fakeManager.standardizedFileURL)
        XCTAssertEqual(recorded[0].arguments, ["use", "work"])
        XCTAssertFalse(recorded[0].preserveAuthEnvironment)

        XCTAssertEqual(recorded[1].executableURL.standardizedFileURL, fakeManager.standardizedFileURL)
        XCTAssertEqual(recorded[1].arguments, ["remove", "work", "--purge", "--yes", "--force"])
        XCTAssertFalse(recorded[1].preserveAuthEnvironment)

        XCTAssertEqual(recorded[2].executableURL.standardizedFileURL, fakeManager.standardizedFileURL)
        XCTAssertEqual(recorded[2].arguments, ["remove", "personal"])
        XCTAssertFalse(recorded[2].preserveAuthEnvironment)

        XCTAssertEqual(recorded[3].executableURL.standardizedFileURL, fakeRealClaude.standardizedFileURL)
        XCTAssertEqual(recorded[3].arguments, ["auth", "status", "--json"])
        XCTAssertEqual(recorded[3].environmentOverrides["CLAUDE_CONFIG_DIR"], workDir.path)
        XCTAssertEqual(recorded[3].environmentOverrides["CLAUDE_SECURESTORAGE_CONFIG_DIR"], workDir.path)
        XCTAssertFalse(recorded[3].preserveAuthEnvironment)

        guard case let .verified(loggedIn, email, planTier, _, _, _) = verification else {
            XCTFail("Expected .verified state, got \(verification)")
            return
        }
        XCTAssertTrue(loggedIn)
        XCTAssertEqual(email, "a@b.com")
        XCTAssertEqual(planTier, "max")
    }

    // MARK: - ConfigSyncService

    func testConfigSyncAllowlistAndSymlinkLifecycle() throws {
        XCTAssertTrue(ConfigSyncService.isAllowedItemName("CLAUDE.md"))
        XCTAssertTrue(ConfigSyncService.isAllowedItemName("settings.json"))
        XCTAssertTrue(ConfigSyncService.isAllowedItemName("commands"))
        XCTAssertTrue(ConfigSyncService.isAllowedItemName("agents"))

        for rejected in [
            ".credentials.json",
            "session.lock",
            "auth.json",
            "token",
            ".env",
            "../CLAUDE.md",
            "",
            ".claude.json"
        ] {
            XCTAssertFalse(
                ConfigSyncService.isAllowedItemName(rejected),
                "Expected isAllowedItemName(\(rejected)) to be false"
            )
        }

        let root = try makeTempDirectory(prefix: "config-sync")
        let globalDir = root.appendingPathComponent("global-claude", isDirectory: true)
        let profileDir = root.appendingPathComponent("profile-work", isDirectory: true)
        try FileManager.default.createDirectory(at: globalDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: profileDir, withIntermediateDirectories: true)

        try Data("# Global Rules\n".utf8)
            .write(to: globalDir.appendingPathComponent("CLAUDE.md"))
        try Data("{\"theme\":\"global\"}\n".utf8)
            .write(to: globalDir.appendingPathComponent("settings.json"))
        let commandsDir = globalDir.appendingPathComponent("commands", isDirectory: true)
        try FileManager.default.createDirectory(at: commandsDir, withIntermediateDirectories: true)
        try Data("cmd".utf8).write(to: commandsDir.appendingPathComponent("review.md"))

        // Pre-existing local settings.json must never be overwritten.
        let localSettingsURL = profileDir.appendingPathComponent("settings.json")
        try Data("{\"theme\":\"local-only\"}\n".utf8).write(to: localSettingsURL)

        let syncService = ConfigSyncService(globalClaudeDir: globalDir)
        let report = try syncService.sync(items: Set(ConfigSyncItem.allCases), toProfileDir: profileDir)

        XCTAssertEqual(Set(report.linkedItems), Set(["CLAUDE.md", "commands"]))
        XCTAssertEqual(report.skippedExistingItems, ["settings.json"])
        XCTAssertEqual(report.missingSourceItems, ["agents"])

        let linkedClaudeMD = profileDir.appendingPathComponent("CLAUDE.md")
        let claudeAttrs = try FileManager.default.attributesOfItem(atPath: linkedClaudeMD.path)
        XCTAssertEqual(claudeAttrs[.type] as? FileAttributeType, .typeSymbolicLink)

        let linkedCommands = profileDir.appendingPathComponent("commands")
        let cmdAttrs = try FileManager.default.attributesOfItem(atPath: linkedCommands.path)
        XCTAssertEqual(cmdAttrs[.type] as? FileAttributeType, .typeSymbolicLink)

        let localAttrs = try FileManager.default.attributesOfItem(atPath: localSettingsURL.path)
        XCTAssertNotEqual(localAttrs[.type] as? FileAttributeType, .typeSymbolicLink)
        XCTAssertEqual(try String(contentsOf: localSettingsURL, encoding: .utf8), "{\"theme\":\"local-only\"}\n")

        let removed = try syncService.removeManagedSymlinks(fromProfileDir: profileDir)
        XCTAssertEqual(Set(removed), Set(["CLAUDE.md", "commands"]))
        XCTAssertFalse(FileManager.default.fileExists(atPath: linkedClaudeMD.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: linkedCommands.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: localSettingsURL.path))
        XCTAssertEqual(try String(contentsOf: localSettingsURL, encoding: .utf8), "{\"theme\":\"local-only\"}\n")
    }

    // MARK: - StateFileWatcher

    func testStateFileWatcherDetectsAtomicRenameWithin500ms() async throws {
        let watchDir = try makeTempDirectory(prefix: "watcher")
        let stateURL = watchDir.appendingPathComponent("state.json")
        let tmpURL = watchDir.appendingPathComponent("state.json.tmp")

        try Data("{\"version\":1,\"active\":null,\"profiles\":{}}\n".utf8).write(to: stateURL)

        let counter = CallbackCounter()
        let watcher = StateFileWatcher(
            directoryURL: watchDir,
            stateFileName: "state.json",
            debounceInterval: 0.05
        ) {
            counter.record()
        }
        watcher.start()
        defer { watcher.stop() }

        // Allow DispatchSource registration before performing the atomic rename.
        try await Task.sleep(for: .milliseconds(50))

        try Data("{\"version\":1,\"active\":\"work\",\"profiles\":{}}\n".utf8).write(to: tmpURL)
        let renameResult = tmpURL.path.withCString { src in
            stateURL.path.withCString { dst in
                Darwin.rename(src, dst)
            }
        }
        XCTAssertEqual(renameResult, 0)

        let didFire = await counter.waitForFirstCall(timeout: .milliseconds(500))
        XCTAssertTrue(didFire, "StateFileWatcher did not fire within 500ms after atomic rename")
    }
}

// MARK: - Test Doubles

private final class MockSubprocessRunner: SubprocessRunning, @unchecked Sendable {
    private let state = OSAllocatedUnfairLock(initialState: [SubprocessCommand]())
    private let handler: @Sendable (SubprocessCommand) throws -> SubprocessResult

    init(
        handler: @escaping @Sendable (SubprocessCommand) throws -> SubprocessResult = { _ in
            SubprocessResult(exitCode: 0, stdout: "", stderr: "", timedOut: false)
        }
    ) {
        self.handler = handler
    }

    var recordedCommands: [SubprocessCommand] {
        state.withLock { $0 }
    }

    func run(_ command: SubprocessCommand) async throws -> SubprocessResult {
        state.withLock { $0.append(command) }
        return try handler(command)
    }
}

private final class CallbackCounter: @unchecked Sendable {
    private let lock = OSAllocatedUnfairLock(
        initialState: (count: 0, waiter: nil as CheckedContinuation<Bool, Never>?)
    )

    func record() {
        let waiter = lock.withLock { state -> CheckedContinuation<Bool, Never>? in
            state.count += 1
            let pending = state.waiter
            state.waiter = nil
            return pending
        }
        waiter?.resume(returning: true)
    }

    func waitForFirstCall(timeout: Duration) async -> Bool {
        if lock.withLock({ $0.count > 0 }) {
            return true
        }
        return await withCheckedContinuation { continuation in
            let alreadyFired = lock.withLock { state -> Bool in
                if state.count > 0 {
                    return true
                }
                state.waiter = continuation
                return false
            }
            if alreadyFired {
                continuation.resume(returning: true)
                return
            }
            Task.detached { [self] in
                try? await Task.sleep(for: timeout)
                let pending = self.lock.withLock { state -> CheckedContinuation<Bool, Never>? in
                    let w = state.waiter
                    state.waiter = nil
                    return w
                }
                pending?.resume(returning: false)
            }
        }
    }
}
