use std::collections::{BTreeMap, BTreeSet};

use anyhow::{bail, Context, Result};
use serde::Serialize;

use crate::paths::AppPaths;
use crate::state::{self, CooldownSpec, HandoffSpec, Profile, State, StateLock};
use crate::time::{format_rfc3339_utc, next_weekly_reset, TimeZone, Weekday};
use crate::transcript::{self, TranscriptSummary};

#[derive(Debug, Clone, PartialEq, Eq, Serialize)]
pub struct EffectiveCooldown {
    pub until: u64,
    pub until_rfc3339: String,
    pub source: String,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub kind: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub reason: Option<String>,
    pub remaining_secs: u64,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize)]
pub struct CandidateSummary {
    pub name: String,
    pub priority: i32,
    pub active: bool,
    pub has_5h_window: bool,
    pub usage_5h_tokens: u64,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub next_weekly_reset: Option<u64>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub next_weekly_reset_rfc3339: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub last_used_at: Option<u64>,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize)]
pub struct RecommendResult {
    pub recommended: Option<String>,
    pub active: Option<String>,
    pub switched: bool,
    pub candidates: Vec<CandidateSummary>,
    pub next_available_at: Option<u64>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub next_available_at_rfc3339: Option<String>,
    pub next_available_profile: Option<String>,
}

#[derive(Debug, Clone, Serialize)]
pub struct FailoverResult {
    pub from: String,
    pub to: Option<String>,
    pub cooldown_until: u64,
    pub cooldown_until_rfc3339: String,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub cooldown_kind: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub cooldown_reason: Option<String>,
    pub next_available_at: Option<u64>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub next_available_at_rfc3339: Option<String>,
    pub next_available_profile: Option<String>,
    pub handoffs: BTreeMap<String, HandoffSpec>,
}

#[derive(Debug)]
pub enum FailoverError {
    CasMismatch {
        expected: String,
        actual: Option<String>,
    },
    Other(anyhow::Error),
}

impl From<anyhow::Error> for FailoverError {
    fn from(value: anyhow::Error) -> Self {
        Self::Other(value)
    }
}

pub struct FailoverOptions<'a> {
    pub from: Option<&'a str>,
    pub if_active: Option<&'a str>,
    pub to: Option<&'a str>,
    pub duration_secs: Option<u64>,
    pub until_epoch: Option<u64>,
    pub kind: Option<&'a str>,
    pub reason: Option<&'a str>,
    pub scan_transcripts: bool,
    pub now_epoch: u64,
}

pub fn compute_effective_cooldown(
    profile: &Profile,
    transcript: Option<&TranscriptSummary>,
    now_epoch: u64,
) -> Option<EffectiveCooldown> {
    let manual = profile
        .cooldown
        .as_ref()
        .filter(|c| c.until > now_epoch);
    let jsonl = transcript
        .and_then(|t| t.rate_limit.as_ref())
        .filter(|r| r.until > now_epoch);

    match (manual, jsonl) {
        (None, None) => None,
        (Some(m), None) => Some(EffectiveCooldown {
            until: m.until,
            until_rfc3339: format_rfc3339_utc(m.until),
            source: "manual".to_owned(),
            kind: m.kind.clone(),
            reason: m.reason.clone(),
            remaining_secs: m.until.saturating_sub(now_epoch),
        }),
        (None, Some(j)) => Some(EffectiveCooldown {
            until: j.until,
            until_rfc3339: format_rfc3339_utc(j.until),
            source: "jsonl".to_owned(),
            kind: Some(j.kind.clone()),
            reason: Some(j.reason.clone()),
            remaining_secs: j.until.saturating_sub(now_epoch),
        }),
        (Some(m), Some(j)) => {
            if m.until >= j.until {
                Some(EffectiveCooldown {
                    until: m.until,
                    until_rfc3339: format_rfc3339_utc(m.until),
                    source: "manual".to_owned(),
                    kind: m.kind.clone().or_else(|| Some(j.kind.clone())),
                    reason: m.reason.clone().or_else(|| Some(j.reason.clone())),
                    remaining_secs: m.until.saturating_sub(now_epoch),
                })
            } else {
                Some(EffectiveCooldown {
                    until: j.until,
                    until_rfc3339: format_rfc3339_utc(j.until),
                    source: "jsonl".to_owned(),
                    kind: Some(j.kind.clone()),
                    reason: Some(j.reason.clone()),
                    remaining_secs: j.until.saturating_sub(now_epoch),
                })
            }
        }
    }
}

