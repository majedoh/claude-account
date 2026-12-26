use std::collections::HashMap;
use std::fs::{self, File};
use std::io::{BufRead, BufReader, Seek, SeekFrom};
use std::path::{Path, PathBuf};
use std::time::UNIX_EPOCH;

use serde::Serialize;
use serde_json::Value;

use crate::time::{
    civil_from_days, days_from_civil, format_rfc3339_utc, parse_clock_time, parse_month_name,
    parse_rfc3339_u64, validate_civil_date, TimeZone,
};

pub const MAX_TAIL_BYTES: u64 = 2 * 1024 * 1024;
pub const MAX_FILES_PER_PROFILE: usize = 8;
const MAX_STATS_CACHE_BYTES: u64 = 1024 * 1024;
const WINDOW_5H_SECS: u64 = 5 * 3600;
const WINDOW_24H_SECS: u64 = 24 * 3600;
const WINDOW_7D_SECS: u64 = 7 * 86_400;

#[derive(Debug, Default, Clone, PartialEq, Eq, Serialize)]
pub struct TokenWindowStats {
    pub turns: u64,
    pub input_tokens: u64,
    pub output_tokens: u64,
    pub cache_read_input_tokens: u64,
    pub cache_creation_input_tokens: u64,
    pub total_tokens: u64,
}

impl TokenWindowStats {
    fn add_turn(&mut self, input: u64, output: u64, cache_read: u64, cache_creation: u64) {
        self.turns = self.turns.saturating_add(1);
        self.input_tokens = self.input_tokens.saturating_add(input);
        self.output_tokens = self.output_tokens.saturating_add(output);
        self.cache_read_input_tokens = self.cache_read_input_tokens.saturating_add(cache_read);
        self.cache_creation_input_tokens = self
            .cache_creation_input_tokens
            .saturating_add(cache_creation);
        self.total_tokens = self
            .input_tokens
            .saturating_add(self.output_tokens)
            .saturating_add(self.cache_read_input_tokens)
            .saturating_add(self.cache_creation_input_tokens);
    }
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize)]
pub struct UsageWindows {
    #[serde(rename = "5h")]
    pub window_5h: TokenWindowStats,
    #[serde(rename = "24h")]
    pub window_24h: TokenWindowStats,
    #[serde(rename = "7d")]
    pub window_7d: TokenWindowStats,
}

impl Default for UsageWindows {
    fn default() -> Self {
        Self {
            window_5h: TokenWindowStats::default(),
            window_24h: TokenWindowStats::default(),
            window_7d: TokenWindowStats::default(),
        }
    }
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize)]
pub struct LatestSession {
    #[serde(skip_serializing_if = "Option::is_none")]
    pub session_id: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub cwd: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub git_branch: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub last_active_at: Option<u64>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub last_active_at_rfc3339: Option<String>,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize)]
pub struct ObservedRateLimit {
    pub until: u64,
    pub until_rfc3339: String,
    pub kind: String,
    pub observed_at: u64,
    pub reason: String,
}

#[derive(Debug, Default, Clone, PartialEq, Eq, Serialize)]
pub struct TranscriptSummary {
    pub usage: UsageWindows,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub latest_session: Option<LatestSession>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub rate_limit: Option<ObservedRateLimit>,
    pub files_scanned: usize,
    pub truncated_files: usize,
    pub stats_cache_present: bool,
}

struct UsageEntry {
    ts: u64,
    input: u64,
    output: u64,
    cache_read: u64,
    cache_creation: u64,
}

