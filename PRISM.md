# PRISM

**The Sports Remote — PRISM**  
*Precision Routing and Integrated Stream Manager*

---

## What PRISM Is

PRISM is a Rust-based stream distribution server designed to run on-site at sports venues. Its job is to take raw video from a capture device, encode and package it, distribute it as a synchronized multi-stream broadcast, and report its status back to the TSR cloud platform.

It runs as a managed Linux (or Windows) service on embedded or purpose-built hardware deployed at each venue. Each physical device hosts and manages one or more **beams** — independent video pipelines that capture, encode, serve, and synchronize a stream.

PRISM bridges two worlds:

- **Inward**: it talks to local hardware — V4L2 capture cards, ALSA audio devices, FIFO pipes, local filesystems, and systemd.
- **Outward**: it talks to the TSR cloud API for device registration, configuration retrieval, and telemetry; and to downstream WebSocket clients for synchronized playback.

---

## Core Concept: The Beam

The **beam** is the fundamental unit of work in PRISM. Everything the system does is organized around creating, running, and controlling beams.

A beam is a complete, self-contained video pipeline:

```
[Capture Device]
      │
      ▼
[FFmpeg Streamer]     ← encodes, overlays, pushes RTMP
      │
      ▼
[RTMP Server]         ← beam-manager binary, one per beam, managed by systemd
      │
      ▼
[Muxer (FFmpeg)]      ← re-muxes to MPEGTS, pipes to stdout
      │
      ▼
[WebSocket Server]    ← broadcasts to all connected clients
      │
      ▼
[Connected Clients]   ← downstream players, displays, or other beams
```

Each beam owns a set of ports: one for RTMP ingest, one for the WebSocket broadcast, one for ZMQ control, and optional ports for HLS and FLV output. The beam's configuration — ports, media path, QR code, ad ticker — is fetched from the TSR API at startup and stored per-device.

A beam is created by posting to the HTTP API. It is then:

1. Registered in the TSR backend
2. Given a systemd service for its RTMP server
3. Assigned an FFmpeg process for capture and encoding
4. Given a WebSocket server for broadcasting
5. Connected to a muxer that pulls from the RTMP server and pushes binary frames out to clients

Beams can be started, stopped, restarted, updated, and deleted individually without affecting other beams or the PRISM core process.

---

## Core Concept: Code Path of a Beam

The same pipeline diagrammed above, but labeled with the exact Rust modules and methods that execute each step. The flow is top-down from orchestrator entry to per-client fan-out.

```
Prism::create()                                 core/src/prism/mod.rs:42
      │   fetch BeamServer list from TSR API, spawn one task per beam
      ▼
Prism::start_prism_beam_server(beam)            core/src/prism/mod.rs:139
      │   ensure per-beam RTMP systemd service, then form the beam
      ▼
Prism::form_prism_beam(beam)                    core/src/prism/mod.rs:211
      │
      ├──► [Capture Device]
      │      MediaSource::new()                 core/src/media_source/mod.rs:22
      │      MediaSource::get_v4l2_media_source_path()
      │                                         core/src/media_source/mod.rs:118
      │
      ├──► [FFmpeg Streamer]  (encodes, overlays, pushes RTMP)
      │      MediaSource::start()               core/src/media_source/mod.rs:47
      │      spawns _scripts/ffmpeg-streamer-with-ad-space.sh
      │
      ├──► [RTMP Server]  (tsr-beam-manager binary, systemd-managed)
      │      RtmpService::rtmp_server_service_exists()
      │                                         core/src/rtmp_service/mod.rs
      │      RtmpService::create_rtmp_server_service()
      │                                         core/src/rtmp_service/mod.rs:31
      │      RtmpService::restart_rtmp_server_service()
      │                                         core/src/rtmp_service/mod.rs:357
      │          │
      │          └─► beam-manager fn main()     beam-manager/src/main.rs:33
      │               MediaFeed::new()          beam-manager/src/media_feed/mod.rs:27
      │               MediaFeed::start_rtmp_rs_server()
      │                                         beam-manager/src/media_feed/mod.rs:64
      │               RtmpRsServerHandler::on_connect / on_publish
      │                                         beam-manager/src/media_feed/mod.rs:15
      │
      ├──► [WebSocket Server]  (per-beam broadcast + sync engine)
      │      BeamManager::start_beam_server()   core/src/beam/mod.rs:161
      │      BeamManager::handle_msg()          core/src/beam/mod.rs:191
      │      broadcasts via tokio::sync::broadcast channel (10k cap),
      │      handles "client_timestamp" / "sync" protocol
      │
      └──► [Muxer (FFmpeg)]  (RTMP pull → MPEGTS pipe → WebSocket)
             Streamliner::new()                 core/src/streamliner/mod.rs:18
             Streamliner::mux()                 core/src/streamliner/mod.rs:25
             spawns _scripts/ffmpeg-muxer.sh, reads stdout chunks,
             forwards them to the WebSocket server via
             BeamManager::connect_client()      core/src/beam/mod.rs:145
             Streamliner::create_stream_config()
                                                core/src/streamliner/mod.rs:166

                         │
                         ▼
                 [Connected Clients]
                 receive frames from the broadcast channel inside
                 BeamManager::handle_msg()      core/src/beam/mod.rs:298
```

