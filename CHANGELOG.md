# Changelog

All notable changes to Rune are documented here. The format is based on
[Keep a Changelog](https://keepachangelog.com/), and this project adheres to
[Semantic Versioning](https://semver.org/).

## [Unreleased]

## [0.5.9] - 2027-01-01

### Added

- After vault create or unlock, Rune may ask once for an age signal and
  discards the answer. On iOS 26.2 and later the request runs only when iOS
  reports a region that requires age assurance (Declared Age Range, age gates
  13, 16, and 18). The Google Play build asks Play Age Signals. The F-Droid
  build and the GitHub Release APK include no Google Play libraries and do
  not ask. macOS, Linux, and Windows do not ask. Rune keeps only that it
  asked and the date (`ageSignalRequested`, `ageSignalRequestedOn`). Nothing
  about age is stored, logged, or sent. Declining changes nothing in the
  app. (#124, #126, #127, #128)

## [0.5.8] - 2026-12-08

### Fixed

- Locking stays locked. The lock button, the inactivity timer, and sending
  the app to the background no longer drop back into the notes when platform
  unlock is enabled. Android asks for biometrics on every read of the cached
  key. Opening the app can still offer platform unlock automatically. (#114, #116)

### Security

- A save or passphrase change that is still running when the vault locks can no
  longer put a decrypted note or the data key back into memory.
- Closing the voice-note sheet, or locking the vault, now stops the microphone
  and deletes the temporary recording. The recording is kept only when "Keep
  audio recording" is on and transcription finishes. The first unlock after
  updating keeps any recordings already there; after that, other leftover
  temporary audio is removed on unlock.

### Changed

- Updated `cupertino_icons` to 2.0.0 and `share_plus` to 13.3.1.

## [0.5.7] - 2026-10-04

### Changed

- The licence is now stated explicitly as `GPL-3.0-or-later` (GPL version 3 or,
  at your option, any later version) in the README and CONTRIBUTING.
- Android no longer opts in to system backups (`android:allowBackup="false"`
  plus `dataExtractionRules` for Android 12+), so app-private files stay out of
  device transfers and cloud backups. Use the encrypted export to back up your
  notes.
- The speech-to-text test fixture (`jfk.wav`) is no longer bundled in release
  APKs (about 352 KB smaller).
- The store description no longer claims F-Droid builds are reproducible; the
  provenance statement now applies only to GitHub releases.

### Fixed

- Added F-Droid changelogs named after the per-ABI version codes (`151`-`153`
  for this release), so "What's new" shows on F-Droid.

## [0.5.6] - 2026-10-02

### Fixed

- Split-per-ABI Android builds (F-Droid) now get the version codes F-Droid
  expects: base versionCode * 10 + 1 (armeabi-v7a), 2 (arm64-v8a) or 3
  (x86_64). Universal APKs and the Play app bundle keep the base code.
- F-Droid's recipe can again enable R8 through the `//f` marker in
  `build.gradle.kts` to strip Flutter's unused Play Core classes. Default
  builds are unchanged.

## [0.5.5] - 2026-10-02

### Fixed

- Android builds that auto-install SDK platform 37 (F-Droid's build server)
  no longer fail with "Failed to find target with hash string 'android-37'".
  `compileSdk` now names the platform as 37.0, matching the directory the SDK
  manager creates.

## [0.5.4] - 2026-10-02

### Fixed

- Android builds with `--split-per-abi` no longer fail with "Conflicting
  configuration : 'armeabi-v7a,arm64-v8a,x86_64' in ndk abiFilters cannot be
  present when splits abi filters are set". The app's `abiFilters` are now
  applied only when ABI splits are off. This unblocks the F-Droid build.

## [0.5.3] - 2026-10-02

### Fixed

- Regenerated app/pubspec.lock with Flutter 3.44.2. F-Droid's
  `flutter pub get --enforce-lockfile` rejected the 0.5.2 lockfile because
  matcher, meta, test_api, and vector_math were pinned by a newer SDK.

## [0.5.2] - 2026-10-02

### Fixed

- Creating a vault on a device with no enrolled biometric no longer crashes.
  Android Keystore (and the equivalent iOS/macOS keychain error) refuses to
  open biometric-bound secure storage even to delete a cache that was never
  written. That abort happened after `vault.json` existed, so the next attempt
  failed with "a vault already exists" and setup could not finish. Vault
  creation now completes without a biometric, and a retry opens the passphrase
  unlock screen instead of failing again.

## [0.5.1] - 2026-08-11

### Changed

- **You now choose where exports go, and can reach them afterwards.** Exports
  previously landed in an app-private folder that, on iOS especially, was not
  reachable from the Files app, so the saved file was effectively lost.
  - On desktop (macOS, Windows, Linux) every export (encrypted backup, encrypted
    single note, plaintext folder) now opens a native "Save As" / folder dialog
    so you pick the exact destination. On the sandboxed Mac App Store build this
    is also what grants the app write access to the chosen location.
  - On mobile (iOS, Android) exports are handed to the system share sheet, so
    "Save to Files", AirDrop, or another app can place them somewhere you can
    open later. The staged copy is deleted once sharing finishes, so no export
    (least of all a plaintext one) lingers in app storage.
  - Added the `com.apple.security.files.user-selected.read-write` entitlement to
    the macOS build so the save dialog's chosen location is actually writable.

## [0.5.0] - 2026-08-10

### Added

- **Encrypted-backup import & restore.** The `.notesbak` bundles Rune already
  exports can now be read back in, closing the loop on moving to a new device.
  - *Restore* (offered on the first-run screen when there is no vault yet)
    adopts a backup wholesale: it copies the encrypted header and note blobs to
    storage without decrypting anything, then leaves the app locked so you
    unlock with the passphrase that backup was made with.
  - *Import* (Settings → Backup & export) merges a backup's notes into the
    current, unlocked vault. Each note is decrypted with the backup's passphrase
    in memory and re-sealed under this vault's key with a fresh id, so nothing
    already on the device is overwritten.
  - A separate, explicitly confirmed *Restore (replace this vault)* action
    covers replacing the notes on a device that already has a vault.
  - Backups are chosen with the native file picker (`file_selector`). Malformed
    files, unsupported versions, and wrong passphrases fail safely with a clear
    message and never write plaintext to disk — all proven by new tests.

## [0.4.1] - 2026-07-12

Phone polish reported from 0.4.0, same privacy posture.

### Fixed
- Snackbars (such as the delete Undo toast) float clear of the phone's
  system-navigation area instead of stretching into it with dead space under
  the text.
- The Recently Deleted entry no longer sits in the home-indicator curve, and
  on phones it moved into the screen's bottom slot so the new-note button is
  spaced above it instead of crowding its divider.
- Transient snackbars are dismissed when navigating to another screen, so the
  Undo toast no longer follows you into Settings.

### Changed
- One accent for creating notes: the floating new-note button now matches the
  New note button's colour in both themes, and the empty state shows a single
  New note call to action instead of two controls for the same action.
- Copy tweaks to the empty-state message and the settings privacy card.

## [0.4.0] - 2026-07-11

The whole user-experience section of the roadmap, finished: daily-use polish on
top of the same privacy posture — still no network, no telemetry, no accounts.

### Added
- **Trustworthy first run.** Creating a vault (and changing the passphrase)
  now shows a live zxcvbn strength meter with targeted feedback — advisory
  only, it never blocks. The first-run empty state leads with the privacy
  reassurance and points at starting with a note or a voice note.
- **Share & single-note export.** A share button in the editor offers the
  native share sheet, "copy as text", and an encrypted export of just that
  note — in the same format as a full backup, so it restores the same way and
  never contains plaintext.
- **Markdown preview (read mode).** An optional, off-by-default toggle in the
  editor renders headings, lists, links (tap to copy), and tappable `- [ ]`
  checkboxes that save back into the note. The editor itself stays plain text.
- **Swipe actions in the list.** Swipe a note row from the leading edge to
  pin/unpin it, or towards the trailing edge to delete it into Recently
  Deleted (with the usual Undo), each with a haptic tick.
- **Note info sheet.** An info button in the editor opens a sheet showing the
  note's created and modified times, word count, character count, and reading
  time — computed from the text currently on screen.
- **Search that shows its work.** Searching now shows a result count and
  highlights the matched text in each row's title and preview. When the match
  is buried deeper in a note, the preview swaps to an excerpt of the matching
  line so the hit is visible.
- **Desktop keyboard shortcuts.** The two-pane layout now responds to ⌘N (new
  note), ⌘F (focus search), ⌘⌫ (delete the selected note), ⌘L (lock), and Esc
  (clear search) — using Ctrl instead of Cmd on Windows and Linux. The search
  field also gained a clear (×) button.
- **Appearance controls.** A new Appearance section in Settings adds an in-app
  Light / Dark / System theme toggle and an adjustable reading text size (with a
  live preview), both applied instantly and persisted. Long note lines now stop
  at a comfortable reading measure and stay centred on wide screens instead of
  stretching edge-to-edge.
- **Undo delete + Recently Deleted.** Deleting a note now soft-deletes it and
  shows an "Undo" snackbar instead of a confirm dialog. Deleted notes collect in
  a Recently Deleted view (reachable from a list footer) where they can be
  restored, deleted forever, or emptied; anything left is purged permanently
  after 30 days. Notes stay encrypted the entire time.
- **Pin to top.** Notes can be pinned to a "Pinned" section above the list from
  the editor toolbar or a long-press, keeping the most-used notes in reach.

## [0.3.0] - 2026-06-29

### Added
- Optional biometric / OS unlock: users can opt in to cache the vault DEK behind
  Face ID, Touch ID, Android strong biometrics, or Windows Hello without storing
  the passphrase or changing the passphrase-only unlock path. Once enabled, the
  OS authentication prompt starts automatically on each locked session.

### Fixed
- macOS biometric setup now includes the Keychain Sharing entitlement and
  development signing required to store the Touch ID-protected vault key.
- Windows and Linux release builds now compile with the biometric unlock code.

## [0.2.0] - 2026-06-25

### Added
- **Real on-device speech-to-text** via whisper.cpp on **macOS, Android, and
  iOS** — voice notes are transcribed entirely on the device, with no network,
  using a bundled quantized English model. Verified transcribing real audio on
  a physical Android device and a physical iPhone. Windows and Linux keep a
  clearly-labelled stub until their native builds land.
- whisper.cpp is vendored as a pinned git submodule and built from source for
  each platform; the Android release APK stays byte-reproducible.

### Changed
- The microphone button **inside a note** now appends the transcription to the
  open note instead of creating a new one. The home/list microphone still
  creates a new voice note.

### Fixed
- Recordings using the `WAVE_FORMAT_EXTENSIBLE` WAV header (e.g. on macOS) now
  decode correctly instead of failing transcription.
- iOS release builds no longer silently fall back to the transcription stub
  (the native FFI symbols were being removed by the linker's dead-strip).

## [0.1.0] - 2026-06-24

First public build (MVP): encrypted local-first notes (Argon2id +
XChaCha20-Poly1305, only ciphertext at rest), create/edit/search/delete with
autosave, auto-lock and lock-on-background, encrypted backup export (plaintext
export behind an explicit warning), and local voice-note recording. Fully
offline — no network, no telemetry, no accounts. On-device transcription
shipped as a clearly-labelled stub. Not yet audited.

[Unreleased]: https://github.com/rorystandley/rune/compare/v0.5.9...HEAD
[0.5.9]: https://github.com/rorystandley/rune/compare/v0.5.8...v0.5.9
[0.5.8]: https://github.com/rorystandley/rune/compare/v0.5.7...v0.5.8
[0.5.7]: https://github.com/rorystandley/rune/compare/v0.5.6...v0.5.7
[0.5.6]: https://github.com/rorystandley/rune/compare/v0.5.5...v0.5.6
[0.5.5]: https://github.com/rorystandley/rune/compare/v0.5.4...v0.5.5
[0.5.4]: https://github.com/rorystandley/rune/compare/v0.5.3...v0.5.4
[0.5.3]: https://github.com/rorystandley/rune/compare/v0.5.2...v0.5.3
[0.5.2]: https://github.com/rorystandley/rune/compare/v0.5.1...v0.5.2
[0.5.1]: https://github.com/rorystandley/rune/compare/v0.5.0...v0.5.1
[0.5.0]: https://github.com/rorystandley/rune/releases/tag/v0.5.0
[0.4.1]: https://github.com/rorystandley/rune/releases/tag/v0.4.1
[0.4.0]: https://github.com/rorystandley/rune/releases/tag/v0.4.0
[0.3.0]: https://github.com/rorystandley/rune/releases/tag/v0.3.0
[0.2.0]: https://github.com/rorystandley/rune/releases/tag/v0.2.0
[0.1.0]: https://github.com/rorystandley/rune/releases/tag/v0.1.0
