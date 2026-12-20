# Permissions and privacy

DUCK runs entirely on your Mac. It has no network code, no analytics, no accounts and no update checks. The only time it opens the internet is when *you* click the Instagram link in the About tab, which opens your browser.

## What DUCK accesses

| What | Permission | How it's used | Stored? |
|---|---|---|---|
| Other apps' audio output (music, videos, …) | System Audio Recording | Routed through DUCK in memory so its volume can be lowered, then played to your speakers | **No** |
| The calling app's audio output (the other person) | System Audio Recording | Analysed in 10 ms frames for voice-band level and pitch, to tell when they're speaking | **No.** Each frame becomes a few numbers and is discarded |
| Which apps are using the microphone | None (public CoreAudio information) | To notice that a call has started | No |
| Browser tab addresses | Automation (per browser) | Read only while that browser is using the microphone, to tell a call site from other mic use | No |
| Your microphone | **Not used** | DUCK never opens or reads the microphone | — |

## What DUCK stores

- `~/Library/Application Support/DUCK/settings.json`: your settings and app list, plus which apps DUCK has verified.
- `~/Library/Logs/DUCK/duck.log`: a capped (1 MB) log of state changes. It records app names, bundle IDs and the browser name when a call is detected, plus once-a-second levels during a call: voice level in dB, music volume in percent. No audio and no URLs are logged.

## Why "System Audio Recording"?

macOS has no API for changing one app's volume. The only supported way is a **Process Tap**, and macOS puts every process tap behind the System Audio Recording permission, even when nothing is recorded. DUCK uses taps to:
1. take your music's audio, play it back quieter, and
2. listen to the call app's output to hear when the other person speaks.

The audio flows through memory for a few milliseconds and is never written anywhere.

## Removing access

You can turn either permission off at any time in **System Settings › Privacy & Security**. DUCK keeps running, but it can't lower volume without System Audio Recording, and it shows a notice saying so.
