# MoCA over venue coax — site survey & pilot checklist

The strongest fix for the 2.4 GHz airtime nightmare (see `CLAUDE.md`): instead of
fighting a bar's RF, put the beam receivers on **wired Ethernet over the coax
that's already in the walls.** MoCA adapters turn existing coax into ~1–2.5 Gbps
Ethernet that **coexists with live cable TV** (MoCA rides 1125–1675 MHz, above the
<1 GHz cable/DOCSIS band).

To TSR software this is invisible: a MoCA-bridged Pi looks like an ordinary wired
LAN client. No drivers, no 2.4 GHz, no contention with a single patron — and the
low, stable jitter is ideal for the multi-receiver sync engine.

---

## Step zero — cable or satellite? (check this before anything)

This decides whether MoCA is even viable on the plant:

- **Cable (Spectrum/Comcast coax, QAM/IPTV boxes)** → those signals live below
  1 GHz; MoCA rides 1125–1675 MHz → **clean coexistence.** Proceed.
- **Satellite (DirecTV SWM / Dish Hopper)** → ⚠️ **do not run retail MoCA on the
  live satellite coax.** SWM stacks its satellite signals across ~950–1450 MHz,
  which **overlaps retail MoCA's 1125–1675 MHz** — they corrupt each other. People
  shoehorn MoCA above the SWM band with filters, but it's fragile and SWM-version-
  dependent (SWM-30 pushes higher), and reliability is the whole point of going
  wired — so it's not worth it for a fleet.
  - **Rescue path — look for SPARE coax.** Bars on DirecTV often still have
    **abandoned legacy cable-TV coax** to each TV from before they switched. If a
    dead/unused second coax run exists, run MoCA on **that** isolated plant — clean,
    no SWM conflict. Check behind a couple of TVs during the survey.
  - **No spare coax → go 5 GHz instead** (USB MT7612U dongle or dual-band Pi; see
    `CLAUDE.md`). For satellite venues that's the mainline plan: 5 GHz (~25 channels
    vs. 3 on 2.4) + patrons forced off 2.4 + UniFi channel planning still fully
    escapes the airtime nightmare. MoCA is the bonus, not the only answer.

  **Decision tree (satellite venue):** spare/abandoned coax? → MoCA on it.
  No spare coax? → 5 GHz dongles/dual-band Pi + patrons-off-2.4.

---

## How it plugs together

### 1) Whole building

```
  ┌──────────────── HEAD-END (wiring point where coax converges) ───────────────┐
  │                                                                              │
  │  cable in ─► [PoE MoCA filter] ─► [ SPLITTER ] ─┬─► TV-1 coax run            │
  │  (if live                          (≥1675 MHz)  ├─► TV-2 coax run            │
  │   TV used)                              │       ├─► ...                      │
  │                              [MoCA bridge adapter]  └─► TV-9 coax run        │
  │                                         │ Ethernet                           │
  │                                     [ UDR7 LAN ] ──2.5GbE── PRISM            │
  └──────────────────────────────────────────────────────────────────────────┘
                                │   (existing in-wall coax tree)   │
        ┌───────────────────────┘                                  └──────────┐
        ▼                                                                     ▼
   TV-1 drop                                                             TV-9 drop
  wall coax─►[MoCA]─Eth─►[USB-Eth]─►Pi Zero 2 W─HDMI─►TV   ...    (same at every TV)
```

The MoCA network is a **bus**: every MoCA adapter that shares the coax tree can see
every other one. One **bridge adapter** at the head-end joins that bus to the UDR7
LAN; one adapter at each TV feeds its Pi. MoCA 2.5 allows **16 nodes per network**,
so a single network covers 9–15 TVs + bridge. **Past ~15 TVs you split into
multiple MoCA networks — see "Scaling past 16 TVs" below** (the 20+ cable-box
venue is the ideal large client and needs two networks).

### 2) Head-end close-up — "do I add a splitter here?"

Yes — the head-end splitter is the hub of the MoCA bus. Use the **existing** one if
it's MoCA-rated, or swap it for one rated to ≥1675 MHz with a spare port. The
bridge adapter hangs off one port; the TV runs hang off the others.

```
   street / incoming cable feed (only if the bar still shows live cable)
        │
        ▼
   [ PoE MoCA filter ]   ← put this on the STREET side of the splitter.
        │                  Keeps MoCA inside the building (it reflects back,
        │                  strengthening the network) and off the provider's line.
        ▼
   ┌─────────────────────────── SPLITTER (≥1675 MHz) ───────────────────────────┐
   │  IN ●                                                                       │
   │ OUT ●──► [MoCA bridge adapter] ──Ethernet──► UDR7 LAN ──► PRISM             │
   │ OUT ●──► TV-1 coax run                                                      │
   │ OUT ●──► TV-2 coax run                                                      │
   │ OUT ●──► ...  TV-9                                                          │
   └────────────────────────────────────────────────────────────────────────────┘
```