### Step-to-Call Mapping

| # | Conceptual step | Module | Key function(s) |
|---|-----------------|--------|-----------------|
| 0 | Orchestrator entry | `core/src/prism/mod.rs` | `Prism::create` → `Prism::start_prism_beam_server` → `Prism::form_prism_beam` |
| 1 | Capture device resolution | `core/src/media_source/mod.rs` | `MediaSource::new`, `MediaSource::get_v4l2_media_source_path`, `MediaSource::get_available_media_devices` |
| 2 | FFmpeg streamer spawn | `core/src/media_source/mod.rs` | `MediaSource::start` (runs `ffmpeg-streamer-with-ad-space.sh`) |
| 3a | RTMP systemd service (core side) | `core/src/rtmp_service/mod.rs` | `RtmpService::create_rtmp_server_service`, `start_rtmp_server_service`, `restart_rtmp_server_service`, `stop_rtmp_server_service`, `remove_rtmp_server_service`, `rtmp_server_service_exists` |
| 3b | RTMP server process (beam-manager binary) | `beam-manager/src/main.rs`, `beam-manager/src/media_feed/mod.rs` | `main`, `MediaFeed::new`, `MediaFeed::start_rtmp_rs_server`, `RtmpRsServerHandler::on_connect`, `RtmpRsServerHandler::on_publish` |
| 4 | Muxer (FFmpeg) spawn + frame forwarding | `core/src/streamliner/mod.rs` | `Streamliner::new`, `Streamliner::mux` (runs `ffmpeg-muxer.sh`), `Streamliner::create_stream_config` |
| 5 | WebSocket server + broadcast + sync | `core/src/beam/mod.rs` | `BeamManager::start_beam_server`, `BeamManager::handle_msg`, `BeamManager::connect_client` |
| 6 | Connected client fan-out | `core/src/beam/mod.rs` | `BeamManager::handle_msg` broadcast arm (`rx.recv()` → binary frame → `writer.send`) |

### How `form_prism_beam` Assembles the Pipeline

`Prism::form_prism_beam` (`core/src/prism/mod.rs:211`) is where every arrow in the diagram is wired, in this order:

1. Construct a `MediaSource` and call `MediaSource::start()` — the FFmpeg streamer subprocess begins pushing RTMP to `rtmp://[ip]:[rtmp_port]/live/beam` (`core/src/prism/mod.rs:234–242`).
2. Sleep 3 s. Build a `BeamManager`, clone it, and `tokio::spawn` `BeamManager::start_beam_server(true)` — the per-beam WebSocket server comes online on `socket_port` (`core/src/prism/mod.rs:246–252`).
3. Sleep 2 s. Wrap the same `BeamManager` in a `Streamliner` and `tokio::spawn` `Streamliner::mux("_scripts/ffmpeg-muxer.sh", true)` — the muxer subprocess pulls RTMP, emits MPEGTS on stdout, and `mux` forwards each chunk into the WebSocket via `BeamManager::connect_client` (`core/src/prism/mod.rs:262–276`).
4. Shell out to `_scripts/open-beam-ports.sh` (or `.ps1`) to open firewall ports (`core/src/prism/mod.rs:307–335`).

The RTMP server itself is out-of-process. `Prism::start_prism_beam_server` (`core/src/prism/mod.rs:139`) checks `RtmpService::rtmp_server_service_exists()` and calls either `create_rtmp_server_service()` or `restart_rtmp_server_service()` before delegating to `form_prism_beam`. The installed systemd unit launches `/usr/bin/tsr-beam-manager`, whose `main` (`beam-manager/src/main.rs:33`) builds a `MediaFeed` and runs `MediaFeed::start_rtmp_rs_server` (`beam-manager/src/media_feed/mod.rs:64`) — the RTMP listener that FFmpeg publishes into.

