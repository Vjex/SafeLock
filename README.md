# Safe Lock

**Locks your Mac the moment you leave your seat — or the moment someone else opens your Slack.**

Safe Lock is a small native macOS menu bar app. It uses the built-in camera to notice when
nobody is sitting in front of the Mac and locks the screen within a few seconds. When you sit
back down, you unlock as usual and it starts watching again.

- Runs entirely on-device. No accounts, no frames saved — ever. The only network request is the
  update check: a small `update.json` from GitHub when the app opens.
- Designed for battery: the camera is off while you type, the process is **completely idle
  (0 % CPU) while the Mac is locked**, and it adapts to AC / battery / Low Power Mode.
- Does nothing risky to the Mac: no kernel extensions, no root, no system modifications.
  Uninstall = drag the app to the Trash.

---

## How it works, in one picture

```
You type or move the mouse ──────────────► "Typing"   camera OFF, you are obviously here
        │ 3 s without input
        ▼
Camera on, Apple Vision checks each frame ► "Watching" face → body → body-pose, cheapest first
        │ nobody seen for 2.5 s
        ▼
Overlay: "Locking in 2 s" ───────────────► "Locking in 2s"  any key / mouse / reappearing cancels
        │
        ▼
Screen locks ────────────────────────────► "Idle"      camera off, timers off, 0 % CPU
        │ you unlock
        ▼
15 s grace period ───────────────────────► "Ready in 15s" then back to Watching / Active
```

Time from standing up to locked screen: **about 4 s on AC, about 5–6 s on battery**
(on battery the camera has to switch on first), up to ~15 s in Low Power Mode.

---

## Requirements

- macOS 14 Sonoma or newer, a Mac with a camera (built-in, USB webcam, or iPhone Continuity Camera)
- To build from source: Xcode 16 / Swift 6 command line tools
- System Settings → Lock Screen → *Require password after screen saver begins or display is
  turned off* should be **Immediately** (Safe Lock checks this at launch and warns if not)

## Install

```sh
git clone https://github.com/Vjex/SafeLock.git && cd SafeLock
./scripts/make-cert.sh     # once: creates a local "SeatLock Dev" signing certificate
make install               # builds, signs, copies to /Applications and launches
```

On first launch macOS asks for **camera permission** — allow it. Then the calibration window
opens (see below).

Other targets: `make run` (build + launch from `build/`), `make test` (unit tests), `make clean`.

**Why the certificate?** macOS ties camera permission to the app's code signature. An unsigned
build gets a new identity every time it's rebuilt, which re-prompts for camera access. The local
self-signed certificate keeps the identity stable. The first `codesign` may show a Keychain
prompt — choose "Always Allow". If you have an Apple Development certificate, set
`SIGN_IDENTITY` in the Makefile to it instead.

### Updates (automatic check on every launch)

Safe Lock reads `https://github.com/Vjex/SafeLock/releases/latest/download/update.json` each time
it opens (and on reopen, at most every 10 min). Versions below `minimumVersion` get a **required**
update (Update Now or Quit); otherwise a newer `latestVersion` is **optional** (Update Now / Later /
Skip This Version). Update Now downloads the DMG, checks it is signed with the same certificate as
the running app, replaces the app and restarts it. Menu bar → *Check for Updates…* checks on demand.

**Download link that always gives the newest version:**
https://github.com/Vjex/SafeLock/releases/latest/download/SafeLock.dmg

