# DUCK v1.0.0: testing report

Date: 2026-12-20. Everything below was actually run. Anything not run is listed under **Not tested**. Nothing in this report is projected or assumed.

## Test environment

| | |
|---|---|
| Machine | MacBook Pro 13" (M1, 2020), 8 GB RAM |
| macOS | 27.2.1 (build 26B131) |
| Toolchain | Apple Swift 6.4.2, rustc 1.100.1 |
| Build under test | `DUCK-v1.0.0-macOS.dmg` (SHA-256 `d79375c00f30c7edaa27b04c4aa71c818e65ddc80c24c5094432952b3deddfe2`), installed to /Applications by dragging from the mounted DMG, launched through the Gatekeeper "Open Anyway" flow |
| Second Mac / separate user account | **Not available.** All tests ran on one Mac, in the developer's user account |

## Summary

| Suite | Result | Run against |
|---|---|---|
| Rust unit tests (`cargo test`) | **39 / 39 passed** | arm64, and again as x86_64 (under Rosetta) |
| Per-app end-to-end (`tests/apps.sh`) | **19 / 19 passed** | /Applications/DUCK.app installed from the DMG |
| System-level (`tests/system.sh`) | **9 / 9 passed** | /Applications/DUCK.app installed from the DMG |
| DMG install, done as a user | **Passed** | Quarantined copy of the DMG |
| Manual UI checks by a person | **Passed** (items below) | Installed app |

The first runs of `tests/system.sh` failed in several places. The failures were real bugs or harness bugs; all were fixed, and the final run is the one reported here. See **Bugs found and fixed**.

## Core audio

| Test | How | Result |
|---|---|---|
| Ducks when the other person speaks | unit `speech_ducks_then_restores`; e2e: call stream with macOS speech, music at 100 % → 20 % | ✅ |
| Restores when they stop | same tests: back to 100 % after hold + release | ✅ |
| Own voice doesn't trigger | e2e: speech played by a *non-call* app (stands in for you or a podcast) during an active call → music stayed 100 %. DUCK never opens the microphone, by design | ✅ (simulated; no physical mic test) |
| Silence | unit `silence_keeps_music_at_full_volume` | ✅ |
| Rapid turn-taking | unit `rapid_turn_taking_does_not_pump`: 400 ms talk / 300 ms pause, music stays down, no pumping | ✅ |
| Talk resumes mid-fade | unit `speech_during_release_reducks_immediately` | ✅ |
| Background noise | units: steady voice-band noise, white noise, pink/rumble noise, low-frequency hum, keyboard clicks → no duck. `speech_over_background_noise_is_still_detected` | ✅ |
| Smooth transitions | unit `gain_changes_are_smooth`: every sample step ≤ the configured ramp (no clicks); attack timing within spec | ✅ |
| All tuning options | units for sensitivity, attack, hold (silence delay), release, minimum speech (incl. 0), duck level 0 % / 100 %, whole-call mode, manual duck / restore overrides | ✅ |
| Call audio not affected | e2e: while they spoke, DUCK's music tap (everything *except* the call) heard pure silence for 5.1 s, so the call never passed through the ducker | ✅ |
| Music players | e2e with two different playback stacks: `afplay` (AudioToolbox) and an AVFoundation player. Both ducked to 20 % | ✅ (see Not tested) |

## Calling apps (installed DMG build)

`tests/apps.sh` makes a real playing process look like each app to DUCK (`DUCK_TEST_FAKE_APP`). DUCK's real detection, taps and ducking then run end to end.

| Case | Result |
|---|---|
| Instagram app, WhatsApp, Discord (helper process), Telegram, Messenger, Zoom, Microsoft Teams, FaceTime (avconferenced), Skype, Slack, Signal, custom app | ✅ detected + ducked (12/12) |
| Google Meet via Start call mode in a browser; Zoom via Start call mode | ✅ (2/2) |
| Must NOT trigger: Zoom playing without mic; Spotify with mic; Zoom disabled; WhatsApp set to manual only; Discord not on the list | ✅ no call (5/5) |
| Switching apps: a Zoom call ends, then a Discord call starts | ✅ both detected in order, both ducked, both marked verified |
| Unsupported apps | Firefox has no tab access (Start call mode tested instead); Skype is labelled Discontinued; FaceTime labelled Experimental | ✅ shown honestly in the UI |

## Interface and settings

| Test | How | Result |
|---|---|---|
| Every screen renders (menu, Overview, Apps, Tuning, Access, About) | snapshot renderer, arm64 and x86_64 | ✅ |
| About tab: version | Shows `VERSION 1.0.0 (2)`, read from the bundle | ✅ (checked by a person) |
| About tab: Instagram link | Clicked in the installed app → browser opened instagram.com/juan_jjl_ | ✅ (checked by a person) |
| Launch at login | Turned on in the installed app → DUCK listed in Login Items; `launch_at_login: true` saved | ✅ (checked by a person) |
| Settings persist after restart | e2e: duck level 37 %, sensitivity 80 %, attack 250 ms, whole-call mode and a custom website app all survive a restart | ✅ |
| Settings survive an upgrade | The developer's existing settings (Instagram + Meet) were kept when installing v1.0.0 over the dev build | ✅ |
| Permission-denied UI | rendered with the denied state: red notice + FIX in the menu, OFF + "Open settings" in Access | ✅ |

