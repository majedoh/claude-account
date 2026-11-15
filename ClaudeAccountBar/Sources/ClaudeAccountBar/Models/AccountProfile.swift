import Foundation

public enum ProfileAuthKind: String, Codable, Sendable, Equatable {
    case oauth
    case unsupportedApi
}

public enum AccountVerificationState: Sendable, Equatable {
    case unverified
    case checking
    case verified(
        loggedIn: Bool,
        email: String?,
        planTier: String?,
        orgName: String?,
        authMethod: String?,
        checkedAt: Date
    )
    case failed(message: String, checkedAt: Date)
}

public struct AccountProfile: Identifiable, Hashable, Sendable, Codable {
    public var id: String { name }
    public let name: String
    public let configDir: URL
    public let createdAt: Date?
    public let isActive: Bool
    public let index: Int
    public let authKind: ProfileAuthKind

    public init(
        name: String,
        configDir: URL,
        createdAt: Date?,
        isActive: Bool,
        index: Int,
        authKind: ProfileAuthKind = .oauth
    ) {
        self.name = name
        self.configDir = configDir
        self.createdAt = createdAt
        self.isActive = isActive
        self.index = index
        self.authKind = authKind
    }
}

public struct ClaudeAccountStateFile: Sendable, Equatable {
    public let version: Int
    public let active: String?
    public let realClaude: URL?
    public let profiles: [AccountProfile]

    public init(
        version: Int,
        active: String?,
        realClaude: URL?,
        profiles: [AccountProfile]
    ) {
        self.version = version
        self.active = active
        self.realClaude = realClaude
        self.profiles = profiles
    }
}

public enum HealthIssue: Sendable, Equatable, Identifiable {
    case managerMissing(expectedPath: String)
    case shimMissing(expectedPath: String)
    case shimNotAheadInPath(shimDir: String)
    case realClaudeMissing
    case stateIssue(message: String)

    public var id: String {
        switch self {
        case .managerMissing(let expectedPath):
            return "managerMissing:\(expectedPath)"
        case .shimMissing(let expectedPath):
            return "shimMissing:\(expectedPath)"
        case .shimNotAheadInPath(let shimDir):
            return "shimNotAheadInPath:\(shimDir)"
        case .realClaudeMissing:
            return "realClaudeMissing"
        case .stateIssue(let message):
            return "stateIssue:\(message)"
        }
    }

    public var title: String {
        switch self {
        case .managerMissing:
            return "claude-account CLI not found"
        case .shimMissing:
            return "Claude wrapper shim missing"
        case .shimNotAheadInPath:
            return "Shim is not ahead of claude in PATH"
        case .realClaudeMissing:
            return "Real Claude Code binary not found"
        case .stateIssue:
            return "Account state issue"
        }
    }

    public var remediation: String {
        switch self {
        case .managerMissing(let expectedPath):
            return "Install claude-account or set its path in Preferences (expected at \(expectedPath))."
        case .shimMissing(let expectedPath):
            return "Run `claude-account install` so the shim is installed at \(expectedPath)."
        case .shimNotAheadInPath(let shimDir):
            return "Add `export PATH=\"\(shimDir):$PATH\"` to your shell startup file (~/.zshrc or ~/.bashrc) and open a new terminal."
        case .realClaudeMissing:
            return "Install Claude Code and run `claude-account install --real /path/to/claude`."
        case .stateIssue(let message):
            return message
        }
    }
}

public struct HealthCheckStatus: Sendable, Equatable {
    public let managerURL: URL?
    public let shimURL: URL
    public let shimDirectoryURL: URL
    public let realClaudeURL: URL?
    public let isShimAheadInPath: Bool
    public let issues: [HealthIssue]

    public var isHealthy: Bool { issues.isEmpty }

    public var pathExportSnippet: String {
        "export PATH=\"\(shimDirectoryURL.path):$PATH\""
    }

