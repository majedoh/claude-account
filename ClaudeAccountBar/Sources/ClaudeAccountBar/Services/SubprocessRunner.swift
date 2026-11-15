import Darwin
import Foundation
import os

public enum SubprocessError: Error, LocalizedError, Sendable, Equatable {
    case executableNotFound(String)
    case executableNotPermitted(String)
    case launchFailed(String)
    case timedOut(Duration)
    case commandFailed(exitCode: Int32, stderr: String)

    public var errorDescription: String? {
        switch self {
        case .executableNotFound(let path):
            return "Executable not found at \(path)."
        case .executableNotPermitted(let path):
            return "File at \(path) is not executable."
        case .launchFailed(let message):
            return "Failed to launch subprocess: \(message)"
        case .timedOut(let duration):
            return "Subprocess timed out after \(duration)."
        case .commandFailed(let exitCode, let stderr):
            let trimmed = stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty {
                return "Subprocess failed with exit code \(exitCode)."
            }
            return "Subprocess failed with exit code \(exitCode): \(trimmed)"
        }
    }
}

public struct SubprocessCommand: Sendable, Equatable {
    public let executableURL: URL
    public let arguments: [String]
    public let environmentOverrides: [String: String]
    public let removedEnvironmentKeys: Set<String>
    public let preserveAuthEnvironment: Bool
    public let currentDirectoryURL: URL?
    public let timeout: Duration

    public init(
        executableURL: URL,
        arguments: [String] = [],
        environmentOverrides: [String: String] = [:],
        removedEnvironmentKeys: Set<String> = [],
        preserveAuthEnvironment: Bool = false,
        currentDirectoryURL: URL? = nil,
        timeout: Duration = .seconds(5)
    ) {
        self.executableURL = executableURL
        self.arguments = arguments
        self.environmentOverrides = environmentOverrides
        self.removedEnvironmentKeys = removedEnvironmentKeys
        self.preserveAuthEnvironment = preserveAuthEnvironment
        self.currentDirectoryURL = currentDirectoryURL
        self.timeout = timeout
    }
}

public struct SubprocessResult: Sendable, Equatable {
    public let exitCode: Int32
    public let stdout: String
    public let stderr: String
    public let timedOut: Bool

    public var succeeded: Bool {
        exitCode == 0 && !timedOut
    }

    public init(
        exitCode: Int32,
        stdout: String,
        stderr: String,
        timedOut: Bool = false
    ) {
        self.exitCode = exitCode
        self.stdout = stdout
        self.stderr = stderr
        self.timedOut = timedOut
    }
}

public protocol SubprocessRunning: Sendable {
    func run(_ command: SubprocessCommand) async throws -> SubprocessResult
}

public struct SubprocessRunner: SubprocessRunning, Sendable {
    public static let strippedAuthEnvKeys: [String] = [
        "ANTHROPIC_API_KEY",
        "ANTHROPIC_AUTH_TOKEN",
        "CLAUDE_CODE_OAUTH_TOKEN"
    ]

    public init() {}

    public static func buildEnvironment(
        base: [String: String] = ProcessInfo.processInfo.environment,
        overrides: [String: String] = [:],
        removedKeys: Set<String> = [],
        preserveAuthEnvironment: Bool = false
    ) -> [String: String] {
        var environment = base
        for (key, value) in overrides {
            environment[key] = value
        }
        for key in removedKeys {
            environment.removeValue(forKey: key)
        }
        if preserveAuthEnvironment {
            environment["CLAUDE_ACCOUNT_PRESERVE_AUTH_ENV"] = "1"
        } else {
            for key in strippedAuthEnvKeys {
                environment.removeValue(forKey: key)
            }
            environment.removeValue(forKey: "CLAUDE_ACCOUNT_PRESERVE_AUTH_ENV")
        }
        return environment
    }

    public func run(_ command: SubprocessCommand) async throws -> SubprocessResult {
        try Task.checkCancellation()

        let path = command.executableURL.path
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory),
              !isDirectory.boolValue else {
            throw SubprocessError.executableNotFound(path)
        }
        guard FileManager.default.isExecutableFile(atPath: path) else {
            throw SubprocessError.executableNotPermitted(path)
        }

