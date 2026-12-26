import Foundation

/// Aggregates offline local usage statistics from Claude Code transcript files.
///
/// Only reads `<configDir>/stats-cache.json` and non-hidden, non-symlink `.jsonl`
/// transcripts under `<configDir>/projects/`. Never parses message bodies or credentials.
public actor LocalUsageService {
    private struct ParsedTranscriptRecord {
        let timestamp: TimeInterval
        let tokens: Int
        let isTurnWithUsage: Bool
        let sessionId: String?
        let cwd: String?
        let gitBranch: String?
        let model: String?
        let rateLimitResetAt: TimeInterval?
        let rateLimitReason: String?
    }

    private struct CachedFileUsage {
        let modTime: TimeInterval
        let fileSize: UInt64
        let records: [ParsedTranscriptRecord]
    }

    private struct StatsCacheSummary {
        let totalSessions: Int
        let totalMessages: Int
        let lastDailyActivityDate: Date?
        let turns7dFallback: Int
        let tokens7dFallback: Int
        let modelUsageTokens: [String: Int]
        let dailyModelTokens: [String: Int]

        static let empty = StatsCacheSummary(
            totalSessions: 0,
            totalMessages: 0,
            lastDailyActivityDate: nil,
            turns7dFallback: 0,
            tokens7dFallback: 0,
            modelUsageTokens: [:],
            dailyModelTokens: [:]
        )
    }

    private struct StatsCachePayload: Decodable {
        struct DailyActivityEntry: Decodable {
            let date: String?
            let messageCount: Int?
            let sessionCount: Int?
        }

        struct DailyModelTokensEntry: Decodable {
            let date: String?
            let tokensByModel: [String: Int]?
        }

        struct ModelUsageEntry: Decodable {
            let inputTokens: Int?
            let outputTokens: Int?
            let cacheReadInputTokens: Int?
            let cacheCreationInputTokens: Int?

            var totalTokens: Int {
                max(0, inputTokens ?? 0)
                    + max(0, outputTokens ?? 0)
                    + max(0, cacheReadInputTokens ?? 0)
                    + max(0, cacheCreationInputTokens ?? 0)
            }
        }

        let totalSessions: Int?
        let totalMessages: Int?
        let dailyActivity: [DailyActivityEntry]?
        let dailyModelTokens: [DailyModelTokensEntry]?
        let modelUsage: [String: ModelUsageEntry]?
    }

    private struct TranscriptUsageLine: Decodable {
        struct Message: Decodable {
            struct Usage: Decodable {
                let inputTokens: Int?
                let outputTokens: Int?
                let cacheCreationInputTokens: Int?
                let cacheReadInputTokens: Int?

                enum CodingKeys: String, CodingKey {
                    case inputTokens = "input_tokens"
                    case outputTokens = "output_tokens"
                    case cacheCreationInputTokens = "cache_creation_input_tokens"
                    case cacheReadInputTokens = "cache_read_input_tokens"
                }

                var totalTokens: Int {
                    max(0, inputTokens ?? 0)
                        + max(0, outputTokens ?? 0)
                        + max(0, cacheCreationInputTokens ?? 0)
                        + max(0, cacheReadInputTokens ?? 0)
                }
            }

            let model: String?
            let usage: Usage?
        }

        let timestamp: String?
        let sessionId: String?
        let cwd: String?
        let gitBranch: String?
        let message: Message?
    }

    private struct SyntheticRateLimitLine: Decodable {
        struct Message: Decodable {
            struct ContentBlock: Decodable {
                let type: String?
                let text: String?
            }

            let content: [ContentBlock]?
        }

        let timestamp: String?
        let error: String?
        let isApiErrorMessage: Bool?
        let message: Message?
    }

    private struct SessionAccumulator {
        let sessionId: String
        var cwd: String?
        var gitBranch: String?
        var modelName: String?
        var lastActiveAt: TimeInterval
        var usageTurns: Int
        var totalLines: Int
    }

    private static let maxTailBytes: UInt64 = 2_097_152
    private static let maxRecentDirectFiles = 8
    private static let maxRecentSessions = 5
    private static let maxCachedFiles = 256
    private static let seconds5h: TimeInterval = 5 * 3600
    private static let seconds24h: TimeInterval = 86_400
    private static let seconds7d: TimeInterval = 7 * 86_400
    private static let usageNeedle = Data("\"usage\"".utf8)
    private static let sessionIdNeedle = Data("\"sessionId\"".utf8)
    private static let rateLimitNeedle = Data("\"rate_limit\"".utf8)

    private var fileCache: [String: CachedFileUsage] = [:]
    private let timestampParsers = TimestampParsers()
    private let statsDateFormatter: DateFormatter
    private let statsISOFormatter: ISO8601DateFormatter
    private let jsonDecoder = JSONDecoder()

    public init() {
        let dateFormatter = DateFormatter()
        dateFormatter.locale = Locale(identifier: "en_US_POSIX")
        dateFormatter.timeZone = TimeZone(secondsFromGMT: 0)
        dateFormatter.dateFormat = "yyyy-MM-dd"
        self.statsDateFormatter = dateFormatter

        let isoFormatter = ISO8601DateFormatter()
        isoFormatter.formatOptions = [.withInternetDateTime]
        self.statsISOFormatter = isoFormatter
    }

    public func summarizeUsage(
        configDir: URL,
        planTier: String? = nil,
        now: Date = Date()
    ) -> AccountUsageSummary {
        let nowTime = now.timeIntervalSince1970
        let cutoff5h = nowTime - Self.seconds5h
        let cutoff24h = nowTime - Self.seconds24h
        let cutoff7d = nowTime - Self.seconds7d
        let cutoff7dDate = Date(timeIntervalSince1970: cutoff7d)

        let stats = readStatsCache(in: configDir, cutoff7d: cutoff7d, nowTime: nowTime)

        let candidateFiles = collectRecentTranscriptFiles(
            in: configDir,
            cutoffDate: cutoff7dDate
        )
        pruneStaleCacheEntries(for: configDir, keeping: Set(candidateFiles.map(\.url.path)))

        var turns5h = 0
        var tokens5h = 0
        var turns24h = 0
        var tokens24h = 0
        var transcriptTurns7d = 0
        var transcriptTokens7d = 0
        var earliest5hTimestamp: TimeInterval?
        var latest24hTimestamp: TimeInterval?
        var latest7dTimestamp: TimeInterval?
        var inferredCooldownUntil: TimeInterval?
        var inferredCooldownReason: String?

        var recentModelTotals: [String: (tokens: Int, turns: Int)] = [:]
        var fallbackModelTotals: [String: (tokens: Int, turns: Int)] = [:]
        var sessionAccumulators: [String: SessionAccumulator] = [:]
        var distinctSessionIds: Set<String> = []

        for file in candidateFiles {
            let records = recordsForTranscriptFile(
                url: file.url,
                modTime: file.modTime,
                fileSize: file.fileSize
            )

            for record in records {
                if let resetAt = record.rateLimitResetAt, resetAt > nowTime {
                    if inferredCooldownUntil == nil || resetAt > inferredCooldownUntil! {
                        inferredCooldownUntil = resetAt
                        inferredCooldownReason = record.rateLimitReason
                    }
                }
                if let sessionId = record.sessionId,
                   RecentClaudeSession.isValidSessionIdentifier(sessionId) {
                    distinctSessionIds.insert(sessionId)
                    if var acc = sessionAccumulators[sessionId] {
                        if record.isTurnWithUsage {
                            acc.usageTurns += 1
                        }
                        acc.totalLines += 1
                        if record.timestamp >= acc.lastActiveAt {
                            acc.lastActiveAt = record.timestamp
                            if let cwd = record.cwd { acc.cwd = cwd }
                            if let branch = record.gitBranch { acc.gitBranch = branch }
                            if let model = record.model { acc.modelName = model }
                        } else {
                            if acc.cwd == nil, let cwd = record.cwd { acc.cwd = cwd }
                            if acc.gitBranch == nil, let branch = record.gitBranch { acc.gitBranch = branch }
                            if acc.modelName == nil, let model = record.model { acc.modelName = model }
                        }
                        sessionAccumulators[sessionId] = acc
                    } else {
                        sessionAccumulators[sessionId] = SessionAccumulator(
                            sessionId: sessionId,
                            cwd: record.cwd,
                            gitBranch: record.gitBranch,
                            modelName: record.model,
                            lastActiveAt: record.timestamp,
                            usageTurns: record.isTurnWithUsage ? 1 : 0,
                            totalLines: 1
                        )
                    }
                }

                guard record.isTurnWithUsage else {
                    continue
                }

                if let model = record.model {
                    let existing = fallbackModelTotals[model] ?? (0, 0)
                    fallbackModelTotals[model] = (existing.tokens + record.tokens, existing.turns + 1)
                }

                guard record.timestamp >= cutoff7d else {
                    continue
                }

                transcriptTurns7d += 1
                transcriptTokens7d += record.tokens
                if let currentLatest7d = latest7dTimestamp {
                    if record.timestamp > currentLatest7d {
                        latest7dTimestamp = record.timestamp
                    }
                } else {
                    latest7dTimestamp = record.timestamp
                }

                if let model = record.model {
                    let existing = recentModelTotals[model] ?? (0, 0)
                    recentModelTotals[model] = (existing.tokens + record.tokens, existing.turns + 1)
                }

                if record.timestamp >= cutoff24h {
                    turns24h += 1
                    tokens24h += record.tokens
                    if let currentLatest = latest24hTimestamp {
                        if record.timestamp > currentLatest {
                            latest24hTimestamp = record.timestamp
                        }
                    } else {
                        latest24hTimestamp = record.timestamp
                    }

                    if record.timestamp >= cutoff5h {
                        turns5h += 1
                        tokens5h += record.tokens
                        if let currentEarliest = earliest5hTimestamp {
                            if record.timestamp < currentEarliest {
                                earliest5hTimestamp = record.timestamp
                            }
                        } else {
                            earliest5hTimestamp = record.timestamp
                        }
                    }
                }
            }
        }

        let windowResetAt: Date? = {
            guard turns5h > 0, let earliest5hTimestamp else {
                return nil
            }
            return Date(timeIntervalSince1970: earliest5hTimestamp + Self.seconds5h)
        }()

        let lastActiveAt: Date? = {
            if let latest24hTimestamp {
                return Date(timeIntervalSince1970: latest24hTimestamp)
            }
            if let latest7dTimestamp {
                return Date(timeIntervalSince1970: latest7dTimestamp)
            }
            return stats.lastDailyActivityDate
        }()

        let (turnBudget, tokenBudget) = Self.budgets(for: planTier)
        let rawFraction = max(Double(turns5h) / turnBudget, Double(tokens5h) / tokenBudget)
        let loadFraction = min(1.0, max(0.0, rawFraction))

        let loadLevel: UsageLoadLevel
        if turns5h == 0 {
            loadLevel = .fresh
        } else if loadFraction < 0.35 {
            loadLevel = .light
        } else if loadFraction < 0.75 {
            loadLevel = .moderate
        } else {
            loadLevel = .heavy
        }

        let turns7d = transcriptTurns7d > 0 ? transcriptTurns7d : stats.turns7dFallback
        let tokens7d = transcriptTokens7d > 0 ? transcriptTokens7d : stats.tokens7dFallback
        let totalSessions = max(stats.totalSessions, distinctSessionIds.count)

        let topModelName = Self.resolveTopModelName(
            recentModelTotals: recentModelTotals,
            statsModelUsage: stats.modelUsageTokens,
            statsDailyModelTokens: stats.dailyModelTokens,
            fallbackModelTotals: fallbackModelTotals
        )

        let recentSessions: [RecentClaudeSession] = sessionAccumulators.values
            .compactMap { acc -> RecentClaudeSession? in
                guard let cwd = acc.cwd?.trimmingCharacters(in: .whitespacesAndNewlines),
                      !cwd.isEmpty else {
                    return nil
                }
                let leaf = URL(fileURLWithPath: cwd, isDirectory: true).lastPathComponent
                let projectName = leaf.isEmpty ? cwd : leaf
                return RecentClaudeSession(
                    sessionId: acc.sessionId,
                    workingDirectoryPath: cwd,
                    projectName: projectName,
                    gitBranch: acc.gitBranch,
                    modelName: acc.modelName,
                    lastActiveAt: Date(timeIntervalSince1970: acc.lastActiveAt),
                    turnCount: acc.usageTurns > 0 ? acc.usageTurns : max(1, acc.totalLines)
                )
            }
            .sorted { lhs, rhs in
                if lhs.lastActiveAt != rhs.lastActiveAt {
                    return lhs.lastActiveAt > rhs.lastActiveAt
                }
                return lhs.sessionId < rhs.sessionId
            }

        return AccountUsageSummary(
            turns5h: turns5h,
            tokens5h: tokens5h,
            turns24h: turns24h,
            tokens24h: tokens24h,
            totalHistoricalMessages: stats.totalMessages,
            windowResetAt: windowResetAt,
            lastActiveAt: lastActiveAt,
            loadFraction: loadFraction,
            loadLevel: loadLevel,
            computedAt: now,
            turns7d: turns7d,
            tokens7d: tokens7d,
            totalSessions: totalSessions,
            topModelName: topModelName,
            recentSessions: Array(recentSessions.prefix(Self.maxRecentSessions)),
            inferredCooldownUntil: inferredCooldownUntil.map { Date(timeIntervalSince1970: $0) },
            inferredCooldownReason: inferredCooldownUntil != nil ? inferredCooldownReason : nil
        )
    }

    // MARK: - Private Helpers

    private static func resolveTopModelName(
        recentModelTotals: [String: (tokens: Int, turns: Int)],
        statsModelUsage: [String: Int],
        statsDailyModelTokens: [String: Int],
        fallbackModelTotals: [String: (tokens: Int, turns: Int)]
    ) -> String? {
        if let bestRecent = recentModelTotals.max(by: { lhs, rhs in
            if lhs.value.tokens != rhs.value.tokens {
                return lhs.value.tokens < rhs.value.tokens
            }
            if lhs.value.turns != rhs.value.turns {
                return lhs.value.turns < rhs.value.turns
            }
            return lhs.key > rhs.key
        }) {
            return bestRecent.key
        }

        if let bestStatsUsage = statsModelUsage.max(by: { lhs, rhs in
            lhs.value != rhs.value ? lhs.value < rhs.value : lhs.key > rhs.key
        }) {
            return bestStatsUsage.key
        }

        if let bestDailyModel = statsDailyModelTokens.max(by: { lhs, rhs in
            lhs.value != rhs.value ? lhs.value < rhs.value : lhs.key > rhs.key
        }) {
            return bestDailyModel.key
        }

        if let bestFallback = fallbackModelTotals.max(by: { lhs, rhs in
            if lhs.value.tokens != rhs.value.tokens {
                return lhs.value.tokens < rhs.value.tokens
            }
            if lhs.value.turns != rhs.value.turns {
                return lhs.value.turns < rhs.value.turns
            }
            return lhs.key > rhs.key
        }) {
            return bestFallback.key
        }

        return nil
    }

    private func readStatsCache(
        in configDir: URL,
        cutoff7d: TimeInterval,
        nowTime: TimeInterval
    ) -> StatsCacheSummary {
        let statsURL = configDir.appendingPathComponent("stats-cache.json", isDirectory: false)
        guard isNonSymlinkRegularFile(at: statsURL),
              let data = try? Data(contentsOf: statsURL),
              let payload = try? jsonDecoder.decode(StatsCachePayload.self, from: data) else {
            return .empty
        }

        let totalSessions = max(0, payload.totalSessions ?? 0)
        let totalMessages = max(0, payload.totalMessages ?? 0)

        let windowStart = cutoff7d - Self.seconds24h
        let windowEnd = nowTime + Self.seconds24h

        var lastDate: Date?
        var turns7dFallback = 0
        if let entries = payload.dailyActivity {
            for entry in entries {
                guard let parsed = parseStatsDate(entry.date) else {
                    continue
                }
                if let current = lastDate {
                    if parsed > current {
                        lastDate = parsed
                    }
                } else {
                    lastDate = parsed
                }
                let t = parsed.timeIntervalSince1970
                if t >= windowStart && t <= windowEnd {
                    turns7dFallback += max(0, entry.messageCount ?? 0)
                }
            }
        }

        var tokens7dFallback = 0
        var dailyModelTokens: [String: Int] = [:]
        if let modelEntries = payload.dailyModelTokens {
            for entry in modelEntries {
                let parsed = parseStatsDate(entry.date)
                let inWindow = parsed.map {
                    let t = $0.timeIntervalSince1970
                    return t >= windowStart && t <= windowEnd
                } ?? false

                if let tokensByModel = entry.tokensByModel {
                    for (modelKey, count) in tokensByModel {
                        let clamped = max(0, count)
                        if inWindow {
                            tokens7dFallback += clamped
                        }
                        if let normalizedModel = Self.sanitizedModelName(modelKey) {
                            dailyModelTokens[normalizedModel, default: 0] += clamped
                        }
                    }
                }
            }
        }

        var modelUsageTokens: [String: Int] = [:]
        if let modelUsage = payload.modelUsage {
            for (modelKey, usage) in modelUsage {
                guard let normalizedModel = Self.sanitizedModelName(modelKey) else { continue }
                let total = usage.totalTokens
                if total > 0 {
                    modelUsageTokens[normalizedModel, default: 0] += total
                }
            }
        }

        return StatsCacheSummary(
            totalSessions: totalSessions,
            totalMessages: totalMessages,
            lastDailyActivityDate: lastDate,
            turns7dFallback: turns7dFallback,
            tokens7dFallback: tokens7dFallback,
            modelUsageTokens: modelUsageTokens,
            dailyModelTokens: dailyModelTokens
        )
    }

    private func parseStatsDate(_ rawDate: String?) -> Date? {
        guard let raw = rawDate?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty else {
            return nil
        }
        return statsDateFormatter.date(from: raw) ?? statsISOFormatter.date(from: raw)
    }

    private func pruneStaleCacheEntries(for configDir: URL, keeping activePaths: Set<String>) {
        let prefix = configDir.path.hasSuffix("/") ? configDir.path : configDir.path + "/"
        for key in Array(fileCache.keys) {
            if key.hasPrefix(prefix), !activePaths.contains(key) {
                fileCache.removeValue(forKey: key)
            }
        }
        if fileCache.count > Self.maxCachedFiles {
            let sortedByAge = fileCache.sorted { $0.value.modTime < $1.value.modTime }
            let overflow = fileCache.count - Self.maxCachedFiles
            for entry in sortedByAge.prefix(overflow) where !activePaths.contains(entry.key) {
                fileCache.removeValue(forKey: entry.key)
            }
        }
    }

    private struct TranscriptFileCandidate {
        let url: URL
        let modTime: TimeInterval
        let fileSize: UInt64
    }

    private func collectRecentTranscriptFiles(
        in configDir: URL,
        cutoffDate: Date
    ) -> [TranscriptFileCandidate] {
        let fm = FileManager.default
        let projectsURL = configDir.appendingPathComponent("projects", isDirectory: true)
        guard isNonSymlinkDirectory(at: projectsURL) else {
            return []
        }

        let resourceKeys: Set<URLResourceKey> = [
            .contentModificationDateKey,
            .fileSizeKey,
            .isDirectoryKey,
            .isRegularFileKey,
            .isSymbolicLinkKey
        ]

        guard let projectEntries = try? fm.contentsOfDirectory(
            at: projectsURL,
            includingPropertiesForKeys: Array(resourceKeys),
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }

        var allDirectFiles: [TranscriptFileCandidate] = []
        var recentSubagentFiles: [TranscriptFileCandidate] = []

        for projectURL in projectEntries {
            let projectName = projectURL.lastPathComponent
            guard !projectName.hasPrefix("."),
                  let projectValues = try? projectURL.resourceValues(forKeys: resourceKeys),
                  projectValues.isDirectory == true,
                  projectValues.isSymbolicLink != true,
                  isNonSymlinkDirectory(at: projectURL) else {
                continue
            }

            guard let sessionEntries = try? fm.contentsOfDirectory(
                at: projectURL,
                includingPropertiesForKeys: Array(resourceKeys),
                options: [.skipsHiddenFiles]
            ) else {
                continue
            }

            for entryURL in sessionEntries {
                let entryName = entryURL.lastPathComponent
                guard !entryName.hasPrefix("."),
                      let values = try? entryURL.resourceValues(forKeys: resourceKeys),
                      values.isSymbolicLink != true else {
                    continue
                }

                if values.isRegularFile == true,
                   entryURL.pathExtension == "jsonl",
                   let modDate = values.contentModificationDate,
                   isNonSymlinkRegularFile(at: entryURL) {
                    let size = UInt64(max(0, values.fileSize ?? 0))
                    allDirectFiles.append(
                        TranscriptFileCandidate(
                            url: entryURL,
                            modTime: modDate.timeIntervalSince1970,
                            fileSize: size
                        )
                    )
                } else if values.isDirectory == true,
                          isNonSymlinkDirectory(at: entryURL) {
                    let subagentsURL = entryURL.appendingPathComponent("subagents", isDirectory: true)
                    guard isNonSymlinkDirectory(at: subagentsURL),
                          let subValues = try? subagentsURL.resourceValues(forKeys: [.contentModificationDateKey, .isDirectoryKey, .isSymbolicLinkKey]),
                          subValues.isDirectory == true,
                          subValues.isSymbolicLink != true,
                          let subModDate = subValues.contentModificationDate,
                          subModDate >= cutoffDate else {
                        continue
                    }

                    guard let subagentFiles = try? fm.contentsOfDirectory(
                        at: subagentsURL,
                        includingPropertiesForKeys: Array(resourceKeys),
                        options: [.skipsHiddenFiles]
                    ) else {
                        continue
                    }

                    for subFileURL in subagentFiles {
                        let subName = subFileURL.lastPathComponent
                        guard !subName.hasPrefix("."),
                              subFileURL.pathExtension == "jsonl",
                              let subFileValues = try? subFileURL.resourceValues(forKeys: resourceKeys),
                              subFileValues.isSymbolicLink != true,
                              subFileValues.isRegularFile == true,
                              let modDate = subFileValues.contentModificationDate,
                              modDate >= cutoffDate,
                              isNonSymlinkRegularFile(at: subFileURL) else {
                            continue
                        }
                        let size = UInt64(max(0, subFileValues.fileSize ?? 0))
                        recentSubagentFiles.append(
                            TranscriptFileCandidate(
                                url: subFileURL,
                                modTime: modDate.timeIntervalSince1970,
                                fileSize: size
                            )
                        )
                    }
                }
            }
        }

        let cutoffTime = cutoffDate.timeIntervalSince1970
        let sortedDirectByMtime = allDirectFiles.sorted { $0.modTime > $1.modTime }
        let topRecentDirect = sortedDirectByMtime.prefix(Self.maxRecentDirectFiles)

        var selectedByPath: [String: TranscriptFileCandidate] = [:]
        for candidate in allDirectFiles where candidate.modTime >= cutoffTime {
            selectedByPath[candidate.url.path] = candidate
        }
        for candidate in topRecentDirect {
            selectedByPath[candidate.url.path] = candidate
        }
        for candidate in recentSubagentFiles {
            selectedByPath[candidate.url.path] = candidate
        }

        return Array(selectedByPath.values)
    }

    private func recordsForTranscriptFile(
        url: URL,
        modTime: TimeInterval,
        fileSize: UInt64
    ) -> [ParsedTranscriptRecord] {
        let key = url.path
        if let cached = fileCache[key],
           cached.modTime == modTime,
           cached.fileSize == fileSize {
            return cached.records
        }

        let records = parseTranscriptFile(url: url, fileSize: fileSize)
        fileCache[key] = CachedFileUsage(
            modTime: modTime,
            fileSize: fileSize,
            records: records
        )
        return records
    }

    private func parseTranscriptFile(
        url: URL,
        fileSize: UInt64
    ) -> [ParsedTranscriptRecord] {
        guard isNonSymlinkRegularFile(at: url),
              let handle = try? FileHandle(forReadingFrom: url) else {
            return []
        }
        defer { try? handle.close() }

        let rawData: Data
        do {
            if fileSize > Self.maxTailBytes {
                let offset = fileSize - Self.maxTailBytes
                try handle.seek(toOffset: offset)
                let tailData = try handle.readToEnd() ?? Data()
                guard let firstNewlineIndex = tailData.firstIndex(of: 0x0A) else {
                    return []
                }
                let nextIndex = tailData.index(after: firstNewlineIndex)
                rawData = tailData.subdata(in: nextIndex..<tailData.endIndex)
            } else {
                rawData = try handle.readToEnd() ?? Data()
            }
        } catch {
            return []
        }

        guard !rawData.isEmpty else {
            return []
        }

        var records: [ParsedTranscriptRecord] = []

        var lineStart = rawData.startIndex
        while lineStart < rawData.endIndex {
            let lineEnd = rawData[lineStart...].firstIndex(of: 0x0A) ?? rawData.endIndex
            var sliceEnd = lineEnd
            if sliceEnd > lineStart, rawData[rawData.index(before: sliceEnd)] == 0x0D {
                sliceEnd = rawData.index(before: sliceEnd)
            }

            if sliceEnd > lineStart {
                let lineData = rawData[lineStart..<sliceEnd]
                let hasUsage = lineData.range(of: Self.usageNeedle) != nil
                let hasSessionId = lineData.range(of: Self.sessionIdNeedle) != nil
                let hasRateLimit = lineData.range(of: Self.rateLimitNeedle) != nil
                if (hasUsage || hasSessionId || hasRateLimit) {
                    let lineBytes = Data(lineData)
                    let parsed = (hasUsage || hasSessionId)
                        ? (try? jsonDecoder.decode(TranscriptUsageLine.self, from: lineBytes))
                        : nil
                    let rateLimitParsed = hasRateLimit
                        ? (try? jsonDecoder.decode(SyntheticRateLimitLine.self, from: lineBytes))
                        : nil

                    if let rawTimestamp = parsed?.timestamp ?? rateLimitParsed?.timestamp,
                       let date = timestampParsers.parse(rawTimestamp) {
                        let usage = parsed?.message?.usage
                        let cleanSessionId = parsed?.sessionId?.trimmingCharacters(in: .whitespacesAndNewlines)
                        let cleanCwd = parsed?.cwd?.trimmingCharacters(in: .whitespacesAndNewlines)
                        let cleanBranch = parsed?.gitBranch?.trimmingCharacters(in: .whitespacesAndNewlines)
                        let cleanModel = Self.sanitizedModelName(parsed?.message?.model)

                        var rateLimitResetAt: TimeInterval?
                        var rateLimitReason: String?
                        if let rateLimitParsed, rateLimitParsed.error == "rate_limit" {
                            // Only inspect synthetic Claude Code rate-limit error metadata; never parse conversation content.
                            if let blocks = rateLimitParsed.message?.content {
                                for block in blocks {
                                    if let text = block.text,
                                       let parsedLimit = Self.parseSyntheticRateLimitReset(text: text, recordedAt: date) {
                                        rateLimitResetAt = parsedLimit.resetAt.timeIntervalSince1970
                                        rateLimitReason = parsedLimit.reason
                                        break
                                    }
                                }
                            }
                        }

                        if usage != nil || (cleanSessionId?.isEmpty == false) || rateLimitResetAt != nil {
                            records.append(
                                ParsedTranscriptRecord(
                                    timestamp: date.timeIntervalSince1970,
                                    tokens: usage?.totalTokens ?? 0,
                                    isTurnWithUsage: usage != nil,
                                    sessionId: (cleanSessionId?.isEmpty == false) ? cleanSessionId : nil,
                                    cwd: (cleanCwd?.isEmpty == false) ? cleanCwd : nil,
                                    gitBranch: (cleanBranch?.isEmpty == false) ? cleanBranch : nil,
                                    model: cleanModel,
                                    rateLimitResetAt: rateLimitResetAt,
                                    rateLimitReason: rateLimitReason
                                )
                            )
                        }
                    }
                }
            }

            if lineEnd == rawData.endIndex {
                break
            }
            lineStart = rawData.index(after: lineEnd)
        }

        return records
    }

    /// Parses Claude Code synthetic `rate_limit` reset messages such as:
    /// - `"You've hit your weekly limit · resets Oct 12 at 5pm (UTC)"`
    /// - `"You've hit your 5-hour limit · resets 3:30pm (America/Los_Angeles)"`
    /// - `"You've hit your limit · resets 17:00 (Asia/Riyadh)"`
    public static func parseSyntheticRateLimitReset(
        text: String,
        recordedAt: Date
    ) -> (resetAt: Date, reason: String)? {
        let lower = text.lowercased()
        guard let resetsRange = lower.range(of: "resets ") else {
            return nil
        }

        let reason: String
        if lower.contains("weekly") {
            reason = "Weekly limit"
        } else if lower.contains("5-hour") || lower.contains("5 hour") {
            reason = "5h limit"
        } else {
            reason = "Rate limit"
        }

        let afterResets = String(text[resetsRange.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !afterResets.isEmpty else { return nil }

        // Extract optional trailing "(IANA_TZ)"
        var tz = TimeZone(secondsFromGMT: 0) ?? TimeZone.current
        var spec = afterResets
        if let openParen = afterResets.lastIndex(of: "("),
           let closeParen = afterResets.lastIndex(of: ")"),
           openParen < closeParen {
            let tzName = String(afterResets[afterResets.index(after: openParen)..<closeParen])
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if let resolvedTZ = TimeZone(identifier: tzName) {
                tz = resolvedTZ
            }
            spec = String(afterResets[..<openParen]).trimmingCharacters(in: .whitespacesAndNewlines)
        }

        // Handle relative duration form e.g. "in 2h 30m" / "in 45m"
        if spec.lowercased().hasPrefix("in ") {
            let rel = String(spec.dropFirst(3)).trimmingCharacters(in: .whitespacesAndNewlines)
            if let seconds = parseRelativeResetSeconds(rel), seconds > 0 {
                return (recordedAt.addingTimeInterval(seconds), reason)
            }
        }

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = tz
        let anchorComponents = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second, .weekday], from: recordedAt)
        guard let anchorYear = anchorComponents.year,
              let anchorMonth = anchorComponents.month,
              let anchorDay = anchorComponents.day else {
            return nil
        }

        let normalized = spec
            .replacingOccurrences(of: ",", with: " ")
            .replacingOccurrences(of: " at ", with: " ", options: .caseInsensitive)
            .split(whereSeparator: \.isWhitespace)
            .map(String.init)
        guard !normalized.isEmpty else { return nil }

        // Case 1: Time-only e.g. ["5pm"] or ["3:30", "pm"] or ["17:00"]
        if let timeOnly = parseClockTokens(normalized) {
            var comps = DateComponents()
            comps.timeZone = tz
            comps.year = anchorYear
            comps.month = anchorMonth
            comps.day = anchorDay
            comps.hour = timeOnly.hour
            comps.minute = timeOnly.minute
            comps.second = 0
            if var candidate = calendar.date(from: comps) {
                if candidate <= recordedAt {
                    candidate = calendar.date(byAdding: .day, value: 1, to: candidate) ?? candidate.addingTimeInterval(86_400)
                }
                return (candidate, reason)
            }
        }

        // Case 2: Month Day [Year] Time e.g. ["Oct", "12", "5pm"] or ["October", "12", "2026", "1:30pm"]
        if normalized.count >= 3, let monthNumber = parseMonthToken(normalized[0]) {
            let dayDigits = normalized[1].trimmingCharacters(in: CharacterSet.decimalDigits.inverted)
            if let dayNumber = Int(dayDigits), (1...31).contains(dayNumber) {
                var yearNumber = anchorYear
                var timeStartIndex = 2
                if normalized.count >= 4,
                   normalized[2].count == 4,
                   let parsedYear = Int(normalized[2]),
                   (2020...2100).contains(parsedYear) {
                    yearNumber = parsedYear
                    timeStartIndex = 3
                }
                let timeTokens = Array(normalized[timeStartIndex...])
                if let clock = parseClockTokens(timeTokens) {
                    var comps = DateComponents()
                    comps.timeZone = tz
                    comps.year = yearNumber
                    comps.month = monthNumber
                    comps.day = dayNumber
                    comps.hour = clock.hour
                    comps.minute = clock.minute
                    comps.second = 0
                    if var candidate = calendar.date(from: comps) {
                        if timeStartIndex == 2 && candidate < recordedAt.addingTimeInterval(-3600) {
                            comps.year = yearNumber + 1
                            if let nextYearCandidate = calendar.date(from: comps) {
                                candidate = nextYearCandidate
                            }
                        }
                        return (candidate, reason)
                    }
                }
            }
        }

        // Case 3: Weekday Time e.g. ["Sunday", "13:00"] or ["Mon", "5pm"]
        if normalized.count >= 2, let targetWeekday = parseWeekdayToken(normalized[0]),
           let clock = parseClockTokens(Array(normalized[1...])) {
            let currentWeekday = anchorComponents.weekday ?? 1
            var dayDelta = (targetWeekday - currentWeekday + 7) % 7
            var comps = DateComponents()
            comps.timeZone = tz
            comps.year = anchorYear
            comps.month = anchorMonth
            comps.day = anchorDay
            comps.hour = clock.hour
            comps.minute = clock.minute
            comps.second = 0
            if let baseDate = calendar.date(from: comps),
               var candidate = calendar.date(byAdding: .day, value: dayDelta, to: baseDate) {
                if candidate <= recordedAt {
                    dayDelta += 7
                    candidate = calendar.date(byAdding: .day, value: 7, to: candidate) ?? candidate.addingTimeInterval(7 * 86_400)
                }
                return (candidate, reason)
            }
        }

        return nil
    }

    private static func parseClockTokens(_ tokens: [String]) -> (hour: Int, minute: Int)? {
        guard !tokens.isEmpty, tokens.count <= 2 else { return nil }
        let joined = tokens.joined().lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
        let isPM = joined.hasSuffix("pm")
        let isAM = joined.hasSuffix("am")
        let core: String
        if isPM || isAM {
            core = String(joined.dropLast(2))
        } else {
            core = joined
        }
        guard !core.isEmpty else { return nil }

        let parts = core.split(separator: ":")
        guard parts.count == 1 || parts.count == 2,
              var hour = Int(parts[0]) else {
            return nil
        }
        let minute: Int
        if parts.count == 2 {
            guard let parsedMinute = Int(parts[1]), (0...59).contains(parsedMinute) else {
                return nil
            }
            minute = parsedMinute
        } else {
            minute = 0
        }

        if isAM || isPM {
            guard (1...12).contains(hour) else { return nil }
            if isAM {
                hour = (hour == 12) ? 0 : hour
            } else {
                hour = (hour == 12) ? 12 : hour + 12
            }
        } else {
            guard (0...23).contains(hour) else { return nil }
        }
        return (hour, minute)
    }

    private static func parseMonthToken(_ token: String) -> Int? {
        switch token.lowercased().prefix(3) {
        case "jan": return 1
        case "feb": return 2
        case "mar": return 3
        case "apr": return 4
        case "may": return 5
        case "jun": return 6
        case "jul": return 7
        case "aug": return 8
        case "sep": return 9
        case "oct": return 10
        case "nov": return 11
        case "dec": return 12
        default: return nil
        }
    }

    private static func parseWeekdayToken(_ token: String) -> Int? {
        switch token.lowercased().prefix(3) {
        case "sun": return 1
        case "mon": return 2
        case "tue": return 3
        case "wed": return 4
        case "thu": return 5
        case "fri": return 6
        case "sat": return 7
        default: return nil
        }
    }

    private static func parseRelativeResetSeconds(_ text: String) -> TimeInterval? {
        var total: TimeInterval = 0
        var matched = false
        for rawToken in text.lowercased().split(whereSeparator: \.isWhitespace) {
            let token = String(rawToken).trimmingCharacters(in: CharacterSet(charactersIn: ".,"))
            if token.hasSuffix("d"), let value = Double(token.dropLast()) {
                total += value * 86_400
                matched = true
            } else if token.hasSuffix("h"), let value = Double(token.dropLast()) {
                total += value * 3600
                matched = true
            } else if token.hasSuffix("m"), let value = Double(token.dropLast()) {
                total += value * 60
                matched = true
            } else if token.hasSuffix("s"), let value = Double(token.dropLast()) {
                total += value
                matched = true
            }
        }
        return matched ? total : nil
    }

    private static func sanitizedModelName(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.lowercased() != "<synthetic>" else {
            return nil
        }
        return trimmed
    }

    private func isNonSymlinkRegularFile(at url: URL) -> Bool {
        guard !url.lastPathComponent.hasPrefix("."),
              let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
              let type = attrs[.type] as? FileAttributeType else {
            return false
        }
        return type == .typeRegular
    }

    private func isNonSymlinkDirectory(at url: URL) -> Bool {
        guard !url.lastPathComponent.hasPrefix("."),
              let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
              let type = attrs[.type] as? FileAttributeType else {
            return false
        }
        return type == .typeDirectory
    }

    private static func budgets(for planTier: String?) -> (turns: Double, tokens: Double) {
        let normalized = planTier?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased() ?? ""

        switch normalized {
        case "max_20x", "ultra":
            return (200.0, 1_500_000_000.0)
        case "max_5x", "max":
            return (75.0, 450_000_000.0)
        default:
            return (35.0, 150_000_000.0)
        }
    }
}

private final class TimestampParsers {
    private let fractionalFormatter: ISO8601DateFormatter
    private let wholeSecondsFormatter: ISO8601DateFormatter

    init() {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        self.fractionalFormatter = fractional

        let whole = ISO8601DateFormatter()
        whole.formatOptions = [.withInternetDateTime]
        self.wholeSecondsFormatter = whole
    }

    func parse(_ raw: String) -> Date? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        return fractionalFormatter.date(from: trimmed) ?? wholeSecondsFormatter.date(from: trimmed)
    }
}
