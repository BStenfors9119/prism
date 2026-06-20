# Deploying TSR Prism to the Windows IoT machine

How to build, package, ship, and install the TSR Prism core onto a Windows IoT
host (the venue PRISM box). The app runs there as an `nssm`-managed Windows
service (`TSR-Prism-Core-Service`) exposing the Prism HTTP API on `:1111`.

The whole flow is two steps:

1. **On the Linux dev host** — cross-compile + assemble the zip and (optionally)
   `scp` it to the device: `_package/build-exe-zip.sh`.
2. **On the Windows device** — unzip and run `_scripts\install-prism.ps1` as
   Administrator.

---

## 1. Prerequisites (Linux build host)

The build is a Windows cross-compile from Linux — you do **not** build on the
device.

- **Rust + cargo-xwin** — `cargo install cargo-xwin`, plus the MSVC target:
  `rustup target add x86_64-pc-windows-msvc`.
- **`zip`** and **`sshpass`** (the package/ship script uses both).
- The bundled, prebuilt Windows ffmpeg under
  `core/_tooling/win_ffmpeg/ffmpeg-8.0.1-essentials_build/bin` (shipped as-is).
- `_deps/nssm.exe` — the service manager, copied into the zip.

The opus dependency is built statically; the script sets
`OPUS_NO_PKG_CONFIG=1 OPUS_STATIC=1` for the `cargo xwin` invocation.

---

## 2. Build + package + ship — `build-exe-zip.sh`

Run from the **prism repo root** (the dir that contains `core/`, `_package/`,
`_deps/`):

```bash
# build a DEBUG zip and ship it to the device
_package/build-exe-zip.sh y debug <PRISM_WIN_IOT_IP>

# package an existing build without rebuilding, ship it
_package/build-exe-zip.sh n debug <PRISM_WIN_IOT_IP>

# package locally only (no transfer) — omit the IP
_package/build-exe-zip.sh y debug
```

Arguments: `build-exe-zip.sh <BUILD> <BUILD_TYPE> <PRISM_WIN_IOT_IP>`

| Arg | Meaning |
| --- | --- |
| `BUILD` | `y` to cross-compile before packaging; anything else skips the build and just repackages whatever is already in `target/x86_64-pc-windows-msvc/<BUILD_TYPE>/`. |
| `BUILD_TYPE` | `debug` (default) or `release` — selects which `target/.../<type>/` dir to copy `core.exe` / `beam-manager.exe` from, and names the zip `tsr-prism-<type>.zip`. |
| `PRISM_WIN_IOT_IP` | Device IP. If set, the zip is `scp`'d to `C:/temp` on the device. If omitted, the transfer is skipped. |

What the script does:

1. (optional) `cargo xwin build --target x86_64-pc-windows-msvc [--release]`.
2. **Wipes and rebuilds `_package/exe/release/`** (see the gotcha below — this
   directory is disposable output, not a source of truth).
3. Copies into the release dir: `core.exe`, `beam-manager.exe`, `README.md`,
   `config.toml`, `_data/uploads/*`, **`core/_scripts/ps/*`** (the ps1 scripts),
   `ads/`, the bundled `ffmpeg/bin`, `.env`, and `_deps/*` (nssm.exe).
4. **Resets `config.toml`** so the box registers fresh — `installed=false` and
   `cert`/`client_name`/`location_name`/`name`/`sn`/`url` are blanked.
5. Zips it to `_package/exe/release/tsr-prism-<BUILD_TYPE>.zip`.
6. If `PRISM_WIN_IOT_IP` was given, `scp`s the zip to `C:/temp` on the device as
   the `TSR Prism` user (credentials are embedded in `build-exe-zip.sh`).

> **Release-build quirk:** the build branch only triggers when `BUILD=y` **and**
> `BUILD_TYPE=debug`; the `--release` branch in the script checks the wrong
> variable, so `y release` packages a stale/missing release binary rather than
> building one. To ship release reliably, build manually first
> (`OPUS_NO_PKG_CONFIG=1 OPUS_STATIC=1 cargo xwin build --target
> x86_64-pc-windows-msvc --release`) then run `build-exe-zip.sh n release <ip>`.

---

## 3. Install on the Windows IoT device — `install-prism.ps1`