        let process = Process()
        process.executableURL = command.executableURL
        process.arguments = command.arguments
        process.environment = Self.buildEnvironment(
            overrides: command.environmentOverrides,
            removedKeys: command.removedEnvironmentKeys,
            preserveAuthEnvironment: command.preserveAuthEnvironment
        )
        process.currentDirectoryURL = command.currentDirectoryURL
        process.standardInput = FileHandle.nullDevice

        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe

        let controller = ProcessController(
            process: process,
            stdoutHandle: stdoutPipe.fileHandleForReading,
            stderrHandle: stderrPipe.fileHandleForReading,
            timeout: command.timeout
        )

        controller.installHandlers()
        do {
            try controller.launch()
        } catch {
            controller.clearHandlers()
            throw SubprocessError.launchFailed(error.localizedDescription)
        }

        controller.startTimeout()

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                controller.attachContinuation(continuation)
            }
        } onCancel: {
            controller.cancel()
        }
    }
}

private final class ProcessController: Sendable {
    private struct State: Sendable {
        var continuation: CheckedContinuation<SubprocessResult, Error>?
        var stdoutData = Data()
        var stderrData = Data()
        var stdoutEOF = false
        var stderrEOF = false
        var processTerminated = false
        var exitCode: Int32 = -1
        var timedOut = false
        var cancelled = false
        var forceFinished = false
        var pid: Int32 = 0
        var timeoutTask: Task<Void, Never>?
    }

    private struct CompletionAction {
        let continuation: CheckedContinuation<SubprocessResult, Error>
        let outcome: Result<SubprocessResult, Error>
        let timeoutTask: Task<Void, Never>?
    }

    private let process: Process
    private let stdoutHandle: FileHandle
    private let stderrHandle: FileHandle
    private let timeout: Duration
    private let stateLock = OSAllocatedUnfairLock(initialState: State())

    init(
        process: Process,
        stdoutHandle: FileHandle,
        stderrHandle: FileHandle,
        timeout: Duration
    ) {
        self.process = process
        self.stdoutHandle = stdoutHandle
        self.stderrHandle = stderrHandle
        self.timeout = timeout
    }

    func installHandlers() {
        stdoutHandle.readabilityHandler = { [weak self] handle in
            self?.handlePipeChunk(isStdout: true, handle: handle)
        }
        stderrHandle.readabilityHandler = { [weak self] handle in
            self?.handlePipeChunk(isStdout: false, handle: handle)
        }
        process.terminationHandler = { [weak self] terminatedProcess in
            self?.handleTermination(exitCode: terminatedProcess.terminationStatus)
        }
    }

    func clearHandlers() {
        stdoutHandle.readabilityHandler = nil
        stderrHandle.readabilityHandler = nil
        process.terminationHandler = nil
    }

    func launch() throws {
        try process.run()
        let pid = process.processIdentifier
        stateLock.withLock { state in
            state.pid = pid
        }
    }

    func startTimeout() {
        let task = Task.detached(priority: .userInitiated) { [weak self] in
            guard let self else { return }
            do {
                try await Task.sleep(for: self.timeout)
            } catch {
                return
            }
            await self.handleTimeout()
        }

        let shouldCancelImmediately = stateLock.withLock { state -> Bool in
            if state.processTerminated || state.cancelled || state.forceFinished {
                return true
            }
            state.timeoutTask = task
            return false
        }
        if shouldCancelImmediately {
            task.cancel()
        }
    }

    func attachContinuation(_ continuation: CheckedContinuation<SubprocessResult, Error>) {
        let action = stateLock.withLock { state -> CompletionAction? in
            state.continuation = continuation
            return takeReadyActionLocked(&state)
        }
        completeIfNeeded(action)
    }

    func cancel() {
        let (shouldTerminate, timeoutTask, action) = stateLock.withLock {
            state -> (Bool, Task<Void, Never>?, CompletionAction?) in
            guard !state.cancelled else {
                return (false, nil, nil)
            }
            state.cancelled = true
            let task = state.timeoutTask
            state.timeoutTask = nil
            let isStillRunning = state.pid > 0 && !state.processTerminated
            if !isStillRunning {
                return (false, task, takeReadyActionLocked(&state))
            }
            return (true, task, nil)
        }

        timeoutTask?.cancel()
        completeIfNeeded(action)

        guard shouldTerminate else { return }
        if process.isRunning {
            process.terminate()
        }

        Task.detached(priority: .userInitiated) { [weak self] in
            try? await Task.sleep(for: .milliseconds(200))
            self?.forceKillAndFinish(forTimeout: false)
        }
    }

