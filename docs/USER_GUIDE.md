# OpenDive User Guide (v0.1.0)

OpenDive is a macOS menu-bar voice assistant that operates your desktop. You speak naturally; OpenDive transcribes your voice locally, works out what you want, and uses the macOS accessibility tree and, when needed, on-screen vision to click, type, scroll and open things. You bring your own API key for cloud reasoning; the voice pipeline runs on your Mac.

This guide covers everything a personal user needs: installation, the permission flow, voice models, provider and API setup, every button and setting in the app, how to talk to OpenDive, safety, privacy, uninstall, troubleshooting and FAQ.

> **UI language:** the v0.1.0 interface is Chinese-first, and a few technical labels are shown in English. In this guide, the exact label you will see is shown in **bold**, with an English gloss where useful — for example **设置** (Settings), **开启语音监听** (Start Voice Listening), **暂停监听** (Pause Listening), **运行模式** (Execution Mode), **保存到钥匙串** (Save to Keychain), **测试连接** (Test Connection). The screenshots are from the Chinese UI. Chinese guide: [USER_GUIDE.zh-CN.md](USER_GUIDE.zh-CN.md).

## Contents

1. [Quick start](#1-quick-start)
2. [Requirements](#2-requirements)
3. [Install and first launch](#3-install-and-first-launch)
4. [Onboarding and permissions](#4-onboarding-and-permissions)
5. [Voice models](#5-voice-models)
6. [Which API you need](#6-which-api-you-need)
7. [Set up a model provider](#7-set-up-a-model-provider)
8. [Listening, wake, and stop](#8-listening-wake-and-stop)
9. [Execution modes](#9-execution-modes)
10. [Talking to OpenDive](#10-talking-to-opendive)
11. [Island, captions, and focus](#11-island-captions-and-focus)
12. [Menu bar panel](#12-menu-bar-panel)
13. [Settings reference](#13-settings-reference)
14. [Diagnostics and logs](#14-diagnostics-and-logs)
15. [Safety](#15-safety)
16. [Privacy and storage](#16-privacy-and-storage)
17. [Uninstall and reset](#17-uninstall-and-reset)
18. [Troubleshooting](#18-troubleshooting)
19. [FAQ](#19-faq)
20. [Known limitations (v0.1.0)](#20-known-limitations-v010)
21. [Getting help](#21-getting-help)

## 1. Quick start

If you have about ten minutes and a DeepSeek-compatible API key, this is the whole setup:

1. Install [OpenDive-v0.1.0-arm64.dmg](#3-install-and-first-launch) into **Applications** and launch it from there.
2. In the **权限引导** (Permissions Guide) window, grant **麦克风** (Microphone), **辅助功能** (Accessibility) and **录屏权限** (Screen Recording). After enabling Screen Recording, quit OpenDive completely and reopen it. See [section 4](#4-onboarding-and-permissions).
3. If the **语音模型下载** (Voice Model Download) window opens, click **开始 / 继续下载** (Start / Continue Download) and wait for all four models. See [section 5](#5-voice-models).
4. Click the menu bar icon → **设置** (Settings). Choose **DeepSeek Official** (the default), paste your API key, click **保存到钥匙串** (Save to Keychain), then click **测试连接** (Test Connection). See [section 7](#7-set-up-a-model-provider).
5. Click the menu bar icon → **开启语音监听** (Start Voice Listening). Then speak, for example "打开 Edge" or "点一下提交". See [section 8](#8-listening-wake-and-stop) and [section 10](#10-talking-to-opendive).
6. Remember the three ways to stop: say "停", click **停止** (Stop) or the red stop button on the island, or press Esc twice. See [section 15](#15-safety).

The rest of this guide explains every control, so you can skip around as needed.

## 2. Requirements

- **macOS 14 Sonoma or later.**
- **Apple Silicon Mac (arm64).** There is no Intel build in v0.1.0.
- **A working microphone** for voice commands.
- **Network access** for the first voice-model download and for cloud reasoning. The voice pipeline itself (VAD, endpointing, ASR, TTS) runs locally after the models are downloaded.
- **One model provider:** a DeepSeek Official API key (default), an OpenRouter API key, or any OpenAI-compatible endpoint. A local endpoint such as Ollama or vLLM can be used without an API key. You do not need all of them; one working provider is enough.
- **Gemini API key (optional):** only if you set **主引擎** (Main Engine) to **Gemini Live**. The default DeepSeek voice cascade does not require Gemini.

The app installer is about 24 MB. The first-run voice-model download is about 671 MB, plus the Smart Turn model (about 17 MB), which downloads automatically. The app is a native Mac app; it does not need Python or Node.js installed.

## 3. Install and first launch

1. Open the [latest release](https://github.com/yang-yizhe/OpenDive/releases/latest) and download `OpenDive-v0.1.0-arm64.dmg`.
2. Open the DMG and drag **OpenDive** into **Applications**.
3. Launch OpenDive from `/Applications`. It is a menu-bar app with a sparkle/magnifying-glass icon; it does not appear in the Dock. Click the icon in the menu bar to open its panel.
4. v0.1.0 is ad-hoc signed and not notarized. If macOS blocks the first launch, right-click the app → **Open**, or allow it in **System Settings → Privacy & Security**. This is a one-time Gatekeeper step for this build.
5. Keep only one copy of OpenDive — the one in `/Applications`. A second copy in `build/` or a backup folder can create a second menu bar icon, confuse Spotlight, and make permission entries appear inconsistent.

On launch, OpenDive opens the permissions guide if onboarding is not complete **or** any of the three permissions is missing. Once onboarding is complete and permissions are granted, it opens the voice-model window if the local models are not ready. After that, the app lives in the menu bar. Closing its windows does not quit it; use **退出** (Quit) in the menu bar panel or the footer of Settings.

If you only want to reopen a window later:

- Permissions guide: menu bar icon → **权限引导** (Permissions Guide), or Settings → **打开权限引导** (Open Permissions Guide).
- Voice models: menu bar icon → **模型** (Models), or Settings → **管理 / 下载语音模型** (Manage / Download Voice Models).
- Diagnostics: menu bar icon → **诊断** (Diagnostics), or Settings → **打开诊断面板** (Open Diagnostics Panel).

## 4. Onboarding and permissions

OpenDive needs three macOS permissions. The **权限引导** (Permissions Guide) window (titled **OpenDive 权限引导**) shows one row for each permission. The status re-checks every second.

![OpenDive permissions onboarding window with all three permissions granted](assets/manual/onboarding-permissions.png)

*The permissions guide with all three permissions granted. Before granting, each row shows **授权** (Grant) instead of **重新检查** (Re-check).*

### 4.1 What each control does

| Control | What it does |
| :--- | :--- |
| **授权** (Grant) | Only shown while a permission is not granted. Asks macOS for that permission. Microphone shows the standard system consent prompt; Accessibility and Screen Recording trigger the system prompt for their privacy panes. If you previously denied the permission, no new prompt may appear — use **前往系统设置** instead. |
| **重新检查** (Re-check) | Shown once a permission is granted. Re-reads the current status immediately. The window also checks automatically every second. |
| **前往系统设置** (Open System Settings) | Opens the matching pane in System Settings: Privacy & Security → Microphone, Accessibility, or Screen Recording. Turn on the switch for OpenDive there, then return to this window. |
| **进入 OpenDive** (Enter OpenDive) | Enabled only when all three permissions show **已授权** (Granted). Click it (or press Return) to finish onboarding. If the voice models are incomplete, the **语音模型下载** window opens next. |
| Status pill and banner | Show **待授权** (Waiting for permission) / **全部就绪** (All ready), and whether all three permissions are in place. |

The onboarding window can be closed with its close button; the app stays in the menu bar. When any permission is missing, the menu bar panel shows **还有系统权限未授予，语音与操控暂不可用** (System permissions are missing; voice and control are unavailable) with a **去授权** (Grant Permissions) button that reopens this window.

### 4.2 The three permissions

| Permission | Why OpenDive needs it | What to do after granting |
| :--- | :--- | :--- |
| **麦克风** (Microphone) | Local speech recognition and full-duplex listening. Without it, **开启语音监听** cannot start. | Allow the system prompt. The row should change to **已授权**. No restart is normally needed. |
| **辅助功能** (Accessibility) | Read the accessibility (AX) tree, simulate clicks, keyboard and mouse input, and detect the double-Esc emergency stop. | If the system prompt does not appear, turn on OpenDive under **System Settings → Privacy & Security → Accessibility**. Click **重新检查**. |
| **录屏权限** (Screen Recording) | Capture the active window for on-screen vision when the accessibility tree is sparse (canvas apps, games, video), when the model asks for a fresh look, or after repeated no-change rounds. | Quit OpenDive completely and reopen it after enabling this permission. macOS may show the switch as on while the running process still sees the old denial. When the app reopens, the row should show **已授权**. |

Other points to know:

- Screen captures are on demand, not a continuous recording. They are taken for the active window when visual grounding is needed. See [section 16](#16-privacy-and-storage).
- Without **辅助功能**, OpenDive cannot read or control other apps and cannot reliably detect the double-Esc emergency stop.
- If a permission is revoked later, the permissions guide reopens at the next launch, and **开启语音监听** opens it again when you try to start.

### 4.3 After granting

When all three rows show **已授权**, click **进入 OpenDive**. If the voice models are not downloaded, the **语音模型下载** window opens; complete it as described in [section 5](#5-voice-models). Then click the menu bar icon → **开启语音监听**.

You can reopen the permissions guide at any time from the menu bar panel (**权限引导**) or Settings (**打开权限引导**). Reopening it does not erase your onboarding state.

### 4.4 Permission troubleshooting

If a switch is on in System Settings but OpenDive still shows **未授权**:

1. Quit every running OpenDive instance (including any copy outside `/Applications`). Confirm that only `/Applications/OpenDive.app` remains.
2. Reset the old permission entries for this app. Open Terminal and run:

   ```bash
   tccutil reset Accessibility com.opendive.app
   tccutil reset ScreenCapture com.opendive.app
   ```

   If the Microphone entry is also stuck, you can reset it the same way:

   ```bash
   tccutil reset Microphone com.opendive.app
   ```

3. Reopen OpenDive from `/Applications`, grant each permission again in the permissions guide or in System Settings, and click **重新检查**.
4. After enabling **录屏权限**, quit and reopen OpenDive once more. Confirm that the **录屏权限** row shows **已授权** before starting voice listening.

If the problem remains, make sure you are not launching a second copy from a DMG, a build folder, or a backup. Delete extra copies and retry. When macOS has stored decisions for a different copy of the app, the switches in System Settings can look right while the running copy is still denied.

## 5. Voice models

OpenDive downloads its speech models on first use instead of bundling them in the DMG. The **语音模型下载** (Voice Model Download) window opens automatically after onboarding when the models are incomplete. You can also open it from the menu bar panel (**模型**) or Settings (**模型权重来源 → 管理 / 下载语音模型**).

![OpenDive voice model download window with all models ready](assets/manual/voice-models.png)

*The voice-model window with all models cached. In a fresh install, each row shows **等待下载** (Waiting to download) until the download starts.*

### 5.1 What gets downloaded

The window shows about **671 MB** total for the four FluidAudio models, plus the separate Smart Turn model (about 17 MB), which is downloaded automatically.

| Model | Approx. size | What it does |
| :--- | :--- | :--- |
| Silero VAD | 2 MB | 256 ms frame-level voice detection for natural end-of-turn detection and barge-in triggering. |
| LocalVQE 回声消除 (echo cancellation) | 19 MB | 16 ms real-time acoustic echo cancellation, noise reduction and dereverb, using the local TTS playback as a reference. |
| SenseVoice 中英混合 ASR | 320 MB | On-device speech recognition for Chinese and English (int8 ANE encoder). |
| Kokoro 中文语音合成 (Chinese TTS) | 330 MB | Kokoro ANE Chinese speech for short feedback such as "好的" / "停了" / "请确认". |
| Smart Turn v3.2 CoreML (downloaded separately, about 17 MB) | — | Semantic end-of-turn model. It is downloaded in the background at launch and ensured when voice listening starts. It is cached at `~/Library/Application Support/OpenDive/Models/SmartTurn-v3.2/`. If it cannot be downloaded or loaded, OpenDive falls back to a fixed silence timeout instead of blocking voice. |

Audio is processed on-device with these models; raw audio is not uploaded to your model provider. Cloud reasoning still needs network access.

### 5.2 Download sources

Use **下载源** (Download Source) in the model window, or **模型权重来源 → 模型来源** in Settings; both edit the same setting.

- **HuggingFace 官方** — the official Hugging Face host (default).
- **HF-Mirror 国内镜像** — the HF-Mirror mirror.
- **自定义 HF 兼容镜像** — a Hugging Face-compatible mirror you run or trust. When selected, a **镜像地址** (Mirror URL) field appears; it must be an `http://` or `https://` URL.

ModelScope is not a download source: FluidAudio's weights are not hosted there. The window shows a note saying that HF-Mirror and custom HF-compatible sources are used instead.

### 5.3 Controls in the model window

| Control | What it does |
| :--- | :--- |
| **下载源** (Download Source) | Chooses where to download from. The choice is saved and shared with Settings. |
| **镜像地址** (Mirror URL) | Appears only for **自定义 HF 兼容镜像**. Enter the base URL of your mirror. |
| **重新检查** (Re-check) | Re-scans the local caches and refreshes the status of each model. Disabled while a download is running. |
| **开始 / 继续下载** (Start / Continue Download) | Downloads all missing models, resuming partial downloads. While running it shows a spinner and **下载中…** (Downloading…), and is disabled. When everything is cached, it becomes **模型已就绪** (Models Ready) and is disabled. |
| **关闭** (Close) / **完成** (Done) | Closes the window. The button becomes **完成** when all models are cached. Otherwise it is **关闭** and responds to Esc. |
| Model rows | Each row shows the model name, approximate size, a description, and its status: **等待下载** (Waiting to download), a percentage with a progress bar while downloading, or **已就绪** (Ready) with a checkmark. |
| Status pill and phase line | The pill shows **待下载** (Needs download) or **已就绪** (Ready). The phase line shows the current download phase and overall percentage. |
| Error box | Shows a concrete error message if a download fails or a cache fails its integrity check. |

Downloads support resuming and SHA-256 verification. If a download is interrupted, click **开始 / 继续下载** to resume. If a cache file fails the integrity check, delete the affected cache and download again; switching the download source is also worth trying.

### 5.4 Cache locations

- FluidAudio voice models: `~/Library/Application Support/FluidAudio/Models` and `~/.cache/fluidaudio/Models` (the model window shows both roots).
- Smart Turn v3.2: `~/Library/Application Support/OpenDive/Models/SmartTurn-v3.2/`.

The app manages these caches; there is no separate "manage models" screen beyond the model window. If the models are incomplete, clicking **开启语音监听** opens the model window instead of starting voice capture. With **主引擎 = Gemini Live**, the live audio and reasoning session is provided by Google; the local voice models are what the default DeepSeek cascade uses.

## 6. Which API you need

You need **one** working reasoning provider. The default and simplest choice is a **DeepSeek Official** API key. All provider settings are bring-your-own-key (BYOK): requests go directly from your Mac to the endpoint you configure, and you pay that provider directly.

| API / resource | Required? | When to use it |
| :--- | :--- | :--- |
| **DeepSeek Official API key** | Recommended default | **主引擎 = DeepSeek 主力**, **服务商预设 = DeepSeek Official**. Base URL `https://api.deepseek.com/v1`, default model `deepseek-v4.1-flash-1214`. |
| **OpenRouter API key** | Alternative | If you want to pay through OpenRouter or use its hosted DeepSeek model. Base URL `https://openrouter.ai/api/v1`, default model `deepseek/deepseek-v4.1-flash-1214`. The model ID is editable. |
| **OpenAI-compatible endpoint** (Ollama, vLLM, another service) | Alternative | If you run a local or self-hosted model, or use another OpenAI-compatible API. Base URL default `http://localhost:11434/v1`, default model `qwen2.5:7b`. The API key can be empty for a local endpoint. |
| **Gemini API key** | Optional | Only if you set **主引擎 = Gemini Live**. It is separate from the DeepSeek provider and is billed by Google. |
| **Voice model downloads** | Required once for the default voice cascade | Downloaded from Hugging Face / HF-Mirror in the model window. These are local model files, not API keys, and need no account. |

You do not need all of these. One provider is enough; the app does not ask for OpenRouter and DeepSeek keys at the same time. If you use a local endpoint, the cloud reasoning quality depends on the model you run there. The **测试连接** button verifies that the endpoint is reachable and returns a completion; it does not guarantee that a custom model follows OpenDive's action format well.

## 7. Set up a model provider

Open **设置** (Settings) from the menu bar panel. The window is titled **OpenDive 设置** and is scrollable.

![OpenDive Settings: inference engine and model provider](assets/manual/settings-provider.png)

*Settings, top: **推理引擎** (Inference Engine) with the **主引擎** picker and wake shortcut, then **模型服务商** (Model Provider) with the preset, Base URL, Model ID, API key and Test Connection controls.*

### 7.1 Provider presets and endpoints

1. Under **推理引擎**, leave **主引擎** on **DeepSeek 主力** (the default). The **模型服务商** section appears.
2. Choose **服务商预设** (Provider Preset): **DeepSeek Official**, **OpenRouter**, or **Custom OpenAI-Compatible**.
3. Selecting a preset fills its default **Base URL** and **Model ID**. You can edit both fields.
4. Paste your API key and click **保存到钥匙串**.
5. Click **测试连接** and wait for the result. A successful test shows **连接测试通过** (Connection test passed); a failure shows a concrete reason.
6. Start voice listening from the menu bar panel.

| Preset (as shown) | Default Base URL | Default Model ID | API key |
| :--- | :--- | :--- | :--- |
| **DeepSeek Official** | `https://api.deepseek.com/v1` | `deepseek-v4.1-flash-1214` | Required |
| **OpenRouter** | `https://openrouter.ai/api/v1` | `deepseek/deepseek-v4.1-flash-1214` | Required |
| **Custom OpenAI-Compatible** | `http://localhost:11434/v1` | `qwen2.5:7b` | Optional; local Ollama/vLLM can leave it empty |

Useful details:

- **恢复默认端点** (Restore Default Endpoint) resets **Base URL** and **Model ID** to the current preset's defaults. It does not change or delete your API key.
- **Base URL** accepts either a root such as `https://host/v1` or a full `.../chat/completions` URL. If you enter the root, OpenDive appends `/chat/completions`. Only `http://` and `https://` are accepted.
- **Model ID** is required. If your account offers a different model, enter that model's ID. The default model IDs above are what v0.1.0 fills in for each preset.
- For local Ollama: start Ollama, select **Custom OpenAI-Compatible**, keep the default Base URL if Ollama runs locally on port 11434, set **Model ID** to a model you have pulled (the default placeholder is `qwen2.5:7b`), leave **API Key** empty, and click **测试连接**. For vLLM or another server, use that server's OpenAI-compatible base URL.
- The endpoint must implement the OpenAI-compatible chat completions API. OpenDive requests `stream: true`; a regular complete JSON response is also accepted, but an endpoint that returns no token fails the test with a stream-related message. See [section 18](#18-troubleshooting).

### 7.2 API key handling and Test Connection

- The **API Key** field is masked by default. Use the eye button to show or hide it. The field for the selected preset is loaded from the Keychain when you open Settings or change the preset.
- Click **保存到钥匙串** to store the key in the macOS login Keychain. Saving an empty field deletes the saved key for that provider. The message under the field tells you whether a key is saved; for a custom endpoint it also reminds you that an empty key is allowed.
- Each preset has its own Keychain entry. The service is `com.opendive.app`; the account is the provider ID (`deepseek`, `openrouter` or `custom`). Keys are not stored in `UserDefaults`, logs or the repository.
- **测试连接** uses the values currently in the Base URL, Model ID and API Key fields. It sends a tiny streaming request (up to 5 tokens) and reports either **连接测试通过** with the measured TTFT, provider and model, or **连接测试失败** with a reason.
- The test does **not** save the key. Click **保存到钥匙串** first if you want the key available to voice listening.
- The test times out after about 25 seconds. A timeout usually means the network, proxy, or local server is unreachable. A 401/403 message means authentication failed — check the key, the preset and the Base URL. If the endpoint is reachable but returns no token at all, it may not support `stream: true` or may return an empty stream.
- After the connection test passes, start listening from the menu bar. The success banner also shows the model and provider it used.

### 7.3 Gemini Live (optional)

**Gemini Live** is an optional second **主引擎**. It uses Google's Gemini Live API with its own API key and Google billing. It does not replace the local voice cascade unless you select it as the main engine. The default DeepSeek path does not use Gemini.

To use it:

1. In **设置 → 推理引擎 → 主引擎**, choose **Gemini Live**. The **模型服务商** section is replaced by the **Gemini Live** section.
2. Enter a Gemini API key and click **保存到钥匙串**; then click **测试 WebSocket 握手** (Test WebSocket Handshake). The test saves the key first and reports success with a latency or a failure message.
3. Choose a model, or enter a **自定义模型 ID**; optionally set a WebSocket proxy URL, thinking strength and idle disconnect time.
4. Use the same wake shortcut or **开启语音监听** to start a live session.

The model picker offers `gemini-4-live` (default), `gemini-3.8-live` and `gemini-2.5-flash-native-audio-latest`. If you type a **自定义模型 ID**, it overrides the picker. **思考强度** defaults to **最低延迟（MINIMAL）**; **空闲自动断开** defaults to 3 minutes (adjustable 1–30 minutes).

Gemini Live sessions are billed by Google. The settings note explains that continuous audio/video streaming is billed as a real-time session and that the default idle disconnect avoids keeping a session open after you stop speaking or finish a task. If the handshake reports that prepaid credits are depleted, that is a Google account/billing issue; top up in Google AI Studio or switch back to **DeepSeek 主力**. See [section 13.3](#133-gemini-live) for every Gemini control.

## 8. Listening, wake, and stop

### 8.1 Start and pause listening

Typical flow:

1. Click the menu bar icon and choose **开启语音监听** (Start Voice Listening). If permissions are incomplete, the permissions guide opens; if the voice models are incomplete, the model window opens.
2. While listening, the button changes to **暂停监听** (Pause Listening). The menu bar icon changes to a waveform, the island appears at the top of the screen, and the status pill shows **监听中** (Listening).
3. Click **暂停监听** to stop listening. This also stops any task in progress, releases the microphone and returns the state to **空闲** (Idle). Click **开启语音监听** again to resume.

While a task is running, you can also say a new instruction or use the island controls described in [section 11](#11-island-captions-and-focus).

### 8.2 Wake shortcut

- The default wake shortcut is `option+cmd+space`. You can change it in **设置 → 推理引擎 → 唤醒快捷键** (Wake Shortcut).
- Use `+` to join modifiers and one non-modifier key, for example `ctrl+option+shift+space`. Modifiers accept `cmd`/`command`, `option`/`opt`/`alt`, `ctrl`/`control` and `shift`; the main key can be a letter, a number, `space`, `return`/`enter`, `tab`, `escape`, an arrow key, `pageup`/`pagedown`, `home`/`end`, `f1`–`f12`, and so on. A shortcut without a non-modifier main key (for example just `cmd+option`) is not valid. If the string cannot be parsed, the wake shortcut simply will not fire — it does not show an inline error.
- OpenDive listens for the chord globally without consuming it. Avoid a chord your other apps or macOS already use. On some macOS versions the default `option+cmd+space` also opens Finder search; if that happens, choose another chord (for example `ctrl+option+shift+space`) or click the notch/island.
- The same wake shortcut is used for **DeepSeek 主力** and **Gemini Live**.
- When a DeepSeek voice session is asleep (see below), pressing the wake shortcut wakes it. Clicking the notch/island area also wakes it.

### 8.3 Automatic sleep

For the default DeepSeek engine, after **five minutes** without voice activity and with no active task, execution or pending confirmation, OpenDive releases the microphone and folds the island into the notch. The status message explains that the session is asleep; the voice models stay loaded. To resume:

- press the wake shortcut, or
- click the notch/island area, or
- click the menu bar icon → **开启语音监听**.

The idle sleep timer resets whenever there is voice activity or a task is running. With **Gemini Live**, the separate **空闲自动断开** setting controls how long the WebSocket stays open (default 3 minutes).

### 8.4 Stop, emergency stop, and quit

| Action | What happens |
| :--- | :--- |
| **停止** (Stop) in the menu bar panel, or the red stop button on the island | Stops the current task, cancels the in-flight model request and silences TTS. Voice listening stays available (unless it was off); say the next instruction to continue. If the task was already finished, it sets the state to paused with the same resume hint. |
| **暂停监听** (Pause Listening) | Stops voice listening itself, releases the microphone and stops any current task. Click **开启语音监听** to start again. |
| **双击 Esc** (double-Esc) | Global emergency stop: quickly press Esc twice (within about 0.4 seconds). Cancels the stream, stops TTS, clears queued actions, releases modifier keys and pauses the task. This needs **辅助功能**. |
| Saying "停" / "停止" / "暂停" (or "stop", "pause", etc.) | Stops the current task. Stop words are matched locally and always work, even in wake-word steering mode. |
| **退出** (Quit) in the menu bar panel footer | Quits the app, stops listening and unregisters the wake shortcut. The next launch may show onboarding or the model window again if permissions or models are incomplete. |

Pressing **停止** or saying a stop word does not quit the app or pause listening. After a stop, the island/caption shows why the task ended; diagnostics keeps the last stop reason.

## 9. Execution modes

Choose a mode in the menu bar panel under **运行模式** (Execution Mode), or from the expanded island. The three buttons are **Dry-run**, **Background** and **Drive**; the current mode is highlighted in blue, and a one-line summary appears underneath. The choice is saved.

| Mode | What it does |
| :--- | :--- |
| **Drive** (default) | Performs real actions with aiming highlights and click ripples. If you physically move the mouse more than 30 px while OpenDive is thinking or executing, it hands control back to you, pauses the task and stops synthesizing speech. Say a new instruction to continue (or start listening again if you had paused it). Physical-mouse takeover is armed only in Drive mode. |
| **Dry-run** | Shows where actions would happen with highlights and annotations, but does not perform real input. Use it to inspect what OpenDive would do. No real clicks, typing, scrolling, app launches or URL opens are performed. |
| **Background** | Prefers quiet accessibility-based (AX) actions and falls back to mouse events where needed. Physical-mouse takeover is not armed in this mode. Mainstream browsers are still clicked with CGEvent because their accessibility press actions are unreliable — see the browser list below. |

Browser clicks (Chrome, Safari, Arc, Firefox, Edge, Brave and Chromium) always use CGEvent, including in Background mode, because those browsers can report success for an accessibility press without actually activating the page element. If you want to see intended actions without real input at all, use **Dry-run**.

You can switch modes while a task is running; the mode buttons show the current selection immediately. In **Drive**, after a physical-mouse takeover you do not need to press a button if listening is still on — just speak. If listening was paused or asleep, wake it first.

## 10. Talking to OpenDive

Speak normally. There is no push-to-talk button: once listening is on, OpenDive detects speech, transcribes it locally (Chinese or English) and decides how to handle it. The island transcript shows what it heard; the caption shows the assistant's final answer.

### 10.1 Natural pauses (Smart Turn)

OpenDive uses about 150 ms of trailing silence as a candidate endpoint, then runs **Smart Turn v3.2** to decide whether you have finished your thought:

- If the Smart Turn probability is 0.5 or higher, the transcript is finalized and the request is sent.
- If the probability is lower, OpenDive keeps the same utterance open and continues listening.
- There is a bounded hold (about 2.5 seconds) so it does not wait forever, and a fixed-timeout fallback if Smart Turn is unavailable.

Thinking pauses such as "帮我打开那个……呃……浏览器" can continue in the same turn instead of being cut off at "那个". Speak naturally; you do not need to press anything. Short speech may still be finalized if the model predicts you are done.

### 10.2 Local fast path

These commands run on-device without a cloud round trip:

- **Open, launch or switch to an installed app:** "打开 Edge", "切到终端", "切换到 Safari". The target must resolve to an installed app. (English prefixes such as "open" and "switch to" are also recognized.)
- **Open a web address:** "打开 https://example.com" (also `http://`, `www.` and domain-like addresses). The URL opens in your default browser.
- **Scroll vertically:** "向下滚动", "向上滚动", "scroll down", "scroll up".
- **Next / previous page:** "下一页", "上一页", "翻页" — sent as Page Down / Page Up.
- **Volume:** "调大音量", "调小音量", "静音", "取消静音" (and English equivalents). This needs a system output device that supports the volume control.
- **Stop / pause words** while a task is active.

The fast path is deliberately conservative. Commands that look like page content or multi-step instructions — for example "打开第一个链接" or "打开 Chrome 搜索 DeepSeek" — are sent to the model instead of being treated as an app name. The browser/URL examples need a network connection, but the app-launch, scrolling, page and volume actions above do not call the model provider.

### 10.3 Cloud tasks and thinking

- Simple instructions are sent to the configured provider with hidden thinking turned off in **极速直出** (Fast) mode where the provider supports it.
- Complex multi-step tasks — for example collecting content from one app and moving it to another — use thinking for the first planning round. After that, follow-up micro-actions return to fast mode.
- If the model makes no visible progress for two rounds in a row, or actions fail twice in a row, OpenDive temporarily escalates to standard thinking for a retry round.
- A single-step task finishes automatically once the action succeeds and the interface has changed; OpenDive does not ask the cloud for an extra confirmation round.
- **标准思考** (Standard) keeps thinking on for the whole task, which can be steadier for complex jobs but adds latency before the first action. **极速直出** is the default. You can choose it under **设置 → 助手回答 → 响应速度** ([section 13.4](#134-assistant-answers)).

### 10.4 Continuous tasks and voice steering

Words such as "一直", "持续", "直到我说停" or "玩到我说停" can start a **continuous task** that keeps acting until you stop it, the model finishes, or a safety budget is reached. Multi-step instructions can also run as continuous tasks. Long-running tasks are bounded: a continuous task stops after at most 300 steps or 60 minutes, and a single task after at most 40 steps or 5 minutes. The stop reason is shown in diagnostics.

During a continuous task, **改向语音** (Voice Steering) controls what can redirect it:

- **持续监听** (Continuous listening, default): ordinary speech that passes a lightweight local command check is applied as steering; stop words always work.
- **唤醒词（OpenDive）** (Wake word): only speech that starts with "OpenDive" or "小O" can steer the task; stop words still do not need the wake word. Use this in shared rooms or whenever background conversation might otherwise change the task.

### 10.5 Guardrails and confirmations

OpenDive has several layers of protection around actions:

- Every side-effecting action is checked against the previous round's action signature and the pre-action screen state. The same action on the same unchanged screen in adjacent rounds is blocked instead of repeated, and the rejection is fed back to the model so it can try a different target or finish.
- Within one round, a duplicate side-effecting action is also blocked.
- After each mutating action, OpenDive waits about 200 ms for animations to settle before doing more.
- If the active window or a popup changes while a batch is running, the remaining queued actions from that batch are discarded and OpenDive perceives the screen again.
- **Local safety rules** require your confirmation for: Cmd+Backspace (can delete files), Cmd+Return (can send mail or messages), and typing `rm -rf`, `rm -fr` or `sudo` into a terminal app (Terminal, iTerm2 or Warp). These actions pause with a confirmation request.
- When a confirmation is needed, the menu bar panel shows **本地安全规则拦截** (Blocked by local safety rule) or **需要你的确认** (Confirmation needed) with the reason and **取消** (Cancel) / **确认** (Confirm) buttons. The expanded island shows the same buttons. You can also say "确认" / "取消" while the request is pending.
- These guardrails are why "下一页" or "点一下提交" is executed once, even if the model streams several micro-actions.

The local fast-path actions in [section 10.2](#102-local-fast-path) (opening apps and URLs, scrolling, page navigation and volume) run immediately without a model round trip. Use **Dry-run** if you want to preview actions without any real input.

### 10.6 Command examples

The examples use Chinese because the interface is Chinese-first. The local fast path and stop words also accept common English phrases.

| Say | What happens |
| :--- | :--- |
| 打开 Edge / 打开 Edge 浏览器 | Launches or switches to the installed app. |
| 切到终端 | Switches to Terminal. |
| 打开 https://example.com | Opens the URL in your default browser. |
| 向下滚动 / 下一页 | Scrolls down or sends Page Down, without a cloud request. |
| 调大音量 / 静音 / 取消静音 | Adjusts system volume, unmutes or mutes, without a cloud request. |
| 点一下提交 | The model finds the Submit button, clicks it, and the single-step task finishes once the screen changes. |
| 把这一页用一句话总结给我 | The model reads the page and gives a short answer in the caption and voice. |
| 在 Chrome 里搜索 DeepSeek | The model opens Chrome, searches, and continues the task. |
| 先打开备忘录，把剪贴板内容粘贴进去 | A multi-step task: the planning round may show "这里有点复杂，我想一下…" and use temporary thinking. |
| 一直玩 2048 到我说停 | A continuous task that keeps going until you say "停" or press stop. The game must be visible and controllable. |
| 打开第一个链接 | Sent to the model, which finds and clicks the link; it is not treated as an app name. |
| 停 / 停止 / 暂停 | Stops the current task locally. |
| 确认 / 取消 | Answers a pending confirmation. |

Results depend on the frontmost window, the app's accessibility support and the model. If something cannot be found, the caption explains what happened; try bringing the target window to the front and speaking again.

## 11. Island, captions, and focus

![OpenDive island while listening](assets/manual/island-listening.png)

*The compact island while listening: waveform and state icon on the left, transcript below, red stop button on the right, and the top edge anchored to the screen.*

- The **island** sits at the top center of the screen. It shows the current state (idle, listening, speculating, executing, waiting for confirmation, or paused) with a color and icon change; the color also changes while it is speaking. In the compact view it shows a waveform, a status icon, a transcript/status line and the red stop button.
- Hover over the island to **expand** it. The expanded view shows the state title, the status message, the current transcript, any pending confirmation with **取消**/**确认** buttons, the mode buttons (**Dry** / **BG** / **Drive**), and the current task step and goal. The island is a non-activating panel: clicking it does not take keyboard focus from your app, and the first click reaches the control.
- When OpenDive is asleep, the island is hidden inside the notch. Clicking the top-center notch area wakes the voice session; the click still passes through to whatever is underneath. Hover/click does not work while the app is not running, of course.
- The **assistant caption** is a separate bubble that shows the assistant's final visible answer. It does not show hidden chain-of-thought. Your own transcript is shown in the island, not in the caption bubble.
- The caption sits under the island by default, or centered at the bottom of the screen, depending on **设置 → 助手回答 → 字幕位置**. The below-island position follows the current island height (10 pt below it). The caption is click-through and does not take focus.
- A caption is shown for a few seconds (about 3.5–5 seconds depending on text length, held a little longer for speech) and then fades out. When a task stops, the caption can also show a stop-reason badge and a line of step statistics.
- If you want to see a sample caption without starting a task, open **设置 → 助手回答 → 预览字幕** (Preview Caption).

![OpenDive assistant caption bubble](assets/manual/assistant-caption.png)

*The assistant caption bubble, shown with sample text. The real caption is placed below the island or at the bottom center depending on your settings.*

## 12. Menu bar panel

Click the OpenDive icon in the menu bar to open the panel. It is the main control surface.

![OpenDive menu bar panel](assets/manual/menu-bar-panel.png)

*The menu bar panel: state, modes, Start/Pause Listening, Stop, and the footer buttons (Settings, Permissions Guide, Models, Diagnostics, Quit).*

| Area | Control | What it does |
| :--- | :--- | :--- |
| Header | State pill | Shows the current state: **空闲** (Idle), **监听中** (Listening), **抢跑推理** (Speculative), **执行中** (Executing), **等待确认** (Waiting for confirmation), or **已暂停** (Paused). |
| Status card | Status message and transcript/action line | Shows the latest status message; if you have spoken, the current transcript, otherwise the last action description. Also shows the number of actions this turn, the last TTFT in milliseconds when available, and **已就绪** (Ready) or **待完成引导** (Onboarding incomplete). |
| Permission warning | **去授权** (Grant Permissions) | Shown when any of the three permissions is missing. Opens the permissions guide. |
| **运行模式** | **Dry-run** / **Background** / **Drive** buttons | Switches the execution mode. The current mode is blue; the line below explains it. |
| Confirmation card | **取消** / **确认** | Appears when a model or local safety rule needs confirmation; shows the reason. |
| Action buttons | **开启语音监听** / **暂停监听** | Starts or pauses voice listening. The label and icon change with the current state. |
| Action buttons | **停止** (Stop) | Stops the current task and silences TTS; does not quit the app. |
| Footer | **设置** (Settings) | Opens the Settings window. |
| Footer | **权限引导** (Permissions Guide) | Opens the permissions guide. |
| Footer | **模型** (Models) | Opens the voice-model download window. |
| Footer | **诊断** (Diagnostics) | Opens the diagnostics panel. |
| Footer | **退出** (Quit) | Quits OpenDive. |

The menu bar icon also reflects the state: a sparkle/magnifying glass when idle, a waveform while listening, sparkle icons while executing/speculating, a pause symbol when paused, and a warning bubble while waiting for confirmation. The icon is the only way to open this panel; the app has no Dock icon.

## 13. Settings reference

Open Settings from the menu bar panel (**设置**). The window is titled **OpenDive 设置** and is scrollable. Most changes are saved as you make them; there is no separate Save button, except that API keys must be stored with **保存到钥匙串**. The window is divided into the sections below. The **模型服务商** and **Gemini Live** sections are mutually exclusive: one is shown depending on **主引擎**.

### 13.1 Inference engine (推理引擎)

Subtitle: DeepSeek and Gemini Live can be switched while the app is running; switching stops the other engine's audio pipeline.

| Control | What it does |
| :--- | :--- |
| **主引擎** (Main Engine) | Segmented control: **DeepSeek 主力** (DeepSeek main, default) or **Gemini Live**. The hint below describes the selected engine. With DeepSeek selected, the **模型服务商** section appears; with Gemini Live, the **Gemini Live** section appears. Switching restarts the runtime and stops the other engine's pipeline. If you switch to Gemini Live without a saved key, the menu bar status message tells you to configure a Gemini API key. |
| **唤醒快捷键** (Wake Shortcut) | Text field for the global wake chord. Default `option+cmd+space`. See [section 8.2](#82-wake-shortcut) for syntax and conflicts. The note below also explains the 5-minute DeepSeek idle sleep and says Gemini Live uses the same shortcut. |

### 13.2 Model provider (模型服务商 — DeepSeek 主力 only)

Subtitle: BYOK — use your own API key; all reasoning requests go directly to the endpoint you choose.

| Control | What it does |
| :--- | :--- |
| **服务商预设** (Provider Preset) | Menu with **DeepSeek Official**, **OpenRouter** and **Custom OpenAI-Compatible**. Selecting one fills the default Base URL and Model ID for that preset and loads that preset's saved key. A connection-test result from the previous preset is cleared. |
| **恢复默认端点** (Restore Default Endpoint) | Resets **Base URL** and **Model ID** to the selected preset's defaults. Does not change the key. |
| **Base URL** | The endpoint base for chat completions. Accepts a root URL or a full `/chat/completions` URL; `http` and `https` only. |
| **Model ID** | The model identifier sent to the provider. Required; editable for every preset. |
| **API Key** | Masked key field for the selected preset. The eye button shows or hides the text. Loaded from the Keychain on open and when you change presets. |
| **保存到钥匙串** (Save to Keychain) | Saves the trimmed key to the macOS Keychain under the provider ID (`deepseek`, `openrouter`, `custom`). Saving an empty field deletes the saved key. A message below reports success or failure; after saving, the hint shows whether a key is stored. |
| **测试连接** (Test Connection) | Tests the values currently in the fields with a small streaming request. Shows a result banner with the reason, measured TTFT, provider and model. It does not save the key. See [section 7.2](#72-api-key-handling-and-test-connection). |

The message under the API Key field reads either "a key is saved for this provider" or, for an empty custom endpoint, "custom endpoints may leave the API Key empty (for local Ollama / vLLM)". The connection-test banner includes **连接测试通过** / **连接测试失败** and the detailed message.

### 13.3 Gemini Live

Shown instead of **模型服务商** when **主引擎 = Gemini Live**. Subtitle: Google Multimodal Live API (BidiGenerateContent), BYOK; no third-party SDK or Python.

| Control | What it does |
| :--- | :--- |
| **API Key** | Masked Gemini key field with an eye button to show/hide. The saved Gemini key is loaded when the window opens. |
| **保存到钥匙串** (Save to Keychain) | Saves the Gemini key to the Keychain under the `geminiLive` account. Saving an empty field clears the saved key. A message reports **已安全保存到 macOS 钥匙串。** (saved) or **已清除钥匙串中的 Gemini Key。** (cleared). |
| **测试 WebSocket 握手** (Test WebSocket Handshake) | Saves the current key first, then tests a WebSocket handshake. Shows a spinner while testing and a success/failure banner with latency or the error message. If there is no key, it asks you to save one first. |
| **模型** (Model) | Menu with `gemini-4-live` (default), `gemini-3.8-live` and `gemini-2.5-flash-native-audio-latest`. |
| **自定义模型 ID** (Custom Model ID) | Optional override for the picker. Leave empty to use the model picked above; otherwise the typed ID is used. |
| **WebSocket Base URL** | Optional WebSocket endpoint. Leave empty for the official endpoint, or enter a `ws://` / `wss://` proxy address. |
| **思考强度** (Thinking Strength) | Menu: **最低延迟（MINIMAL）** (default), **低延迟（LOW）**, **均衡（MEDIUM）**, **深度思考（HIGH）**. |
| **空闲自动断开** (Idle Auto-disconnect) | Stepper from 1 to 30 minutes, default 3. Disconnects the WebSocket after that many minutes without voice or a task. The note below explains that continuous audio/video is billed as a real-time session and that real-time frames are sent only when they change, at most 1 fps. |

**已保存** (Saved) appears next to the buttons when a Gemini key is stored. The handshake success line shows something like **握手成功 · 123 ms · 握手成功，已收到 setupComplete**; a failure line shows the error. If the message mentions depleted prepaid credits, that is a Google billing issue.

### 13.4 Assistant answers

Subtitle: the AI's final answer is shown as a translucent caption bubble; only the answer, not the thinking process.

| Control | What it does |
| :--- | :--- |
| **回答语言** (Reply Language) | Segmented control: **跟随提问** (Follow the question, default), **简体中文** (Simplified Chinese) or **English**. "Follow the question" uses the language of your latest question; mixed Chinese/English or undeterminable input falls back to Simplified Chinese. The hint under the control explains the current choice. |
| **预览字幕** (Preview Caption) | Shows a sample answer in the caption surface using the current reply language. The help tooltip says it displays a sample answer at the bottom of the screen. |
| **响应速度** (Response Speed) | Segmented control: **极速直出** (Fast, default) or **标准思考** (Standard). Fast turns off hidden thinking for everyday actions where supported and automatically escalates after two no-change/failure rounds. Standard keeps thinking on for the whole task, which can be slower before the first action. |
| **字幕位置** (Caption Position) | Segmented control: **灵动岛下方** (Below the island, default) or **屏幕底部居中** (Bottom center). The note under it explains that the below-island position shifts down 10 pt below the current island height, inside a fixed window with internal spring animation. |
| **改向语音** (Voice Steering) | Segmented control: **持续监听** (Continuous listening, default) or **唤醒词（OpenDive）** (Wake word). The hint explains that during continuous tasks, ordinary speech is treated as steering after a lightweight local check, while stop words always work; in wake-word mode only speech beginning with "OpenDive" or "小O" steers the task. |

### 13.5 Cost prices (费用单价（USD / 百万 Token）)

Subtitle: used for the session cost estimate in the diagnostics panel; adjust to your provider's actual billing.

| Field | Default | What it is |
| :--- | :--- | :--- |
| **未命中缓存输入** (Input, cache miss) | 0.27 | USD per million input tokens that were not served from the provider's prompt cache. |
| **命中缓存输入** (Input, cache hit) | 0.07 | USD per million input tokens served from the prompt cache. |
| **输出** (Output) | 1.1 | USD per million output tokens. |

These fields only affect OpenDive's local cost estimate; they do not change what your provider charges. Changing them recalculates recorded estimates that have token counts. The diagnostics panel converts the USD estimate to a rough CNY reference at a fixed 7.2 rate.

### 13.6 Model source (模型权重来源)

Subtitle: FluidAudio's CoreML weights support resuming and SHA-256 verification.

| Control | What it does |
| :--- | :--- |
| **模型来源** (Model Source) | Menu: **HuggingFace 官方** (default), **HF-Mirror 国内镜像**, or **自定义 HF 兼容镜像** (custom HF-compatible mirror). Shared with the model window's **下载源**. |
| **镜像地址** (Mirror URL) | Appears only when the custom mirror is selected. Enter an `http://` or `https://` URL. |
| **管理 / 下载语音模型** (Manage / Download Voice Models) | Opens the **语音模型下载** window. |
| Status indicator | A checkmark with **VAD / LocalVQE / SenseVoice / Kokoro 已缓存** when all four models are cached, or a warning with **语音模型尚未完整下载** when something is missing. |
| Smart Turn note | Explains that Smart Turn v3.2 (CoreML, about 17 MB) downloads automatically on the first voice listening start to `~/Library/Application Support/OpenDive/Models/SmartTurn-v3.2`, outside the app bundle. |

### 13.7 Privacy blacklist (隐私黑名单)

Subtitle: matching apps are completely blocked — OpenDive does not read their AX text or capture their window images.

| Control | What it does |
| :--- | :--- |
| Blacklist rows | Show an app's display name and bundle ID. The default entries are 1Password (`com.1password.1password`), Bitwarden (`com.bitwarden.desktop`), Keychain Access (`com.apple.keychainaccess`) and Passwords (`com.apple.Passwords`). |
| Minus button on each row | Removes that bundle ID from the blacklist. Its tooltip reads `移除 <bundleID>` (remove the bundle ID). |
| Add field | Text field with the placeholder **添加 App Bundle ID，例如 com.example.vault** (Add an app bundle ID, e.g. com.example.vault). Press Return to submit. |
| **添加** (Add) | Adds the entered bundle ID. Disabled when the field is empty; if the ID is already listed, the message says it is already in the blacklist. |
| **恢复默认** (Restore Defaults) | Restores the four default entries and shows **已恢复默认隐私黑名单** (Default privacy blacklist restored). |

When the active app matches the blacklist, OpenDive does not read its accessibility tree or capture screenshots. A task on that app ends with a privacy message such as **当前窗口受隐私保护，未读取内容** (The current window is privacy-protected; content was not read). Secure text fields (`AXSecureTextField`) are also redacted, and screenshots are suppressed while a secure field is focused. To find an app's bundle ID, you can run `osascript -e 'id of app "App Name"'` in Terminal or use a tool that shows bundle identifiers.

### 13.8 Footer

| Control | What it does |
| :--- | :--- |
| **打开权限引导** (Open Permissions Guide) | Opens the permissions guide window. |
| **打开诊断面板** (Open Diagnostics Panel) | Opens the diagnostics panel. |
| Version line | **OpenDive 0.1.0 · 纯 Swift 原生 · 零 Python** (pure native Swift, no Python). |

![OpenDive Settings: assistant answers, cost prices, and model source](assets/manual/settings-assistant-cost-models.png)

*Settings, middle: **助手回答** (Assistant answers), **费用单价** (Cost prices) and **模型权重来源** (Model source).*

![OpenDive Settings: privacy blacklist and footer](assets/manual/settings-privacy-footer.png)

*Settings, bottom: **隐私黑名单** (Privacy blacklist) and the footer with **打开权限引导** and **打开诊断面板**.*

## 14. Diagnostics and logs

Open the diagnostics panel from the menu bar panel (**诊断**) or Settings (**打开诊断面板**). It updates automatically every second; **刷新** (Refresh) forces an immediate update.

![OpenDive diagnostics panel](assets/manual/diagnostics.png)

*The diagnostics panel with no interaction records yet. The cards show average TTFT, cache hit rate, cumulative tokens and estimated cost; the lower sections show interaction records and the run log.*

| Area | What it shows |
| :--- | :--- |
| **平均 TTFT** (Average TTFT) | Average time from the first request to the first token, over the recorded interactions. |
| **缓存命中率** (Cache hit rate) | Prompt-cache hit tokens divided by total prompt tokens, with the raw counts below. |
| **累计 Token** (Cumulative tokens) | Total prompt plus completion tokens, with output tokens shown below. |
| **估算费用** (Estimated cost) | Estimated USD cost from your token counts and **费用单价**, plus a reference CNY amount (fixed 7.2 rate). |
| Task status | While a task is running: the task mode, step number, goal and last step duration. After a task ends: **最近一次任务结束原因** (Last task stop reason), with the reason title, message, steps, last step duration and consecutive no-change/failure counts. |
| **交互记录** (Interaction records) | Up to the latest 20 exchanges. Each row shows time, your instruction (or **（无转写）** when there was no transcript), the outcome, **T1 语音** (speech), **T2 感知** (perception), **T3 TTFT** and **T4 执行** (execution) timings, token counts (`in` / `cache` / `out`), estimated cost, provider/model, action count and any error. |
| **清空统计** (Clear Statistics) | Clears the in-memory interaction records and resets the summary cards. It does not clear the run log or the on-disk JSONL files. |
| **运行日志** (Run log) | The most recent app log entries, newest first, with info/warning/error/action icons. Connection tests, Gemini handshakes, permission messages, task stops and actions appear here. |

The interaction statistics are kept in memory for the current app run; they reset when you quit or click **清空统计**. For a longer history, OpenDive writes append-only JSONL diagnostics under `~/Library/Logs/OpenDive/`, one file per day (`runtime-YYYY-MM-DD.jsonl`). These files record latency, endpointing, guardrail and task-stop evidence and may include command text and action summaries. They stay on your Mac and are not uploaded automatically.

If you need to report a problem, the diagnostics panel and the latest JSONL file are the most useful evidence. Review them first: remove API keys or private text if any appears. Do not post raw logs publicly without checking them.

## 15. Safety

OpenDive is designed to be interruptible. Keep these controls in mind:

- **Double-Esc:** the global emergency stop. Press Esc twice quickly (within about 0.4 s). It cancels the current streaming request, stops speech synthesis, clears the queued actions, releases modifier keys and pauses the task. It requires the **辅助功能** permission. The red stop button on the island is described by its tooltip as the equivalent of double-Esc; the **停止** button in the menu bar panel also stops the current task and TTS.
- **Stop words:** say "停", "停止", "暂停", "停下", "够了", "不要动", or English "stop", "pause", "abort", "halt" and similar exact phrases. Stop words are checked locally before steering and always work.
- **Physical-mouse takeover (Drive mode):** moving the physical mouse more than 30 px while OpenDive is thinking or executing hands control back to you and pauses the task. Stay in control by taking the mouse; then speak a new instruction to continue. This is not armed in Background mode.
- **Confirmations:** Cmd+Backspace, Cmd+Return and terminal `rm -rf`/`rm -fr`/`sudo` typing require confirmation. A model can also request confirmation. Review the reason in the menu bar panel and choose **取消** or **确认**. The expanded island offers the same buttons, and you can answer with your voice.
- **Guardrails:** duplicate actions on an unchanged screen are blocked and reported back to the model; a stale-window check discards the rest of a batch after a window or popup change. These reduce accidental double-clicks and repeated actions.
- **Privacy exclusions:** password managers on the blacklist and secure text fields are excluded before reading or capturing. See [section 16](#16-privacy-and-storage).
- **Local fast path:** some commands — opening installed apps or URLs, scrolling, page navigation, and volume changes — execute immediately without a cloud round trip or model confirmation. Use **Dry-run** if you want to see intended actions without real input.
- **Supervision:** model output and computer-use behavior can be unpredictable. For sensitive accounts, payments, email or anything that deletes or sends, keep the stop controls within reach and supervise the task. Say a stop word or press Esc twice at any time. Avoid running unattended on accounts or pages you do not want the model provider to see.

## 16. Privacy and storage

- **Audio stays local.** Your microphone audio is processed on-device by the downloaded voice models; raw audio is not uploaded to the model provider. The voice pipeline uses Silero VAD, LocalVQE, Smart Turn, SenseVoice and Kokoro locally.
- **What is sent to your provider.** When cloud reasoning is needed, OpenDive sends a request to the provider you configured. That request can include your current spoken instruction, recent action history and task state, an accessibility summary of the active window, a screenshot of the active window when visual grounding is needed, and the model ID/request settings. The provider's privacy policy and retention terms apply. Screenshots are taken on demand; the privacy blacklist and secure-field rules are applied before reading/capturing.
- **Gemini Live.** If you select Gemini Live as the main engine, its audio, text and session data are handled by Google under your Gemini API terms. The default DeepSeek path does not use Gemini.
- **API keys.** Keys are stored in the macOS login Keychain under service `com.opendive.app`. The accounts are `deepseek`, `openrouter` and `custom` for the provider presets, and `geminiLive` for Gemini. Keys are not written to `UserDefaults`, logs or the repository. The API Key fields are masked; use the eye button only when you want to see the value.
- **No analytics or telemetry to the project.** OpenDive has no account system, analytics, telemetry or crash-reporting service that sends data to the project. Runtime diagnostics are local JSONL files under `~/Library/Logs/OpenDive/`, one per day; they can include commands and action summaries and are not uploaded automatically.
- **What you see.** Captions show the assistant's final visible answer, not hidden chain-of-thought. Your spoken transcript is shown in the island. Interaction statistics in the diagnostics panel are in memory only.
- **Network use.** OpenDive uses the network for voice-model downloads (Hugging Face / HF-Mirror or your mirror), the cloud reasoning endpoint you configure, and optional Gemini Live. Local fast-path actions after the models are downloaded do not call the provider.

Storage summary:

| Data | Location |
| :--- | :--- |
| API keys | macOS login Keychain, service `com.opendive.app` (accounts `deepseek`, `openrouter`, `custom`, `geminiLive`) |
| Non-secret settings (provider, Base URL, model ID, reply language, response speed, caption position, voice steering, pricing, model source, privacy blacklist, wake shortcut, Gemini settings, onboarding completion) | macOS preferences for `com.opendive.app` (UserDefaults) |
| FluidAudio voice models | `~/Library/Application Support/FluidAudio/Models` and `~/.cache/fluidaudio/Models` |
| Smart Turn v3.2 model | `~/Library/Application Support/OpenDive/Models/SmartTurn-v3.2/` |
| Runtime diagnostics (JSONL) | `~/Library/Logs/OpenDive/runtime-YYYY-MM-DD.jsonl` |
| Interaction statistics shown in diagnostics | In memory for the current run; cleared on quit or **清空统计** |

## 17. Uninstall and reset

To remove OpenDive:

1. Quit it from the menu bar panel (**退出**).
2. Move `/Applications/OpenDive.app` to the Trash.

Optional cleanup — only needed if you want to remove all traces:

- `~/Library/Application Support/OpenDive/` — Smart Turn model cache.
- `~/Library/Application Support/FluidAudio/` and `~/.cache/fluidaudio/` — FluidAudio voice model caches. Only remove these if no other app uses them.
- `~/Library/Logs/OpenDive/` — local diagnostics.
- Keychain entries under service `com.opendive.app` — open **Keychain Access** (钥匙串访问), search for `com.opendive.app` or "OpenDive", and delete the entries for `deepseek`, `openrouter`, `custom` and `geminiLive`.
- App preferences — quit the app and run `defaults delete com.opendive.app` in Terminal to remove all non-secret settings and the onboarding completion flag. API keys remain in the Keychain until you delete them separately.

Resetting preferences makes OpenDive treat the next launch as a fresh setup: onboarding has to be completed again and settings return to defaults. Your API keys are not removed by `defaults delete`; if you want to re-enter a key, clear it by saving an empty API Key field or delete the Keychain entry. If you only want to reopen the permissions guide, use the menu bar panel's **权限引导** — you do not need to reset anything.

## 18. Troubleshooting

| Symptom | What to check and do |
| :--- | :--- |
| macOS blocks the first launch ("cannot be opened" or Gatekeeper warning) | v0.1.0 is ad-hoc signed and not notarized. Right-click the app → **Open**, or allow it in **System Settings → Privacy & Security**. Make sure you are launching the copy in `/Applications`. |
| A permission switch is on in System Settings but OpenDive says **未授权** | Quit all copies, keep only `/Applications/OpenDive.app`, run the `tccutil reset` commands in [section 4.4](#44-permission-troubleshooting), reopen, and grant again. Quit and reopen once more after enabling Screen Recording. |
| Clicking **开启语音监听** opens the permissions guide or does nothing | One or more of the three permissions is missing. Grant all three; the button starts listening only when all are granted. |
| Clicking **开启语音监听** opens the voice-model window | The local voice models are not complete. Download them in the model window; if the download fails, switch **下载源** and retry. |
| No transcript even though the app is listening | Check Microphone permission; check that the menu bar button says **暂停监听** (meaning listening is active); check whether another app is using the microphone; confirm the voice models are cached; check the input device in System Settings → Sound. |
| The island is visible but nothing happens when I speak | Watch the island state: it should show **监听中**. If the session is asleep, wake it with the wake shortcut, a click on the notch, or **开启语音监听**. Check for a pending confirmation in the menu bar panel. |
| No spoken response (no TTS) | Check the output volume and mute. TTS audio is separate from the model's text answer; the caption may still appear. |
| Wake shortcut does not work or opens Finder search | The default `option+cmd+space` can conflict with Finder search on some macOS versions. Choose another chord in **设置 → 推理引擎 → 唤醒快捷键** (for example `ctrl+option+shift+space`), or click the notch/island. Make sure the chord has one non-modifier main key and valid modifier names. |
| **测试连接** fails with 401 or 403 | Re-enter the API key, click **保存到钥匙串**, and test again. Confirm the preset matches the key type (a DeepSeek key for DeepSeek Official; an OpenRouter key for OpenRouter) and that the Base URL is correct. |
| **测试连接** times out or cannot reach the host | Check the network, proxy and Base URL. The test times out after about 25 seconds. For a local endpoint, make sure Ollama/vLLM is running and the URL/port is right. |
| **测试连接** says the endpoint returned no streamed token | The endpoint may not support `stream: true` or may not implement `/chat/completions` correctly. Use the official endpoints or a compatible server and confirm the Model ID. |
| **测试连接** passes but tasks fail or do nothing | The connection test only checks connectivity and streaming, not task quality. Bring the target window to the front, try a simpler instruction, and check the caption for the failure message. A custom/local model may not follow OpenDive's action format well; the default DeepSeek model is the most reliable choice. |
| **当前服务商需要 API Key** | Enter the key and click **保存到钥匙串** before starting voice listening. For a custom local endpoint, the key can be empty. |
| **Model ID 不能为空** or Base URL errors | Enter a Model ID; use an `http://` or `https://` Base URL. |
| Voice-model download fails | Switch **下载源** (for example HF-Mirror or a custom mirror), check the network, then click **开始 / 继续下载**. If an integrity/SHA-256 error appears, delete the affected cache and download again. |
| Gemini Live does not start | See **请先在设置中配置 Gemini API Key**? Save a Gemini key under **设置 → Gemini Live** and run **测试 WebSocket 握手**. If the handshake reports depleted prepaid credits, top up in Google AI Studio or switch to DeepSeek 主力. |
| Task ends with "当前窗口受隐私保护，未读取内容" | The front app is on the privacy blacklist. If you intend to let OpenDive control it, remove its bundle ID in **设置 → 隐私黑名单**; otherwise keep it protected. Secure text fields can also suppress vision. |
| "没有找到当前窗口" or the task cannot find the target | Bring the target app and window to the front and make sure it is visible on screen. Without a focused window OpenDive cannot perceive the target. |
| "需要辅助功能权限" | Grant Accessibility in the permissions guide and click **重新检查**. |
| On a near-miss app name, the wrong app opens | Speak the exact installed app name. Speech recognition near-matches can resolve to a similarly named app. |
| Background mode still moves the mouse on a website | Mainstream browsers always use CGEvent clicks. Use **Dry-run** if you need a completely non-acting preview. |
| A task stops with **达到步数上限** / **达到运行时间上限** | A safety budget was reached (continuous tasks: 300 steps or 60 minutes; single tasks: 40 steps or 5 minutes). Ask again, split the task into smaller steps, or use fewer repetitive instructions. |
| Two menu bar icons or strange permission behavior | You have more than one copy running. Quit all copies, keep only `/Applications/OpenDive.app`, and reopen. |

If the issue is not listed, open a GitHub issue with the macOS version, app version, provider and model, the connection-test result, and a short description of what you said and what happened. Do not paste API keys, tokens, private screen contents or raw logs containing personal data. See [section 21](#21-getting-help).

## 19. FAQ

**Which API key do I actually need?**
One working reasoning provider is enough. The default is **DeepSeek Official** with a DeepSeek API key. You can instead use **OpenRouter** with an OpenRouter key, or any OpenAI-compatible endpoint (a local Ollama/vLLM endpoint can have an empty key). A Gemini key is only needed if you choose **Gemini Live** as the main engine. Voice-model downloads need no API key.

**Do I need both DeepSeek and Gemini?**
No. DeepSeek 主力 is the default and handles the local voice cascade and cloud computer-use tasks. Gemini Live is optional and only used when you select it as the main engine.

**Can I use a local model such as Ollama?**
Yes. Choose **Custom OpenAI-Compatible**, set the Base URL (default `http://localhost:11434/v1` for Ollama) and Model ID (the default placeholder is `qwen2.5:7b`; enter a model you have pulled), leave the API key empty if the server does not require one, and click **测试连接**. The endpoint must implement the OpenAI-compatible chat completions API; OpenDive requests `stream: true`, and a regular complete JSON response is also accepted. The connection test only verifies connectivity and a returned completion; desktop task quality depends on the model's ability to follow OpenDive's action format. The default cloud model is the most reliable choice.

**Does it work offline?**
After the models are downloaded, the voice pipeline (listening, transcription, Smart Turn, local TTS) runs on-device. The local fast path (app launch/switch, URL open, scrolling, page navigation, volume/mute, stop words) also runs locally without calling the provider. Complex computer-use tasks, cloud reasoning and Gemini Live need network access and a reachable provider. The first model download and the Smart Turn download also need network access.

**What happens to my API key?**
It is stored in the macOS login Keychain under service `com.opendive.app`, keyed by provider (`deepseek`, `openrouter`, `custom`, or `geminiLive`). It is not written to settings files, logs or the repository. You can remove it by saving an empty API Key field, deleting the Keychain entry, or uninstalling as described in [section 17](#17-uninstall-and-reset).

**Does OpenDive record my screen all the time?**
No. Screen captures are on demand for visual grounding: when the accessibility tree is sparse, when the model asks for a fresh look, when the context is visual (canvas, games, video), or after repeated no-change rounds. The active window is captured, not the full screen, and the privacy blacklist and secure-field rules are applied first. When cloud reasoning is used, relevant perception data goes to the provider you chose, subject to that provider's policy. Audio is processed locally and raw audio is not uploaded.

**Does it protect passwords?**
It includes a privacy blacklist with 1Password, Bitwarden, Keychain Access and Passwords by default, and you can add more bundle IDs. Secure text fields are redacted, and screenshots are suppressed while a secure field has focus. This is not a guarantee that every app behaves as expected — check the privacy behavior for unusual apps.

**How do I stop it quickly?**
Say "停"/"停止" (or "stop"), click the red stop button on the island, click **停止** in the menu bar panel, or press Esc twice for the global emergency stop. To stop listening entirely, click **暂停监听**.

**How do I change the language of answers?**
**设置 → 助手回答 → 回答语言**: **跟随提问** (default), **简体中文** or **English**. This affects the assistant's answers and prompts; the app UI itself is Chinese-first in v0.1.0. Voice input can be Chinese or English (SenseVoice is a Chinese-English model). Use **预览字幕** to check how answers will appear.

**How do I see why a task stopped?**
The caption can show a stop-reason badge, and **诊断** shows **最近一次任务结束原因** with the reason, step count and statistics. Double-Esc, stop button, stop word, physical-mouse takeover, step/time limits, API errors and permission/privacy problems all have distinct reasons.

**How do I change the wake shortcut?**
**设置 → 推理引擎 → 唤醒快捷键**. Enter a chord such as `ctrl+option+shift+space`. The shortcut is global and does not consume the chord; pick one your apps do not use. Clicking the notch wakes a sleeping session too.

**Why do I have to download voice models if I use a cloud API?**
Cloud reasoning does not handle the always-on microphone part of the experience. The voice models do local speech detection, echo cancellation, natural end-of-turn detection, speech recognition and short feedback TTS on your Mac; only your instruction and the needed screen context go to the cloud provider. That is why the first-run download is about 671 MB plus the Smart Turn model. With **Gemini Live** as the live engine, the live audio session is handled by Google instead.

**How do I quit OpenDive?**
Menu bar icon → **退出**. Closing its windows does not quit it. Quitting stops listening and unregisters the wake shortcut; the next launch reopens onboarding or the model window if permissions or models are missing.

**Does it require Python, Node.js or Xcode?**
No for normal use. The distributed app is native Swift; you only need the DMG. (Building from source is covered in the repository's README.)

## 20. Known limitations (v0.1.0)

- **Apple Silicon only.** There is no Intel build.
- **macOS 14+** is required.
- **Chinese-first UI.** Some provider labels and technical terms are in English.
- **Ad-hoc signed and not notarized.** Gatekeeper may block the first launch; use right-click → Open or Privacy & Security.
- **Screen Recording can require a quit/reopen**, and stale permission entries can make the onboarding status look wrong until you reset them.
- **Default wake chord may conflict with Finder search.** Change it in Settings or click the notch.
- **Some apps and websites do not expose reliable accessibility controls.** Visual fallback depends on Screen Recording; canvas apps, games and video are supported through screenshot targets, but not every custom UI will work.
- **The local fast path is deliberately limited.** App launch/switch, URL opening, scrolling, page navigation, volume and stop words are local; other commands go to the cloud model and need network and API credit.
- **Background mode still uses mouse events for browsers.** Mainstream browsers always use CGEvent clicks.
- **Gemini Live is optional and billed by Google.** Its availability, models and billing are subject to Google's service.
- **Model output and computer-use behavior can be unpredictable.** Keep stop words, the stop button and double-Esc handy, and avoid unattended use on sensitive accounts.
- **Voice commands need a focused target window.** If the app you want is not frontmost or not visible, OpenDive may not find the controls.

## 21. Getting help

- **Report a bug or ask a question:** open an issue at [github.com/yang-yizhe/OpenDive/issues](https://github.com/yang-yizhe/OpenDive/issues). Include your macOS version, OpenDive version (0.1.0), provider and model, the connection-test result, and what you said and what happened. Do not include API keys, tokens, private screenshots or raw logs with personal content.
- **Check the diagnostics first:** **诊断** shows the last stop reason, stage timings, token counts and the app log; see [section 14](#14-diagnostics-and-logs).
- **Chinese guide:** [USER_GUIDE.zh-CN.md](USER_GUIDE.zh-CN.md).
- **Development, architecture and contribution:** see the [README](../README.md) and [CONTRIBUTING.md](../CONTRIBUTING.md).
