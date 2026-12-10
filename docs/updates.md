# Updates

Hosted on the public GitHub repo's releases (chosen over Google Drive: Drive needed a connector
login, public-link quirks, and file IDs that change). Every release has three assets:
`SafeLock-<version>.dmg`, the same file as `SafeLock.dmg`, and `update.json`.

Share this link; it always downloads the newest release because the asset name never changes:
https://github.com/Vjex/SafeLock/releases/latest/download/SafeLock.dmg

```json
{
  "latestVersion": "0.5.0",
  "minimumVersion": "0.0.0",
  "downloadURL": "https://github.com/Vjex/SafeLock/releases/download/v0.5.0/SafeLock-0.5.0.dmg",
  "releaseNotes": "• …"
}
```

The app fetches `releases/latest/download/update.json` (GitHub redirects to the newest release).
For testing, `defaults write in.vjex.seatlock updateManifestURL file:///path/update.json`
overrides it (delete the key afterwards).

## Decision (`UpdateDecision.decide`)

- current < `minimumVersion` → **mandatory**: window has no close button; *Update Now* or *Quit*.
  Shown immediately at launch, even over the welcome banner. Skipping is ignored.
- current < `latestVersion` → **optional**: *Update Now* / *Later* / *Skip This Version*
  (`skippedUpdateVersion`). Shown after the welcome banner closes.
- Versions compare numerically per component (`0.10.0` > `0.4.1`).
- Automatic checks: every launch, and on reopen at most every 10 minutes. Offline or errors are
  only logged. Manual: menu bar → *Check for Updates…*, Settings → General.

## Install (`UpdateInstaller`)

1. Download the DMG (URLSession, progress bar) into `$TMPDIR/SafeLockUpdate-<uuid>/`.
2. `hdiutil attach -nobrowse -readonly`, find the `.app`.
3. **Signature check:** the new app must satisfy the *designated requirement of the running app*
   (`SecStaticCodeCheckValidity` with `kSecCSStrictValidate | kSecCSCheckAllArchitectures |
   kSecCSCheckNestedCode`). Today that is bundle ID + the `SeatLock Dev` certificate leaf, so only
   builds signed on this Mac with that certificate can be installed. Losing the certificate means
   every user must reinstall manually once.
4. Version must be newer than the installed one; copy it out with `ditto`, detach.
5. A detached `/bin/sh` script waits for the app to quit, copies to `<target>.new`, swaps via
   `<target>.old` (restored if the move fails), clears quarantine, cleans the temp folder and
   relaunches. Target = the running bundle's folder, or `/Applications` when running from a DMG,
   App Translocation or a read-only folder. A differently named old bundle (e.g. `SeatLock.app`)
   is removed after the swap.

Because the bundle ID and certificate stay the same, camera permission, settings, registered face
and the login item survive updates. Downloads made by URLSession are not quarantined, so no
Gatekeeper prompt appears after an in-app update.

Verified end to end with real builds: a re-signed (ad-hoc) DMG is refused, a same-version DMG is
refused, 0.5.0 → 0.5.1 swaps in with a valid signature and no leftovers.

## Releasing

`scripts/publish-release.sh "notes"` (needs a clean, pushed branch and `gh` login): builds the
universal DMG from `VERSION`, writes `update.json` (minimum version carried over from the current
latest release unless `MINIMUM_VERSION` is set), and creates release `v<VERSION>` as *latest*.

Users on 0.4.1 or older have no updater: they install 0.5.0 by hand once.

## Launch time

At launch the state machine now gets `.launched` → 2 s cooldown (was the 15 s post-unlock
cooldown, which showed as "Ready in 15s"). Unlocking still uses the 15 s grace period.
