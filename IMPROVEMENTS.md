# TSR PRISM — Improvement Plan

**Project:** TSR PRISM (The Sports Remote - PRISM)  
**Language:** Rust (Edition 2024)  
**Purpose:** Multi-stream video splitting and distribution server supporting RTMP, WebSocket, and ZMQ protocols for sports venue broadcast infrastructure.  
**Date:** 2026-04-06

---

## Executive Summary

TSR PRISM is a functionally capable video streaming server but carries significant technical debt in three critical areas: **security**, **stability**, and **testability**. The codebase has ~94 `unwrap()` calls, zero Rust unit tests, unauthenticated HTTP endpoints, and hard-coded secrets. These issues must be addressed before the project can scale safely. This plan is organized by priority tier so work can be sequenced rationally.

---

## Priority Tier 1 — Critical (Address First)

### 1.1 Replace `unwrap()` / `expect()` with Proper Error Handling

**Problem:** 94 `unwrap()` calls exist across the codebase. Any one of these can panic in production when a network call fails, an IP address is unavailable, or a config value is missing.

**Locations requiring immediate attention:**
- `core/src/main.rs` — 13 unwrap calls (port binding, IP detection, config loading)
- `core/src/device/mod.rs` — chained `.ok().unwrap()` anti-pattern
- `core/src/beam/mod.rs` — socket and channel operations
- `beam-manager/src/media_feed/mod.rs` — RTMP server startup

**Action Plan:**
1. Define a top-level `PrismError` enum in `core/src/error.rs` using `thiserror`:
   ```rust
   #[derive(Debug, thiserror::Error)]
   pub enum PrismError {
       #[error("Configuration error: {0}")]
       Config(#[from] confy::ConfyError),
       #[error("Network error: {0}")]
       Network(#[from] reqwest::Error),
       #[error("IO error: {0}")]
       Io(#[from] std::io::Error),
       // ...
   }
   ```
2. Propagate errors upward with `?` operator throughout all modules.
3. Handle top-level errors in `main()` with structured logging, not a crash.
4. Replace `expect("message")` with contextual error returns where feasible.
5. Use `unwrap_or_else`, `ok_or`, and `map_err` appropriately at logical boundaries.

**Estimated Impact:** Eliminates entire class of production panics.

---

### 1.2 Authenticate HTTP Endpoints

**Problem:** The Axum HTTP server on port 1111 accepts all requests from any origin with no authentication. This includes stream control, file upload, and device management endpoints.

**Current state:**
```rust
CorsLayer::new().allow_origin(Any)  // allows all origins
// No middleware for auth checks
```

**Action Plan:**
1. Add an API key mechanism: generate a key on first install, store in config, require it as a header (`X-Api-Key`) on all state-mutating endpoints.
2. Narrow CORS to known origins (device IP ranges or specific hostnames):
   ```rust
   CorsLayer::new()
       .allow_origin("http://localhost:3000".parse::<HeaderValue>().unwrap())
       .allow_methods([Method::GET, Method::POST])
   ```
3. Create an Axum middleware extractor that validates the key:
   ```rust
   pub struct ApiKey(String);
   // impl FromRequestParts...
   ```
4. Apply the middleware to all routes except health check.
5. Rate-limit endpoints using `tower_governor` or a custom token bucket.

---

### 1.3 Remove Hard-Coded Secrets

**Problem:** Secrets are embedded in source code and plain-text config files:
- Hard-coded RTMP password: `"pr1smB3aming"` in `beam-manager`
- JWT cert stored in `config.toml` in plain text
- API URL embedded in source (`https://api.thesportsremote.com/api`)

**Action Plan:**
1. Move all secrets to environment variables loaded via `dotenvy` (already in deps).
2. Remove hard-coded credential strings from source; replace with `env::var("RTMP_PASSWORD")`.
3. Do not store JWT tokens in the TOML config — store in a separate secrets file with `600` permissions owned by the service user.
4. Add a startup validation step that errors out if required secrets are missing rather than using defaults.
5. Add `.env` and `config.toml` entries containing secrets to `.gitignore` (verify they are already excluded).
6. Document required environment variables in a `config.example.env` file.

---

### 1.4 Fix Systemd Service Running as Root

**Problem:** `tsr-prism.service` specifies `User=root`. Combined with unauthenticated endpoints, this is a full system compromise vector.

**Current service file:**
```ini
[Service]
User=root  # ← critical issue
NoNewPrivileges=true
```