pub fn next_weekly_reset_for_profile(
    profile: &Profile,
    default_tz: Option<&str>,
    now_epoch: u64,
) -> Option<u64> {
    let weekly = profile.schedule.as_ref()?.weekly_reset.as_ref()?;
    let weekday = Weekday::parse(&weekly.weekday).ok()?;
    let tz_name = weekly
        .tz
        .as_deref()
        .or(default_tz)
        .unwrap_or("UTC");
    let tz = TimeZone::parse(tz_name).ok()?;
    next_weekly_reset(weekday, weekly.hour, weekly.minute, &tz, now_epoch).ok()
}

pub fn collect_transcripts(
    state: &State,
    enabled: bool,
    now_epoch: u64,
) -> BTreeMap<String, TranscriptSummary> {
    let mut map = BTreeMap::new();
    if !enabled {
        return map;
    }
    for (name, profile) in &state.profiles {
        map.insert(
            name.clone(),
            transcript::scan_profile(&profile.config_dir, now_epoch),
        );
    }
    map
}

pub fn next_available_across_enabled(
    state: &State,
    transcripts: &BTreeMap<String, TranscriptSummary>,
    now_epoch: u64,
) -> (Option<u64>, Option<String>) {
    let mut earliest: Option<(u64, String)> = None;
    for (name, profile) in &state.profiles {
        if !profile.enabled {
            continue;
        }
        if let Some(cd) = compute_effective_cooldown(profile, transcripts.get(name), now_epoch) {
            let is_earlier = match &earliest {
                None => true,
                Some((ts, prev_name)) => cd.until < *ts || (cd.until == *ts && name < prev_name),
            };
            if is_earlier {
                earliest = Some((cd.until, name.clone()));
            }
        }
    }
    match earliest {
        Some((ts, name)) => (Some(ts), Some(name)),
        None => (None, None),
    }
}

pub fn recommend_from_state(
    state: &State,
    transcripts: &BTreeMap<String, TranscriptSummary>,
    excluded: &BTreeSet<String>,
    now_epoch: u64,
) -> RecommendResult {
    let mut eligible: Vec<CandidateSummary> = Vec::new();

    for (name, profile) in &state.profiles {
        if !profile.enabled || excluded.contains(name) {
            continue;
        }
        if compute_effective_cooldown(profile, transcripts.get(name), now_epoch).is_some() {
            continue;
        }
        let is_active = state.active.as_deref() == Some(name.as_str());
        let has_5h_window = profile
            .schedule
            .as_ref()
            .is_some_and(|s| s.has_5h_window);
        let usage_5h_tokens = transcripts
            .get(name)
            .map(|t| t.usage.window_5h.total_tokens)
            .unwrap_or(0);
        let next_reset = next_weekly_reset_for_profile(profile, state.timezone.as_deref(), now_epoch);

        eligible.push(CandidateSummary {
            name: name.clone(),
            priority: profile.priority,
            active: is_active,
            has_5h_window,
            usage_5h_tokens,
            next_weekly_reset: next_reset,
            next_weekly_reset_rfc3339: next_reset.map(format_rfc3339_utc),
            last_used_at: profile.last_used_at,
        });
    }

    // Deterministic ranking:
    // 1) lowest priority ascending
    // 2) prefer non-active when rotating/tie-breaking
    // 3) prefer no 5h window pressure (has_5h_window == false or 5h usage == 0), then lowest 5h usage
    // 4) soonest upcoming weekly_reset (use expiring weekly quota first)
    // 5) least recently used (last_used_at ascending, None earliest)
    // 6) lexicographical name
    eligible.sort_by(|a, b| {
        let key = |c: &CandidateSummary| {
            let has_5h_pressure = c.has_5h_window && c.usage_5h_tokens > 0;
            let weekly_key = match c.next_weekly_reset {
                Some(ts) => (false, ts),
                None => (true, u64::MAX),
            };
            (
                c.priority,
                c.active,
                has_5h_pressure,
                c.usage_5h_tokens,
                weekly_key,
                c.last_used_at.unwrap_or(0),
            )
        };
        key(a).cmp(&key(b)).then_with(|| a.name.cmp(&b.name))
    });

    let recommended = eligible.first().map(|c| c.name.clone());
    let (next_available_at, next_available_profile) = if recommended.is_none() {
        next_available_across_enabled(state, transcripts, now_epoch)
    } else {
        (None, None)
    };

    RecommendResult {
        recommended,
        active: state.active.clone(),
        switched: false,
        candidates: eligible,
        next_available_at,
        next_available_at_rfc3339: next_available_at.map(format_rfc3339_utc),
        next_available_profile,
    }
}