**No live cable at all (PRISM fully replaced the cable boxes)?** Then there's no
street feed — the splitter is purely the MoCA hub: bridge adapter on one port, TV
runs on the rest. Cap the unused IN port with a **MoCA filter/terminator** so the
bus reflects cleanly.

### 3) Single TV drop — two cases

**Case A — TV is PRISM-only (its coax is now free):** straight through, no splitter.

```
   wall coax ─► [MoCA adapter] ─Eth─► [USB-Eth dongle] ─► Pi Zero 2 W ─HDMI─► TV
```

**Case B — TV still shows live cable too:** the MoCA adapter has one coax port and
the cable box needs the same wall drop, so split at the TV.

```
   wall coax ─► [2-way splitter] ─┬─► [MoCA adapter] ─Eth─► [USB-Eth] ─► Pi
                                  └─► [cable box / TV tuner]   (live cable, <1 GHz)
```

### 4) The amplifier gotcha (the #1 dealbreaker)

A plain (non-MoCA) distribution amp **blocks MoCA** between its two sides:

```
  BAD:  [bridge MoCA] ─ [SPLITTER] ─ [✗ PLAIN AMP ✗] ─ [TV MoCA]   ← will NOT link

  FIX (any one):
   • Replace it with a MoCA-bypass amp (passes 1125–1675 MHz), OR
   • Keep ALL MoCA nodes on ONE side of the amp (e.g., amp only feeds the
     bar's own cable boxes; the MoCA tree taps in BEFORE the amp), OR
   • Feed the head-end bridge into the amp's INPUT-side splitter so every MoCA
     node sits upstream of the amp.
```

### 5) Scaling past 16 TVs (the ideal 20+ cable-box venue)

MoCA = **16 nodes per network** (adapters + bridge). 20 TVs = 21+ nodes → over the
limit. Split into **two MoCA networks**, each ≤16, each with its own bridge to the
UDR7. Bandwidth is never the issue (20 beams ≈ 100 Mbps vs. ~2.5 Gbps/network) —
**node count is the only ceiling.**

```
  HEAD-END
   cable in ─►[PoE filter]─►┌─[Splitter A]─┬─► TVs 1–10   (Network A)
                            │              └─► [MoCA bridge A] ─► UDR7 switch :port1
                            │
                            └─[Splitter B]─┬─► TVs 11–20  (Network B)
                                           └─► [MoCA bridge B] ─► UDR7 switch :port2
```

- **Physical split is the foolproof method:** two head-end splitter trees with no
  RF path between them = two isolated MoCA networks automatically. Group the drops
  into two banks of ~10 (headroom to grow), one bridge each, two switch ports on
  the UDR7 (same receiver VLAN — the switch joins them at L2).
- Alternative: one coax tree with the two networks on different MoCA channels/bands
  (if the adapters allow setting it) — finickier; prefer the physical split.

**Cable-signal loss at 20 drops:** each per-TV 2-way splitter adds ~3.5 dB to the
cable leg. Usually fine, but across 20 boxes on an already-amplified plant, verify
the cable boxes still get good signal after splitting — budget for it at the
head-end amp.

---

## Site survey checklist (go / no-go)

### Before the visit
- [ ] Confirm the TVs have coax drops (almost always true if they were cable-fed).
- [ ] Ask the venue: **is live cable TV still used, or are those TVs fully on TSR?**
      (Decides per-TV splitters and where the PoE filter goes.)

### On site
- [ ] **Box type: cable or satellite?** (Step Zero). If **DirecTV/Dish**, do NOT
      use the live coax — instead **check behind 2–3 TVs for a spare/abandoned
      coax run** (legacy pre-satellite cable). Spare coax → MoCA on it; none → 5 GHz.
- [ ] Find the **head-end** — the closet/panel/board where the coax runs converge.
- [ ] **Identify any AMPLIFIER in the path.** Record make/model. Is it MoCA-rated /
      does it have a MoCA bypass? → **This is the primary go/no-go.**
- [ ] Map the **splitter tree**: do all target TV runs trace back to a common
      splitter? How deep is the cascade (splitter → splitter → …)?
