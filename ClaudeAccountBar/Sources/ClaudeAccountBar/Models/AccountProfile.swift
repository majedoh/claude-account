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

public struct RecentClaudeSession: Codable, Sendable, Equatable, Hashable, Identifiable {
    public var id: String { sessionId }
    public let sessionId: String
    public let workingDirectoryPath: String
    public let projectName: String
    public let gitBranch: String?
    public let modelName: String?
    public let lastActiveAt: Date
    public let turnCount: Int

    public init(
        sessionId: String,
        workingDirectoryPath: String,
        projectName: String,
        gitBranch: String? = nil,
        modelName: String? = nil,
        lastActiveAt: Date,
        turnCount: Int = 1
    ) {
        self.sessionId = sessionId
        self.workingDirectoryPath = workingDirectoryPath
        self.projectName = projectName
        self.gitBranch = gitBranch
        self.modelName = modelName
        self.lastActiveAt = lastActiveAt
        self.turnCount = turnCount
    }

    public static func isValidSessionIdentifier(_ raw: String) -> Bool {
        guard !raw.isEmpty,
              raw.count <= 128,
              !raw.hasPrefix("-") else {
            return false
        }
        return raw.unicodeScalars.allSatisfy { scalar in
            let v = scalar.value
            return (0x30...0x39).contains(v)
                || (0x41...0x5A).contains(v)
                || (0x61...0x7A).contains(v)
                || v == 0x5F
                || v == 0x2D
        }
    }

    public static func formatModelDisplayName(_ raw: String?) -> String? {
        guard let raw else { return nil }
        var cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return nil }
        if cleaned.lowercased() == "<synthetic>" {
            return nil
        }

        if let bracketRange = cleaned.range(of: "[", options: .backwards),
           cleaned.hasSuffix("]") {
            cleaned = String(cleaned[..<bracketRange.lowerBound])
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cleaned.isEmpty else { return nil }
        }

        let knownFamilies: Set<String> = ["opus", "sonnet", "haiku", "fable"]
        var parts = cleaned
            .split(separator: "-")
            .map { String($0).lowercased() }

        if parts.count == 1 {
            let single = parts[0]
            if knownFamilies.contains(single) {
                return single.capitalized
            }
            return cleaned
        }

        if parts.first == "claude" {
            parts.removeFirst()
            if let last = parts.last,
               last.count == 8,
               last.unicodeScalars.allSatisfy({ (0x30...0x39).contains($0.value) }) {
                parts.removeLast()
            }

            var familyTokens: [String] = []
            var versionTokens: [String] = []
            for token in parts {
                if !token.isEmpty && token.unicodeScalars.allSatisfy({ (0x30...0x39).contains($0.value) }) {
                    versionTokens.append(token)
                } else {
                    familyTokens.append(token.capitalized)
                }
            }

            if !familyTokens.isEmpty {
                let family = familyTokens.joined(separator: " ")
                if versionTokens.isEmpty {
                    return family
                }
                return "\(family) \(versionTokens.joined(separator: "."))"
            }
        }

