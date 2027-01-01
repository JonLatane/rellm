//! Panics unwind, so one in a request handler or a Tokio task ends only that request or task. Some tasks and threads the
//! process is no use without, though (a listener, a worker that answers everyone's requests): if one of those panicked
//! quietly, the process would look alive and do nothing. They run through here, which ends the process instead, for
//! whatever supervises it (Kubernetes, systemd, ...) to start again.

use std::any::Any;
use std::future::Future;
use std::panic::{AssertUnwindSafe, catch_unwind};
use std::sync::atomic::{AtomicBool, Ordering};

use futures::FutureExt;

use crate::failures::{Scope, Source};

/// The exit code of a process whose critical task panicked: the one Rust gives a panic in `main`.
const PANICKED: i32 = 101;

/// Runs `future`, ending the process if it panics. `name` is for the log.
pub async fn critical<T>(name: &'static str, future: impl Future<Output = T>) -> T {
    match AssertUnwindSafe(Scope::new(Source::ServerFailureServerTask, name).run(future)).catch_unwind().await {
        Ok(output) => output,
        Err(panic) => exit(name, panic),
    }
}

/// [`critical`] for the body of a thread.
pub fn critical_thread<T>(name: &str, body: impl FnOnce() -> T) -> T {
    match catch_unwind(AssertUnwindSafe(|| Scope::new(Source::ServerFailureServerTask, name).run_sync(body))) {
        Ok(output) => output,
        Err(panic) => exit(name, panic),
    }
}

fn exit(name: &str, _panic: Box<dyn Any + Send>) -> ! {
    // (The panic's own message is already on stderr, from the panic hook.)
    crate::failures::flush();
    log::warn!("{} panicked, and the process can't do without it: exiting.", name);
    std::process::exit(PANICKED)
}

/// Clears a "one is already running" flag when dropped, so a panic in what was running doesn't leave it set for good.
pub struct ClearOnDrop<'a>(pub &'a AtomicBool);

impl Drop for ClearOnDrop<'_> {
    fn drop(&mut self) {
        self.0.store(false, Ordering::SeqCst);
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_flag_is_cleared_even_by_a_panic() {
        let running = AtomicBool::new(true);
        let result = catch_unwind(AssertUnwindSafe(|| {
            let _clear = ClearOnDrop(&running);
            panic!("expected by this test");
        }));
        assert!(result.is_err());
        assert!(!running.load(Ordering::SeqCst));
    }

    #[tokio::test]
    async fn what_does_not_panic_is_passed_through() {
        assert_eq!(critical("test", async { 1 }).await, 1);
        assert_eq!(critical_thread("test", || 2), 2);
    }
}
