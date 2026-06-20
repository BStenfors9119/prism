#!/usr/bin/env bash
#
# wan-flood.sh — simulate a busy-bar patron load on the GUEST network so we can
# watch whether the streaming-stick source feed (and thus every TSR beam) holds
# up. Run this from one or more machines ON THE GUEST SSID — the whole point is
# to cross the same pfSense/WAN path the patrons would.
#
# It ramps parallel iperf3 streams against a server YOU control (a cheap cloud
# VPS is ideal so you can dial exact Mbps). Spectrum 1-gig here measures ~377
# down / 37 up, and the 37 up is the scarce resource — so we flood both ways.
#
# Pair it with the beam-load client running on the TSR VPN:
#   (vpn)   beam-load --ip <prism-ip> --port <socket_port> -c 15 --csv run.csv
#   (guest) ./wan-flood.sh <iperf3-server-host>
# then line up the timestamps: the guest Mbps at the first sustained beam stall
# is your headroom number.
#
# Requires: iperf3 on this box and an `iperf3 -s` running on the server host.

set -euo pipefail

SERVER="${1:?usage: wan-flood.sh <iperf3-server-host> [stage_secs]}"
STAGE_SECS="${2:-120}"          # hold each stage this long
PORT="${IPERF_PORT:-5201}"

# Ramp stages as parallel-stream counts. More streams ≈ more aggregate
# throughput and more realistic many-device contention. Tune to your link.
DOWN_STAGES=(4 8 16 32 48)      # downlink (-R): patrons streaming video
UP_STAGES=(2 4 8 16)            # uplink: uploads, video calls (scarce on 37↑)

echo "== WAN flood against ${SERVER}:${PORT} =="
echo "   stage length: ${STAGE_SECS}s"
echo "   run beam-load on the TSR VPN now; watch its stall column."
echo

stage() {
  local dir="$1" streams="$2" extra="$3"
  echo "--- ${dir}: ${streams} parallel streams for ${STAGE_SECS}s ---"
  # -P parallel streams, -t duration, -R reverse (server->client = downlink).
  iperf3 -c "$SERVER" -p "$PORT" -P "$streams" -t "$STAGE_SECS" $extra \
    | tail -n 4 || echo "   (iperf3 stage errored — link likely saturated/refused)"
  echo
}

for n in "${DOWN_STAGES[@]}"; do
  stage "DOWNLINK" "$n" "-R"
done

for n in "${UP_STAGES[@]}"; do
  stage "UPLINK" "$n" ""
done

echo "== flood complete =="
