#!/usr/bin/env bash
#
# lan-airtime-flood.sh — reproduce THE NIGHTMARE: 2.4 GHz WiFi airtime saturation.
#
# This is the failure that actually took venues down: receivers (Pi Zero 2 W,
# 2.4 GHz-only) dropped off PRISM one by one as patrons arrived, while channel-
# changes kept working. Root cause was 2.4 GHz airtime starvation, NOT WAN
# bandwidth — so `wan-flood.sh` cannot reproduce it. This one does, by burning
# 2.4 GHz airtime with LAN-to-LAN traffic that never touches the internet.
#
# ── How airtime works (why this script is shaped the way it is) ───────────────
# WiFi is a shared, half-duplex medium: only one device transmits at a time on a
# channel. The scarce resource is *airtime*, not "bandwidth." Slow clients (a
# single-stream Zero 2 W at a modest MCS) eat far more airtime per bit than fast
# ones. So we flood with UDP at a *target bitrate* (TCP backs off and hides the
# problem), and we can shrink packet size to inflate per-byte overhead — the
# pessimistic, realistic case for a crowded 2.4 GHz room.
#
# ── REQUIRED setup (read this — the script can't enforce it) ──────────────────
# * Run this from one or more "patron" machines ASSOCIATED TO 2.4 GHz. iperf3
#   cannot pick the radio — the OS WiFi association does. Connect the flood box
#   to a 2.4 GHz SSID (ideally the SAME channel the receivers use for the
#   worst-case baseline). On a 5 GHz association this script proves NOTHING.
# * The iperf3 server should sit on the venue LAN reachable over that AP so the
#   traffic crosses the 2.4 GHz air. A box wired to the AP is fine — the
#   AP→patron leg still burns 2.4 GHz airtime.
# * More real devices = more realistic contention (each association adds MAC
#   overhead). One laptop can't fully mimic 80 phones; run on 2–3 boxes.
#
# ── The test (two runs, and the delta is the whole point) ─────────────────────
#   1. BASELINE (no segregation): flood the SAME 2.4 GHz channel the receivers
#      use, with real Zero 2 W receivers pulling live beams and beam-load on the
#      VPN. Watch beam stalls/disconnects climb + channel-change latency. This
#      should reproduce the nightmare. Record the airtime load where receivers
#      start dropping.
#   2. SEGREGATED (the fix): patrons forced to 5/6 GHz-only, receivers alone on a
#      dedicated 2.4 GHz SSID/AP/channel, PRISM WIRED. Re-run. Receivers should
#      now survive the same (or worse) patron load. That delta = proof the
#      Ubiquiti band-segregation config works, and your field-confidence number.
#
# Requires: iperf3 here and an `iperf3 -s` running on the server host.

set -euo pipefail

SERVER="${1:?usage: lan-airtime-flood.sh <iperf3-server-host> [stage_secs]}"
STAGE_SECS="${2:-120}"            # hold each stage this long
PORT="${IPERF_PORT:-5201}"
PKTLEN="${PKTLEN:-300}"           # small UDP payload => more airtime per Mbps
PARALLEL="${PARALLEL:-4}"         # parallel flows ~ several patron devices

# Target bitrate stages (per run). 2.4 GHz real goodput is ~30–50 Mbps total, so
# these intentionally march up to and past the channel ceiling.
STAGES_MBPS=(10 20 30 40 50 60)

echo "== 2.4 GHz airtime flood vs ${SERVER}:${PORT} =="
echo "   !! confirm THIS box is associated to a 2.4 GHz SSID — else this is meaningless !!"
echo "   pkt=${PKTLEN}B  parallel=${PARALLEL}  stage=${STAGE_SECS}s"
echo "   run beam-load on the VPN + watch real Zero 2 W receivers now."
echo

stage() {
  local dir="$1" rate="$2" extra="$3"
  echo "--- ${dir}: target ${rate}M (${PARALLEL}x, ${PKTLEN}B udp) for ${STAGE_SECS}s ---"
  # -u UDP, -b target bitrate (per stream), -l payload size, -P parallel,
  # -R reverse (server->client downlink). UDP reports loss% + jitter = airtime
  # pressure signal.
  iperf3 -c "$SERVER" -p "$PORT" -u -b "${rate}M" -l "$PKTLEN" -P "$PARALLEL" \
         -t "$STAGE_SECS" $extra \
    | grep -E "Bitrate|Jitter|Lost|receiver|sender" | tail -n 6 \
    || echo "   (iperf3 stage errored — air likely saturated/refused)"
  echo
}

echo ">>> DOWNLINK ramp (AP -> patrons): the common case, patrons pulling video"
for r in "${STAGES_MBPS[@]}"; do
  stage "DOWNLINK" "$r" "-R"
done

echo ">>> UPLINK ramp (patrons -> AP): uploads / video calls also burn airtime"
for r in "${STAGES_MBPS[@]}"; do
  stage "UPLINK" "$r" ""
done

echo "== airtime flood complete =="
echo "   Cross-reference: at what target rate did beam-load stalls spike and"
echo "   receivers drop? That's your 2.4 GHz airtime headroom for this config."