---

## Architecture: Two Binaries, One System

PRISM is built as a Cargo workspace with two binaries that work together:

### `tsr-prism` (core)

The orchestrator. Runs once per device as a persistent systemd service. Owns:

- The HTTP control API (port 1111)
- Device registration and phone-home logic
- Beam lifecycle management (spawn, restart, delete)
- WebSocket broadcast servers (one per beam)
- Muxer processes (one per beam)
- FFmpeg streamer processes (one per beam)
- Roku device discovery and control
- Configuration management

### `tsr-beam-manager`

A purpose-built RTMP server. Spawned once per beam as its own systemd service (e.g., `tsr-prism-rtmp-server-2222.service`). Owns:

- An RTMP listener on a specific port
- Reception of the FFmpeg PUBLISH stream
- Passing the stream to the muxer layer

The separation is intentional: individual beam RTMP servers can be restarted, monitored, and managed independently from the core process. A crashed RTMP server for beam 2 doesn't take down beam 1 or the HTTP API.

---

## Key Domains

### 1. Device Domain — Identity and Lifecycle

Before PRISM does anything with video, it establishes the device's identity within the TSR platform.

**At first boot:**
- Reads the hardware serial number (via `machine-uid`)
- Reads the local IP address
- Checks the TSR API for existing registration
- If not found: POSTs device metadata to the API, receives an auth token (cert), and saves it to `config.toml`

**Ongoing:**
- Uses the cert for all subsequent API calls
- Phone-home logic (code present, cron currently disabled) would POST telemetry and check for reboot commands

**Key struct:** `Registration`, `TsrConfig`, `PrismConfig` inside `Settings`  
**Key files:** `core/src/device/mod.rs`, `core/src/settings/mod.rs`

The device identity is the foundation. Without a valid cert and location ID, the system cannot retrieve beam configurations or push telemetry.

---

### 2. Configuration Domain — Single Source of Truth

Settings flow from two sources into a unified runtime config:

- **`config.toml`** — stored at `/etc/tsr-prism/config.toml`, managed via the `confy` crate. Contains the location ID, cert, API URL, installed flag, and device metadata.
- **`.env`** — stored at `/etc/tsr-prism/.env`, loaded via `dotenvy`. Controls runtime behavior: log level, environment (dev/prod), systemd paths, service user.

The `Settings` struct is the single access point. It serializes/deserializes via Serde and is read at startup and after any write operation. Config updates (e.g., after device registration) are written back immediately.

File path resolution is platform-aware: scripts and data live under `/usr/lib/tsr-prism/`, config files under `/etc/tsr-prism/`. On Windows, both resolve to `C:\Program Files\TSR Prism\`.

**Key files:** `core/src/settings/mod.rs`

---

### 3. Beam Management Domain — Orchestration

`Prism` is the top-level orchestrator. It:

- Fetches the device's beam list from the TSR API at startup (filtering by local IP to find beams belonging to this specific device)
- For each beam: ensures its RTMP systemd service exists (creates it if not), then calls `form_prism_beam()`
- `form_prism_beam()` wires the full pipeline: MediaSource → RTMP server → BeamManager WebSocket server → Streamliner muxer
- Tracks all running beam tasks as `tokio::JoinHandle`s in a vec

At runtime, the HTTP API provides control over individual beams: create, start, stop, restart, update, delete, and restart-all.

**Key files:** `core/src/prism/mod.rs`, `core/src/beam/mod.rs`

---

### 4. Media Capture Domain — Video Input

`MediaSource` handles the ingest side: reading from a V4L2 capture device or a media file and feeding it into the encoding pipeline.

It does this by spawning an FFmpeg subprocess using `ffmpeg-streamer-with-ad-space.sh`. The script:

- Detects available V4L2 device capabilities via `v4l2-ctl`
- Detects ALSA audio device via `arecord`
- Constructs a complex FFmpeg filter graph:
  - Video: deinterlace → scale to 1920x1080 → pad right side for QR panel (240px)
  - QR code overlay: fades in/out on a 15-minute cycle on the right panel
  - Ticker text: scrolls across the bottom from a named FIFO pipe (`ad_pipe_[port].txt`)
  - Audio: resampled to 48kHz AAC 64kbps
- Pushes the encoded stream via RTMP to `rtmp://[ip]:[rtmp_port]/live/beam`

