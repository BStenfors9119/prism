//! beam-load — a swarm of real PRISM beam WebSocket clients for venue load testing.
//!
//! Spins up N concurrent clients that connect to a beam exactly like a TSR
//! receiver would, consume the live MPEGTS stream, and continuously report
//! throughput, stalls, and disconnects. Two jobs in one tool:
//!
//!   1. Streaming-stick scenario (primary): run this on the TSR VPN against the
//!      live beam while a WAN flood saturates the guest network. Watch the stall
//!      count climb as the source stick's feed buffers — the guest Mbps at first
//!      sustained stall is your headroom number.
//!   2. PRISM fan-out ceiling: ramp `--clients` past the realistic 10-15 to find
//!      where PRISM itself degrades, independent of the WAN.

mod client;
mod stats;

use std::sync::Arc;
use std::sync::atomic::{AtomicBool, AtomicU64, Ordering};
use std::time::{Duration, Instant};

use clap::Parser;

use stats::{ClientStats, Snapshot};

#[derive(Parser, Debug)]
#[command(
    name = "beam-load",
    version,
    about = "Swarm of real PRISM beam WebSocket clients for venue load testing"
)]
struct Args {
    /// Full ws:// URL of the beam (overrides --ip/--port).
    #[arg(long)]
    url: Option<String>,

    /// PRISM beam server IP.
    #[arg(long, default_value = "127.0.0.1")]
    ip: String,

    /// Beam socket_port (the audio beam port; all receivers now get audio).
    #[arg(long, default_value_t = 9999)]
    port: u16,

    /// Number of concurrent beam clients.
    #[arg(long, short = 'c', default_value_t = 15)]
    clients: usize,

    /// Run duration in seconds (0 = run until Ctrl-C).
    #[arg(long, short = 'd', default_value_t = 0)]
    duration: u64,

    /// Stall threshold: no media frame for this many ms counts as a stall.
    #[arg(long, default_value_t = 1000)]
    stall_ms: u64,

    /// Stagger client connects evenly over this many seconds (0 = all at once).
    #[arg(long, default_value_t = 0)]
    ramp_secs: u64,

    /// Reporting interval in seconds.
    #[arg(long, default_value_t = 2)]
    report_secs: u64,

    /// Reconnect backoff in ms.
    #[arg(long, default_value_t = 1000)]
    backoff_ms: u64,

    /// Optional CSV output path (one row per report tick).
    #[arg(long)]
    csv: Option<String>,
}

fn mbps(bytes: u64, secs: f64) -> f64 {
    if secs <= 0.0 {
        0.0
    } else {
        (bytes as f64 * 8.0) / secs / 1_000_000.0
    }
}

#[tokio::main]
async fn main() {
    let args = Args::parse();
    let url = args
        .url
        .clone()
        .unwrap_or_else(|| format!("ws://{}:{}", args.ip, args.port));

    println!("beam-load — TSR PRISM venue load test");
    println!("  target     : {url}");
    println!("  clients    : {}", args.clients);
    println!(
        "  ramp       : {}",
        if args.ramp_secs == 0 {
            "all at once".to_string()
        } else {
            format!("{}s staggered", args.ramp_secs)
        }
    );
    println!("  stall gap  : {} ms", args.stall_ms);
    println!(
        "  duration   : {}",
        if args.duration == 0 {
            "until Ctrl-C".to_string()
        } else {
            format!("{}s", args.duration)
        }
    );
    if let Some(p) = &args.csv {
        println!("  csv        : {p}");
    }
    println!();

    let shutdown = Arc::new(AtomicBool::new(false));
    let stats: Vec<Arc<ClientStats>> = (0..args.clients)
        .map(|_| Arc::new(ClientStats::default()))
        .collect();

    let stall = Duration::from_millis(args.stall_ms);
    let backoff = Duration::from_millis(args.backoff_ms);
    let start = Instant::now();

    // Launch clients, staggered across the ramp window.
    let mut handles = Vec::with_capacity(args.clients);
    for (i, s) in stats.iter().enumerate() {
        let start_delay = if args.ramp_secs == 0 || args.clients <= 1 {
            Duration::ZERO
        } else {
            Duration::from_secs_f64(args.ramp_secs as f64 * i as f64 / args.clients as f64)
        };
        let handle = tokio::spawn(client::run_client(
            url.clone(),
            s.clone(),
            shutdown.clone(),
            stall,
            backoff,
            start_delay,
        ));
        handles.push(handle);
    }

    // Peak aggregate throughput, in kbit/s, tracked by the aggregator.
    let peak_kbps = Arc::new(AtomicU64::new(0));
    let agg = tokio::spawn(aggregate(
        stats.clone(),
        start,
        Duration::from_secs(args.report_secs.max(1)),
        shutdown.clone(),
        args.csv.clone(),
        peak_kbps.clone(),
    ));

    // Run until Ctrl-C or the duration elapses.
    let stop = async {
        if args.duration == 0 {
            std::future::pending::<()>().await
        } else {
            tokio::time::sleep(Duration::from_secs(args.duration)).await
        }
    };
    tokio::select! {
        _ = tokio::signal::ctrl_c() => println!("\n[shutdown] Ctrl-C received"),
        _ = stop => println!("\n[shutdown] duration reached"),
    }

    shutdown.store(true, Ordering::Relaxed);
    // Give clients a moment to unwind, then stop the aggregator.
    tokio::time::sleep(Duration::from_millis(300)).await;
    agg.abort();
    for h in handles {
        h.abort();
    }

    print_summary(&stats, start, peak_kbps.load(Ordering::Relaxed));
}

