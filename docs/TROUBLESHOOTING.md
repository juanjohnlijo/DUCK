# Troubleshooting

DUCK writes a small log to `~/Library/Logs/DUCK/duck.log`: state changes, detected calls, and once-a-second levels during a call. It never contains audio. Most problems are visible there. Open it from Terminal with:

```bash
open -a Console ~/Library/Logs/DUCK/duck.log
```

## "DUCK can't be opened" / "Apple could not verify…"

DUCK isn't notarised. Follow [INSTALL.md › First launch](INSTALL.md#3-first-launch-gatekeeper): click **Done**, then go to **System Settings › Privacy & Security › Open Anyway**. If **Open Anyway** isn't there, try to open DUCK once more and look again. The button only shows for a while after a blocked launch.

## Music doesn't duck at all

1. **Permission.** Go to System Settings › Privacy & Security › **Screen & System Audio Recording** and make sure DUCK is on. The dashboard shows a red notice and an OFF tag in the Access tab when it isn't. After an update you must allow it again.
2. **Is the call detected?** The status pill should say LISTENING or DUCKING during a call. If it stays on STANDBY, see the next section.
3. **Mode.** In *When they speak* mode, DUCK only ducks while the other person talks. Try *Whole call* to confirm the audio path works.
4. **Same browser.** If your music and the call are in the same browser, the music is part of the call's audio and can't be ducked separately. Play music in another app.

## The call isn't detected

- **The app is enabled?** Check Dashboard › Apps. The app must be on, with detection set to *Automatic*.
- **Web calls** (Instagram, Meet, WhatsApp Web…) need DUCK allowed under **Privacy & Security › Automation › your browser**. If you denied it, turn it on there.
- **Firefox** can't be checked. Use **Start call mode** from the menu.
- **Microphone muted in the call app?** Some apps release the microphone when you mute, which looks like the call ended. DUCK waits 2.5 s before ending a call, but a long mute may end it. Unmute, or use Start call mode.
- The log line `Detect: mic: …` lists which apps are using the microphone right now.

## It ducks when it shouldn't

- Lower **Sensitivity** on the Tuning tab if a noisy line triggers it.
- Raise **Minimum speech** so short sounds are ignored.
- DUCK never uses your microphone for detection, so your own voice shouldn't trigger it. If it does, your voice is probably coming back through the call (echo from the other side). Ask them to use headphones.

## Music comes back too fast or too slowly

On the Tuning tab:
- **Silence delay** sets how long DUCK waits after they stop talking.
- **Release · fade up** sets how long the fade back takes.
- **Attack · fade down** sets how fast the music goes down.

## Short audio gap when connecting headphones

Changing the output device mid-call rebuilds the audio route. A brief gap is expected.

## Launch at login doesn't work

DUCK must be in `/Applications` (or `~/Applications`) for macOS to register it. Check **System Settings › General › Login Items & Extensions**.

## High CPU

With the dashboard window open during a call, the live meters cost about 15–20 % CPU on an M1. Close the window. The menu bar keeps working. If CPU stays high with no call, please open an issue with your `duck.log`.

## If DUCK crashes or is force-quit during a call

macOS removes DUCK's audio taps when the app exits, so music plays normally again. Just reopen DUCK. This is covered by `tests/system.sh` (kill -9 mid-call, then relaunch).

## Reset everything

Quit DUCK, then:

```bash
rm -rf ~/Library/Application\ Support/DUCK
```

To reset the audio permission, which makes macOS ask again on the next launch:

```bash
tccutil reset AudioCapture com.duck.app
```
