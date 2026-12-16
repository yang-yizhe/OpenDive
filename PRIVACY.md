# Privacy

OpenDive is a local-first, bring-your-own-key macOS app. This page explains what stays on your Mac and what is sent to a model provider you choose.

## What stays local

- **Microphone audio** is processed on-device by FluidAudio/CoreML (LocalVQE, Silero VAD, Smart Turn, SenseVoice). Raw audio is not sent to the OpenDive project or to the model provider.
- **API keys** are stored in the macOS Keychain (`service = com.opendive.app`). They are not stored in `UserDefaults`, source code, logs, or release artifacts.
- **Runtime diagnostics** are written locally to `~/Library/Logs/OpenDive/runtime-YYYY-MM-DD.jsonl`. They can include commands and action summaries and are not uploaded automatically.
- **App preferences** are stored in `UserDefaults` for `com.opendive.app`. Downloaded models live under `~/Library/Application Support/` and the FluidAudio model cache; the Smart Turn model is stored at `~/Library/Application Support/OpenDive/Models/SmartTurn-v3.2/`.
- OpenDive has **no account system, analytics, telemetry, or crash-reporting service** that sends data to the project.

## What is sent to a model provider

When OpenDive needs cloud computer-use reasoning, it sends a request to the provider you configured (DeepSeek, OpenRouter, or your custom endpoint). That request can include:

- your current spoken instruction;
- recent action history and task state;
- an accessibility summary of the active window;
- a screenshot of the active window when visual grounding is needed;
- the model ID and request settings.

The provider's own privacy policy and data-retention terms apply. Do not use OpenDive on screens or accounts you do not want sent to that provider.

Gemini Live is an optional provider. When selected, its audio/text/session data is handled by Google under your Gemini API terms. The default voice cascade does not use Gemini.

## Privacy protections in the app

- Known password managers are blocklisted before AX text or screenshots are read.
- Secure text fields (`AXSecureTextField`) are redacted.
- Screenshots are only included in the latest request; older screenshots are not retained in the conversation history sent to the model.
- Captions show the user transcript and the assistant's final visible answer, not hidden chain-of-thought.

## Deletion

Quit the app and remove:

- `/Applications/OpenDive.app`
- `~/Library/Application Support/OpenDive/` (Smart Turn cache)
- App preferences: `defaults delete com.opendive.app` (or remove the app's defaults plist)
- `~/Library/Logs/OpenDive/` (local diagnostics)
- Keychain entries under service `com.opendive.app`
- Optional: FluidAudio model caches under `~/Library/Application Support/FluidAudio/` and `~/.cache/fluidaudio/`, if no other app uses them.

## Network access

OpenDive uses the network for:

- downloading voice models (FluidAudio ModelHub and the Smart Turn model);
- the cloud reasoning endpoint you configure;
- optional Gemini Live when you enable it.

There is no usage reporting endpoint operated by the OpenDive project.

## Contact

For privacy questions, open a public GitHub issue without including personal data, API keys, or private screenshots. See [SECURITY.md](SECURITY.md) for vulnerability reporting.