**Action Plan:**
1. Create a dedicated `tsr-prism` system user during `.deb`/`.rpm` package install (`adduser --system --no-create-home tsr-prism`).
2. Update service file: `User=tsr-prism`.
3. Change ownership of `/usr/lib/tsr-prism/`, `/etc/tsr-prism/`, and data directories to `tsr-prism`.
4. Identify any operations requiring elevated privileges (e.g., binding ports <1024, managing systemd units) and use `AmbientCapabilities=CAP_NET_BIND_SERVICE` or `systemctl --user` for beam services instead of root.
5. Add `ProtectSystem=strict`, `ProtectHome=true`, `ReadWritePaths=/var/lib/tsr-prism` to the service file for additional hardening.

---

### 1.5 Input Validation and Command Injection Prevention

**Problem:** User-provided values (beam paths, port numbers, file uploads, Roku IPs) are passed to shell scripts and file system operations without sanitization. This risks command injection and path traversal.

**Action Plan:**
1. Validate all port numbers are in range `[1024, 65535]` before use.
2. Sanitize file paths — reject any path containing `..`, absolute path prefixes, or shell metacharacters.
3. Validate IP addresses using `std::net::IpAddr::from_str()`.
4. For file uploads: validate MIME type, enforce extension allowlist, cap size to a configured limit (default 10 MB, not 100 MB).
5. Use `std::process::Command` argument arrays (already used in some places) — never interpolate user values into shell strings.
6. Add structured input DTOs with validation using the `validator` crate or manual checks before any processing.

---

## Priority Tier 2 — Stability and Quality

### 2.1 Add Unit and Integration Tests

**Problem:** Zero Rust unit tests exist. Only shell scripts for manual testing. This makes refactoring dangerous and bugs invisible until production.

**Action Plan:**
1. Add `#[cfg(test)]` modules to each source module starting with the most critical:
   - `settings/mod.rs` — config load/save round-trip (a stub already exists)
   - `device/mod.rs` — mock HTTP calls with `mockito` or `wiremock`
   - `beam/mod.rs` — test sync logic, drift detection thresholds
   - `media_source/mod.rs` — FFmpeg argument construction
2. Add integration tests in `core/tests/`:
   - Full HTTP endpoint tests using `axum::test` or `reqwest` against a test server
   - Config file read/write lifecycle
3. Add `beam-manager/tests/` for RTMP server connection tests.
4. Add a `Makefile` or `justfile` target: `just test` to run all tests.
5. Enforce test coverage with a CI minimum threshold (start at 30%, grow to 70%).

**Tools to add to dev-dependencies:**
```toml
[dev-dependencies]
tokio-test = "0.4"
wiremock = "0.6"
tempfile = "3"
```

---

### 2.2 Structured Logging and Observability

**Problem:** The custom logger in `core/src/logger/mod.rs` uses `println!`/`eprintln!` with ANSI color codes. Mixed with raw `println!` calls elsewhere, this produces inconsistent, hard-to-parse output.

**Action Plan:**
1. Replace the custom logger with `tracing` + `tracing-subscriber`:
   ```toml
   tracing = "0.1"
   tracing-subscriber = { version = "0.3", features = ["json", "env-filter"] }
   ```
2. Replace all `println!` / `eprintln!` / custom logger calls with `tracing::info!`, `tracing::error!`, etc.
3. Emit structured JSON logs when `ENV=prod`, human-readable logs in dev.
4. Add `tracing::instrument` to long-running async functions for automatic span tracking.
5. Add a `/health` HTTP endpoint returning JSON:
   ```json
   { "status": "ok", "version": "0.0.557", "uptime_seconds": 3600 }
   ```
6. Add a `/metrics` endpoint (Prometheus text format) exposing:
   - Active beam count
   - Connected WebSocket clients
   - Bytes sent/received
   - Stream restart count
   - Phone-home last success timestamp

---

### 2.3 Configuration Validation at Startup

**Problem:** The app proceeds silently when configuration is missing or malformed, leading to failures deep in the call stack with unhelpful errors.

**Action Plan:**
1. Add a `validate()` method to `Settings` that checks all required fields are non-empty.
2. At startup, call `validate()` and fail fast with a clear error message listing every missing/invalid field.
3. Add sane defaults for optional values and document them.
4. Validate URL fields are parseable `Url` types using the `url` crate.
5. Add a `--validate-config` CLI flag that checks config and exits without starting services.

---

### 2.4 Replace Archived `job_scheduler` Crate