pub fn execute_failover(
    paths: &AppPaths,
    options: &FailoverOptions<'_>,
) -> std::result::Result<FailoverResult, FailoverError> {
    let _lock = StateLock::acquire(paths)?;
    let mut state = state::load(paths)?;

    if let Some(expected_active) = options.if_active {
        if state.active.as_deref() != Some(expected_active) {
            return Err(FailoverError::CasMismatch {
                expected: expected_active.to_owned(),
                actual: state.active.clone(),
            });
        }
    }

    let from_name = match options.from {
        Some(name) => name.to_owned(),
        None => state
            .active
            .clone()
            .context("no active profile to fail over from; pass --from NAME or select an active profile")?,
    };

    if !state.profiles.contains_key(&from_name) {
        return Err(FailoverError::Other(anyhow::anyhow!(
            "profile `{from_name}` does not exist"
        )));
    }

    let transcripts = collect_transcripts(&state, options.scan_transcripts, options.now_epoch);

    let (cooldown_until, resolved_kind, resolved_reason) = resolve_failover_cooldown(
        &state,
        &from_name,
        transcripts.get(&from_name),
        options,
    )?;

    if let Some(from_profile) = state.profiles.get_mut(&from_name) {
        from_profile.cooldown = Some(CooldownSpec {
            until: cooldown_until,
            kind: resolved_kind.clone(),
            reason: resolved_reason.clone(),
            set_at: Some(options.now_epoch),
        });
    }

    let target = if let Some(explicit_to) = options.to {
        if explicit_to == from_name {
            return Err(FailoverError::Other(anyhow::anyhow!(
                "--to `{explicit_to}` cannot be the same as failing-over profile `{from_name}`"
            )));
        }
        let target_profile = state
            .profiles
            .get(explicit_to)
            .with_context(|| format!("target profile `{explicit_to}` does not exist"))?;
        if !target_profile.enabled {
            return Err(FailoverError::Other(anyhow::anyhow!(
                "target profile `{explicit_to}` is disabled"
            )));
        }
        Some(explicit_to.to_owned())
    } else {
        let mut excluded = BTreeSet::new();
        excluded.insert(from_name.clone());
        let rec = recommend_from_state(&state, &transcripts, &excluded, options.now_epoch);
        rec.recommended
    };

    if let Some(ref to_name) = target {
        state.active = Some(to_name.clone());
        if let Some(p) = state.profiles.get_mut(to_name) {
            p.last_used_at = Some(options.now_epoch);
        }
    }

    // Always persist cooldown on `from` (and updated `active` if replacement found).
    state::save(paths, &state)?;

    let (next_available_at, next_available_profile) = if target.is_none() {
        next_available_across_enabled(&state, &transcripts, options.now_epoch)
    } else {
        (None, None)
    };

    Ok(FailoverResult {
        from: from_name,
        to: target,
        cooldown_until,
        cooldown_until_rfc3339: format_rfc3339_utc(cooldown_until),
        cooldown_kind: resolved_kind,
        cooldown_reason: resolved_reason,
        next_available_at,
        next_available_at_rfc3339: next_available_at.map(format_rfc3339_utc),
        next_available_profile,
        handoffs: state.handoffs.clone(),
    })
}

