# Edge cases

Every case lists the handling and which build step covers it (see `plan.md` §9).

## Camera angle and framing

| Case | Handling | Step |
|---|---|---|
| Lid tilted, camera sees ceiling or chest | Calibration preview warns; ROI and thresholds come from calibration, not fixed numbers | 9 |
| Leaning back, slouching, off-centre | Human-rect + body pose still fire; thresholds from calibration | 6, 9 |
| Standing desk, standing still | Upper body detected → present; optional "standing" calibration step | 9 |
| Turning head, looking at phone, hand over face | Face fails, human rect / pose still hit | 6 |
| Mask, hat, hoodie, glasses | Same cascade fallback | 6 |
| Eating / drinking, hand near face | Same | 6 |
| Looking at a side monitor (profile view) | Face rects handle profiles; pose fallback | 6 |
| Bending down to pick something up | 2.5 s window + 2 s countdown; any input cancels | 7, 8 |
| Lid closed, external monitor (clamshell) | Built-in camera disappears → use chosen external webcam, else ⚠️ and never lock | 5, 10 |
| iPhone Continuity Camera appears (present on this Mac) | Device pinned by `uniqueID`; system "preferred camera" switching ignored | 5 |
| Webcam unplugged | `wasDisconnectedNotification` → ⚠️, re-attach → resume | 5 |
| Lid angle changed since calibration | Recent-events log + notification after auto-lock reveal it; "Calibrate…" is one click away | 7, 9 |

## Lighting

| Case | Handling | Step |
|---|---|---|
| Dark room | Y-plane mean below threshold → camera results ignored, input-only with a longer window; ⚠️ | 5, 10 |
| Strong backlight (window behind) | Vision handles most; calibration warns if nothing is detected | 9 |
| Camera cover / sticker | Near-black frames with ~zero variance → "camera blocked", never lock, ⚠️ | 5, 10 |
| Screen is the only light source and dims | Brightness check kicks in; macOS dim usually happens after our lock anyway | 5 |

## Other people

| Case | Handling | Step |
|---|---|---|
| Colleague walking behind the empty chair | Only boxes above the calibrated size and inside the ROI count | 6, 9 |
| Photo / poster of a face | Same size + ROI filter; v2: motion-based liveness | 6 |
| Someone sits in the chair | v1 counts them as present (documented); v2: face identity model | — |
| Two people at the desk | Any valid box = present | 6 |

## False locks while present

| Case | Handling | Step |
|---|---|---|
| Single missed frame / flicker | Wall-clock window with 90 % threshold, never a single-frame decision | 7 |
| Watching a video, hands off | Camera sees the person | 6 |
| Presenting / screen sharing | "Pause while these apps are frontmost" list (Keynote, PowerPoint, Zoom, Meet in browser can't be detected — use Pause) | 8 |
| Just unlocked, sitting down | 15 s cooldown | 8 |
| Mouse-jiggler apps | Fake input counts as presence; documented, not fought | — |
| Heavy CPU load (Xcode build, Time Machine) slows Vision | Decisions use frame timestamps, not counts; late frames are discarded | 5, 7 |

## System

| Case | Handling | Step |
|---|---|---|
| Screen locked / asleep / screensaver | Notifications tear down camera and timers → zero energy | 3 |
| Fast user switching | `sessionDidResignActive` → idle; `sessionDidBecomeActive` → cooldown then resume | 3 |
| Sleep during countdown | `willSleep` cancels; `didWake` → cooldown | 3 |
| Zoom / Meet using the camera | Built-in FaceTime HD supports multi-client; if session fails to start → ⚠️, never lock | 5, 10 |
| Continuity Camera in use by another app | Our pinned FaceTime HD is unaffected | 5 |
| Camera permission denied / revoked later | ⚠️ + menu item opening Privacy → Camera | 10 |
| "Require password after sleep" not immediate | Checked at launch via `sysadminctl -screenLock status`; warn, because the `pmset` fallback would only sleep the display | 3 |
| `SACLockScreenImmediate` missing in a future macOS | `dlsym` returns nil → next step in chain | 3 |
| App launched twice | `LSMultipleInstancesProhibited` | 2 |
| Rebuild re-prompts camera permission | Stable self-signed cert, see `README.md` | 1 |
| Low Power Mode / battery < 20 % | Saver profile | 4 |
| Thermal serious / critical | Saver / camera off | 4 |
| On battery, camera cost | Gated profile, camera off while typing | 4 |
| Crash | Fail-safe: no auto-lock; macOS idle lock still applies | — |
| Headless Mac / no camera at all | Input-only mode: locks after `window` s of no input (opt-in only) | 10 |
| Clock change / NTP jump | Window uses monotonic `DispatchTime`, not wall clock | 7 |
| Display off but not locked (`displaysleep` 10 min) | `screensDidSleep` → idle; `screensDidWake` → resume | 3 |
