# SeatLock — Plan (v2, power-optimised)

Lock the Mac automatically when the person leaves the seat. Native macOS menu bar
app. Runs entirely on-device. No network. No frames are ever stored.

Target machine: MacBook Pro M1 Pro, macOS 14.6.1, FaceTime HD camera, Xcode / Swift 6.
`sysadminctl -screenLock status` → `immediate` (verified 2026-12-04).

## 1. Goals, in priority order

1. Never harm the Mac: no kernel extensions, no root, no SIP/TCC tricks, no launchd daemons.
   Uninstall = delete the `.app` and remove the login item.
2. Near-zero energy when it is not needed: **locked, asleep, screensaver, paused, user switched
   out → the process is fully idle** (camera torn down, no timers, no wakeups).
3. Low energy while watching: tiered sensing, camera gated by keyboard/mouse activity, low fps,
   cheapest detector first.
4. Lock fast when the seat is empty (4–7 s depending on profile).
5. Never lock while the person is still there (false lock is worse than a slow lock).

## 2. Stack

| Part | Choice | Why |
|---|---|---|
| Language / UI | Swift 6, AppKit `NSStatusItem` | Native, light. Left-click = toggle, right-click = menu (SwiftUI `MenuBarExtra` cannot do this). |
| Project | SwiftPM package + `Makefile` that assembles and signs `SeatLock.app` | No `.xcodeproj` noise; `swift build`, `swift test` work from the terminal. |
| Camera | AVFoundation, `.medium` preset (480×360), `activeVideoMinFrameDuration` sets fps | Fps is the main energy knob, not resolution. |
| Detection | Apple Vision: `VNDetectFaceRectanglesRequest` → `VNDetectHumanRectanglesRequest` → `VNDetectHumanBodyPoseRequest` (cascade) | Built in, runs on the Neural Engine, nothing to bundle. |
| Presence shortcut | `CGEventSource.secondsSinceLastEventType(.combinedSessionState, .null)` | Needs no permission. Input = present, camera not needed. |
| Lock | 1) `SACLockScreenImmediate` (login.framework via `dlopen`) 2) `pmset displaysleepnow` 3) `open -a ScreenSaverEngine` | No public "lock now" API exists. Each step is verified with `CGSessionCopyCurrentDictionary()["CGSSessionScreenIsLocked"]` before trying the next. |
| Launch at login | `SMAppService.mainApp` | Current API, user can see it in System Settings → Login Items. |
| Power source / LPM / thermal | IOKit `IOPSNotificationCreateRunLoopSource`, `ProcessInfo.isLowPowerModeEnabled`, `ProcessInfo.thermalState` | Drive the profile automatically. |

Python/OpenCV was rejected: 5–10× CPU, and camera permission would attach to Terminal.

## 3. Sensing tiers (cheapest first)

```
Tier 0  Input    keyboard/mouse in last `gate` s         → PRESENT, camera stays OFF
Tier 1  Camera   runs only while idle ≥ gate; hardware floor is 15 fps on FaceTime HD,
                 a software throttle in the capture callback passes 1/fps s frames on
Tier 1.5 Face    AVCaptureMetadataOutput(.face): the camera pipeline's own face detector,
   metadata      already running for every capture session, so it costs nothing extra.
                 Face big enough + inside ROI → PRESENT, no pixels touched, no Vision
Tier 2  Vision   only when no face metadata is reported for the frame:
                 face rects (≈2 ms)  → hit = PRESENT, stop
                 human rects (≈3 ms) → hit = PRESENT, stop
                 body pose (≈8 ms)   → only every 3rd consecutive miss
Tier 3  Decide   wall-clock window: ≥ 90 % of frames in last `window` s ABSENT
                 → COUNTDOWN overlay (`countdown` s), any input / reappearance cancels
                 → LOCK
```

Vision work is limited to the calibrated `regionOfInterest`, so the detector never scans the
whole frame. Frame brightness is sampled from the Y plane at a 16-px stride (microseconds).

### Camera on/off hysteresis

- ON  when idle ≥ `gate` (or always, in the Always-on profile).
- OFF when input has been continuous (gaps < 2 s) for ≥ 30 s. This avoids LED flicker and
  warm-up cost (~0.5 s) from toggling on every pause in typing.
- OFF immediately on lock / sleep / screensaver / pause / session inactive / display off.

## 4. Profiles (auto-selected, user can override)

| Profile | When | Camera | fps | gate | window | countdown | Lock after stand-up |
|---|---|---|---|---|---|---|---|
| **Always-on** | AC power (default on AC) | always while unlocked | 3 | – | 2.5 s | 2 s | ≈ 4.5 s |
| **Gated** | Battery (default on battery) | idle-gated | 3 | 3 s | 2.5 s | 2 s | ≈ 8 s |
| **Saver** | Low Power Mode, battery < 20 %, thermal `serious`/`critical` | idle-gated | 1 | 10 s | 4 s | 4 s | ≈ 18 s |
| **Idle** | locked, asleep, screensaver, paused, user switched out | off | – | – | – | – | – |

