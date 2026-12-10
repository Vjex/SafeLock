# Distributing Safe Lock as a DMG

`make dmg` builds a universal binary (`swift build --arch arm64 --arch x86_64`, output in
`.build/apple/Products/Release/`), bundles and signs it exactly like `make install`, then
`scripts/make-dmg.sh` packages `build/Safe Lock.app`, an `/Applications` symlink and
`Read Me First.txt` into a compressed (UDZO) image at `build/SafeLock-<VERSION>.dmg`.

`make build` / `make run` / `make install` stay single-arch for speed; only `make dmg` passes
`UNIVERSAL=1`.

## Gatekeeper

The app is signed with the self-signed `SeatLock Dev` certificate, not an Apple Developer ID,
and is not notarized. On another Mac, `spctl -a -vv` reports `rejected`, and the first launch of
a downloaded copy is blocked. Recipients approve it once:

- macOS 15+: System Settings → Privacy & Security → Open Anyway.
- macOS 14: Control-click → Open → Open.
- Or: `xattr -dr com.apple.quarantine "/Applications/Safe Lock.app"`.

To remove that step: join the Apple Developer Program, sign with a `Developer ID Application`
identity (`make dmg SIGN_IDENTITY="Developer ID Application: …"`), then notarize and staple
both the app and the DMG with `xcrun notarytool submit … --wait` and `xcrun stapler staple`.
Hardened runtime (`--options runtime`) is already on, which notarization requires.

## Camera permission across updates

TCC keys camera permission to the app's designated requirement, which for this certificate is
the bundle ID plus the signing certificate (`certificate leaf = H"…"`). Every DMG built from this machine's `SeatLock Dev`
certificate keeps the same identity, so recipients are not re-prompted after updating. Building
on a different machine (new certificate) changes the identity and re-prompts once.
Keep the certificate (login keychain) backed up if you plan to ship updates.

## Rename to Safe Lock (0.4.0)

User-visible name is now **Safe Lock** (`CFBundleName`/`CFBundleDisplayName`, `Safe Lock.app`,
`SafeLock-<VERSION>.dmg`, all UI strings). Deliberately unchanged so updates are seamless:

- bundle ID `in.vjex.seatlock` → camera permission (TCC), UserDefaults and log subsystem carry over
- executable `SeatLock`, Swift package/target names, `Sources/SeatLock/`
- `~/Library/Application Support/SeatLock/` (registered face)
- signing identity `SeatLock Dev`

`make install` deletes `/Applications/SeatLock.app` when installing `Safe Lock.app`. DMG recipients
are told in *Read Me First.txt* to quit and trash the old app first: both bundles share the bundle
ID, and with `LSMultipleInstancesProhibited` opening one while the other runs just activates the
running copy. If *Launch at login* was on, toggle it off/on once so the login item points to the
new bundle.

## Launch at login default (0.4.1)

`LaunchAtLogin.enableByDefaultOnce` runs at every launch but acts only once per Mac
(`hasAppliedLaunchAtLoginDefault`): if the bundle is in `/Applications` or `~/Applications` it
registers `SMAppService.mainApp`. Running straight from the mounted DMG is skipped (and not
marked), so the login item never points into `/Volumes`. Turning it off in Settings → General is
respected afterwards. macOS shows its own "Safe Lock added a login item" notification the first time.
