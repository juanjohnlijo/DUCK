# Installing DUCK

## Requirements

- macOS **14.4 Sonoma or later**
- Any Apple Silicon or Intel Mac. The app is universal.
- About 5 MB of disk space

## 1. Download

From the project's **Releases** page, download:

- `DUCK-v1.0.0-macOS.dmg`
- `DUCK-v1.0.0-macOS.dmg.sha256` (optional, for checking the download)

### Optional: verify the download

In Terminal, in the folder you downloaded to:

```bash
shasum -a 256 -c DUCK-v1.0.0-macOS.dmg.sha256
```

It should print `DUCK-v1.0.0-macOS.dmg: OK`. You can also compare by eye:

```bash
shasum -a 256 DUCK-v1.0.0-macOS.dmg
```

Check the output against the checksum published in the release notes.

## 2. Install

1. Double-click the DMG. A window titled **DUCK 1.0.0** opens.
2. Drag **DUCK** onto the **Applications** folder in that window. If macOS asks, choose **Replace**.
3. Eject the DMG: click ⏏ next to "DUCK 1.0.0" in Finder's sidebar, or drag the disk to the Trash.

## 3. First launch (Gatekeeper)

DUCK is free and open source. It is **not signed with an Apple Developer ID and not notarised**, so macOS can't confirm who made it and blocks the first launch. This is expected.

On macOS 15 and later (tested on macOS 27):

1. Open **DUCK** from Applications. macOS says it "could not verify 'DUCK' is free of malware". Click **Done**. Don't click Move to Trash.
2. Open **System Settings › Privacy & Security**.
3. Scroll down to the **Security** section. You'll see *"DUCK" was blocked to protect your Mac* with an **Open Anyway** button. Click it.
   - The button only appears for about an hour after the blocked launch. If you don't see it, open DUCK once more, then check again.
4. Confirm with your password or Touch ID, then click **Open**.

On macOS 14 Sonoma you can instead Control-click (right-click) DUCK in Applications, choose **Open**, then **Open** again.

You only do this once per version.

### Advanced alternative

If you've verified the checksum and trust the build, you can remove the download quarantine flag in Terminal:

```bash
xattr -dr com.apple.quarantine /Applications/DUCK.app
```

Only do this for software you have verified. It skips the Gatekeeper check for this app.

## 4. Permissions

| Permission | When it's asked | Why |
|---|---|---|
| **System Audio Recording** | On first launch | **Required.** Lets DUCK route other apps' audio through itself to lower it, and listen to the call's output to hear the other person. Nothing is recorded. |
| **Automation › your browser** | The first time a browser uses your mic | Optional. Lets DUCK read tab addresses, only while that browser is using the microphone, to tell an Instagram or Meet call from other mic use. Without it, use Start call mode for web calls. |

If you clicked **Don't Allow** by mistake, macOS won't ask again. Turn DUCK on under **System Settings › Privacy & Security › Screen & System Audio Recording**. DUCK's Access tab has a button that takes you there.

DUCK never needs microphone access. It only checks *whether* an app is using the mic, never what the mic hears.

## 5. Launch at login (optional)

Turn on **Launch at login** in DUCK's dashboard. DUCK then appears under **System Settings › General › Login Items & Extensions**.

## Updating

1. Quit DUCK: menu bar icon › Quit.
2. Install the new DMG the same way, choosing **Replace**.
3. Repeat the Gatekeeper step for the new version.
4. Allow **System Audio Recording** again. Each unsigned build counts as a new app to macOS.

Your settings carry over. They're stored in `~/Library/Application Support/DUCK/`.

## Uninstalling

1. Quit DUCK, and turn off Launch at login first if you enabled it.
2. Move `/Applications/DUCK.app` to the Trash.
3. Optionally delete its settings and log:
   ```bash
   rm -rf ~/Library/Application\ Support/DUCK ~/Library/Logs/DUCK
   ```
4. Optionally remove DUCK from **Privacy & Security › Screen & System Audio Recording**.
