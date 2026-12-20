# Changelog

All notable changes to DUCK are documented here. The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and DUCK uses [Semantic Versioning](https://semver.org/).

## [1.0.0] - 2026-12-20

First public release.

### Added
- Speech-based ducking: music lowers while the other person on the call talks, and returns when they stop. Detection uses the call app's output only, never your microphone.
- Whole-call mode, and manual Duck now / Restore / Resume auto controls.
- Calling apps: Instagram (app and web), WhatsApp, Discord, Telegram, Messenger, Zoom, Google Meet, Microsoft Teams, Slack, Signal. FaceTime is experimental; Skype is marked as discontinued. Custom apps and websites can be added.
- Per-app settings: enable/disable, automatic or manual-only detection, ducking mode, duck level. Apps get a VERIFIED tag once DUCK hears a real call from them on your Mac.
- Start call mode for apps or browsers that can't be detected (e.g. Firefox).
- Tuning: duck level, sensitivity, minimum speech, silence delay, attack and release.
- Menu bar panel, dashboard (Overview, Apps, Tuning, Access, About), launch at login.
- About tab with version (read from the app bundle) and credits.
- Universal app (Apple Silicon + Intel) and a drag-to-install DMG.

### Fixed (found during release testing)
- Steady low-frequency noise (rumble, traffic, noisy lines) could be mistaken for speech. The detector now uses a minimum-statistics noise floor and a pitch-periodicity check.
- CPU use with the dashboard open during a call dropped from ~31 % to ~15–18 % on an M1 (no more full-window redraws for the pulse, level meter and slider shadow).
- The System Audio Recording prompt now appears on first launch instead of during the first call.
- When the permission has been denied, the Access tab now explains how to turn it on and links to System Settings. ("Request access" can't re-ask after a denial.)
- Release builds no longer contain local file paths.
- DMG window labels are readable.

### Known limitations
- Not notarised: macOS asks you to approve the first launch (see docs/INSTALL.md), and asks for audio permission again after each update.
- Music in the same browser as a web call can't be ducked separately.
- Firefox web calls need Start call mode.
- FaceTime support is experimental.

[1.0.0]: ../../releases/tag/v1.0.0