**Problem:** `job_scheduler 1.2.1` is archived on GitHub and no longer maintained. `tokio-cron-scheduler` is already in dependencies and is actively maintained.

**Action Plan:**
1. Audit all uses of `job_scheduler`.
2. Migrate to `tokio-cron-scheduler` equivalents.
3. Remove `job_scheduler` from `Cargo.toml`.
4. Verify `tokio-cron-scheduler 0.14.0` is up to date (latest is 0.13.x as of late 2025 — check crates.io).

---

### 2.5 Network Timeouts on All External Calls

**Problem:** HTTP calls to `api.thesportsremote.com` and other network operations lack explicit timeouts. A hung request will block threads/tasks indefinitely.

**Action Plan:**
1. Configure the `reqwest` client with timeouts at construction time:
   ```rust
   Client::builder()
       .timeout(Duration::from_secs(10))
       .connect_timeout(Duration::from_secs(5))
       .build()?
   ```
2. Reuse a single `reqwest::Client` across the application (store in `Arc` in app state).
3. Add timeout wrappers to ZMQ socket operations.
4. Add `tokio::time::timeout()` around WebSocket frame operations that could block.
5. Implement retry logic with exponential backoff for phone-home calls (use `backoff` crate).

---

### 2.6 Refactor Large Modules

**Problem:** `core/src/beam/mod.rs` handles stream sync, WebSocket management, ZMQ commands, FFmpeg spawning, and ad insertion — too many responsibilities in one file (~600+ lines).

**Action Plan:**
1. Split `beam/mod.rs` into:
   - `beam/sync.rs` — client timestamp tracking and drift detection
   - `beam/websocket.rs` — WebSocket server and broadcast logic
   - `beam/ffmpeg.rs` — process spawning and management
   - `beam/zmq.rs` — ZMQ command socket handling
   - `beam/ads.rs` — FIFO-based ad insertion
2. Similarly, split `main.rs` logic into:
   - `startup.rs` — initialization sequence
   - `routes.rs` — Axum route definitions
   - `services.rs` — background task spawning
3. Extract platform-specific code (`cfg!(target_os = "windows")` branches) into a `platform/` module with a common trait interface:
   ```rust
   trait PlatformServices {
       fn run_script(&self, script: &str, args: &[&str]) -> Result<()>;
       fn elevate_privileges(&self) -> Result<()>;
   }
   ```

---

## Priority Tier 3 — Performance and Scalability

### 3.1 WebSocket Backpressure and Client Management

**Problem:** The beam server broadcasts to all connected clients without checking if they can accept frames. Slow clients will cause buffer growth. The broadcast channel has a fixed 10,000-event buffer with no overflow policy.

**Action Plan:**
1. Use `tokio::sync::broadcast` with a configurable capacity (default 1,000 frames).
2. For slow clients: implement a "drop-oldest" strategy by catching `RecvError::Lagged` and logging a warning rather than panicking.
3. Track per-client send latency; disconnect clients that are consistently >2x the target frame interval.
4. Add a maximum connected-client limit (configurable, default 50 to match RTMP limit).
5. Implement graceful drain on shutdown: flush pending frames before closing WebSocket connections.

---

### 3.2 Connection and Process Pooling

**Problem:** Each beam spawns independent FFmpeg processes and shell scripts without a management layer. There is no accounting for total resource usage.

**Action Plan:**
1. Track all spawned child processes in a shared registry (`Arc<Mutex<HashMap<BeamId, Child>>>`).
2. Enforce a maximum concurrent FFmpeg process count (configurable, default 10).
3. Reuse the `reqwest::Client` (see 2.5) instead of creating per-call instances.
4. Consider using a process supervisor pattern for FFmpeg: if a process exits unexpectedly, auto-restart with exponential backoff up to a configured max retries.

---

### 3.3 Async I/O for File Operations

**Problem:** Some config reads, logo writes, and script file operations use synchronous I/O inside async contexts, which blocks Tokio worker threads.

**Action Plan:**
1. Replace blocking file operations in async functions with `tokio::fs::*` equivalents.
2. Use `tokio::task::spawn_blocking` for any remaining sync I/O that cannot be easily converted.
3. For logo/upload writes, stream directly to disk using `tokio::io::copy` rather than collecting into memory first.

---

### 3.4 Reduce Lock Contention

**Problem:** `Arc<Mutex<BeamManager>>` is cloned on every HTTP request and locked on every WebSocket message. Under high load this serializes work.

