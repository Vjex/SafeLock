# Test matrix

Unit tests (`swift test`) cover the presence state machine with synthetic timelines:
window/threshold math, countdown cancel, cooldown, profile switch mid-window, degraded transitions.

Manual tests, each with the measured time-to-lock written next to it:

| # | Scenario | Expected |
|---|---|---|
| 1 | Walk away, AC, Always-on | lock in ≤ 5 s |
| 2 | Walk away, battery, Gated, after typing | lock in ≤ 9 s |
| 3 | Walk away, Low Power Mode | lock in ≤ 20 s |
| 4 | Turn head 90° for 20 s | no lock |
| 5 | Look down at phone for 30 s | no lock |
| 6 | Hand over face for 10 s | no lock |
| 7 | Bend down under desk 5 s | no lock (countdown may show and cancel) |
| 8 | Stand up and stay at desk 30 s | no lock |
| 9 | Dark room, lights off | ⚠️, no lock, input still counts |
| 10 | Camera covered | ⚠️ "camera blocked", no lock |
| 11 | Colleague walks behind empty chair | lock proceeds |
| 12 | Colleague sits in chair | no lock (v1, documented) |
| 13 | Zoom call running with camera | SeatLock still watching, no error |
| 14 | iPhone placed near Mac (Continuity Camera appears) | SeatLock stays on FaceTime HD |
| 15 | Lid closed, external display, no webcam | ⚠️, no lock |
| 16 | Lock with ⌃⌘Q, wait, unlock | camera off while locked; 15 s cooldown; resumes |
| 17 | Sleep lid during countdown, wake | no lock on wake, cooldown then resume |
| 18 | Fast user switch to another user | SeatLock idle; back → resumes |
| 19 | Revoke camera permission in System Settings | ⚠️ + menu link to settings |
| 20 | Pause 15 min, wait | resumes exactly at 15 min |
| 21 | Launch at login toggle | visible in System Settings → Login Items |
| 22 | Rebuild and reinstall | no new camera permission prompt |
| 23 | Kill -9 the app | nothing else affected; macOS idle lock still works |
| 24 | Keynote fullscreen in pause-list | no lock during the presentation |
