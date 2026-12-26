use std::fmt;
use std::fs;
use std::io::Read;
use std::path::PathBuf;
use std::time::{SystemTime, UNIX_EPOCH};

use anyhow::{bail, Context, Result};

const MAX_TZIF_FILE_BYTES: u64 = 128 * 1024;
const SECONDS_PER_MINUTE: i64 = 60;
const SECONDS_PER_HOUR: i64 = 3600;
const SECONDS_PER_DAY: i64 = 86_400;

pub fn now_epoch() -> u64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .unwrap_or_default()
        .as_secs()
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub enum Weekday {
    Sunday = 0,
    Monday = 1,
    Tuesday = 2,
    Wednesday = 3,
    Thursday = 4,
    Friday = 5,
    Saturday = 6,
}

impl Weekday {
    pub fn parse(input: &str) -> Result<Self> {
        match input.trim().to_ascii_lowercase().as_str() {
            "sun" | "sunday" => Ok(Self::Sunday),
            "mon" | "monday" => Ok(Self::Monday),
            "tue" | "tues" | "tuesday" => Ok(Self::Tuesday),
            "wed" | "weds" | "wednesday" => Ok(Self::Wednesday),
            "thu" | "thur" | "thurs" | "thursday" => Ok(Self::Thursday),
            "fri" | "friday" => Ok(Self::Friday),
            "sat" | "saturday" => Ok(Self::Saturday),
            other => bail!(
                "invalid weekday `{other}`; expected sunday, monday, tuesday, wednesday, thursday, friday, or saturday"
            ),
        }
    }

    pub fn as_str(self) -> &'static str {
        match self {
            Self::Sunday => "sunday",
            Self::Monday => "monday",
            Self::Tuesday => "tuesday",
            Self::Wednesday => "wednesday",
            Self::Thursday => "thursday",
            Self::Friday => "friday",
            Self::Saturday => "saturday",
        }
    }

    pub fn num_from_sunday(self) -> u32 {
        self as u32
    }

    pub fn from_days_since_epoch(days: i64) -> Self {
        // 1970-01-01 was Thursday (4).
        let idx = (days + 4).rem_euclid(7);
        match idx {
            0 => Self::Sunday,
            1 => Self::Monday,
            2 => Self::Tuesday,
            3 => Self::Wednesday,
            4 => Self::Thursday,
            5 => Self::Friday,
            _ => Self::Saturday,
        }
    }
}

