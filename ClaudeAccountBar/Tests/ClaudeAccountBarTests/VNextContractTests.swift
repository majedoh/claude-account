import Foundation
import os
import XCTest
@testable import ClaudeAccountBar

final class VNextContractTests: XCTestCase {

    // MARK: - Helpers

    private func makeTempDirectory(prefix: String = "ClaudeAccountBarVNext") throws -> URL {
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
        try Data(content.utf8).write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
    }

    // MARK: - 1. vNext state.json Forward & Backward Decoding

    func testParseVNextStateJSONDecodesAllAdditiveFieldsAndUnknownKeys() throws {
        let json = """
        {
          "version": 1,
          "active": "work",
          "real_claude": "/opt/homebrew/bin/claude",
          "timezone": "UTC",
          "future_root_flag": true,
          "profiles": {
            "work": {
              "config_dir": "/tmp/profiles/work",
              "created_at": 1700000000,
              "authentication": "oauth",
              "label": "Primary Work",
              "priority": 0,
              "enabled": true,
              "schedule": {
                "weekly_reset": {
                  "weekday": "sunday",
                  "hour": 13,
                  "minute": 0,
                  "tz": "UTC"
                },
                "has_5h_window": false
              },
              "cooldown": {
                "until": 1700100000,
                "kind": "weekly",
                "reason": "weekly limit reached",
                "set_at": 1700050000
              },
              "last_used_at": 1700049000,
              "future_profile_field": "ignored-safely"
            },
            "backup": {
              "config_dir": "/tmp/profiles/backup",
              "created_at": 1700000100,
              "priority": 2,
              "enabled": false
            }
          },
          "handoffs": {
            "default": {
              "cwd": "/tmp/workspace",
              "state_file": "/tmp/workspace/STATE.md",
              "resume_prompt": "/tmp/workspace/RESUME.md",
              "launch_args": ["--model", "opus"]
            }
          }
        }
        """

        let state = try ClaudeAccountService.parseStateData(Data(json.utf8))
        XCTAssertEqual(state.version, 1)
        XCTAssertEqual(state.active, "work")
        XCTAssertEqual(state.timezone, "UTC")
        XCTAssertEqual(state.handoffs.count, 1)
        XCTAssertEqual(state.handoffs["default"]?.cwd, "/tmp/workspace")
        XCTAssertEqual(state.handoffs["default"]?.stateFile, "/tmp/workspace/STATE.md")
        XCTAssertEqual(state.handoffs["default"]?.resumePrompt, "/tmp/workspace/RESUME.md")
        XCTAssertEqual(state.handoffs["default"]?.launchArgs, ["--model", "opus"])

        let backup = try XCTUnwrap(state.profiles.first(where: { $0.name == "backup" }))
        XCTAssertEqual(backup.priority, 2)
        XCTAssertFalse(backup.enabled)
        XCTAssertNil(backup.cooldown)
        XCTAssertNil(backup.schedule)

        let work = try XCTUnwrap(state.profiles.first(where: { $0.name == "work" }))
        XCTAssertEqual(work.label, "Primary Work")
        XCTAssertEqual(work.displayTitle, "Primary Work")
        XCTAssertEqual(work.priority, 0)
        XCTAssertTrue(work.enabled)
        XCTAssertEqual(work.schedule?.weeklyReset?.weekday, "sunday")
        XCTAssertEqual(work.schedule?.weeklyReset?.hour, 13)
        XCTAssertEqual(work.schedule?.weeklyReset?.minute, 0)
        XCTAssertEqual(work.schedule?.weeklyReset?.tz, "UTC")
        XCTAssertEqual(work.schedule?.has5hWindow, false)
        XCTAssertEqual(work.cooldown?.until, 1_700_100_000)
        XCTAssertEqual(work.cooldown?.kind, "weekly")
        XCTAssertEqual(work.cooldown?.reason, "weekly limit reached")
        XCTAssertEqual(work.cooldown?.setAt, 1_700_050_000)
        XCTAssertEqual(work.lastUsedAt, Date(timeIntervalSince1970: 1_700_049_000))
        XCTAssertEqual(work.effectiveCooldownUntil, Date(timeIntervalSince1970: 1_700_100_000))
        XCTAssertEqual(work.cooldownReason, "weekly limit reached")
    }

