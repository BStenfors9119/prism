# tsr-loadtest

A standalone load-testing toolkit for PRISM venue deployments. It is **not**
part of the PRISM build/deploy — the workspace excludes it (`prism/Cargo.toml`),
so it has its own `Cargo.lock` and builds independently.

```
cd prism/_load_test
cargo build --release
./target/release/beam-load --help
```

## What it's for

A "busy bar during a big game" doesn't stress PRISM's fan-out (10–15 receivers
off one beam is trivial). It stresses the **shared Spectrum WAN at the pfSense
boundary**: the guest network (patrons' phones/tablets) and the TSR receiver VPN
egress the same uplink. The high-leverage failure mode is the **source**: the
game comes off a streaming stick pulling over the WAN, so if patrons saturate
the link, the stick buffers and *every* TV stutters at once.

So the test is: pull the **real** beam with a swarm of clients on the TSR VPN,
flood the guest network, and find the guest Mbps at which beam stalls appear.

## Components

| Piece | Where it runs | Role |
| --- | --- | --- |
| `beam-load` (this crate) | TSR VPN | N real WS beam clients; reports throughput, stalls, disconnects. The probe. |
| `flood/wan-flood.sh` | Guest SSID | Ramps iperf3 streams to saturate the shared WAN. The load. |
| `recv-load` (planned) | TSR VPN/LAN | Hammer receiver LAN endpoints (`/api/channel`, `/api/power`, …) — see "Both ends". |

## The streaming-stick run (primary scenario)

1. On the TSR VPN, point the swarm at the live beam and log to CSV:
   ```
   ./target/release/beam-load --ip <prism-ip> --port <socket_port> -c 15 --csv run.csv
   ```
   (`socket_port` is the audio beam port from the `BeamServer` config.)
2. On a guest-SSID machine, flood the shared WAN against an iperf3 server you
   control:
   ```
   ./flood/wan-flood.sh <iperf3-server-host>
   ```
3. Line up the timestamps. **The guest Mbps at the first sustained jump in the
   `stalls` column is your headroom number** — "the system survives a busy bar
   up to X Mbps of patron traffic."
4. Enable pfSense priority queuing for the streaming stick (and/or the TSR VLAN)
   and re-run. The failure point should jump — that delta is the value of the
   QoS policy, and a good marketing number.

## Finding PRISM's fan-out ceiling (secondary)

Ignore the WAN, ramp clients past realistic to find where PRISM itself degrades:
```
./target/release/beam-load --ip <prism-ip> --port <socket_port> -c 200 --ramp-secs 60 --csv ceiling.csv
```
Watch for the client count where `maxgap`/`stalls` climb or `still connected`
drops.

## Metrics

Live line + CSV per report tick:

- `agg_mbps` — aggregate media throughput across all clients
- `stalls` — windows with no media frame for `--stall-ms` (default 1000 ms); the
  key signal for source-feed stutter
- `maxgap` — worst inter-frame gap (ms)
- `reconnects` / `connect_failures` — connection churn
- `connected` — clients currently holding an open beam

## Roadmap

- `recv-load` binary: receiver-side load (LAN command bursts + phoneHome storm).
- Cable-box source profile: a local-capture scenario (no WAN source dependency)
  to contrast against the streaming-stick numbers for marketing material.
