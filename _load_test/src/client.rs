//! A single beam client: connects to the PRISM beam WebSocket, reads media
//! frames, and records throughput / stalls / disconnects into `ClientStats`.
//!
//! This mirrors exactly what a real TSR receiver does — see
//! `core/src/beam/mod.rs::connect_client`: `connect_async("ws://{ip}:{port}")`
//! then consume binary MPEGTS frames. The whole point of pulling the *real*
//! beam is that when the streaming-stick source feed buffers (because patrons
//! have saturated the shared WAN), PRISM's muxer stops emitting and these
//! clients see the gap as a stall — the exact symptom we're hunting.

use std::sync::Arc;
use std::sync::atomic::{AtomicBool, Ordering};
use std::time::{Duration, Instant};

use chrono::Utc;
use futures::StreamExt;
use tokio::time::{sleep, timeout};
use tokio_tungstenite::connect_async;

use crate::stats::ClientStats;

pub async fn run_client(
    url: String,
    stats: Arc<ClientStats>,
    shutdown: Arc<AtomicBool>,
    stall: Duration,
    backoff: Duration,
    start_delay: Duration,
) {
    if !start_delay.is_zero() {
        sleep(start_delay).await;
    }

    while !shutdown.load(Ordering::Relaxed) {
        match connect_async(url.as_str()).await {
            Ok((ws, _resp)) => {
                stats.connected.store(true, Ordering::Relaxed);
                let (_writer, mut reader) = ws.split();
                let mut last = Instant::now();

                loop {
                    if shutdown.load(Ordering::Relaxed) {
                        break;
                    }
                    // `timeout` doubles as our stall detector: if no frame
                    // arrives within `stall`, that window counts as a stall and
                    // we loop again (also lets us notice shutdown promptly).
                    match timeout(stall, reader.next()).await {
                        Ok(Some(Ok(msg))) => {
                            let is_media = msg.is_binary() || msg.is_text();
                            let is_close = msg.is_close();
                            if is_close {
                                break;
                            }
                            if is_media {
                                let gap = last.elapsed();
                                stats.record_gap(gap.as_millis() as u64);
                                last = Instant::now();
                                stats
                                    .last_msg_unix_ms
                                    .store(Utc::now().timestamp_millis(), Ordering::Relaxed);
                                let len = msg.into_data().len() as u64;
                                stats.bytes.fetch_add(len, Ordering::Relaxed);
                                stats.messages.fetch_add(1, Ordering::Relaxed);
                            }
                            // ping/pong/other control frames: ignored, and they
                            // do not reset the media-stall timer on purpose.
                        }
                        Ok(Some(Err(_e))) => break, // transport error -> reconnect
                        Ok(None) => break,          // stream closed by server
                        Err(_elapsed) => {
                            // No media frame within the stall window.
                            stats.stalls.fetch_add(1, Ordering::Relaxed);
                            stats.record_gap(last.elapsed().as_millis() as u64);
                            last = Instant::now();
                        }
                    }
                }
                stats.connected.store(false, Ordering::Relaxed);
            }
            Err(_e) => {
                stats.connect_failures.fetch_add(1, Ordering::Relaxed);
            }
        }

        if shutdown.load(Ordering::Relaxed) {
            break;
        }
        stats.reconnects.fetch_add(1, Ordering::Relaxed);
        sleep(backoff).await;
    }

    stats.connected.store(false, Ordering::Relaxed);
}