    func testParseVNextStateMalformedOptionalCooldownFailsSafe() throws {
        let json = """
        {
          "version": 1,
          "active": "work",
          "profiles": {
            "work": {
              "config_dir": "/tmp/profiles/work",
              "cooldown": { "until": "not-a-number" }
            }
          }
        }
        """

        let state = try ClaudeAccountService.parseStateData(Data(json.utf8))
        let work = try XCTUnwrap(state.profiles.first)
        XCTAssertEqual(work.name, "work")
        XCTAssertNil(work.cooldown)
        XCTAssertTrue(work.enabled)
        XCTAssertEqual(work.priority, 0)
    }

    // MARK: - 2. Hardened parseListOutput

    func testParseListOutputHandlesAnnotatedColumnsAndRejectsInvalidTokens() {
        let annotated = """
        * work       [COOLDOWN 1h 12m]
          personal   (ready)
          team_1     weekly reset Sun 13:00 UTC
          bad!name   should-be-ignored
        No profiles configured.
        """

        let parsed = ClaudeAccountService.parseListOutput(annotated)
        XCTAssertEqual(parsed.profiles, ["work", "personal", "team_1"])
        XCTAssertEqual(parsed.active, "work")
    }

    // MARK: - 3. ProfileAvailabilityState & Auto-Expiry

    func testAvailabilityStateMachineAndAutoExpiry() {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let future = now.addingTimeInterval(4320) // 1h 12m
        let past = now.addingTimeInterval(-10)

        let activeHealthy = ProfileAvailabilityState.resolve(
            isActive: true,
            enabled: true,
            verification: .verified(loggedIn: true, email: "a@example.com", planTier: "pro", orgName: nil, authMethod: "oauth", checkedAt: now),
            effectiveCooldownUntil: nil,
            now: now
        )
        XCTAssertEqual(activeHealthy, .active)

        let activeCooldown = ProfileAvailabilityState.resolve(
            isActive: true,
            enabled: true,
            verification: .unverified,
            effectiveCooldownUntil: future,
            cooldownReason: "5h limit",
            now: now
        )
        XCTAssertEqual(activeCooldown, .activeCooldown(until: future, reason: "5h limit"))
        XCTAssertEqual(activeCooldown.formattedCooldownRemaining(now: now), "1h 12m")

        // Auto-expires once now >= until
        let activeAfterExpiry = ProfileAvailabilityState.resolve(
            isActive: true,
            enabled: true,
            verification: .unverified,
            effectiveCooldownUntil: past,
            cooldownReason: "5h limit",
            now: now
        )
        XCTAssertEqual(activeAfterExpiry, .active)

        let inactiveCooldown = ProfileAvailabilityState.resolve(
            isActive: false,
            enabled: true,
            verification: .unverified,
            effectiveCooldownUntil: future,
            cooldownReason: "Weekly limit",
            now: now
        )
        XCTAssertEqual(inactiveCooldown, .cooldown(until: future, reason: "Weekly limit"))
        XCTAssertFalse(inactiveCooldown.isSelectableForAutoSwitch)

        let inactiveExpired = ProfileAvailabilityState.resolve(
            isActive: false,
            enabled: true,
            verification: .unverified,
            effectiveCooldownUntil: past,
            cooldownReason: "Weekly limit",
            now: now
        )
        XCTAssertEqual(inactiveExpired, .available)
        XCTAssertTrue(inactiveExpired.isSelectableForAutoSwitch)

        let disabled = ProfileAvailabilityState.resolve(
            isActive: false,
            enabled: false,
            verification: .unverified,
            effectiveCooldownUntil: nil,
            now: now
        )
        XCTAssertEqual(disabled, .disabled)

        let loggedOut = ProfileAvailabilityState.resolve(
            isActive: false,
            enabled: true,
            verification: .verified(loggedIn: false, email: nil, planTier: nil, orgName: nil, authMethod: nil, checkedAt: now),
            effectiveCooldownUntil: nil,
            now: now
        )
        XCTAssertEqual(loggedOut, .loggedOut)

        let authError = ProfileAvailabilityState.resolve(
            isActive: false,
            enabled: true,
            verification: .failed(message: "timeout", checkedAt: now),
            effectiveCooldownUntil: nil,
            now: now
        )
        XCTAssertEqual(authError, .authError)
    }