- [ ] Read the **frequency rating printed on each splitter**. Anything rated to
      ~1000 MHz attenuates MoCA — plan to swap for **≥1675 MHz MoCA-rated**.
- [ ] Inspect **connectors & cable**: corrosion, loose F-connectors, obvious bad
      splices or barrel joints. Re-seat / replace as needed.
- [ ] Count the **TV drops** you intend to convert. ≤16 nodes (incl. bridge) = one
      MoCA network; **>~15 → plan two networks/banks** (see Scaling). Confirm the
      box type (cable vs satellite) per Step Zero.
- [ ] Confirm the **bridge** location can reach both the coax tree and the UDR7
      (measure the Ethernet run).
- [ ] Confirm a **power outlet** at the head-end and at each TV for the adapters.

---

## Bill of materials

| Part | Spec / pick | ~Cost | Notes |
| --- | --- | --- | --- |
| MoCA adapter | MoCA 2.5 (goCoax WF-803M) or MoCA 2.0 (Motorola MM1000) | $50–70 ea | One per TV **+ one bridge per MoCA network** (20-TV venue = 2 networks → 2 bridges; see Scaling). MoCA 2.0's 1 Gbps is already huge overkill. |
| USB-Ethernet (Pi) | **AX88772** or **RTL8153** chipset, micro-USB-OTG | $10–15 ea | Mainline `asix`/`r8152` drivers. Zero 2 W is USB 2.0 → ~300 Mbps real, still 6× what's needed. |
| PoE MoCA filter | At building coax entry (street side of head-end splitter) | ~$8 | Keeps MoCA in, reflects/strengthens, protects cable service. |
| Splitter(s) | MoCA-rated, pass to ≥1675 MHz | ~$10 ea | Only where existing splitters attenuate the MoCA band. |

~**$700–1,000 one-time for ~9 TVs.** One-time wiring spend vs. losing a venue
during a big game.

---

## Pilot procedure — de-risk for ~$130 before buying the fleet

Buy **2 MoCA adapters + 1 USB-Eth dongle + 1 PoE filter** and run the decisive test.

1. **Head-end:** (street feed →) PoE filter → splitter → bridge adapter → UDR7 LAN.
2. **Pick a FAR / worst-case TV** — past any splitter cascade (and, if you must, on
   the far side of an amp to learn the truth). coax → MoCA adapter → USB-Eth → Pi.
3. **Verify the MoCA link**: check the adapter's link LED / web UI — both nodes
   present, note the **PHY rate** (expect hundreds of Mbps to 2+ Gbps).
4. **Pi gets DHCP** on the UDR7 LAN (same VLAN as your wired receivers).
5. **Pull a live beam / run `beam-load` on that Pi's network** — watch for
   **0 stalls**, no reconnects, flat throughput.
6. If that TV also shows cable, add the **2-way splitter** and confirm the **cable
   picture is unaffected** (proves MoCA/cable coexistence + filter placement).
7. **Repeat at a second distant TV.** Two distant drops linking clean ⇒ greenlight
   the building.

### Acceptance criteria
- MoCA holds a **stable link** (any modern PHY rate is far more than 45 Mbps needs).
- `beam-load`: **0 stalls, 0 reconnects, flat jitter** over a sustained run — and
  critically, it stays that way **with patrons present**, because MoCA is immune to
  the 2.4 GHz crowd. That stability *is* the win.
- Live cable TV (if used) unchanged.

---

## Troubleshooting

| Symptom | Likely cause | Fix |
| --- | --- | --- |
| MoCA nodes won't link | Amp in the path / nodes on different splitter trees / filter on wrong side / dead coax leg | Bypass/relocate the amp; get both nodes on a common splitter; move PoE filter to street side; check the run with a meter |
| Linked but low PHY rate | Too many or cheap (<1 GHz) splitters, long/old runs, corroded connectors | Swap to MoCA-rated splitters, reduce cascade depth, re-seat/replace F-connectors |
| Cable TV degraded after install | Missing PoE filter or non-rated splitter leaking/attenuating | Add PoE filter at entry; replace splitter with ≥1675 MHz rated |
| Pi gets no IP | USB-Eth driver, or adapter Ethernet on wrong VLAN port | Use AX88772/RTL8153 dongle; confirm the adapter's switch port is on the receiver VLAN |

---

## Hybrid is fine — it's not all-or-nothing

MoCA the TVs with clean coax paths; fall back to a **5 GHz USB dongle** (see
`CLAUDE.md`) on the handful stranded behind a bad amp or with no live drop. **Every
TV moved to coax is one fewer mouth on the 2.4 GHz air**, which also helps any
receivers that stay on WiFi.
