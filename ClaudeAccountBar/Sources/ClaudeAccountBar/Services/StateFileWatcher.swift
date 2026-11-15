import Darwin
import Dispatch
import Foundation
import os

/// Watches the `claude-account` state directory and `state.json` using kqueue-backed
/// `DispatchSource` descriptors, automatically re-arming across atomic `rename()` replacements
/// and coalescing bursts of file-system events.
public final class StateFileWatcher: @unchecked Sendable {
    private struct FileIdentity: Equatable {
        let device: Int32
        let inode: UInt64
    }

    private let directoryURL: URL
    private let stateFileURL: URL
    private let debounceInterval: TimeInterval
    private let onChange: @Sendable () -> Void

    private let queue = DispatchQueue(label: "com.claudeaccountbar.state-file-watcher", qos: .utility)
    private let callbackQueue = DispatchQueue(label: "com.claudeaccountbar.state-file-watcher.callback", qos: .userInitiated)
    private let queueKey = DispatchSpecificKey<UInt8>()
    private let activeLock = OSAllocatedUnfairLock(initialState: false)

    // Mutated strictly on `queue` (except in `deinit`, when no other references remain).
    private var isRunning = false
    private var directorySource: DispatchSourceFileSystemObject?
    private var watchedDirectoryPath: String?
    private var watchingExactDirectory = false
    private var fileSource: DispatchSourceFileSystemObject?
    private var watchedFileIdentity: FileIdentity?
    private var debounceWorkItem: DispatchWorkItem?

    public init(
        directoryURL: URL,
        stateFileName: String = "state.json",
        debounceInterval: TimeInterval = 0.10,
        onChange: @escaping @Sendable () -> Void
    ) {
        self.directoryURL = directoryURL.standardizedFileURL
        self.stateFileURL = self.directoryURL.appendingPathComponent(stateFileName, isDirectory: false)
        self.debounceInterval = max(0, debounceInterval)
        self.onChange = onChange
        self.queue.setSpecific(key: queueKey, value: 1)
    }

    deinit {
        activeLock.withLock { $0 = false }
        debounceWorkItem?.cancel()
        debounceWorkItem = nil
        directorySource?.cancel()
        directorySource = nil
        fileSource?.cancel()
        fileSource = nil
    }

    public func start() {
        activeLock.withLock { $0 = true }
        performSyncOnQueue {
            guard !isRunning else { return }
            isRunning = true
            armWatchersOnQueue()
        }
    }

    public func stop() {
        activeLock.withLock { $0 = false }
        performSyncOnQueue {
            guard isRunning else { return }
            isRunning = false
            debounceWorkItem?.cancel()
            debounceWorkItem = nil
            cancelDirectorySourceOnQueue()
            cancelFileSourceOnQueue()
        }
    }

    private func performSyncOnQueue(_ block: () -> Void) {
        if DispatchQueue.getSpecific(key: queueKey) != nil {
            block()
        } else {
            queue.sync(execute: block)
        }
    }

    private func armWatchersOnQueue() {
        guard isRunning else { return }

        if directoryExists(at: directoryURL) {
            if !watchingExactDirectory || watchedDirectoryPath != directoryURL.path || directorySource == nil {
                cancelDirectorySourceOnQueue()
                if let source = makeDirectorySource(at: directoryURL.path) {
                    directorySource = source
                    watchedDirectoryPath = directoryURL.path
                    watchingExactDirectory = true
                    source.resume()
                }
            }
            armOrRefreshStateFileSourceOnQueue()
            return
        }

        // Target directory does not exist yet: watch its nearest existing ancestor until it appears.
        cancelFileSourceOnQueue()
        guard let ancestor = nearestExistingDirectory(for: directoryURL) else {
            cancelDirectorySourceOnQueue()
            return
        }

        if watchingExactDirectory || watchedDirectoryPath != ancestor.path || directorySource == nil {
            cancelDirectorySourceOnQueue()
            if let source = makeDirectorySource(at: ancestor.path) {
                directorySource = source
                watchedDirectoryPath = ancestor.path
                watchingExactDirectory = false
                source.resume()
            }
        }
    }