The zip arrives in `C:\temp`. On the device (RDP or SSH in), unzip it and run the
installer **as Administrator** from the unzipped folder:

```powershell
# from an elevated PowerShell
Expand-Archive C:\temp\tsr-prism-debug.zip C:\temp\tsr-prism -Force
cd C:\temp\tsr-prism
powershell -ExecutionPolicy Bypass -File .\_scripts\install-prism.ps1
```

`install-prism.ps1` is idempotent and does the following:

- **Cleans existing services** — stops + `sc.exe delete`s any `TSR-Prism-*` and
  `TSR-Beam-*` services so a re-install is clean. (Per-beam RTMP services are
  recreated by core on its first phone-home.)
- **Lays files into `C:\Program Files\TSR Prism`** via `robocopy /E`, creating
  `logs\`, `_data\uploads\`, `_data\ads\`, `_data\hls\`.
- **Preserves an existing `config.toml`** in the install dir across upgrades
  (keeps device registration + cert); everything else is overwritten.
- **Registers + starts the service** with nssm:
  - service `TSR-Prism-Core-Service` → `core.exe`, `AppDirectory` =
    `C:\Program Files\TSR Prism`, `Start = SERVICE_AUTO_START`.
  - stdout/stderr → `C:\Program Files\TSR Prism\logs\core_stdout.log` /
    `core_stderr.log`, rotated at 10 MB.

The service runs as **LocalSystem** (admin), so core's `relaunch_elevated()`
self-elevation path is skipped and it runs directly.

---

## 4. Verify

On success the installer prints that the service is **RUNNING** and the API is on
`http://<host>:1111/api/`. Quick checks from the device or LAN:

```powershell
Get-Service TSR-Prism-Core-Service
Invoke-RestMethod http://localhost:1111/api/media/sources   # should return JSON
```

If it isn't running, read `C:\Program Files\TSR Prism\logs\core_stderr.log`.

A fresh install ships an unregistered `config.toml` (`installed=false`); the box
registers itself against the backend (`API_URL` in `.env`) on first run / first
phone-home.

---

## 5. Upgrades

Same flow — build a new zip, ship it, re-run `install-prism.ps1`. The installer
removes the old services and overwrites the binaries/scripts/ffmpeg but
**preserves the device's `config.toml`**, so registration and cert survive the
upgrade. No need to re-register.

---

## 6. Service management (nssm) on the device

`nssm.exe` lives at `C:\Program Files\TSR Prism\nssm.exe`.

```powershell
& "C:\Program Files\TSR Prism\nssm.exe" restart TSR-Prism-Core-Service
& "C:\Program Files\TSR Prism\nssm.exe" stop    TSR-Prism-Core-Service
& "C:\Program Files\TSR Prism\nssm.exe" status  TSR-Prism-Core-Service
```

The app can also bounce itself: `GET /api/prism/restart` (and
`/api/prism/reset`, `/api/prism/reset/hard`) call `reset_prism`, which spawns
`_scripts\restart-prism-service.ps1` **detached** so the HTTP response flushes
before nssm stops the process.

---

## Gotchas

- **Edit ps1 scripts in `core/_scripts/ps/`, never `_package/exe/release/_scripts/`.**
  The release dir is wiped (`rm -rf`) at the top of every `build-exe-zip.sh`
  run; `core/_scripts/ps/` is the source of truth and is what gets copied in.
- **ffmpeg drawtext + CRLF:** ffmpeg 8's `drawtext` renders *nothing* if the
  ticker/ad text file has `\r` (CRLF) line endings. Keep generated text files
  LF-only — relevant when touching the ad/ticker scripts.
- **`config.toml` is intentionally blanked in the zip** (`installed=false`,
  empty cert/name/url). That's correct — the installer keeps the *device's*
  config on upgrade; the zip's copy is only for first installs.
- **Credentials are embedded in `build-exe-zip.sh`** (the `TSR Prism` user +
  password used for the `scp`). Treat the script as sensitive; rotate the device
  password there if it changes.
- **`.env` ships with the zip** and configures `ENV`, `API_URL`, `HTTP_ONLY`,
  `RTMP_SERVICE_*`, `DATA_DIR`, `STREAMS_DIR`, logging, etc. Confirm it matches
  the target environment before packaging.
