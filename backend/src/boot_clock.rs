//! Receipt times for clocks and lists shown on screen. `Instant` stands
//! still while the tablet sleeps (on Linux it is CLOCK_MONOTONIC, which
//! leaves suspend out), so a clock aged by it after a night asleep would
//! still show the night's time as left. The kernel's uptime counts suspend:
//! [`now`] adds the time slept since its first reading to `Instant::now()`,
//! so the difference of two of its instants is the real time gone by.
//! Waits and timeouts that should end on waking run on
//! [`crate::wake_timer`], which counts suspend too. Where there is no
//! /proc/uptime it is `Instant::now()`.
//!
//! Test-endpoint builds can also [`simulate_sleep`]: router scenarios have
//! no suspend to put the backend through, so the time slept is added here,
//! and [`crate::wake_timer`] ends the waits it covers.

use std::sync::Mutex;
use std::time::{Duration, Instant};

static CLOCK: Mutex<BootClock> = Mutex::new(BootClock { base: None, slept: Duration::ZERO });

/// The most uptime that may pass around the first reading's instant before
/// it is taken again. Uptime counts hundredths, so one tick is usual.
const BASE_GAP: Duration = Duration::from_millis(50);
/// How many times the first reading is taken before its gap is accepted.
const BASE_ATTEMPTS: usize = 3;

/// `Instant::now()` plus the time slept since the first call. Only compare
/// it with other instants from here.
pub fn now() -> Instant {
    let mut clock = CLOCK.lock().unwrap_or_else(|poisoned| poisoned.into_inner());
    let (instant, uptime) = clock.sample(read_uptime, Instant::now);
    let reading = clock.reading(instant, uptime);
    // In this crate's own tests the clock is tokio's, which a paused test
    // moves by hand: a deadline on it then lands exactly on tokio's timers,
    // however slow the host, with no uptime noise between two readings. The
    // uptime arithmetic above still runs here, and has tests of its own.
    #[cfg(test)]
    let reading = {
        let _ = reading;
        tokio::time::Instant::now().into_std()
    };
    #[cfg(feature = "test-endpoint")]
    let reading = reading + simulated::slept();
    reading
}

/// A suspend of `duration` for router scenarios (test-endpoint builds only):
/// every later reading moves on by it, as uptime would after a real sleep,
/// and every [`crate::wake_timer`] wait it covers ends, while `Instant` and
/// tokio's timers stand still, as they do in a suspend.
#[cfg(feature = "test-endpoint")]
// Called by the router's test requests; unused in a build without them.
#[allow(dead_code)]
pub fn simulate_sleep(duration: Duration) {
    simulated::add(duration);
    crate::wake_timer::woke();
}

/// The time [`simulate_sleep`] has added so far.
#[cfg(feature = "test-endpoint")]
pub(crate) fn simulated_sleep() -> Duration {
    simulated::slept()
}

#[cfg(feature = "test-endpoint")]
mod simulated {
    use std::sync::atomic::{AtomicU64, Ordering};
    use std::time::Duration;

    // One sleep for the whole backend a router scenario runs; in this
    // crate's own tests one per thread, as each tokio test runs on its own,
    // so a test's sleep reaches no other test running beside it.
    #[cfg(not(test))]
    static SLEPT_NANOS: AtomicU64 = AtomicU64::new(0);
    #[cfg(test)]
    thread_local! {
        static SLEPT_NANOS: AtomicU64 = const { AtomicU64::new(0) };
    }

    #[cfg(not(test))]
    fn with<R>(read: impl FnOnce(&AtomicU64) -> R) -> R {
        read(&SLEPT_NANOS)
    }

    #[cfg(test)]
    fn with<R>(read: impl FnOnce(&AtomicU64) -> R) -> R {
        SLEPT_NANOS.with(read)
    }

    pub(super) fn add(duration: Duration) {
        let nanos = u64::try_from(duration.as_nanos()).unwrap_or(u64::MAX);
        with(|slept| {
            let _ = slept.fetch_update(Ordering::SeqCst, Ordering::SeqCst, |total| Some(total.saturating_add(nanos)));
        });
    }

    pub(super) fn slept() -> Duration {
        Duration::from_nanos(with(|slept| slept.load(Ordering::SeqCst)))
    }
}

fn read_uptime() -> Option<Duration> {
    std::fs::read_to_string("/proc/uptime").ok().and_then(|text| parse_uptime(&text))
}

