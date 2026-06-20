#!/usr/bin/env bash
#
# verify-dongle.sh — is this USB WiFi dongle a good 5 GHz beam-receiver radio?
#
# Run ON THE PI after plugging the dongle in (via the micro-USB OTG/data port).
# READ-ONLY: it identifies the chipset, the bound driver, and whether the radio
# actually supports 5 GHz. It makes NO config changes and won't touch your
# network — safe to run on a live receiver or a bench Pi.
#
# What "good" looks like for TSR: a mainline-driver chipset (Panda PAU09 = RT5572
# / rt2800usb, or MediaTek MT7612U / mt76) on an interface that lists 5 GHz
# channels. Realtek dongles usually mean out-of-tree DKMS — flagged as a warning.
#
# Needs: usbutils (lsusb) and iw  →  sudo apt install -y usbutils iw

set -uo pipefail

bold() { printf '\033[1m%s\033[0m\n' "$*"; }
pass() { printf '  \033[32m✓ %s\033[0m\n' "$*"; }
warn() { printf '  \033[33m! %s\033[0m\n' "$*"; }
fail() { printf '  \033[31m✗ %s\033[0m\n' "$*"; }

bold "== TSR dongle check =="

command -v lsusb >/dev/null || { fail "lsusb missing — sudo apt install usbutils"; exit 2; }
command -v iw    >/dev/null || { fail "iw missing — sudo apt install iw"; exit 2; }

# ── 1. Chipset by USB VID:PID ────────────────────────────────────────────────
bold "USB devices:"
lsusb | sed 's/^/  /'

usb="$(lsusb)"
chipset=""; driver_expect=""; verdict=""
if   grep -qi '148f:5572' <<<"$usb"; then
  chipset="Ralink/MediaTek RT5572 (Panda PAU09)"; driver_expect="rt2800usb"; verdict="good"
elif grep -qi '0e8d:7612' <<<"$usb"; then
  chipset="MediaTek MT7612U"; driver_expect="mt76|mt76x2u"; verdict="good"
elif grep -qi '0e8d:' <<<"$usb"; then
  chipset="MediaTek (generic — e.g. MT7921/6E)"; driver_expect="mt76 (verify)"; verdict="mtk"
elif grep -qiE '0bda:(8811|8812|8821|c811|b812)' <<<"$usb"; then
  chipset="Realtek (RTL88xx)"; driver_expect="rtw88|8812au(dkms)"; verdict="realtek"
elif grep -qiE '2357:' <<<"$usb"; then
  chipset="TP-Link (likely Realtek RTL8812AU/BU — e.g. Archer T3U/T4U AC1300)"
  driver_expect="88x2bu / 8812au (DKMS)"; verdict="realtek"
elif grep -qi '0bda:' <<<"$usb"; then
  chipset="Realtek (generic)"; driver_expect="rtw88/dkms"; verdict="realtek"
fi

bold "Chipset:"
if [ "$verdict" = good ]; then
  pass "$chipset — mainline driver ($driver_expect). Ideal for a headless fleet."
elif [ "$verdict" = mtk ]; then
  warn "$chipset — usually mainline mt76, but confirm THIS model's chip and that"
  warn "the driver survives 'sudo apt full-upgrade' + reboot before fleet use."
elif [ "$verdict" = realtek ]; then
  warn "$chipset — likely needs out-of-tree DKMS (kernel-update maintenance risk)."
  warn "Prefer a Panda PAU09 (148f:5572) or MediaTek MT7612U (0e8d:7612)."
else
  warn "No known TSR-recommended WiFi chipset matched in lsusb."
  warn "If you just plugged it in, check the cable/OTG adapter and re-run."
fi

# ── 2. Per-interface: driver + 5 GHz capability ──────────────────────────────
bold "Wireless interfaces:"
found5=0; any_iface=0
for net in /sys/class/net/wlan*; do
  [ -e "$net" ] || continue
  any_iface=1
  ifc="$(basename "$net")"
  drv="$(basename "$(readlink -f "$net/device/driver" 2>/dev/null)" 2>/dev/null || echo '?')"
  phy="$(cat "$net/phy80211/name" 2>/dev/null || echo '?')"
  printf '  %s  (driver: %s, %s)\n' "$ifc" "$drv" "$phy"

  # Does this phy advertise any 5 GHz channel? (5xxx MHz lines)
  chan="$(iw phy "$phy" channels 2>/dev/null || iw phy "$phy" info 2>/dev/null)"
  if grep -qE '5[0-9]{3} MHz' <<<"$chan"; then
    # DFS channels (52–144) are the secret weapon: public/cheap gear avoids them.
    if grep -qiE '5[0-9]{3} MHz.*(radar|DFS)' <<<"$chan"; then
      pass "$ifc supports 5 GHz — including DFS channels (park TSR here for near-private air)"
    else
      pass "$ifc supports 5 GHz"
    fi
    found5=1
  else
    warn "$ifc is 2.4 GHz-only (this is the Pi's onboard radio if drv=brcmfmac)"
  fi
done
[ "$any_iface" = 1 ] || fail "No wlan interface found — dongle not enumerated (cable/OTG/power?)"

# ── 3. Verdict ───────────────────────────────────────────────────────────────
bold "Verdict:"
if [ "$found5" = 1 ] && [ "$verdict" = good ]; then
  pass "PASS — mainline 5 GHz dongle detected. Next: associate it to the TSR 5 GHz"
  pass "       SSID (ideally a DFS channel) and disable the onboard 2.4 radio:"
  echo  "         /boot/firmware/config.txt →  dtoverlay=disable-wifi"
  echo  "       Then run beam-load and confirm 0 stalls."
elif [ "$found5" = 1 ]; then
  warn "USABLE but not ideal — a 5 GHz radio is present, but verify the driver"
  warn "survives 'sudo apt full-upgrade' + reboot before trusting it on a fleet."
else
  fail "NOT a 5 GHz dongle (or not enumerated). Get a Panda PAU09 / MT7612U."
fi
