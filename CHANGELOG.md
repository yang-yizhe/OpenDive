# Changelog

All notable changes to OpenDive are documented here. Dates use the project's local release date.

## [0.2.0] — 2026-12-21

Full-duplex voice pipeline, coordinate unification, interactive desktop annotation, and refreshed app icon.

### Added

- **4-layer full-duplex voice pipeline**:
  - Local streaming **Paraformer-large-zh (CoreML INT8 ANE)** ASR (`FluidInference/paraformer-large-zh-coreml`) via FluidAudio for live partial transcripts and fast on-device final transcription.
  - **Voice-Light private speculative commit gate**: speculative pre-perception and pre-inference hold all side effects and TTS until Smart Turn confirms `finalTranscript`, promoting matching finals with 0 ms delay and reusing fresh `< 1.2 s` pre-captured perception on revisions.
  - macOS hardware **VoiceProcessingIO AEC** (`setVoiceProcessingEnabled(true)`) + **reversible Ducking Barge-in** (`VoiceBackchannelMatcher` restores volume on backchannels like “嗯/好/ok”, while stop words and real commands interrupt immediately).
- **Fullscreen interactive desktop annotation (`⌥D`)**: freehand screen annotation with a cursor-following multi-display floating toolbar and parametric hand-drawn circles, arrows, and shapes (`OverlayInkEngine`).
- **Unified `captureFrame` coordinate model**: consistent coordinate mapping across single-window screenshots, Vision OCR, normalized `0...1` clicks, and multi-display overlays (including negative-origin secondary monitors).
- Updated app icon (`Resources/AppIcon.icns`, `docs/assets/icon.png`).

### Changed

- Voice reply (TTS) now defaults to **off** (`voiceReplyEnabled = false`), skipping Kokoro model prewarm unless enabled in Settings.
- Removed the blocking pre-click aim box in Drive mode in favor of immediate execution with a brief Apple-style click ripple.
- Startup now prewarms the local voice pipeline in the background so the first spoken command responds without cold-start stalls.

### Fixed

- Completely removed `AppleSpeechASRService` fallback and `NSSpeechRecognitionUsageDescription` so macOS never triggers the system Speech Recognition TCC popup.
- Reverted dropdown/popup unioning in `ScreenCaptureDiffMonitor` so screenshots always match the exact single-window `captureFrame`.
- Fixed normalized `0...1` `click` and `draw_hint` coordinate mapping mismatches across displays.

## [0.1.0] — 2026-12-16

Initial public open-source release.

### Added

- Native Swift 6 macOS app with an on-device voice cascade: FluidAudio LocalVQE, Silero VAD, SenseVoice ASR and Kokoro/Pocket TTS.
- Smart Turn v3.2 CoreML semantic endpointing (16.8 MB, CPU inference, automatic download, fixed-silence fallback).
- DeepSeek-compatible cloud CUA with streaming NDJSON actions.
- Local fast path for app launch/switch, URLs, scrolling, previous/next page, volume/mute and stop words.
- Four desktop-automation guardrails: action idempotency lock, 200 ms post-action settle window, stale-action invalidation on window/popup changes, and single-step auto-finish; step/time/no-progress limits remain as safety budgets.
- Layer 3 reasoning escalation for complex multi-step tasks and repeated no-progress/failure; fast mode resumes afterwards.
- Non-activating notch/island and centered answer captions; user transcript and final assistant answer are visible without stealing focus.
- Double-Esc emergency stop, physical mouse takeover, local safety confirmation rules and privacy blocking.
- BYOK providers: DeepSeek Official, OpenRouter, custom OpenAI-compatible endpoints; optional Gemini Live provider.
- Runtime diagnostics JSONL (`~/Library/Logs/OpenDive/runtime-YYYY-MM-DD.jsonl`).
- 90-check self-test runner and XcodeGen project specification.
- Bilingual project website with four demo videos, plus an expanded bilingual user guide with 9 app screenshots.

### Changed

- Removed the legacy local sidecar voice approach; the app is a single pure-Swift process.
- Voice endpoints now use semantic Smart Turn decisions instead of a fixed long silence timeout.
- Added adaptive wake/sleep behavior: after five minutes without voice and no active task, the microphone is released and the island folds; models remain warm for fast resume.

### Known limitations in 0.1.0

- Apple Silicon only; ad-hoc signed, not notarized.
- The UI is Chinese-first; README and guides are bilingual.
- Screen Recording can require a quit/reopen after granting permission; stale TCC entries from an older build can make the switch misleading.
- The default wake shortcut (`option+cmd+space`) can collide with Finder search; set a custom chord in Settings.
- Some custom-drawn apps and websites may not expose reliable accessibility controls.
