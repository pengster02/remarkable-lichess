//! Waits that count the time the tablet sleeps. Tokio's timers run on
//! CLOCK_MONOTONIC, which stands still in suspend: a stream's idle timeout
//! armed before the tablet slept would still have its full time left on
//! waking, so a connection Lichess dropped in the night would hold a stale
//! board for that long. Each wait here also arms a CLOCK_BOOTTIME timer,
//! which counts suspend and so fires on waking once the time has gone by
//! asleep. The tokio timer still runs beside it: tests on paused tokio time
//! end on it, as does a kernel without the timer, and a build without
//! `transport` (which brings libc) has only it.

use std::future::Future;
use std::time::{Duration, Instant};

/// A wait that ran out before its future finished.
#[derive(Debug, PartialEq, Eq)]
pub struct TimedOut;

impl std::fmt::Display for TimedOut {
    fn fmt(&self, formatter: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        formatter.write_str("nothing came in time")
    }
}

/// Sleeps `duration` of time awake or asleep, whichever ends first: the
/// tokio timer awake, the boot-time timer across a suspend.
pub async fn sleep(duration: Duration) {
    tokio::select! {
        () = tokio::time::sleep(duration) => {}
        () = boot_time_sleep(duration, None) => {}
    }
}

/// Sleeps until `deadline`, an instant on [`crate::boot_clock`], awake or
/// asleep. Time slept before the wait's first poll counts too, as the boot
/// clock already holds it. [`sleep`] of the time left, worked out from an
/// earlier reading, would count only the sleep after its first poll, so a
/// sleep in between would leave the whole wait to run again at the wake.
/// The boot-time timer is armed with the time left read in the same poll,
/// so only a suspend within that poll goes uncounted.
// The stream reads that wait to a deadline come with `transport`.
#[cfg_attr(not(feature = "transport"), allow(dead_code))]
pub async fn sleep_until(deadline: Instant) {
    let left = deadline.saturating_duration_since(crate::boot_clock::now());
    tokio::select! {
        () = tokio::time::sleep(left) => {}
        () = boot_time_sleep(left, Some(deadline)) => {}
    }
}

/// `future`'s output, or [`TimedOut`] once [`sleep`] of `duration` ends first.
/// The future is polled first, as `tokio::time::timeout` does, so an answer
/// already in wins over a timer that ran out in the same wake.
pub async fn timeout<F: Future>(duration: Duration, future: F) -> Result<F::Output, TimedOut> {
    tokio::select! {
        biased;
        output = future => Ok(output),
        () = sleep(duration) => Err(TimedOut),
    }
}

/// [`timeout`] until a boot-clock `deadline`, as [`sleep_until`] counts it.
#[cfg_attr(not(feature = "transport"), allow(dead_code))]
pub async fn timeout_at<F: Future>(deadline: Instant, future: F) -> Result<F::Output, TimedOut> {
    tokio::select! {
        biased;
        output = future => Ok(output),
        () = sleep_until(deadline) => Err(TimedOut),
    }
}

/// Ends when CLOCK_BOOTTIME has moved `duration`, or, in test-endpoint
/// builds, once simulated sleep takes the boot clock to `deadline`
/// (`duration` from now unless given); never ends where neither can,
/// leaving the wait to the tokio timer.
async fn boot_time_sleep(duration: Duration, deadline: Option<Instant>) {
    #[cfg(feature = "test-endpoint")]
    tokio::select! {
        () = kernel_boot_time_sleep(duration) => {}
        () = simulated::until(deadline, duration) => {}
    }
    #[cfg(not(feature = "test-endpoint"))]
    {
        let _ = deadline;
        kernel_boot_time_sleep(duration).await;
    }
}

/// Ends when CLOCK_BOOTTIME has moved `duration`; never ends where that
/// timer cannot be had.
async fn kernel_boot_time_sleep(duration: Duration) {
    #[cfg(all(target_os = "linux", feature = "transport"))]
    if let Ok(timer) = linux::BootTimer::new(duration) {
        timer.expired().await;
        return;
    }
    #[cfg(not(all(target_os = "linux", feature = "transport")))]
    let _ = duration;
    std::future::pending::<()>().await;
}

/// Wakes the waits a simulated sleep may have covered.
#[cfg(feature = "test-endpoint")]
pub(crate) fn woke() {
    simulated::woken().notify_waiters();
}