        return cleaned
    }

    public static func formatRelativeAge(from date: Date, now: Date = Date()) -> String {
        let elapsed = max(0, now.timeIntervalSince(date))
        if elapsed < 60 {
            return "just now"
        }
        let minutes = Int(elapsed / 60)
        if minutes < 60 {
            return "\(minutes)m ago"
        }
        let hours = Int(elapsed / 3600)
        if hours < 24 {
            return "\(hours)h ago"
        }
        let days = Int(elapsed / 86_400)
        return "\(days)d ago"
    }

    public func compactBreadcrumb(now: Date = Date()) -> String {
        let age = Self.formatRelativeAge(from: lastActiveAt, now: now)
        let cleanProject = projectName.trimmingCharacters(in: .whitespacesAndNewlines)
        let projectPart = cleanProject.isEmpty ? "Session" : cleanProject
        if let branch = gitBranch?.trimmingCharacters(in: .whitespacesAndNewlines),
           !branch.isEmpty {
            return "\(projectPart) · \(branch) · \(age)"
        }
        return "\(projectPart) · \(age)"
    }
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
    public let turns7d: Int
    public let tokens7d: Int
    public let totalSessions: Int
    public let topModelName: String?
    public let recentSessions: [RecentClaudeSession]
    public let inferredCooldownUntil: Date?
    public let inferredCooldownReason: String?

    private enum CodingKeys: String, CodingKey {
        case turns5h
        case tokens5h
        case turns24h
        case tokens24h
        case totalHistoricalMessages
        case windowResetAt
        case lastActiveAt
        case loadFraction
        case loadLevel
        case computedAt
        case turns7d
        case tokens7d
        case totalSessions
        case topModelName
        case recentSessions
        case inferredCooldownUntil
        case inferredCooldownReason
    }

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
        computedAt: Date = Date(),
        turns7d: Int = 0,
        tokens7d: Int = 0,
        totalSessions: Int = 0,
        topModelName: String? = nil,
        recentSessions: [RecentClaudeSession] = [],
        inferredCooldownUntil: Date? = nil,
        inferredCooldownReason: String? = nil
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
        self.turns7d = turns7d
        self.tokens7d = tokens7d
        self.totalSessions = totalSessions
        self.topModelName = topModelName
        self.recentSessions = recentSessions
        self.inferredCooldownUntil = inferredCooldownUntil
        self.inferredCooldownReason = inferredCooldownReason
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.turns5h = try container.decode(Int.self, forKey: .turns5h)
        self.tokens5h = try container.decode(Int.self, forKey: .tokens5h)
        self.turns24h = try container.decode(Int.self, forKey: .turns24h)
        self.tokens24h = try container.decode(Int.self, forKey: .tokens24h)
        self.totalHistoricalMessages = try container.decode(Int.self, forKey: .totalHistoricalMessages)
        self.windowResetAt = try container.decodeIfPresent(Date.self, forKey: .windowResetAt)
        self.lastActiveAt = try container.decodeIfPresent(Date.self, forKey: .lastActiveAt)
        self.loadFraction = try container.decode(Double.self, forKey: .loadFraction)
        self.loadLevel = try container.decode(UsageLoadLevel.self, forKey: .loadLevel)
        self.computedAt = try container.decodeIfPresent(Date.self, forKey: .computedAt) ?? Date()
        self.turns7d = try container.decodeIfPresent(Int.self, forKey: .turns7d) ?? 0
        self.tokens7d = try container.decodeIfPresent(Int.self, forKey: .tokens7d) ?? 0
        self.totalSessions = try container.decodeIfPresent(Int.self, forKey: .totalSessions) ?? 0
        self.topModelName = try container.decodeIfPresent(String.self, forKey: .topModelName)
        self.recentSessions = try container.decodeIfPresent([RecentClaudeSession].self, forKey: .recentSessions) ?? []
        self.inferredCooldownUntil = try container.decodeIfPresent(Date.self, forKey: .inferredCooldownUntil)
        self.inferredCooldownReason = try container.decodeIfPresent(String.self, forKey: .inferredCooldownReason)
    }

    public var latestSession: RecentClaudeSession? {
        recentSessions.first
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

    public var compactTodayAndWeekSummary: String {
        if turns24h > 0 {
            let unit = turns24h == 1 ? "turn" : "turns"
            return "Today: \(turns24h) \(unit) · \(Self.formatCompactCount(tokens24h)) tok"
        }
        if tokens7d > 0 {
            return "7d: \(Self.formatCompactCount(tokens7d)) tok"
        }
        return "Unlimited · Ready"
    }

    public func primarySummaryText(for mode: UsageDisplayMode, now: Date = Date()) -> String? {
        switch mode {
        case .activityAndWorkspace:
            return compactTodayAndWeekSummary
        case .dailyAndWeeklyVolume:
            if turns24h > 0 {
                return "Today: \(Self.formatCompactCount(tokens24h)) tok · 7d: \(Self.formatCompactCount(tokens7d)) tok"
            }
            if tokens7d > 0 {
                return "Idle today · 7d: \(Self.formatCompactCount(tokens7d)) tok"
            }
            return "Ready · 0 tok (7d)"
        case .minimalIdentity:
            return nil
        case .rolling5hWindow:
            return compact5hSummary
        }
    }

    public func secondarySummaryText(for mode: UsageDisplayMode, now: Date = Date()) -> String? {
        switch mode {
        case .activityAndWorkspace:
            return RecentClaudeSession.formatModelDisplayName(topModelName)
        case .dailyAndWeeklyVolume:
            return RecentClaudeSession.formatModelDisplayName(topModelName)
                ?? (totalSessions > 0 ? "\(totalSessions) sessions" : nil)
        case .minimalIdentity:
            return nil
        case .rolling5hWindow:
            return resetCountdownText(now: now)
        }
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

    public func tooltip(for mode: UsageDisplayMode, now: Date = Date()) -> String {
        if mode == .rolling5hWindow {
            return detailedTooltip(now: now)
        }
        let turn24Unit = turns24h == 1 ? "turn" : "turns"
        let turn7dUnit = turns7d == 1 ? "turn" : "turns"
        var lines = [
            "Today (24h): \(turns24h) \(turn24Unit), \(Self.formatCompactCount(tokens24h)) tokens",
            "7-day volume: \(turns7d) \(turn7dUnit), \(Self.formatCompactCount(tokens7d)) tokens"
        ]
        if let formattedModel = RecentClaudeSession.formatModelDisplayName(topModelName) {
            lines.append("Top model: \(formattedModel)")
        }
        if let latest = latestSession {
            lines.append("Latest workspace: \(latest.compactBreadcrumb(now: now))")
        }
        if totalSessions > 0 {
            lines.append("All-time: \(Self.formatCompactCount(totalSessions)) sessions · \(Self.formatCompactCount(totalHistoricalMessages)) messages")
        } else {
            lines.append("All-time messages: \(Self.formatCompactCount(totalHistoricalMessages))")
        }
        lines.append("Offline local transcript estimate")
        return lines.joined(separator: "\n")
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

public struct ProfileWeeklyReset: Codable, Hashable, Sendable {
    public let weekday: String
    public let hour: Int
    public let minute: Int
    public let tz: String?

    public init(weekday: String, hour: Int, minute: Int, tz: String? = nil) {
        self.weekday = weekday
        self.hour = hour
        self.minute = minute
        self.tz = tz
    }
}

public struct ProfileSchedule: Codable, Hashable, Sendable {
    public let weeklyReset: ProfileWeeklyReset?
    public let has5hWindow: Bool?

    private enum CodingKeys: String, CodingKey {
        case weeklyReset = "weekly_reset"
        case has5hWindow = "has_5h_window"
    }

    public init(weeklyReset: ProfileWeeklyReset? = nil, has5hWindow: Bool? = nil) {
        self.weeklyReset = weeklyReset
        self.has5hWindow = has5hWindow
    }
}

public struct ProfileCooldown: Codable, Hashable, Sendable {
    public let until: UInt64
    public let kind: String?
    public let reason: String?
    public let setAt: UInt64?

    private enum CodingKeys: String, CodingKey {
        case until
        case kind
        case reason
        case setAt = "set_at"
    }

    public var untilDate: Date {
        Date(timeIntervalSince1970: TimeInterval(until))
    }

    public var setAtDate: Date? {
        setAt.map { Date(timeIntervalSince1970: TimeInterval($0)) }
    }

    public init(
        until: UInt64,
        kind: String? = nil,
        reason: String? = nil,
        setAt: UInt64? = nil
    ) {
        self.until = until
        self.kind = kind
        self.reason = reason
        self.setAt = setAt
    }
}

public struct ProfileHandoffSpec: Codable, Hashable, Sendable {
    public let cwd: String
    public let stateFile: String?
    public let resumePrompt: String?
    public let launchArgs: [String]

    private enum CodingKeys: String, CodingKey {
        case cwd
        case stateFile = "state_file"
        case resumePrompt = "resume_prompt"
        case launchArgs = "launch_args"
    }

    public init(
        cwd: String,
        stateFile: String? = nil,
        resumePrompt: String? = nil,
        launchArgs: [String] = []
    ) {
        self.cwd = cwd
        self.stateFile = stateFile
        self.resumePrompt = resumePrompt
        self.launchArgs = launchArgs
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.cwd = try container.decode(String.self, forKey: .cwd)
        self.stateFile = try container.decodeIfPresent(String.self, forKey: .stateFile)
        self.resumePrompt = try container.decodeIfPresent(String.self, forKey: .resumePrompt)
        self.launchArgs = try container.decodeIfPresent([String].self, forKey: .launchArgs) ?? []
    }
}

public enum ProfileAvailabilityState: Sendable, Equatable {
    case active
    case activeCooldown(until: Date, reason: String?)
    case available
    case cooldown(until: Date, reason: String?)
    case disabled
    case loggedOut
    case authError

    public var isCooldown: Bool {
        switch self {
        case .activeCooldown, .cooldown:
            return true
        case .active, .available, .disabled, .loggedOut, .authError:
            return false
        }
    }

    public var cooldownUntil: Date? {
        switch self {
        case .activeCooldown(let until, _), .cooldown(let until, _):
            return until
        case .active, .available, .disabled, .loggedOut, .authError:
            return nil
        }
    }

    public var cooldownReason: String? {
        switch self {
        case .activeCooldown(_, let reason), .cooldown(_, let reason):
            return reason
        case .active, .available, .disabled, .loggedOut, .authError:
            return nil
        }
    }

    public var isSelectableForAutoSwitch: Bool {
        self == .available
    }

    public static func resolve(
        isActive: Bool,
        enabled: Bool,
        authKind: ProfileAuthKind = .oauth,
        verification: AccountVerificationState,
        effectiveCooldownUntil: Date?,
        cooldownReason: String? = nil,
        usageWindowResetAt: Date? = nil,
        treatExhaustedWindowAsCooldown: Bool = false,
        now: Date = Date()
    ) -> ProfileAvailabilityState {
        if !enabled {
            return .disabled
        }
        if authKind == .unsupportedApi {
            return .authError
        }
        switch verification {
        case .verified(let loggedIn, _, _, _, _, _):
            if !loggedIn {
                return .loggedOut
            }
        case .failed:
            return .authError
        case .unverified, .checking:
            break
        }

        var resolvedUntil: Date?
        var resolvedReason = cooldownReason
        if let effectiveCooldownUntil, effectiveCooldownUntil > now {
            resolvedUntil = effectiveCooldownUntil
        }
        if treatExhaustedWindowAsCooldown,
           let usageWindowResetAt,
           usageWindowResetAt > now,
           (resolvedUntil == nil || usageWindowResetAt > resolvedUntil!) {
            resolvedUntil = usageWindowResetAt
            if resolvedReason == nil {
                resolvedReason = "5h window limit"
            }
        }

        if let until = resolvedUntil {
            return isActive
                ? .activeCooldown(until: until, reason: resolvedReason)
                : .cooldown(until: until, reason: resolvedReason)
        }

        return isActive ? .active : .available
    }

    public static func formatCountdown(until: Date, now: Date = Date()) -> String? {
        let remaining = until.timeIntervalSince(now)
        guard remaining > 0 else { return nil }
        if remaining < 60 {
            return "<1m"
        }
        let totalMinutes = Int(ceil(remaining / 60.0))
        let days = totalMinutes / (24 * 60)
        let hours = (totalMinutes % (24 * 60)) / 60
        let minutes = totalMinutes % 60
        if days > 0 {
            return hours > 0 ? "\(days)d \(hours)h" : "\(days)d"
        }
        if hours > 0 {
            return minutes > 0 ? "\(hours)h \(minutes)m" : "\(hours)h"
        }
        return "\(minutes)m"
    }

    public func formattedCooldownRemaining(now: Date = Date()) -> String? {
        guard let until = cooldownUntil else { return nil }
        return Self.formatCountdown(until: until, now: now)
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
    public let label: String?
    public let priority: Int
    public let enabled: Bool
    public let schedule: ProfileSchedule?
    public let cooldown: ProfileCooldown?
    public let lastUsedAt: Date?
    public let inferredCooldownUntil: Date?
    public let inferredCooldownReason: String?

    public var isSystemDefault: Bool {
        storageKind == .systemDefault
    }

    public var displayTitle: String {
        if isSystemDefault {
            return "Default (~/.claude)"
        }
        if let label = label?.trimmingCharacters(in: .whitespacesAndNewlines), !label.isEmpty {
            return label
        }
        return name
    }

    public var effectiveCooldownUntil: Date? {
        let explicit = cooldown?.untilDate
        switch (explicit, inferredCooldownUntil) {
        case let (a?, b?):
            return max(a, b)
        case let (a?, nil):
            return a
        case let (nil, b?):
            return b
        case (nil, nil):
            return nil
        }
    }

    public var cooldownReason: String? {
        let explicitDate = cooldown?.untilDate
        if let inferredDate = inferredCooldownUntil,
           (explicitDate == nil || inferredDate > explicitDate!) {
            let trimmedInferred = inferredCooldownReason?.trimmingCharacters(in: .whitespacesAndNewlines)
            if let trimmedInferred, !trimmedInferred.isEmpty {
                return trimmedInferred
            }
        }
        if let rawReason = cooldown?.reason?.trimmingCharacters(in: .whitespacesAndNewlines),
           !rawReason.isEmpty {
            return rawReason
        }
        if let rawKind = cooldown?.kind?.trimmingCharacters(in: .whitespacesAndNewlines),
           !rawKind.isEmpty {
            switch rawKind.lowercased() {
            case "weekly":
                return "Weekly limit"
            case "5h":
                return "5h limit"
            case "manual":
                return "Manual cooldown"
            default:
                return rawKind.capitalized
            }
        }
        if let trimmedInferred = inferredCooldownReason?.trimmingCharacters(in: .whitespacesAndNewlines),
           !trimmedInferred.isEmpty {
            return trimmedInferred
        }
        return nil
    }

    public func effectiveCooldown(combining usage: AccountUsageSummary?) -> (until: Date?, reason: String?) {
        let profileUntil = effectiveCooldownUntil
        let usageUntil = usage?.inferredCooldownUntil
        switch (profileUntil, usageUntil) {
        case let (p?, u?):
            if u > p {
                return (u, usage?.inferredCooldownReason ?? cooldownReason)
            }
            return (p, cooldownReason ?? usage?.inferredCooldownReason)
        case let (p?, nil):
            return (p, cooldownReason)
        case let (nil, u?):
            return (u, usage?.inferredCooldownReason)
        case (nil, nil):
            return (nil, nil)
        }
    }

    public func availabilityState(
        verification: AccountVerificationState,
        usage: AccountUsageSummary? = nil,
        treatExhaustedWindowAsCooldown: Bool = false,
        now: Date = Date()
    ) -> ProfileAvailabilityState {
        let merged = effectiveCooldown(combining: usage)
        return ProfileAvailabilityState.resolve(
            isActive: isActive,
            enabled: enabled,
            authKind: authKind,
            verification: verification,
            effectiveCooldownUntil: merged.until,
            cooldownReason: merged.reason,
            usageWindowResetAt: usage?.windowResetAt,
            treatExhaustedWindowAsCooldown: treatExhaustedWindowAsCooldown && (usage?.loadFraction ?? 0) >= 1.0,
            now: now
        )
    }

    public func withIndex(_ newIndex: Int) -> AccountProfile {
        AccountProfile(
            name: name,
            configDir: configDir,
            createdAt: createdAt,
            isActive: isActive,
            index: newIndex,
            authKind: authKind,
            storageKind: storageKind,
            label: label,
            priority: priority,
            enabled: enabled,
            schedule: schedule,
            cooldown: cooldown,
            lastUsedAt: lastUsedAt,
            inferredCooldownUntil: inferredCooldownUntil,
            inferredCooldownReason: inferredCooldownReason
        )
    }

    public init(
        name: String,
        configDir: URL,
        createdAt: Date?,
        isActive: Bool,
        index: Int,
        authKind: ProfileAuthKind = .oauth,
        storageKind: ProfileStorageKind = .managed,
        label: String? = nil,
        priority: Int = 0,
        enabled: Bool = true,
        schedule: ProfileSchedule? = nil,
        cooldown: ProfileCooldown? = nil,
        lastUsedAt: Date? = nil,
        inferredCooldownUntil: Date? = nil,
        inferredCooldownReason: String? = nil
    ) {
        self.name = name
        self.configDir = configDir
        self.createdAt = createdAt
        self.isActive = isActive
        self.index = index
        self.authKind = authKind
        self.storageKind = storageKind
        self.label = label
        self.priority = priority
        self.enabled = enabled
        self.schedule = schedule
        self.cooldown = cooldown
        self.lastUsedAt = lastUsedAt
        self.inferredCooldownUntil = inferredCooldownUntil
        self.inferredCooldownReason = inferredCooldownReason
    }
}

public struct ClaudeAccountStateFile: Sendable, Equatable {
    public let version: Int
    public let active: String?
    public let realClaude: URL?
    public let timezone: String?
    public let profiles: [AccountProfile]
    public let handoffs: [String: ProfileHandoffSpec]

    public init(
        version: Int,
        active: String?,
        realClaude: URL?,
        profiles: [AccountProfile],
        timezone: String? = nil,
        handoffs: [String: ProfileHandoffSpec] = [:]
    ) {
        self.version = version
        self.active = active
        self.realClaude = realClaude
        self.timezone = timezone
        self.profiles = profiles
        self.handoffs = handoffs
    }
}

public struct CLIStatusProfile: Sendable, Equatable {
    public let name: String
    public let isActive: Bool
    public let enabled: Bool
    public let readiness: String?
    public let label: String?
    public let priority: Int
    public let configDir: URL?
    public let cooldownUntil: Date?
    public let cooldownReason: String?
    public let cooldownSource: String?

    public init(
        name: String,
        isActive: Bool,
        enabled: Bool = true,
        readiness: String? = nil,
        label: String? = nil,
        priority: Int = 0,
        configDir: URL? = nil,
        cooldownUntil: Date? = nil,
        cooldownReason: String? = nil,
        cooldownSource: String? = nil
    ) {
        self.name = name
        self.isActive = isActive
        self.enabled = enabled
        self.readiness = readiness
        self.label = label
        self.priority = priority
        self.configDir = configDir
        self.cooldownUntil = cooldownUntil
        self.cooldownReason = cooldownReason
        self.cooldownSource = cooldownSource
    }
}

public struct CLIStatusReport: Sendable, Equatable {
    public let active: String?
    public let recommended: String?
    public let nextAvailableAt: Date?
    public let profiles: [CLIStatusProfile]

    public init(
        active: String?,
        recommended: String?,
        nextAvailableAt: Date?,
        profiles: [CLIStatusProfile]
    ) {
        self.active = active
        self.recommended = recommended
        self.nextAvailableAt = nextAvailableAt
        self.profiles = profiles
    }
}

public struct CLIFailoverResult: Sendable, Equatable {
    public let from: String?
    public let to: String?
    public let cooldownUntil: Date?
    public let nextAvailableAt: Date?

    public init(
        from: String?,
        to: String?,
        cooldownUntil: Date?,
        nextAvailableAt: Date?
    ) {
        self.from = from
        self.to = to
        self.cooldownUntil = cooldownUntil
        self.nextAvailableAt = nextAvailableAt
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

public struct ProfileDiagnostics: Sendable, Equatable {
    public let profileName: String
    public let lastUpdateFailed: Bool
    public let lastUpdateOutcome: String?
    public let lastUpdateStatus: String?
    public let lastUpdateVersionFrom: String?
    public let lastUpdateTimestamp: String?
    public let remoteControlAtStartupEnabled: Bool
    public let isSettingsSymlinked: Bool

    public init(
        profileName: String,
        lastUpdateFailed: Bool = false,
        lastUpdateOutcome: String? = nil,
        lastUpdateStatus: String? = nil,
        lastUpdateVersionFrom: String? = nil,
        lastUpdateTimestamp: String? = nil,
        remoteControlAtStartupEnabled: Bool = false,
        isSettingsSymlinked: Bool = false
    ) {
        self.profileName = profileName
        self.lastUpdateFailed = lastUpdateFailed
        self.lastUpdateOutcome = lastUpdateOutcome
        self.lastUpdateStatus = lastUpdateStatus
        self.lastUpdateVersionFrom = lastUpdateVersionFrom
        self.lastUpdateTimestamp = lastUpdateTimestamp
        self.remoteControlAtStartupEnabled = remoteControlAtStartupEnabled
        self.isSettingsSymlinked = isSettingsSymlinked
    }
}

public enum ConfigItemLinkState: String, Sendable, Equatable {
    case notPresent
    case managedSymlink
    case independentCopy
    case otherSymlink

    public var displayName: String {
        switch self {
        case .notPresent:
            return "Not Present"
        case .managedSymlink:
            return "Managed Symlink"
        case .independentCopy:
            return "Independent Copy"
        case .otherSymlink:
            return "External Symlink"
        }
    }
}