pub fn scan_profile(profile_dir: &Path, now_epoch: u64) -> TranscriptSummary {
    let mut summary = TranscriptSummary::default();

    // Never follow a symlinked profile directory itself.
    let Ok(profile_meta) = fs::symlink_metadata(profile_dir) else {
        return summary;
    };
    if profile_meta.file_type().is_symlink() || !profile_meta.is_dir() {
        return summary;
    }

    // Check optional non-symlink stats-cache.json.
    let stats_cache_path = profile_dir.join("stats-cache.json");
    if let Ok(meta) = fs::symlink_metadata(&stats_cache_path) {
        if !meta.file_type().is_symlink() && meta.is_file() && meta.len() <= MAX_STATS_CACHE_BYTES {
            if let Ok(bytes) = fs::read(&stats_cache_path) {
                if serde_json::from_slice::<Value>(&bytes).is_ok() {
                    summary.stats_cache_present = true;
                }
            }
        }
    }

    let projects_dir = profile_dir.join("projects");
    let Ok(projects_meta) = fs::symlink_metadata(&projects_dir) else {
        return summary;
    };
    if projects_meta.file_type().is_symlink() || !projects_meta.is_dir() {
        return summary;
    }

    let mut candidates: Vec<(u64, PathBuf)> = Vec::new();
    if let Ok(project_entries) = fs::read_dir(&projects_dir) {
        for project_entry in project_entries.flatten() {
            let project_path = project_entry.path();
            let Ok(meta) = fs::symlink_metadata(&project_path) else {
                continue;
            };
            if meta.file_type().is_symlink() || !meta.is_dir() {
                continue;
            }
            let Ok(files) = fs::read_dir(&project_path) else {
                continue;
            };
            for file_entry in files.flatten() {
                let file_path = file_entry.path();
                if file_path.extension().and_then(|e| e.to_str()) != Some("jsonl") {
                    continue;
                }
                let Ok(file_meta) = fs::symlink_metadata(&file_path) else {
                    continue;
                };
                if file_meta.file_type().is_symlink() || !file_meta.is_file() {
                    continue;
                }
                let mtime = file_meta
                    .modified()
                    .ok()
                    .and_then(|t| t.duration_since(UNIX_EPOCH).ok())
                    .map(|d| d.as_secs())
                    .unwrap_or(0);
                candidates.push((mtime, file_path));
            }
        }
    }

    // Sort newest mtime first, tie-break deterministically by path.
    candidates.sort_by(|a, b| b.0.cmp(&a.0).then_with(|| a.1.cmp(&b.1)));
    candidates.truncate(MAX_FILES_PER_PROFILE);

    let mut anonymous_entries: Vec<UsageEntry> = Vec::new();
    let mut keyed_entries: HashMap<String, UsageEntry> = HashMap::new();

    for (file_mtime, path) in candidates {
        scan_jsonl_file(
            &path,
            file_mtime,
            &mut summary,
            &mut anonymous_entries,
            &mut keyed_entries,
        );
    }

    for entry in anonymous_entries
        .into_iter()
        .chain(keyed_entries.into_values())
    {
        // Allow up to 5 minutes of clock skew in transcripts, ignore far-future timestamps.
        if entry.ts > now_epoch.saturating_add(300) {
            continue;
        }
        let age = now_epoch.saturating_sub(entry.ts);
        if age <= WINDOW_5H_SECS {
            summary.usage.window_5h.add_turn(
                entry.input,
                entry.output,
                entry.cache_read,
                entry.cache_creation,
            );
        }
        if age <= WINDOW_24H_SECS {
            summary.usage.window_24h.add_turn(
                entry.input,
                entry.output,
                entry.cache_read,
                entry.cache_creation,
            );
        }
        if age <= WINDOW_7D_SECS {
            summary.usage.window_7d.add_turn(
                entry.input,
                entry.output,
                entry.cache_read,
                entry.cache_creation,
            );
        }
    }

    summary
}

fn scan_jsonl_file(
    path: &Path,
    file_mtime: u64,
    summary: &mut TranscriptSummary,
    anonymous_entries: &mut Vec<UsageEntry>,
    keyed_entries: &mut HashMap<String, UsageEntry>,
) {
    let Ok(meta) = fs::symlink_metadata(path) else {
        return;
    };
    if meta.file_type().is_symlink() || !meta.is_file() {
        return;
    }

    let Ok(mut file) = File::open(path) else {
        return;
    };
    let len = meta.len();
    let truncated = len > MAX_TAIL_BYTES;
    if truncated {
        if file.seek(SeekFrom::Start(len - MAX_TAIL_BYTES)).is_err() {
            return;
        }
        summary.truncated_files += 1;
    }

    summary.files_scanned += 1;
    let mut reader = BufReader::new(file);
    let mut line = String::new();

    if truncated {
        // Discard partial first line after tail seek.
        let _ = reader.read_line(&mut line);
        line.clear();
    }

    loop {
        line.clear();
        match reader.read_line(&mut line) {
            Ok(0) => break,
            Ok(_) => {
                let trimmed = line.trim();
                if trimmed.is_empty() || !trimmed.starts_with('{') {
                    continue;
                }
                let Ok(value) = serde_json::from_str::<Value>(trimmed) else {
                    continue;
                };
                process_record(
                    &value,
                    file_mtime,
                    summary,
                    anonymous_entries,
                    keyed_entries,
                );
            }
            Err(_) => break,
        }
    }
}