Hardware encoding (h264_vaapi) is supported where available. The default is software (libx264) at ultrafast preset with a 4Mbps bitrate.

The ZMQ filter (`zmq=bind_address=tcp://127.0.0.1:[zmq_port]`) is embedded in the FFmpeg filter graph, allowing live control of video parameters (e.g., zoom) without restarting the stream.

**Key files:** `core/src/media_source/mod.rs`, `core/_scripts/ffmpeg-streamer-with-ad-space.sh`

---

### 5. RTMP Service Domain — Ingest Server

`RtmpService` manages the lifecycle of per-beam `tsr-beam-manager` processes as systemd services.

For each beam, it generates a systemd unit file at `/run/systemd/system/tsr-prism-rtmp-server-[port].service` that runs:

```
/usr/bin/tsr-beam-manager --url [ip] --port [rtmp_port] --http-port [http] --flv-port [flv] --hls-port [hls]
```

The `tsr-beam-manager` binary (built from the `beam-manager` crate) runs `rtmp-rs` to accept RTMP PUBLISH connections from FFmpeg. It's a thin, single-purpose process: receive the stream, make it available.

Start/stop/restart are delegated to `systemctl` via shell commands. Existence checks read the unit file path directly.

**Key files:** `core/src/rtmp_service/mod.rs`, `beam-manager/src/main.rs`, `beam-manager/src/media_feed/mod.rs`

---

### 6. Broadcast and Sync Domain — Stream Distribution

This is the most complex domain. After the RTMP server receives the stream, `Streamliner` + `BeamManager` handle muxing and synchronized broadcast.

**Streamliner** (one per beam):
- Spawns `ffmpeg-muxer.sh`, which pulls the RTMP stream and re-encodes to MPEGTS piped to stdout
- Reads MPEGTS chunks from the FFmpeg stdout pipe
- Wraps each chunk in a binary frame: `[4B: length][8B: nanosecond timestamp][payload]`
- Sends the frame to the `BeamManager` WebSocket server via a local WebSocket connection

**BeamManager** (one per beam):
- Runs a WebSocket server on `socket_port`
- Accepts connections from the Streamliner and from other beam clients
- Broadcasts every incoming frame to all connected clients via a `tokio::sync::broadcast` channel (10,000-event capacity)
- Implements a custom time-synchronization protocol:
  - Clients send `{"type": "client_timestamp", "ts": [ms]}` back to the server
  - The server tracks the timestamp from each connected client
  - It calculates the offset between server time and each client's reported time
  - If any client drifts beyond 500ms ahead of the server: it sends a hard resync command with a skip value
  - If any client drifts 200ms–500ms: it sends a soft sync with a delay (buffer the slowest) and skip (drop frames to catch up)
  - If within 200ms tolerance: only the delay value is sent to equalize multi-client playback

The sync protocol's goal is to keep all connected displays showing the same frame at the same moment — critical for venue environments with multiple screens.

**Key files:** `core/src/beam/mod.rs`, `core/src/streamliner/mod.rs`

---

### 7. HTTP Control Domain — The API

`create_prism_http_server()` defines an Axum router on port 1111. It is the external interface through which the TSR platform or local operators control the device.

**Endpoint groups:**

| Group | Endpoints | Purpose |
|-------|-----------|---------|
| Settings | `GET /api/` | Read current config |
| Beam control | `POST /api/beam/create`, `/start`, `/stop`, `/restart`, `/delete`, `/update`, `GET /api/beam/restart-all` | Full beam lifecycle |
| Media | `POST /api/beam/create/encoded` | JSON-only beam creation |
| Devices | `GET /api/media/sources` | List V4L2/ALSA devices |
| Roku | `GET /api/roku/devices`, `POST /api/roku/navigate` | TV control |
| Panel | `POST /api/panel/logo` | Upload panel logo |
| System | `GET /api/prism/reset`, `/api/prism/reset/hard` | Soft and hard reset |

Beam create accepts multipart form data (media file + QR image + JSON metadata). The binary files are saved to `/usr/lib/tsr-prism/_data/uploads/`, and the metadata is posted to the TSR API before starting the pipeline.

**Key files:** `core/src/main.rs` (route definitions and handlers), `core/src/beam/mod.rs` (BeamMedia)

---

### 8. Roku Domain — Display Control

`Roku` provides discovery and command of Roku streaming devices on the local network.