impl fmt::Display for Weekday {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.write_str(self.as_str())
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct CivilDateTime {
    pub year: i64,
    pub month: u32,
    pub day: u32,
    pub hour: u32,
    pub minute: u32,
    pub second: u32,
    pub weekday: Weekday,
}

/// Howard Hinnant's civil-to-days algorithm (days since 1970-01-01).
pub fn days_from_civil(year: i64, month: u32, day: u32) -> i64 {
    let y = if month <= 2 { year - 1 } else { year };
    let era = if y >= 0 { y } else { y - 399 } / 400;
    let yoe = (y - era * 400) as u64;
    let m = month as u64;
    let d = day as u64;
    let doy = (153 * (if m > 2 { m - 3 } else { m + 9 }) + 2) / 5 + d - 1;
    let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy;
    era * 146_097 + (doe as i64) - 719_468
}

/// Howard Hinnant's days-to-civil algorithm (inverse of `days_from_civil`).
pub fn civil_from_days(days: i64) -> (i64, u32, u32) {
    let z = days + 719_468;
    let era = if z >= 0 { z } else { z - 146_096 } / 146_097;
    let doe = (z - era * 146_097) as u64;
    let yoe = (doe - doe / 1460 + doe / 36_524 - doe / 146_096) / 365;
    let y = (yoe as i64) + era * 400;
    let doy = doe - (365 * yoe + yoe / 4 - yoe / 100);
    let mp = (5 * doy + 2) / 153;
    let d = doy - (153 * mp + 2) / 5 + 1;
    let m = if mp < 10 { mp + 3 } else { mp - 9 };
    let year = if m <= 2 { y + 1 } else { y };
    (year, m as u32, d as u32)
}

pub fn is_leap_year(year: i64) -> bool {
    (year % 4 == 0 && year % 100 != 0) || (year % 400 == 0)
}

pub fn days_in_month(year: i64, month: u32) -> u32 {
    match month {
        1 | 3 | 5 | 7 | 8 | 10 | 12 => 31,
        4 | 6 | 9 | 11 => 30,
        2 => {
            if is_leap_year(year) {
                29
            } else {
                28
            }
        }
        _ => 0,
    }
}

pub fn validate_civil_date(year: i64, month: u32, day: u32) -> Result<()> {
    if !(1..=12).contains(&month) {
        bail!("invalid month {month}");
    }
    let max_day = days_in_month(year, month);
    if day == 0 || day > max_day {
        bail!("invalid day {day} for {year:04}-{month:02}");
    }
    Ok(())
}

pub fn format_rfc3339_utc(epoch: u64) -> String {
    format_rfc3339_with_offset(epoch as i64, 0)
}

pub fn format_rfc3339_with_offset(epoch: i64, offset_secs: i32) -> String {
    let local = epoch + i64::from(offset_secs);
    let days = local.div_euclid(SECONDS_PER_DAY);
    let secs_of_day = local.rem_euclid(SECONDS_PER_DAY);
    let (year, month, day) = civil_from_days(days);
    let hour = secs_of_day / SECONDS_PER_HOUR;
    let minute = (secs_of_day % SECONDS_PER_HOUR) / SECONDS_PER_MINUTE;
    let second = secs_of_day % SECONDS_PER_MINUTE;

    if offset_secs == 0 {
        format!("{year:04}-{month:02}-{day:02}T{hour:02}:{minute:02}:{second:02}Z")
    } else {
        let sign = if offset_secs >= 0 { '+' } else { '-' };
        let abs = offset_secs.unsigned_abs();
        let off_h = abs / 3600;
        let off_m = (abs % 3600) / 60;
        format!(
            "{year:04}-{month:02}-{day:02}T{hour:02}:{minute:02}:{second:02}{sign}{off_h:02}:{off_m:02}"
        )
    }
}

pub fn parse_rfc3339(input: &str) -> Result<i64> {
    let s = input.trim();
    if s.len() < 20 {
        bail!("invalid RFC 3339 timestamp `{input}`");
    }
    let bytes = s.as_bytes();
    if bytes[4] != b'-' || bytes[7] != b'-' || (bytes[10] != b'T' && bytes[10] != b't' && bytes[10] != b' ') {
        bail!("invalid RFC 3339 timestamp `{input}`");
    }
    if bytes[13] != b':' || bytes[16] != b':' {
        bail!("invalid RFC 3339 timestamp `{input}`");
    }

    let year: i64 = s[0..4]
        .parse()
        .with_context(|| format!("invalid year in `{input}`"))?;
    let month: u32 = s[5..7]
        .parse()
        .with_context(|| format!("invalid month in `{input}`"))?;
    let day: u32 = s[8..10]
        .parse()
        .with_context(|| format!("invalid day in `{input}`"))?;
    let hour: u32 = s[11..13]
        .parse()
        .with_context(|| format!("invalid hour in `{input}`"))?;
    let minute: u32 = s[14..16]
        .parse()
        .with_context(|| format!("invalid minute in `{input}`"))?;
    let second: u32 = s[17..19]
        .parse()
        .with_context(|| format!("invalid second in `{input}`"))?;

    validate_civil_date(year, month, day)?;
    if hour > 23 || minute > 59 || second > 60 {
        bail!("invalid time component in `{input}`");
    }
    let second = second.min(59);

    let mut rest = &s[19..];
    if let Some(after_dot) = rest.strip_prefix('.') {
        let frac_len = after_dot
            .bytes()
            .take_while(|b| b.is_ascii_digit())
            .count();
        if frac_len == 0 {
            bail!("invalid fractional seconds in `{input}`");
        }
        rest = &after_dot[frac_len..];
    }

    let offset_secs = if rest == "Z" || rest == "z" {
        0
    } else if rest.len() == 6 && (rest.starts_with('+') || rest.starts_with('-')) && &rest[3..4] == ":" {
        parse_fixed_offset(rest)?
    } else {
        bail!("invalid timezone offset `{rest}` in `{input}`");
    };

    let days = days_from_civil(year, month, day);
    let local_epoch = days * SECONDS_PER_DAY
        + i64::from(hour) * SECONDS_PER_HOUR
        + i64::from(minute) * SECONDS_PER_MINUTE
        + i64::from(second);
    Ok(local_epoch - i64::from(offset_secs))
}

pub fn parse_rfc3339_u64(input: &str) -> Result<u64> {
    let epoch = parse_rfc3339(input)?;
    if epoch < 0 {
        bail!("timestamp `{input}` is before Unix epoch");
    }
    Ok(epoch as u64)
}

/// Parses durations such as `5h`, `30m`, `90s`, `2d`, `1w`, or compound `1h30m`, `2d4h15m10s`.
pub fn parse_duration(input: &str) -> Result<u64> {
    let s = input.trim();
    if s.is_empty() {
        bail!("duration cannot be empty");
    }
    let bytes = s.as_bytes();
    let mut i = 0;
    let mut total: u64 = 0;

    while i < bytes.len() {
        let num_start = i;
        while i < bytes.len() && bytes[i].is_ascii_digit() {
            i += 1;
        }
        if i == num_start {
            bail!("invalid duration `{input}`; expected e.g. `5h`, `30m`, `90s`, `2d`, or `1h30m`");
        }
        let value: u64 = s[num_start..i]
            .parse()
            .with_context(|| format!("duration overflow in `{input}`"))?;

        let unit_start = i;
        while i < bytes.len() && bytes[i].is_ascii_alphabetic() {
            i += 1;
        }
        let unit = &s[unit_start..i];
        let multiplier: u64 = match unit.to_ascii_lowercase().as_str() {
            "s" | "sec" | "secs" => 1,
            "m" | "min" | "mins" => 60,
            "h" | "hr" | "hrs" => 3600,
            "d" | "day" | "days" => 86_400,
            "w" | "wk" | "wks" => 7 * 86_400,
            "" => bail!("missing duration unit in `{input}`; use s, m, h, d, or w"),
            other => bail!("unknown duration unit `{other}` in `{input}`; use s, m, h, d, or w"),
        };

        let term = value
            .checked_mul(multiplier)
            .with_context(|| format!("duration overflow in `{input}`"))?;
        total = total
            .checked_add(term)
            .with_context(|| format!("duration overflow in `{input}`"))?;
    }

    if total == 0 {
        bail!("duration must be greater than zero");
    }
    Ok(total)
}

pub fn format_duration_human(secs: u64) -> String {
    if secs < 60 {
        return format!("{secs}s");
    }
    let days = secs / 86_400;
    let hours = (secs % 86_400) / 3600;
    let mins = (secs % 3600) / 60;
    if days > 0 {
        if hours > 0 {
            format!("{days}d {hours}h")
        } else {
            format!("{days}d")
        }
    } else if hours > 0 {
        if mins > 0 {
            format!("{hours}h {mins}m")
        } else {
            format!("{hours}h")
        }
    } else {
        format!("{mins}m")
    }
}

/// Parses a weekly schedule string such as `"sunday 13:00"` or `"sun 13:30"`.
pub fn parse_weekly_spec(input: &str) -> Result<(Weekday, u32, u32)> {
    let parts: Vec<&str> = input.split_whitespace().collect();
    if parts.len() != 2 {
        bail!("invalid weekly schedule `{input}`; expected `<DAY> <HH:MM>` such as `sunday 13:00`");
    }
    let weekday = Weekday::parse(parts[0])?;
    let (h_str, m_str) = parts[1]
        .split_once(':')
        .with_context(|| format!("invalid time `{}` in `{input}`; expected HH:MM", parts[1]))?;
    let hour: u32 = h_str
        .parse()
        .with_context(|| format!("invalid hour in `{input}`"))?;
    let minute: u32 = m_str
        .parse()
        .with_context(|| format!("invalid minute in `{input}`"))?;
    if hour > 23 || minute > 59 {
        bail!("invalid time `{}` in `{input}`; hour must be 00-23 and minute 00-59", parts[1]);
    }
    Ok((weekday, hour, minute))
}

#[derive(Debug, Clone)]
pub enum TimeZone {
    FixedOffset {
        name: String,
        offset_secs: i32,
    },
    Tzif {
        name: String,
        data: TzifData,
    },
}

#[derive(Debug, Clone)]
pub struct TzifData {
    transitions: Vec<i64>,
    type_indices: Vec<u8>,
    ttinfos: Vec<TtInfo>,
    posix_tz: Option<PosixTz>,
}

#[derive(Debug, Clone, Copy)]
struct TtInfo {
    utoff: i32,
    isdst: bool,
}

#[derive(Debug, Clone)]
struct PosixTz {
    std_offset: i32,
    dst: Option<PosixDst>,
}

#[derive(Debug, Clone)]
struct PosixDst {
    dst_offset: i32,
    start: PosixRule,
    end: PosixRule,
}

#[derive(Debug, Clone, Copy)]
enum PosixRule {
    /// M<month>.<week>.<day> (week 1..=5 where 5 means last; day 0=Sun..=6=Sat)
    MonthWeekDay {
        month: u32,
        week: u32,
        day: u32,
        time_secs: i64,
    },
    /// J<day> (1..=365, ignoring Feb 29)
    JulianNoLeap { day: u32, time_secs: i64 },
    /// <day> (0..=365, zero-based including Feb 29)
    JulianZeroBased { day: u32, time_secs: i64 },
}

impl TimeZone {
    pub fn parse(spec: &str) -> Result<Self> {
        let trimmed = spec.trim();
        if trimmed.is_empty() {
            bail!("timezone cannot be empty");
        }
        let upper = trimmed.to_ascii_uppercase();
        if upper == "UTC" || upper == "GMT" || upper == "Z" || upper == "ETC/UTC" || upper == "ETC/GMT"
        {
            return Ok(Self::FixedOffset {
                name: "UTC".to_owned(),
                offset_secs: 0,
            });
        }
        if let Ok(offset_secs) = parse_fixed_offset(trimmed) {
            return Ok(Self::FixedOffset {
                name: trimmed.to_owned(),
                offset_secs,
            });
        }
        if let Some(rest) = upper.strip_prefix("UTC").or_else(|| upper.strip_prefix("GMT")) {
            if !rest.is_empty() {
                if let Ok(offset_secs) = parse_fixed_offset(rest) {
                    return Ok(Self::FixedOffset {
                        name: trimmed.to_owned(),
                        offset_secs,
                    });
                }
            }
        }

        // Common North American / European short abbreviations as fallback if zoneinfo lookup misses
        validate_iana_name(trimmed)?;
        let path = PathBuf::from("/usr/share/zoneinfo").join(trimmed);
        let bytes = read_tzif_file(&path).with_context(|| {
            format!("unknown timezone `{trimmed}` (not a fixed offset and not found in /usr/share/zoneinfo)")
        })?;
        let data = parse_tzif(&bytes)
            .with_context(|| format!("failed to parse TZif data for timezone `{trimmed}`"))?;
        Ok(Self::Tzif {
            name: trimmed.to_owned(),
            data,
        })
    }