fn resolve_failover_cooldown(
    state: &State,
    from_name: &str,
    from_transcript: Option<&TranscriptSummary>,
    options: &FailoverOptions<'_>,
) -> Result<(u64, Option<String>, Option<String>)> {
    if let Some(dur) = options.duration_secs {
        let until = options
            .now_epoch
            .checked_add(dur)
            .context("cooldown timestamp overflow")?;
        return Ok((
            until,
            Some(options.kind.unwrap_or("manual").to_owned()),
            options.reason.map(str::to_owned),
        ));
    }

    if let Some(until) = options.until_epoch {
        if until <= options.now_epoch {
            bail!("--until timestamp must be in the future");
        }
        return Ok((
            until,
            Some(options.kind.unwrap_or("manual").to_owned()),
            options.reason.map(str::to_owned),
        ));
    }

    // Derive from JSONL observed rate limit if active.
    if let Some(rl) = from_transcript
        .and_then(|t| t.rate_limit.as_ref())
        .filter(|r| r.until > options.now_epoch)
    {
        return Ok((
            rl.until,
            Some(options.kind.unwrap_or(&rl.kind).to_owned()),
            Some(options.reason.unwrap_or(&rl.reason).to_owned()),
        ));
    }

    // Derive from configured weekly reset schedule if present.
    let profile = &state.profiles[from_name];
    if let Some(next_reset) =
        next_weekly_reset_for_profile(profile, state.timezone.as_deref(), options.now_epoch)
    {
        return Ok((
            next_reset,
            Some(options.kind.unwrap_or("weekly").to_owned()),
            Some(
                options
                    .reason
                    .unwrap_or("weekly reset schedule")
                    .to_owned(),
            ),
        ));
    }

    bail!(
        "could not determine cooldown duration for `{from_name}`; pass `--for <DURATION>` (e.g. `--for 5h`) or `--until <RFC3339>`, or configure a weekly reset schedule"
    )
}

#[cfg(test)]
mod tests {
    use std::path::PathBuf;

    use super::*;
    use crate::state::{ProfileSchedule, WeeklyResetSpec};
    use crate::time::parse_rfc3339_u64;
    use crate::transcript::ObservedRateLimit;

    fn make_profile(name: &str) -> Profile {
        Profile::new(PathBuf::from(format!("/tmp/profiles/{name}")))
    }

    #[test]
    fn effective_cooldown_merges_manual_and_jsonl_by_max() {
        let now = 1_700_000_000;
        let mut profile = make_profile("alpha");
        profile.cooldown = Some(CooldownSpec {
            until: now + 3600,
            kind: Some("manual".to_owned()),
            reason: Some("manual pause".to_owned()),
            set_at: Some(now),
        });

        let mut summary = TranscriptSummary::default();
        summary.rate_limit = Some(ObservedRateLimit {
            until: now + 7200,
            until_rfc3339: format_rfc3339_utc(now + 7200),
            kind: "5h".to_owned(),
            observed_at: now - 10,
            reason: "You've hit your 5-hour limit".to_owned(),
        });

        let eff = compute_effective_cooldown(&profile, Some(&summary), now).unwrap();
        assert_eq!(eff.source, "jsonl");
        assert_eq!(eff.until, now + 7200);
        assert_eq!(eff.remaining_secs, 7200);

        // When manual is later than JSONL, manual wins.
        profile.cooldown.as_mut().unwrap().until = now + 10_800;
        let eff2 = compute_effective_cooldown(&profile, Some(&summary), now).unwrap();
        assert_eq!(eff2.source, "manual");
        assert_eq!(eff2.until, now + 10_800);
    }