    private func armOrRefreshStateFileSourceOnQueue() {
        guard isRunning else { return }

        guard let currentIdentity = fileIdentity(atPath: stateFileURL.path) else {
            cancelFileSourceOnQueue()
            return
        }

        if fileSource != nil, watchedFileIdentity == currentIdentity {
            return
        }

        cancelFileSourceOnQueue()

        let fd = Darwin.open(stateFileURL.path, O_EVTONLY)
        guard fd >= 0 else { return }

        let openedIdentity = fileIdentity(forDescriptor: fd) ?? currentIdentity
        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd,
            eventMask: [.write, .rename, .delete, .extend, .attrib],
            queue: queue
        )
        source.setCancelHandler {
            Darwin.close(fd)
        }
        source.setEventHandler { [weak self, weak source] in
            guard let self, let source else { return }
            self.handleFileEventOnQueue(flags: source.data)
        }

        fileSource = source
        watchedFileIdentity = openedIdentity
        source.resume()
    }

    private func makeDirectorySource(at path: String) -> DispatchSourceFileSystemObject? {
        let fd = Darwin.open(path, O_EVTONLY)
        guard fd >= 0 else { return nil }

        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd,
            eventMask: [.write, .rename, .delete, .extend, .attrib],
            queue: queue
        )
        source.setCancelHandler {
            Darwin.close(fd)
        }
        source.setEventHandler { [weak self, weak source] in
            guard let self, let source else { return }
            self.handleDirectoryEventOnQueue(flags: source.data)
        }
        return source
    }

    private func handleDirectoryEventOnQueue(flags: DispatchSource.FileSystemEvent) {
        guard isRunning else { return }

        let wasWatchingExact = watchingExactDirectory
        if wasWatchingExact && (flags.contains(.delete) || flags.contains(.rename)) && !directoryExists(at: directoryURL) {
            cancelDirectorySourceOnQueue()
            cancelFileSourceOnQueue()
            armWatchersOnQueue()
            scheduleDebouncedChangeOnQueue()
            return
        }

        if !wasWatchingExact {
            armWatchersOnQueue()
            if watchingExactDirectory {
                scheduleDebouncedChangeOnQueue()
            }
            return
        }

        armOrRefreshStateFileSourceOnQueue()
        scheduleDebouncedChangeOnQueue()
    }

    private func handleFileEventOnQueue(flags: DispatchSource.FileSystemEvent) {
        guard isRunning else { return }

        if flags.contains(.delete) || flags.contains(.rename) {
            cancelFileSourceOnQueue()
        }
        armOrRefreshStateFileSourceOnQueue()
        scheduleDebouncedChangeOnQueue()
    }

    private func scheduleDebouncedChangeOnQueue() {
        guard isRunning else { return }

        debounceWorkItem?.cancel()

        let workItem = DispatchWorkItem { [weak self] in
            guard let self, self.isRunning else { return }
            self.debounceWorkItem = nil
            self.callbackQueue.async { [activeLock = self.activeLock, onChange = self.onChange] in
                guard activeLock.withLock({ $0 }) else { return }
                onChange()
            }
        }
        debounceWorkItem = workItem

        let delayNs = Int(debounceInterval * 1_000_000_000)
        queue.asyncAfter(deadline: .now() + .nanoseconds(delayNs), execute: workItem)
    }

    private func cancelDirectorySourceOnQueue() {
        directorySource?.cancel()
        directorySource = nil
        watchedDirectoryPath = nil
        watchingExactDirectory = false
    }

    private func cancelFileSourceOnQueue() {
        fileSource?.cancel()
        fileSource = nil
        watchedFileIdentity = nil
    }

    private func directoryExists(at url: URL) -> Bool {
        var isDirectory: ObjCBool = false
        let exists = FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory)
        return exists && isDirectory.boolValue
    }

    private func nearestExistingDirectory(for url: URL) -> URL? {
        var current = url.deletingLastPathComponent().standardizedFileURL
        while true {
            if directoryExists(at: current) {
                return current
            }
            let parent = current.deletingLastPathComponent().standardizedFileURL
            if parent.path == current.path {
                return directoryExists(at: current) ? current : nil
            }
            current = parent
        }
    }

    private func fileIdentity(atPath path: String) -> FileIdentity? {
        var st = Darwin.stat()
        guard stat(path, &st) == 0 else {
            return nil
        }
        return FileIdentity(device: st.st_dev, inode: UInt64(st.st_ino))
    }

    private func fileIdentity(forDescriptor fd: Int32) -> FileIdentity? {
        var st = stat()
        guard Darwin.fstat(fd, &st) == 0 else {
            return nil
        }
        return FileIdentity(device: st.st_dev, inode: UInt64(st.st_ino))
    }
}
