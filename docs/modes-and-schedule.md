# Modes and active hours

## Modes (`Presence/Profile.swift`)

Grouped in the UI by `ProfileKind.groupHeading`: "🛡️ Protect Slack only" (Slack Guard) and
"🚶 Auto Lock: lock by itself when I leave my seat" (Auto Lock (smart) = `auto`, then the fixed
speeds). The v0.1 leave-your-seat behaviour is every mode in the second group.

`ProfileKind` (stored raw values are stable: `auto`, `alwaysOn`, `gated`, `saver` kept from v0.1;
`slackGuard`, `ultraSaver`, `inputOnly` added). UI titles: Performance = `alwaysOn`,
Balanced = `gated`.

| Resolved | fps | inputGate | window | countdown | camera |
|---|---|---|---|---|---|
| slackGuard | – | – | – | – | off; `locksOnAbsence = false` |
| alwaysOn | 3 | 2 s | 2 s | 1.5 s | always on |
| gated | 3 | 2 s | 2 s | 1.5 s | after 2 s idle |
| saver | 1 | 10 s | 4 s | 3 s | after 10 s idle |
| ultraSaver | 1 | 30 s | 6 s | 5 s | after 30 s idle |
| inputOnly | – | 2 s | user (60–900 s, default 120) | 5 s | never (`cameraEnabled = false`) |

Keyboard Only: in `.watching`, idle ≥ window → countdown; any input cancels. The absence-window
override does not apply to it. Auto adds `ultraSaver` below 10 % battery.

## Active hours (`Presence/ActiveSchedule.swift`)

Default 10:00–19:00 (`ActiveSchedule.officeHours`), or *Always*. Start == end is treated as
always. Overnight ranges wrap.

`PresenceCoordinator.evaluateSchedule` runs at start, on every unlock, and from a one-shot timer
at the next boundary (+1 s, 30 s tolerance; fires late after sleep, which is fine because unlock
re-evaluates). It acts only when the active/inactive state changes:

- Entering off-hours → `pausedBySchedule`, `.pause(until: nil)` (camera off, no ticks).
- Entering active hours → clears user/schedule pause (not "Pause While Frontmost"), resumes; if the
  screen is locked it goes straight back to idle so the camera never starts on the lock screen.
- *Start Now* in the menu during off-hours clears the schedule pause until the next boundary.

Menu bar label outside hours: `Off till 10:00 AM` (moon icon).

## Seat positions (calibration)

`Calibration.positions: [SavedPosition]?` (optional, so calibrations saved before 0.4.1 still
decode). Each *Save Seated Position* / *Save Standing* in the setup window appends one
`SavedPosition` (union of the recent face/body boxes plus their median heights) — it needs ≥ 5
fresh frames with a person since the last save, so two saves are not the same reading.

`Calibration.build(from:)`: region of interest = union of all positions, padded 25 %; minimum face
height = smallest position median × 0.55 (floor 0.04); body × 0.5 (floor 0.10). Using the
smallest median is what makes "leaning back" count as present. Positions persist and are
re-loaded when the setup window opens; Done only rewrites the calibration if positions changed;
*Clear All* + Done resets to the default calibration.
