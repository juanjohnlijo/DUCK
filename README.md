<p align="center"><img src="docs/images/icon.png" width="128" alt="DUCK icon"></p>

<h1 align="center">DUCK</h1>

<p align="center"><b>Smart music ducking for uninterrupted conversations.</b><br>
A tiny macOS menu bar app that lowers your music while the other person on a call is talking, and brings it back the moment they stop.</p>

<p align="center">
macOS 14.4+ · Apple Silicon &amp; Intel (universal) · Open source (Apache-2.0) · Free, no account
</p>

---

You're listening to music. A friend calls on Instagram. With DUCK running, the music dips under their voice whenever they speak and comes back up between sentences. You don't pause anything and you don't touch the volume.

<p align="center">
<img src="docs/images/menu.png" width="300" alt="DUCK menu bar panel">
&nbsp;&nbsp;
<img src="docs/images/dash-overview.png" width="300" alt="DUCK dashboard">
</p>

## Features

- **Ducks when they speak.** DUCK listens to the call's own output, not your microphone, so your voice never triggers it.
- **Restores when they pause.** A configurable hold time keeps the music from pumping between words.
- **Ignores noise.** Background hum, fans, rumble and keyboard clicks don't count as speech. A pitch check (periodicity) and an adaptive noise floor tell them apart.
- **Works with any music player.** Spotify, Apple Music, YouTube Music in another browser, VLC, Mornye and anything else that plays sound. DUCK works at the system audio level, with no per-player plug-ins.
- **Leaves the call alone.** Only non-call audio is lowered.
- **Supports many calling apps.** Instagram, WhatsApp, Discord, Telegram, Messenger, Zoom, Google Meet, Microsoft Teams, Slack and Signal, plus any app or website you add. FaceTime is experimental (see [the app list](#calling-apps)).
- **Start call mode.** Starts ducking by hand for any app DUCK can't detect.
- **Smooth fades.** Attack and release are adjustable, and fades ramp in decibels so they sound even.
- **Configurable.** Duck level, sensitivity, attack, release, silence delay and minimum speech length. Duck level and mode can also be set per app. You can also duck the whole call instead of only while they speak.
- **Launch at login, menu bar first.** No Dock icon. About 0.4 % CPU when idle.
- **Private.** Everything runs on your Mac. Audio is never recorded, saved or sent anywhere. See [Privacy](docs/PRIVACY.md).

## Install

1. Download **`DUCK-v1.0.0-macOS.dmg`** from the [Releases](../../releases) page.
2. Open the DMG and drag **DUCK** onto **Applications**.
3. Eject the DMG and open DUCK from Applications.
4. **macOS will block the first launch**, because DUCK isn't notarised (see below). Click **Done**. Go to **System Settings › Privacy & Security**, scroll down, click **Open Anyway** next to DUCK, confirm with your password or Touch ID, then click **Open**.
5. When DUCK asks for **System Audio Recording**, click **Allow**. DUCK can't change any volume without it.

DUCK appears in the menu bar. Make a call and play some music.

Full guide, with checksum verification and updating: [docs/INSTALL.md](docs/INSTALL.md).

### Why macOS warns you

DUCK is a free community project. It is **not signed with an Apple Developer ID and not notarised by Apple**, because that requires a paid Apple Developer account. The app is *ad-hoc* signed, which keeps the bundle intact but doesn't identify a developer. So macOS shows "Apple could not verify 'DUCK' is free of malware…" on the first launch.

That warning means Apple hasn't scanned this build. It doesn't mean anything was found. You can check what you downloaded:
- Compare the DMG's SHA-256 with the one published on the release.
- Or build DUCK yourself from this source (see [docs/BUILDING.md](docs/BUILDING.md)).

## Requirements

| | |
|---|---|
| macOS | **14.4 Sonoma or later**. DUCK uses CoreAudio Process Taps, added in macOS 14.2. |
| Mac | Apple Silicon (native) or Intel (native slice in the universal app) |
| Permissions | System Audio Recording (required). Automation for your browser (only for calls on websites) |

What's actually been tested is listed in the [testing report](docs/TESTING.md). In short: an M1 MacBook Pro on macOS 27.2.1. The Intel slice was started under Rosetta but hasn't been tested on Intel hardware.

## How it works

macOS has no public per-app volume control, so DUCK uses what macOS does offer:

| Need | What macOS offers | What DUCK does |
|---|---|---|
| Lower other apps, not the call | **Process Taps** (macOS 14.2+) | A tap takes every app's audio *except the call app and DUCK*, mutes the original, and plays it back through DUCK's gain envelope. |
| Hear the other person, not you | The call app's output is a separate stream from the mic | A **listen-only tap of the call app's output** feeds the speech detector. Your microphone is never read. |
| Know a call is happening | No "in a call" API | CoreAudio reports which processes are capturing the microphone. If an enabled calling app captures it, or a browser does with a calling site open, that's a call. Reels, videos and music never capture the mic. |
| Never store audio | — | Samples pass straight through in memory. Each 10 ms frame becomes a few numbers (level, noise floor, periodicity). Nothing is written to disk. |

The speech detector (Rust, `core/src/dsp.rs`) uses voice-band filtering (250–3500 Hz), a minimum-statistics noise floor, a pitch-periodicity check, a syllable-modulation check, and minimum-speech and silence-hold timers.

## Calling apps

Choose apps in **Dashboard › Apps**. For each app you can:
- turn it on or off, or remove it
- set detection to Automatic or Manual only
- force *when they speak* or *whole call* ducking
- set its own duck level

You can also add any `.app`, or any website such as `meet.jit.si`.

| App | Detection | Status in v1.0.0 |
|---|---|---|
| Instagram (app and web) | Automatic | **Verified in real calls** (during development) |
| WhatsApp, Discord, Telegram, Messenger, Zoom, Microsoft Teams, Slack, Signal | Automatic | Detection-and-ducking pipeline tested per app; not yet confirmed in a real call |
| Google Meet | Automatic (web) | URL rules and Start call mode tested |
| FaceTime | **Experimental** | Calls run in the system service `avconferenced`. DUCK detects it, but tapping a system service may not work |
| Skype | **Discontinued** | Microsoft shut Skype down in May 2025 |
| Custom app or site | Automatic | Pipeline tested |

The first time DUCK actually hears the other person in a call from an app, that app gets a **VERIFIED** tag on your Mac.

## Known limits

- **Same-browser music.** A browser plays all its tabs' audio through one process. If YouTube Music plays in the same browser as the call, macOS can't separate the two, so that music isn't ducked. Play music in another app or another browser.
- **Firefox** doesn't let other apps read its tabs, so web calls in Firefox need **Start call mode**.
- **FaceTime and iPhone calls on the Mac** are experimental (see above).
- **Switching output device mid-call** (for example, connecting AirPods) rebuilds the audio route, with a short gap.
- **macOS asks for permission again after an update.** With ad-hoc signing, each build has a new identity, so after installing a new version you need to allow System Audio Recording again.
- **CPU during a call** was measured at about 15–20 % on an M1 *with the dashboard window open*. Most of that is the live meters redrawing. In-call CPU with the window closed hasn't been measured yet. Idle is about 0.4 %.

## Troubleshooting

See [docs/TROUBLESHOOTING.md](docs/TROUBLESHOOTING.md). The two most common fixes:
- **"Music doesn't duck."** Check System Settings › Privacy & Security › Screen & System Audio Recording and make sure DUCK is on.
- **"Web calls aren't detected."** Allow DUCK under System Settings › Privacy & Security › Automation for your browser, or use Start call mode.

DUCK keeps a small log at `~/Library/Logs/DUCK/duck.log`. It holds state changes only, never audio.

## Build from source

```bash
./build.sh            # development build: build/DUCK.app
./build.sh install    # build, copy to /Applications, launch
./release.sh          # universal release build + DMG in dist/
```

You need Xcode Command Line Tools and Rust. Details: [docs/BUILDING.md](docs/BUILDING.md).

## Project layout

```
core/            Rust: speech detection, gain envelope, call-detection rules, settings (+ unit tests)
app/Sources/     Swift/SwiftUI: CoreAudio taps, call detector, menu bar UI, dashboard
tests/           End-to-end tests (per calling app, and system level)
tools/           Icon and DMG background generators
build.sh         Development build
release.sh       Universal release build + DMG
```

## Contributing

Bug reports and pull requests are welcome. See [CONTRIBUTING.md](CONTRIBUTING.md). Real-call reports are especially useful: "DUCK verified WhatsApp on my Mac" helps everyone.

## License

[Apache License 2.0](LICENSE). Built by Juan, [@juan_jjl_](https://www.instagram.com/juan_jjl_/).

DUCK isn't affiliated with Instagram, Meta, Apple or any app named here. App names are used only to describe compatibility.