**Action Plan:**
1. Audit each `Mutex` usage — determine if `RwLock` is more appropriate (read-heavy data).
2. Replace `Mutex<HashMap<...>>` with `DashMap` (lock-free concurrent hashmap) for client tracking:
   ```toml
   dashmap = "6"
   ```
3. Move immutable configuration data out of locks into `Arc<T>` (no mutex needed).
4. Use `tokio::sync::Mutex` (not `std::sync::Mutex`) inside async tasks to avoid blocking the thread pool.

---

## Priority Tier 4 — Developer Experience and Maintainability

### 4.1 Add `clippy` and `rustfmt` Enforcement

**Problem:** No lint configuration exists. Code style is inconsistent and potential bugs (`clippy::unwrap_used`, `clippy::expect_used`) go undetected.

**Action Plan:**
1. Add `clippy.toml` or `.cargo/config.toml` with deny rules:
   ```toml
   [target.'cfg(all())'.rustflags]
   # In .cargo/config.toml:
   # Add to CI: cargo clippy -- -D warnings
   ```
2. Add `rustfmt.toml` for consistent formatting.
3. Add a `Makefile`/`justfile` with:
   ```
   lint:  cargo clippy -- -D warnings
   fmt:   cargo fmt --check
   test:  cargo test
   check: cargo check --all-targets
   ```
4. Clean up all commented-out code blocks (beam/mod.rs lines 39-250, prism/mod.rs, main.rs).

---

### 4.2 API Documentation

**Problem:** No endpoint documentation exists. New developers or integration partners have no reference.

**Action Plan:**
1. Add `utoipa` for OpenAPI generation from Axum route handlers:
   ```toml
   utoipa = { version = "4", features = ["axum_extras"] }
   utoipa-swagger-ui = { version = "7", features = ["axum"] }
   ```
2. Annotate all route handlers and request/response types with `#[utoipa::path]`.
3. Expose `/docs` endpoint serving Swagger UI in dev mode.
4. Document all environment variables in `config.example.env` with inline comments.

---

### 4.3 CI/CD Pipeline

**Problem:** No automated pipeline is visible. Builds are done manually via shell scripts.

**Action Plan:**
1. Add `.github/workflows/ci.yml` (or equivalent for your CI system):
   ```yaml
   jobs:
     check:
       runs-on: ubuntu-latest
       steps:
         - cargo fmt --check
         - cargo clippy -- -D warnings
         - cargo test
         - cargo build --release
     package:
       needs: check
       runs-on: ubuntu-latest
       steps:
         - ./_package/build-deb.sh
   ```
2. Add cache for `~/.cargo/registry` and `target/` to speed up builds.
3. Add a Windows build job using `windows-latest` runner.
4. Automate `.deb` and `.rpm` package builds on tagged releases.
5. Publish release artifacts to GitHub Releases.

---

### 4.4 Remove or Migrate Commented-Out Code

**Problem:** Large blocks of commented-out code in `beam/mod.rs` (lines 39-250), `prism/mod.rs`, and `main.rs` make the code harder to read and suggest incomplete refactoring.

**Action Plan:**
1. Review each commented block — if it represents an abandoned approach, delete it.
2. If it represents planned-but-not-yet-implemented functionality, move it to a GitHub Issue with the code in a code block.
3. If it represents a live feature toggle, convert it to a runtime configuration flag.

---

### 4.5 Dependency Audit and Updates

**Problem:** Several dependencies may have known vulnerabilities or better alternatives available.

**Action Plan:**
1. Run `cargo audit` and resolve all known CVEs.
2. Run `cargo outdated` and plan updates for major version bumps.
3. Evaluate `rtmp-rs 0.5.0` and `streamhub 0.2.4` maintenance status; consider alternatives if abandoned.
4. Remove `job_scheduler` (see 2.4).
5. Pin dependency versions in `Cargo.toml` with SemVer compatible constraints, not open ranges.
6. Add `cargo deny` for license compliance and duplicate dependency detection.

---

## Priority Tier 5 — Architecture (Long-Term)

### 5.1 Offline / Degraded Mode

**Problem:** The device depends entirely on `api.thesportsremote.com` for registration, phone-home, and stream configuration. If the API is unreachable, behavior is undefined.

**Action Plan:**
1. Cache the last-known-good device configuration locally (SQLite via `rusqlite` or `sled` key-value store).
2. At startup, attempt to reach the API but fall back to cached config after a timeout.
3. Queue phone-home payloads locally and flush them when connectivity is restored.
4. Add a `/status` endpoint indicating whether the device is in online or offline mode.

---

### 5.2 HTTPS Support

