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
        XCTAssertTrue(ConfigSyncService.isAllowedItemName("skills"))
        XCTAssertTrue(ConfigSyncItem.skills.isDirectory)
        XCTAssertEqual(ConfigSyncItem.skills.displayName, "skills/")

        for rejected in [
            ".credentials.json",
            "session.lock",
            "auth.json",
            "token",
            ".env",
            "../CLAUDE.md",
            "skills/.credentials.json",
            "oauth.json",
            "secret.json",
            "keychain.db",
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
        let skillsDir = globalDir.appendingPathComponent("skills/review", isDirectory: true)
        try FileManager.default.createDirectory(at: skillsDir, withIntermediateDirectories: true)
        try Data("# Review Skill\n".utf8).write(to: skillsDir.appendingPathComponent("SKILL.md"))

        // Credential/session files inside globalDir must never be synced.
        try Data("{\"secret\":\"nope\"}\n".utf8)
            .write(to: globalDir.appendingPathComponent(".credentials.json"))
        try Data("lock".utf8)
            .write(to: globalDir.appendingPathComponent("session.lock"))
        try Data("{\"auth\":true}\n".utf8)
            .write(to: globalDir.appendingPathComponent("auth.json"))

        // Pre-existing local settings.json must never be overwritten.
        let localSettingsURL = profileDir.appendingPathComponent("settings.json")
        try Data("{\"theme\":\"local-only\"}\n".utf8).write(to: localSettingsURL)

        let syncService = ConfigSyncService(globalClaudeDir: globalDir)
        let report = try syncService.sync(items: Set(ConfigSyncItem.allCases), toProfileDir: profileDir)

        XCTAssertEqual(Set(report.linkedItems), Set(["CLAUDE.md", "commands", "skills"]))
        XCTAssertEqual(report.skippedExistingItems, ["settings.json"])
        XCTAssertEqual(report.missingSourceItems, ["agents"])

        let linkedClaudeMD = profileDir.appendingPathComponent("CLAUDE.md")
        let claudeAttrs = try FileManager.default.attributesOfItem(atPath: linkedClaudeMD.path)
        XCTAssertEqual(claudeAttrs[.type] as? FileAttributeType, .typeSymbolicLink)

        let linkedCommands = profileDir.appendingPathComponent("commands")
        let cmdAttrs = try FileManager.default.attributesOfItem(atPath: linkedCommands.path)
        XCTAssertEqual(cmdAttrs[.type] as? FileAttributeType, .typeSymbolicLink)

        let linkedSkills = profileDir.appendingPathComponent("skills")
        let skillsAttrs = try FileManager.default.attributesOfItem(atPath: linkedSkills.path)
        XCTAssertEqual(skillsAttrs[.type] as? FileAttributeType, .typeSymbolicLink)
        XCTAssertEqual(
            try String(contentsOf: linkedSkills.appendingPathComponent("review/SKILL.md"), encoding: .utf8),
            "# Review Skill\n"
        )

        XCTAssertFalse(FileManager.default.fileExists(atPath: profileDir.appendingPathComponent(".credentials.json").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: profileDir.appendingPathComponent("session.lock").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: profileDir.appendingPathComponent("auth.json").path))

        let localAttrs = try FileManager.default.attributesOfItem(atPath: localSettingsURL.path)
        XCTAssertNotEqual(localAttrs[.type] as? FileAttributeType, .typeSymbolicLink)
        XCTAssertEqual(try String(contentsOf: localSettingsURL, encoding: .utf8), "{\"theme\":\"local-only\"}\n")

        let removed = try syncService.removeManagedSymlinks(fromProfileDir: profileDir)
        XCTAssertEqual(Set(removed), Set(["CLAUDE.md", "commands", "skills"]))
        XCTAssertFalse(FileManager.default.fileExists(atPath: linkedClaudeMD.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: linkedCommands.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: linkedSkills.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: localSettingsURL.path))
        XCTAssertEqual(try String(contentsOf: localSettingsURL, encoding: .utf8), "{\"theme\":\"local-only\"}\n")
    }

    // MARK: - CLI Cross-Checking (Wave 2)

    func testLoadSnapshotCrossChecksCLIListAndCurrent() async throws {
        let root = try makeTempDirectory(prefix: "snapshot-cross-check")
        let fakeManager = root.appendingPathComponent("libexec/claude-account")
        try makeExecutableFile(at: fakeManager)

        let paths = ClaudeAccountPaths.resolve(
            customHomePath: root.path,
            environment: [:],
            homeDirectory: root
        )
        let workDir = paths.profilesDirURL.appendingPathComponent("work", isDirectory: true)
        let personalDir = paths.profilesDirURL.appendingPathComponent("personal", isDirectory: true)
        try FileManager.default.createDirectory(at: workDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: personalDir, withIntermediateDirectories: true)

        let stateJSON = """
        {
          "version": 1,
          "active": "work",
          "real_claude": null,
          "profiles": {
            "work": {
              "config_dir": "\(workDir.path)",
              "created_at": 1700000000,
              "authentication": "oauth"
            },
            "personal": {
              "config_dir": "\(personalDir.path)",
              "created_at": 1700000100,
              "authentication": "oauth"
            }
          }
        }
        """
        try Data(stateJSON.utf8).write(to: paths.stateFileURL)

        let mock = MockSubprocessRunner { command in
            switch command.arguments {
            case ["list"]:
                return SubprocessResult(
                    exitCode: 0,
                    stdout: "  work\n  personal\n* sandbox\n",
                    stderr: "",
                    timedOut: false
                )
            case ["current"]:
                return SubprocessResult(
                    exitCode: 0,
                    stdout: "sandbox\n",
                    stderr: "",
                    timedOut: false
                )
            default:
                return SubprocessResult(exitCode: 0, stdout: "", stderr: "", timedOut: false)
            }
        }

        let service = ClaudeAccountService(runner: mock)
        let snapshot = await service.loadSnapshot(
            paths: paths,
            customManagerPath: fakeManager.path,
            preserveAuthEnvironment: false
        )

        XCTAssertNil(snapshot.errorMessage)
        XCTAssertEqual(snapshot.activeProfileName, "sandbox")
        XCTAssertEqual(snapshot.profiles.map(\.name), ["personal", "sandbox", "work"])
        XCTAssertEqual(snapshot.profiles.map(\.index), [1, 2, 3])
        XCTAssertEqual(snapshot.profiles.map(\.isActive), [false, true, false])
        XCTAssertEqual(
            snapshot.profiles[1].configDir.standardizedFileURL,
            paths.profilesDirURL.appendingPathComponent("sandbox", isDirectory: true).standardizedFileURL
        )
    }

    func testFetchCurrentProfileCLIHandlesNoActiveProfile() async throws {
        let root = try makeTempDirectory(prefix: "cli-no-active")
        let fakeManager = root.appendingPathComponent("libexec/claude-account")
        try makeExecutableFile(at: fakeManager)
        let paths = ClaudeAccountPaths.resolve(customHomePath: root.path, environment: [:], homeDirectory: root)

        let mock = MockSubprocessRunner { _ in
            SubprocessResult(
                exitCode: 1,
                stdout: "",
                stderr: "No active profile selected.\n",
                timedOut: false
            )
        }
        let service = ClaudeAccountService(runner: mock)
        let current = try await service.fetchCurrentProfileCLI(paths: paths, managerURL: fakeManager)
        XCTAssertNil(current)
    }

    // MARK: - LoginItemService

    func testLoginItemServiceLifecycleWithTempBundleAndLaunchAgentsDir() throws {
        let root = try makeTempDirectory(prefix: "login-item")
        let launchAgentsDir = root.appendingPathComponent("LaunchAgents", isDirectory: true)
        let fakeAppBundle = root.appendingPathComponent("ClaudeAccountBar.app", isDirectory: true)
        let fakeExecutable = fakeAppBundle.appendingPathComponent("Contents/MacOS/ClaudeAccountBar", isDirectory: false)
        try makeExecutableFile(at: fakeExecutable)

        let service = LoginItemService(
            launchAgentsDirURL: launchAgentsDir,
            preferredAppBundleURL: fakeAppBundle
        )

        let initial = service.currentStatus(bundleURL: fakeAppBundle)
        XCTAssertFalse(initial.isEnabled)
        XCTAssertEqual(initial.mode, .disabled)
        XCTAssertEqual(
            initial.plistURL.standardizedFileURL,
            launchAgentsDir.appendingPathComponent("com.claudeaccountbar.app.plist").standardizedFileURL
        )

        let enabled = try service.setEnabled(true, bundleURL: fakeAppBundle)
        XCTAssertTrue(enabled.isEnabled)
        XCTAssertEqual(enabled.mode, .launchAgent)
        XCTAssertEqual(enabled.targetExecutablePath, fakeExecutable.path)
        XCTAssertTrue(FileManager.default.fileExists(atPath: service.launchAgentPlistURL.path))

        let plistData = try Data(contentsOf: service.launchAgentPlistURL)
        var format: PropertyListSerialization.PropertyListFormat = .binary
        let rawPlist = try PropertyListSerialization.propertyList(
            from: plistData,
            options: [],
            format: &format
        )
        XCTAssertEqual(format, .xml)

        guard let plistDict = rawPlist as? [String: Any] else {
            XCTFail("Expected dictionary root in LaunchAgent plist")
            return
        }
        XCTAssertEqual(plistDict["Label"] as? String, "com.claudeaccountbar.app")
        XCTAssertEqual(
            plistDict["ProgramArguments"] as? [String],
            [fakeExecutable.path, "--launched-at-login"]
        )
        XCTAssertEqual(plistDict["RunAtLoad"] as? Bool, true)
        XCTAssertEqual(plistDict["KeepAlive"] as? [String: Bool], ["SuccessfulExit": false])
        XCTAssertEqual(plistDict["LimitLoadToSessionType"] as? String, "Aqua")
        XCTAssertEqual(plistDict["ProcessType"] as? String, "Interactive")

        let currentEnabled = service.currentStatus(bundleURL: fakeAppBundle)
        XCTAssertTrue(currentEnabled.isEnabled)
        XCTAssertEqual(currentEnabled.mode, .launchAgent)
        XCTAssertEqual(currentEnabled.targetExecutablePath, fakeExecutable.path)

        let disabled = try service.setEnabled(false, bundleURL: fakeAppBundle)
        XCTAssertFalse(disabled.isEnabled)
        XCTAssertEqual(disabled.mode, .disabled)
        XCTAssertFalse(FileManager.default.fileExists(atPath: service.launchAgentPlistURL.path))
        XCTAssertEqual(service.currentStatus(bundleURL: fakeAppBundle).mode, .disabled)

        // Disabling again when already missing should succeed cleanly.
        let disabledAgain = try service.setEnabled(false, bundleURL: fakeAppBundle)
        XCTAssertFalse(disabledAgain.isEnabled)
        XCTAssertEqual(disabledAgain.mode, .disabled)
    }

    func testLoginItemServiceFallsBackToBundleURLWhenPreferredMissing() throws {
        let root = try makeTempDirectory(prefix: "login-item-fallback")
        let launchAgentsDir = root.appendingPathComponent("LaunchAgents", isDirectory: true)
        let missingPreferred = root.appendingPathComponent("Missing.app", isDirectory: true)
        let fallbackBundle = root.appendingPathComponent("Fallback.app", isDirectory: true)
        let fallbackExecutable = fallbackBundle.appendingPathComponent("Contents/MacOS/ClaudeAccountBar")
        try makeExecutableFile(at: fallbackExecutable)

        let service = LoginItemService(
            launchAgentsDirURL: launchAgentsDir,
            preferredAppBundleURL: missingPreferred
        )
        let status = try service.setEnabled(true, bundleURL: fallbackBundle)
        XCTAssertTrue(status.isEnabled)
        XCTAssertEqual(status.mode, .launchAgent)
        XCTAssertEqual(status.targetExecutablePath, fallbackExecutable.path)
    }

    // MARK: - PathSetupService

    func testPathSetupServiceCreatesZshrcAndIsIdempotent() throws {
        let home = try makeTempDirectory(prefix: "path-setup-zsh")
        let shimDir = home.appendingPathComponent("Library/Application Support/claude-account/bin", isDirectory: true)
        let bypassURL = home.appendingPathComponent("Library/Application Support/claude-account/.use-default-claude", isDirectory: false)
        let service = PathSetupService(homeDirectory: home)

        let zshrcURL = home.appendingPathComponent(".zshrc", isDirectory: false)
        XCTAssertEqual(
            service.targetStartupFileURL(environment: ["SHELL": "/bin/zsh"]).standardizedFileURL,
            zshrcURL.standardizedFileURL
        )
        XCTAssertFalse(FileManager.default.fileExists(atPath: zshrcURL.path))

        let expectedExportLine = "[ ! -f \"\(bypassURL.path)\" ] && export PATH=\"\(shimDir.path):$PATH\""
        let first = try service.configureShellPath(shimDirURL: shimDir, environment: ["SHELL": "/bin/zsh"])
        XCTAssertFalse(first.alreadyConfigured)
        XCTAssertEqual(first.modifiedFileURL.standardizedFileURL, zshrcURL.standardizedFileURL)
        XCTAssertEqual(first.exportLine, expectedExportLine)

        let contentsAfterFirst = try String(contentsOf: zshrcURL, encoding: .utf8)
        XCTAssertTrue(contentsAfterFirst.contains("# Added by ClaudeAccountBar"))
        XCTAssertTrue(contentsAfterFirst.contains(expectedExportLine))

        let second = try service.configureShellPath(shimDirURL: shimDir, environment: ["SHELL": "/bin/zsh"])
        XCTAssertTrue(second.alreadyConfigured)
        XCTAssertEqual(second.modifiedFileURL.standardizedFileURL, zshrcURL.standardizedFileURL)

        let contentsAfterSecond = try String(contentsOf: zshrcURL, encoding: .utf8)
        XCTAssertEqual(contentsAfterSecond, contentsAfterFirst)

        // Verify ClaudeAccountService health check recognizes the configured .zshrc cleanly.
        let paths = ClaudeAccountPaths.resolve(customHomePath: "", environment: [:], homeDirectory: home)
        let health = ClaudeAccountService(runner: MockSubprocessRunner()).checkHealth(
            paths: paths,
            customManagerPath: "",
            stateFile: nil,
            environment: ["PATH": "/usr/bin:/bin"],
            homeDirectory: home
        )
        XCTAssertTrue(health.isShimAheadInPath)
    }

    func testPathSetupServiceAppendsToExistingFileWithoutTrailingNewline() throws {
        let home = try makeTempDirectory(prefix: "path-setup-append")
        let shimDir = home.appendingPathComponent("bin", isDirectory: true)
        let bypassURL = home.appendingPathComponent(".use-default-claude", isDirectory: false)
        let zshrcURL = home.appendingPathComponent(".zshrc", isDirectory: false)
        try Data("alias ll='ls -la'".utf8).write(to: zshrcURL)

        let service = PathSetupService(homeDirectory: home)
        let result = try service.configureShellPath(shimDirURL: shimDir, environment: ["SHELL": "/bin/zsh"])
        XCTAssertFalse(result.alreadyConfigured)

        let expectedExportLine = "[ ! -f \"\(bypassURL.path)\" ] && export PATH=\"\(shimDir.path):$PATH\""
        XCTAssertEqual(result.exportLine, expectedExportLine)
        let expected = "alias ll='ls -la'\n# Added by ClaudeAccountBar\n\(expectedExportLine)\n"
        XCTAssertEqual(try String(contentsOf: zshrcURL, encoding: .utf8), expected)
    }

    func testPathSetupServiceTargetsBashStartupFiles() throws {
        let home = try makeTempDirectory(prefix: "path-setup-bash")
        let shimDir = home.appendingPathComponent("claude-account/bin", isDirectory: true)
        let service = PathSetupService(homeDirectory: home)
        let bashEnv = ["SHELL": "/bin/bash"]

        let bashProfileURL = home.appendingPathComponent(".bash_profile", isDirectory: false)
        XCTAssertEqual(
            service.targetStartupFileURL(environment: bashEnv).standardizedFileURL,
            bashProfileURL.standardizedFileURL
        )

        let profileResult = try service.configureShellPath(shimDirURL: shimDir, environment: bashEnv)
        XCTAssertFalse(profileResult.alreadyConfigured)
        XCTAssertEqual(profileResult.modifiedFileURL.standardizedFileURL, bashProfileURL.standardizedFileURL)
        XCTAssertTrue(try String(contentsOf: bashProfileURL, encoding: .utf8).contains(profileResult.exportLine))

        let profileRepeat = try service.configureShellPath(shimDirURL: shimDir, environment: bashEnv)
        XCTAssertTrue(profileRepeat.alreadyConfigured)

        // When .bashrc exists, SHELL=/bin/bash should target .bashrc instead of .bash_profile.
        let bashrcURL = home.appendingPathComponent(".bashrc", isDirectory: false)
        try Data("# existing bashrc\n".utf8).write(to: bashrcURL)
        XCTAssertEqual(
            service.targetStartupFileURL(environment: bashEnv).standardizedFileURL,
            bashrcURL.standardizedFileURL
        )

        let bashrcResult = try service.configureShellPath(shimDirURL: shimDir, environment: bashEnv)
        XCTAssertFalse(bashrcResult.alreadyConfigured)
        XCTAssertEqual(bashrcResult.modifiedFileURL.standardizedFileURL, bashrcURL.standardizedFileURL)
        let bashrcContents = try String(contentsOf: bashrcURL, encoding: .utf8)
        XCTAssertTrue(bashrcContents.hasPrefix("# existing bashrc\n"))
        XCTAssertTrue(bashrcContents.contains("# Added by ClaudeAccountBar"))
        XCTAssertTrue(bashrcContents.contains(bashrcResult.exportLine))

        let bashrcRepeat = try service.configureShellPath(shimDirURL: shimDir, environment: bashEnv)
        XCTAssertTrue(bashrcRepeat.alreadyConfigured)
    }

    // MARK: - AppSettings

    func testAppSettingsDefaultsWorkingDirectoriesAndLoginItemPersistence() async throws {
        let root = try makeTempDirectory(prefix: "app-settings")
        let launchAgentsDir = root.appendingPathComponent("LaunchAgents", isDirectory: true)
        let fakeAppBundle = root.appendingPathComponent("ClaudeAccountBar.app", isDirectory: true)
        let fakeExecutable = fakeAppBundle.appendingPathComponent("Contents/MacOS/ClaudeAccountBar")
        try makeExecutableFile(at: fakeExecutable)

        let suiteName = "com.claudeaccountbar.tests.\(UUID().uuidString)"
        addTeardownBlock {
            UserDefaults(suiteName: suiteName)?.removePersistentDomain(forName: suiteName)
        }

        await MainActor.run {
            guard let defaults = UserDefaults(suiteName: suiteName) else {
                XCTFail("Failed to create isolated UserDefaults suite")
                return
            }
            defer {
                defaults.removePersistentDomain(forName: suiteName)
            }

            let loginItemService = LoginItemService(
                launchAgentsDirURL: launchAgentsDir,
                preferredAppBundleURL: fakeAppBundle
            )
            let settings = AppSettings(defaults: defaults, loginItemService: loginItemService)

            // Verify Wave 2 defaults
            XCTAssertTrue(settings.dangerouslySkipPermissions)
            XCTAssertFalse(settings.continueSessionOnLaunch)
            XCTAssertTrue(settings.syncSkillsDir)
            XCTAssertEqual(settings.additionalClaudeFlags, "")
            XCTAssertEqual(settings.defaultWorkingDirectoryPath, "")
            XCTAssertEqual(settings.recentWorkingDirectoryPaths, [])
            XCTAssertEqual(settings.menuBarStyleMode, .window)
            XCTAssertEqual(settings.badgeMode, .profileName)
            XCTAssertEqual(settings.preferredTerminal, .terminalApp)
            XCTAssertFalse(settings.launchAtLogin)
            XCTAssertEqual(settings.loginItemMode, .disabled)

            // Record 10 working directories and confirm cap at 8 (most recent first).
            let dirs = (1...10).map { idx in
                root.appendingPathComponent(String(format: "workspace-%02d", idx), isDirectory: true)
            }
            for dir in dirs {
                settings.recordWorkingDirectory(dir.path)
            }

            let expectedAfterCap = Array(dirs.suffix(8).reversed()).map { $0.standardizedFileURL.path }
            XCTAssertEqual(settings.recentWorkingDirectoryPaths.count, 8)
            XCTAssertEqual(settings.recentWorkingDirectoryPaths, expectedAfterCap)
            XCTAssertEqual(settings.defaultWorkingDirectoryPath, dirs[9].standardizedFileURL.path)

            // Re-recording an existing recent folder deduplicates and moves it to front.
            let promotedPath = dirs[4].standardizedFileURL.path
            settings.recordWorkingDirectory(promotedPath + "/.")
            XCTAssertEqual(settings.recentWorkingDirectoryPaths.count, 8)
            XCTAssertEqual(settings.recentWorkingDirectoryPaths.first, promotedPath)
            XCTAssertEqual(
                settings.recentWorkingDirectoryPaths.filter { $0 == promotedPath }.count,
                1
            )
            XCTAssertEqual(settings.defaultWorkingDirectoryPath, promotedPath)

            // Removing a non-active recent folder preserves defaultWorkingDirectoryPath.
            let nonActivePath = dirs[3].standardizedFileURL.path
            settings.removeRecentWorkingDirectory(nonActivePath)
            XCTAssertEqual(settings.recentWorkingDirectoryPaths.count, 7)
            XCTAssertFalse(settings.recentWorkingDirectoryPaths.contains(nonActivePath))
            XCTAssertEqual(settings.defaultWorkingDirectoryPath, promotedPath)

            // Removing the active folder clears defaultWorkingDirectoryPath.
            settings.removeRecentWorkingDirectory(promotedPath)
            XCTAssertEqual(settings.recentWorkingDirectoryPaths.count, 6)
            XCTAssertFalse(settings.recentWorkingDirectoryPaths.contains(promotedPath))
            XCTAssertEqual(settings.defaultWorkingDirectoryPath, "")

            // clearWorkingDirectory clears active selection while preserving recents.
            let nextSelected = dirs[8].standardizedFileURL.path
            settings.recordWorkingDirectory(nextSelected)
            XCTAssertEqual(settings.defaultWorkingDirectoryPath, nextSelected)
            let countBeforeClear = settings.recentWorkingDirectoryPaths.count
            settings.clearWorkingDirectory()
            XCTAssertEqual(settings.defaultWorkingDirectoryPath, "")
            XCTAssertEqual(settings.recentWorkingDirectoryPaths.count, countBeforeClear)
            XCTAssertTrue(settings.recentWorkingDirectoryPaths.contains(nextSelected))

            // Launch at Login delegates through injected LoginItemService (never ~/Library/LaunchAgents).
            settings.setLaunchAtLogin(true)
            XCTAssertNil(settings.launchAtLoginError)
            XCTAssertTrue(settings.launchAtLogin)
            XCTAssertEqual(settings.loginItemMode, .launchAgent)
            XCTAssertTrue(FileManager.default.fileExists(atPath: loginItemService.launchAgentPlistURL.path))

            // Verify persistence across AppSettings re-initialization.
            settings.dangerouslySkipPermissions = false
            settings.continueSessionOnLaunch = true
            settings.syncSkillsDir = false
            settings.additionalClaudeFlags = "--model opus"

            let reloaded = AppSettings(defaults: defaults, loginItemService: loginItemService)
            XCTAssertFalse(reloaded.dangerouslySkipPermissions)
            XCTAssertTrue(reloaded.continueSessionOnLaunch)
            XCTAssertFalse(reloaded.syncSkillsDir)
            XCTAssertEqual(reloaded.additionalClaudeFlags, "--model opus")
            XCTAssertTrue(reloaded.launchAtLogin)
            XCTAssertEqual(reloaded.loginItemMode, .launchAgent)

            reloaded.setLaunchAtLogin(false)
            XCTAssertFalse(reloaded.launchAtLogin)
            XCTAssertEqual(reloaded.loginItemMode, .disabled)
            XCTAssertFalse(FileManager.default.fileExists(atPath: loginItemService.launchAgentPlistURL.path))
        }
    }

    // MARK: - TerminalLauncher

    func testTerminalLauncherParseAdditionalFlagsValidation() throws {
        XCTAssertEqual(try TerminalLauncher.parseAdditionalFlags(""), [])
        XCTAssertEqual(try TerminalLauncher.parseAdditionalFlags("   \t  "), [])
        XCTAssertEqual(
            try TerminalLauncher.parseAdditionalFlags("--model opus --verbose --max-turns=5"),
            ["--model", "opus", "--verbose", "--max-turns=5"]
        )
        XCTAssertEqual(
            try TerminalLauncher.parseAdditionalFlags("--add-dir /tmp/work_repo-1/sub.dir --mcp user@host:8443"),
            ["--add-dir", "/tmp/work_repo-1/sub.dir", "--mcp", "user@host:8443"]
        )

        let maliciousInputs = [
            "; rm -rf /",
            "$(whoami)",
            "`id`",
            "| cat",
            "&& echo pwn",
            "\"--model\"",
            "'opus'",
            "--verbose\nrm -rf /",
            "--verbose\recho hi",
            "> /tmp/out",
            "< /etc/passwd",
            "$HOME"
        ]

        for candidate in maliciousInputs {
            XCTAssertThrowsError(
                try TerminalLauncher.parseAdditionalFlags(candidate),
                "Expected invalidFlag error for \(candidate)"
            ) { error in
                guard case TerminalLaunchError.invalidFlag = error else {
                    XCTFail("Expected .invalidFlag for \(candidate), got \(error)")
                    return
                }
            }
        }
    }

    func testTerminalLauncherBuildClaudeCommandLineAndGhosttyArguments() throws {
        let root = try makeTempDirectory(prefix: "terminal-launcher")
        let paths = ClaudeAccountPaths.resolve(customHomePath: root.path, environment: [:], homeDirectory: root)
        let shimDir = paths.shimDirURL
        let shim = paths.shimURL
        let specialFolder = root.appendingPathComponent("Client's Repo With Spaces", isDirectory: true)
        try FileManager.default.createDirectory(at: specialFolder, withIntermediateDirectories: true)

        let fullConfig = ClaudeLaunchConfiguration(
            workingDirectory: specialFolder,
            dangerouslySkipPermissions: true,
            continueLastSession: true,
            additionalFlags: ["--model", "opus", "--max-turns=5"]
        )

        let commandWithPath = try TerminalLauncher.buildClaudeCommandLine(
            paths: paths,
            isShimInPath: false,
            configuration: fullConfig
        )
        let expectedEscapedFolder = specialFolder.path.replacingOccurrences(of: "'", with: "'\\''")
        XCTAssertTrue(commandWithPath.hasPrefix("export PATH='\(shimDir.path)':\"$PATH\"; "))
        XCTAssertTrue(commandWithPath.contains("cd '\(expectedEscapedFolder)' && "))
        XCTAssertTrue(
            commandWithPath.hasSuffix(
                "'\(shim.path)' --dangerously-skip-permissions --continue --model opus --max-turns=5"
            )
        )

        let minimalConfig = ClaudeLaunchConfiguration(
            workingDirectory: nil,
            dangerouslySkipPermissions: false,
            continueLastSession: false,
            additionalFlags: []
        )
        let minimalCommand = try TerminalLauncher.buildClaudeCommandLine(
            paths: paths,
            isShimInPath: true,
            configuration: minimalConfig
        )
        XCTAssertEqual(minimalCommand, "'\(shim.path)'")

        let ghosttyArgs = try TerminalLauncher.buildGhosttyArguments(
            paths: paths,
            configuration: fullConfig
        )
        XCTAssertEqual(
            ghosttyArgs,
            [
                "--working-directory=\(specialFolder.path)",
                "-e",
                shim.path,
                "--dangerously-skip-permissions",
                "--continue",
                "--model",
                "opus",
                "--max-turns=5"
            ]
        )
        let workingDirIndex = try XCTUnwrap(ghosttyArgs.firstIndex(of: "--working-directory=\(specialFolder.path)"))
        let execFlagIndex = try XCTUnwrap(ghosttyArgs.firstIndex(of: "-e"))
        XCTAssertLessThan(workingDirIndex, execFlagIndex)

        let ghosttyNoFolder = try TerminalLauncher.buildGhosttyArguments(
            paths: paths,
            configuration: minimalConfig
        )
        XCTAssertEqual(ghosttyNoFolder, ["-e", shim.path])
    }

    func testTerminalLauncherThrowsWorkingDirectoryNotFound() async throws {
        let root = try makeTempDirectory(prefix: "terminal-missing-dir")
        let paths = ClaudeAccountPaths.resolve(customHomePath: root.path, environment: [:], homeDirectory: root)
        let missingDir = root.appendingPathComponent("does-not-exist", isDirectory: true)
        let regularFile = root.appendingPathComponent("not-a-directory.txt", isDirectory: false)
        try Data("hello".utf8).write(to: regularFile)

        let missingConfig = ClaudeLaunchConfiguration(workingDirectory: missingDir)
        XCTAssertThrowsError(
            try TerminalLauncher.buildClaudeCommandLine(paths: paths, isShimInPath: true, configuration: missingConfig)
        ) { error in
            XCTAssertEqual(error as? TerminalLaunchError, .workingDirectoryNotFound(missingDir.path))
        }
        XCTAssertThrowsError(
            try TerminalLauncher.buildGhosttyArguments(paths: paths, configuration: missingConfig)
        ) { error in
            XCTAssertEqual(error as? TerminalLaunchError, .workingDirectoryNotFound(missingDir.path))
        }

        let fileConfig = ClaudeLaunchConfiguration(workingDirectory: regularFile)
        XCTAssertThrowsError(
            try TerminalLauncher.buildClaudeCommandLine(paths: paths, isShimInPath: true, configuration: fileConfig)
        ) { error in
            XCTAssertEqual(error as? TerminalLaunchError, .workingDirectoryNotFound(regularFile.path))
        }

        let mock = MockSubprocessRunner()
        let launcher = TerminalLauncher(runner: mock)
        do {
            try await launcher.launchClaudeSession(
                terminal: .terminalApp,
                paths: paths,
                isShimInPath: true,
                configuration: missingConfig
            )
            XCTFail("Expected TerminalLaunchError.workingDirectoryNotFound")
        } catch let error as TerminalLaunchError {
            XCTAssertEqual(error, .workingDirectoryNotFound(missingDir.path))
        }
        XCTAssertTrue(mock.recordedCommands.isEmpty)
    }

    func testTerminalLauncherLaunchClaudeSessionWithMockRunner() async throws {
        let root = try makeTempDirectory(prefix: "terminal-mock-launch")
        let paths = ClaudeAccountPaths.resolve(customHomePath: root.path, environment: [:], homeDirectory: root)
        let workDir = root.appendingPathComponent("my repo", isDirectory: true)
        try FileManager.default.createDirectory(at: workDir, withIntermediateDirectories: true)

        let mock = MockSubprocessRunner()
        let launcher = TerminalLauncher(runner: mock)
        let config = ClaudeLaunchConfiguration(
            workingDirectory: workDir,
            dangerouslySkipPermissions: true,
            continueLastSession: false,
            additionalFlags: ["--model", "opus"]
        )

        try await launcher.launchClaudeSession(
            terminal: .terminalApp,
            paths: paths,
            isShimInPath: false,
            configuration: config
        )

        XCTAssertEqual(mock.recordedCommands.count, 1)
        let command = mock.recordedCommands[0]
        XCTAssertEqual(command.executableURL.path, "/usr/bin/osascript")
        XCTAssertEqual(command.arguments.first, "-e")
        let script = command.arguments.last ?? ""
        XCTAssertTrue(script.contains("tell application \"Terminal\""))
        XCTAssertTrue(script.contains("--dangerously-skip-permissions"))
        XCTAssertTrue(script.contains("--model opus"))
        XCTAssertTrue(script.contains(workDir.path))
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

    // MARK: - LocalUsageService (Wave 3)

    func testLocalUsageServiceSummarizesTranscriptsAndSkipsHiddenAndSessionFiles() async throws {
        let configDir = try makeTempDirectory(prefix: "local-usage")
        let projectsDemoDir = configDir.appendingPathComponent("projects/demo", isDirectory: true)
        let hiddenProjectDir = configDir.appendingPathComponent("projects/.hidden", isDirectory: true)
        let sessionsDir = configDir.appendingPathComponent("sessions", isDirectory: true)
        let externalDir = try makeTempDirectory(prefix: "local-usage-external")
        try FileManager.default.createDirectory(at: projectsDemoDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: hiddenProjectDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: sessionsDir, withIntermediateDirectories: true)

        let statsJSON = """
        {
          "totalMessages": 4200,
          "dailyActivity": [
            { "date": "2026-11-14" },
            { "date": "2026-11-15" }
          ]
        }
        """
        try Data(statsJSON.utf8).write(to: configDir.appendingPathComponent("stats-cache.json"))

        let now = Date(timeIntervalSince1970: floor(Date().timeIntervalSince1970))
        let earliest5hDate = Date(timeIntervalSince1970: now.timeIntervalSince1970 - 7200.25)
        let latest5hDate = now.addingTimeInterval(-1800)
        let twentyHoursAgoDate = now.addingTimeInterval(-20 * 3600)
        let thirtyHoursAgoDate = now.addingTimeInterval(-30 * 3600)

        let fractionalISO = ISO8601DateFormatter()
        fractionalISO.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let wholeISO = ISO8601DateFormatter()
        wholeISO.formatOptions = [.withInternetDateTime]

        let session1Lines = [
            "{\"timestamp\":\"\(fractionalISO.string(from: earliest5hDate))\",\"message\":{\"usage\":{\"input_tokens\":100,\"output_tokens\":50,\"cache_creation_input_tokens\":25,\"cache_read_input_tokens\":25}}}",
            "{\"timestamp\":\"\(wholeISO.string(from: latest5hDate))\",\"message\":{\"usage\":{\"input_tokens\":1000,\"output_tokens\":500,\"cache_creation_input_tokens\":200,\"cache_read_input_tokens\":300}}}",
            "{\"timestamp\":\"\(wholeISO.string(from: twentyHoursAgoDate))\",\"message\":{\"usage\":{\"input_tokens\":4000,\"output_tokens\":1000}}}",
            "{\"timestamp\":\"\(wholeISO.string(from: latest5hDate))\",\"message\":{\"role\":\"user\",\"content\":\"no usage field\"}}",
            "{\"timestamp\":\"\(wholeISO.string(from: thirtyHoursAgoDate))\",\"message\":{\"usage\":{\"input_tokens\":99999,\"output_tokens\":99999}}}"
        ].joined(separator: "\n") + "\n"

        let session1URL = projectsDemoDir.appendingPathComponent("session1.jsonl")
        try Data(session1Lines.utf8).write(to: session1URL)
        try FileManager.default.setAttributes([.modificationDate: now], ofItemAtPath: session1URL.path)

        // Hidden dotfiles, hidden project dirs, sessions/ keys, and symlinks MUST be skipped.
        let decoyLine = "{\"timestamp\":\"\(wholeISO.string(from: latest5hDate))\",\"message\":{\"usage\":{\"input_tokens\":9000000,\"output_tokens\":1000000}}}\n"
        try Data(decoyLine.utf8).write(to: projectsDemoDir.appendingPathComponent(".secret.jsonl"))
        try Data(decoyLine.utf8).write(to: hiddenProjectDir.appendingPathComponent("session.jsonl"))
        try Data(decoyLine.utf8).write(to: sessionsDir.appendingPathComponent("123.key"))
        try Data(decoyLine.utf8).write(to: sessionsDir.appendingPathComponent("999.jsonl"))

        let externalJSONL = externalDir.appendingPathComponent("outside.jsonl")
        try Data(decoyLine.utf8).write(to: externalJSONL)
        try FileManager.default.createSymbolicLink(
            at: projectsDemoDir.appendingPathComponent("symlinked.jsonl"),
            withDestinationURL: externalJSONL
        )

        let service = LocalUsageService()
        let summary = await service.summarizeUsage(configDir: configDir, planTier: "pro", now: now)

        XCTAssertEqual(summary.turns5h, 2)
        XCTAssertEqual(summary.tokens5h, 2_200)
        XCTAssertEqual(summary.turns24h, 3)
        XCTAssertEqual(summary.tokens24h, 7_200)
        XCTAssertEqual(summary.totalHistoricalMessages, 4_200)
        XCTAssertNotNil(summary.windowResetAt)
        if let resetAt = summary.windowResetAt {
            let expectedReset = earliest5hDate.addingTimeInterval(5 * 3600)
            XCTAssertLessThan(abs(resetAt.timeIntervalSince(expectedReset)), 1.0)
        }
        XCTAssertNotNil(summary.lastActiveAt)
        if let lastActiveAt = summary.lastActiveAt {
            XCTAssertLessThan(abs(lastActiveAt.timeIntervalSince(latest5hDate)), 1.0)
        }
        XCTAssertNotEqual(summary.loadLevel, .fresh)
        XCTAssertEqual(summary.loadLevel, .light)
        XCTAssertEqual(summary.compact5hSummary, "2 turns · 2.2K tok (5h)")
    }

    func testLocalUsageServiceEmptyConfigDirReturnsFresh() async throws {
        let emptyConfigDir = try makeTempDirectory(prefix: "local-usage-empty")
        let summary = await LocalUsageService().summarizeUsage(
            configDir: emptyConfigDir,
            planTier: nil,
            now: Date()
        )

        XCTAssertEqual(summary.loadLevel, .fresh)
        XCTAssertEqual(summary.turns5h, 0)
        XCTAssertEqual(summary.tokens5h, 0)
        XCTAssertEqual(summary.turns24h, 0)
        XCTAssertEqual(summary.tokens24h, 0)
        XCTAssertEqual(summary.totalHistoricalMessages, 0)
        XCTAssertNil(summary.windowResetAt)
        XCTAssertNil(summary.lastActiveAt)
        XCTAssertEqual(summary.loadFraction, 0)
        XCTAssertEqual(summary.compact5hSummary, "Ready · 0 turns (5h)")
    }

    func testLocalUsageServiceReadsRecentSubagentTranscriptsAndScalesPlanBudgets() async throws {
        let configDir = try makeTempDirectory(prefix: "local-usage-subagents")
        let subagentsDir = configDir.appendingPathComponent("projects/demo/session-1/subagents", isDirectory: true)
        try FileManager.default.createDirectory(at: subagentsDir, withIntermediateDirectories: true)

        let now = Date(timeIntervalSince1970: floor(Date().timeIntervalSince1970))
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime]

        let lines = (0..<20).map { offset in
            let ts = iso.string(from: now.addingTimeInterval(TimeInterval(-offset * 60)))
            return "{\"timestamp\":\"\(ts)\",\"message\":{\"usage\":{\"input_tokens\":500,\"output_tokens\":250}}}"
        }.joined(separator: "\n") + "\n"
        let subFileURL = subagentsDir.appendingPathComponent("agent-1.jsonl")
        try Data(lines.utf8).write(to: subFileURL)
        try FileManager.default.setAttributes([.modificationDate: now], ofItemAtPath: subFileURL.path)
        try FileManager.default.setAttributes([.modificationDate: now], ofItemAtPath: subagentsDir.path)

        let service = LocalUsageService()
        let proSummary = await service.summarizeUsage(configDir: configDir, planTier: "pro", now: now)
        let maxSummary = await service.summarizeUsage(configDir: configDir, planTier: "max_20x", now: now)

        XCTAssertEqual(proSummary.turns5h, 20)
        XCTAssertEqual(proSummary.tokens5h, 15_000)
        XCTAssertEqual(proSummary.loadLevel, .moderate)
        XCTAssertEqual(maxSummary.turns5h, 20)
        XCTAssertEqual(maxSummary.loadLevel, .light)
        XCTAssertGreaterThan(proSummary.loadFraction, maxSummary.loadFraction)
    }

    // MARK: - Default (~/.claude) Snapshot & Bypass Mode (Wave 3)

    func testLoadSnapshotIncludesDefaultProfileAndRespectsBypassMode() async throws {
        let tempHome = try makeTempDirectory(prefix: "default-snapshot-home")
        let defaultClaudeDir = tempHome.appendingPathComponent(".claude", isDirectory: true)
        try FileManager.default.createDirectory(at: defaultClaudeDir, withIntermediateDirectories: true)

        let paths = ClaudeAccountPaths.resolve(
            customHomePath: "",
            environment: [:],
            homeDirectory: tempHome
        )
        try FileManager.default.createDirectory(at: paths.configDir, withIntermediateDirectories: true)
        let fakeManager = paths.defaultManagerURL
        let fakeRealClaude = tempHome.appendingPathComponent("bin/real-claude")
        try makeExecutableFile(at: fakeManager)
        try makeExecutableFile(at: fakeRealClaude)

        let account1Dir = paths.profilesDirURL.appendingPathComponent("account1", isDirectory: true)
        try FileManager.default.createDirectory(at: account1Dir, withIntermediateDirectories: true)

        let stateJSON = """
        {
          "version": 1,
          "active": "account1",
          "real_claude": "\(fakeRealClaude.path)",
          "profiles": {
            "account1": {
              "config_dir": "\(account1Dir.path)",
              "created_at": 1700000000,
              "authentication": "oauth"
            }
          }
        }
        """
        try Data(stateJSON.utf8).write(to: paths.stateFileURL)

        let mock = MockSubprocessRunner { command in
            switch command.arguments {
            case ["list"]:
                return SubprocessResult(exitCode: 0, stdout: "* account1\n", stderr: "", timedOut: false)
            case ["current"]:
                return SubprocessResult(exitCode: 0, stdout: "account1\n", stderr: "", timedOut: false)
            default:
                return SubprocessResult(exitCode: 0, stdout: "", stderr: "", timedOut: false)
            }
        }
        let service = ClaudeAccountService(runner: mock)

        let defaultActiveSnapshot = await service.loadSnapshot(
            paths: paths,
            customManagerPath: fakeManager.path,
            preserveAuthEnvironment: false,
            includeDefaultProfile: true,
            defaultModeActive: true,
            homeDirectory: tempHome
        )

        XCTAssertNil(defaultActiveSnapshot.errorMessage)
        XCTAssertEqual(defaultActiveSnapshot.activeProfileName, AccountProfile.systemDefaultName)
        XCTAssertEqual(defaultActiveSnapshot.profiles.count, 2)

        let defaultProfile = defaultActiveSnapshot.profiles[0]
        XCTAssertEqual(defaultProfile.name, "Default")
        XCTAssertTrue(defaultProfile.isSystemDefault)
        XCTAssertEqual(defaultProfile.storageKind, .systemDefault)
        XCTAssertEqual(defaultProfile.displayTitle, "Default (~/.claude)")
        XCTAssertEqual(defaultProfile.index, 1)
        XCTAssertTrue(defaultProfile.isActive)
        XCTAssertEqual(defaultProfile.configDir.standardizedFileURL, defaultClaudeDir.standardizedFileURL)

        let managedProfile = defaultActiveSnapshot.profiles[1]
        XCTAssertEqual(managedProfile.name, "account1")
        XCTAssertFalse(managedProfile.isSystemDefault)
        XCTAssertEqual(managedProfile.storageKind, .managed)
        XCTAssertEqual(managedProfile.displayTitle, "account1")
        XCTAssertEqual(managedProfile.index, 2)
        XCTAssertFalse(managedProfile.isActive)

        let managedActiveSnapshot = await service.loadSnapshot(
            paths: paths,
            customManagerPath: fakeManager.path,
            preserveAuthEnvironment: false,
            includeDefaultProfile: true,
            defaultModeActive: false,
            homeDirectory: tempHome
        )
        XCTAssertEqual(managedActiveSnapshot.activeProfileName, "account1")
        XCTAssertFalse(managedActiveSnapshot.profiles[0].isActive)
        XCTAssertEqual(managedActiveSnapshot.profiles[0].index, 1)
        XCTAssertTrue(managedActiveSnapshot.profiles[1].isActive)
        XCTAssertEqual(managedActiveSnapshot.profiles[1].index, 2)
    }

    func testVerifyAuthStatusForSystemDefaultStripsConfigDirVariables() async throws {
        let tempHome = try makeTempDirectory(prefix: "verify-default-auth")
        let paths = ClaudeAccountPaths.resolve(customHomePath: "", environment: [:], homeDirectory: tempHome)
        let realClaude = tempHome.appendingPathComponent("bin/official-claude")
        try makeExecutableFile(at: realClaude)

        let defaultProfile = AccountProfile(
            name: AccountProfile.systemDefaultName,
            configDir: tempHome.appendingPathComponent(".claude", isDirectory: true),
            createdAt: nil,
            isActive: true,
            index: 1,
            authKind: .oauth,
            storageKind: .systemDefault
        )

        let mock = MockSubprocessRunner { _ in
            SubprocessResult(
                exitCode: 0,
                stdout: #"{"loggedIn":true,"email":"default@example.com","subscriptionType":"max_20x"}"#,
                stderr: "",
                timedOut: false
            )
        }
        let service = ClaudeAccountService(runner: mock)
        let verification = await service.verifyAuthStatus(
            for: defaultProfile,
            paths: paths,
            realClaudeURL: realClaude,
            preserveAuthEnvironment: false
        )

        XCTAssertEqual(mock.recordedCommands.count, 1)
        let command = mock.recordedCommands[0]
        XCTAssertEqual(command.executableURL.standardizedFileURL, realClaude.standardizedFileURL)
        XCTAssertEqual(command.arguments, ["auth", "status", "--json"])
        XCTAssertTrue(command.environmentOverrides.isEmpty)
        XCTAssertEqual(
            command.removedEnvironmentKeys,
            Set(["CLAUDE_CONFIG_DIR", "CLAUDE_SECURESTORAGE_CONFIG_DIR"])
        )

        guard case let .verified(loggedIn, email, planTier, _, _, _) = verification else {
            XCTFail("Expected .verified state, got \(verification)")
            return
        }
        XCTAssertTrue(loggedIn)
        XCTAssertEqual(email, "default@example.com")
        XCTAssertEqual(planTier, "max_20x")
    }

    func testPathSetupServiceDefaultModeBypassMarkerTimestampPrecedence() throws {
        let home = try makeTempDirectory(prefix: "path-bypass-marker")
        let paths = ClaudeAccountPaths.resolve(customHomePath: "", environment: [:], homeDirectory: home)
        let pathSetup = PathSetupService(homeDirectory: home)
        let markerURL = pathSetup.bypassMarkerURL(for: paths)

        XCTAssertEqual(
            markerURL.standardizedFileURL,
            paths.configDir.appendingPathComponent(".use-default-claude", isDirectory: false).standardizedFileURL
        )
        XCTAssertFalse(pathSetup.isDefaultModeBypassActive(paths: paths))

        try FileManager.default.createDirectory(at: paths.configDir, withIntermediateDirectories: true)
        try Data("{\"version\":1,\"active\":\"account1\",\"profiles\":{}}\n".utf8).write(to: paths.stateFileURL)
        try FileManager.default.setAttributes(
            [.modificationDate: Date(timeIntervalSinceNow: -120)],
            ofItemAtPath: paths.stateFileURL.path
        )

        try pathSetup.setDefaultModeBypass(true, paths: paths)
        XCTAssertTrue(FileManager.default.fileExists(atPath: markerURL.path))
        XCTAssertTrue(pathSetup.isDefaultModeBypassActive(paths: paths))

        // Simulate external CLI `claude account use` modifying state.json strictly after the marker.
        try FileManager.default.setAttributes(
            [.modificationDate: Date(timeIntervalSinceNow: -60)],
            ofItemAtPath: markerURL.path
        )
        try FileManager.default.setAttributes(
            [.modificationDate: Date(timeIntervalSinceNow: -10)],
            ofItemAtPath: paths.stateFileURL.path
        )
        XCTAssertFalse(pathSetup.isDefaultModeBypassActive(paths: paths))

        // Re-enabling bypass writes a fresh marker timestamp newer than state.json.
        try pathSetup.setDefaultModeBypass(true, paths: paths)
        XCTAssertTrue(pathSetup.isDefaultModeBypassActive(paths: paths))

        try pathSetup.setDefaultModeBypass(false, paths: paths)
        XCTAssertFalse(FileManager.default.fileExists(atPath: markerURL.path))
        XCTAssertFalse(pathSetup.isDefaultModeBypassActive(paths: paths))
    }

    func testPathSetupServiceUpgradesLegacyBlockCleanlyAndIdempotently() throws {
        let home = try makeTempDirectory(prefix: "path-setup-upgrade")
        let shimDir = home.appendingPathComponent("Library/Application Support/claude-account/bin", isDirectory: true)
        let bypassURL = home.appendingPathComponent("Library/Application Support/claude-account/.use-default-claude", isDirectory: false)
        let zshrcURL = home.appendingPathComponent(".zshrc", isDirectory: false)

        let legacyContents = """
        alias ll='ls -la'
        # Added by ClaudeAccountBar
        export PATH="\(shimDir.path):$PATH"
        export EDITOR=nano
        """ + "\n"
        try Data(legacyContents.utf8).write(to: zshrcURL)

        let service = PathSetupService(homeDirectory: home)
        let upgraded = try service.configureShellPath(shimDirURL: shimDir, environment: ["SHELL": "/bin/zsh"])
        let expectedLine = "[ ! -f \"\(bypassURL.path)\" ] && export PATH=\"\(shimDir.path):$PATH\""

        XCTAssertFalse(upgraded.alreadyConfigured)
        XCTAssertEqual(upgraded.modifiedFileURL.standardizedFileURL, zshrcURL.standardizedFileURL)
        XCTAssertEqual(upgraded.exportLine, expectedLine)

        let expectedContents = """
        alias ll='ls -la'
        # Added by ClaudeAccountBar
        \(expectedLine)
        export EDITOR=nano
        """ + "\n"
        let contentsAfterUpgrade = try String(contentsOf: zshrcURL, encoding: .utf8)
        XCTAssertEqual(contentsAfterUpgrade, expectedContents)
        XCTAssertEqual(contentsAfterUpgrade.components(separatedBy: "# Added by ClaudeAccountBar").count - 1, 1)

        let repeatResult = try service.configureShellPath(shimDirURL: shimDir, environment: ["SHELL": "/bin/zsh"])
        XCTAssertTrue(repeatResult.alreadyConfigured)
        XCTAssertEqual(try String(contentsOf: zshrcURL, encoding: .utf8), expectedContents)

        let paths = ClaudeAccountPaths.resolve(customHomePath: "", environment: [:], homeDirectory: home)
        let health = ClaudeAccountService(runner: MockSubprocessRunner()).checkHealth(
            paths: paths,
            customManagerPath: "",
            stateFile: nil,
            environment: ["PATH": "/usr/bin:/bin"],
            homeDirectory: home
        )
        XCTAssertTrue(health.isShimAheadInPath)
    }

    // MARK: - TerminalLauncher .systemDefault (Wave 3)

    func testTerminalLauncherSystemDefaultCommandLineAndGhosttyArguments() throws {
        let root = try makeTempDirectory(prefix: "terminal-system-default")
        let paths = ClaudeAccountPaths.resolve(customHomePath: root.path, environment: [:], homeDirectory: root)
        let externalDir = root.appendingPathComponent("external", isDirectory: true)
        try FileManager.default.createDirectory(at: externalDir, withIntermediateDirectories: true)
        let realClaude = externalDir.appendingPathComponent("real-claude", isDirectory: false)
        try makeExecutableFile(at: realClaude)

        let folder = root.appendingPathComponent("Client's Repo", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

        let config = ClaudeLaunchConfiguration(
            workingDirectory: folder,
            dangerouslySkipPermissions: true,
            continueLastSession: false,
            additionalFlags: ["--model", "opus"],
            targetKind: .systemDefault,
            realClaudeURL: realClaude
        )

        let commandLine = try TerminalLauncher.buildClaudeCommandLine(
            paths: paths,
            isShimInPath: false,
            configuration: config
        )
        let escapedFolder = folder.path.replacingOccurrences(of: "'", with: "'\\''")
        XCTAssertEqual(
            commandLine,
            "unset CLAUDE_CONFIG_DIR CLAUDE_SECURESTORAGE_CONFIG_DIR; cd '\(escapedFolder)' && '\(realClaude.path)' --dangerously-skip-permissions --model opus"
        )
        XCTAssertFalse(commandLine.contains("export PATH="))
        XCTAssertFalse(commandLine.contains(paths.shimDirURL.path))
        XCTAssertFalse(commandLine.contains(paths.shimURL.path))

        let noFolderConfig = ClaudeLaunchConfiguration(
            workingDirectory: nil,
            dangerouslySkipPermissions: true,
            continueLastSession: false,
            additionalFlags: [],
            targetKind: .systemDefault,
            realClaudeURL: realClaude
        )
        XCTAssertEqual(
            try TerminalLauncher.buildClaudeCommandLine(
                paths: paths,
                isShimInPath: false,
                configuration: noFolderConfig
            ),
            "unset CLAUDE_CONFIG_DIR CLAUDE_SECURESTORAGE_CONFIG_DIR; '\(realClaude.path)' --dangerously-skip-permissions"
        )

        let ghosttyArgs = try TerminalLauncher.buildGhosttyArguments(
            paths: paths,
            configuration: config
        )
        XCTAssertEqual(
            ghosttyArgs,
            [
                "--working-directory=\(folder.path)",
                "-e",
                "/usr/bin/env",
                "-u",
                "CLAUDE_CONFIG_DIR",
                "-u",
                "CLAUDE_SECURESTORAGE_CONFIG_DIR",
                realClaude.path,
                "--dangerously-skip-permissions",
                "--model",
                "opus"
            ]
        )

        let ghosttyNoFolderArgs = try TerminalLauncher.buildGhosttyArguments(
            paths: paths,
            configuration: noFolderConfig
        )
        XCTAssertEqual(
            ghosttyNoFolderArgs,
            [
                "-e",
                "/usr/bin/env",
                "-u",
                "CLAUDE_CONFIG_DIR",
                "-u",
                "CLAUDE_SECURESTORAGE_CONFIG_DIR",
                realClaude.path,
                "--dangerously-skip-permissions"
            ]
        )

        let missingBinaryConfig = ClaudeLaunchConfiguration(targetKind: .systemDefault, realClaudeURL: nil)
        XCTAssertThrowsError(
            try TerminalLauncher.buildClaudeCommandLine(
                paths: paths,
                isShimInPath: false,
                configuration: missingBinaryConfig
            )
        ) { error in
            guard case TerminalLaunchError.terminalLaunchFailed = error else {
                XCTFail("Expected .terminalLaunchFailed, got \(error)")
                return
            }
        }
        XCTAssertThrowsError(
            try TerminalLauncher.buildGhosttyArguments(paths: paths, configuration: missingBinaryConfig)
        ) { error in
            guard case TerminalLaunchError.terminalLaunchFailed = error else {
                XCTFail("Expected .terminalLaunchFailed, got \(error)")
                return
            }
        }
    }

    // MARK: - Formatters, Identity Cache & Subprocess removedKeys (Wave 3)

    func testCachedProfileIdentityFormatPlanTierAndUsageFormatters() {
        XCTAssertEqual(CachedProfileIdentity.formatPlanTier("max_20x"), "Max 20×")
        XCTAssertEqual(CachedProfileIdentity.formatPlanTier("max_5x"), "Max 5×")
        XCTAssertEqual(CachedProfileIdentity.formatPlanTier("max"), "Max")
        XCTAssertEqual(CachedProfileIdentity.formatPlanTier("pro"), "Pro")
        XCTAssertEqual(CachedProfileIdentity.formatPlanTier("ultra"), "Ultra")
        XCTAssertEqual(CachedProfileIdentity.formatPlanTier("team"), "Team")
        XCTAssertEqual(CachedProfileIdentity.formatPlanTier("enterprise"), "Enterprise")
        XCTAssertEqual(CachedProfileIdentity.formatPlanTier("free"), "Free")
        XCTAssertEqual(CachedProfileIdentity.formatPlanTier("  max_20x "), "Max 20×")
        XCTAssertEqual(CachedProfileIdentity.formatPlanTier("custom_tier"), "Custom Tier")
        XCTAssertNil(CachedProfileIdentity.formatPlanTier(nil))
        XCTAssertNil(CachedProfileIdentity.formatPlanTier("   "))

        XCTAssertEqual(AccountUsageSummary.formatCompactCount(0), "0")
        XCTAssertEqual(AccountUsageSummary.formatCompactCount(999), "999")
        XCTAssertEqual(AccountUsageSummary.formatCompactCount(1_000), "1K")
        XCTAssertEqual(AccountUsageSummary.formatCompactCount(14_200), "14.2K")
        XCTAssertEqual(AccountUsageSummary.formatCompactCount(1_400_000), "1.4M")
        XCTAssertEqual(AccountUsageSummary.formatCompactCount(1_200_000_000), "1.2B")

        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let freshSummary = AccountUsageSummary(
            turns5h: 0,
            tokens5h: 0,
            turns24h: 0,
            tokens24h: 0,
            totalHistoricalMessages: 0,
            windowResetAt: nil,
            lastActiveAt: nil,
            loadFraction: 0,
            loadLevel: .fresh,
            computedAt: now
        )
        XCTAssertEqual(freshSummary.compact5hSummary, "Ready · 0 turns (5h)")
        XCTAssertNil(freshSummary.resetCountdownText(now: now))

        let activeSummary = AccountUsageSummary(
            turns5h: 3,
            tokens5h: 14_200,
            turns24h: 8,
            tokens24h: 45_000,
            totalHistoricalMessages: 1_200,
            windowResetAt: now.addingTimeInterval(90 * 60),
            lastActiveAt: now,
            loadFraction: 0.1,
            loadLevel: .light,
            computedAt: now
        )
        XCTAssertEqual(activeSummary.compact5hSummary, "3 turns · 14.2K tok (5h)")
        XCTAssertEqual(activeSummary.resetCountdownText(now: now), "resets in 1h 30m")
        XCTAssertEqual(activeSummary.resetCountdownText(now: now.addingTimeInterval(65 * 60)), "resets in 25m")
        XCTAssertEqual(activeSummary.resetCountdownText(now: now.addingTimeInterval(89 * 60 + 30)), "resets in <1m")
        XCTAssertNil(activeSummary.resetCountdownText(now: now.addingTimeInterval(95 * 60)))

        let tooltip = activeSummary.detailedTooltip(now: now)
        XCTAssertTrue(tooltip.contains("5h window: 3 turns, 14.2K tokens (resets in 1h 30m)"))
        XCTAssertTrue(tooltip.contains("24h window: 8 turns, 45K tokens"))
        XCTAssertTrue(tooltip.contains("All-time messages: 1.2K"))
        XCTAssertTrue(tooltip.contains("Offline local transcript estimate"))
    }

    func testAppSettingsIncludeDefaultProfileAndCachedIdentitiesRoundTrip() async throws {
        let root = try makeTempDirectory(prefix: "app-settings-wave3")
        let launchAgentsDir = root.appendingPathComponent("LaunchAgents", isDirectory: true)
        let fakeAppBundle = root.appendingPathComponent("ClaudeAccountBar.app", isDirectory: true)
        try makeExecutableFile(at: fakeAppBundle.appendingPathComponent("Contents/MacOS/ClaudeAccountBar"))

        let suiteName = "com.claudeaccountbar.tests.wave3.\(UUID().uuidString)"
        addTeardownBlock {
            UserDefaults(suiteName: suiteName)?.removePersistentDomain(forName: suiteName)
        }

        await MainActor.run {
            guard let defaults = UserDefaults(suiteName: suiteName) else {
                XCTFail("Failed to create isolated UserDefaults suite")
                return
            }
            defer {
                defaults.removePersistentDomain(forName: suiteName)
            }

            let loginItemService = LoginItemService(
                launchAgentsDirURL: launchAgentsDir,
                preferredAppBundleURL: fakeAppBundle
            )
            let settings = AppSettings(defaults: defaults, loginItemService: loginItemService)

            XCTAssertTrue(settings.includeDefaultClaudeProfile)
            XCTAssertTrue(settings.loadCachedIdentities().isEmpty)

            let checkedAt = Date(timeIntervalSince1970: 1_700_000_000)
            let verifiedState = AccountVerificationState.verified(
                loggedIn: true,
                email: "default@example.com",
                planTier: "max_20x",
                orgName: "Acme",
                authMethod: "claude.ai",
                checkedAt: checkedAt
            )
            guard let cachedDefault = CachedProfileIdentity.from(verifiedState) else {
                XCTFail("Expected CachedProfileIdentity from .verified state")
                return
            }
            XCTAssertEqual(cachedDefault.toVerificationState, verifiedState)
            XCTAssertNil(CachedProfileIdentity.from(.unverified))
            XCTAssertNil(CachedProfileIdentity.from(.checking))
            XCTAssertNil(CachedProfileIdentity.from(.failed(message: "err", checkedAt: checkedAt)))

            let cachedAccount1 = CachedProfileIdentity(
                loggedIn: true,
                email: "work@example.com",
                planTier: "pro",
                orgName: nil,
                authMethod: "claude.ai",
                checkedAt: checkedAt
            )
            let expectedIdentities: [String: CachedProfileIdentity] = [
                AccountProfile.systemDefaultName: cachedDefault,
                "account1": cachedAccount1
            ]

            settings.includeDefaultClaudeProfile = false
            settings.saveCachedIdentities(expectedIdentities)

            let reloaded = AppSettings(defaults: defaults, loginItemService: loginItemService)
            XCTAssertFalse(reloaded.includeDefaultClaudeProfile)
            XCTAssertEqual(reloaded.loadCachedIdentities(), expectedIdentities)
        }
    }

    func testSubprocessBuildEnvironmentRemovedKeysStripping() {
        let base = [
            "PATH": "/usr/bin:/bin",
            "CLAUDE_CONFIG_DIR": "/tmp/base-config",
            "CLAUDE_SECURESTORAGE_CONFIG_DIR": "/tmp/base-secure",
            "ANTHROPIC_API_KEY": "secret-api-key",
            "KEEP_VAR": "keep"
        ]
        let overrides = [
            "CLAUDE_CONFIG_DIR": "/tmp/override-config",
            "EXTRA_VAR": "extra"
        ]
        let removed: Set<String> = ["CLAUDE_CONFIG_DIR", "CLAUDE_SECURESTORAGE_CONFIG_DIR"]

        let strippedEnv = SubprocessRunner.buildEnvironment(
            base: base,
            overrides: overrides,
            removedKeys: removed,
            preserveAuthEnvironment: false
        )
        XCTAssertNil(strippedEnv["CLAUDE_CONFIG_DIR"])
        XCTAssertNil(strippedEnv["CLAUDE_SECURESTORAGE_CONFIG_DIR"])
        XCTAssertNil(strippedEnv["ANTHROPIC_API_KEY"])
        XCTAssertEqual(strippedEnv["PATH"], "/usr/bin:/bin")
        XCTAssertEqual(strippedEnv["KEEP_VAR"], "keep")
        XCTAssertEqual(strippedEnv["EXTRA_VAR"], "extra")

        let preservedEnv = SubprocessRunner.buildEnvironment(
            base: base,
            overrides: overrides,
            removedKeys: removed,
            preserveAuthEnvironment: true
        )
        XCTAssertNil(preservedEnv["CLAUDE_CONFIG_DIR"])
        XCTAssertNil(preservedEnv["CLAUDE_SECURESTORAGE_CONFIG_DIR"])
        XCTAssertEqual(preservedEnv["ANTHROPIC_API_KEY"], "secret-api-key")
        XCTAssertEqual(preservedEnv["CLAUDE_ACCOUNT_PRESERVE_AUTH_ENV"], "1")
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
