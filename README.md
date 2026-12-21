<p align="center">
  <img src="docs/assets/icon.png" width="112" height="112" alt="OpenDive icon">
</p>

<h1 align="center">OpenDive</h1>

<p align="center"><strong>Talk to your Mac. OpenDive listens locally, understands when you have finished speaking, and operates your desktop with AI.</strong></p>

<p align="center">
  <a href="README.md">English</a> · <a href="README.zh-CN.md">简体中文</a>
</p>

<p align="center">
  <a href="https://github.com/yang-yizhe/OpenDive/stargazers">
    <img alt="GitHub stars" src="https://img.shields.io/github/stars/yang-yizhe/OpenDive?style=flat-square&label=Stars">
  </a>
  <a href="https://github.com/yang-yizhe/OpenDive/releases/latest">
    <img alt="Latest release" src="https://img.shields.io/github/v/release/yang-yizhe/OpenDive?style=flat-square&label=Release">
  </a>
  <a href="https://github.com/yang-yizhe/OpenDive/releases">
    <img alt="Downloads" src="https://img.shields.io/github/downloads/yang-yizhe/OpenDive/total?style=flat-square&label=Downloads">
  </a>
  <a href="LICENSE">
    <img alt="License: MIT" src="https://img.shields.io/badge/License-MIT-blue.svg?style=flat-square">
  </a>
  <img alt="Platform: macOS 14+, Apple Silicon" src="https://img.shields.io/badge/macOS-14%2B%20%C2%B7%20Apple%20Silicon-black.svg?style=flat-square">
  <img alt="Swift 6" src="https://img.shields.io/badge/Swift-6-orange.svg?style=flat-square">
</p>

<p align="center">
  <a href="https://github.com/yang-yizhe/OpenDive/releases/latest">
    <img alt="Download the latest OpenDive DMG" src="https://img.shields.io/badge/Download-v0.2.0-111111?style=for-the-badge&logo=apple">
  </a>
</p>

<p align="center">
  <a href="https://yang-yizhe.github.io/OpenDive/"><strong>Website & four demo videos →</strong></a>
</p>

OpenDive is a **100% native Swift 6 macOS desktop operator**. It combines a 4-layer full-duplex on-device voice pipeline, semantic end-of-turn detection, unified-coordinate desktop perception, a local fast path, fullscreen interactive screen annotation, and high-frequency cloud computer-use reasoning. No Python, Node.js, Electron, local WebSocket service, or bundled runtime is required.

