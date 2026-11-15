import Foundation

public enum LoginItemRegistrationMode: String, Sendable, Equatable {
    case launchAgent
    case smAppService
    case disabled
}

public struct LoginItemStatus: Sendable, Equatable {
    public let isEnabled: Bool
    public let mode: LoginItemRegistrationMode
    public let plistURL: URL
    public let targetExecutablePath: String

    public init(
        isEnabled: Bool,
        mode: LoginItemRegistrationMode,
        plistURL: URL,
        targetExecutablePath: String
    ) {
        self.isEnabled = isEnabled
        self.mode = mode
        self.plistURL = plistURL
        self.targetExecutablePath = targetExecutablePath
    }
}

public enum LoginItemError: Error, LocalizedError, Sendable, Equatable {
    case executableNotFound(String)
    case writeFailed(String)

    public var errorDescription: String? {
        switch self {
        case .executableNotFound(let path):
            return "Could not locate an executable ClaudeAccountBar binary at \(path)."
        case .writeFailed(let detail):
            return "Failed to update LaunchAgent login item: \(detail)"
        }
    }
}

public struct LoginItemService: Sendable {
    public static let agentLabel = "com.claudeaccountbar.app"

    public let launchAgentsDirURL: URL
    public let preferredAppBundleURL: URL

    public init(
        launchAgentsDirURL: URL = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/LaunchAgents", isDirectory: true),
        preferredAppBundleURL: URL = URL(fileURLWithPath: "/Applications/ClaudeAccountBar.app", isDirectory: true)
    ) {
        self.launchAgentsDirURL = launchAgentsDirURL
        self.preferredAppBundleURL = preferredAppBundleURL
    }

    public var launchAgentPlistURL: URL {
        launchAgentsDirURL.appendingPathComponent("\(Self.agentLabel).plist", isDirectory: false)
    }

    public func resolveExecutablePath(bundleURL: URL = Bundle.main.bundleURL) -> String {
        let fm = FileManager.default
        let preferredExecutable = preferredAppBundleURL
            .appendingPathComponent("Contents/MacOS/ClaudeAccountBar", isDirectory: false)
        if Self.isExecutableRegularFile(preferredExecutable, fileManager: fm) {
            return preferredExecutable.path
        }

        let bundleExecutable = bundleURL
            .appendingPathComponent("Contents/MacOS/ClaudeAccountBar", isDirectory: false)
        if Self.isExecutableRegularFile(bundleExecutable, fileManager: fm) {
            return bundleExecutable.path
        }

        if let mainExecutablePath = Bundle.main.executablePath,
           !mainExecutablePath.isEmpty,
           fm.isExecutableFile(atPath: mainExecutablePath) {
            return mainExecutablePath
        }

        return preferredExecutable.path
    }

    public func currentStatus(bundleURL: URL = Bundle.main.bundleURL) -> LoginItemStatus {
        let fm = FileManager.default
        let plistURL = launchAgentPlistURL
        let fallbackExecutablePath = resolveExecutablePath(bundleURL: bundleURL)

        guard fm.fileExists(atPath: plistURL.path) else {
            return LoginItemStatus(
                isEnabled: false,
                mode: .disabled,
                plistURL: plistURL,
                targetExecutablePath: fallbackExecutablePath
            )
        }

        let configuredTarget = Self.readConfiguredExecutablePath(from: plistURL) ?? fallbackExecutablePath
        return LoginItemStatus(
            isEnabled: true,
            mode: .launchAgent,
            plistURL: plistURL,
            targetExecutablePath: configuredTarget
        )
    }

    @discardableResult
    public func setEnabled(_ enabled: Bool, bundleURL: URL = Bundle.main.bundleURL) throws -> LoginItemStatus {
        let fm = FileManager.default
        let plistURL = launchAgentPlistURL

        if enabled {
            let executablePath = resolveExecutablePath(bundleURL: bundleURL)
            guard fm.isExecutableFile(atPath: executablePath) else {
                throw LoginItemError.executableNotFound(executablePath)
            }

            let plistObject: [String: Any] = [
                "Label": Self.agentLabel,
                "ProgramArguments": [executablePath, "--launched-at-login"],
                "RunAtLoad": true,
                "KeepAlive": ["SuccessfulExit": false],
                "LimitLoadToSessionType": "Aqua",
                "ProcessType": "Interactive"
            ]

            do {
                try fm.createDirectory(at: launchAgentsDirURL, withIntermediateDirectories: true)
                let plistData = try PropertyListSerialization.data(
                    fromPropertyList: plistObject,
                    format: .xml,
                    options: 0
                )
                try plistData.write(to: plistURL, options: .atomic)
            } catch let error as LoginItemError {
                throw error
            } catch {
                throw LoginItemError.writeFailed(error.localizedDescription)
            }

            return LoginItemStatus(
                isEnabled: true,
                mode: .launchAgent,
                plistURL: plistURL,
                targetExecutablePath: executablePath
            )
        } else {
            if fm.fileExists(atPath: plistURL.path) {
                do {
                    try fm.removeItem(at: plistURL)
                } catch {
                    throw LoginItemError.writeFailed(error.localizedDescription)
                }
            }
            return LoginItemStatus(
                isEnabled: false,
                mode: .disabled,
                plistURL: plistURL,
                targetExecutablePath: resolveExecutablePath(bundleURL: bundleURL)
            )
        }
    }

    private static func isExecutableRegularFile(_ url: URL, fileManager: FileManager) -> Bool {
        var isDirectory: ObjCBool = false
        guard fileManager.fileExists(atPath: url.path, isDirectory: &isDirectory),
              !isDirectory.boolValue else {
            return false
        }
        return fileManager.isExecutableFile(atPath: url.path)
    }

    private static func readConfiguredExecutablePath(from plistURL: URL) -> String? {
        guard let data = try? Data(contentsOf: plistURL),
              let raw = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil),
              let dict = raw as? [String: Any],
              let programArguments = dict["ProgramArguments"] as? [String],
              let first = programArguments.first,
              !first.isEmpty else {
            return nil
        }
        return first
    }
}