Publishing a new version (public download page: https://github.com/Vjex/SafeLock/releases):

```sh
echo 0.5.1 > VERSION                       # bump, commit, push
./scripts/publish-release.sh "• What changed"                    # optional update
MINIMUM_VERSION=0.5.1 ./scripts/publish-release.sh "• Fix…"      # required for everyone below 0.5.1
```

Details: `docs/updates.md`.

### Sharing with other Macs

```sh
make dmg                   # universal (Apple Silicon + Intel) build → build/SafeLock-<version>.dmg
make dmg VERSION=0.2.0
```

Send the `.dmg`. It holds the app, an Applications shortcut, and a *Read Me First.txt* explaining
the one-time Gatekeeper step. The app is not notarized, so recipients must approve it once.
Details in `docs/distribution.md`.

---

## Using it

### The menu bar item

Safe Lock lives just left of the clock / Control Center. It shows an icon **and a live label**
so you always know what the background process is doing:

| Label | Icon | What's happening |
|---|---|---|
| `Typing` | eye | Still monitoring, camera **off**. You used the keyboard or mouse in the last 2 s — that's proof you're here, so no camera needed. Cheapest state. |
| `Watching` | eye (filled) | Camera **on**. No input for 2 s (reading, watching a video), so it's looking for your face. |
| `Locking in 2s` | open lock | Face not seen for 2 s. An overlay shows the countdown. Any key, mouse move, or your face reappearing cancels it. |
| `Locking…` | lock | Lock command issued. |
| `Ready in 12s` | hourglass | Grace period right after you unlocked. Nothing is checked yet. |
| `Paused` / `Paused 14m` | pause | You paused it (indefinitely / with time remaining). Camera off. |
| `Too dark` | ⚠️ | Not enough light to see you. **Will not lock.** Input still counts. |
| `Camera covered` | ⚠️ | Frames are black. Will not lock. |
| `No camera` / `No camera access` / `Camera error` / `Camera stalled` | ⚠️ | Camera unavailable or permission denied. Will not lock. |
| `Too hot` | ⚠️ | Mac under thermal pressure; camera paused to cool down. Will not lock. |
| `Idle` | eye | Screen is locked (you normally never see this). |

On AC power you'll mostly see `Watching`; on battery you'll see `Typing` while working and
`Watching` only during pauses. That difference is where the battery saving comes from.

### Clicks

- **Left-click** the icon: pause / resume
- **Right-click**: the menu
- **⌥ (Option)-click**: quit

### The menu

| Item | What it does |
|---|---|
| Pause / Resume | Toggle. Same as left-click. Outside active hours it reads *Start Now* and runs until the next start/end time. |
| Pause for ▸ 15 min / 1 h / Until next unlock | Timed pause. The label shows time remaining. |
| Lock Now | Locks immediately. |
| Mode ▸ | Quick switch between the 7 modes (see *Modes* below). |
| Set Up Camera & Face… | Guided setup: register your face (Slack Guard) and save your seat position (camera modes). |
| Pause While Frontmost ▸ | Adds the app that was in front when you opened the menu (e.g. Keynote). Safe Lock pauses whenever that app is frontmost. |
| Recent Events ▸ | The last 20 things it did, with timestamps. First place to look if something surprised you. |
| Settings… (⌘,) | Slack Guard, Modes, Schedule, Camera, General. |
| Quit Safe Lock | |

### Settings window

| Tab | What's there |
|---|---|
| Slack Guard | On/off state, *Keep checking while Slack is open* (off by default), face registration status, *Register / Update My Face…*, *Test Now*, *Forget My Face*, strictness. |
| Modes | Grouped: 🛡️ Protect Slack only / 🚶 Auto Lock (lock by itself when you leave). The 7 modes with power use and lock speed, *Keyboard Only locks after* (1–15 min), *Absence window* for camera modes. |
| Schedule | *Always (24×7)* or *Only during these hours* (default **10:00 AM – 7:00 PM**, overnight ranges allowed). Outside the hours Safe Lock sleeps: camera off, no auto-lock. |
| Camera | Which camera, *Body without face counts as present*, *Set Up Camera & Face…*. |
| General | Launch at login (**on by default**: turned on once at first launch from Applications; stays off if you turn it off), status text in the menu bar, welcome banner at launch, *Show Welcome Banner Now*. |

### Slack Guard (default mode)

Does **not** lock when you leave. Instead, whenever the Slack desktop app comes to the front — or
someone starts typing in Slack after 30 s with no input — the camera turns on for a moment and
compares the face with yours. A different face (two frames in a row), or no face within ~4 s,
locks the Mac instantly. Too dark / camera covered never locks.

> ⚠️ **Gap:** if you leave with Slack already in front and someone just reads it, Slack Guard does
> **not** lock. Turn on Settings → Slack Guard → *Keep checking while Slack is open* (camera stays
> on while Slack is in front; locks on another face or nobody for 8 s), or use an Auto Lock mode.
 Register your face once in the
setup window (Step 1) or Settings → Slack Guard, then use *Test Now*. Details:
`docs/slack-guard.md`.

### Calibrate (do this once)

Lid angle, how far you sit, and whether you slouch all change how big your face and body
appear. Calibration records that so Safe Lock knows what "you, present" looks like.

1. Right-click → **Set Up Camera & Face…** (opens automatically on first launch)
2. **Step 1 — Register your face** (Slack Guard): look at the screen, click **Start**, slowly turn
   your head a little left and right until the bar fills.
3. **Step 2 — Seat positions** (Auto Lock modes only): save **2–3 seated positions** for better
   readings — sit normally → **Save Seated Position**, lean back a little → save again, lean
   forward → save again (wait for the green box each time; the window tells you the next pose).
   Optional: stand next to the desk → **Save Standing (optional)**. Positions are kept and added
   to on later visits; **Clear All** starts over.
4. Click **Done**.

If the status says "Nothing detected", tilt the lid until your head and shoulders are in view.
Re-run calibration if you move the Mac to a different desk or change the lid angle a lot.

### Turn Reactions off for Safe Lock (do this once — saves real battery)

macOS Sonoma runs its "Reactions" hand-gesture detector inside **every** app that uses the
camera, at the camera's full frame rate. Safe Lock can't opt out by code, but you can:

1. While Safe Lock is `Watching`, click the **green camera icon** in the menu bar.
2. Under Safe Lock → Video Effects, turn **Reactions** off.

macOS remembers this per app. Without it, the hand-gesture detector is most of Safe Lock's CPU
use while watching.

### After an auto-lock

The next time you unlock, a notification tells you when and why it locked
("nobody detected for 2.5 s"). If you were actually at the desk, open Recent Events — every
countdown records the last eight frame decisions, e.g.
`P/face f0.20 b- L155` = present via face, face is 20 % of frame height, no body box,
brightness 155. Send that line if you want help tuning.

---

## Power and resource use

Measured on a MacBook Pro M1 Pro, macOS 14.6, built-in FaceTime HD camera, 640×480.
CPU is percent of one core (Activity Monitor / `top` style).

| State | CPU | Camera | What's running |
|---|---|---|---|
| **Locked / asleep / paused** | **0.0 %** | off | Nothing. No timers, no camera. Verified. |
| `Typing` | ~0 % | off | One cheap "seconds since last input" check per second. |
| `Watching`, camera on | ~12–17 % | on | See breakdown below. |
| `Locking in…` (≤ 4 s) | ~15 % | on | Same as watching plus a tiny overlay. |
| Memory | ~150 MB | | Mostly Apple's Vision models, loaded once. Flat over time. |

Breakdown of the `Watching` cost, measured by switching parts off:

| Component | CPU |
|---|---|
| Just having the camera session open: frame delivery at the camera's 15 fps hardware minimum **plus macOS's own Reactions / gesture pipeline injected into the process** | 12–14 % |
| Safe Lock's actual detection (Vision, 3 fps, dropping to 1 fps once you're steadily present) | +0–4 % |

