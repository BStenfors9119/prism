# CLAUDE.md — tsr-loadtest

Guidance for Claude Code when working in `prism/_load_test/`. This is a
standalone load-testing toolkit for PRISM venue deployments.

## What this is

A separate Rust crate (`tsr-loadtest`) that load-tests a live PRISM venue. It is
**excluded from the PRISM workspace** (`exclude = ["_load_test"]` in
`prism/Cargo.toml`), so it has its own `Cargo.lock`, builds independently, and
**never ships in the PRISM deploy**. Build/run from this directory:

```
cd prism/_load_test
cargo build --release
./target/release/beam-load --help
```

## Why it exists — read this before changing the approach

A "busy sports bar during a big game" does **not** stress PRISM's fan-out:
10–15 receivers pulling one beam off a venue box is trivial and PRISM won't break
a sweat. The real risk is **WAN contention at the pfSense boundary**.

Topology: the TSR receivers sit on a private VPN (Ubiquiti UDR7 / Long Range
UD7 / UD6), but that VPN and the **public guest network** egress the *same*
Spectrum WAN through the Protectli pfSense box. The beam itself is distributed
locally (capture → PRISM encode → WS broadcast on the LAN), so guest traffic
can only hurt TSR through two doors:

1. **The source feed (the high-leverage one).** The game currently comes off a
   **streaming stick pulling over the WAN** (`media_stick_ip` on the
   `BeamServer`). It's the venue's single WAN dependency for video: if patrons
   saturate the link, the stick buffers, PRISM's muxer stops emitting, and
   **every TV stutters at once.**
2. **pfSense QoS isolation.** If shaping/priority isn't protecting the TSR VLAN
   (and ideally the stick), a guest flood can starve the control plane
   (phone-homes) and the source.

So the core test is: pull the **real** beam with a swarm on the TSR VPN, flood
the guest network, and find the guest Mbps at which beam stalls appear.

Measured env (2026-06): Netgear Orbi + Motorola modem on Spectrum 1-gig, but
pfSense measures ~**377↓ / 37↑**. The **37 up is the plan ceiling** (Spectrum
1-gig ≈ 35 up), so uplink is the scarce resource — flood both directions. The
**377 down** is a separate pfSense diagnostic (likely Suricata inline, a
misconfigured limiter, or single-thread WAN/NAT limit on the Protectli); it caps
every number you measure but is not part of this toolkit.

## The field nightmare — what we are actually defending against

The motivating failure (original deployment): a Lenovo thin-client PRISM
(i3-1215U, IGEL Linux) ran **9 receivers in sync** over a single-AP Netgear Orbi.
As patrons arrived, **fewer and fewer receivers could connect to PRISM until none
could** — while channel-changes kept working the whole time. Hardware was then
upgraded to an i9-14900K / 64 GB / Magewell Quad PRISM and a Ubiquiti network
(UDR7 + LR UD7/UD6), **neither yet field-tested**.

Diagnosis: this was **not WAN bandwidth — it was 2.4 GHz airtime saturation.**

