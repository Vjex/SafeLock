# Power budget

Targets on M1 Pro, measured with Activity Monitor → Energy tab ("Energy Impact") and
`sudo powermetrics --samplers tasks,cpu_power -i 5000 -n 6`.

| State | CPU | Energy Impact | Wakeups/s | Camera |
|---|---|---|---|---|
| Idle (locked / asleep / paused) | 0.0 % | 0 | 0 | off |
| Watching, camera off (Gated, typing) | < 0.1 % | < 0.5 | ≤ 1 | off |
| Watching, camera on, 3 fps | 1–2 % | 1–3 | ≤ 10 | on |
| Watching, camera on, 1 fps (Saver) | < 1 % | < 1 | ≤ 4 | on |
| Countdown (≤ 4 s) | 2–3 % | — | — | on |
| RSS | < 40 MB | | | |

If a measured value is above target, the fix order is: lower fps → smaller ROI → skip pose →
longer gate. Resolution is the last knob; the ISP cost barely changes below 480p.

## Why these choices

- **Input gate**: the keyboard/mouse check costs one syscall per second. While the person types,
  the camera and Vision do no work at all. On battery this is the default.
- **fps over resolution**: each frame costs ISP + Vision work; halving fps halves both.
- **Cascade**: face rects alone answer > 90 % of present frames in ~2 ms. Pose runs only after
  repeated misses.
- **ROI**: Vision scans only the calibrated region; the rest of the frame is never looked at.
- **No animation**: the status icon changes only on state transitions; the countdown pulse is the
  only animated state and lasts ≤ 4 s.
- **Timer tolerance**: the idle timer has 0.5 s tolerance so the kernel coalesces it with other
  wakeups.
- **Hard stop on lock**: `AVCaptureSession.stopRunning()` and `Timer.invalidate()` on
  `screenIsLocked`, and the process has nothing scheduled until `screenIsUnlocked`.
- **App Nap allowed**: no `ProcessInfo.beginActivity` is held except during the few seconds of
  COUNTDOWN/LOCKING.

## Verification checklist (step 11)

1. Lock the Mac, wait 60 s, unlock: `powermetrics` must show SeatLock at 0 wakeups during the window.
2. Type continuously for 60 s on battery: camera LED off, CPU < 0.1 %.
3. Sit still reading for 10 min on AC: Energy Impact ≤ 3, no thermal change.
4. Enable Low Power Mode: profile switches to Saver without restart, fps drops to 1.
5. Leave RSS overnight on AC: must be flat (no leak from frame buffers).

## Findings from the first measured runs (2026-12-04, M1 Pro, FaceTime HD)

- The FaceTime HD camera's formats all have a **15 fps hardware floor**
  (`videoSupportedFrameRateRanges` = 15–30). `activeVideoMinFrameDuration` cannot go below that,
  so `CameraService` keeps a software throttle in the capture callback: frames that arrive before
  the next accepted time are dropped before any work. Measured: hardware 15 fps in, 3.0 fps out.
- On macOS, `AVCaptureSession` presets (`.medium`, `.low`) do **not** change the device's
  `activeFormat`; the device stayed at 1920×1080. `.inputPriority` does not exist on macOS.
  The working approach is to set `device.activeFormat` to the smallest 420v format between
  320 and 640 px wide **after** `startRunning()`. Measured: 640×480.
- The first ~1 s of frames after a camera start are dark while auto-exposure settles. Those
  frames are skipped (`cameraWarmUp` = 1.5 s), otherwise the dark detector trips and the camera
  cycles on/off in a loop, which was the single biggest CPU cost in the first run.
- Recovery from `dark`/`blocked` goes straight back to `watching`; going through `cooldown`
  turns the camera off and causes the same loop.
- Calibration mode ran pose detection on every frame at 5 fps: 35–40 % CPU. Now 3 fps and pose
  only on misses, same as the normal path.
- Locked state verified: 0.0 % CPU, 8 threads, no timers, camera off.
- Debugging note: `log` is a zsh builtin in this environment. Use `/usr/bin/log show --predicate
  'subsystem == "in.vjex.seatlock"'`; event lines are logged at `notice` level so they persist.
- `AVCaptureMetadataOutput` is added to the session, but the FaceTime HD camera on this Mac
  does not offer `.face` in `availableMetadataObjectTypes`, so the free face tier is inactive
  here. The code path stays for cameras that do offer it (Continuity Camera is likely to).
- Every FaceTime HD format reports `reactionEffectsSupported = true` and Reactions are on
  system-wide, so macOS runs its hand-gesture detector inside SeatLock's process at the
  hardware frame rate. There is no API to opt out; the user turns Reactions off for SeatLock
  once in the green camera menu-bar item (Video Effects → Reactions) while SeatLock is running.

### Measured CPU split while watching, camera on (Gated/Always-on, 3 fps, 640×480)

| Component | CPU (one core) |
|---|---|
| Capture session open, no Vision at all (CMIO delivery at 15 fps + macOS Reactions/gesture + object-detection pipelines injected into the process) | 12–14 % |
| Vision cascade at 3 fps (face hit on every frame) | +3–5 % |
| Total observed | 16–19 % |
| Locked / idle | 0.0 % |

Consequences:
- The dominant cost is not ours; it's the capture session itself plus the system pipelines.
  Turning Reactions off for SeatLock (green camera menu-bar item while SeatLock runs) is the
  single biggest saving available. Re-measure after doing it.
- Vision rate adapts: after 6 consecutive present frames the processing rate drops to 1 fps and
  returns to the profile rate on the first absent frame (adds at most ~1 s to time-to-lock).
- The Gated profile (camera off while typing) matters more than any per-frame optimisation on
  battery: zero camera cost for the whole time there is keyboard/mouse input.