    #[test]
    fn recommend_ranks_by_priority_active_5h_weekly_lru_name() {
        // 2026-05-10T10:00:00Z is Sunday.
        let now = parse_rfc3339_u64("2026-05-10T10:00:00Z").unwrap();
        let mut state = State {
            version: 1,
            active: Some("acct_a".to_owned()),
            timezone: Some("UTC".to_owned()),
            ..State::default()
        };

        // acct_a: priority 0, active
        let mut a = make_profile("acct_a");
        a.priority = 0;
        // acct_b: priority 0, inactive, resets Tuesday 12:00Z (sooner)
        let mut b = make_profile("acct_b");
        b.priority = 0;
        b.schedule = Some(ProfileSchedule {
            weekly_reset: Some(WeeklyResetSpec {
                weekday: "tuesday".to_owned(),
                hour: 12,
                minute: 0,
                tz: Some("UTC".to_owned()),
            }),
            has_5h_window: false,
        });
        // acct_c: priority 0, inactive, resets Thursday 12:00Z (later)
        let mut c = make_profile("acct_c");
        c.priority = 0;
        c.schedule = Some(ProfileSchedule {
            weekly_reset: Some(WeeklyResetSpec {
                weekday: "thursday".to_owned(),
                hour: 12,
                minute: 0,
                tz: Some("UTC".to_owned()),
            }),
            has_5h_window: false,
        });
        // acct_d: priority -1 (highest priority), but in cooldown!
        let mut d = make_profile("acct_d");
        d.priority = -1;
        d.cooldown = Some(CooldownSpec {
            until: now + 3600,
            kind: Some("5h".to_owned()),
            reason: None,
            set_at: Some(now),
        });

        state.profiles.insert("acct_a".to_owned(), a);
        state.profiles.insert("acct_b".to_owned(), b);
        state.profiles.insert("acct_c".to_owned(), c);
        state.profiles.insert("acct_d".to_owned(), d);

        let transcripts = BTreeMap::new();
        let rec = recommend_from_state(&state, &transcripts, &BTreeSet::new(), now);
        // acct_d is cooled down; acct_b beats acct_c (sooner weekly reset) and acct_a (non-active).
        assert_eq!(rec.recommended.as_deref(), Some("acct_b"));
        assert_eq!(
            rec.candidates
                .iter()
                .map(|c| c.name.as_str())
                .collect::<Vec<_>>(),
            vec!["acct_b", "acct_c", "acct_a"]
        );
    }

    #[test]
    fn recommend_prefers_no_5h_pressure_and_returns_next_available_when_all_cooled() {
        let now = 1_700_000_000;
        let mut state = State {
            version: 1,
            ..State::default()
        };

        let mut p1 = make_profile("p1");
        p1.schedule = Some(ProfileSchedule {
            weekly_reset: None,
            has_5h_window: true,
        });
        let p2 = make_profile("p2");

        state.profiles.insert("p1".to_owned(), p1);
        state.profiles.insert("p2".to_owned(), p2);

        let mut transcripts = BTreeMap::new();
        let mut t1 = TranscriptSummary::default();
        t1.usage.window_5h.total_tokens = 50_000;
        let mut t2 = TranscriptSummary::default();
        t2.usage.window_5h.total_tokens = 50_000;
        transcripts.insert("p1".to_owned(), t1);
        transcripts.insert("p2".to_owned(), t2);

        let rec = recommend_from_state(&state, &transcripts, &BTreeSet::new(), now);
        assert_eq!(rec.recommended.as_deref(), Some("p2"));

        // Put both into cooldown -> returns None + earliest next_available_at
        state.profiles.get_mut("p1").unwrap().cooldown = Some(CooldownSpec {
            until: now + 5000,
            kind: None,
            reason: None,
            set_at: None,
        });
        state.profiles.get_mut("p2").unwrap().cooldown = Some(CooldownSpec {
            until: now + 1800,
            kind: None,
            reason: None,
            set_at: None,
        });
        let none = recommend_from_state(&state, &transcripts, &BTreeSet::new(), now);
        assert_eq!(none.recommended, None);
        assert_eq!(none.next_available_at, Some(now + 1800));
        assert_eq!(none.next_available_profile.as_deref(), Some("p2"));
    }
}