So most of the watching cost is the system's, not Safe Lock's; turning Reactions off (above)
is the biggest saving. The rest is addressed by not having the camera on when it isn't needed,
which is what the profiles do.

### Modes

| Mode | Camera | Locks after you leave | Power |
|---|---|---|---|
| **Slack Guard** (default) | off; on for ~2–4 s when Slack comes to the front | does not lock on leaving; locks instantly if someone else opens Slack | almost none |
| **Auto Lock (smart)** | picks Performance / Balanced / Saver / Ultra Saver from power state | depends | adapts |
| **Performance** | always on while unlocked | ≈ 4 s | high |
| **Balanced** | on after 2 s without input | ≈ 5–6 s | medium |
| **Saver** | on after 10 s without input, 1 fps | ≈ 15 s | low |
| **Ultra Saver** | on after 30 s without input, 1 fps | ≈ 40 s | very low |
| **Keyboard Only** | never | after 1–15 min without keyboard/mouse input (default 2 min) | almost none |

Auto: Performance on AC, Balanced on battery, Saver in Low Power Mode / under 20 % / running hot,
Ultra Saver under 10 %. Switching is instant, no restart. Details: `docs/modes-and-schedule.md`.

### What it never does

- Store, upload, or display camera frames (the calibration preview is the only time you see
  the camera, and it's live only).
- Run while the screen is locked, the Mac is asleep, the screensaver is on, or another user is
  logged in via Fast User Switching.
- Lock while it can't see properly (dark, covered, no camera) — it fails safe to "no auto-lock".
- Install anything outside `/Applications/Safe Lock.app` and a Login Item you control.

---

## Edge cases it handles

Short version — the full list with the reasoning is in `docs/edge-cases.md`.

- Turning your head sideways → face detection still works at profile. Looking down at a phone
  or covering your face for longer than the window starts a countdown (cancel by touching the
  keyboard/mouse), unless you enable *Body Without Face Counts as Present*.
- Bending under the desk for a few seconds → the countdown appears; moving the mouse or
  reappearing cancels it.
- Colleague walking behind your empty chair → ignored (too small / outside the calibrated area).
- Standing up next to the desk → locks (only a face counts by default).
- Someone sits in your chair → counts as present (v1 limitation; face identity is a v2 idea).
- Zoom / Meet using the camera at the same time → works; the built-in camera supports multiple apps.
- iPhone appears as Continuity Camera → ignored unless you pick it under Camera ▸.
- Lid closed with external monitor and no webcam → shows `No camera`, never locks.
- Mouse-jiggler apps → count as presence (documented, not fought).
- Crash → nothing happens except no auto-lock; macOS's own idle lock still applies.

---

## Troubleshooting

| Symptom | Do this |
|---|---|
| Locked while I was sitting there | Recent Events ▸ shows the frame decisions. Usually: run Calibrate, or raise Absence Window to 4 s. |
| Doesn't lock when I leave | Check the label: `⚠️` states never lock. `Active` means it still sees input (a jiggler? a Bluetooth mouse being bumped?). |
| Camera permission prompt every rebuild | You skipped `./scripts/make-cert.sh`. Run it, then `make install`. |
| Fallback lock only sleeps the display | Set Lock Screen → *Require password…* to Immediately. |
| Shows `Too dark` in a normal room | Backlight from a window behind you. Calibrate, or turn on a lamp in front. |
| Want to see the log from a terminal | `/usr/bin/log show --last 10m --predicate 'subsystem == "in.vjex.seatlock"'` (plain `log` is a zsh builtin). |

---

## Project layout

```
Sources/SeatLock/
  Presence/   state machine (pure, unit-tested), profiles, coordinator
  Camera/     capture session, format/fps control, Vision detector
  System/     lock chain, power monitor, system notifications, login item, notifier
  UI/         menu bar item, countdown overlay, calibration window
Tests/        PresenceStateMachineTests (16 tests, synthetic timelines)
docs/         plan.md · edge-cases.md · power-budget.md · testing.md
scripts/      make-cert.sh
```

## Privacy

No frame is stored or transmitted. For Slack Guard, a face *fingerprint* (Apple Vision feature-print
numbers, not an image) is kept in `~/Library/Application Support/SeatLock/owner-face-prints.data`;
Settings → Slack Guard → *Forget My Face* deletes it. The only network access is the update check
(`update.json` from github.com/Vjex/SafeLock releases, plus the DMG if you choose to update); nothing
about you or the camera is sent. The camera LED shows whenever
the camera is active. Pause from the menu bar turns the camera off immediately.