## Permissions and reliability

| Test | How | Result |
|---|---|---|
| System Audio Recording, granted | Prompt appeared on first launch; after Allow, ducking works | ✅ |
| System Audio Recording, denied | A person clicked "Don't Allow": DUCK kept running, still detected the call, changed no audio, logged `permission=denied` / `Engine not started`, used 6.6 % CPU, didn't crash | ✅ |
| Restart | many restarts across the suites | ✅ |
| Crash recovery | `kill -9` during an active duck: the system output device was unchanged, no DUCK device left behind, and DUCK came back up and ducked again on relaunch | ✅ |
| Crashes | No DUCK crash reports in ~/Library/Logs/DiagnosticReports during the whole test session | ✅ |
| CPU / memory (installed build) | Idle: **0.4 % CPU**, 96 MB. During a call with the dashboard open: **18.3 %** (15.2 % in a separate run). Memory didn't grow over 20 s of ducking (−20 MB) | ✅ measured (see limits) |

## DMG

| Step | Result |
|---|---|
| `hdiutil verify` | checksum VALID; format UDZO (compressed); 2.3 MB |
| Contents | `DUCK.app`, `Applications → /Applications` symlink, hidden background and volume icon |
| Window | Opens as "DUCK 1.0.0": DUCK on the left, Applications on the right, arrow, "Drag DUCK into Applications" and a Gatekeeper hint. Screenshot-checked |
| Signature | `codesign --verify --strict`: valid, ad-hoc. `spctl`: rejected (expected: not notarised) |
| Drag to Applications | Done in Finder. The installed copy is byte-identical to the DMG's |
| Eject | ✅ |
| First launch | Blocked by Gatekeeper → System Settings › Privacy & Security › **Open Anyway** → Open → System Audio Recording prompt → Allow. Done by a person, twice (two builds) |
| Launch from /Applications, not the dev folder | ✅ process path `/Applications/DUCK.app/Contents/MacOS/DUCK` |
| Full suites on the installed app | ✅ (above) |

## Architectures

| Architecture | Status |
|---|---|
| Apple Silicon (arm64) | **Native, fully tested** on M1 |
| Intel (x86_64) | Universal binary includes a native Intel slice. **Tested only under Rosetta on Apple Silicon**: it launches, renders every screen, and the x86_64 Rust core passes all 39 unit tests. Audio ducking on a real Intel Mac has **not** been tested |
| macOS versions | Built for macOS 14.4+. **Only macOS 27.2.1 was tested** |

## Bugs found and fixed during release testing

1. **Low-frequency background noise was detected as speech** (rumble, traffic, noisy lines). Fix: a minimum-statistics noise floor, plus a pitch-periodicity check, so voiced speech scores high and noise scores low. Covered by new tests.
2. **High CPU during calls with the dashboard open (~31 %).** Three causes: a `repeatForever` pulse animation, a 32-view animated level meter, and a blurred shadow, together forcing full-window redraws ~20×/s. Fixed with a stepped blink, a single-Canvas meter and a flat halo. Now ~15–18 %.
3. **The permission prompt appeared only during the first call.** It now appears on first launch.
4. **With permission denied, "Request access" did nothing.** macOS never re-asks after a denial, so the Access tab now shows an explanation and an "Open settings" button.
5. **Denied permission wasn't logged.** Now logged.
6. **The release binary contained local file paths** (from the Rust dependencies). Paths are now remapped at build time.
7. **DMG icon labels were unreadable** (Finder draws them in dark text on the dark background). Switched to a light background.
8. Test-harness fixes: a probe that couldn't see private audio objects, a CPU sampler, state leaking between test cases, and multi-app faking.

## Not tested (limitations of this test pass)

- **A real call on v1.0.0.** Instagram was verified with real calls during development (before fixes 1–2). The speech detector has changed since then (the periodicity check). Its tests use macOS synthesized speech, not real call audio. **Recommendation: make one real Instagram call on v1.0.0 before announcing the release.**
- **Real calls in WhatsApp, Discord, Telegram, Messenger, Zoom, Meet, Teams, Slack and Signal.** Detection and ducking are pipeline-tested per app (above), but no real call was made in those apps.
- **Named music players** (Spotify, Apple Music, YouTube Music, VLC, Mornye). They weren't played during this pass. DUCK works below the player level, and two different playback stacks were tested.
- **Clicking every control** in the dashboard. The screen-control tool couldn't see DUCK's windows. The logic behind the controls (overrides, call mode, tuning, app list) is covered by unit and end-to-end tests. People clicked the About link and the Launch at login switch.
- **In-call CPU with the dashboard closed.**
- **A clean install on a second Mac or a fresh user account.**
- **Intel hardware, and macOS 14 / 15 / 26.**
