# Slack Guard

Default mode on a fresh install (`Settings.profileKind` falls back to `.slackGuard`). Safe Lock does
not lock on absence in this mode; it only checks the face when Slack is used.

## Triggers

- `NSWorkspace.didActivateApplicationNotification` for `com.tinyspeck.slackmacgap` (Slack desktop app).
- Slack already frontmost and input resumes after ≥ 30 s idle (`watchForReturnToSlack`, driven by
  the existing 1 s tick). Covers "owner left with Slack open".
- Only while the state machine is `.watching`: not during the 15 s post-unlock cooldown, not when
  paused, outside active hours, or while the setup window is open.
- Slack in a browser is not covered.

## Known gap and the opt-in fix

Default Slack Guard only checks on the triggers above. If the owner leaves with Slack already in
front and someone reads it without touching anything (or within 30 s), nothing happens. The
welcome banner shows a red "⚠️ IMPORTANT" box about this while the option below is off.

**Keep checking while Slack is open** (`Settings.slackGuardWatchWhileOpen`, default off):
`reconcileSlackWatch()` runs after every state-machine event (so every 1 s tick) and on every
frontmost-app change. While Slack is frontmost and the machine is `.watching`, the camera stays on
at 2 fps with frames routed to `FaceIdentity`:

- 2 stranger frames in a row → lock.
- No owner face for 8 s (`slackWatchNoFaceTimeout`) → lock. Dark/covered frames reset the timer
  (fail-safe).
- Switching to another app, pause, off-hours, lock or the setup window → camera off.
- A one-shot check that passes hands its camera over to the watch (no off/on flicker).

Battery: like Performance mode, but only while Slack is in front.

## Check

`PresenceCoordinator.startIdentityCheck` starts the camera if it is off (3 fps), routes frames to
`FaceIdentity` instead of presence detection, and uses a 0.6 s warm-up instead of 1.5 s.

- Any frame matching the owner → pass, camera stops again.
- 2 stranger frames → lock immediately (≈ 1–2 s after Slack comes forward).
- No face within 4 s (5 s if the camera had to start) → lock.
- Too dark / covered frames → do not lock (same fail-safe as the rest of the app).

The unlock notification says why: "someone else opened Slack" / "Slack opened and no face was seen".

## Face matching

No face-recognition API exists on macOS, so `FaceIdentity` uses
`VNGenerateImageFeaturePrintRequest` on each detected face (largest 3, padded 15 %) and compares
with `computeDistance` against the owner samples (nearest neighbour).

- Registration collects 20 samples (setup window Step 1 has a 5-point "How to register" guide and
  a "Test: is it me?" button; 25 s timeout, minimum 5). Repeating it adds
  samples (cap 60) — useful in different lighting.
- Limit = 90th percentile of pairwise owner-sample distances × strictness
  (Relaxed 1.35, Normal 1.1, Strict 0.9).
- Settings → Slack Guard → *Test Now* shows the distance and limit, which is the way to tune.

This is a general image feature print, not Face ID. It separates different people reasonably in
stable lighting, but a lookalike can pass and strong lighting changes can cause false locks.
Unverified on real users so far — treat the thresholds as a starting point.

## Storage / privacy

Feature prints are archived (`NSKeyedArchiver`, secure coding) to
`~/Library/Application Support/SeatLock/owner-face-prints.data`. No images. *Forget My Face*
deletes the file.

## Battery

Camera off except ~2–4 s per Slack activation; the 1 s idle tick is the only background work.