/// The boot-time timer's stand-in for [`crate::boot_clock::simulate_sleep`]:
/// a router scenario cannot suspend the backend, so the wait counts the
/// sleep it was told of instead.
#[cfg(feature = "test-endpoint")]
mod simulated {
    use std::sync::OnceLock;
    use std::time::{Duration, Instant};
    use tokio::sync::Notify;

    pub(super) fn woken() -> &'static Notify {
        static WOKEN: OnceLock<Notify> = OnceLock::new();
        WOKEN.get_or_init(Notify::new)
    }

    /// Ends once the boot clock, simulated sleep and all, reaches the
    /// deadline: at the wake if a sleep takes it there, else when the rest
    /// has passed awake.
    ///
    /// Given a `deadline`, every sleep counts, whenever it came: the time
    /// left beside it was read from the boot clock, perhaps just before a
    /// sleep, so the rest is timed here from the deadline too. Without one,
    /// the wait is `duration` from this call, and only a sleep since then
    /// shortens it; until one comes, the tokio timer beside it has the wait.
    pub(super) async fn until(deadline: Option<Instant>, duration: Duration) {
        let before = crate::boot_clock::simulated_sleep();
        let (deadline, any_sleep) = match deadline {
            Some(deadline) => (deadline, true),
            None => match crate::boot_clock::now().checked_add(duration) {
                Some(deadline) => (deadline, false),
                None => return std::future::pending().await,
            },
        };
        if crate::boot_clock::now() >= deadline {
            return;
        }
        loop {
            let notified = woken().notified();
            tokio::pin!(notified);
            notified.as_mut().enable();
            // Read once the notification is armed: a sleep from here on
            // shows in these readings or wakes the next.
            if !any_sleep && crate::boot_clock::simulated_sleep() == before {
                notified.await;
                continue;
            }
            let now = crate::boot_clock::now();
            if now >= deadline {
                return;
            }
            tokio::select! {
                () = notified => {}
                () = tokio::time::sleep(deadline - now) => return,
            }
        }
    }
}

#[cfg(all(target_os = "linux", feature = "transport"))]
mod linux {
    use std::io;
    use std::os::fd::{AsRawFd, FromRawFd, OwnedFd};
    use std::time::Duration;
    use tokio::io::unix::AsyncFd;
    use tokio::io::Interest;

    pub(super) struct BootTimer(AsyncFd<OwnedFd>);

    impl BootTimer {
        pub(super) fn new(duration: Duration) -> io::Result<Self> {
            // SAFETY: timerfd_create takes no pointers; a negative return is an error.
            let fd = unsafe { libc::timerfd_create(libc::CLOCK_BOOTTIME, libc::TFD_NONBLOCK | libc::TFD_CLOEXEC) };
            if fd < 0 {
                return Err(io::Error::last_os_error());
            }
            // SAFETY: the descriptor was just created and nothing else owns it.
            let fd = unsafe { OwnedFd::from_raw_fd(fd) };
            // A zero time would disarm the timer instead of firing it.
            let duration = duration.max(Duration::from_nanos(1));
            let value = libc::timespec {
                tv_sec: libc::time_t::try_from(duration.as_secs()).unwrap_or(libc::time_t::MAX),
                // Under a second of nanoseconds, which fits a 32-bit long.
                tv_nsec: duration.subsec_nanos() as libc::c_long,
            };
            let spec = libc::itimerspec { it_interval: libc::timespec { tv_sec: 0, tv_nsec: 0 }, it_value: value };
            // SAFETY: `spec` outlives the call, and a null old value is allowed.
            if unsafe { libc::timerfd_settime(fd.as_raw_fd(), 0, &spec, std::ptr::null_mut()) } < 0 {
                return Err(io::Error::last_os_error());
            }
            // SAFETY: the AsyncFd owns the descriptor, which stays open and the
            // same until it is dropped.
            let registered = unsafe { AsyncFd::register_with_interest(fd, Interest::READABLE) };
            Ok(Self(registered.map_err(io::Error::from)?))
        }