fn process_record(
    value: &Value,
    file_mtime: u64,
    summary: &mut TranscriptSummary,
    anonymous_entries: &mut Vec<UsageEntry>,
    keyed_entries: &mut HashMap<String, UsageEntry>,
) {
    let ts = value
        .get("timestamp")
        .and_then(Value::as_str)
        .and_then(|s| parse_rfc3339_u64(s).ok());

    // Update latest session metadata whenever session fields or timestamp advance.
    let session_id = value
        .get("sessionId")
        .and_then(Value::as_str)
        .filter(|s| !s.is_empty())
        .map(str::to_owned);
    let cwd = value
        .get("cwd")
        .and_then(Value::as_str)
        .filter(|s| !s.is_empty())
        .map(str::to_owned);
    let git_branch = value
        .get("gitBranch")
        .and_then(Value::as_str)
        .filter(|s| !s.is_empty())
        .map(str::to_owned);

    if session_id.is_some() || cwd.is_some() || git_branch.is_some() {
        let effective_ts = ts.or(Some(file_mtime));
        let should_update = match (&summary.latest_session, effective_ts) {
            (None, _) => true,
            (Some(existing), Some(new_ts)) => existing.last_active_at.map_or(true, |old| new_ts >= old),
            (Some(_), None) => false,
        };
        if should_update {
            let prev = summary.latest_session.as_ref();
            let merged = LatestSession {
                session_id: session_id.or_else(|| prev.and_then(|p| p.session_id.clone())),
                cwd: cwd.or_else(|| prev.and_then(|p| p.cwd.clone())),
                git_branch: git_branch.or_else(|| prev.and_then(|p| p.git_branch.clone())),
                last_active_at: effective_ts,
                last_active_at_rfc3339: effective_ts.map(format_rfc3339_utc),
            };
            summary.latest_session = Some(merged);
        }
    }

    // Extract token usage from `message.usage`.
    if let Some(usage) = value.get("message").and_then(|m| m.get("usage")) {
        let input = usage.get("input_tokens").and_then(Value::as_u64).unwrap_or(0);
        let output = usage
            .get("output_tokens")
            .and_then(Value::as_u64)
            .unwrap_or(0);
        let cache_read = usage
            .get("cache_read_input_tokens")
            .and_then(Value::as_u64)
            .unwrap_or(0);
        let cache_creation = usage
            .get("cache_creation_input_tokens")
            .and_then(Value::as_u64)
            .unwrap_or(0);
        if (input | output | cache_read | cache_creation) > 0 {
            let entry = UsageEntry {
                ts: ts.unwrap_or(file_mtime),
                input,
                output,
                cache_read,
                cache_creation,
            };
            if let Some(msg_id) = value
                .get("message")
                .and_then(|m| m.get("id"))
                .and_then(Value::as_str)
                .filter(|s| !s.is_empty())
            {
                keyed_entries.insert(msg_id.to_owned(), entry);
            } else {
                anonymous_entries.push(entry);
            }
        }
    }

    // Passive rate-limit detection for Claude Code synthetic error records.
    let is_rate_limit_error = value.get("error").and_then(Value::as_str) == Some("rate_limit")
        || value
            .get("isApiErrorMessage")
            .and_then(Value::as_bool)
            .unwrap_or(false);

    if is_rate_limit_error {
        if let Some(text) = extract_message_text(value) {
            let observed_at = ts.unwrap_or(file_mtime);
            if let Some(observed) = parse_rate_limit_message(&text, observed_at) {
                let replace = match &summary.rate_limit {
                    None => true,
                    Some(existing) => observed.until > existing.until,
                };
                if replace {
                    summary.rate_limit = Some(observed);
                }
            }
        }
    }
}

