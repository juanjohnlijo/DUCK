# Contributing to DUCK

Thanks for helping. DUCK is small on purpose: a menu bar utility that should stay light, private and honest about what macOS allows.

## Ways to help

- **Real-call reports.** Most apps are pipeline-tested but haven't been confirmed in a real call. If DUCK shows **VERIFIED** for an app on your Mac, or fails with one, open an issue with the app, its version, your macOS version and the relevant part of `~/Library/Logs/DUCK/duck.log`.
- **Bug reports.** Include your macOS version, Mac model, what you expected, what happened, and the log. The log never contains audio, but check it before posting: it lists app names.
- **Pull requests.** Fixes, new calling-app rules, docs.

## Ground rules

1. **No fake features.** Don't claim an app or capability works unless it does. If macOS restricts something, say so in the UI and the docs, and offer the closest real alternative.
2. **Privacy.** No network code, analytics or audio storage. Audio may only pass through memory.
3. **Real-time safety.** Code in the audio IO path (`core/src/dsp.rs`, the IO block in `TapEngine.swift`) must not allocate, lock or log.
4. **Keep it light.** Watch idle CPU and memory. `tests/system.sh` measures both.

## Development setup

See [docs/BUILDING.md](docs/BUILDING.md). In short:

```bash
rustup target add aarch64-apple-darwin x86_64-apple-darwin
./build.sh && open build/DUCK.app
```

## Before opening a pull request

```bash
cd core && cargo test --release && cd ..
./build.sh
./tests/apps.sh      # if you touched detection, taps or the app catalog
./tests/system.sh    # if you touched audio, settings or the UI loop
```

Every new ad-hoc build asks for System Audio Recording again before the end-to-end tests can duck.

## Adding a calling app

1. Add an entry to `CATALOG` in `core/src/detect.rs`: bundle IDs of the process that **captures the mic and plays the call audio** (often a helper process), plus web hosts and paths if it has a web client.
2. Pick an honest `Support` level: `Automatic`, `Experimental` or `Discontinued`.
3. Add unit tests next to the existing ones (positive and negative URL/bundle cases).
4. Add a case to `tests/apps.sh`.
5. Update the app table in `README.md`.

## Code style

- Rust: `cargo fmt`, no `unsafe` outside the FFI layer, tests for every behaviour change in the DSP.
- Swift: follow the existing structure (model in `AppModel`, views in `Views.swift` / `AppsView.swift`, shared components in `Components.swift`).
- Comments explain *why*, especially wherever macOS behaviour forced a choice.

## License

By contributing, you agree that your contributions are licensed under the [Apache License 2.0](LICENSE).
