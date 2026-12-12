//! Receipt times for clocks and lists shown on screen. `Instant` stands
//! still while the tablet sleeps (on Linux it is CLOCK_MONOTONIC, which
//! leaves suspend out), so a clock aged by it after a night asleep would
//! still show the night's time as left. The kernel's uptime counts suspend:
//! [`now`] adds the time slept since its first reading to `Instant::now()`,
//! so the difference of two of its instants is the real time gone by.
//! Waits and timeouts keep `Instant`, which the stream and retry timers use.
//! Where there is no /proc/uptime it is `Instant::now()`.

use std::sync::Mutex;
use std::time::{Duration, Instant};

static CLOCK: Mutex<BootClock> = Mutex::new(BootClock { base: None, slept: Duration::ZERO });

/// `Instant::now()` plus the time slept since the first call. Only compare
/// it with other instants from here.
pub fn now() -> Instant {
    // Uptime first: a delay between the two reads then makes the time slept
    // come out short, which the largest-reading rule drops, never long.
    let uptime = std::fs::read_to_string("/proc/uptime").ok().and_then(|text| parse_uptime(&text));
    let instant = Instant::now();
    CLOCK.lock().unwrap_or_else(|poisoned| poisoned.into_inner()).reading(instant, uptime)
}

struct BootClock {
    base: Option<(Instant, Duration)>,
    slept: Duration,
}

impl BootClock {
    fn reading(&mut self, instant: Instant, uptime: Option<Duration>) -> Instant {
        if let Some(uptime) = uptime {
            let (base_instant, base_uptime) = *self.base.get_or_insert((instant, uptime));
            let awake = instant.saturating_duration_since(base_instant);
            // Uptime counts hundredths of a second, so a reading can come out
            // a little short or long. Keeping the largest makes the noise one
            // hundredth at most, once, and never moves an instant back.
            self.slept = self.slept.max(uptime.saturating_sub(base_uptime).saturating_sub(awake));
        }
        instant + self.slept
    }
}

/// The first field of /proc/uptime: seconds since boot, suspend included.
fn parse_uptime(text: &str) -> Option<Duration> {
    let field = text.split_whitespace().next()?;
    let (seconds, fraction) = field.split_once('.').unwrap_or((field, ""));
    if fraction.len() > 9 || !fraction.bytes().all(|byte| byte.is_ascii_digit()) {
        return None;
    }
    let nanos = if fraction.is_empty() { 0 } else { format!("{fraction:0<9}").parse().ok()? };
    Some(Duration::new(seconds.parse().ok()?, nanos))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn time_asleep_counts_as_time_gone_by() {
        let start = Instant::now();
        let mut clock = BootClock { base: None, slept: Duration::ZERO };
        let first = clock.reading(start, Some(Duration::from_secs(100)));
        assert_eq!(first, start);
        // Two seconds awake.
        let awake = clock.reading(start + Duration::from_secs(2), Some(Duration::from_secs(102)));
        assert_eq!(awake - first, Duration::from_secs(2));
        // Then an hour asleep and one more second awake.
        let woke = clock.reading(start + Duration::from_secs(3), Some(Duration::from_secs(3703)));
        assert_eq!(woke - first, Duration::from_secs(3703 - 100));
        assert_eq!(woke - awake, Duration::from_secs(3601));
    }

    #[test]
    fn reading_noise_never_moves_an_instant_back() {
        let start = Instant::now();
        let mut clock = BootClock { base: None, slept: Duration::ZERO };
        clock.reading(start, Some(Duration::from_millis(100_000)));
        // Uptime rounded up, then down: 10 ms of noise, kept once.
        let up = clock.reading(start + Duration::from_millis(1_000), Some(Duration::from_millis(101_010)));
        let down = clock.reading(start + Duration::from_millis(1_500), Some(Duration::from_millis(101_490)));
        assert!(down > up);
        assert_eq!(down - start, Duration::from_millis(1_510));
    }

    #[test]
    fn without_an_uptime_it_is_the_monotonic_clock() {
        let start = Instant::now();
        let mut clock = BootClock { base: None, slept: Duration::ZERO };
        assert_eq!(clock.reading(start, None), start);
        assert_eq!(clock.reading(start + Duration::from_secs(5), None), start + Duration::from_secs(5));
        // A lost reading keeps the time slept so far.
        clock.reading(start + Duration::from_secs(6), Some(Duration::from_secs(10)));
        clock.reading(start + Duration::from_secs(7), Some(Duration::from_secs(71)));
        assert_eq!(clock.reading(start + Duration::from_secs(8), None), start + Duration::from_secs(68));
    }

    #[test]
    fn parses_the_kernel_uptime_line() {
        assert_eq!(parse_uptime("17147.13 61522.49\n"), Some(Duration::from_millis(17_147_130)));
        assert_eq!(parse_uptime(""), None);
        assert_eq!(parse_uptime("soon 1.0"), None);
        assert_eq!(parse_uptime("-4.00 1.0"), None);
    }

    #[test]
    fn the_shared_clock_runs_forward() {
        let first = now();
        let second = now();
        assert!(second >= first);
    }
}
