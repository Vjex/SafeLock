# Welcome banner

`UI/WelcomeBannerController.swift` shows a Hinglish welcome window with an animated GIF every time
Safe Lock launches, and again when the user opens the app from Applications while it is already
running (`applicationShouldHandleReopen`).

- Closing it (button, red close button, or Return) saves the *Dobara mat dikhana* checkbox to
  `Settings.showWelcomeBanner` (stored inverted as `hideWelcomeBanner`, so the default is on).
- Settings → General → *Show welcome banner at launch* toggles the same setting; *Show Welcome
  Banner Now* opens it on demand. The banner's *⚙️ Settings* button closes it and opens Settings.
- On launch, the screen-lock warning and the first-run calibration window wait until the banner
  is closed so the windows don't stack on top of each other.
- Under the title: the Slack line. The blue box is fixed ("Camera sirf dekhta hai…").
- A red "⚠️ ZAROORI" box (Slack Guard on, *Keep checking while Slack is open* off) warns that
  Slack left open in front is not re-checked and names the fix.
- The yellow box is rebuilt on every show from current settings: Slack Guard state (or current
  mode), active hours (or Always), number of modes, and a "register your face" step while Slack
  Guard has no face samples.

## The GIF

`Resources/welcome.gif` is generated, not downloaded, so there are no licensing questions:

```sh
swift scripts/make-welcome-gif.swift Resources/welcome.gif
```

Story (7.6 s loop, 12 fps, 880×340 px), matching Slack Guard: owner leaves for chai (laptop stays
unlocked) → ninja colleague "Slack kholta hoon… 😈" → 💬 on screen → "👀 Tum boss nahi ho!" →
"Instant lock! Nice try ❌" → ninja runs off → owner returns, "Welcome back, boss! 🔓".
Edit `scene(at:)` to change timing or lines. `make bundle` copies `Resources/*.gif` into the app;
if the GIF is missing the banner falls back to an emoji.
