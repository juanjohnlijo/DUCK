# DUCK v1.0.0

**Smart music ducking for uninterrupted conversations.** DUCK is a free, open-source macOS menu bar app that lowers your music while the other person on a call is talking, and brings it back when they stop.

## Highlights

- Ducks only while **they** speak. Your own voice never triggers it: DUCK listens to the call's output, never your microphone.
- Works with **any music player**: Spotify, Apple Music, YouTube Music, VLC, Mornye and the rest.
- Detects calls in **Instagram, WhatsApp, Discord, Telegram, Messenger, Zoom, Google Meet, Microsoft Teams, Slack and Signal**, plus apps and websites you add. **Start call mode** covers everything else.
- Smooth, adjustable fades. Tune sensitivity, attack, release and silence delay.
- Private: on-device only, with no network access and no recording.
- Universal app for Apple Silicon and Intel. Needs macOS 14.4 or later.

## Download

| File | SHA-256 |
|---|---|
| `DUCK-v1.0.0-macOS.dmg` (2.3 MB) | `d79375c00f30c7edaa27b04c4aa71c818e65ddc80c24c5094432952b3deddfe2` |

## Install

1. Open the DMG and drag **DUCK** onto **Applications**.
2. Open DUCK. macOS blocks it the first time, because this release is **not notarised by Apple** (that needs a paid developer account). Click **Done**, then go to **System Settings › Privacy & Security › Open Anyway** and confirm.
3. Click **Allow** when DUCK asks for **System Audio Recording**.

Full instructions: [docs/INSTALL.md](INSTALL.md). Problems: [docs/TROUBLESHOOTING.md](TROUBLESHOOTING.md).

## Signing status

Ad-hoc signed only. **No Apple Developer ID and no notarisation.** The Gatekeeper warning is expected. Verify the checksum above, or build from source.

## Tested

- 39 unit tests, 19 per-app end-to-end tests and 9 system tests passed on the installed DMG build (M1, macOS 27.2.1).
- Instagram was verified with real calls during development.
- Not yet tested: real calls in the other apps, Intel hardware (the Intel slice was run under Rosetta only), and macOS versions other than 27.2.1.

Details: [docs/TESTING.md](TESTING.md).

## Known limitations

- Music in the same browser as a web call can't be ducked separately.
- Firefox web calls need Start call mode.
- FaceTime support is experimental. Skype was discontinued by Microsoft.
- macOS asks for audio permission again after each update (unsigned builds).

Built by Juan, [@juan_jjl_](https://www.instagram.com/juan_jjl_/). Licensed under Apache-2.0.