fn extract_message_text(value: &Value) -> Option<String> {
    let content = value.get("message")?.get("content")?;
    if let Some(s) = content.as_str() {
        return Some(s.to_owned());
    }
    let arr = content.as_array()?;
    let mut parts = Vec::new();
    for item in arr {
        if let Some(text) = item.get("text").and_then(Value::as_str) {
            parts.push(text);
        }
    }
    if parts.is_empty() {
        None
    } else {
        Some(parts.join("\n"))
    }
}

/// Parses Claude Code synthetic rate-limit messages:
/// - `"You've hit your weekly limit · resets <Date> at <Time> (<IANA_TZ>)"`
/// - `"You've hit your 5-hour limit · resets <Time> (<IANA_TZ>)"`
pub fn parse_rate_limit_message(text: &str, observed_at: u64) -> Option<ObservedRateLimit> {
    let lower = text.to_ascii_lowercase();
    let kind = if lower.contains("weekly limit") {
        "weekly"
    } else if lower.contains("5-hour limit") || lower.contains("5 hour limit") {
        "5h"
    } else if lower.contains("limit") && lower.contains("resets") {
        "rate_limit"
    } else {
        return None;
    };

    let resets_idx = lower.find("resets")?;
    let after_resets = text[resets_idx + "resets".len()..].trim();

    let open_paren = after_resets.rfind('(')?;
    let close_paren = after_resets[open_paren + 1..].find(')')? + open_paren + 1;
    let tz_str = after_resets[open_paren + 1..close_paren].trim();
    let tz = TimeZone::parse(tz_str).ok()?;

    let when_str = after_resets[..open_paren].trim().trim_end_matches('.');
    let until = parse_reset_when(when_str, &tz, observed_at)?;

    Some(ObservedRateLimit {
        until,
        until_rfc3339: format_rfc3339_utc(until),
        kind: kind.to_owned(),
        observed_at,
        reason: text.trim().to_owned(),
    })
}

fn parse_reset_when(when_str: &str, tz: &TimeZone, observed_at: u64) -> Option<u64> {
    let observed_local = tz.utc_to_local(observed_at as i64);

    // Case 1: Time-only (5-hour limit): e.g. "3pm", "11:30 PM", "15:00"
    if let Some((hour, minute)) = parse_clock_time(when_str) {
        let mut days = days_from_civil(observed_local.year, observed_local.month, observed_local.day);
        let mut candidate = tz.local_to_utc(
            observed_local.year,
            observed_local.month,
            observed_local.day,
            hour,
            minute,
            0,
        );
        if candidate <= observed_at as i64 {
            days += 1;
            let (ny, nm, nd) = civil_from_days(days);
            candidate = tz.local_to_utc(ny, nm, nd, hour, minute, 0);
        }
        return u64::try_from(candidate).ok();
    }

    // Case 2: Date + Time (weekly limit):
    // e.g. "May 12 at 3pm", "Sun May 12 at 1:30 PM", "May 12, 3pm", "May 12, 2026 at 3:00pm"
    let (date_part, time_part) = if let Some((d, t)) = split_once_case_insensitive(when_str, " at ") {
        (d.trim(), t.trim())
    } else if let Some((d, t)) = when_str.rsplit_once(',') {
        (d.trim(), t.trim())
    } else {
        return None;
    };

    let (hour, minute) = parse_clock_time(time_part)?;
    let (explicit_year, month, day) = parse_human_date(date_part)?;

    let year = match explicit_year {
        Some(y) => y,
        None => {
            // Check observed year first; if date is more than 1 day before observed_at, roll into next year.
            let candidate_year = observed_local.year;
            if validate_civil_date(candidate_year, month, day).is_ok() {
                let ts = tz.local_to_utc(candidate_year, month, day, hour, minute, 0);
                if ts + 86_400 < observed_at as i64 {
                    candidate_year + 1
                } else {
                    candidate_year
                }
            } else {
                // e.g. Feb 29 when observed_year is not a leap year
                candidate_year + 1
            }
        }
    };

    validate_civil_date(year, month, day).ok()?;
    let utc = tz.local_to_utc(year, month, day, hour, minute, 0);
    u64::try_from(utc).ok()
}