- Failure scaled with **patron count**, which rules out CPU (encoding 9 beams is
  constant work regardless of crowd) and rules out WAN (that buffers *video*, it
  doesn't stop receivers from *connecting*).
- **Beams (fat, continuous) died; channel-changes (tiny one-shot packets)
  survived** — the textbook signature of airtime starvation. The system
  gracefully degraded to channel-only, which is the fallback we want to *not*
  depend on.
- **Beam receivers are Pi Zero 2 W = 2.4 GHz-only** single-stream radios. 9
  unicast video streams (~5 Mbps each ≈ 45 Mbps) over one shared 2.4 GHz channel
  whose realistic goodput is ~30–50 Mbps means it was at/over the ceiling with
  **zero** patrons. The old PRISM was on WiFi (AX201, confirmed), so every beam
  crossed the air **twice** (PRISM→AP→receiver): ~9×5×2 ≈ **90 Mbps** of 2.4 GHz
  traffic against a ~30–50 Mbps channel — already ~2× over the ceiling before any
  patron arrived. Wiring the new PRISM roughly halves that back to ~45 Mbps.

What the upgrades do (and don't): the **i9 buys encode/capture headroom**
(more beams, QSV, the Magewell quad) but does **not** fix the nightmare. The
**Ubiquiti gear *can* fix it, but only via config**, not by existing. The fixes:
**(1) wire PRISM via 2.5 GbE — never WiFi it** (halves airtime by killing the
PRISM→AP hop); **(2) quarantine receivers on a dedicated 2.4 GHz SSID/VLAN and
force patrons to 5/6 GHz-only** so the Zero 2 W's own the 2.4 GHz airtime;
**(3) dedicated receiver AP on a clean non-overlapping 2.4 GHz channel;
(4) manage per-beam bitrate to the airtime budget; (5) long-term, UDP multicast
for same-content TVs** (unicast-per-receiver sends N identical copies over the
air — the core airtime waste).

**The RF-physics caveat (the part config can't fix).** The beta site's TSR network
is its own thing: a private UDR7 router with two LR APs (U6, U7), a dedicated
2.4 GHz network for the ~9 Pi receivers and a dedicated 5 GHz network for the ~5–6
TSR user phones. Patrons are on a *separate* public router. So the TSR network is
lightly loaded and internally clean — yet it still fell over. Why: **VLANs and
separate routers give separate logical networks but the SAME physical 2.4 GHz
spectrum.** RF doesn't respect network boundaries. The public router's 2.4 GHz
radio plus a roomful of patron phones/watches/IoT all transmit on the same 1/6/11
channels the Zero 2 W receivers are pinned to — co-channel (CSMA/CA forces the Pis
to wait their turn behind all patron traffic) and adjacent-channel (raw noise →
retries → more airtime). The dedicated receiver VN removes *TSR's own* clutter but
does nothing about external patron RF. **While the receivers are stuck on 2.4 GHz,
the make-or-break lever is getting the public side OFF 2.4 GHz** (public SSID
5/6 GHz-only — disable its 2.4 GHz radio if we control it; if it's the venue's ISP
box we may need to provide guest WiFi ourselves to own the spectrum). **BUT note:
that dependency dissolves the moment the receivers move to 5 GHz** (dongle/dual-band
Pi) — they leave the 2.4 GHz band entirely, so a public 2.4 GHz radio we *can't*
control no longer matters. Contention then shifts to 5 GHz, where ~25 channels (esp.
**DFS channels 52–144**, which cheap public routers avoid) give the receiver network
near-private spectrum. So moving receivers to 5 GHz is the robust fix precisely
because it removes reliance on the public router's config. (Disable the Pi's onboard
2.4 radio so it can't fall back.) Secondary levers: split the 9 Pis across U6/U7 on
two clean non-overlapping 2.4 GHz channels (~halves per-channel airtime), wire
PRISM, drop per-beam bitrate. **Long-term architectural fix: move beam receivers
off 2.4 GHz-only hardware** — the Zero 2 W's single-band radio is the root
vulnerability; nothing fully escapes sharing the most-crowded band with a whole
bar. The strongest escape is going **wired over the venue's existing coax** —
see **`MOCA_PILOT.md`** for the site-survey + pilot checklist and wiring diagrams.

## The four stress surfaces — flooding the WAN covers only one

A common wrong assumption is "flood the network and you've tested both ends."
You haven't. There are **four independent surfaces**, each needing its own tool.
**The nightmare lives in surface #2 (airtime), and the toolkit does not reproduce
it yet** — `wan-flood.sh` tests a *different* (WAN/source) failure:

| Surface | What stresses it | Tool |
| --- | --- | --- |
| **Shared WAN** (pfSense boundary) | Guest patrons saturating Spectrum → source stick buffers, phone-homes time out | `flood/wan-flood.sh` |
| **Local WiFi airtime (2.4 GHz)** ⭐ the nightmare | Patrons + 9 unicast beams contending on the Zero 2 W's single 2.4 GHz band | `flood/lan-airtime-flood.sh` + **real Zero 2 W receivers** |
| **PRISM fan-out** (CPU/encode + NIC) | N clients pulling one beam | `beam-load -c 200 --ramp-secs 60` |
| **Receiver end** (the Pi) | Decode + render load, and LAN command bursts | `recv-load` (planned) + **real Pis** |

Why a WAN flood can't reproduce the nightmare: a test laptop on 5 GHz pulling
`beam-load` never *feels* 2.4 GHz airtime starvation, and `beam-load` is a byte
sink that can't mimic a real Zero 2 W's single-stream radio. Reproducing it
requires **iperf3 LAN-to-LAN over the patron WiFi on 2.4 GHz** (consumes airtime
without touching the WAN) run against **real Zero 2 W receivers** pulling live
beams, watching beam survival + channel-change latency.

Critical caveat: **`beam-load` is a byte sink — it never H.264-decodes or
renders.** It proves PRISM can *push* bytes to N connections; it does **not**
exercise a receiver's decoder/GPU/thermal (e.g. the Zero 2 W 1080p12 decode
ceiling). For receiver-end fidelity you must keep 2–3 **real receivers** in the
loop decoding the live beam. Synthetic swarm = scale; real Pis = fidelity. Use
both.

## Components

| Path | Runs on | Role |
| --- | --- | --- |
| `src/` (`beam-load` bin) | TSR VPN | Swarm of real WS beam clients; the probe. |
| `flood/wan-flood.sh` | Guest SSID | Ramps iperf3 to saturate the shared WAN. |
| `flood/lan-airtime-flood.sh` (planned) | Patron WiFi (2.4 GHz) | iperf3 LAN-to-LAN to burn 2.4 GHz airtime without touching the WAN — reproduces the nightmare. |
| `recv-load` (planned) | TSR VPN/LAN | Burst receiver LAN endpoints (`/api/channel`, `/api/power`, `/api/source`, `/api/command`). |

### beam-load internals

- `src/client.rs` — one client. Mirrors `core/src/beam/mod.rs::connect_client`:
  `connect_async("ws://{ip}:{port}")` then read binary MPEGTS frames in a loop.
  Uses a `timeout(stall_ms, reader.next())` as a live stall detector and
  auto-reconnects with backoff. Control frames (ping/pong) deliberately do **not**
  reset the media-stall timer.
- `src/stats.rs` — per-client atomics (lock-free) + `Snapshot::collect` that the
  aggregator sums each tick.
- `src/main.rs` — CLI (clap), spawns clients (optionally staggered over
  `--ramp-secs`), runs the aggregator (live line + optional CSV), handles
  Ctrl-C / `--duration`, prints a final summary with avg + peak throughput.

Key CLI flags: `--ip/--port` or `--url`, `-c/--clients`, `-d/--duration` (0 =
until Ctrl-C), `--stall-ms` (default 1000), `--ramp-secs`, `--report-secs`,
`--backoff-ms`, `--csv`. `--port` is the **audio** beam `socket_port` — all
receivers now pull the audio beam (the no-audio-port split was dropped).

### Metrics (live line + CSV per tick)

- `agg_mbps` — aggregate media throughput across all clients
- `stalls` — windows with no media frame for `--stall-ms`; **the key signal** for
  source-feed stutter
- `maxgap` — worst inter-frame gap (ms)
- `reconnects` / `connect_failures` — connection churn
- `connected` — clients currently holding an open beam

## Primary run — the streaming-stick scenario

1. On the TSR VPN, point the swarm at the live beam and log CSV:
   ```
   ./target/release/beam-load --ip <prism-ip> --port <socket_port> -c 15 --csv run.csv
   ```
2. On a guest-SSID machine, flood the shared WAN against an iperf3 server you
   control (a cheap cloud VPS lets you dial exact Mbps):
   ```
   ./flood/wan-flood.sh <iperf3-server-host>
   ```
3. Line up timestamps. **The guest Mbps at the first sustained jump in `stalls`
   is your headroom number** — "survives a busy bar up to X Mbps of patron load."
4. Enable pfSense priority queuing for the stick / TSR VLAN and re-run. The
   failure point should jump; that delta quantifies the QoS policy (and makes a
   good marketing number).

## Secondary run — PRISM fan-out ceiling

Ignore the WAN, ramp clients past realistic to find PRISM's own limit:
```
./target/release/beam-load --ip <prism-ip> --port <socket_port> -c 200 --ramp-secs 60 --csv ceiling.csv
```
Watch for the client count where `maxgap`/`stalls` climb or `connected` drops.

## Full "big game" run — all three at once

`wan-flood.sh` on guest + `beam-load -c 100` on the VPN + 2–3 real receivers
decoding the beam + `recv-load` bursting their command endpoints. Each isolates
a different breaking point.

## Roadmap

- **`lan-airtime-flood.sh`** — BUILT (`flood/`). iperf3 LAN-to-LAN pinned to
  2.4 GHz to burn airtime without touching the WAN. Reproduce the nightmare by
  running it on the *same 2.4 GHz channel* as the receivers; the real-world
  equivalent is patron 2.4 GHz RF (see the RF-physics caveat above). Run against
  real Zero 2 W receivers pulling live beams; measure beam survival + channel-
  change latency. Note: to test the *external* failure faithfully you must flood
  from a box associated to 2.4 GHz on/near the receiver channel.
- **`recv-load` binary** — receiver-side load: ramp channel-change bursts against
  the receiver LAN endpoints, same metrics style as `beam-load`. Before building,
  read `receiver/CLAUDE.md` for the exact port (LAN HTTP on :80) and payloads.
- **Cable-box source profile** — a local-capture scenario (no WAN source
  dependency) to contrast against the streaming-stick numbers for marketing.

## Conventions

- Keep this crate dependency-light and out of the PRISM workspace — it's an ops
  tool, not shipped code.
- New load generators go here as additional binaries (`[[bin]]` in `Cargo.toml`),
  sharing the metrics/CSV style of `beam-load`.
- `target/` is gitignored (root `.gitignore`); `Cargo.lock` is kept.
