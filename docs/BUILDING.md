# Building DUCK

## Requirements

- macOS 14.4 or later
- Xcode Command Line Tools: `xcode-select --install`. Full Xcode works too.
- Rust (stable, edition 2024) from <https://rustup.rs>
- For universal release builds, both Rust targets:
  ```bash
  rustup target add aarch64-apple-darwin x86_64-apple-darwin
  ```

There's no Xcode project and no package manager step. The Swift app is compiled directly with `swiftc`. The Rust core is a static library linked through a C header (`core/include/duck_core.h`).

## Development build

```bash
./build.sh            # → build/DUCK.app (host architecture, ad-hoc signed)
open build/DUCK.app
./build.sh install    # also copies to /Applications and launches it
./build.sh debug      # unoptimised Swift build with debug info
```

Launch at login only works from `/Applications` (or `~/Applications`).

## Release build and DMG

```bash
./release.sh
```

It produces:
- `dist/DUCK.app`: universal (arm64 + x86_64), stripped, ad-hoc signed
- `dist/DUCK-v<version>-macOS.dmg`: compressed, with an Applications shortcut and a styled window
- `dist/DUCK-v<version>-macOS.dmg.sha256`

The version comes from `CFBundleShortVersionString` in `Info.plist`. The development build in `build/` is not touched.

The script asks Finder to lay out the DMG window, so the first run may ask you to allow your terminal to control Finder. If you refuse, the DMG still works, just without the custom layout.

## Tests

```bash
cd core && cargo test --release     # 39 unit tests: speech detector, envelope, detection rules, settings
./tests/apps.sh                     # per-app end-to-end detection + ducking (~4 min)
./tests/system.sh                   # own-voice rejection, call isolation, app switching,
                                    # persistence, crash recovery, CPU/memory (~3 min)
DUCK_APP=/Applications/DUCK.app ./tests/system.sh   # run against an installed copy
```

The end-to-end tests play quiet test tones and speech, and need **System Audio Recording** permission for the build under test. Each new ad-hoc build asks again. They use a throwaway settings folder, so your own settings aren't touched.

### Testing hooks

These are read only from environment variables at launch. Normal use never sets them.

| Variable | Effect |
|---|---|
| `DUCK_TEST_FAKE_APP=<pid>=<bundle-id>[=nomic][,…]` | Makes a process look like a given app, capturing the mic unless `nomic` |
| `DUCK_TEST_CALL_PID=<pid>` | Treats a process as the call |
| `DUCK_TEST_MANUAL=<app-id>` | Starts call mode for an app |
| `DUCK_SETTINGS_DIR=<dir>` / `DUCK_LOG_DIR=<dir>` | Separate settings and log folders |
| `DUCK_SNAPSHOT=<dir>` | Renders every screen to PNG and exits (`DUCK_SNAPSHOT_PERMISSION=denied\|authorized` forces the permission state) |

## Regenerating artwork

```bash
swift tools/make-icon.swift app && iconutil -c icns app/AppIcon.iconset -o app/AppIcon.icns && rm -rf app/AppIcon.iconset
swift tools/make-dmg-background.swift /tmp/background.png   # release.sh does this automatically
```

## Signing

DUCK is deliberately ad-hoc signed (`codesign --sign -`), so it builds and runs without an Apple Developer account. If you have a Developer ID and want to distribute a notarised fork, sign with your identity and the hardened runtime, then notarise with `notarytool`. The project doesn't require it.