fn split_once_case_insensitive<'a>(haystack: &'a str, needle_lower: &str) -> Option<(&'a str, &'a str)> {
    let lower = haystack.to_ascii_lowercase();
    let idx = lower.find(needle_lower)?;
    Some((&haystack[..idx], &haystack[idx + needle_lower.len()..]))
}

/// Parses human dates like `"May 12"`, `"Sun, May 12"`, `"May 12, 2026"`, `"12 May 2026"`.
fn parse_human_date(input: &str) -> Option<(Option<i64>, u32, u32)> {
    let tokens: Vec<&str> = input
        .split(|c: char| c.is_whitespace() || c == ',')
        .filter(|t| !t.is_empty())
        .collect();
    if tokens.len() < 2 {
        return None;
    }

    let mut month: Option<u32> = None;
    let mut day: Option<u32> = None;
    let mut year: Option<i64> = None;

    for token in tokens {
        if let Some(m) = parse_month_name(token) {
            month = Some(m);
            continue;
        }
        let cleaned = token
            .trim_end_matches("st")
            .trim_end_matches("nd")
            .trim_end_matches("rd")
            .trim_end_matches("th");
        if let Ok(num) = cleaned.parse::<i64>() {
            if (1..=31).contains(&num) && day.is_none() {
                day = Some(num as u32);
            } else if (1970..=2999).contains(&num) && year.is_none() {
                year = Some(num);
            }
        }
    }

    Some((year, month?, day?))
}

#[cfg(test)]
mod tests {
    use std::io::Write;
    use std::os::unix::fs::symlink;

    use super::*;
    use crate::time::parse_rfc3339_u64;

    #[test]
    fn parses_weekly_and_5h_rate_limit_jsonl_fixtures() {
        let temp = tempfile::tempdir().unwrap();
        let profile = temp.path().join("alpha");
        let project = profile.join("projects/sample-workspace");
        fs::create_dir_all(&project).unwrap();

        let now = parse_rfc3339_u64("2026-05-10T10:00:00Z").unwrap();
        let jsonl = project.join("session-1.jsonl");
        let lines = [
            r#"{"type":"assistant","timestamp":"2026-05-10T08:00:00Z","sessionId":"sess-01","cwd":"/workspace/demo","gitBranch":"main","message":{"id":"msg-1","usage":{"input_tokens":1000,"output_tokens":250,"cache_read_input_tokens":500,"cache_creation_input_tokens":100}}}"#,
            r#"{"type":"assistant","error":"rate_limit","isApiErrorMessage":true,"timestamp":"2026-05-10T09:00:00Z","sessionId":"sess-01","cwd":"/workspace/demo","gitBranch":"main","message":{"model":"<synthetic>","content":[{"type":"text","text":"You've hit your 5-hour limit · resets 2pm (UTC)"}]}}"#,
            r#"{"type":"assistant","error":"rate_limit","isApiErrorMessage":true,"timestamp":"2026-05-10T09:30:00Z","sessionId":"sess-01","cwd":"/workspace/demo","gitBranch":"main","message":{"model":"<synthetic>","content":[{"type":"text","text":"You've hit your weekly limit · resets May 17 at 1:00 PM (UTC)"}]}}"#,
        ];
        fs::write(&jsonl, lines.join("\n") + "\n").unwrap();

        let summary = scan_profile(&profile, now);
        assert_eq!(summary.files_scanned, 1);
        assert_eq!(summary.truncated_files, 0);
        assert_eq!(summary.usage.window_5h.turns, 1);
        assert_eq!(summary.usage.window_5h.input_tokens, 1000);
        assert_eq!(summary.usage.window_5h.output_tokens, 250);
        assert_eq!(summary.usage.window_5h.total_tokens, 1850);

        let latest = summary.latest_session.unwrap();
        assert_eq!(latest.session_id.as_deref(), Some("sess-01"));
        assert_eq!(latest.cwd.as_deref(), Some("/workspace/demo"));
        assert_eq!(latest.git_branch.as_deref(), Some("main"));

        // Weekly reset (May 17 13:00Z) is later than 5h reset (May 10 14:00Z), so weekly wins.
        let rl = summary.rate_limit.unwrap();
        assert_eq!(rl.kind, "weekly");
        assert_eq!(rl.until_rfc3339, "2026-05-17T13:00:00Z");
    }