Switching profile never restarts the app; the capture session's frame duration is changed in place.

## 5. State machine

```
            ┌──────────── unlock + 15 s cooldown ────────────┐
            ▼                                                │
 IDLE ──► WATCHING(present) ──absence window──► COUNTDOWN ──► LOCKING ──► LOCKED
   ▲          │  ▲                                  │                       │
   │          │  └──── input or reappearance ◄───────┘                       │
   │          ▼                                                             │
   │       DEGRADED (⚠️ no camera / denied / dark / covered / stalled)      │
   │          │                                                             │
   └──────────┴───────── pause / lock / sleep / session inactive ◄──────────┘
```

Transitions are driven by notifications, not polling:
`com.apple.screenIsLocked` / `screenIsUnlocked` (DistributedNotificationCenter),
`NSWorkspace.willSleepNotification` / `didWakeNotification` / `screensDidSleepNotification` /
`screensDidWakeNotification` / `sessionDidResignActiveNotification` / `sessionDidBecomeActiveNotification`,
`AVCaptureDevice.wasDisconnectedNotification`, `NSProcessInfoPowerStateDidChange`,
`ProcessInfo.thermalStateDidChangeNotification`.

The only timer while WATCHING with the camera off is a 1 Hz idle check with `tolerance = 0.5 s`
so macOS can coalesce it. While IDLE there are **no timers at all**.

## 6. "No harm" guarantees

- No frame leaves the process; buffers are released on the capture queue, nothing is retained.
- Vision requests are reused; memory is flat (target < 40 MB RSS).
- Watchdog: if the capture callback stalls > 10 s, the session is restarted (max 3×, then ⚠️).
- Thermal: `serious` → Saver; `critical` → camera off, input-only.
- Fail-safe: a crash just means no auto-lock. The normal macOS idle lock still applies.
- Single instance (`LSMultipleInstancesProhibited`).
- `LSUIElement` agent in the user session only; nothing runs at the login window.
- Hardened runtime, no network entitlement, no sandbox exceptions beyond camera.
- Stable signing identity (self-signed "SeatLock Dev" cert) so TCC camera permission survives rebuilds.
- Camera LED is hardware-controlled, so camera use is always visible.

## 7. Menu bar UI

Icon next to the clock (macOS pins Control Center + clock at the far right; SeatLock sits just left
of them, ⌘-drag to reorder).

| State | Icon |
|---|---|
| Watching, present | eye (filled) |
| Watching, camera off (input tier) | eye (outline) |
| Countdown | eye, 3 s pulse only |
| Paused | eye.slash |
| Degraded | exclamationmark.triangle |
| Locked / idle | not visible |

Icon is redrawn only on state change (no animation = no wakeups).

Left-click: toggle Pause / Resume.
Right-click menu: Pause 15 min / 1 h / until unlock · Lock now · Calibrate camera… · Camera ▸ ·
Profile ▸ (Auto / Always-on / Gated / Saver) · Sensitivity ▸ (window 2 / 2.5 / 4 / 8 s) ·
Pause while these apps are frontmost ▸ · Recent events · Launch at login · Quit.
⌥-click quits.

After an auto-lock, the next unlock shows a one-line notification:
"Locked at 14:32 — nobody detected for 2.5 s" (helps tune sensitivity).

## 8. Calibration (first run, re-runnable)

Live preview with detection boxes. Records typical face/body box sizes and position for the current
lid angle and seat. Produces the `regionOfInterest` and the "too small / too far" thresholds.
Optional second step: "stand up at your desk" to confirm the standing pose is still visible.
Warns if the camera cannot see the person at all.

## 9. Build order

1. Scaffold (this commit): SwiftPM, Makefile, Info.plist, docs.
2. Menu bar app: status item, left/right click, menu, launch at login, single instance.
3. Lock module with the 3-step chain and lock verification; lock/unlock/sleep/session listeners.
4. Power module: AC/battery, LPM, thermal → profile.
5. Camera module: pinned device by `uniqueID`, fps control, disconnect handling, brightness sample, watchdog.
6. Vision cascade with ROI.
7. Presence state machine (pure Swift, unit-tested with synthetic frame timelines).
8. Countdown overlay, cooldown, notification after auto-lock.
9. Calibration window.
10. Degraded states.
11. Measurement pass (see `docs/power-budget.md`) and test matrix (see `docs/testing.md`).
12. Sign, install to `/Applications`, enable login item.

## 10. Decisions taken (defaults)

- Name: SeatLock. Repo: `/Users/vishalverma/FlutterProjectNew/SeatLock` (sibling of `hub_app`).
- Profile: Auto (Always-on on AC, Gated on battery, Saver when LPM / low battery / hot).
- v1 presence = size + position filter. Face-identity ("only me counts") is a v2 option.
- Project format: SwiftPM + Makefile, not `.xcodeproj`.
