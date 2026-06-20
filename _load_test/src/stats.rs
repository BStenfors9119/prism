//! Per-client metric counters, shared between each client task (writer) and the
//! aggregator task (reader). Everything is plain atomics so the aggregator can
//! snapshot the whole swarm every reporting interval without locks.

use std::sync::atomic::{AtomicBool, AtomicI64, AtomicU64, Ordering};

#[derive(Default)]
pub struct ClientStats {
    /// Bytes of media (binary/text) frames received since start.
    pub bytes: AtomicU64,
    /// Count of media frames received since start.
    pub messages: AtomicU64,
    /// Number of stall windows: a `--stall-ms` gap with no media frame.
    pub stalls: AtomicU64,
    /// Number of (re)connection cycles after the first connect.
    pub reconnects: AtomicU64,
    /// Number of failed connect attempts (server down / refused).
    pub connect_failures: AtomicU64,
    /// Whether this client currently holds an open beam connection.
    pub connected: AtomicBool,
    /// Largest inter-frame gap observed over the whole run, in ms.
    pub max_gap_ms: AtomicU64,
    /// Wall-clock time of the last media frame (unix ms), for liveness.
    pub last_msg_unix_ms: AtomicI64,
}

impl ClientStats {
    /// Keep the running maximum inter-frame gap.
    pub fn record_gap(&self, gap_ms: u64) {
        let mut cur = self.max_gap_ms.load(Ordering::Relaxed);
        while gap_ms > cur {
            match self.max_gap_ms.compare_exchange_weak(
                cur,
                gap_ms,
                Ordering::Relaxed,
                Ordering::Relaxed,
            ) {
                Ok(_) => break,
                Err(observed) => cur = observed,
            }
        }
    }
}

/// A flattened sum across every client, taken by the aggregator each tick.
#[derive(Clone, Copy, Default)]
pub struct Snapshot {
    pub bytes: u64,
    pub messages: u64,
    pub stalls: u64,
    pub reconnects: u64,
    pub connect_failures: u64,
    pub connected: u64,
    pub max_gap_ms: u64,
}

impl Snapshot {
    pub fn collect(stats: &[std::sync::Arc<ClientStats>]) -> Snapshot {
        let mut s = Snapshot::default();
        for c in stats {
            s.bytes += c.bytes.load(Ordering::Relaxed);
            s.messages += c.messages.load(Ordering::Relaxed);
            s.stalls += c.stalls.load(Ordering::Relaxed);
            s.reconnects += c.reconnects.load(Ordering::Relaxed);
            s.connect_failures += c.connect_failures.load(Ordering::Relaxed);
            if c.connected.load(Ordering::Relaxed) {
                s.connected += 1;
            }
            s.max_gap_ms = s.max_gap_ms.max(c.max_gap_ms.load(Ordering::Relaxed));
        }
        s
    }
}