    private func handleTimeout() async {
        let (shouldTerminate, action) = stateLock.withLock { state -> (Bool, CompletionAction?) in
            guard !state.processTerminated && !state.cancelled && !state.timedOut else {
                return (false, nil)
            }
            state.timedOut = true
            let isRunning = state.pid > 0 && !state.processTerminated
            if !isRunning {
                return (false, takeReadyActionLocked(&state))
            }
            return (true, nil)
        }

        completeIfNeeded(action)
        guard shouldTerminate else { return }

        if process.isRunning {
            process.terminate()
        }

        try? await Task.sleep(for: .milliseconds(200))
        forceKillAndFinish(forTimeout: true)
    }

    private func forceKillAndFinish(forTimeout: Bool) {
        let (pidToKill, action) = stateLock.withLock { state -> (Int32?, CompletionAction?) in
            if state.forceFinished || state.processTerminated {
                return (nil, takeReadyActionLocked(&state))
            }
            state.forceFinished = true
            if forTimeout {
                state.timedOut = true
            } else {
                state.cancelled = true
            }
            let pid = state.pid > 0 ? state.pid : nil
            return (pid, takeReadyActionLocked(&state))
        }

        if let pidToKill, process.isRunning {
            _ = Darwin.kill(pidToKill, SIGKILL)
        }

        completeIfNeeded(action)
    }

    private func handlePipeChunk(isStdout: Bool, handle: FileHandle) {
        let chunk = handle.availableData
        if chunk.isEmpty {
            handle.readabilityHandler = nil
            let action = stateLock.withLock { state -> CompletionAction? in
                if isStdout {
                    state.stdoutEOF = true
                } else {
                    state.stderrEOF = true
                }
                return takeReadyActionLocked(&state)
            }
            completeIfNeeded(action)
        } else {
            stateLock.withLock { state in
                if isStdout {
                    state.stdoutData.append(chunk)
                } else {
                    state.stderrData.append(chunk)
                }
            }
        }
    }

    private func handleTermination(exitCode: Int32) {
        let action = stateLock.withLock { state -> CompletionAction? in
            state.processTerminated = true
            state.exitCode = exitCode
            return takeReadyActionLocked(&state)
        }
        completeIfNeeded(action)
    }

    private func takeReadyActionLocked(_ state: inout State) -> CompletionAction? {
        guard let continuation = state.continuation else {
            return nil
        }

        if state.cancelled && (state.processTerminated || state.forceFinished || state.pid == 0) {
            state.continuation = nil
            let task = state.timeoutTask
            state.timeoutTask = nil
            return CompletionAction(
                continuation: continuation,
                outcome: .failure(CancellationError()),
                timeoutTask: task
            )
        }

        if state.timedOut && (state.processTerminated || state.forceFinished) {
            state.continuation = nil
            let task = state.timeoutTask
            state.timeoutTask = nil
            return CompletionAction(
                continuation: continuation,
                outcome: .failure(SubprocessError.timedOut(timeout)),
                timeoutTask: task
            )
        }

        if !state.timedOut && !state.cancelled && state.processTerminated && state.stdoutEOF && state.stderrEOF {
            state.continuation = nil
            let task = state.timeoutTask
            state.timeoutTask = nil
            let stdout = String(decoding: state.stdoutData, as: UTF8.self)
            let stderr = String(decoding: state.stderrData, as: UTF8.self)
            let result = SubprocessResult(
                exitCode: state.exitCode,
                stdout: stdout,
                stderr: stderr,
                timedOut: false
            )
            return CompletionAction(
                continuation: continuation,
                outcome: .success(result),
                timeoutTask: task
            )
        }

        return nil
    }

    private func completeIfNeeded(_ action: CompletionAction?) {
        guard let action else { return }
        action.timeoutTask?.cancel()
        clearHandlers()
        action.continuation.resume(with: action.outcome)
    }
}