**Problem:** All HTTP traffic (including API key headers and stream control commands) is over plain HTTP on port 1111. This is unacceptable for production deployments.

**Action Plan:**
1. Add TLS support using `axum-server` with `rustls`:
   ```toml
   axum-server = { version = "0.7", features = ["tls-rustls"] }
   ```
2. Support self-signed certificates for local deployments.
3. Add `--tls-cert` and `--tls-key` CLI flags.
4. Redirect plain HTTP to HTTPS automatically.
5. Consider integrating `instant-acme` for automatic Let's Encrypt certificates on public-facing deployments.

---

### 5.3 State Machine for Beam Lifecycle

**Problem:** Beam server state transitions (creating, running, restarting, stopped, error) are managed with ad-hoc boolean flags and action enums. This makes it hard to reason about valid transitions and debug stuck states.

**Action Plan:**
1. Define a formal `BeamState` enum:
   ```rust
   enum BeamState { Idle, Starting, Running, Stopping, Error(String) }
   ```
2. Implement a state machine with explicit transition validation.
3. Expose current state via the `/health` endpoint.
4. Log all state transitions with timestamps.

---

### 5.4 Pluggable Media Source Abstraction

**Problem:** `media_source/mod.rs` tightly couples V4L2 device detection, FFmpeg argument construction, ALSA configuration, and ad insertion. Adding new input types (SRT, NDI, IP cameras) requires modifying the same file.

**Action Plan:**
1. Define a `MediaSource` trait:
   ```rust
   trait MediaSource: Send + Sync {
       fn stream_url(&self) -> String;
       fn ffmpeg_args(&self) -> Vec<String>;
   }
   ```
2. Implement it for: `V4l2Source`, `FileSource`, `UploadedFileSource`, `RtmpIngestSource`.
3. Factory function selects the correct implementation based on config.
4. This enables unit testing each source in isolation.

---

## Summary Table

| # | Item | Priority | Effort | Impact |
|---|------|----------|--------|--------|
| 1.1 | Replace unwrap() calls | Critical | Medium | Eliminates production panics |
| 1.2 | Authenticate HTTP endpoints | Critical | Medium | Prevents unauthorized control |
| 1.3 | Remove hard-coded secrets | Critical | Low | Prevents credential leaks |
| 1.4 | Systemd non-root user | Critical | Low | Reduces blast radius of compromise |
| 1.5 | Input validation | Critical | Medium | Prevents injection attacks |
| 2.1 | Unit/integration tests | High | High | Enables safe refactoring |
| 2.2 | Structured logging + metrics | High | Medium | Enables production observability |
| 2.3 | Config validation at startup | High | Low | Fast-fail on misconfiguration |
| 2.4 | Replace job_scheduler | High | Low | Remove unmaintained dependency |
| 2.5 | Network timeouts | High | Low | Prevents thread starvation |
| 2.6 | Refactor large modules | High | High | Improves maintainability |
| 3.1 | WebSocket backpressure | Medium | Medium | Prevents OOM under load |
| 3.2 | Process/connection pooling | Medium | Medium | Bounds resource usage |
| 3.3 | Async file I/O | Medium | Low | Unblocks Tokio workers |
| 3.4 | Reduce lock contention | Medium | Medium | Improves throughput |
| 4.1 | clippy + rustfmt enforcement | Medium | Low | Catches bugs early |
| 4.2 | API documentation | Medium | Medium | Improves integratability |
| 4.3 | CI/CD pipeline | Medium | Medium | Automates quality gates |
| 4.4 | Remove commented code | Low | Low | Reduces cognitive load |
| 4.5 | Dependency audit | Medium | Low | Reduces attack surface |
| 5.1 | Offline/degraded mode | Low | High | Improves reliability |
| 5.2 | HTTPS support | Low | Medium | Encrypts API key traffic |
| 5.3 | Beam state machine | Low | Medium | Improves correctness |
| 5.4 | Pluggable media sources | Low | High | Enables extensibility |

---

## Recommended Sequencing

**Week 1-2 (Security sprint):** 1.3 → 1.4 → 1.2 → 1.5  
**Week 3-4 (Stability sprint):** 1.1 → 2.3 → 2.5 → 2.4  
**Week 5-8 (Quality sprint):** 2.1 → 2.2 → 4.1 → 4.3  
**Week 9-12 (Refactor sprint):** 2.6 → 3.3 → 3.4 → 4.4 → 4.5  
**Ongoing:** 3.1 → 3.2 → 5.x items as capacity allows  