    #[test]
    fn parses_5h_limit_midnight_rollover_with_iana_timezone() {
        // Observed at 2026-05-10 23:30 PDT = 2026-05-11T06:30:00Z.
        // "resets 2am (America/Los_Angeles)" -> 2026-05-11 02:00 PDT = 2026-05-11T09:00:00Z.
        let observed = parse_rfc3339_u64("2026-05-11T06:30:00Z").unwrap();
        let rl = parse_rate_limit_message(
            "You've hit your 5-hour limit · resets 2am (America/Los_Angeles)",
            observed,
        )
        .unwrap();
        assert_eq!(rl.kind, "5h");
        assert_eq!(rl.until_rfc3339, "2026-05-11T09:00:00Z");
    }

    #[test]
    fn tail_truncates_files_larger_than_2_mib() {
        let temp = tempfile::tempdir().unwrap();
        let profile = temp.path().join("beta");
        let project = profile.join("projects/huge");
        fs::create_dir_all(&project).unwrap();

        let now = parse_rfc3339_u64("2026-05-10T10:00:00Z").unwrap();
        let jsonl = project.join("huge.jsonl");
        let mut file = File::create(&jsonl).unwrap();

        // First line before 2 MiB window (must be skipped by tail seek)
        writeln!(
            file,
            r#"{{"type":"assistant","timestamp":"2026-05-10T08:00:00Z","message":{{"usage":{{"input_tokens":999999,"output_tokens":1}}}}}}"#
        )
        .unwrap();

        // Write > 2.2 MiB of filler lines
        let pad = "x".repeat(2000);
        let pad_line = format!(r#"{{"type":"progress","note":"{pad}"}}"#);
        for _ in 0..1200 {
            writeln!(file, "{pad_line}").unwrap();
        }

        // Final line inside tail window (must be parsed!)
        writeln!(
            file,
            r#"{{"type":"assistant","timestamp":"2026-05-10T09:50:00Z","sessionId":"tail-sess","message":{{"usage":{{"input_tokens":42,"output_tokens":8}}}}}}"#
        )
        .unwrap();
        file.sync_all().unwrap();

        let summary = scan_profile(&profile, now);
        assert_eq!(summary.files_scanned, 1);
        assert_eq!(summary.truncated_files, 1);
        assert_eq!(summary.usage.window_5h.input_tokens, 42);
        assert_eq!(summary.usage.window_5h.output_tokens, 8);
        assert_eq!(
            summary.latest_session.unwrap().session_id.as_deref(),
            Some("tail-sess")
        );
    }

    #[test]
    fn rejects_symlink_escape_in_projects_and_jsonl() {
        let temp = tempfile::tempdir().unwrap();
        let outside = temp.path().join("outside.jsonl");
        fs::write(
            &outside,
            r#"{"type":"assistant","timestamp":"2026-05-10T09:50:00Z","sessionId":"escaped","message":{"usage":{"input_tokens":777,"output_tokens":1}}}"#,
        )
        .unwrap();

        let profile = temp.path().join("gamma");
        let project = profile.join("projects/demo");
        fs::create_dir_all(&project).unwrap();
        symlink(&outside, project.join("escape.jsonl")).unwrap();

        let outside_dir = temp.path().join("outside-dir");
        fs::create_dir_all(&outside_dir).unwrap();
        fs::write(
            outside_dir.join("secret.jsonl"),
            r#"{"type":"assistant","timestamp":"2026-05-10T09:50:00Z","message":{"usage":{"input_tokens":888,"output_tokens":1}}}"#,
        )
        .unwrap();
        symlink(&outside_dir, profile.join("projects/linked-proj")).unwrap();

        let now = parse_rfc3339_u64("2026-05-10T10:00:00Z").unwrap();
        let summary = scan_profile(&profile, now);
        assert_eq!(summary.files_scanned, 0);
        assert_eq!(summary.usage.window_5h.total_tokens, 0);
        assert!(summary.latest_session.is_none());
    }
}
