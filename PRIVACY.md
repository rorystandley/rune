# Privacy

Plain English. No lawyer-speak, no weasel words.

## The short version

- Your notes stay **on your device**.
- Your notes are **encrypted** with a passphrase only you know.
- The app makes **no network connections** of its own in normal use.
- There is **no account**, **no cloud**, **no sign-up**, **no email**.
- There is **no telemetry**, **no analytics**, **no crash reporting**, **no
  tracking**, and **no advertising** — none, not "anonymised", not "aggregated".
- We don't have your data. There is no "we". There is no server.

## What data exists, and where

| Data | Where it lives | Protected how |
|------|----------------|---------------|
| Note titles & bodies | This device only | Encrypted (XChaCha20-Poly1305) |
| Your passphrase | Only in your memory while you type it | Never stored; not recoverable |
| Encryption keys | In device RAM only while unlocked | Wiped (best effort) on lock |
| Auto-lock setting & toggles | `settings.json` on device | Stored in clear — contains no secrets |
| `ageSignalRequested` (bool) | `settings.json` on device | Stored in clear. Written only after a completed request on iOS or the Google Play build. Records only that a request was made. Stores no age bracket, bounds, birth date, declaration source, or outcome. |
| `ageSignalRequestedOn` (date, day precision `YYYY-MM-DD`) | `settings.json` on device | Stored in clear. Written only after a completed request on iOS or the Google Play build. Day precision only. Stores no age bracket, bounds, birth date, declaration source, or outcome. |
| Voice recordings | Temp folder on device | Deleted after transcription by default |
| Deleted notes | This device only, up to 30 days | Still encrypted; purged permanently after the window |
| Exports you create | Where you save them | Encrypted backup = safe; plaintext = **not** safe |

## Age request

Some platforms can show a system age-sharing prompt. Where Rune asks, it asks
once, throws the answer away, and never changes what the app does based on
age. Declining changes nothing in the app.

Nothing about age is ever stored, logged, or sent anywhere. Declining changes
nothing in the app.

- **iOS 26 and later.** After you create or unlock a vault, when iOS reports
  that this device is in a region that requires age assurance
  (`isEligibleForAgeFeatures`, iOS 26.2 and later), Rune calls Apple's
  Declared Age Range API once, with age gates 13, 16, and 18. The answer is
  discarded. Rune keeps only that it asked and the date. Below iOS 26, on
  iOS 26.0 or 26.1, or when iOS reports the device is not eligible, nothing
  is asked or recorded.
- **Google Play build (`play` flavor).** After you create or unlock a vault,
  Rune asks Google Play's Play Age Signals API once. The answer is discarded.
  Rune keeps only that it asked and the date. Rune adds no network code of
  its own; the Play library talks only to Google Play on the device. Rune
  never opens the Play Store and never prompts you to change age information.
- **F-Droid build (`fdroid` flavor, and the GitHub Release APK).** This build
  includes no Google Play libraries and makes no age request. F-Droid
  provides no age signal, and many F-Droid devices have no Google services,
  so there is nothing to ask.
- **macOS, Linux, and Windows.** No age request.

If a request fails, nothing is recorded. Once a request has completed, Rune
does not ask again on that install.

## Network

Rune contains **no networking code of its own** and requires no network
permission to create, edit, search, read, or transcribe notes. If you put this
device in airplane mode, notes still work. If Rune itself ever tries to make a
network call, that is a bug — report it.

The Google Play build includes Google's Play Age Signals library. That library
talks only to Google Play on the device when Rune asks for an age signal (see
Age request above). Notes never leave the device.

(For transparency: the **Flutter developer tooling** used to build the app has
its own usage analytics, which were turned off during development with
`flutter --disable-analytics`. That is build-time tooling, not part of the app,
and ships nothing.)

## Voice notes

- Recording happens **locally** on your device.
- Transcription happens **locally** too (see
  [docs/transcription.md](docs/transcription.md)). The macOS build uses bundled
  whisper.cpp and a bundled English model. Platforms whose native engine is not
  wired yet use a clearly-labelled stub fallback; neither path sends audio over
  the network.
- By default, the **raw audio is deleted** as soon as transcription finishes.
  You can opt to keep it.

## Deleting notes

- Deleting a note moves it to **Recently Deleted** so an accidental delete can be
  undone. It stays there — **still encrypted, never in the clear** — for 30 days,
  then is purged permanently on the next unlock.
- To remove a note immediately, open **Recently Deleted** and choose *Delete
  forever* (or *Empty* to purge everything at once).

## Exports

- **Encrypted backup**: stays encrypted, needs your passphrase to open. Safe to
  store on a USB stick or (if you choose) a cloud drive.
- **Plaintext export**: writes your notes as readable, **unencrypted** files.
  The app forces an explicit warning and confirmation first. After that, those
  files are your responsibility — anything that can read the folder (including
  OS cloud-backup features) can read your notes.

## What we ask you to understand

- **If you forget your passphrase, your notes are gone.** No reset, no recovery,
  no backdoor. This is the price of real privacy.
- Encryption protects data **at rest**. It cannot protect notes that are open on
  an unlocked, compromised device.

## Changes

This is an MVP. If the privacy posture ever changes (for example, if optional
sync is added later), it will be **opt-in**, off by default, and documented here
before it ships.