    // MARK: - 4. Reordered orderedProfiles Hotkey Remapping & bestAvailableProfile

    @MainActor
    func testOrderedProfilesReindexesSlotsAndHotKeysMatchVisualOrder() async throws {
        let root = try makeTempDirectory(prefix: "vm-order-hotkey")
        let fakeManager = root.appendingPathComponent("libexec/claude-account")
        try makeExecutableFile(at: fakeManager)
        let paths = ClaudeAccountPaths.resolve(customHomePath: root.path, environment: [:], homeDirectory: root)
        try FileManager.default.createDirectory(at: paths.configDir, withIntermediateDirectories: true)

        let now = Date()
        let futureEpoch = UInt64(now.addingTimeInterval(3600).timeIntervalSince1970)
        let stateJSON = """
        {
          "version": 1,
          "active": "alpha",
          "profiles": {
            "alpha": {
              "config_dir": "\(root.appendingPathComponent("profiles/alpha").path)",
              "priority": 1,
              "cooldown": { "until": \(futureEpoch), "kind": "manual", "reason": "Manual cooldown" }
            },
            "beta": {
              "config_dir": "\(root.appendingPathComponent("profiles/beta").path)",
              "priority": 5,
              "enabled": true
            },
            "gamma": {
              "config_dir": "\(root.appendingPathComponent("profiles/gamma").path)",
              "priority": 0,
              "enabled": true
            },
            "delta": {
              "config_dir": "\(root.appendingPathComponent("profiles/delta").path)",
              "priority": 0,
              "enabled": false
            }
          }
        }
        """
        try Data(stateJSON.utf8).write(to: paths.stateFileURL)

        let recordedCommands = RecordedCommandsBox()
        let mock = VNextMockSubprocessRunner { command in
            recordedCommands.append(command.arguments)
            if command.arguments == ["list"] {
                return SubprocessResult(exitCode: 0, stdout: "* alpha\n  beta\n  delta\n  gamma\n", stderr: "")
            }
            if command.arguments == ["current"] {
                return SubprocessResult(exitCode: 0, stdout: "alpha\n", stderr: "")
            }
            if command.arguments == ["auth", "status", "--json"] {
                return SubprocessResult(
                    exitCode: 0,
                    stdout: "{\"loggedIn\":true,\"email\":\"user@example.com\",\"planTier\":\"pro\"}",
                    stderr: ""
                )
            }
            return SubprocessResult(exitCode: 0, stdout: "", stderr: "")
        }

        let suiteName = "com.claudeaccountbar.tests.vnext.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        addTeardownBlock {
            UserDefaults(suiteName: suiteName)?.removePersistentDomain(forName: suiteName)
        }
        let settings = AppSettings(defaults: defaults)
        settings.customAccountHomePath = root.path
        settings.customManagerPath = fakeManager.path
        settings.includeDefaultClaudeProfile = false
        settings.profileSortOrder = ["gamma", "beta", "alpha", "delta"]

        let service = ClaudeAccountService(runner: mock)
        let viewModel = AppViewModel(
            settings: settings,
            service: service,
            pathSetupService: PathSetupService(homeDirectory: root)
        )
        await viewModel.refresh()