/// Periodically snapshots the swarm, prints a live line, and (optionally) writes
/// a CSV row per tick.
async fn aggregate(
    stats: Vec<Arc<ClientStats>>,
    start: Instant,
    interval: Duration,
    shutdown: Arc<AtomicBool>,
    csv_path: Option<String>,
    peak_kbps: Arc<AtomicU64>,
) {
    use std::io::Write;

    let mut csv = csv_path.map(|p| {
        let mut f = std::fs::File::create(&p)
            .unwrap_or_else(|e| panic!("cannot create csv {p}: {e}"));
        writeln!(
            f,
            "elapsed_s,connected,agg_mbps,total_msgs,msgs_delta,stalls_total,stalls_delta,reconnects,connect_failures,max_gap_ms"
        )
        .ok();
        f
    });

    let mut prev = Snapshot::default();
    let mut last_t = Instant::now();

    loop {
        tokio::time::sleep(interval).await;
        if shutdown.load(Ordering::Relaxed) {
            break;
        }

        let now = Instant::now();
        let dt = (now - last_t).as_secs_f64();
        last_t = now;
        let elapsed = (now - start).as_secs_f64();

        let cur = Snapshot::collect(&stats);
        let agg_mbps = mbps(cur.bytes.saturating_sub(prev.bytes), dt);
        let msgs_delta = cur.messages.saturating_sub(prev.messages);
        let stalls_delta = cur.stalls.saturating_sub(prev.stalls);

        let kbps = (agg_mbps * 1000.0) as u64;
        peak_kbps.fetch_max(kbps, Ordering::Relaxed);

        println!(
            "[{:>6.1}s] conn {:>3}/{:<3}  {:>7.2} Mbps  msgs +{:<6} stalls +{:<3} (tot {})  reconn {}  maxgap {} ms",
            elapsed,
            cur.connected,
            stats.len(),
            agg_mbps,
            msgs_delta,
            stalls_delta,
            cur.stalls,
            cur.reconnects,
            cur.max_gap_ms,
        );

        if let Some(f) = csv.as_mut() {
            writeln!(
                f,
                "{:.1},{},{:.3},{},{},{},{},{},{},{}",
                elapsed,
                cur.connected,
                agg_mbps,
                cur.messages,
                msgs_delta,
                cur.stalls,
                stalls_delta,
                cur.reconnects,
                cur.connect_failures,
                cur.max_gap_ms,
            )
            .ok();
        }

        prev = cur;
    }
}

fn print_summary(stats: &[Arc<ClientStats>], start: Instant, peak_kbps: u64) {
    let elapsed = start.elapsed().as_secs_f64();
    let cur = Snapshot::collect(stats);

    println!("\n──────── summary ────────");
    println!("  run time          : {elapsed:.1}s");
    println!("  clients           : {}", stats.len());
    println!("  still connected   : {}", cur.connected);
    println!(
        "  total media       : {:.1} MB in {} frames",
        cur.bytes as f64 / 1_000_000.0,
        cur.messages
    );
    println!("  avg throughput    : {:.2} Mbps", mbps(cur.bytes, elapsed));
    println!("  peak throughput   : {:.2} Mbps", peak_kbps as f64 / 1000.0);
    println!("  stalls (>gap)     : {}", cur.stalls);
    println!("  reconnects        : {}", cur.reconnects);
    println!("  connect failures  : {}", cur.connect_failures);
    println!("  worst inter-frame : {} ms", cur.max_gap_ms);
    println!("─────────────────────────");
}
