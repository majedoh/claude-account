import Foundation

/// Aggregates offline local usage statistics from Claude Code transcript files.
///
/// Only reads `<configDir>/stats-cache.json` and non-hidden, non-symlink `.jsonl`
/// transcripts under `<configDir>/projects/`.
public actor LocalUsageService {
    private struct CachedFileUsage {
        let modTime: TimeInterval
        let fileSize: UInt64
        let records: [(timestamp: TimeInterval, tokens: Int)]
    }

    private struct StatsCachePayload: Decodable {
        struct DailyActivityEntry: Decodable {
            let date: String?
        }

        let totalMessages: Int?
        let dailyActivity: [DailyActivityEntry]?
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

            let usage: Usage?
        }

        let timestamp: String?
        let message: Message?
    }

    private static let maxTailBytes: UInt64 = 2_097_152
    private static let seconds5h: TimeInterval = 5 * 3600
    private static let seconds24h: TimeInterval = 86_400
    private static let usageNeedle = Data("\"usage\"".utf8)

    private var fileCache: [String: CachedFileUsage] = [:]

    public init() {}

    public func summarizeUsage(
        configDir: URL,
        planTier: String? = nil,
        now: Date = Date()
    ) -> AccountUsageSummary {
        let (totalHistoricalMessages, statsFallbackDate) = readStatsCache(in: configDir)

        let nowTime = now.timeIntervalSince1970
        let cutoff5h = nowTime - Self.seconds5h
        let cutoff24h = nowTime - Self.seconds24h
        let cutoff24hDate = Date(timeIntervalSince1970: cutoff24h)

        let candidateFiles = collectRecentTranscriptFiles(
            in: configDir,
            cutoffDate: cutoff24hDate
        )

        var turns5h = 0
        var tokens5h = 0
        var turns24h = 0
        var tokens24h = 0
        var earliest5hTimestamp: TimeInterval?
        var latest24hTimestamp: TimeInterval?

        let parsers = TimestampParsers()

        for file in candidateFiles {
            let records = recordsForTranscriptFile(
                url: file.url,
                modTime: file.modTime,
                fileSize: file.fileSize,
                parsers: parsers
            )

            for record in records {
                guard record.timestamp >= cutoff24h else {
                    continue
                }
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
            return statsFallbackDate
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

        return AccountUsageSummary(
            turns5h: turns5h,
            tokens5h: tokens5h,
            turns24h: turns24h,
            tokens24h: tokens24h,
            totalHistoricalMessages: totalHistoricalMessages,
            windowResetAt: windowResetAt,
            lastActiveAt: lastActiveAt,
            loadFraction: loadFraction,
            loadLevel: loadLevel,
            computedAt: now
        )
    }

    // MARK: - Private Helpers

    private func readStatsCache(in configDir: URL) -> (totalMessages: Int, lastDailyActivityDate: Date?) {
        let statsURL = configDir.appendingPathComponent("stats-cache.json", isDirectory: false)
        guard isNonSymlinkRegularFile(at: statsURL),
              let data = try? Data(contentsOf: statsURL),
              let payload = try? JSONDecoder().decode(StatsCachePayload.self, from: data) else {
            return (0, nil)
        }

        let totalMessages = max(0, payload.totalMessages ?? 0)
        let lastDate = parseLatestDailyActivityDate(payload.dailyActivity)
        return (totalMessages, lastDate)
    }

    private func parseLatestDailyActivityDate(_ entries: [StatsCachePayload.DailyActivityEntry]?) -> Date? {
        guard let entries, !entries.isEmpty else {
            return nil
        }
        let dateFormatter = DateFormatter()
        dateFormatter.locale = Locale(identifier: "en_US_POSIX")
        dateFormatter.timeZone = TimeZone(secondsFromGMT: 0)
        dateFormatter.dateFormat = "yyyy-MM-dd"

        let isoFormatter = ISO8601DateFormatter()
        isoFormatter.formatOptions = [.withInternetDateTime]

        var latest: Date?
        for entry in entries {
            guard let raw = entry.date?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !raw.isEmpty else {
                continue
            }
            let parsed = dateFormatter.date(from: raw) ?? isoFormatter.date(from: raw)
            if let parsed {
                if let current = latest {
                    if parsed > current {
                        latest = parsed
                    }
                } else {
                    latest = parsed
                }
            }
        }
        return latest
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

        var collected: [TranscriptFileCandidate] = []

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
                   modDate >= cutoffDate,
                   isNonSymlinkRegularFile(at: entryURL) {
                    let size = UInt64(max(0, values.fileSize ?? 0))
                    collected.append(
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
                        collected.append(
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

        return collected
    }

    private func recordsForTranscriptFile(
        url: URL,
        modTime: TimeInterval,
        fileSize: UInt64,
        parsers: TimestampParsers
    ) -> [(timestamp: TimeInterval, tokens: Int)] {
        let key = url.path
        if let cached = fileCache[key],
           cached.modTime == modTime,
           cached.fileSize == fileSize {
            return cached.records
        }

        let records = parseTranscriptFile(url: url, fileSize: fileSize, parsers: parsers)
        fileCache[key] = CachedFileUsage(
            modTime: modTime,
            fileSize: fileSize,
            records: records
        )
        return records
    }

    private func parseTranscriptFile(
        url: URL,
        fileSize: UInt64,
        parsers: TimestampParsers
    ) -> [(timestamp: TimeInterval, tokens: Int)] {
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

        let decoder = JSONDecoder()
        var records: [(timestamp: TimeInterval, tokens: Int)] = []

        var lineStart = rawData.startIndex
        while lineStart < rawData.endIndex {
            let lineEnd = rawData[lineStart...].firstIndex(of: 0x0A) ?? rawData.endIndex
            var sliceEnd = lineEnd
            if sliceEnd > lineStart, rawData[rawData.index(before: sliceEnd)] == 0x0D {
                sliceEnd = rawData.index(before: sliceEnd)
            }

            if sliceEnd > lineStart {
                let lineData = rawData[lineStart..<sliceEnd]
                if lineData.range(of: Self.usageNeedle) != nil,
                   let parsed = try? decoder.decode(TranscriptUsageLine.self, from: Data(lineData)),
                   let usage = parsed.message?.usage,
                   let rawTimestamp = parsed.timestamp,
                   let date = parsers.parse(rawTimestamp) {
                    records.append((timestamp: date.timeIntervalSince1970, tokens: usage.totalTokens))
                }
            }

            if lineEnd == rawData.endIndex {
                break
            }
            lineStart = rawData.index(after: lineEnd)
        }

        return records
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