struct BootClock {
    base: Option<(Instant, Duration)>,
    slept: Duration,
}

impl BootClock {
    /// One reading of both clocks, uptime first: a delay between the two
    /// then makes the time slept come out short, which the largest-reading
    /// rule in [`BootClock::reading`] drops. The first reading is the base,
    /// where a delay or a suspend between the two would instead count as time
    /// slept in every later reading, so uptime is read again after the
    /// instant, and the pair taken again while the two uptimes are apart.
    fn sample(
        &self,
        mut read_uptime: impl FnMut() -> Option<Duration>,
        mut read_instant: impl FnMut() -> Instant,
    ) -> (Instant, Option<Duration>) {
        let mut attempt = 1;
        loop {
            let uptime = read_uptime();
            let instant = read_instant();
            let Some(before) = uptime.filter(|_| self.base.is_none()) else {
                return (instant, uptime);
            };
            let settled = read_uptime().is_none_or(|after| after.saturating_sub(before) <= BASE_GAP);
            if settled || attempt == BASE_ATTEMPTS {
                return (instant, uptime);
            }
            attempt += 1;
        }
    }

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

    /// Scripted readings of uptime (in milliseconds) and of the instant (in
    /// milliseconds after `start`), with how many of each were taken.
    fn scripted(
        clock: &BootClock,
        start: Instant,
        uptimes: &[u64],
        instants: &[u64],
    ) -> ((Instant, Option<Duration>), usize, usize) {
        let (mut uptime_reads, mut instant_reads) = (0, 0);
        let sample = clock.sample(
            || {
                uptime_reads += 1;
                Some(Duration::from_millis(uptimes[uptime_reads - 1]))
            },
            || {
                instant_reads += 1;
                start + Duration::from_millis(instants[instant_reads - 1])
            },
        );
        (sample, uptime_reads, instant_reads)
    }

    #[test]
    fn a_sleep_during_the_first_reading_is_not_counted() {
        let start = Instant::now();
        let mut clock = BootClock { base: None, slept: Duration::ZERO };
        // An hour asleep between the first uptime and the instant.
        let ((instant, uptime), uptime_reads, instant_reads) =
            scripted(&clock, start, &[100_000, 3_700_000, 3_700_000, 3_700_000], &[0, 5]);
        assert_eq!((uptime_reads, instant_reads), (4, 2));
        assert_eq!(uptime, Some(Duration::from_millis(3_700_000)));
        let first = clock.reading(instant, uptime);
        // Two seconds awake after it.
        let later = clock.reading(start + Duration::from_millis(2_005), Some(Duration::from_millis(3_702_000)));
        assert_eq!(later - first, Duration::from_secs(2));
    }

    #[test]
    fn later_readings_and_settled_first_ones_read_uptime_once() {
        let start = Instant::now();
        let mut clock = BootClock { base: None, slept: Duration::ZERO };
        // One hundredth between the two uptimes is the counter's own step.
        let ((instant, uptime), uptime_reads, _) = scripted(&clock, start, &[100_000, 100_010], &[0]);
        assert_eq!(uptime_reads, 2);
        assert_eq!(uptime, Some(Duration::from_millis(100_000)));
        clock.reading(instant, uptime);
        let (sample, uptime_reads, instant_reads) = scripted(&clock, start, &[101_000], &[1_000]);
        assert_eq!((uptime_reads, instant_reads), (1, 1));
        assert_eq!(sample, (start + Duration::from_secs(1), Some(Duration::from_millis(101_000))));
    }

    #[test]
    fn a_first_reading_that_never_settles_is_taken_at_the_last_attempt() {
        let start = Instant::now();
        let clock = BootClock { base: None, slept: Duration::ZERO };
        let uptimes = [100_000, 100_100, 100_200, 100_300, 100_400, 100_500];
        let ((instant, uptime), uptime_reads, instant_reads) = scripted(&clock, start, &uptimes, &[0, 100, 200]);
        assert_eq!((uptime_reads, instant_reads), (6, 3));
        assert_eq!((instant, uptime), (start + Duration::from_millis(200), Some(Duration::from_millis(100_400))));
    }

    #[test]
    fn the_shared_clock_runs_forward() {
        let first = now();
        let second = now();
        assert!(second >= first);
    }
}