        /// Ends once the timer has fired. An error from the descriptor
        /// leaves the wait to the tokio timer.
        pub(super) async fn expired(&self) {
            loop {
                let Ok(mut ready) = self.0.readable().await else { break };
                let mut expirations = [0u8; 8];
                // SAFETY: the buffer is 8 writable bytes, the size timerfd reads.
                let read = unsafe {
                    libc::read(self.0.get_ref().as_raw_fd(), expirations.as_mut_ptr().cast(), expirations.len())
                };
                if read == 8 {
                    return;
                }
                if io::Error::last_os_error().kind() != io::ErrorKind::WouldBlock {
                    break;
                }
                ready.clear_ready();
            }
            std::future::pending::<()>().await;
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[cfg(feature = "transport")]
    #[tokio::test]
    async fn the_boot_time_timer_fires_after_its_time() {
        let started = std::time::Instant::now();
        tokio::time::timeout(Duration::from_secs(5), boot_time_sleep(Duration::from_millis(30), None)).await
            .expect("the boot-time timer fires on its own");
        assert!(started.elapsed() >= Duration::from_millis(30), "{:?}", started.elapsed());
    }

    #[cfg(feature = "transport")]
    #[tokio::test]
    async fn a_zero_wait_ends_at_once() {
        tokio::time::timeout(Duration::from_secs(5), boot_time_sleep(Duration::ZERO, None)).await
            .expect("a zero wait fires rather than disarming the timer");
    }

    // A runtime kept busy never moves paused tokio time, as tokio's clock
    // stands still in suspend: only the boot-time timer can end the wait.
    #[cfg(feature = "transport")]
    #[tokio::test(start_paused = true)]
    async fn the_boot_time_timer_ends_a_wait_tokio_time_has_not_reached() {
        let (started, tokio_started) = (std::time::Instant::now(), tokio::time::Instant::now());
        let wait = sleep(Duration::from_millis(30));
        tokio::pin!(wait);
        loop {
            tokio::select! {
                biased;
                () = &mut wait => break,
                () = tokio::task::yield_now() => {}
            }
            assert!(started.elapsed() < Duration::from_secs(5), "the boot-time timer never ended the wait");
        }
        assert!(tokio_started.elapsed() < Duration::from_millis(30), "tokio time moved: {:?}", tokio_started.elapsed());
    }

    // A router scenario's sleep ends each wait it covers at once, as the
    // boot-time timer would at the wake, and moves the boot clock with it.
    #[cfg(feature = "test-endpoint")]
    #[tokio::test]
    async fn a_simulated_sleep_ends_the_waits_it_covers() {
        let before = crate::boot_clock::now();
        let wait = tokio::spawn(sleep(Duration::from_secs(3600)));
        let started = std::time::Instant::now();
        tokio::task::yield_now().await;
        crate::boot_clock::simulate_sleep(Duration::from_secs(3601));
        tokio::time::timeout(Duration::from_secs(5), wait).await
            .expect("the simulated sleep ended the hour's wait").unwrap();
        assert!(started.elapsed() < Duration::from_secs(5));
        assert!(crate::boot_clock::now() - before >= Duration::from_secs(3601));
    }

    // A sleep shorter than the wait leaves the rest to pass awake, and a
    // wait begun after a sleep counts none of it.
    #[cfg(feature = "test-endpoint")]
    #[tokio::test]
    async fn a_shorter_sleep_leaves_the_rest_awake() {
        let started = std::time::Instant::now();
        let wait = tokio::spawn(sleep(Duration::from_secs(60)));
        tokio::task::yield_now().await;
        crate::boot_clock::simulate_sleep(Duration::from_millis(59_700));
        tokio::time::timeout(Duration::from_secs(5), wait).await
            .expect("the rest of the wait passed awake").unwrap();
        let took = started.elapsed();
        assert!(took >= Duration::from_millis(250) && took < Duration::from_secs(5), "{took:?}");

        let started = std::time::Instant::now();
        assert_eq!(timeout(Duration::from_millis(200), std::future::pending::<()>()).await, Err(TimedOut));
        assert!(started.elapsed() >= Duration::from_millis(200), "{:?}", started.elapsed());
    }

    // Each test thread has its own sleep: one simulated here reaches no
    // other test, nor a wait on another thread.
    #[cfg(feature = "test-endpoint")]
    #[tokio::test]
    async fn a_simulated_sleep_stays_on_its_own_test_thread() {
        crate::boot_clock::simulate_sleep(Duration::from_secs(10));
        let elsewhere = std::thread::spawn(crate::boot_clock::simulated_sleep).join().unwrap();
        assert_eq!(elsewhere, Duration::ZERO);
        assert_eq!(crate::boot_clock::simulated_sleep(), Duration::from_secs(10));
    }

    // A deadline counts a sleep wherever it fell: before the wait's first
    // poll, after it, and between the reading of the time left and the
    // arming of the timers, where a wait counted from its arming would run
    // the whole time left again.
    #[cfg(feature = "test-endpoint")]
    #[tokio::test]
    async fn a_deadline_counts_a_sleep_wherever_it_fell() {
        let deadline = crate::boot_clock::now() + Duration::from_secs(3600);
        let wait = sleep_until(deadline);
        crate::boot_clock::simulate_sleep(Duration::from_secs(3601));
        tokio::time::timeout(Duration::from_secs(5), wait).await
            .expect("a sleep before the first poll passed the deadline");

        let deadline = crate::boot_clock::now() + Duration::from_secs(3600);
        let wait = tokio::spawn(timeout_at(deadline, std::future::pending::<()>()));
        tokio::task::yield_now().await;
        crate::boot_clock::simulate_sleep(Duration::from_secs(3601));
        let ended = tokio::time::timeout(Duration::from_secs(5), wait).await
            .expect("a sleep after the first poll passed the deadline").unwrap();
        assert_eq!(ended, Err(TimedOut));

        let deadline = crate::boot_clock::now() + Duration::from_secs(3600);
        let left = deadline.saturating_duration_since(crate::boot_clock::now());
        crate::boot_clock::simulate_sleep(Duration::from_secs(3601));
        tokio::time::timeout(Duration::from_secs(5), boot_time_sleep(left, Some(deadline))).await
            .expect("a sleep before the arming passed the deadline");
    }

    // A sleep short of the deadline leaves the rest awake, counted from the
    // deadline, also when it fell before the arming.
    #[cfg(feature = "test-endpoint")]
    #[tokio::test]
    async fn a_sleep_short_of_the_deadline_leaves_the_rest_awake() {
        let started = std::time::Instant::now();
        let deadline = crate::boot_clock::now() + Duration::from_secs(60);
        let wait = tokio::spawn(sleep_until(deadline));
        tokio::task::yield_now().await;
        crate::boot_clock::simulate_sleep(Duration::from_millis(59_700));
        tokio::time::timeout(Duration::from_secs(5), wait).await
            .expect("the rest of the wait passed awake").unwrap();
        let took = started.elapsed();
        assert!(took >= Duration::from_millis(250) && took < Duration::from_secs(5), "{took:?}");

        let started = std::time::Instant::now();
        let deadline = crate::boot_clock::now() + Duration::from_secs(60);
        let left = deadline.saturating_duration_since(crate::boot_clock::now());
        crate::boot_clock::simulate_sleep(Duration::from_millis(59_700));
        tokio::time::timeout(Duration::from_secs(5), boot_time_sleep(left, Some(deadline))).await
            .expect("the rest after a sleep before the arming passed awake");
        let took = started.elapsed();
        assert!(took >= Duration::from_millis(250) && took < Duration::from_secs(5), "{took:?}");
    }

    #[tokio::test]
    async fn a_deadline_ends_awake_and_an_answer_in_time_is_kept() {
        let started = std::time::Instant::now();
        let deadline = crate::boot_clock::now() + Duration::from_millis(200);
        assert_eq!(timeout_at(deadline, std::future::pending::<()>()).await, Err(TimedOut));
        // The boot clock reads uptime in hundredths: a deadline on it can
        // come up to one hundredth early, once.
        assert!(started.elapsed() >= Duration::from_millis(185), "{:?}", started.elapsed());
        let deadline = crate::boot_clock::now() + Duration::from_secs(5);
        assert_eq!(timeout_at(deadline, async { 7 }).await, Ok(7));
        // A deadline already gone ends at once, after the future's first try.
        assert_eq!(timeout_at(crate::boot_clock::now(), async { 7 }).await, Ok(7));
        assert_eq!(timeout_at(crate::boot_clock::now(), std::future::pending::<()>()).await, Err(TimedOut));
    }

    #[tokio::test(start_paused = true)]
    async fn paused_tokio_time_still_ends_the_wait() {
        assert_eq!(timeout(Duration::from_secs(3600), std::future::pending::<()>()).await, Err(TimedOut));
    }

    #[tokio::test]
    async fn a_future_done_in_time_is_not_cut_short() {
        assert_eq!(timeout(Duration::from_secs(5), async { 7 }).await, Ok(7));
    }

    // An answer due on the same tick as the wait's end wins, every time.
    #[tokio::test(start_paused = true)]
    async fn an_answer_due_with_the_wait_wins() {
        for _ in 0..64 {
            let answer = async {
                tokio::time::sleep(Duration::from_secs(3600)).await;
                7
            };
            // Hour-long waits: the real boot timer must not fire before
            // paused time advances, however slow the host.
            assert_eq!(timeout(Duration::from_secs(3600), answer).await, Ok(7));
        }
    }
}