    pub fn name(&self) -> &str {
        match self {
            Self::FixedOffset { name, .. } | Self::Tzif { name, .. } => name,
        }
    }

    pub fn offset_at(&self, utc_epoch: i64) -> i32 {
        match self {
            Self::FixedOffset { offset_secs, .. } => *offset_secs,
            Self::Tzif { data, .. } => data.offset_at(utc_epoch),
        }
    }

    pub fn utc_to_local(&self, utc_epoch: i64) -> CivilDateTime {
        let offset = self.offset_at(utc_epoch);
        let local = utc_epoch + i64::from(offset);
        let days = local.div_euclid(SECONDS_PER_DAY);
        let secs_of_day = local.rem_euclid(SECONDS_PER_DAY);
        let (year, month, day) = civil_from_days(days);
        let hour = (secs_of_day / SECONDS_PER_HOUR) as u32;
        let minute = ((secs_of_day % SECONDS_PER_HOUR) / SECONDS_PER_MINUTE) as u32;
        let second = (secs_of_day % SECONDS_PER_MINUTE) as u32;
        let weekday = Weekday::from_days_since_epoch(days);
        CivilDateTime {
            year,
            month,
            day,
            hour,
            minute,
            second,
            weekday,
        }
    }

    /// Converts a wall-clock local civil date/time in this timezone to UTC epoch seconds.
    /// Handles DST transitions deterministically without touching process-global `TZ`.
    pub fn local_to_utc(
        &self,
        year: i64,
        month: u32,
        day: u32,
        hour: u32,
        minute: u32,
        second: u32,
    ) -> i64 {
        let naive = days_from_civil(year, month, day) * SECONDS_PER_DAY
            + i64::from(hour) * SECONDS_PER_HOUR
            + i64::from(minute) * SECONDS_PER_MINUTE
            + i64::from(second);

        let off1 = self.offset_at(naive);
        let guess1 = naive - i64::from(off1);
        let off2 = self.offset_at(guess1);
        if off1 == off2 {
            return guess1;
        }
        let guess2 = naive - i64::from(off2);
        let off3 = self.offset_at(guess2);
        if off3 == off2 {
            guess2
        } else {
            // Spring-forward nonexistent local time: advance into post-transition offset.
            naive - i64::from(off3.max(off2))
        }
    }
}

pub fn next_weekly_reset(
    weekday: Weekday,
    hour: u32,
    minute: u32,
    tz: &TimeZone,
    now_epoch: u64,
) -> Result<u64> {
    if hour > 23 || minute > 59 {
        bail!("invalid weekly reset time {hour:02}:{minute:02}");
    }
    let now_i64 = now_epoch as i64;
    let local_now = tz.utc_to_local(now_i64);
    let today_days = days_from_civil(local_now.year, local_now.month, local_now.day);
    let current_dow = local_now.weekday.num_from_sunday() as i64;
    let target_dow = weekday.num_from_sunday() as i64;
    let mut delta_days = (target_dow - current_dow).rem_euclid(7);

    let candidate_days = today_days + delta_days;
    let (cy, cm, cd) = civil_from_days(candidate_days);
    let mut candidate_utc = tz.local_to_utc(cy, cm, cd, hour, minute, 0);

    if candidate_utc <= now_i64 {
        delta_days += 7;
        let (ny, nm, nd) = civil_from_days(today_days + delta_days);
        candidate_utc = tz.local_to_utc(ny, nm, nd, hour, minute, 0);
    }

    if candidate_utc < 0 {
        bail!("computed weekly reset is before Unix epoch");
    }
    Ok(candidate_utc as u64)
}

fn parse_fixed_offset(input: &str) -> Result<i32> {
    let s = input.trim();
    let (sign, rest) = if let Some(r) = s.strip_prefix('+') {
        (1i32, r)
    } else if let Some(r) = s.strip_prefix('-') {
        (-1i32, r)
    } else {
        bail!("offset must start with + or -");
    };

    let (hours, minutes): (i32, i32) = if let Some((h, m)) = rest.split_once(':') {
        if h.len() > 2 || m.len() != 2 || !h.bytes().all(|b| b.is_ascii_digit()) || !m.bytes().all(|b| b.is_ascii_digit()) {
            bail!("invalid offset `{input}`");
        }
        (h.parse()?, m.parse()?)
    } else if rest.len() == 4 && rest.bytes().all(|b| b.is_ascii_digit()) {
        (rest[0..2].parse()?, rest[2..4].parse()?)
    } else if (rest.len() == 1 || rest.len() == 2) && rest.bytes().all(|b| b.is_ascii_digit()) {
        (rest.parse()?, 0)
    } else {
        bail!("invalid offset `{input}`");
    };

    if hours > 18 || minutes > 59 || (hours == 18 && minutes > 0) {
        bail!("offset `{input}` out of range");
    }
    Ok(sign * (hours * 3600 + minutes * 60))
}

fn validate_iana_name(name: &str) -> Result<()> {
    if name.is_empty() || name.len() > 128 || name.starts_with('/') || name.ends_with('/') {
        bail!("invalid timezone identifier `{name}`");
    }
    for segment in name.split('/') {
        if segment.is_empty() || segment == "." || segment == ".." {
            bail!("invalid timezone identifier `{name}`");
        }
        if !segment
            .bytes()
            .all(|b| b.is_ascii_alphanumeric() || matches!(b, b'_' | b'-' | b'+'))
        {
            bail!("invalid timezone identifier `{name}`");
        }
    }
    Ok(())
}

fn read_tzif_file(path: &PathBuf) -> Result<Vec<u8>> {
    let file = fs::File::open(path)?;
    let mut bytes = Vec::new();
    file.take(MAX_TZIF_FILE_BYTES + 1).read_to_end(&mut bytes)?;
    if bytes.len() as u64 > MAX_TZIF_FILE_BYTES {
        bail!("TZif file exceeds size cap");
    }
    Ok(bytes)
}

impl TzifData {
    fn offset_at(&self, utc_epoch: i64) -> i32 {
        if self.transitions.is_empty() {
            if let Some(posix) = &self.posix_tz {
                return posix.offset_at(utc_epoch);
            }
            return self.ttinfos.first().map(|t| t.utoff).unwrap_or(0);
        }

        if let Some(&last_transition) = self.transitions.last() {
            if utc_epoch >= last_transition {
                if let Some(posix) = &self.posix_tz {
                    return posix.offset_at(utc_epoch);
                }
                let idx = *self.type_indices.last().unwrap_or(&0) as usize;
                return self.ttinfos.get(idx).map(|t| t.utoff).unwrap_or(0);
            }
        }

        match self.transitions.binary_search(&utc_epoch) {
            Ok(pos) => {
                let idx = self.type_indices.get(pos).copied().unwrap_or(0) as usize;
                self.ttinfos.get(idx).map(|t| t.utoff).unwrap_or(0)
            }
            Err(0) => {
                // Before first recorded transition: RFC 8536 says first non-DST type, else type 0.
                self.ttinfos
                    .iter()
                    .find(|t| !t.isdst)
                    .or_else(|| self.ttinfos.first())
                    .map(|t| t.utoff)
                    .unwrap_or(0)
            }
            Err(pos) => {
                let idx = self.type_indices.get(pos - 1).copied().unwrap_or(0) as usize;
                self.ttinfos.get(idx).map(|t| t.utoff).unwrap_or(0)
            }
        }
    }
}

fn read_be_u32(data: &[u8], offset: usize) -> Result<u32> {
    let slice: [u8; 4] = data
        .get(offset..offset + 4)
        .context("unexpected EOF in TZif")?
        .try_into()?;
    Ok(u32::from_be_bytes(slice))
}

fn read_be_i32(data: &[u8], offset: usize) -> Result<i32> {
    let slice: [u8; 4] = data
        .get(offset..offset + 4)
        .context("unexpected EOF in TZif")?
        .try_into()?;
    Ok(i32::from_be_bytes(slice))
}

fn read_be_i64(data: &[u8], offset: usize) -> Result<i64> {
    let slice: [u8; 8] = data
        .get(offset..offset + 8)
        .context("unexpected EOF in TZif")?
        .try_into()?;
    Ok(i64::from_be_bytes(slice))
}

fn parse_tzif_header(data: &[u8], offset: usize) -> Result<(u8, [usize; 6], usize)> {
    if data.get(offset..offset + 4) != Some(b"TZif") {
        bail!("invalid TZif magic header");
    }
    let version = *data.get(offset + 4).context("truncated TZif version")?;
    let counts = [
        read_be_u32(data, offset + 20)? as usize, // isutcnt
        read_be_u32(data, offset + 24)? as usize, // isstdcnt
        read_be_u32(data, offset + 28)? as usize, // leapcnt
        read_be_u32(data, offset + 32)? as usize, // timecnt
        read_be_u32(data, offset + 36)? as usize, // typecnt
        read_be_u32(data, offset + 40)? as usize, // charcnt
    ];
    Ok((version, counts, offset + 44))
}

/// Parses RFC 8536 TZif v1, v2, and v3 binary files.
pub fn parse_tzif(data: &[u8]) -> Result<TzifData> {
    let (version, counts1, body1_start) = parse_tzif_header(data, 0)?;
    let [isutcnt1, isstdcnt1, leapcnt1, timecnt1, typecnt1, charcnt1] = counts1;

    if version == b'2' || version == b'3' {
        let v1_body_len = timecnt1
            .checked_mul(5)
            .and_then(|v| v.checked_add(typecnt1.checked_mul(6)?))
            .and_then(|v| v.checked_add(charcnt1))
            .and_then(|v| v.checked_add(leapcnt1.checked_mul(8)?))
            .and_then(|v| v.checked_add(isstdcnt1))
            .and_then(|v| v.checked_add(isutcnt1))
            .context("TZif v1 section length overflow")?;
        let header2_offset = body1_start
            .checked_add(v1_body_len)
            .context("TZif v2 offset overflow")?;
        let (_, counts2, mut cursor) = parse_tzif_header(data, header2_offset)?;
        let [isutcnt, isstdcnt, leapcnt, timecnt, typecnt, charcnt] = counts2;

        let mut transitions = Vec::with_capacity(timecnt);
        for _ in 0..timecnt {
            transitions.push(read_be_i64(data, cursor)?);
            cursor += 8;
        }
        let type_indices = data
            .get(cursor..cursor + timecnt)
            .context("truncated TZif type indices")?
            .to_vec();
        cursor += timecnt;

        let mut ttinfos = Vec::with_capacity(typecnt);
        for _ in 0..typecnt {
            let utoff = read_be_i32(data, cursor)?;
            let isdst = *data.get(cursor + 4).context("truncated ttinfo")? != 0;
            ttinfos.push(TtInfo { utoff, isdst });
            cursor += 6;
        }

        let skip = charcnt
            .checked_add(leapcnt.checked_mul(12).context("leap overflow")?)
            .and_then(|v| v.checked_add(isstdcnt))
            .and_then(|v| v.checked_add(isutcnt))
            .context("TZif footer offset overflow")?;
        cursor = cursor.checked_add(skip).context("TZif cursor overflow")?;

        let posix_tz = if let Some(footer_slice) = data.get(cursor..) {
            if let Ok(footer_str) = std::str::from_utf8(footer_slice) {
                let inner = footer_str.trim();
                if !inner.is_empty() {
                    parse_posix_tz(inner).ok()
                } else {
                    None
                }
            } else {
                None
            }
        } else {
            None
        };

        Ok(TzifData {
            transitions,
            type_indices,
            ttinfos,
            posix_tz,
        })
    } else {
        // Version 1 (32-bit transition times)
        let mut cursor = body1_start;
        let mut transitions = Vec::with_capacity(timecnt1);
        for _ in 0..timecnt1 {
            transitions.push(i64::from(read_be_i32(data, cursor)?));
            cursor += 4;
        }
        let type_indices = data
            .get(cursor..cursor + timecnt1)
            .context("truncated TZif v1 type indices")?
            .to_vec();
        cursor += timecnt1;

        let mut ttinfos = Vec::with_capacity(typecnt1);
        for _ in 0..typecnt1 {
            let utoff = read_be_i32(data, cursor)?;
            let isdst = *data.get(cursor + 4).context("truncated v1 ttinfo")? != 0;
            ttinfos.push(TtInfo { utoff, isdst });
            cursor += 6;
        }
        Ok(TzifData {
            transitions,
            type_indices,
            ttinfos,
            posix_tz: None,
        })
    }
}

impl PosixTz {
    fn offset_at(&self, utc_epoch: i64) -> i32 {
        let Some(dst) = &self.dst else {
            return self.std_offset;
        };
        let approx_days = (utc_epoch + i64::from(self.std_offset)).div_euclid(SECONDS_PER_DAY);
        let (year, _, _) = civil_from_days(approx_days);

        let start_utc = dst.start.to_utc(year, self.std_offset);
        let end_utc = dst.end.to_utc(year, dst.dst_offset);

        let in_dst = if start_utc < end_utc {
            // Northern hemisphere
            utc_epoch >= start_utc && utc_epoch < end_utc
        } else {
            // Southern hemisphere (DST wraps across year boundary)
            utc_epoch >= start_utc || utc_epoch < end_utc
        };

        if in_dst {
            dst.dst_offset
        } else {
            self.std_offset
        }
    }
}

impl PosixRule {
    fn to_utc(self, year: i64, active_offset: i32) -> i64 {
        let day_epoch = match self {
            Self::MonthWeekDay {
                month,
                week,
                day,
                time_secs,
            } => {
                let first_days = days_from_civil(year, month, 1);
                let first_dow = Weekday::from_days_since_epoch(first_days).num_from_sunday();
                let mut offset_days = ((day + 7) - first_dow) % 7;
                if week < 5 {
                    offset_days += (week - 1) * 7;
                } else {
                    let dim = days_in_month(year, month);
                    while offset_days + 7 < dim {
                        offset_days += 7;
                    }
                }
                (first_days + i64::from(offset_days)) * SECONDS_PER_DAY + time_secs
            }
            Self::JulianNoLeap { day, time_secs } => {
                let jan1 = days_from_civil(year, 1, 1);
                let mut d = i64::from(day.saturating_sub(1));
                if is_leap_year(year) && day >= 60 {
                    d += 1;
                }
                (jan1 + d) * SECONDS_PER_DAY + time_secs
            }
            Self::JulianZeroBased { day, time_secs } => {
                let jan1 = days_from_civil(year, 1, 1);
                (jan1 + i64::from(day)) * SECONDS_PER_DAY + time_secs
            }
        };
        day_epoch - i64::from(active_offset)
    }
}

fn parse_posix_tz(input: &str) -> Result<PosixTz> {
    let mut rest = input.trim();
    let (_, after_std_name) = take_posix_tz_name(rest)?;
    let (std_west_offset, after_std_off) = take_posix_offset(after_std_name)?;
    // POSIX offsets are west-positive (e.g. EST5 means UTC-5), whereas UT offsets are east-positive.
    let std_offset = -std_west_offset;
    rest = after_std_off;

    if rest.is_empty() {
        return Ok(PosixTz {
            std_offset,
            dst: None,
        });
    }

    let (_, after_dst_name) = take_posix_tz_name(rest)?;
    let (dst_offset, after_dst_off) = if after_dst_name.is_empty() || after_dst_name.starts_with(',') {
        (std_offset + 3600, after_dst_name)
    } else {
        let (dst_west, rem) = take_posix_offset(after_dst_name)?;
        (-dst_west, rem)
    };

    let Some(rules_str) = after_dst_off.strip_prefix(',') else {
        return Ok(PosixTz {
            std_offset,
            dst: None,
        });
    };
    let (start_str, end_str) = rules_str
        .split_once(',')
        .context("expected start,end DST rules")?;
    let start = parse_posix_rule(start_str)?;
    let end = parse_posix_rule(end_str)?;

    Ok(PosixTz {
        std_offset,
        dst: Some(PosixDst {
            dst_offset,
            start,
            end,
        }),
    })
}

fn take_posix_tz_name(s: &str) -> Result<(&str, &str)> {
    if let Some(after_lt) = s.strip_prefix('<') {
        let end = after_lt
            .find('>')
            .context("unterminated quoted POSIX TZ name")?;
        Ok((&after_lt[..end], &after_lt[end + 1..]))
    } else {
        let len = s
            .bytes()
            .take_while(|b| b.is_ascii_alphabetic())
            .count();
        if len == 0 {
            bail!("missing POSIX TZ name in `{s}`");
        }
        Ok((&s[..len], &s[len..]))
    }
}

fn take_posix_offset(s: &str) -> Result<(i32, &str)> {
    let bytes = s.as_bytes();
    let mut i = 0;
    let sign = if i < bytes.len() && bytes[i] == b'-' {
        i += 1;
        -1
    } else if i < bytes.len() && bytes[i] == b'+' {
        i += 1;
        1
    } else {
        1
    };

    let (hours, next_i) = take_u32_digits(s, i)?;
    i = next_i;
    let mut minutes = 0u32;
    let mut seconds = 0u32;

    if i < bytes.len() && bytes[i] == b':' {
        i += 1;
        let (m, next_i) = take_u32_digits(s, i)?;
        minutes = m;
        i = next_i;
        if i < bytes.len() && bytes[i] == b':' {
            i += 1;
            let (sec, next_i) = take_u32_digits(s, i)?;
            seconds = sec;
            i = next_i;
        }
    }

    let total = sign * ((hours as i32) * 3600 + (minutes as i32) * 60 + (seconds as i32));
    Ok((total, &s[i..]))
}

fn take_u32_digits(s: &str, start: usize) -> Result<(u32, usize)> {
    let bytes = s.as_bytes();
    let mut i = start;
    while i < bytes.len() && bytes[i].is_ascii_digit() {
        i += 1;
    }
    if i == start {
        bail!("expected digits in `{s}`");
    }
    let val: u32 = s[start..i].parse()?;
    Ok((val, i))
}

fn parse_posix_rule(s: &str) -> Result<PosixRule> {
    let (date_part, time_part) = match s.split_once('/') {
        Some((d, t)) => (d, Some(t)),
        None => (s, None),
    };
    let time_secs = match time_part {
        Some(t) => {
            let (off, rem) = take_posix_offset(t)?;
            if !rem.is_empty() {
                bail!("unexpected trailing characters in POSIX rule time `{t}`");
            }
            i64::from(off)
        }
        None => 2 * SECONDS_PER_HOUR,
    };

    if let Some(m_rest) = date_part.strip_prefix('M') {
        let mut parts = m_rest.split('.');
        let month: u32 = parts.next().context("missing month")?.parse()?;
        let week: u32 = parts.next().context("missing week")?.parse()?;
        let day: u32 = parts.next().context("missing day")?.parse()?;
        if !(1..=12).contains(&month) || !(1..=5).contains(&week) || day > 6 {
            bail!("invalid M-rule `{s}`");
        }
        Ok(PosixRule::MonthWeekDay {
            month,
            week,
            day,
            time_secs,
        })
    } else if let Some(j_rest) = date_part.strip_prefix('J') {
        let day: u32 = j_rest.parse()?;
        if !(1..=365).contains(&day) {
            bail!("invalid J-rule `{s}`");
        }
        Ok(PosixRule::JulianNoLeap { day, time_secs })
    } else {
        let day: u32 = date_part.parse()?;
        if day > 365 {
            bail!("invalid julian rule `{s}`");
        }
        Ok(PosixRule::JulianZeroBased { day, time_secs })
    }
}

/// Parses month abbreviations or full English month names into 1..=12.
pub fn parse_month_name(s: &str) -> Option<u32> {
    match s.trim().trim_end_matches('.').to_ascii_lowercase().as_str() {
        "jan" | "january" => Some(1),
        "feb" | "february" => Some(2),
        "mar" | "march" => Some(3),
        "apr" | "april" => Some(4),
        "may" => Some(5),
        "jun" | "june" => Some(6),
        "jul" | "july" => Some(7),
        "aug" | "august" => Some(8),
        "sep" | "sept" | "september" => Some(9),
        "oct" | "october" => Some(10),
        "nov" | "november" => Some(11),
        "dec" | "december" => Some(12),
        _ => None,
    }
}

/// Parses 12-hour (`3pm`, `11:30am`, `12:00 PM`) or 24-hour (`15:00`, `09:30`) wall-clock time.
pub fn parse_clock_time(s: &str) -> Option<(u32, u32)> {
    let trimmed = s.trim();
    let lower = trimmed.to_ascii_lowercase();
    let (core, meridiem) = if let Some(c) = lower.strip_suffix("am") {
        (c.trim(), Some(false))
    } else if let Some(c) = lower.strip_suffix("pm") {
        (c.trim(), Some(true))
    } else {
        (lower.as_str(), None)
    };

    let (h_raw, m_raw): (u32, u32) = if let Some((h, m)) = core.split_once(':') {
        (h.trim().parse().ok()?, m.trim().parse().ok()?)
    } else if meridiem.is_some() {
        (core.parse().ok()?, 0)
    } else {
        return None;
    };

    if m_raw > 59 {
        return None;
    }

    let hour = match meridiem {
        Some(is_pm) => {
            if h_raw == 0 || h_raw > 12 {
                return None;
            }
            match (h_raw, is_pm) {
                (12, false) => 0,
                (12, true) => 12,
                (h, false) => h,
                (h, true) => h + 12,
            }
        }
        None => {
            if h_raw > 23 {
                return None;
            }
            h_raw
        }
    };
    Some((hour, m_raw))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn rfc3339_round_trip_and_offsets() {
        let epoch = parse_rfc3339("2026-05-12T15:30:45Z").unwrap();
        assert_eq!(format_rfc3339_utc(epoch as u64), "2026-05-12T15:30:45Z");

        let with_offset = parse_rfc3339("2026-05-12T18:30:45.123+03:00").unwrap();
        assert_eq!(with_offset, epoch);

        let neg_offset = parse_rfc3339("2026-05-12T08:30:45-07:00").unwrap();
        assert_eq!(neg_offset, epoch);

        assert!(parse_rfc3339("2026-02-29T00:00:00Z").is_err());
        assert!(parse_rfc3339("2024-02-29T00:00:00Z").is_ok());
    }

    #[test]
    fn duration_parsing_supports_simple_and_compound() {
        assert_eq!(parse_duration("5h").unwrap(), 5 * 3600);
        assert_eq!(parse_duration("30m").unwrap(), 30 * 60);
        assert_eq!(parse_duration("90s").unwrap(), 90);
        assert_eq!(parse_duration("2d").unwrap(), 2 * 86_400);
        assert_eq!(parse_duration("1h30m").unwrap(), 5400);
        assert_eq!(parse_duration("2d4h15m10s").unwrap(), 2 * 86_400 + 4 * 3600 + 15 * 60 + 10);
        assert!(parse_duration("").is_err());
        assert!(parse_duration("0s").is_err());
        assert!(parse_duration("12x").is_err());
    }

    #[test]
    fn tzif_dst_transitions_and_weekly_rollover() {
        let la = TimeZone::parse("America/Los_Angeles").unwrap();
        // 2026-03-08 is US DST spring forward in America/Los_Angeles (02:00 PST -> 03:00 PDT).
        // Before DST: 2026-03-07T12:00:00 local = UTC-8 => 20:00:00Z
        let before_dst = la.local_to_utc(2026, 3, 7, 12, 0, 0);
        assert_eq!(format_rfc3339_utc(before_dst as u64), "2026-03-07T20:00:00Z");

        // After DST: 2026-03-09T12:00:00 local = UTC-7 => 19:00:00Z
        let after_dst = la.local_to_utc(2026, 3, 9, 12, 0, 0);
        assert_eq!(format_rfc3339_utc(after_dst as u64), "2026-03-09T19:00:00Z");

        // Weekly reset across DST boundary: now is Sat 2026-03-07 12:00 PST, target Sun 13:00 local.
        // Sun 2026-03-08 13:00 PDT = 20:00:00Z (24 hours later, not 25 hours, because DST sprung forward!)
        let reset = next_weekly_reset(Weekday::Sunday, 13, 0, &la, before_dst as u64).unwrap();
        assert_eq!(format_rfc3339_utc(reset), "2026-03-08T20:00:00Z");

        // Exactly at reset time rolls forward 7 days.
        let next_week = next_weekly_reset(Weekday::Sunday, 13, 0, &la, reset).unwrap();
        assert_eq!(format_rfc3339_utc(next_week), "2026-03-15T20:00:00Z");
    }

    #[test]
    fn fixed_offset_timezone_and_weekly_reset() {
        let tz = TimeZone::parse("+03:00").unwrap();
        // 2026-05-10 is Sunday. At 10:00Z (13:00+03:00), next Sunday 13:00+03:00 is 2026-05-17T10:00:00Z.
        let now = parse_rfc3339_u64("2026-05-10T10:00:00Z").unwrap();
        let next = next_weekly_reset(Weekday::Sunday, 13, 0, &tz, now).unwrap();
        assert_eq!(format_rfc3339_utc(next), "2026-05-17T10:00:00Z");

        // One second earlier -> resets in 1 second!
        let just_before = next_weekly_reset(Weekday::Sunday, 13, 0, &tz, now - 1).unwrap();
        assert_eq!(just_before, now);
    }

    #[test]
    fn iana_name_validation_blocks_path_traversal() {
        assert!(TimeZone::parse("../etc/passwd").is_err());
        assert!(TimeZone::parse("/etc/passwd").is_err());
        assert!(TimeZone::parse("America/../Etc/UTC").is_err());
    }

    #[test]
    fn clock_time_parsing_handles_12h_and_24h() {
        assert_eq!(parse_clock_time("3pm"), Some((15, 0)));
        assert_eq!(parse_clock_time("12am"), Some((0, 0)));
        assert_eq!(parse_clock_time("12pm"), Some((12, 0)));
        assert_eq!(parse_clock_time("11:30 PM"), Some((23, 30)));
        assert_eq!(parse_clock_time("09:15"), Some((9, 15)));
        assert_eq!(parse_clock_time("24:00"), None);
    }
}
