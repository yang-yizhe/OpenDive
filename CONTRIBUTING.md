# Contributing to OpenDive

Thanks for helping improve OpenDive. This project is a native Swift 6 macOS app, so please keep contributions native: no Python runtime, no Node.js/Electron shell, and no local sidecar service.

## Development setup

- macOS 14+ on Apple Silicon.
- Swift 6.2+ (the v0.1.0 build used Xcode 27 / Swift 6.4).
- Optional: Xcode and XcodeGen for regenerating `OpenDive.xcodeproj` from `project.yml`.

```bash
swift build --product OpenDiveSelfTest
.build/debug/OpenDiveSelfTest
```

The self-test runner is a zero-dependency Swift executable (`Tests/OpenDiveTests`). It covers action parsing, safety rules, AX perception, voice pipeline helpers, platform geometry and the orchestration guardrails. Please add or update a test for behavior changes.

`./scripts/build_dmg.sh` builds the release app and DMG. Force the SwiftPM path with `OPENDIVE_USE_XCODEBUILD=0` if Xcode archive is unavailable.

## Please do not commit

- API keys, tokens, certificates, `.env` files, Keychain exports or personal settings.
- Downloaded voice models or caches (`.build/`, `.cache/`, `build/`, `dist/`).
- Logs, screenshots containing private data, or local TCC/permission state.
- Real user screenshots in examples/tests.

Tests may use clearly fake values such as `sk-test-key` for a local loopback server; never use a real key in a test fixture.

## Pull requests

- Keep the change focused and explain the user-visible effect.
- Keep `README.md` and `README.zh-CN.md` in sync when changing supported features or setup steps.
- Keep [PRIVACY.md](PRIVACY.md) accurate when data flows change.
- Preserve the non-activating overlay behavior, the stop-word/double-Esc safety paths, and the no-Python architecture.
- If a change alters model downloads or permissions, update the user guide and troubleshooting sections.
- Security issues should follow [SECURITY.md](SECURITY.md), not a public PR with exploit details.

## Code map

- `App/` — app model, settings, menu-bar UI, orchestrator.
- `Core/` — models, protocols, security, telemetry, diagnostics.
- `Modules/VoiceReflex/` — FluidAudio voice pipeline and Smart Turn model.
- `Modules/Perception/` — AX tree, diffing, screenshots/OCR/Set-of-Mark.
- `Modules/Brain/` — DeepSeek streaming brain and prompt construction.
- `Modules/Executor/` — action executor, input posters, safety guard, app catalog.
- `Modules/Overlay/` — island, captions and non-activating panels.
- `Modules/LiveSession/` and `Modules/GeminiLive/` — optional cloud Live provider.

By contributing, you agree that your contribution is licensed under the MIT License in [LICENSE](LICENSE).