        let ordered = viewModel.orderedProfiles
        XCTAssertEqual(ordered.map(\.name), ["gamma", "beta", "alpha", "delta"])
        XCTAssertEqual(ordered.map(\.index), [1, 2, 3, 4])

        // bestAvailableProfile skips alpha (activeCooldown) and delta (disabled), prefers gamma (priority 0 < beta priority 5)
        let best = viewModel.bestAvailableProfile(excluding: ["alpha"], now: now)
        XCTAssertEqual(best?.name, "gamma")

        // Global hotkey slot 1 must switch to visual #1 ("gamma"), not alphabetical #1 ("alpha")
        viewModel.handleHotKey(.switchToIndex(1))
        try await Task.sleep(for: .milliseconds(150))
        XCTAssertTrue(
            recordedCommands.snapshot().contains(["use", "gamma"]),
            "Expected hotkey 1 to invoke `use gamma`, got: \(recordedCommands.snapshot())"
        )
    }

    // MARK: - 5. PathSetupService Fish Support & Idempotency

    func testPathSetupServiceConfiguresFishConfigIdempotentlyAndUpgradesLegacy() throws {
        let home = try makeTempDirectory(prefix: "fish-path")
        let shimDir = home.appendingPathComponent("Library/Application Support/claude-account/bin", isDirectory: true)
        let bypassURL = home.appendingPathComponent("Library/Application Support/claude-account/.use-default-claude")
        let service = PathSetupService(homeDirectory: home)
        let fishEnv = ["SHELL": "/opt/homebrew/bin/fish"]

        let targetURL = service.targetStartupFileURL(environment: fishEnv)
        XCTAssertTrue(targetURL.path.hasSuffix(".config/fish/config.fish"))

        let first = try service.configureShellPath(shimDirURL: shimDir, bypassMarkerURL: bypassURL, environment: fishEnv)
        XCTAssertFalse(first.alreadyConfigured)
        XCTAssertTrue(first.exportLine.contains("fish_add_path --prepend"))
        XCTAssertTrue(first.exportLine.contains("not test -f"))

        let second = try service.configureShellPath(shimDirURL: shimDir, bypassMarkerURL: bypassURL, environment: fishEnv)
        XCTAssertTrue(second.alreadyConfigured)

        // Verify ClaudeAccountService health check recognizes fish_add_path config
        let paths = ClaudeAccountPaths.resolve(customHomePath: home.appendingPathComponent("Library/Application Support/claude-account").path, environment: [:], homeDirectory: home)
        let health = ClaudeAccountService(runner: VNextMockSubprocessRunner()).checkHealth(
            paths: paths,
            environment: ["PATH": "/usr/bin:/bin"],
            homeDirectory: home
        )
        XCTAssertTrue(health.isShimAheadInPath)

        // Verify legacy fish_add_path block upgrades cleanly
        let legacyFish = "# Added by ClaudeAccountBar\nfish_add_path \"\(shimDir.path)\"\n"
        try Data(legacyFish.utf8).write(to: targetURL)
        let upgraded = try service.configureShellPath(shimDirURL: shimDir, bypassMarkerURL: bypassURL, environment: fishEnv)
        XCTAssertFalse(upgraded.alreadyConfigured)
        let upgradedContent = try String(contentsOf: targetURL, encoding: .utf8)
        XCTAssertTrue(upgradedContent.contains("not test -f"))
        XCTAssertTrue(upgradedContent.contains("fish_add_path --prepend"))
    }

    // MARK: - 6. CLI Cooldown, Failover & status --json Wrappers

    func testCLICooldownFailoverAndStatusJSONWrappers() async throws {
        let root = try makeTempDirectory(prefix: "cli-vnext-wrappers")
        let fakeManager = root.appendingPathComponent("libexec/claude-account")
        try makeExecutableFile(at: fakeManager)
        let paths = ClaudeAccountPaths.resolve(customHomePath: root.path, environment: [:], homeDirectory: root)
        try FileManager.default.createDirectory(at: paths.configDir, withIntermediateDirectories: true)

        let recorded = RecordedCommandsBox()
        let statusJSON = """
        {
          "schema_version": 1,
          "ok": true,
          "command": "status",
          "data": {
            "active": "work",
            "recommended": "personal",
            "next_available_at": 1700200000,
            "profiles": [
              {
                "name": "work",
                "active": true,
                "enabled": true,
                "readiness": "cooled_down",
                "priority": 0,
                "config_dir": "\(root.appendingPathComponent("profiles/work").path)",
                "effective_cooldown": {
                  "until_epoch": 1700200000,
                  "reason": "weekly limit",
                  "source": "jsonl"
                }
              },
              {
                "name": "personal",
                "active": false,
                "enabled": true,
                "readiness": "ready",
                "priority": 1,
                "config_dir": "\(root.appendingPathComponent("profiles/personal").path)"
              }
            ]
          }
        }
        """

        let failoverJSON = """
        {
          "schema_version": 1,
          "ok": true,
          "command": "failover",
          "data": {
            "from": "work",
            "to": "personal",
            "cooldown_until": 1700200000,
            "next_available_at": 1700200000
          }
        }
        """

        let mock = VNextMockSubprocessRunner { command in
            recorded.append(command.arguments)
            if command.arguments == ["status", "--json"] {
                return SubprocessResult(exitCode: 0, stdout: statusJSON, stderr: "")
            }
            if command.arguments.first == "failover" {
                return SubprocessResult(exitCode: 0, stdout: failoverJSON, stderr: "")
            }
            return SubprocessResult(exitCode: 0, stdout: "{\"schema_version\":1,\"ok\":true}", stderr: "")
        }

        let service = ClaudeAccountService(runner: mock)

        // Single-call status --json loadSnapshot
        let snapshot = await service.loadSnapshot(
            paths: paths,
            customManagerPath: fakeManager.path,
            preserveAuthEnvironment: false
        )
        XCTAssertEqual(snapshot.activeProfileName, "work")
        XCTAssertEqual(snapshot.profiles.map(\.name), ["personal", "work"])
        let workProfile = try XCTUnwrap(snapshot.profiles.first(where: { $0.name == "work" }))
        XCTAssertEqual(workProfile.inferredCooldownUntil, Date(timeIntervalSince1970: 1_700_200_000))
        XCTAssertEqual(workProfile.inferredCooldownReason, "weekly limit")
        XCTAssertFalse(recorded.snapshot().contains(["list"]), "status --json should avoid fallback list/current spawns")

        // setCooldown
        try await service.setCooldown(
            profile: "work",
            duration: "2h",
            kind: "manual",
            reason: "rate limit",
            paths: paths,
            customManagerPath: fakeManager.path
        )
        XCTAssertTrue(
            recorded.snapshot().contains(["cooldown", "set", "work", "--for", "2h", "--kind", "manual", "--reason", "rate limit", "--json"])
        )

        // clearCooldown
        try await service.clearCooldown(
            profile: "work",
            paths: paths,
            customManagerPath: fakeManager.path
        )
        XCTAssertTrue(recorded.snapshot().contains(["cooldown", "clear", "work", "--json"]))

        // failover
        let failoverResult = try await service.failover(
            from: "work",
            to: "personal",
            duration: "5h",
            kind: "manual",
            reason: "5h window",
            paths: paths,
            customManagerPath: fakeManager.path
        )
        XCTAssertEqual(failoverResult?.from, "work")
        XCTAssertEqual(failoverResult?.to, "personal")
        XCTAssertEqual(failoverResult?.cooldownUntil, Date(timeIntervalSince1970: 1_700_200_000))
    }

    // MARK: - 7. LocalUsageService Passive Synthetic rate_limit JSONL Parsing

    func testLocalUsageServiceParsesSyntheticRateLimitWeeklyAnd5hRecords() async throws {
        let root = try makeTempDirectory(prefix: "jsonl-ratelimit")
        let projectDir = root.appendingPathComponent("projects/sample-repo", isDirectory: true)
        try FileManager.default.createDirectory(at: projectDir, withIntermediateDirectories: true)

        // Anchor: 2026-10-10T10:00:00Z
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime]
        let anchorNow = try XCTUnwrap(iso.date(from: "2026-10-10T10:00:00Z"))

        let jsonl = """
        {"type":"assistant","timestamp":"2026-10-10T09:50:00Z","sessionId":"sess-1","cwd":"/tmp/sample-repo","gitBranch":"main","message":{"model":"claude-sonnet-4-5","usage":{"input_tokens":100,"output_tokens":50}}}
        {"type":"assistant","error":"rate_limit","isApiErrorMessage":true,"timestamp":"2026-10-10T09:55:00Z","sessionId":"sess-1","message":{"model":"<synthetic>","content":[{"type":"text","text":"You've hit your 5-hour limit · resets 2:30pm (UTC)"}]}}
        {"type":"assistant","error":"rate_limit","isApiErrorMessage":true,"timestamp":"2026-10-10T09:58:00Z","sessionId":"sess-1","message":{"model":"<synthetic>","content":[{"type":"text","text":"You've hit your weekly limit · resets Oct 12 at 5pm (UTC)"}]}}
        """
        let transcriptURL = projectDir.appendingPathComponent("session.jsonl")
        try Data(jsonl.utf8).write(to: transcriptURL)

        let usageService = LocalUsageService()
        let summary = await usageService.summarizeUsage(configDir: root, now: anchorNow)

        let expectedWeekly = try XCTUnwrap(iso.date(from: "2026-10-12T17:00:00Z"))
        XCTAssertEqual(summary.inferredCooldownUntil, expectedWeekly)
        XCTAssertEqual(summary.inferredCooldownReason, "Weekly limit")
        XCTAssertEqual(summary.turns5h, 1)

        // Direct 5-hour limit parser test
        let parsed5h = LocalUsageService.parseSyntheticRateLimitReset(
            text: "You've hit your 5-hour limit · resets 2:30pm (UTC)",
            recordedAt: anchorNow
        )
        let expected5h = try XCTUnwrap(iso.date(from: "2026-10-10T14:30:00Z"))
        XCTAssertEqual(parsed5h?.resetAt, expected5h)
        XCTAssertEqual(parsed5h?.reason, "5h limit")

        // After weekly reset passes, inferredCooldownUntil auto-clears to nil
        let afterReset = try XCTUnwrap(iso.date(from: "2026-10-12T17:01:00Z"))
        let postResetSummary = await usageService.summarizeUsage(configDir: root, now: afterReset)
        XCTAssertNil(postResetSummary.inferredCooldownUntil)
    }
}

private final class RecordedCommandsBox: @unchecked Sendable {
    private let lock = OSAllocatedUnfairLock(initialState: [[String]]())

    func append(_ arguments: [String]) {
        lock.withLock { $0.append(arguments) }
    }

    func snapshot() -> [[String]] {
        lock.withLock { $0 }
    }
}

private final class VNextMockSubprocessRunner: SubprocessRunning, @unchecked Sendable {
    private let handler: @Sendable (SubprocessCommand) async throws -> SubprocessResult

    init(
        handler: @escaping @Sendable (SubprocessCommand) async throws -> SubprocessResult = { _ in
            SubprocessResult(exitCode: 0, stdout: "", stderr: "")
        }
    ) {
        self.handler = handler
    }

    func run(_ command: SubprocessCommand) async throws -> SubprocessResult {
        try await handler(command)
    }
}