> **Current release: v0.2.0.** Apple Silicon installers (`.pkg` & `.zip`) are available on the [Releases](https://github.com/yang-yizhe/OpenDive/releases/latest) page. It is ad-hoc signed and not notarized; see [Install](#install) below.

## Demos

Four short real-screen clips live on the [OpenDive website](https://yang-yizhe.github.io/OpenDive/):

- **2048, end to end** — open Edge, search 2048, open the result and play.
- **Mailbox by voice** — sign in, open inbox, read a message, ask for a summary and write a new mail.
- **Delete with an explicit yes** — select a demo file, ask OpenDive to delete it, then confirm in its safety prompt.
- **Weather across cities** — open Weather, check Shenzhen, search San Francisco and open its forecast.

## What's new in v0.2.0

- **4-layer full-duplex voice pipeline.** Local streaming **Paraformer-large-zh (CoreML INT8 ANE)** ASR emits live partial transcripts while you speak, paired with macOS hardware **VoiceProcessingIO AEC** and **reversible Ducking Barge-in** (ducks playback on speech, auto-restores on backchannels like “嗯/好/ok”, and cancels immediately on stop words or real commands).
- **Voice-Light private speculative commit gate.** Partial transcripts trigger background pre-perception and pre-inference while holding all desktop side effects and speech behind a private commit gate until Smart Turn confirms the final transcript—matching finals commit with 0 ms delay, and revised finals reuse fresh `< 1.2 s` pre-captured perception.
- **Zero macOS Speech Recognition TCC popup.** Removed the legacy `SFSpeechRecognizer` fallback and `NSSpeechRecognitionUsageDescription`; speech recognition runs locally on Apple Silicon ANE without triggering system Speech Recognition prompts.
- **Unified `captureFrame` coordinates across displays.** Fixed coordinate drift between single-window screenshots, Vision OCR, normalized `0...1` clicks, and multi-display overlays (including external displays with negative coordinate offsets).
- **Speed-first execution & interactive desktop annotation (`⌥D`).** Removed the pre-click aim box in favor of immediate execution with a brief Apple-style click ripple; added fullscreen freehand annotation (`⌥D`) with a cursor-following multi-display toolbar and parametric hand-drawn circles/arrows/shapes.
- **Silent caption-first by default.** Voice reply (TTS) now defaults to **off** (`voiceReplyEnabled = false`), skipping Kokoro model prewarm unless explicitly enabled in Settings.

## Why OpenDive

- **Built for real conversation, not push-to-talk.** Smart Turn v3.2 CoreML decides when a spoken turn is finished; short pauses such as “那个……呃……” do not cut you off.
- **Fast where it should be local.** Opening apps, scrolling, page navigation, volume, and stop words take the zero-network local fast path.
- **A real desktop operator.** OpenDive reads the accessibility tree, uses Set-of-Mark screenshots for canvas or sparse-AX windows, clicks through AX/CGEvent fallbacks, types, hotkeys, scrolls, and handles cross-app tasks.
- **Hardened against the classic “double click” failure.** An action idempotency lock, a post-action settling window, stale-action invalidation on window/popup changes, step limits, and no-progress circuit breakers work together.
- **Fast by default, thoughtful when needed.** DeepSeek calls run with thinking disabled when possible; complex or repeatedly failing steps temporarily enable reasoning and then fall back to fast mode.
- **Private by architecture.** Audio stays local. Only the current perception and your prompt are sent to the model provider you configure. API keys are stored in the macOS Keychain, never in the repository.
- **Visible while it works.** A non-activating notch/island shows state and both sides of the conversation; answers appear in a centered, non-intrusive caption panel. OpenDive never steals focus from your active app.
- **Bring your own model.** DeepSeek Official, OpenRouter, or any OpenAI-compatible endpoint. Gemini Live remains an optional, isolated provider.

## How it works

```mermaid
flowchart LR
    MIC[Microphone + VoiceProcessingIO AEC] --> VQE[LocalVQE] --> VAD[Silero VAD]
    VAD --> ASR[Paraformer-large-zh INT8 ANE streaming ASR]
    VAD --> ST[Smart Turn v3.2 CoreML]
    ASR -- partial --> SPEC[Voice-Light Private Speculative Branch]
    ST -- final commit --> GATE{Private Commit Gate}
    SPEC --> GATE
    GATE --> FP{Local Fast Path}
    FP -- hit --> EXE[Action Executor + Ripple / Ink]
    FP -- miss --> CUA[DeepSeek-V4.1-Flash CUA]
    CUA --> PER[AX tree + unified captureFrame vision]
    PER --> CUA
    CUA --> EXE
    EXE --> MAC[macOS desktop]
    GATE -. optional TTS .-> TTS[Kokoro TTS / Reversible Ducking]
```

| Layer | What happens |
| :--- | :--- |
| **Hearing (on-device streaming)** | macOS hardware `VoiceProcessingIO` AEC → FluidAudio LocalVQE → Silero VAD → **Paraformer-large-zh (CoreML INT8 ANE)** streaming partials + local final transcription (zero macOS Speech TCC popup). |
| **Semantic endpointing** | VAD candidate endpoint after ~150 ms of silence, then Smart Turn (16.8 MB, CPU inference). `p ≥ 0.5` finalizes; lower probabilities keep the same turn open. A bounded hold prevents waiting forever. |
| **Local fast path** | App launch/switch, URLs, scrolling, next/previous page, mute/volume and stop words run locally without a cloud round trip. |
| **Cloud CUA** | Full AX summary + latest Set-of-Mark image are sent to DeepSeek. Actions stream back as NDJSON and execute as they arrive. |
| **Guardrails** | Idempotency lock, 200 ms post-action settle window, stale-action invalidation, single-step auto-finish, and step/no-progress limits. |
| **Observability** | `~/Library/Logs/OpenDive/runtime-YYYY-MM-DD.jsonl` records Smart Turn probabilities/latencies, fast-path hits, DeepSeek TTFT, reasoning escalation, guardrail events, task stop reasons, and idle sleep. |

## Install

Requirements: **macOS 14 Sonoma or later**, **Apple Silicon (arm64)**, a working microphone, and a DeepSeek-compatible API key (or a local OpenAI-compatible endpoint).

1. Open the [latest Release](https://github.com/yang-yizhe/OpenDive/releases/latest) and download `OpenDive-v0.2.0-arm64.pkg` (installer) or `OpenDive-v0.2.0-arm64.zip`.
2. Run the `.pkg` installer, or unzip the `.zip` and drag **OpenDive** into **Applications**.
3. This community build is **ad-hoc signed and not notarized**. If Gatekeeper blocks it, right-click the app → **Open**, or allow it under **System Settings → Privacy & Security**.
4. Launch OpenDive. It is a menu-bar app: look for the sparkle/magnifying-glass icon in the menu bar.

The installer is about 9 MB. Voice models are not bundled; OpenDive downloads them on first use (see below).

### First-run checklist

1. **Grant the three permissions** in the onboarding window:
   - **Microphone** — local speech recognition.
   - **Accessibility** — AX tree reading, clicks, global emergency stop.
   - **Screen Recording** — Set-of-Mark screenshots when AX is sparse.
   - After enabling **Screen Recording**, quit and reopen OpenDive. If the permission switch appears “on” but the app still reports it missing, reset the old TCC entry with `tccutil reset ScreenCapture com.opendive.app`, re-enable it, and relaunch.
   - Use only one copy of OpenDive (the one in `/Applications`). Old builds in `build/` can confuse TCC and Spotlight.
2. **Voice models** — in the voice-model window, download the FluidAudio stack (Silero VAD, LocalVQE, Paraformer-large-zh INT8; Kokoro TTS is optional since voice reply defaults to off). Hugging Face, HF-Mirror and custom HF-compatible mirrors are supported. The Smart Turn v3.2 model (~17 MB) downloads automatically on first use.
3. **API key** — menu bar → **Settings** → choose DeepSeek Official, OpenRouter, or Custom; enter Base URL / Model ID / API Key; save to Keychain; click **Test Connection**.
4. **Start listening** — menu bar panel → **Start Voice Listening**. The default wake chord is `option+cmd+space`, but it can collide with Finder search on some macOS versions; set a different chord in **Settings → Wake shortcut** if needed. Clicking the notch/island also wakes a sleeping voice session.

> **Screen Recording permission and macOS 27:** the system may show the switch as enabled while the running app still sees the old authorization. Quit and reopen the app after granting it. The onboarding text is being improved in a future release.

## Using OpenDive

Speak naturally. Examples:

| Say | What happens |
| :--- | :--- |
| “Open Edge” / “打开 Edge 浏览器” | Local fast path launches or switches to Edge. |
| “Open https://example.com” | Local fast path opens the URL. |
| “Scroll down” / “向下滚动” | One local scroll action. |
| “Next page” / “下一页” | Local Page Down; one action, no double click. |
| “Volume up” / “Mute” | Local system volume action. |
| “Click Submit” / “点一下提交” | Perception → model action; single-step tasks auto-finish after the UI changes. |
| “Play 2048 until I say stop” / “一直玩 2048 到我说停” | Continuous loop with visual refresh; say “停” to stop. |
| “Summarize this page in one sentence” | Complex planning round with temporary reasoning, then fast follow-ups. |
| “Stop” / “停” / “停止” | Stops the current task immediately. |

**Safety and control:**
- **Double-press Esc** is a global emergency stop; it cancels the stream, releases modifiers, stops TTS and clears queued actions.
- In **Drive** mode, moving the physical mouse by >30 px while OpenDive is thinking or executing hands control back to you.
- **Dry-run** visualizes clicks instead of performing them.
- **Background** uses quieter AX actions where safe; browsers still use CGEvent for reliability.
- If OpenDive is speaking, only an explicit stop word, a clear command, or double-Esc interrupts it; ordinary ambient speech cannot self-interrupt the assistant.

**Sleep and wake:** after five minutes without voice activity (and no active background task), OpenDive releases the microphone and folds the island into the notch. Click the notch/island or press the wake shortcut to resume. Voice models stay warm, so resuming does not reload them.

## Privacy and security

OpenDive is **BYOK** and has no telemetry, analytics, account system, or bundled API keys.

- Microphone audio is processed locally by FluidAudio/CoreML. Audio frames are not sent to the model provider.
- When cloud CUA is needed, the current user instruction, recent action history, the AX summary of the active window, and (when required) the current Set-of-Mark screenshot are sent to the endpoint you configure.
- API keys live in the macOS Keychain (`service = com.opendive.app`). They are never written to `UserDefaults`, logs, or the repository.
- Privacy-blocked apps and secure text fields are excluded before AX text or screenshots are produced.
- The app runs as a non-activating panel agent; it does not request focus for the island or captions.
- See [SECURITY.md](SECURITY.md) for coordinated vulnerability disclosure.

## Models and network downloads

OpenDive downloads open models at runtime; they are not stored in this repository:

| Model | Purpose | Source |
| :--- | :--- | :--- |
| Silero VAD, LocalVQE v1.3, Paraformer-large-zh INT8 ANE, Kokoro ANE (optional) | Local full-duplex voice pipeline | FluidAudio ModelHub (`FluidInference/paraformer-large-zh-coreml`, Hugging Face / HF-Mirror / custom mirror) |
| Smart Turn v3.2 CoreML (8M parameters) | Semantic end-of-turn detection | [`aufklarer/Smart-Turn-v3.2-CoreML`](https://huggingface.co/aufklarer/Smart-Turn-v3.2-CoreML) (BSD-2-Clause) |

Smart Turn is cached at:

```text
~/Library/Application Support/OpenDive/Models/SmartTurn-v3.2/
```

The app tries `huggingface.co` and then `hf-mirror.com`; if loading fails it falls back to a fixed silence timeout instead of blocking voice.

## Build from source

Requirements: macOS 14+, Apple Silicon, Swift 6.2+ (Xcode 27 / Swift 6.4 was used for v0.1.0). XcodeGen is optional unless you regenerate the project.

```bash
# Run the 90-check self-test runner
swift build --product OpenDiveSelfTest
.build/debug/OpenDiveSelfTest

# Debug app
swift build --product OpenDive

# Build an ad-hoc signed .app and DMG
chmod +x scripts/build_dmg.sh
./scripts/build_dmg.sh

# Regenerate the Xcode project after changing project.yml
xcodegen generate
```

`scripts/build_dmg.sh` uses an Xcode archive when a working Xcode is selected and falls back to SwiftPM release packaging. Use `OPENDIVE_USE_XCODEBUILD=0` to force the SwiftPM path. The script creates `build/OpenDive.app`, the DMG in `dist/`, and removes the duplicate app by default.

Release/signing options such as `OPENDIVE_SIGN_IDENTITY`, `NOTARYTOOL_PROFILE`, and `OPENDIVE_KEEP_BUILD_APP` are documented in the script header.

## Documentation

- [Website & demo videos](https://yang-yizhe.github.io/OpenDive/)
- [User guide](docs/USER_GUIDE.md) · [用户手册（中文）](docs/USER_GUIDE.zh-CN.md)
- [Privacy](PRIVACY.md) · [隐私说明（中文）](PRIVACY.zh-CN.md)
- [Contributing](CONTRIBUTING.md) · [Security](SECURITY.md)
- [Changelog](CHANGELOG.md) · [v0.2.0 release notes](docs/releases/v0.2.0.md)
- [Third-party licenses](THIRD_PARTY_LICENSES.md)

## Known limitations (v0.2.0)

- Initial public release; expect rough edges in UI copy and edge-case websites. The app UI is Chinese-first in v0.1.0; this README and the user guides are bilingual.
- Apple Silicon only; no Intel build.
- Ad-hoc signed, not notarized: first launch may require the right-click → Open workaround.
- Screen Recording permission can require a quit/reopen, and stale TCC entries from an older binary can make the switch misleading. Use one app copy and reset the old TCC entry if needed.
- The default wake chord (`option+cmd+space`) may collide with Finder search. Set a custom chord in Settings, or wake by clicking the notch/island.
- On-device streaming ASR followed by app-name fuzzy matching can pick a similarly named installed app when the transcription is a near-miss; speak the app name clearly or use an exact name.
- Gemini Live is optional and billed by Google; the default path is the local voice cascade + DeepSeek-compatible CUA.

## License and credits

MIT — see [LICENSE](LICENSE). Third-party notices, including FluidAudio, AXorcist and Smart Turn v3.2, are in [THIRD_PARTY_LICENSES.md](THIRD_PARTY_LICENSES.md).

OpenDive is an independent project and is not affiliated with Apple, DeepSeek, Google, or the upstream open-source projects it builds on. Model names and trademarks belong to their respective owners.

If OpenDive is useful to you, a ⭐ on GitHub helps others find it.