    public init(
        managerURL: URL?,
        shimURL: URL,
        shimDirectoryURL: URL,
        realClaudeURL: URL?,
        isShimAheadInPath: Bool,
        issues: [HealthIssue]
    ) {
        self.managerURL = managerURL
        self.shimURL = shimURL
        self.shimDirectoryURL = shimDirectoryURL
        self.realClaudeURL = realClaudeURL
        self.isShimAheadInPath = isShimAheadInPath
        self.issues = issues
    }
}

public struct AccountSnapshot: Sendable, Equatable {
    public let profiles: [AccountProfile]
    public let activeProfileName: String?
    public let realClaudeURL: URL?
    public let health: HealthCheckStatus
    public let lastUpdated: Date
    public let errorMessage: String?

    public var activeProfile: AccountProfile? {
        profiles.first(where: \.isActive)
    }

    public init(
        profiles: [AccountProfile],
        activeProfileName: String?,
        realClaudeURL: URL?,
        health: HealthCheckStatus,
        lastUpdated: Date = Date(),
        errorMessage: String? = nil
    ) {
        self.profiles = profiles
        self.activeProfileName = activeProfileName
        self.realClaudeURL = realClaudeURL
        self.health = health
        self.lastUpdated = lastUpdated
        self.errorMessage = errorMessage
    }
}

public enum ProfileNameValidationError: Error, LocalizedError, Sendable, Equatable {
    case empty
    case tooLong(maxLength: Int)
    case invalidCharacters
    case mustStartWithAlphanumeric
    case alreadyExists(existingName: String)
    case caseCollision(existingName: String)

    public var errorDescription: String? {
        switch self {
        case .empty:
            return "Profile name cannot be empty."
        case .tooLong(let maxLength):
            return "Profile name must be at most \(maxLength) characters."
        case .invalidCharacters:
            return "Use only ASCII letters, numbers, hyphens, or underscores."
        case .mustStartWithAlphanumeric:
            return "Profile name must start with an ASCII letter or number."
        case .alreadyExists(let existingName):
            return "Profile `\(existingName)` already exists."
        case .caseCollision(let existingName):
            return "Profile differs only by letter case from existing profile `\(existingName)` on macOS."
        }
    }
}

public enum ProfileNameValidator {
    private static let maxLength = 32

    public static func validate(_ candidate: String, existingNames: [String] = []) throws -> String {
        if candidate.isEmpty || candidate.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            throw ProfileNameValidationError.empty
        }
        if candidate.count > maxLength {
            throw ProfileNameValidationError.tooLong(maxLength: maxLength)
        }
        let scalars = candidate.unicodeScalars
        guard scalars.allSatisfy(isAllowedBodyScalar) else {
            throw ProfileNameValidationError.invalidCharacters
        }
        guard let first = scalars.first, isASCIIAlphanumeric(first) else {
            throw ProfileNameValidationError.mustStartWithAlphanumeric
        }

        if let exact = existingNames.first(where: { $0 == candidate }) {
            throw ProfileNameValidationError.alreadyExists(existingName: exact)
        }

        let lowered = asciiLowercased(candidate)
        if let colliding = existingNames.first(where: { asciiLowercased($0) == lowered }) {
            throw ProfileNameValidationError.caseCollision(existingName: colliding)
        }

        return candidate
    }

    private static func isASCIIAlphanumeric(_ scalar: UnicodeScalar) -> Bool {
        (0x30...0x39).contains(scalar.value)
            || (0x41...0x5A).contains(scalar.value)
            || (0x61...0x7A).contains(scalar.value)
    }

    private static func isAllowedBodyScalar(_ scalar: UnicodeScalar) -> Bool {
        isASCIIAlphanumeric(scalar) || scalar.value == 0x2D || scalar.value == 0x5F
    }

    static func asciiLowercased(_ value: String) -> String {
        var result = String.UnicodeScalarView()
        result.reserveCapacity(value.unicodeScalars.count)
        for scalar in value.unicodeScalars {
            if (0x41...0x5A).contains(scalar.value),
               let lowered = UnicodeScalar(scalar.value + 32) {
                result.append(lowered)
            } else {
                result.append(scalar)
            }
        }
        return String(result)
    }
}
