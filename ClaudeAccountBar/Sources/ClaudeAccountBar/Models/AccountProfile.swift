import Foundation

public enum ProfileAuthKind: String, Codable, Sendable, Equatable {
    case oauth
    case unsupportedApi
}

public enum ProfileStorageKind: String, Codable, Sendable, Equatable {
    case systemDefault
    case managed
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

public struct CachedProfileIdentity: Codable, Sendable, Equatable {
    public let loggedIn: Bool
    public let email: String?
    public let planTier: String?
    public let orgName: String?
    public let authMethod: String?
    public let checkedAt: Date

    public init(
        loggedIn: Bool,
        email: String?,
        planTier: String?,
        orgName: String?,
        authMethod: String?,
        checkedAt: Date
    ) {
        self.loggedIn = loggedIn
        self.email = email
        self.planTier = planTier
        self.orgName = orgName
        self.authMethod = authMethod
        self.checkedAt = checkedAt
    }

    public var toVerificationState: AccountVerificationState {
        .verified(
            loggedIn: loggedIn,
            email: email,
            planTier: planTier,
            orgName: orgName,
            authMethod: authMethod,
            checkedAt: checkedAt
        )
    }

    public static func from(_ state: AccountVerificationState) -> CachedProfileIdentity? {
        guard case let .verified(loggedIn, email, planTier, orgName, authMethod, checkedAt) = state else {
            return nil
        }
        return CachedProfileIdentity(
            loggedIn: loggedIn,
            email: email,
            planTier: planTier,
            orgName: orgName,
            authMethod: authMethod,
            checkedAt: checkedAt
        )
    }

    public static func formatPlanTier(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        switch trimmed.lowercased() {
        case "max_20x":
            return "Max 20×"
        case "max_5x":
            return "Max 5×"
        case "max":
            return "Max"
        case "pro":
            return "Pro"
        case "ultra":
            return "Ultra"
        case "team":
            return "Team"
        case "enterprise":
            return "Enterprise"
        case "free":
            return "Free"
        default:
            let cleaned = trimmed
                .replacingOccurrences(of: "_", with: " ")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cleaned.isEmpty else { return nil }
            return cleaned.capitalized
        }
    }
}

public enum UsageLoadLevel: String, Codable, Sendable, Equatable {
    case fresh
    case light
    case moderate
    case heavy
}

public struct AccountUsageSummary: Codable, Sendable, Equatable {
    public let turns5h: Int
    public let tokens5h: Int
    public let turns24h: Int
    public let tokens24h: Int
    public let totalHistoricalMessages: Int
    public let windowResetAt: Date?
    public let lastActiveAt: Date?
    public let loadFraction: Double
    public let loadLevel: UsageLoadLevel
    public let computedAt: Date

    public init(
        turns5h: Int,
        tokens5h: Int,
        turns24h: Int,
        tokens24h: Int,
        totalHistoricalMessages: Int,
        windowResetAt: Date?,
        lastActiveAt: Date?,
        loadFraction: Double,
        loadLevel: UsageLoadLevel,
        computedAt: Date = Date()
    ) {
        self.turns5h = turns5h
        self.tokens5h = tokens5h
        self.turns24h = turns24h
        self.tokens24h = tokens24h
        self.totalHistoricalMessages = totalHistoricalMessages
        self.windowResetAt = windowResetAt
        self.lastActiveAt = lastActiveAt
        self.loadFraction = loadFraction
        self.loadLevel = loadLevel
        self.computedAt = computedAt
    }

    public static func formatCompactCount(_ value: Int) -> String {
        let clamped = max(0, value)
        if clamped < 1_000 {
            return "\(clamped)"
        }
        if clamped < 1_000_000 {
            return formatScaledCount(clamped, divisor: 1_000.0, suffix: "K")
        }
        if clamped < 1_000_000_000 {
            return formatScaledCount(clamped, divisor: 1_000_000.0, suffix: "M")
        }
        return formatScaledCount(clamped, divisor: 1_000_000_000.0, suffix: "B")
    }

    private static func formatScaledCount(_ value: Int, divisor: Double, suffix: String) -> String {
        let scaled = Double(value) / divisor
        let rounded = (scaled * 10.0).rounded() / 10.0
        var formatted = String(format: "%.1f", locale: Locale(identifier: "en_US_POSIX"), rounded)
        if formatted.hasSuffix(".0") {
            formatted.removeLast(2)
        }
        return formatted + suffix
    }

    public var compact5hSummary: String {
        if turns5h == 0 {
            return "Ready · 0 turns (5h)"
        }
        let unit = turns5h == 1 ? "turn" : "turns"
        return "\(turns5h) \(unit) · \(Self.formatCompactCount(tokens5h)) tok (5h)"
    }

    public func resetCountdownText(now: Date = Date()) -> String? {
        guard let windowResetAt, windowResetAt > now else {
            return nil
        }
        let remaining = windowResetAt.timeIntervalSince(now)
        if remaining < 60 {
            return "resets in <1m"
        }
        let totalMinutes = Int(remaining / 60)
        let hours = totalMinutes / 60
        let minutes = totalMinutes % 60
        if hours > 0 {
            return "resets in \(hours)h \(minutes)m"
        }
        return "resets in \(minutes)m"
    }

    public func detailedTooltip(now: Date = Date()) -> String {
        let turn5Unit = turns5h == 1 ? "turn" : "turns"
        var line5h = "5h window: \(turns5h) \(turn5Unit), \(Self.formatCompactCount(tokens5h)) tokens"
        if let countdown = resetCountdownText(now: now) {
            line5h += " (\(countdown))"
        }
        let turn24Unit = turns24h == 1 ? "turn" : "turns"
        return [
            line5h,
            "24h window: \(turns24h) \(turn24Unit), \(Self.formatCompactCount(tokens24h)) tokens",
            "All-time messages: \(Self.formatCompactCount(totalHistoricalMessages))",
            "Offline local transcript estimate"
        ].joined(separator: "\n")
    }
}

public struct AccountProfile: Identifiable, Hashable, Sendable, Codable {
    public static let systemDefaultName = "Default"

    public var id: String { name }
    public let name: String
    public let configDir: URL
    public let createdAt: Date?
    public let isActive: Bool
    public let index: Int
    public let authKind: ProfileAuthKind
    public let storageKind: ProfileStorageKind

    public var isSystemDefault: Bool {
        storageKind == .systemDefault
    }

    public var displayTitle: String {
        isSystemDefault ? "Default (~/.claude)" : name
    }

    public init(
        name: String,
        configDir: URL,
        createdAt: Date?,
        isActive: Bool,
        index: Int,
        authKind: ProfileAuthKind = .oauth,
        storageKind: ProfileStorageKind = .managed
    ) {
        self.name = name
        self.configDir = configDir
        self.createdAt = createdAt
        self.isActive = isActive
        self.index = index
        self.authKind = authKind
        self.storageKind = storageKind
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
