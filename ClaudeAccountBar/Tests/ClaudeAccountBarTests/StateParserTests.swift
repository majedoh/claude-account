import AppKit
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

    // MARK: - Wave 4 Custom Controls, Diagnostics, Link Materialization & Maintenance

    func testTerminalLauncherStructuredCustomControlsAndMaintenanceCommands() async throws {
        let root = try makeTempDirectory(prefix: "terminal-wave4")
        let paths = ClaudeAccountPaths.resolve(customHomePath: root.path, environment: [:], homeDirectory: root)
        let shimPath = paths.shimURL.path
        let realDir = root.appendingPathComponent("official-bin", isDirectory: true)
        let realClaude = realDir.appendingPathComponent("claude", isDirectory: false)
        try makeExecutableFile(at: realClaude)
        let workDir = root.appendingPathComponent("Client's Wave4 Repo", isDirectory: true)
        try FileManager.default.createDirectory(at: workDir, withIntermediateDirectories: true)
        let escapedWorkDir = workDir.path.replacingOccurrences(of: "'", with: "'\\''")

        // 1. All ClaudePermissionMode values
        let permissionExpectations: [(ClaudePermissionMode, [String])] = [
            (.bypassPermissions, ["--dangerously-skip-permissions"]),
            (.auto, ["--permission-mode", "auto"]),
            (.acceptEdits, ["--permission-mode", "acceptEdits"]),
            (.plan, ["--permission-mode", "plan"]),
            (.dontAsk, ["--permission-mode", "dontAsk"]),
            (.standard, [])
        ]
        for (mode, expectedArgs) in permissionExpectations {
            XCTAssertEqual(mode.cliArguments, expectedArgs)
            let config = ClaudeLaunchConfiguration(
                dangerouslySkipPermissions: true,
                permissionMode: mode
            )
            let cmd = try TerminalLauncher.buildClaudeCommandLine(
                paths: paths,
                isShimInPath: true,
                configuration: config
            )
            let expectedCmd = expectedArgs.isEmpty
                ? "'\(shimPath)'"
                : "'\(shimPath)' " + expectedArgs.joined(separator: " ")
            XCTAssertEqual(cmd, expectedCmd, "Mismatch for permission mode \(mode)")
            let ghostty = try TerminalLauncher.buildGhosttyArguments(paths: paths, configuration: config)
            XCTAssertEqual(ghostty, ["-e", shimPath] + expectedArgs)
        }

        // 2. Models (opus, sonnet, fable, haiku, custom slug), fallback model, and effort levels
        XCTAssertNil(ClaudeModelChoice.defaultModel.cliValue)
        XCTAssertNil(ClaudeModelChoice.custom.cliValue)
        for choice in [ClaudeModelChoice.opus, .sonnet, .fable, .haiku] {
            let cliValue = try XCTUnwrap(choice.cliValue)
            let cmd = try TerminalLauncher.buildClaudeCommandLine(
                paths: paths,
                isShimInPath: true,
                configuration: ClaudeLaunchConfiguration(modelFlag: cliValue)
            )
            XCTAssertEqual(cmd, "'\(shimPath)' --model \(cliValue)")
        }

        XCTAssertNil(ClaudeEffortLevel.defaultEffort.cliValue)
        for effort in [ClaudeEffortLevel.low, .medium, .high, .xhigh, .max] {
            let effortValue = try XCTUnwrap(effort.cliValue)
            let cmd = try TerminalLauncher.buildClaudeCommandLine(
                paths: paths,
                isShimInPath: true,
                configuration: ClaudeLaunchConfiguration(
                    modelFlag: "claude-opus-4-6",
                    fallbackModelFlag: "sonnet",
                    effortLevel: effort
                )
            )
            XCTAssertEqual(
                cmd,
                "'\(shimPath)' --model claude-opus-4-6 --fallback-model sonnet --effort \(effortValue)"
            )
        }

        // 3. Session modes, fork-session, worktree, Chrome, IDE, safe, bare, verbose, remoteControlMode
        let newForkIgnoredCmd = try TerminalLauncher.buildClaudeCommandLine(
            paths: paths,
            isShimInPath: true,
            configuration: ClaudeLaunchConfiguration(
                sessionMode: .newSession,
                forkSession: true
            )
        )
        XCTAssertEqual(newForkIgnoredCmd, "'\(shimPath)'")

        let continueFullConfig = ClaudeLaunchConfiguration(
            workingDirectory: workDir,
            additionalFlags: ["--max-turns=12"],
            permissionMode: .acceptEdits,
            modelFlag: "fable",
            fallbackModelFlag: "haiku",
            effortLevel: .xhigh,
            sessionMode: .continueLast,
            forkSession: true,
            remoteControlMode: .forceOff,
            chromeMode: .enabled,
            connectIDE: true,
            safeMode: true,
            bareMode: true,
            verbose: true,
            useWorktree: true
        )
        let continueCmd = try TerminalLauncher.buildClaudeCommandLine(
            paths: paths,
            isShimInPath: true,
            configuration: continueFullConfig
        )
        XCTAssertEqual(
            continueCmd,
            "cd '\(escapedWorkDir)' && '\(shimPath)' --permission-mode acceptEdits --model fable --fallback-model haiku --effort xhigh --continue --fork-session --settings '{\"remoteControlAtStartup\":false}' --chrome --ide --safe-mode --bare --verbose --worktree --max-turns=12"
        )

        let continueGhostty = try TerminalLauncher.buildGhosttyArguments(
            paths: paths,
            configuration: continueFullConfig
        )
        XCTAssertEqual(
            continueGhostty,
            [
                "--working-directory=\(workDir.path)",
                "-e",
                shimPath,
                "--permission-mode", "acceptEdits",
                "--model", "fable",
                "--fallback-model", "haiku",
                "--effort", "xhigh",
                "--continue",
                "--fork-session",
                "--settings", "{\"remoteControlAtStartup\":false}",
                "--chrome",
                "--ide",
                "--safe-mode",
                "--bare",
                "--verbose",
                "--worktree",
                "--max-turns=12"
            ]
        )

        let resumeForceOnConfig = ClaudeLaunchConfiguration(
            sessionMode: .resumePicker,
            forkSession: true,
            remoteControlMode: .forceOn,
            chromeMode: .disabled
        )
        let resumeForceOnCmd = try TerminalLauncher.buildClaudeCommandLine(
            paths: paths,
            isShimInPath: true,
            configuration: resumeForceOnConfig
        )
        XCTAssertEqual(
            resumeForceOnCmd,
            "'\(shimPath)' --resume --fork-session --remote-control --no-chrome"
        )
        let resumeForceOnGhostty = try TerminalLauncher.buildGhosttyArguments(
            paths: paths,
            configuration: resumeForceOnConfig
        )
        XCTAssertEqual(
            resumeForceOnGhostty,
            ["-e", shimPath, "--resume", "--fork-session", "--remote-control", "--no-chrome"]
        )

        // 4. Invalid custom/fallback model injection rejected via TerminalLaunchError.invalidFlag
        for invalidModel in ["opus; rm -rf /", "$(whoami)", "sonnet && id", "haiku\nwhoami", "'opus'"] {
            XCTAssertThrowsError(
                try TerminalLauncher.buildClaudeCommandLine(
                    paths: paths,
                    isShimInPath: true,
                    configuration: ClaudeLaunchConfiguration(modelFlag: invalidModel)
                )
            ) { error in
                guard case TerminalLaunchError.invalidFlag = error else {
                    XCTFail("Expected .invalidFlag for modelFlag '\(invalidModel)', got \(error)")
                    return
                }
            }
            XCTAssertThrowsError(
                try TerminalLauncher.buildGhosttyArguments(
                    paths: paths,
                    configuration: ClaudeLaunchConfiguration(fallbackModelFlag: invalidModel)
                )
            ) { error in
                guard case TerminalLaunchError.invalidFlag = error else {
                    XCTFail("Expected .invalidFlag for fallbackModelFlag '\(invalidModel)', got \(error)")
                    return
                }
            }
        }

        // 5. prependRealClaudeDirToPathForDefault: true for .systemDefault
        let defaultPrependConfig = ClaudeLaunchConfiguration(
            workingDirectory: workDir,
            targetKind: .systemDefault,
            realClaudeURL: realClaude,
            permissionMode: .bypassPermissions,
            remoteControlMode: .forceOff,
            prependRealClaudeDirToPathForDefault: true
        )
        let defaultPrependCmd = try TerminalLauncher.buildClaudeCommandLine(
            paths: paths,
            isShimInPath: false,
            configuration: defaultPrependConfig
        )
        XCTAssertEqual(
            defaultPrependCmd,
            "unset CLAUDE_CONFIG_DIR CLAUDE_SECURESTORAGE_CONFIG_DIR; export PATH='\(realDir.path)':\"$PATH\"; cd '\(escapedWorkDir)' && '\(realClaude.path)' --dangerously-skip-permissions --settings '{\"remoteControlAtStartup\":false}'"
        )

        // 6. Maintenance commands (.update and .doctor)
        let updateCmd = try TerminalLauncher.buildMaintenanceCommandLine(
            action: .update,
            realClaudeURL: realClaude
        )
        XCTAssertEqual(
            updateCmd,
            "unset CLAUDE_CONFIG_DIR CLAUDE_SECURESTORAGE_CONFIG_DIR; export PATH='\(realDir.path)':\"$PATH\"; '\(realClaude.path)' update"
        )
        let doctorCmd = try TerminalLauncher.buildMaintenanceCommandLine(
            action: .doctor,
            realClaudeURL: realClaude
        )
        XCTAssertEqual(
            doctorCmd,
            "unset CLAUDE_CONFIG_DIR CLAUDE_SECURESTORAGE_CONFIG_DIR; export PATH='\(realDir.path)':\"$PATH\"; '\(realClaude.path)' doctor"
        )
        XCTAssertThrowsError(
            try TerminalLauncher.buildMaintenanceCommandLine(action: .update, realClaudeURL: nil)
        ) { error in
            guard case TerminalLaunchError.terminalLaunchFailed = error else {
                XCTFail("Expected .terminalLaunchFailed when realClaudeURL is nil, got \(error)")
                return
            }
        }

        let mockRunner = MockSubprocessRunner()
        let launcher = TerminalLauncher(runner: mockRunner)
        try await launcher.launchMaintenanceAction(.doctor, terminal: .terminalApp, realClaudeURL: realClaude)
        XCTAssertEqual(mockRunner.recordedCommands.count, 1)
        let script = mockRunner.recordedCommands[0].arguments.last ?? ""
        XCTAssertTrue(script.contains("unset CLAUDE_CONFIG_DIR CLAUDE_SECURESTORAGE_CONFIG_DIR;"))
        XCTAssertTrue(script.contains("doctor"))
    }

    func testClaudeAccountServiceDiagnosticsAndClearFailedUpdateMarkers() throws {
        let root = try makeTempDirectory(prefix: "diagnostics-markers")
        let defaultDir = root.appendingPathComponent("default-claude", isDirectory: true)
        let workDir = root.appendingPathComponent("profiles/work", isDirectory: true)
        let personalDir = root.appendingPathComponent("profiles/personal", isDirectory: true)
        let cleanDir = root.appendingPathComponent("profiles/clean", isDirectory: true)
        for dir in [defaultDir, workDir, personalDir, cleanDir] {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }

        // Default profile: failed update marker + regular settings.json with remoteControlAtStartup: true
        let defaultMarkerURL = defaultDir.appendingPathComponent(".last-update-result.json")
        let failedMarkerJSON = """
        {
          "outcome": "failed",
          "status": "install_failed",
          "version_from": "2.1.325",
          "timestamp": "2026-11-15T10:00:00Z"
        }
        """
        try Data(failedMarkerJSON.utf8).write(to: defaultMarkerURL)
        let defaultSettingsURL = defaultDir.appendingPathComponent("settings.json")
        let defaultSettingsContent = #"{"remoteControlAtStartup":true,"theme":"dark"}"# + "\n"
        try Data(defaultSettingsContent.utf8).write(to: defaultSettingsURL)

        // Work managed profile: failed update marker + symlinked settings.json pointing to Default settings.json
        let workMarkerURL = workDir.appendingPathComponent(".last-update-result.json")
        let workFailedMarkerJSON = """
        {
          "outcome": "failed",
          "status": "install_failed",
          "version_from": "2.1.325",
          "timestamp": 1763200000
        }
        """
        try Data(workFailedMarkerJSON.utf8).write(to: workMarkerURL)
        let workSettingsURL = workDir.appendingPathComponent("settings.json")
        try FileManager.default.createSymbolicLink(at: workSettingsURL, withDestinationURL: defaultSettingsURL)

        // Personal managed profile: success update marker + regular settings.json with remoteControlAtStartup: false
        let personalMarkerURL = personalDir.appendingPathComponent(".last-update-result.json")
        let successMarkerJSON = """
        {
          "outcome": "success",
          "status": "up_to_date",
          "version_from": "2.1.325",
          "timestamp": "2026-11-15T11:00:00Z"
        }
        """
        try Data(successMarkerJSON.utf8).write(to: personalMarkerURL)
        let personalSettingsURL = personalDir.appendingPathComponent("settings.json")
        let personalSettingsContent = #"{"remoteControlAtStartup":false}"# + "\n"
        try Data(personalSettingsContent.utf8).write(to: personalSettingsURL)

        let profiles = [
            AccountProfile(
                name: AccountProfile.systemDefaultName,
                configDir: defaultDir,
                createdAt: nil,
                isActive: false,
                index: 1,
                storageKind: .systemDefault
            ),
            AccountProfile(
                name: "work",
                configDir: workDir,
                createdAt: Date(timeIntervalSince1970: 1_700_000_000),
                isActive: true,
                index: 2,
                storageKind: .managed
            ),
            AccountProfile(
                name: "personal",
                configDir: personalDir,
                createdAt: Date(timeIntervalSince1970: 1_700_000_100),
                isActive: false,
                index: 3,
                storageKind: .managed
            ),
            AccountProfile(
                name: "clean",
                configDir: cleanDir,
                createdAt: Date(timeIntervalSince1970: 1_700_000_200),
                isActive: false,
                index: 4,
                storageKind: .managed
            )
        ]

        let initialDiagnostics = ClaudeAccountService.inspectProfileDiagnostics(for: profiles)
        XCTAssertEqual(initialDiagnostics.count, 4)

        let defaultDiag = try XCTUnwrap(initialDiagnostics[AccountProfile.systemDefaultName])
        XCTAssertTrue(defaultDiag.lastUpdateFailed)
        XCTAssertEqual(defaultDiag.lastUpdateOutcome, "failed")
        XCTAssertEqual(defaultDiag.lastUpdateStatus, "install_failed")
        XCTAssertEqual(defaultDiag.lastUpdateVersionFrom, "2.1.325")
        XCTAssertEqual(defaultDiag.lastUpdateTimestamp, "2026-11-15T10:00:00Z")
        XCTAssertTrue(defaultDiag.remoteControlAtStartupEnabled)
        XCTAssertFalse(defaultDiag.isSettingsSymlinked)

        let workDiag = try XCTUnwrap(initialDiagnostics["work"])
        XCTAssertTrue(workDiag.lastUpdateFailed)
        XCTAssertEqual(workDiag.lastUpdateOutcome, "failed")
        XCTAssertEqual(workDiag.lastUpdateStatus, "install_failed")
        XCTAssertEqual(workDiag.lastUpdateVersionFrom, "2.1.325")
        XCTAssertEqual(workDiag.lastUpdateTimestamp, "1763200000")
        XCTAssertTrue(workDiag.remoteControlAtStartupEnabled)
        XCTAssertTrue(workDiag.isSettingsSymlinked)

        let personalDiag = try XCTUnwrap(initialDiagnostics["personal"])
        XCTAssertFalse(personalDiag.lastUpdateFailed)
        XCTAssertEqual(personalDiag.lastUpdateOutcome, "success")
        XCTAssertEqual(personalDiag.lastUpdateStatus, "up_to_date")
        XCTAssertEqual(personalDiag.lastUpdateVersionFrom, "2.1.325")
        XCTAssertFalse(personalDiag.remoteControlAtStartupEnabled)
        XCTAssertFalse(personalDiag.isSettingsSymlinked)

        let cleanDiag = try XCTUnwrap(initialDiagnostics["clean"])
        XCTAssertFalse(cleanDiag.lastUpdateFailed)
        XCTAssertNil(cleanDiag.lastUpdateOutcome)
        XCTAssertNil(cleanDiag.lastUpdateStatus)
        XCTAssertNil(cleanDiag.lastUpdateVersionFrom)
        XCTAssertFalse(cleanDiag.remoteControlAtStartupEnabled)
        XCTAssertFalse(cleanDiag.isSettingsSymlinked)

        // Clear ONLY failed markers
        let clearedCount = try ClaudeAccountService.clearFailedUpdateMarkers(for: profiles)
        XCTAssertEqual(clearedCount, 2)

        XCTAssertFalse(FileManager.default.fileExists(atPath: defaultMarkerURL.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: workMarkerURL.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: personalMarkerURL.path))
        XCTAssertEqual(try String(contentsOf: personalMarkerURL, encoding: .utf8), successMarkerJSON)
        XCTAssertEqual(try String(contentsOf: defaultSettingsURL, encoding: .utf8), defaultSettingsContent)
        XCTAssertEqual(
            (try FileManager.default.attributesOfItem(atPath: workSettingsURL.path)[.type] as? FileAttributeType),
            .typeSymbolicLink
        )
        XCTAssertEqual(try String(contentsOf: personalSettingsURL, encoding: .utf8), personalSettingsContent)

        let afterClearDiagnostics = ClaudeAccountService.inspectProfileDiagnostics(for: profiles)
        XCTAssertFalse(try XCTUnwrap(afterClearDiagnostics[AccountProfile.systemDefaultName]).lastUpdateFailed)
        XCTAssertTrue(try XCTUnwrap(afterClearDiagnostics[AccountProfile.systemDefaultName]).remoteControlAtStartupEnabled)
        XCTAssertFalse(try XCTUnwrap(afterClearDiagnostics["work"]).lastUpdateFailed)
        XCTAssertTrue(try XCTUnwrap(afterClearDiagnostics["work"]).remoteControlAtStartupEnabled)
        XCTAssertTrue(try XCTUnwrap(afterClearDiagnostics["work"]).isSettingsSymlinked)
        XCTAssertFalse(try XCTUnwrap(afterClearDiagnostics["personal"]).lastUpdateFailed)
        XCTAssertEqual(try XCTUnwrap(afterClearDiagnostics["personal"]).lastUpdateOutcome, "success")

        // Second clear removes 0
        XCTAssertEqual(try ClaudeAccountService.clearFailedUpdateMarkers(for: profiles), 0)
    }

    func testConfigSyncServiceMaterializeIndependentCopyAndLinkStates() throws {
        let root = try makeTempDirectory(prefix: "config-sync-wave4")
        let globalDir = root.appendingPathComponent("global-claude", isDirectory: true)
        let profileDir = root.appendingPathComponent("profile-work", isDirectory: true)
        let externalDir = root.appendingPathComponent("external", isDirectory: true)
        try FileManager.default.createDirectory(at: globalDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: profileDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: externalDir, withIntermediateDirectories: true)

        let globalSettingsURL = globalDir.appendingPathComponent("settings.json")
        let globalSettingsContent = "{\"remoteControlAtStartup\":true,\"theme\":\"solarized\"}\n"
        try Data(globalSettingsContent.utf8).write(to: globalSettingsURL)

        let globalSkillsDir = globalDir.appendingPathComponent("skills/review", isDirectory: true)
        try FileManager.default.createDirectory(at: globalSkillsDir, withIntermediateDirectories: true)
        try Data("# Review\n".utf8).write(to: globalSkillsDir.appendingPathComponent("SKILL.md"))

        let localClaudeMDURL = profileDir.appendingPathComponent("CLAUDE.md")
        try Data("# Local Only\n".utf8).write(to: localClaudeMDURL)

        let externalCommandsDir = externalDir.appendingPathComponent("commands", isDirectory: true)
        try FileManager.default.createDirectory(at: externalCommandsDir, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(
            at: profileDir.appendingPathComponent("commands"),
            withDestinationURL: externalCommandsDir
        )

        let syncService = ConfigSyncService(globalClaudeDir: globalDir)

        // Verify itemLinkState across .notPresent, .independentCopy, .otherSymlink, .managedSymlink
        XCTAssertEqual(syncService.itemLinkState(item: .settingsJSON, inProfileDir: profileDir), .notPresent)
        XCTAssertEqual(syncService.itemLinkState(item: .agents, inProfileDir: profileDir), .notPresent)
        XCTAssertEqual(syncService.itemLinkState(item: .claudeMD, inProfileDir: profileDir), .independentCopy)
        XCTAssertEqual(syncService.itemLinkState(item: .commands, inProfileDir: profileDir), .otherSymlink)

        _ = try syncService.sync(items: [.settingsJSON, .skills, .claudeMD, .commands], toProfileDir: profileDir)
        XCTAssertEqual(syncService.itemLinkState(item: .settingsJSON, inProfileDir: profileDir), .managedSymlink)
        XCTAssertEqual(syncService.itemLinkState(item: .skills, inProfileDir: profileDir), .managedSymlink)
        XCTAssertEqual(syncService.itemLinkState(item: .claudeMD, inProfileDir: profileDir), .independentCopy)
        XCTAssertEqual(syncService.itemLinkState(item: .commands, inProfileDir: profileDir), .otherSymlink)

        // Non-managed entries return false cleanly
        XCTAssertFalse(try syncService.materializeIndependentCopy(item: .agents, inProfileDir: profileDir))
        XCTAssertFalse(try syncService.materializeIndependentCopy(item: .claudeMD, inProfileDir: profileDir))
        XCTAssertFalse(try syncService.materializeIndependentCopy(item: .commands, inProfileDir: profileDir))

        // Materialize managed symlink for settings.json into an independent regular file copy
        let convertedSettings = try syncService.materializeIndependentCopy(item: .settingsJSON, inProfileDir: profileDir)
        XCTAssertTrue(convertedSettings)
        XCTAssertEqual(syncService.itemLinkState(item: .settingsJSON, inProfileDir: profileDir), .independentCopy)

        let profileSettingsURL = profileDir.appendingPathComponent("settings.json")
        let profileSettingsAttrs = try FileManager.default.attributesOfItem(atPath: profileSettingsURL.path)
        XCTAssertEqual(profileSettingsAttrs[.type] as? FileAttributeType, .typeRegular)
        XCTAssertEqual(try String(contentsOf: profileSettingsURL, encoding: .utf8), globalSettingsContent)

        // Modifying the materialized independent copy leaves global ~/.claude/settings.json intact
        try Data("{\"remoteControlAtStartup\":false}\n".utf8).write(to: profileSettingsURL)
        XCTAssertEqual(try String(contentsOf: globalSettingsURL, encoding: .utf8), globalSettingsContent)

        // Materialize managed directory symlink (skills/) into an independent directory copy
        let convertedSkills = try syncService.materializeIndependentCopy(item: .skills, inProfileDir: profileDir)
        XCTAssertTrue(convertedSkills)
        XCTAssertEqual(syncService.itemLinkState(item: .skills, inProfileDir: profileDir), .independentCopy)
        XCTAssertEqual(
            try String(contentsOf: profileDir.appendingPathComponent("skills/review/SKILL.md"), encoding: .utf8),
            "# Review\n"
        )
        XCTAssertTrue(FileManager.default.fileExists(atPath: globalSkillsDir.appendingPathComponent("SKILL.md").path))

        // Broken managed symlink throws ConfigSyncError.missingSymlinkTarget
        let brokenAgentsSymlink = profileDir.appendingPathComponent("agents")
        try FileManager.default.createSymbolicLink(
            at: brokenAgentsSymlink,
            withDestinationURL: globalDir.appendingPathComponent("agents", isDirectory: true)
        )
        XCTAssertThrowsError(
            try syncService.materializeIndependentCopy(item: .agents, inProfileDir: profileDir)
        ) { error in
            guard case ConfigSyncError.missingSymlinkTarget(let item, _) = error else {
                XCTFail("Expected .missingSymlinkTarget, got \(error)")
                return
            }
            XCTAssertEqual(item, ConfigSyncItem.agents.rawValue)
        }
    }

    func testAppSettingsWave4CustomControlsAndBidirectionalSync() async throws {
        let root = try makeTempDirectory(prefix: "app-settings-wave4")
        let launchAgentsDir = root.appendingPathComponent("LaunchAgents", isDirectory: true)
        let fakeAppBundle = root.appendingPathComponent("ClaudeAccountBar.app", isDirectory: true)
        try makeExecutableFile(at: fakeAppBundle.appendingPathComponent("Contents/MacOS/ClaudeAccountBar"))

        let suiteName = "com.claudeaccountbar.tests.wave4.\(UUID().uuidString)"
        addTeardownBlock {
            UserDefaults(suiteName: suiteName)?.removePersistentDomain(forName: suiteName)
        }

        try await MainActor.run {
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

            // Verify Wave 4 launch control defaults
            XCTAssertEqual(settings.permissionMode, .bypassPermissions)
            XCTAssertTrue(settings.dangerouslySkipPermissions)
            XCTAssertEqual(settings.modelChoice, .defaultModel)
            XCTAssertEqual(settings.customModelName, "")
            XCTAssertEqual(settings.fallbackModelName, "")
            XCTAssertEqual(settings.effortLevel, .defaultEffort)
            XCTAssertEqual(settings.sessionMode, .newSession)
            XCTAssertFalse(settings.continueSessionOnLaunch)
            XCTAssertFalse(settings.forkSessionOnResume)
            XCTAssertEqual(settings.remoteControlMode, .followConfig)
            XCTAssertEqual(settings.chromeMode, .defaultMode)
            XCTAssertFalse(settings.connectIDEOnLaunch)
            XCTAssertFalse(settings.safeModeOnLaunch)
            XCTAssertFalse(settings.bareModeOnLaunch)
            XCTAssertFalse(settings.verboseOnLaunch)
            XCTAssertFalse(settings.worktreeOnLaunch)
            XCTAssertEqual(settings.pinnedWorkingDirectoryPaths, [])
            XCTAssertEqual(settings.customPresets, [])
            XCTAssertEqual(settings.allPresets.count, 4)

            // Bidirectional sync: permissionMode <-> dangerouslySkipPermissions
            settings.permissionMode = .plan
            XCTAssertFalse(settings.dangerouslySkipPermissions)
            settings.dangerouslySkipPermissions = true
            XCTAssertEqual(settings.permissionMode, .bypassPermissions)
            settings.dangerouslySkipPermissions = false
            XCTAssertEqual(settings.permissionMode, .standard)
            settings.permissionMode = .auto
            XCTAssertFalse(settings.dangerouslySkipPermissions)

            // Bidirectional sync: sessionMode <-> continueSessionOnLaunch
            settings.continueSessionOnLaunch = true
            XCTAssertEqual(settings.sessionMode, .continueLast)
            settings.sessionMode = .resumePicker
            XCTAssertFalse(settings.continueSessionOnLaunch)
            settings.sessionMode = .continueLast
            XCTAssertTrue(settings.continueSessionOnLaunch)
            settings.continueSessionOnLaunch = false
            XCTAssertEqual(settings.sessionMode, .newSession)

            // Pinned working directories toggle/remove
            let repoA = root.appendingPathComponent("repo-a", isDirectory: true)
            let repoB = root.appendingPathComponent("repo-b", isDirectory: true)
            settings.togglePinnedWorkingDirectory("   ")
            XCTAssertTrue(settings.pinnedWorkingDirectoryPaths.isEmpty)

            settings.togglePinnedWorkingDirectory(repoA.path)
            XCTAssertTrue(settings.isWorkingDirectoryPinned(repoA.path))
            XCTAssertTrue(settings.isWorkingDirectoryPinned(repoA.path + "/."))
            XCTAssertEqual(settings.pinnedWorkingDirectoryPaths, [repoA.standardizedFileURL.path])

            settings.togglePinnedWorkingDirectory(repoB.path)
            XCTAssertEqual(
                settings.pinnedWorkingDirectoryPaths,
                [repoA.standardizedFileURL.path, repoB.standardizedFileURL.path]
            )

            settings.togglePinnedWorkingDirectory(repoA.path + "/.")
            XCTAssertFalse(settings.isWorkingDirectoryPinned(repoA.path))
            XCTAssertEqual(settings.pinnedWorkingDirectoryPaths, [repoB.standardizedFileURL.path])

            settings.removePinnedWorkingDirectory(repoB.path + "/.")
            XCTAssertTrue(settings.pinnedWorkingDirectoryPaths.isEmpty)

            settings.togglePinnedWorkingDirectory(repoA.path)

            // Custom presets: saveCurrentAsPreset / applyPreset / deleteCustomPreset
            XCTAssertNil(settings.saveCurrentAsPreset(name: "   "))

            settings.permissionMode = .acceptEdits
            settings.modelChoice = .custom
            settings.customModelName = "claude-opus-4-6"
            settings.fallbackModelName = "sonnet"
            settings.effortLevel = .xhigh
            settings.sessionMode = .resumePicker
            settings.forkSessionOnResume = true
            settings.remoteControlMode = .forceOff
            settings.chromeMode = .enabled
            settings.connectIDEOnLaunch = true
            settings.safeModeOnLaunch = true
            settings.bareModeOnLaunch = true
            settings.verboseOnLaunch = true
            settings.worktreeOnLaunch = true
            settings.additionalClaudeFlags = "--max-turns=5"

            let savedPreset = try XCTUnwrap(settings.saveCurrentAsPreset(name: "My Wave4 Preset"))
            XCTAssertFalse(savedPreset.isBuiltIn)
            XCTAssertEqual(savedPreset.name, "My Wave4 Preset")
            XCTAssertEqual(savedPreset.permissionMode, .acceptEdits)
            XCTAssertEqual(savedPreset.modelChoice, .custom)
            XCTAssertEqual(savedPreset.customModelName, "claude-opus-4-6")
            XCTAssertEqual(savedPreset.effortLevel, .xhigh)
            XCTAssertEqual(savedPreset.sessionMode, .resumePicker)
            XCTAssertEqual(savedPreset.remoteControlMode, .forceOff)
            XCTAssertTrue(savedPreset.safeMode)
            XCTAssertTrue(savedPreset.bareMode)
            XCTAssertTrue(savedPreset.useWorktree)
            XCTAssertEqual(settings.allPresets.count, 5)

            // Apply built-in preset ("Deep Architecture")
            let deepArchitecture = try XCTUnwrap(LaunchPreset.builtInPresets.first { $0.name == "Deep Architecture" })
            settings.applyPreset(deepArchitecture)
            XCTAssertEqual(settings.permissionMode, .plan)
            XCTAssertFalse(settings.dangerouslySkipPermissions)
            XCTAssertEqual(settings.modelChoice, .opus)
            XCTAssertEqual(settings.effortLevel, .max)
            XCTAssertEqual(settings.sessionMode, .newSession)
            XCTAssertEqual(settings.remoteControlMode, .forceOff)
            XCTAssertFalse(settings.safeModeOnLaunch)

            // Profile launch overrides persistence
            let workOverride = ProfileLaunchOverride(
                profileName: "work",
                workingDirectoryPath: repoB.path + "/.",
                remoteControlMode: .forceOff,
                modelChoice: .sonnet,
                effortLevel: .high
            )
            settings.setOverride(workOverride, for: "work")
            settings.setOverride(ProfileLaunchOverride(profileName: "empty-ignored"), for: "personal")
            XCTAssertNil(settings.override(for: "personal"))

            // Reload from UserDefaults and verify persistence
            let reloaded = AppSettings(defaults: defaults, loginItemService: loginItemService)
            XCTAssertEqual(reloaded.permissionMode, .plan)
            XCTAssertFalse(reloaded.dangerouslySkipPermissions)
            XCTAssertEqual(reloaded.modelChoice, .opus)
            XCTAssertEqual(reloaded.effortLevel, .max)
            XCTAssertEqual(reloaded.sessionMode, .newSession)
            XCTAssertEqual(reloaded.pinnedWorkingDirectoryPaths, [repoA.standardizedFileURL.path])
            XCTAssertEqual(reloaded.customPresets, [savedPreset])
            XCTAssertEqual(reloaded.allPresets.count, 5)

            let reloadedOverride = try XCTUnwrap(reloaded.override(for: "work"))
            XCTAssertEqual(reloadedOverride.workingDirectoryPath, repoB.standardizedFileURL.path)
            XCTAssertEqual(reloadedOverride.remoteControlMode, .forceOff)
            XCTAssertEqual(reloadedOverride.modelChoice, .sonnet)
            XCTAssertEqual(reloadedOverride.effortLevel, .high)

            // Apply saved custom preset on reloaded settings
            reloaded.applyPreset(savedPreset)
            XCTAssertEqual(reloaded.permissionMode, .acceptEdits)
            XCTAssertEqual(reloaded.modelChoice, .custom)
            XCTAssertEqual(reloaded.customModelName, "claude-opus-4-6")
            XCTAssertEqual(reloaded.effortLevel, .xhigh)
            XCTAssertEqual(reloaded.sessionMode, .resumePicker)
            XCTAssertTrue(reloaded.safeModeOnLaunch)
            XCTAssertTrue(reloaded.bareModeOnLaunch)
            XCTAssertTrue(reloaded.worktreeOnLaunch)

            // Deleting a built-in preset is a no-op; deleting custom preset removes it
            reloaded.deleteCustomPreset(id: deepArchitecture.id)
            XCTAssertEqual(reloaded.allPresets.count, 5)
            reloaded.deleteCustomPreset(id: savedPreset.id)
            XCTAssertTrue(reloaded.customPresets.isEmpty)
            XCTAssertEqual(reloaded.allPresets.count, 4)

            // Removing override clears it
            reloaded.setOverride(nil, for: "work")
            XCTAssertNil(reloaded.override(for: "work"))

            // Reset launch controls back to Wave 4 defaults
            reloaded.remoteControlMode = .forceOn
            reloaded.resetLaunchControlsToDefaults()
            XCTAssertEqual(reloaded.permissionMode, .bypassPermissions)
            XCTAssertTrue(reloaded.dangerouslySkipPermissions)
            XCTAssertEqual(reloaded.modelChoice, .defaultModel)
            XCTAssertEqual(reloaded.customModelName, "")
            XCTAssertEqual(reloaded.fallbackModelName, "")
            XCTAssertEqual(reloaded.effortLevel, .defaultEffort)
            XCTAssertEqual(reloaded.sessionMode, .newSession)
            XCTAssertFalse(reloaded.continueSessionOnLaunch)
            XCTAssertFalse(reloaded.forkSessionOnResume)
            XCTAssertEqual(reloaded.remoteControlMode, .followConfig)
            XCTAssertEqual(reloaded.chromeMode, .defaultMode)
            XCTAssertFalse(reloaded.connectIDEOnLaunch)
            XCTAssertFalse(reloaded.safeModeOnLaunch)
            XCTAssertFalse(reloaded.bareModeOnLaunch)
            XCTAssertFalse(reloaded.verboseOnLaunch)
            XCTAssertFalse(reloaded.worktreeOnLaunch)
            XCTAssertEqual(reloaded.additionalClaudeFlags, "")

            // Legacy v1.2.0 UserDefaults migration when new keys are absent
            defaults.removePersistentDomain(forName: suiteName)
            defaults.set(false, forKey: "ClaudeAccountBar.dangerouslySkipPermissions")
            defaults.set(true, forKey: "ClaudeAccountBar.continueSessionOnLaunch")
            let migrated = AppSettings(defaults: defaults, loginItemService: loginItemService)
            XCTAssertFalse(migrated.dangerouslySkipPermissions)
            XCTAssertEqual(migrated.permissionMode, .standard)
            XCTAssertTrue(migrated.continueSessionOnLaunch)
            XCTAssertEqual(migrated.sessionMode, .continueLast)
        }
    }

    // MARK: - Wave 5 (v1.4.0) Telemetry Modes, Resume, Smart Workspaces & Portable Backup

    func testUsageDisplayModesAndNo5hLimitFormatting() throws {
        let now = Date(timeIntervalSince1970: 1_763_200_000)

        // 1. Default AccountUsageSummary properties + Wave 4 JSON backward compatibility
        let defaultSummary = AccountUsageSummary(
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
        XCTAssertEqual(defaultSummary.turns7d, 0)
        XCTAssertEqual(defaultSummary.tokens7d, 0)
        XCTAssertEqual(defaultSummary.totalSessions, 0)
        XCTAssertNil(defaultSummary.topModelName)
        XCTAssertEqual(defaultSummary.recentSessions, [])
        XCTAssertNil(defaultSummary.latestSession)

        let legacySummaryJSON = """
        {
          "turns5h": 2,
          "tokens5h": 1500,
          "turns24h": 5,
          "tokens24h": 4200,
          "totalHistoricalMessages": 80,
          "loadFraction": 0.1,
          "loadLevel": "light"
        }
        """
        let decodedLegacy = try JSONDecoder().decode(AccountUsageSummary.self, from: Data(legacySummaryJSON.utf8))
        XCTAssertEqual(decodedLegacy.turns7d, 0)
        XCTAssertEqual(decodedLegacy.tokens7d, 0)
        XCTAssertEqual(decodedLegacy.totalSessions, 0)
        XCTAssertNil(decodedLegacy.topModelName)
        XCTAssertEqual(decodedLegacy.recentSessions, [])

        // 2. RecentClaudeSession validation & formatters
        XCTAssertTrue(RecentClaudeSession.isValidSessionIdentifier("sess-123_ABC"))
        XCTAssertTrue(RecentClaudeSession.isValidSessionIdentifier("a"))
        XCTAssertTrue(RecentClaudeSession.isValidSessionIdentifier(String(repeating: "x", count: 128)))

        for invalidID in ["", "-leading", String(repeating: "x", count: 129), "bad;id", "has space", "bad/slash", "$(id)", "café"] {
            XCTAssertFalse(
                RecentClaudeSession.isValidSessionIdentifier(invalidID),
                "Expected isValidSessionIdentifier(\(invalidID)) to be false"
            )
        }

        XCTAssertEqual(RecentClaudeSession.formatModelDisplayName("claude-opus-5-5"), "Opus 5.5")
        XCTAssertEqual(RecentClaudeSession.formatModelDisplayName("claude-fable-5-1"), "Fable 5.1")
        XCTAssertEqual(RecentClaudeSession.formatModelDisplayName("claude-sonnet-5-5"), "Sonnet 5.5")
        XCTAssertEqual(RecentClaudeSession.formatModelDisplayName("claude-haiku-4-5-20251001"), "Haiku 4.5")
        XCTAssertEqual(RecentClaudeSession.formatModelDisplayName("claude-opus-4-6[1m]"), "Opus 4.6")
        XCTAssertEqual(RecentClaudeSession.formatModelDisplayName("sonnet"), "Sonnet")
        XCTAssertNil(RecentClaudeSession.formatModelDisplayName(nil))
        XCTAssertNil(RecentClaudeSession.formatModelDisplayName("   "))
        XCTAssertNil(RecentClaudeSession.formatModelDisplayName("<synthetic>"))

        XCTAssertEqual(RecentClaudeSession.formatRelativeAge(from: now.addingTimeInterval(-30), now: now), "just now")
        XCTAssertEqual(RecentClaudeSession.formatRelativeAge(from: now.addingTimeInterval(-240), now: now), "4m ago")
        XCTAssertEqual(RecentClaudeSession.formatRelativeAge(from: now.addingTimeInterval(-7_200), now: now), "2h ago")
        XCTAssertEqual(RecentClaudeSession.formatRelativeAge(from: now.addingTimeInterval(-3 * 86_400), now: now), "3d ago")

        let sessionWithBranch = RecentClaudeSession(
            sessionId: "sess-101",
            workingDirectoryPath: "/tmp/claude-account",
            projectName: "claude-account",
            gitBranch: "main",
            modelName: "claude-opus-5-5",
            lastActiveAt: now.addingTimeInterval(-240),
            turnCount: 3
        )
        XCTAssertEqual(sessionWithBranch.id, "sess-101")
        XCTAssertEqual(sessionWithBranch.compactBreadcrumb(now: now), "claude-account · main · 4m ago")

        let sessionWithoutBranch = RecentClaudeSession(
            sessionId: "sess-102",
            workingDirectoryPath: "/tmp/sandbox",
            projectName: "sandbox",
            gitBranch: "   ",
            modelName: nil,
            lastActiveAt: now.addingTimeInterval(-7_200),
            turnCount: 1
        )
        XCTAssertEqual(sessionWithoutBranch.compactBreadcrumb(now: now), "sandbox · 2h ago")

        // 3. Fresh / Unlimited formatting across UsageDisplayMode
        XCTAssertEqual(defaultSummary.primarySummaryText(for: .activityAndWorkspace, now: now), "Unlimited · Ready")
        XCTAssertNil(defaultSummary.secondarySummaryText(for: .activityAndWorkspace, now: now))
        XCTAssertEqual(defaultSummary.primarySummaryText(for: .dailyAndWeeklyVolume, now: now), "Ready · 0 tok (7d)")
        XCTAssertNil(defaultSummary.secondarySummaryText(for: .dailyAndWeeklyVolume, now: now))
        XCTAssertNil(defaultSummary.primarySummaryText(for: .minimalIdentity, now: now))
        XCTAssertNil(defaultSummary.secondarySummaryText(for: .minimalIdentity, now: now))
        XCTAssertEqual(defaultSummary.primarySummaryText(for: .rolling5hWindow, now: now), "Ready · 0 turns (5h)")

        // 4. Idle today with 7d activity
        let weeklyOnlySummary = AccountUsageSummary(
            turns5h: 0,
            tokens5h: 0,
            turns24h: 0,
            tokens24h: 0,
            totalHistoricalMessages: 250,
            windowResetAt: nil,
            lastActiveAt: now.addingTimeInterval(-2 * 86_400),
            loadFraction: 0,
            loadLevel: .fresh,
            computedAt: now,
            turns7d: 14,
            tokens7d: 64_500,
            totalSessions: 9,
            topModelName: nil,
            recentSessions: [sessionWithoutBranch]
        )
        XCTAssertEqual(weeklyOnlySummary.primarySummaryText(for: .activityAndWorkspace, now: now), "7d: 64.5K tok")
        XCTAssertNil(weeklyOnlySummary.secondarySummaryText(for: .activityAndWorkspace, now: now))
        XCTAssertEqual(weeklyOnlySummary.primarySummaryText(for: .dailyAndWeeklyVolume, now: now), "Idle today · 7d: 64.5K tok")
        XCTAssertEqual(weeklyOnlySummary.secondarySummaryText(for: .dailyAndWeeklyVolume, now: now), "9 sessions")

        // 5. Active today + 7d + top model + recent session across all 4 display modes
        let activeSummary = AccountUsageSummary(
            turns5h: 4,
            tokens5h: 18_500,
            turns24h: 7,
            tokens24h: 32_400,
            totalHistoricalMessages: 900,
            windowResetAt: now.addingTimeInterval(75 * 60),
            lastActiveAt: now.addingTimeInterval(-240),
            loadFraction: 0.2,
            loadLevel: .light,
            computedAt: now,
            turns7d: 25,
            tokens7d: 145_000,
            totalSessions: 14,
            topModelName: "claude-opus-5-5",
            recentSessions: [sessionWithBranch, sessionWithoutBranch]
        )
        XCTAssertEqual(activeSummary.latestSession, sessionWithBranch)

        let activityPrimary = try XCTUnwrap(activeSummary.primarySummaryText(for: .activityAndWorkspace, now: now))
        let activitySecondary = try XCTUnwrap(activeSummary.secondarySummaryText(for: .activityAndWorkspace, now: now))
        let activityTooltip = activeSummary.tooltip(for: .activityAndWorkspace, now: now)
        XCTAssertEqual(activityPrimary, "Today: 7 turns · 32.4K tok")
        XCTAssertEqual(activitySecondary, "Opus 5.5")
        XCTAssertFalse(activityPrimary.contains("(5h)"))
        XCTAssertFalse(activityPrimary.contains("resets in"))
        XCTAssertFalse(activitySecondary.contains("(5h)"))
        XCTAssertFalse(activitySecondary.contains("resets in"))
        XCTAssertFalse(activityTooltip.contains("(5h)"))
        XCTAssertFalse(activityTooltip.contains("5h window"))
        XCTAssertFalse(activityTooltip.contains("resets in"))
        XCTAssertTrue(activityTooltip.contains("Today (24h): 7 turns, 32.4K tokens"))
        XCTAssertTrue(activityTooltip.contains("7-day volume: 25 turns, 145K tokens"))
        XCTAssertTrue(activityTooltip.contains("Top model: Opus 5.5"))
        XCTAssertTrue(activityTooltip.contains("Latest workspace: claude-account · main · 4m ago"))
        XCTAssertTrue(activityTooltip.contains("All-time: 14 sessions · 900 messages"))

        let volumePrimary = try XCTUnwrap(activeSummary.primarySummaryText(for: .dailyAndWeeklyVolume, now: now))
        let volumeSecondary = try XCTUnwrap(activeSummary.secondarySummaryText(for: .dailyAndWeeklyVolume, now: now))
        let volumeTooltip = activeSummary.tooltip(for: .dailyAndWeeklyVolume, now: now)
        XCTAssertEqual(volumePrimary, "Today: 32.4K tok · 7d: 145K tok")
        XCTAssertEqual(volumeSecondary, "Opus 5.5")
        XCTAssertFalse(volumePrimary.contains("5h"))
        XCTAssertFalse(volumeTooltip.contains("5h"))
        XCTAssertFalse(volumeTooltip.contains("resets in"))

        XCTAssertNil(activeSummary.primarySummaryText(for: .minimalIdentity, now: now))
        XCTAssertNil(activeSummary.secondarySummaryText(for: .minimalIdentity, now: now))
        XCTAssertFalse(activeSummary.tooltip(for: .minimalIdentity, now: now).contains("(5h)"))

        XCTAssertEqual(activeSummary.primarySummaryText(for: .rolling5hWindow, now: now), "4 turns · 18.5K tok (5h)")
        XCTAssertEqual(activeSummary.secondarySummaryText(for: .rolling5hWindow, now: now), "resets in 1h 15m")
        let rollingTooltip = activeSummary.tooltip(for: .rolling5hWindow, now: now)
        XCTAssertTrue(rollingTooltip.contains("5h window: 4 turns, 18.5K tokens (resets in 1h 15m)"))
    }

    func testLocalUsageServiceExtracts7DayVolumeTopModelAndRecentSessionsWithoutPromptParsing() async throws {
        let configDir = try makeTempDirectory(prefix: "local-usage-wave5")
        let repoADir = configDir.appendingPathComponent("projects/repo-a", isDirectory: true)
        let repoBDir = configDir.appendingPathComponent("projects/repo-b", isDirectory: true)
        try FileManager.default.createDirectory(at: repoADir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: repoBDir, withIntermediateDirectories: true)

        let now = Date(timeIntervalSince1970: floor(Date().timeIntervalSince1970))
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime]

        let dayFormatter = DateFormatter()
        dayFormatter.locale = Locale(identifier: "en_US_POSIX")
        dayFormatter.timeZone = TimeZone(secondsFromGMT: 0)
        dayFormatter.dateFormat = "yyyy-MM-dd"
        let todayDay = dayFormatter.string(from: now)

        let statsJSON = """
        {
          "totalSessions": 42,
          "totalMessages": 1350,
          "dailyActivity": [
            { "date": "\(todayDay)", "messageCount": 19, "sessionCount": 3 }
          ],
          "dailyModelTokens": [
            { "date": "\(todayDay)", "tokensByModel": { "claude-haiku-4-5-20251001": 500 } }
          ],
          "modelUsage": {
            "claude-haiku-4-5-20251001": {
              "inputTokens": 400,
              "outputTokens": 100,
              "cacheReadInputTokens": 0,
              "cacheCreationInputTokens": 0
            }
          }
        }
        """
        try Data(statsJSON.utf8).write(to: configDir.appendingPathComponent("stats-cache.json"))

        let secretPromptAlpha = "CONFIDENTIAL_USER_PROMPT_ALPHA_DO_NOT_LEAK"
        let secretPromptBeta = "CONFIDENTIAL_ASSISTANT_BODY_BETA_DO_NOT_LEAK"

        func writeTranscript(
            to url: URL,
            lines: [String],
            modDate: Date
        ) throws {
            let content = lines.joined(separator: "\n") + "\n"
            try Data(content.utf8).write(to: url)
            try FileManager.default.setAttributes([.modificationDate: modDate], ofItemAtPath: url.path)
        }

        // sess-01 (2 turns, Opus 5.5 = 15,000 tokens, latest at now - 600s)
        let sess01URL = repoADir.appendingPathComponent("sess-01.jsonl")
        try writeTranscript(
            to: sess01URL,
            lines: [
                #"{"timestamp":"\#(iso.string(from: now.addingTimeInterval(-1200)))","sessionId":"sess-01","cwd":"/tmp/ws/repo-a","gitBranch":"main","prompt":"\#(secretPromptAlpha)","message":{"role":"user","content":"\#(secretPromptBeta)","model":"claude-opus-5-5","usage":{"input_tokens":4000,"output_tokens":1000}}}"#,
                #"{"timestamp":"\#(iso.string(from: now.addingTimeInterval(-600)))","sessionId":"sess-01","cwd":"/tmp/ws/repo-a","gitBranch":"main","message":{"role":"assistant","content":"\#(secretPromptBeta)","model":"claude-opus-5-5","usage":{"input_tokens":7000,"output_tokens":2000,"cache_creation_input_tokens":500,"cache_read_input_tokens":500}}}"#
            ],
            modDate: now.addingTimeInterval(-600)
        )

        // sess-02 (1 turn, Sonnet 5.5 = 2,000 tokens, now - 1,800s)
        let sess02URL = repoADir.appendingPathComponent("sess-02.jsonl")
        try writeTranscript(
            to: sess02URL,
            lines: [
                #"{"timestamp":"\#(iso.string(from: now.addingTimeInterval(-1800)))","sessionId":"sess-02","cwd":"/tmp/ws/repo-a-feature","gitBranch":"feat/wave5","message":{"model":"claude-sonnet-5-5","content":"\#(secretPromptAlpha)","usage":{"input_tokens":1500,"output_tokens":500}}}"#
            ],
            modDate: now.addingTimeInterval(-1800)
        )

        // sess-03 (1 turn, Sonnet 5.5 = 3,000 tokens, now - 3d)
        let sess03URL = repoADir.appendingPathComponent("sess-03.jsonl")
        try writeTranscript(
            to: sess03URL,
            lines: [
                #"{"timestamp":"\#(iso.string(from: now.addingTimeInterval(-3 * 86_400)))","sessionId":"sess-03","cwd":"/tmp/ws/repo-a-fix","gitBranch":"fix/ci","message":{"model":"claude-sonnet-5-5","usage":{"input_tokens":2000,"output_tokens":1000}}}"#
            ],
            modDate: now.addingTimeInterval(-3 * 86_400)
        )

        // sess-04 (1 turn, Opus 5.5 = 4,000 tokens, newest at now - 300s)
        let sess04URL = repoBDir.appendingPathComponent("sess-04.jsonl")
        try writeTranscript(
            to: sess04URL,
            lines: [
                #"{"timestamp":"\#(iso.string(from: now.addingTimeInterval(-300)))","sessionId":"sess-04","cwd":"/tmp/ws/repo-b","gitBranch":"develop","message":{"model":"claude-opus-5-5","usage":{"input_tokens":3000,"output_tokens":1000}}}"#
            ],
            modDate: now.addingTimeInterval(-300)
        )

        // sess-05 (1 turn, Haiku 4.5 = 1,500 tokens, now - 3,600s)
        let sess05URL = repoBDir.appendingPathComponent("sess-05.jsonl")
        try writeTranscript(
            to: sess05URL,
            lines: [
                #"{"timestamp":"\#(iso.string(from: now.addingTimeInterval(-3600)))","sessionId":"sess-05","cwd":"/tmp/ws/repo-b-api","gitBranch":"api-v2","message":{"model":"claude-haiku-4-5-20251001","usage":{"input_tokens":1000,"output_tokens":500}}}"#
            ],
            modDate: now.addingTimeInterval(-3600)
        )

        // sess-06 (6th oldest within 7d: 500 tokens, now - 5d -> counted in 7d volume, dropped from top-5 recentSessions)
        let sess06URL = repoBDir.appendingPathComponent("sess-06.jsonl")
        try writeTranscript(
            to: sess06URL,
            lines: [
                #"{"timestamp":"\#(iso.string(from: now.addingTimeInterval(-5 * 86_400)))","sessionId":"sess-06","cwd":"/tmp/ws/repo-b-old","gitBranch":"legacy","message":{"model":"claude-haiku-4-5-20251001","usage":{"input_tokens":300,"output_tokens":200}}}"#
            ],
            modDate: now.addingTimeInterval(-5 * 86_400)
        )

        // Invalid sessionId with shell metacharacters MUST be skipped from recentSessions (no usage in this metadata-only line)
        let invalidSessionURL = repoBDir.appendingPathComponent("sess-bad.jsonl")
        try writeTranscript(
            to: invalidSessionURL,
            lines: [
                #"{"timestamp":"\#(iso.string(from: now.addingTimeInterval(-60)))","sessionId":"bad;id","cwd":"/tmp/ws/bad-repo","gitBranch":"evil","message":{"role":"user","content":"\#(secretPromptAlpha)"}}"#
            ],
            modDate: now.addingTimeInterval(-60)
        )

        // Transcript older than 7 days must be excluded from turns7d/tokens7d
        let stale9dURL = repoADir.appendingPathComponent("sess-stale-9d.jsonl")
        try writeTranscript(
            to: stale9dURL,
            lines: [
                #"{"timestamp":"\#(iso.string(from: now.addingTimeInterval(-9 * 86_400)))","sessionId":"sess-stale","cwd":"/tmp/ws/stale","gitBranch":"old","message":{"model":"claude-sonnet-5-5","usage":{"input_tokens":90000,"output_tokens":10000}}}"#
            ],
            modDate: now.addingTimeInterval(-9 * 86_400)
        )

        let service = LocalUsageService()
        let summary = await service.summarizeUsage(configDir: configDir, planTier: "max_20x", now: now)

        // 7d turns: sess-01 (2) + sess-02 (1) + sess-03 (1) + sess-04 (1) + sess-05 (1) + sess-06 (1) = 7
        // 7d tokens: 15,000 + 2,000 + 3,000 + 4,000 + 1,500 + 500 = 26,000
        XCTAssertEqual(summary.turns7d, 7)
        XCTAssertEqual(summary.tokens7d, 26_000)
        XCTAssertEqual(summary.totalSessions, 42)
        XCTAssertEqual(summary.totalHistoricalMessages, 1_350)
        XCTAssertEqual(summary.topModelName, "claude-opus-5-5")

        // Top 5 recent sessions sorted newest-first; bad;id and 6th-oldest sess-06 excluded
        XCTAssertEqual(
            summary.recentSessions.map(\.sessionId),
            ["sess-04", "sess-01", "sess-02", "sess-05", "sess-03"]
        )
        XCTAssertFalse(summary.recentSessions.contains { $0.sessionId == "bad;id" })
        XCTAssertFalse(summary.recentSessions.contains { $0.sessionId == "sess-06" })

        let newestSession = try XCTUnwrap(summary.recentSessions.first)
        XCTAssertEqual(newestSession.projectName, "repo-b")
        XCTAssertEqual(newestSession.workingDirectoryPath, "/tmp/ws/repo-b")
        XCTAssertEqual(newestSession.gitBranch, "develop")
        XCTAssertEqual(newestSession.modelName, "claude-opus-5-5")
        XCTAssertEqual(newestSession.turnCount, 1)

        let sess01 = try XCTUnwrap(summary.recentSessions.first { $0.sessionId == "sess-01" })
        XCTAssertEqual(sess01.turnCount, 2)
        XCTAssertEqual(sess01.projectName, "repo-a")

        // Ensure prompt/content strings never leak into summary or serialized summary JSON
        let serializedSummary = String(decoding: try JSONEncoder().encode(summary), as: UTF8.self)
        let debugSummary = String(describing: summary) + "\n" + summary.tooltip(for: .activityAndWorkspace, now: now)
        XCTAssertFalse(serializedSummary.contains(secretPromptAlpha))
        XCTAssertFalse(serializedSummary.contains(secretPromptBeta))
        XCTAssertFalse(debugSummary.contains(secretPromptAlpha))
        XCTAssertFalse(debugSummary.contains(secretPromptBeta))

        // Verify stats-cache.json fallback when projects/ has no transcript files
        let statsOnlyDir = try makeTempDirectory(prefix: "local-usage-stats-fallback")
        try Data(statsJSON.utf8).write(to: statsOnlyDir.appendingPathComponent("stats-cache.json"))
        let fallbackSummary = await LocalUsageService().summarizeUsage(configDir: statsOnlyDir, planTier: nil, now: now)
        XCTAssertEqual(fallbackSummary.turns7d, 19)
        XCTAssertEqual(fallbackSummary.tokens7d, 500)
        XCTAssertEqual(fallbackSummary.totalSessions, 42)
        XCTAssertEqual(fallbackSummary.topModelName, "claude-haiku-4-5-20251001")
        XCTAssertEqual(fallbackSummary.recentSessions, [])
    }

    func testTerminalLauncherWave5FlagsResumeSessionIDAutoCompactSessionNameSystemPromptAndAddDir() throws {
        let root = try makeTempDirectory(prefix: "terminal-wave5")
        let paths = ClaudeAccountPaths.resolve(customHomePath: root.path, environment: [:], homeDirectory: root)
        let shimPath = paths.shimURL.path

        let workDir = root.appendingPathComponent("Main Repo", isDirectory: true)
        let addDirOne = root.appendingPathComponent("Shared Lib", isDirectory: true)
        let addDirTwo = root.appendingPathComponent("Client's Docs", isDirectory: true)
        try FileManager.default.createDirectory(at: workDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: addDirOne, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: addDirTwo, withIntermediateDirectories: true)

        let escapedWorkDir = workDir.path.replacingOccurrences(of: "'", with: "'\\''")
        let escapedAddDirOne = addDirOne.path.replacingOccurrences(of: "'", with: "'\\''")
        let escapedAddDirTwo = addDirTwo.path.replacingOccurrences(of: "'", with: "'\\''")

        // Verify all AutoCompactMode CLI arguments
        XCTAssertEqual(AutoCompactMode.defaultMode.cliArguments, [])
        XCTAssertEqual(AutoCompactMode.auto.cliArguments, ["--autocompact", "auto"])
        XCTAssertEqual(AutoCompactMode.tokens100k.cliArguments, ["--autocompact", "100k"])
        XCTAssertEqual(AutoCompactMode.tokens200k.cliArguments, ["--autocompact", "200k"])
        XCTAssertEqual(AutoCompactMode.tokens500k.cliArguments, ["--autocompact", "500k"])
        XCTAssertEqual(AutoCompactMode.tokens1M.cliArguments, ["--autocompact", "1M"])

        let fullWave5Config = ClaudeLaunchConfiguration(
            workingDirectory: workDir,
            permissionMode: .acceptEdits,
            modelFlag: "opus",
            effortLevel: .high,
            sessionMode: .newSession,
            forkSession: true,
            remoteControlMode: .forceOff,
            resumeSessionID: "sess_abc-123",
            autoCompactMode: .tokens200k,
            sessionName: "Repo's Sprint (main)",
            appendSystemPrompt: "Always verify 'unit tests' first",
            agentName: "architect_v2",
            additionalDirectories: [addDirOne.path, addDirTwo.path],
            openInDesktop: true
        )

        let commandLine = try TerminalLauncher.buildClaudeCommandLine(
            paths: paths,
            isShimInPath: true,
            configuration: fullWave5Config
        )
        let expectedCommand = "cd '\(escapedWorkDir)' && '\(shimPath)' --permission-mode acceptEdits --model opus --effort high --autocompact 200k --resume sess_abc-123 --fork-session --name 'Repo'\\''s Sprint (main)' --agent architect_v2 --append-system-prompt 'Always verify '\\''unit tests'\\'' first' --add-dir '\(escapedAddDirOne)' --add-dir '\(escapedAddDirTwo)' --settings '{\"remoteControlAtStartup\":false}' --desktop"
        XCTAssertEqual(commandLine, expectedCommand)

        let ghosttyArgs = try TerminalLauncher.buildGhosttyArguments(
            paths: paths,
            configuration: fullWave5Config
        )
        XCTAssertEqual(
            ghosttyArgs,
            [
                "--working-directory=\(workDir.path)",
                "-e",
                shimPath,
                "--permission-mode", "acceptEdits",
                "--model", "opus",
                "--effort", "high",
                "--autocompact", "200k",
                "--resume", "sess_abc-123",
                "--fork-session",
                "--name", "Repo's Sprint (main)",
                "--agent", "architect_v2",
                "--append-system-prompt", "Always verify 'unit tests' first",
                "--add-dir", addDirOne.path,
                "--add-dir", addDirTwo.path,
                "--settings", #"{"remoteControlAtStartup":false}"#,
                "--desktop"
            ]
        )

        // Validation errors: invalid resumeSessionID -> .invalidSessionIdentifier
        for badSessionID in ["bad;id", "-leading-dash", "", "id with space", "$(whoami)"] {
            let badConfig = ClaudeLaunchConfiguration(resumeSessionID: badSessionID)
            XCTAssertThrowsError(
                try TerminalLauncher.buildClaudeCommandLine(paths: paths, isShimInPath: true, configuration: badConfig)
            ) { error in
                XCTAssertEqual(error as? TerminalLaunchError, .invalidSessionIdentifier(badSessionID))
            }
            XCTAssertThrowsError(
                try TerminalLauncher.buildGhosttyArguments(paths: paths, configuration: badConfig)
            ) { error in
                XCTAssertEqual(error as? TerminalLaunchError, .invalidSessionIdentifier(badSessionID))
            }
        }

        // Validation errors: newline or control char in sessionName or appendSystemPrompt -> .invalidArgumentValue
        for badValue in ["line1\nline2", "line1\rline2", "bell\u{07}char"] {
            let badNameConfig = ClaudeLaunchConfiguration(sessionName: badValue)
            XCTAssertThrowsError(
                try TerminalLauncher.buildClaudeCommandLine(paths: paths, isShimInPath: true, configuration: badNameConfig)
            ) { error in
                XCTAssertEqual(error as? TerminalLaunchError, .invalidArgumentValue(badValue))
            }

            let badPromptConfig = ClaudeLaunchConfiguration(appendSystemPrompt: badValue)
            XCTAssertThrowsError(
                try TerminalLauncher.buildGhosttyArguments(paths: paths, configuration: badPromptConfig)
            ) { error in
                XCTAssertEqual(error as? TerminalLaunchError, .invalidArgumentValue(badValue))
            }
        }

        // Validation errors: invalid agentName -> .invalidFlag
        for badAgent in ["-dash", "agent;rm", "agent with space", "$(id)"] {
            let badAgentConfig = ClaudeLaunchConfiguration(agentName: badAgent)
            XCTAssertThrowsError(
                try TerminalLauncher.buildClaudeCommandLine(paths: paths, isShimInPath: true, configuration: badAgentConfig)
            ) { error in
                XCTAssertEqual(error as? TerminalLaunchError, .invalidFlag(badAgent))
            }
        }

        // Validation errors: missing directory or regular file in additionalDirectories -> .workingDirectoryNotFound
        let missingAddDir = root.appendingPathComponent("missing-add-dir", isDirectory: true)
        let regularFile = root.appendingPathComponent("not-a-dir.txt", isDirectory: false)
        try Data("x".utf8).write(to: regularFile)

        for invalidAddDir in [missingAddDir.path, regularFile.path] {
            let badAddDirConfig = ClaudeLaunchConfiguration(additionalDirectories: [invalidAddDir])
            XCTAssertThrowsError(
                try TerminalLauncher.buildClaudeCommandLine(paths: paths, isShimInPath: true, configuration: badAddDirConfig)
            ) { error in
                XCTAssertEqual(error as? TerminalLaunchError, .workingDirectoryNotFound(invalidAddDir))
            }
            XCTAssertThrowsError(
                try TerminalLauncher.buildGhosttyArguments(paths: paths, configuration: badAddDirConfig)
            ) { error in
                XCTAssertEqual(error as? TerminalLaunchError, .workingDirectoryNotFound(invalidAddDir))
            }
        }
    }

    func testAppSettingsWave5AccountCustomizationOrderingSmartWorkspacesAndPortableExportImport() async throws {
        let root = try makeTempDirectory(prefix: "app-settings-wave5")
        let launchAgentsDir = root.appendingPathComponent("LaunchAgents", isDirectory: true)
        let fakeAppBundle = root.appendingPathComponent("ClaudeAccountBar.app", isDirectory: true)
        try makeExecutableFile(at: fakeAppBundle.appendingPathComponent("Contents/MacOS/ClaudeAccountBar"))

        let suiteName = "com.claudeaccountbar.tests.wave5.\(UUID().uuidString)"
        let importSuiteName = "com.claudeaccountbar.tests.wave5.import.\(UUID().uuidString)"
        addTeardownBlock {
            UserDefaults(suiteName: suiteName)?.removePersistentDomain(forName: suiteName)
            UserDefaults(suiteName: importSuiteName)?.removePersistentDomain(forName: importSuiteName)
        }

        try await MainActor.run {
            guard let defaults = UserDefaults(suiteName: suiteName),
                  let importDefaults = UserDefaults(suiteName: importSuiteName) else {
                XCTFail("Failed to create isolated UserDefaults suites")
                return
            }
            defer {
                defaults.removePersistentDomain(forName: suiteName)
                importDefaults.removePersistentDomain(forName: importSuiteName)
            }

            let loginItemService = LoginItemService(
                launchAgentsDirURL: launchAgentsDir,
                preferredAppBundleURL: fakeAppBundle
            )
            let settings = AppSettings(defaults: defaults, loginItemService: loginItemService)

            // 1. Verify Wave 5 defaults
            XCTAssertEqual(settings.usageDisplayMode, .activityAndWorkspace)
            XCTAssertEqual(settings.popoverCardDensity, .comfortable)
            XCTAssertEqual(settings.popoverDefaultTab, .accounts)
            XCTAssertTrue(settings.showMenuBarStatusDot)
            XCTAssertEqual(settings.autoCompactMode, .defaultMode)
            XCTAssertEqual(settings.sessionNamingMode, .none)
            XCTAssertEqual(settings.customSessionName, "")
            XCTAssertEqual(settings.appendSystemPrompt, "")
            XCTAssertEqual(settings.customAgentName, "")
            XCTAssertFalse(settings.openInClaudeDesktop)
            XCTAssertEqual(settings.profileSortOrder, [])
            XCTAssertEqual(settings.workspaceRules, [:])
            XCTAssertEqual(LaunchPreset.builtInPresets.count, 4)

            // 2. ProfileLaunchOverride new fields + isEmpty + displayName / shortBadgeLabel
            let emptyOverride = ProfileLaunchOverride(
                profileName: "work",
                workingDirectoryPath: "   ",
                customDisplayName: "   ",
                customIconSymbol: " ",
                defaultPresetID: ""
            )
            XCTAssertTrue(emptyOverride.isEmpty)
            XCTAssertFalse(ProfileLaunchOverride(profileName: "work", customDisplayName: "Work").isEmpty)
            XCTAssertFalse(ProfileLaunchOverride(profileName: "work", accentPreset: .emerald).isEmpty)
            XCTAssertFalse(ProfileLaunchOverride(profileName: "work", customIconSymbol: "briefcase.fill").isEmpty)
            XCTAssertFalse(ProfileLaunchOverride(profileName: "work", permissionMode: .plan).isEmpty)
            XCTAssertFalse(ProfileLaunchOverride(profileName: "work", defaultPresetID: "builtin.deep-architecture").isEmpty)

            let workProfile = AccountProfile(
                name: "work",
                configDir: root.appendingPathComponent("profiles/work", isDirectory: true),
                createdAt: nil,
                isActive: true,
                index: 1
            )
            XCTAssertEqual(settings.displayName(for: workProfile), "work")
            XCTAssertEqual(settings.shortBadgeLabel(for: workProfile), "work")

            let customOverride = ProfileLaunchOverride(
                profileName: "work",
                workingDirectoryPath: root.appendingPathComponent("repo-work", isDirectory: true).path + "/.",
                remoteControlMode: .forceOff,
                modelChoice: .opus,
                effortLevel: .high,
                customDisplayName: "  Client Work  ",
                accentPreset: .amber,
                customIconSymbol: "  briefcase.fill  ",
                permissionMode: .acceptEdits,
                defaultPresetID: " builtin.fast-autonomous "
            )
            settings.setOverride(customOverride, for: "work")

            let savedWorkOverride = try XCTUnwrap(settings.override(for: "work"))
            XCTAssertEqual(savedWorkOverride.customDisplayName, "Client Work")
            XCTAssertEqual(savedWorkOverride.accentPreset, .amber)
            XCTAssertEqual(savedWorkOverride.customIconSymbol, "briefcase.fill")
            XCTAssertEqual(savedWorkOverride.permissionMode, .acceptEdits)
            XCTAssertEqual(savedWorkOverride.defaultPresetID, "builtin.fast-autonomous")
            XCTAssertEqual(settings.displayName(for: workProfile), "Client Work")
            XCTAssertEqual(settings.shortBadgeLabel(for: workProfile), "Client Work")

            // 3. Profile reordering via moveProfileInOrder
            settings.profileSortOrder = ["stale-profile", "work"]
            let allNames = ["alpha", "personal", "work"]
            settings.moveProfileInOrder(named: "work", direction: -1, allProfileNames: allNames)
            XCTAssertEqual(settings.profileSortOrder, ["work", "alpha", "personal", "stale-profile"]) // already at index 0 -> unchanged
            settings.moveProfileInOrder(named: "personal", direction: -1, allProfileNames: allNames)
            XCTAssertEqual(settings.profileSortOrder, ["work", "personal", "alpha", "stale-profile"])
            settings.moveProfileInOrder(named: "personal", direction: 1, allProfileNames: allNames)
            XCTAssertEqual(settings.profileSortOrder, ["work", "alpha", "personal", "stale-profile"])

            // 4. WorkspaceRule persistence & normalization
            let repoMain = root.appendingPathComponent("repo-main", isDirectory: true)
            let extraLib = root.appendingPathComponent("shared-lib", isDirectory: true)
            let rule = WorkspaceRule(
                folderPath: repoMain.path,
                customLabel: "  Core Product  ",
                preferredProfileName: "work",
                preferredPresetID: "builtin.deep-architecture",
                autoContinue: true,
                additionalDirectories: [extraLib.path, extraLib.path + "/.", "   "]
            )
            XCTAssertFalse(rule.isEmptyCustomization)
            XCTAssertEqual(
                WorkspaceRule(folderPath: repoMain.path, customLabel: "Core").displayName,
                "Core"
            )
            XCTAssertEqual(
                WorkspaceRule(folderPath: repoMain.path).displayName,
                "repo-main"
            )

            settings.setWorkspaceRule(rule, for: repoMain.path + "/.")
            let storedRule = try XCTUnwrap(settings.workspaceRule(for: repoMain.path))
            XCTAssertEqual(storedRule.folderPath, repoMain.standardizedFileURL.path)
            XCTAssertEqual(storedRule.customLabel, "Core Product")
            XCTAssertEqual(storedRule.preferredProfileName, "work")
            XCTAssertEqual(storedRule.preferredPresetID, "builtin.deep-architecture")
            XCTAssertTrue(storedRule.autoContinue)
            XCTAssertEqual(storedRule.additionalDirectories, [extraLib.standardizedFileURL.path])

            // Empty rule removes entry
            settings.setWorkspaceRule(WorkspaceRule(folderPath: repoMain.path), for: repoMain.path)
            XCTAssertNil(settings.workspaceRule(for: repoMain.path))
            settings.setWorkspaceRule(rule, for: repoMain.path)

            // 5. Modify Wave 5 UI + Launch settings, verify resetLaunchControlsToDefaults()
            settings.usageDisplayMode = .dailyAndWeeklyVolume
            settings.popoverCardDensity = .compact
            settings.popoverDefaultTab = .recentSessions
            settings.showMenuBarStatusDot = false
            settings.badgeMode = .profileAndWorkspace
            settings.autoCompactMode = .tokens500k
            settings.sessionNamingMode = .custom
            settings.customSessionName = "Temp Sprint"
            settings.appendSystemPrompt = "Focus on performance"
            settings.customAgentName = "perf_agent"
            settings.openInClaudeDesktop = true
            settings.togglePinnedWorkingDirectory(repoMain.path)
            _ = settings.saveCurrentAsPreset(name: "Wave5 Preset")

            // Reload before reset to confirm Wave 5 properties persist
            let reloaded = AppSettings(defaults: defaults, loginItemService: loginItemService)
            XCTAssertEqual(reloaded.usageDisplayMode, .dailyAndWeeklyVolume)
            XCTAssertEqual(reloaded.popoverCardDensity, .compact)
            XCTAssertEqual(reloaded.popoverDefaultTab, .recentSessions)
            XCTAssertFalse(reloaded.showMenuBarStatusDot)
            XCTAssertEqual(reloaded.badgeMode, .profileAndWorkspace)
            XCTAssertEqual(reloaded.autoCompactMode, .tokens500k)
            XCTAssertEqual(reloaded.sessionNamingMode, .custom)
            XCTAssertEqual(reloaded.customSessionName, "Temp Sprint")
            XCTAssertEqual(reloaded.appendSystemPrompt, "Focus on performance")
            XCTAssertEqual(reloaded.customAgentName, "perf_agent")
            XCTAssertTrue(reloaded.openInClaudeDesktop)
            XCTAssertEqual(reloaded.profileSortOrder, ["work", "alpha", "personal", "stale-profile"])
            XCTAssertEqual(reloaded.workspaceRule(for: repoMain.path), storedRule)
            XCTAssertEqual(reloaded.override(for: "work"), savedWorkOverride)
            XCTAssertEqual(reloaded.customPresets.first?.autoCompactMode, .tokens500k)
            XCTAssertEqual(reloaded.customPresets.first?.openInDesktop, true)

            // Reset launch controls back to defaults; non-launch settings stay preserved
            reloaded.resetLaunchControlsToDefaults()
            XCTAssertEqual(reloaded.autoCompactMode, .defaultMode)
            XCTAssertEqual(reloaded.sessionNamingMode, .none)
            XCTAssertEqual(reloaded.customSessionName, "")
            XCTAssertEqual(reloaded.appendSystemPrompt, "")
            XCTAssertEqual(reloaded.customAgentName, "")
            XCTAssertFalse(reloaded.openInClaudeDesktop)
            XCTAssertEqual(reloaded.usageDisplayMode, .dailyAndWeeklyVolume)
            XCTAssertEqual(reloaded.popoverCardDensity, .compact)
            XCTAssertFalse(reloaded.showMenuBarStatusDot)
            XCTAssertEqual(reloaded.profileSortOrder, ["work", "alpha", "personal", "stale-profile"])
            XCTAssertEqual(reloaded.workspaceRule(for: repoMain.path), storedRule)

            // 6. Portable export/import round-trip excluding cached emails/identities
            reloaded.autoCompactMode = .tokens100k
            reloaded.sessionNamingMode = .repoAndBranch
            reloaded.appendSystemPrompt = "Use strict types"
            reloaded.customAgentName = "architect"
            reloaded.saveCachedIdentities([
                "work": CachedProfileIdentity(
                    loggedIn: true,
                    email: "private-work@secret-corp.com",
                    planTier: "max_20x",
                    orgName: "SecretCorpOrg",
                    authMethod: "claude.ai",
                    checkedAt: Date(timeIntervalSince1970: 1_763_200_000)
                )
            ])

            let exportedData = try reloaded.exportPortableConfigurationData()
            let exportedText = String(decoding: exportedData, as: UTF8.self)
            XCTAssertFalse(exportedText.contains("private-work@secret-corp.com"))
            XCTAssertFalse(exportedText.contains("SecretCorpOrg"))
            XCTAssertFalse(exportedText.contains("cachedProfileIdentities"))

            let importedSettings = AppSettings(defaults: importDefaults, loginItemService: loginItemService)
            try importedSettings.importPortableConfigurationData(exportedData)

            XCTAssertEqual(importedSettings.usageDisplayMode, .dailyAndWeeklyVolume)
            XCTAssertEqual(importedSettings.popoverCardDensity, .compact)
            XCTAssertEqual(importedSettings.popoverDefaultTab, .recentSessions)
            XCTAssertFalse(importedSettings.showMenuBarStatusDot)
            XCTAssertEqual(importedSettings.badgeMode, .profileAndWorkspace)
            XCTAssertEqual(importedSettings.autoCompactMode, .tokens100k)
            XCTAssertEqual(importedSettings.sessionNamingMode, .repoAndBranch)
            XCTAssertEqual(importedSettings.appendSystemPrompt, "Use strict types")
            XCTAssertEqual(importedSettings.customAgentName, "architect")
            XCTAssertEqual(importedSettings.profileSortOrder, ["work", "alpha", "personal", "stale-profile"])
            XCTAssertEqual(importedSettings.override(for: "work"), savedWorkOverride)
            XCTAssertEqual(importedSettings.workspaceRule(for: repoMain.path), storedRule)
            XCTAssertEqual(importedSettings.pinnedWorkingDirectoryPaths, [repoMain.standardizedFileURL.path])
            XCTAssertEqual(importedSettings.customPresets.count, 1)
            XCTAssertEqual(importedSettings.customPresets.first?.name, "Wave5 Preset")
            XCTAssertEqual(importedSettings.customPresets.first?.autoCompactMode, .tokens500k)
            XCTAssertEqual(importedSettings.customPresets.first?.openInDesktop, true)
            XCTAssertTrue(importedSettings.loadCachedIdentities().isEmpty)

            // Unsupported portable format version fails cleanly
            let badVersionJSON = #"{"formatVersion":99}"#
            XCTAssertThrowsError(
                try importedSettings.importPortableConfigurationData(Data(badVersionJSON.utf8))
            ) { error in
                XCTAssertEqual(error as? PortableConfigurationError, .unsupportedFormatVersion(99))
            }

            // Backward-compatible LaunchPreset JSON decode without Wave 5 fields
            let wave4PresetJSON = """
            {
              "id": "custom.legacy",
              "name": "Legacy Wave4",
              "permissionMode": "plan",
              "modelChoice": "opus",
              "effortLevel": "max",
              "sessionMode": "continue",
              "remoteControlMode": "forceOff",
              "safeMode": true
            }
            """
            let decodedPreset = try JSONDecoder().decode(LaunchPreset.self, from: Data(wave4PresetJSON.utf8))
            XCTAssertEqual(decodedPreset.autoCompactMode, .defaultMode)
            XCTAssertFalse(decodedPreset.openInDesktop)
        }
    }

    @MainActor
    func testAppViewModelSmartWorkspaceResolutionAndOrderedProfiles() async throws {
        let root = try makeTempDirectory(prefix: "app-vm-wave5")
        let launchAgentsDir = root.appendingPathComponent("LaunchAgents", isDirectory: true)
        let fakeAppBundle = root.appendingPathComponent("ClaudeAccountBar.app", isDirectory: true)
        let globalClaudeDir = root.appendingPathComponent("global-claude", isDirectory: true)
        try makeExecutableFile(at: fakeAppBundle.appendingPathComponent("Contents/MacOS/ClaudeAccountBar"))
        try FileManager.default.createDirectory(at: globalClaudeDir, withIntermediateDirectories: true)

        let suiteName = "com.claudeaccountbar.tests.vm-wave5.\(UUID().uuidString)"
        addTeardownBlock {
            UserDefaults(suiteName: suiteName)?.removePersistentDomain(forName: suiteName)
        }
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer {
            defaults.removePersistentDomain(forName: suiteName)
        }

        let paths = ClaudeAccountPaths.resolve(customHomePath: root.path, environment: [:], homeDirectory: root)
        try makeExecutableFile(at: paths.defaultManagerURL)
        try makeExecutableFile(at: paths.shimURL)
        let fakeRealClaude = root.appendingPathComponent("external/real-claude", isDirectory: false)
        try makeExecutableFile(at: fakeRealClaude)

        let alphaDir = paths.profilesDirURL.appendingPathComponent("alpha", isDirectory: true)
        let betaDir = paths.profilesDirURL.appendingPathComponent("beta", isDirectory: true)
        let gammaDir = paths.profilesDirURL.appendingPathComponent("gamma", isDirectory: true)
        for dir in [alphaDir, betaDir, gammaDir] {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }

        let stateJSON = """
        {
          "version": 1,
          "active": "beta",
          "real_claude": "\(fakeRealClaude.path)",
          "profiles": {
            "alpha": {
              "config_dir": "\(alphaDir.path)",
              "created_at": 1700000000,
              "authentication": "oauth"
            },
            "beta": {
              "config_dir": "\(betaDir.path)",
              "created_at": 1700000100,
              "authentication": "oauth"
            },
            "gamma": {
              "config_dir": "\(gammaDir.path)",
              "created_at": 1700000200,
              "authentication": "oauth"
            }
          }
        }
        """
        try FileManager.default.createDirectory(at: paths.configDir, withIntermediateDirectories: true)
        try Data(stateJSON.utf8).write(to: paths.stateFileURL)

        let workspaceGitRepo = root.appendingPathComponent("smart-repo", isDirectory: true)
        let workspaceUsageRepo = root.appendingPathComponent("usage-repo", isDirectory: true)
        let companionDir = root.appendingPathComponent("companion-docs", isDirectory: true)
        try FileManager.default.createDirectory(
            at: workspaceGitRepo.appendingPathComponent(".git", isDirectory: true),
            withIntermediateDirectories: true
        )
        try FileManager.default.createDirectory(at: workspaceUsageRepo, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: companionDir, withIntermediateDirectories: true)
        try Data("ref: refs/heads/feat/wave5-smart-rules\n".utf8)
            .write(to: workspaceGitRepo.appendingPathComponent(".git/HEAD"))

        let now = Date()
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime]
        let betaTranscriptDir = betaDir.appendingPathComponent("projects/usage-repo", isDirectory: true)
        try FileManager.default.createDirectory(at: betaTranscriptDir, withIntermediateDirectories: true)
        let betaTranscriptURL = betaTranscriptDir.appendingPathComponent("sess-beta-1.jsonl")
        let transcriptLine = #"{"timestamp":"\#(iso.string(from: now.addingTimeInterval(-120)))","sessionId":"sess-beta-1","cwd":"\#(workspaceUsageRepo.path)","gitBranch":"usage-branch","message":{"model":"claude-opus-5-5","usage":{"input_tokens":500,"output_tokens":200}}}"# + "\n"
        try Data(transcriptLine.utf8).write(to: betaTranscriptURL)
        try FileManager.default.setAttributes([.modificationDate: now], ofItemAtPath: betaTranscriptURL.path)

        let mock = MockSubprocessRunner { command in
            if command.arguments == ["list"] {
                return SubprocessResult(exitCode: 0, stdout: "  alpha\n* beta\n  gamma\n", stderr: "", timedOut: false)
            }
            if command.arguments == ["current"] {
                return SubprocessResult(exitCode: 0, stdout: "beta\n", stderr: "", timedOut: false)
            }
            if command.arguments == ["auth", "status", "--json"] {
                return SubprocessResult(
                    exitCode: 0,
                    stdout: #"{"loggedIn":true,"email":"beta.dev@acme.com","subscriptionType":"max_20x"}"#,
                    stderr: "",
                    timedOut: false
                )
            }
            return SubprocessResult(exitCode: 0, stdout: "", stderr: "", timedOut: false)
        }

        let loginItemService = LoginItemService(
            launchAgentsDirURL: launchAgentsDir,
            preferredAppBundleURL: fakeAppBundle
        )
        let settings = AppSettings(defaults: defaults, loginItemService: loginItemService)
        settings.customAccountHomePath = root.path
        settings.includeDefaultClaudeProfile = false
        settings.profileSortOrder = ["gamma", "deleted-legacy", "alpha"]

        let viewModel = AppViewModel(
            settings: settings,
            service: ClaudeAccountService(runner: mock),
            configSyncService: ConfigSyncService(globalClaudeDir: globalClaudeDir),
            terminalLauncher: TerminalLauncher(runner: mock),
            pathSetupService: PathSetupService(homeDirectory: root)
        )

        await viewModel.refresh()

        // 1. orderedProfiles honors profileSortOrder and appends unknown profiles deterministically
        XCTAssertEqual(viewModel.snapshot.profiles.map(\.name), ["alpha", "beta", "gamma"])
        XCTAssertEqual(viewModel.orderedProfiles.map(\.name), ["gamma", "alpha", "beta"])

        let alphaProfile = try XCTUnwrap(viewModel.orderedProfiles.first { $0.name == "alpha" })
        let betaProfile = try XCTUnwrap(viewModel.orderedProfiles.first { $0.name == "beta" })
        viewModel.moveProfile(alphaProfile, direction: -1)
        XCTAssertEqual(viewModel.orderedProfiles.map(\.name), ["alpha", "gamma", "beta"])
        XCTAssertEqual(settings.profileSortOrder, ["alpha", "gamma", "beta", "deleted-legacy"])

        XCTAssertEqual(viewModel.activeEmailPrefix(for: betaProfile), "beta.dev")
        XCTAssertEqual(viewModel.allRecentSessions.map(\.session.sessionId), ["sess-beta-1"])

        // 2. Configure per-profile override, WorkspaceRule, and Wave 5 Launch Studio settings
        settings.permissionMode = .bypassPermissions
        settings.autoCompactMode = .tokens200k
        settings.sessionNamingMode = .repoAndBranch
        settings.appendSystemPrompt = "Review security boundaries"
        settings.customAgentName = "swift_reviewer"
        settings.openInClaudeDesktop = false

        settings.setOverride(
            ProfileLaunchOverride(
                profileName: "beta",
                customDisplayName: "Beta Work",
                permissionMode: .plan
            ),
            for: "beta"
        )
        XCTAssertEqual(viewModel.displayTitle(for: betaProfile), "Beta Work")

        settings.setWorkspaceRule(
            WorkspaceRule(
                folderPath: workspaceGitRepo.path,
                customLabel: "Smart Repo",
                preferredProfileName: "beta",
                autoContinue: true,
                additionalDirectories: [companionDir.path]
            ),
            for: workspaceGitRepo.path
        )

        let gitRepoConfig = try viewModel.resolvedLaunchConfiguration(
            for: betaProfile,
            workingDirectoryOverride: workspaceGitRepo
        )
        XCTAssertEqual(gitRepoConfig.workingDirectory?.standardizedFileURL, workspaceGitRepo.standardizedFileURL)
        XCTAssertEqual(gitRepoConfig.permissionMode, .plan)
        XCTAssertFalse(gitRepoConfig.dangerouslySkipPermissions)
        XCTAssertEqual(gitRepoConfig.additionalDirectories, [companionDir.standardizedFileURL.path])
        XCTAssertEqual(gitRepoConfig.sessionMode, .continueLast)
        XCTAssertTrue(gitRepoConfig.continueLastSession)
        XCTAssertEqual(gitRepoConfig.autoCompactMode, .tokens200k)
        XCTAssertEqual(gitRepoConfig.sessionName, "smart-repo (feat/wave5-smart-rules)")
        XCTAssertEqual(gitRepoConfig.appendSystemPrompt, "Review security boundaries")
        XCTAssertEqual(gitRepoConfig.agentName, "swift_reviewer")
        XCTAssertNil(gitRepoConfig.resumeSessionID)
        XCTAssertFalse(gitRepoConfig.openInDesktop)

        // 3. Fallback git branch lookup from LocalUsageService recentSessions when .git/HEAD is absent
        let usageRepoConfig = try viewModel.resolvedLaunchConfiguration(
            for: betaProfile,
            workingDirectoryOverride: workspaceUsageRepo
        )
        XCTAssertEqual(usageRepoConfig.sessionName, "usage-repo (usage-branch)")
        XCTAssertEqual(usageRepoConfig.additionalDirectories, [])
        XCTAssertEqual(usageRepoConfig.sessionMode, .newSession)

        // 4. Custom session naming mode + resumeSessionIDOverride + openInDesktopOverride
        settings.sessionNamingMode = .custom
        settings.customSessionName = "Wave5 Custom Run"
        let resumeConfig = try viewModel.resolvedLaunchConfiguration(
            for: betaProfile,
            workingDirectoryOverride: workspaceGitRepo,
            resumeSessionIDOverride: "sess-beta-1",
            openInDesktopOverride: true
        )
        XCTAssertEqual(resumeConfig.sessionName, "Wave5 Custom Run")
        XCTAssertEqual(resumeConfig.resumeSessionID, "sess-beta-1")
        XCTAssertEqual(resumeConfig.sessionMode, .resumePicker)
        XCTAssertTrue(resumeConfig.openInDesktop)
        XCTAssertEqual(resumeConfig.additionalDirectories, [companionDir.standardizedFileURL.path])

        // 5. Profile defaultPresetID merges model & effort while profile permissionMode override takes precedence
        settings.setOverride(
            ProfileLaunchOverride(
                profileName: "alpha",
                permissionMode: .acceptEdits,
                defaultPresetID: "builtin.deep-architecture"
            ),
            for: "alpha"
        )
        let alphaPresetConfig = try viewModel.resolvedLaunchConfiguration(for: alphaProfile)
        XCTAssertEqual(alphaPresetConfig.permissionMode, .acceptEdits)
        XCTAssertEqual(alphaPresetConfig.modelFlag, "opus")
        XCTAssertEqual(alphaPresetConfig.effortLevel, .max)
        XCTAssertEqual(alphaPresetConfig.remoteControlMode, .forceOff)

        XCTAssertNil(viewModel.launchConfigurationError)
        XCTAssertTrue(viewModel.launchCommandPreview.contains("--autocompact 200k"))
        XCTAssertTrue(viewModel.launchCommandPreview.contains("--agent swift_reviewer"))
    }

    // MARK: - Hotfix v1.4.1 Menu Action Lifecycle

    @MainActor
    func testClassicAndRightClickMenuActionsSurviveMenuDidCloseAndOpenSettings() async throws {
        _ = NSApplication.shared

        let root = try makeTempDirectory(prefix: "statusbar-menu-actions")
        let launchAgentsDir = root.appendingPathComponent("LaunchAgents", isDirectory: true)
        let fakeAppBundle = root.appendingPathComponent("ClaudeAccountBar.app", isDirectory: true)
        try makeExecutableFile(at: fakeAppBundle.appendingPathComponent("Contents/MacOS/ClaudeAccountBar"))

        let suiteName = "com.claudeaccountbar.tests.statusbar-v141.\(UUID().uuidString)"
        addTeardownBlock {
            UserDefaults(suiteName: suiteName)?.removePersistentDomain(forName: suiteName)
        }
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer {
            defaults.removePersistentDomain(forName: suiteName)
        }

        let loginItemService = LoginItemService(
            launchAgentsDirURL: launchAgentsDir,
            preferredAppBundleURL: fakeAppBundle
        )
        let settings = AppSettings(defaults: defaults, loginItemService: loginItemService)
        settings.customAccountHomePath = root.path
        settings.includeDefaultClaudeProfile = false
        settings.menuBarStyleMode = .menu

        let viewModel = AppViewModel(settings: settings)
        let controller = StatusBarController(viewModel: viewModel, settings: settings)
        defer { controller.invalidate() }

        var didOpenSettings = false
        var openedSection: SettingsSidebarSection?
        viewModel.onRequestOpenSettingsSection = { section in
            didOpenSettings = true
            openedSection = section
        }
        viewModel.onRequestOpenSettings = {
            didOpenSettings = true
            openedSection = nil
        }

        let classicMenu = controller.buildClassicMenuForTesting()
        let classicPrefsItem = try XCTUnwrap(
            classicMenu.items.first(where: { $0.title == "Preferences…" })
        )
        let switchToPopoverItem = try XCTUnwrap(
            classicMenu.items.first(where: { $0.title == "Switch to Popover Window" })
        )
        let launchPresetsItem = try XCTUnwrap(
            classicMenu.items.first(where: { $0.title == "Launch Presets" })
        )
        let launchPresetsSubmenu = try XCTUnwrap(launchPresetsItem.submenu)
        let openLaunchStudioItem = try XCTUnwrap(
            launchPresetsSubmenu.items.first(where: { $0.title == "Open Launch Studio…" })
        )

        // AppKit invokes menuDidClose(_:) before dispatching the clicked item's target-action.
        controller.menuDidClose(classicMenu)

        XCTAssertNotNil(classicPrefsItem.target)
        XCTAssertNotNil(classicPrefsItem.action)
        XCTAssertNotNil(classicPrefsItem.representedObject)

        let classicPrefsAction = try XCTUnwrap(classicPrefsItem.action)
        XCTAssertTrue(NSApp.sendAction(classicPrefsAction, to: classicPrefsItem.target, from: classicPrefsItem))
        XCTAssertTrue(didOpenSettings)
        XCTAssertNil(openedSection)

        didOpenSettings = false
        openedSection = nil
        controller.menuDidClose(classicMenu)

        XCTAssertNotNil(openLaunchStudioItem.target)
        XCTAssertNotNil(openLaunchStudioItem.action)
        XCTAssertNotNil(openLaunchStudioItem.representedObject)
        let launchStudioAction = try XCTUnwrap(openLaunchStudioItem.action)
        XCTAssertTrue(
            NSApp.sendAction(launchStudioAction, to: openLaunchStudioItem.target, from: openLaunchStudioItem)
        )
        XCTAssertTrue(didOpenSettings)
        XCTAssertEqual(openedSection, .launchStudio)
        XCTAssertEqual(viewModel.selectedSettingsSection, .launchStudio)

        let switchToPopoverAction = try XCTUnwrap(switchToPopoverItem.action)
        XCTAssertTrue(
            NSApp.sendAction(switchToPopoverAction, to: switchToPopoverItem.target, from: switchToPopoverItem)
        )
        XCTAssertEqual(settings.menuBarStyleMode, .window)

        let rightClickMenu = controller.buildRightClickMenuForTesting()
        let rightClickPrefsItem = try XCTUnwrap(
            rightClickMenu.items.first(where: { $0.title == "Preferences…" })
        )
        let switchToClassicItem = try XCTUnwrap(
            rightClickMenu.items.first(where: { $0.title == "Switch to Classic Menu" })
        )

        didOpenSettings = false
        openedSection = nil
        controller.menuDidClose(rightClickMenu)

        XCTAssertNotNil(rightClickPrefsItem.target)
        XCTAssertNotNil(rightClickPrefsItem.action)
        XCTAssertNotNil(rightClickPrefsItem.representedObject)
        let rightClickPrefsAction = try XCTUnwrap(rightClickPrefsItem.action)
        XCTAssertTrue(
            NSApp.sendAction(rightClickPrefsAction, to: rightClickPrefsItem.target, from: rightClickPrefsItem)
        )
        XCTAssertTrue(didOpenSettings)
        XCTAssertNil(openedSection)

        let switchToClassicAction = try XCTUnwrap(switchToClassicItem.action)
        XCTAssertTrue(
            NSApp.sendAction(switchToClassicAction, to: switchToClassicItem.target, from: switchToClassicItem)
        )
        XCTAssertEqual(settings.menuBarStyleMode, .menu)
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