Discovery uses SSDP: it sends an `M-SEARCH` multicast to `239.255.255.250:1900` and listens for responses, parsing the `Location:` header to find Roku IPs and ports (default 8060).

Control uses Roku's External Control Protocol (ECP): simple HTTP POST requests to `http://[roku_ip]:8060/keypress/[key]`. This allows PRISM to navigate Roku menus, launch apps, or control playback from the same HTTP API as the rest of the system.

**Key files:** `core/src/roku/mod.rs`

---

## Runtime Picture

At steady state on a device with two beams running:

```
Processes:
  tsr-prism                         (core, pid 1 via systemd)
  tsr-beam-manager --port 2222      (beam 1 RTMP server)
  tsr-beam-manager --port 2223      (beam 2 RTMP server)
  ffmpeg [streamer, beam 1]         (capture → encode → RTMP push)
  ffmpeg [streamer, beam 2]
  ffmpeg [muxer, beam 1]            (RTMP pull → MPEGTS pipe)
  ffmpeg [muxer, beam 2]

Ports (beam 1 / beam 2):
  1111            HTTP control API (core)
  2222 / 2223     RTMP ingest (tsr-beam-manager)
  8080 / 8083     HTTP (beam-manager)
  8081 / 8084     FLV output
  8082 / 8085     HLS output
  5555 / 5556     ZMQ control (FFmpeg filter)
  9999 / 9998     WebSocket broadcast (core BeamManager)

Memory: ~200–400 MB total
Threads/Tasks: ~40–60 OS threads + Tokio tasks
```

---

## External Dependencies

| System | Protocol | Direction | What For |
|--------|----------|-----------|----------|
| TSR Backend API (`api.thesportsremote.com`) | HTTPS REST | Outbound | Device registration, cert issuance, beam config retrieval, phone-home |
| V4L2 capture device | Local ioctl | Inbound | Raw video frames |
| ALSA audio device | Local ioctl | Inbound | Raw audio |
| FFmpeg | Subprocess + pipe | Both | Encode, mux, filter, RTMP I/O |
| systemd | D-Bus + shell | Local | Manage per-beam RTMP services |
| Roku devices | HTTP (ECP) + SSDP | Outbound | Display navigation |
| Local filesystem | POSIX | R/W | Config, media uploads, FIFO pipes, scripts |

---

## Data That Flows to the TSR Cloud

PRISM communicates with the TSR backend in three ways:

1. **Registration** — on first boot, sends device serial, IP, type, and location ID. Receives an auth token that identifies this device permanently.

2. **Configuration pull** — on every startup, fetches the list of `BeamServer` records assigned to this device's IP. Each record contains all port assignments, media paths, and display settings.

3. **Phone-home telemetry** — when active, sends the cert, IP, serial, and version string. Receives in return any pending commands (e.g., a reboot instruction via `system_power == 1`).

The cert (JWT) stored in `config.toml` is the credential that ties all three together.

---

## How PRISM Fits Into the Larger TSR Platform

PRISM is the **edge node** of the TSR platform. The TSR backend is the central coordinator:

```
[TSR Cloud Platform]
      │
      │  HTTPS (REST)
      │
[PRISM Device @ Venue]
      │
      ├─── [Capture Hardware]  (V4L2 / HDMI capture card)
      ├─── [Display Hardware]  (Roku TVs via ECP)
      └─── [WebSocket Clients] (downstream players)
```

The cloud assigns beams to devices, stores configurations, issues credentials, and receives telemetry. PRISM executes those configurations locally, isolated from network instability after the initial sync, and provides real-time stream distribution to venue displays.

The HTTP API on port 1111 is the local control plane — the cloud platform drives it, but it can also be called directly for on-site operation and diagnostics.

---

## Summary of Key Abstractions

| Abstraction | What It Represents |
|-------------|-------------------|
| `BeamServer` | A single video pipeline configuration (ports, media path, display settings) |
| `Prism` | The orchestrator that manages all beams on a device |
| `BeamManager` | The WebSocket broadcast server + sync engine for one beam |
| `MediaSource` | The capture-to-RTMP pipeline (FFmpeg streamer subprocess) |
| `Streamliner` | The RTMP-to-WebSocket muxing pipeline (FFmpeg muxer subprocess) |
| `RtmpService` | Lifecycle manager for the tsr-beam-manager systemd services |
| `Device` | The device's identity and relationship with the TSR cloud |
| `Settings` | All runtime configuration, read/write from TOML + .env |
| `Roku` | SSDP discovery + ECP control of local Roku display devices |
