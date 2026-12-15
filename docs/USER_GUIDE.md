# OpenDive User Guide (v0.1.0)

This guide covers installation, permissions, model providers, everyday voice commands, and troubleshooting.

> **UI language:** the v0.1.0 interface is Chinese-first. This guide maps the main labels (for example, **设置** = Settings, **开启语音监听** = Start Voice Listening, **运行模式** = Execution Mode).

## 1. Requirements

- macOS 14 Sonoma or later.
- Apple Silicon Mac (arm64).
- A working microphone.
- A DeepSeek-compatible API key, or another OpenAI-compatible endpoint (local Ollama/vLLM works; an API key can be empty for a local endpoint).
- Network access for the first model download and for cloud reasoning. The voice pipeline itself runs locally.

## 2. Install

1. Open the [latest release](https://github.com/yang-yizhe/OpenDive/releases/latest) and download `OpenDive-v0.1.0-arm64.dmg`.
2. Open the DMG and drag **OpenDive** into **Applications**.
3. Launch OpenDive. It is a menu-bar app with a sparkle/magnifying-glass icon; it does not appear in the Dock.
4. v0.1.0 is ad-hoc signed and not notarized. If macOS blocks the first launch, right-click the app → **Open**, or allow it in **System Settings → Privacy & Security**.

Keep only one copy of OpenDive (the one in `/Applications`). A second copy in `build/` or a backup folder can produce a second menu-bar icon, confuse Spotlight, and make TCC permissions appear inconsistent.

## 3. First-run permissions

The onboarding window (权限引导) asks for three permissions:

| Permission | Why OpenDive needs it |
| :--- | :--- |
| **Microphone** (麦克风) | Local speech recognition and voice activity detection. |
| **Accessibility** (辅助功能) | Read the accessibility tree, perform clicks/keyboard/mouse actions, and detect the double-Esc emergency stop. |
| **Screen Recording** (录屏权限) | Capture the active window for Set-of-Mark vision when AX is sparse (canvas, games, video). |

After enabling **Screen Recording**, quit OpenDive completely and reopen it. macOS may show the switch as on while the running process still holds the old denial.

If the switch is on but the onboarding still reports “未授权”:

1. Quit all OpenDive instances. Confirm only `/Applications/OpenDive.app` exists.
2. Reset the old authorization entry for this app:
   ```bash
   tccutil reset Accessibility com.opendive.app
   tccutil reset ScreenCapture com.opendive.app
   ```
3. Reopen OpenDive and grant the permissions again; then quit and reopen once more after Screen Recording.

This is a TCC issue with stale entries from an earlier app build, not a permission the app can bypass. The onboarding text will be improved in a future release.

## 4. Voice models

On first launch OpenDive opens the voice-model window if the local stack is incomplete. Download it there.

Approximate total: **~670 MB** for Silero VAD, LocalVQE v1.3, SenseVoiceSmall int8 and Kokoro ANE.

Sources:
- Hugging Face official
- HF-Mirror
- Custom HF-compatible mirror (Settings → Model Mirror / 模型权重来源)

The **Smart Turn v3.2 CoreML** model (~17 MB) downloads automatically on first voice use (or in the background at launch). It is cached at:

```text
~/Library/Application Support/OpenDive/Models/SmartTurn-v3.2/
```

If Smart Turn cannot be downloaded or loaded, OpenDive falls back to a fixed silence timeout instead of blocking voice. Cloud reasoning still requires network access.

Voice model locations are managed by FluidAudio; the app will show download progress and errors in the model window.

## 5. Connect a model provider

Menu bar icon → **设置** (Settings).

1. Choose a provider preset:
   - **DeepSeek 官方** — `https://api.deepseek.com/v1`, default model `deepseek-v4.1-flash-1214`.
   - **OpenRouter** — `https://openrouter.ai/api/v1`, default model `deepseek/deepseek-v4.1-flash-1214`; the model ID is editable.
   - **自定义端点** — any OpenAI-compatible base URL (for example a local Ollama endpoint); API key can be empty.
2. Enter Base URL and Model ID. Defaults are filled when you select a preset.
3. Enter your API key and click **保存到钥匙串** (Save to Keychain).
4. Click **测试连接** (Test Connection) and confirm it succeeds.
5. Optional: choose **极速直出** vs **标准思考**, caption position, voice steering mode, prices for cost estimates, and the wake shortcut.

The key is kept in the macOS Keychain, `service = com.opendive.app`, account = provider ID. It is not written to `UserDefaults`, logs, or the repository.

**Gemini Live** is an optional, isolated provider. It uses a separate Gemini API key and Google billing; if the handshake reports depleted prepayment credits, that is an account/billing issue at Google. The default voice cascade does not depend on Gemini.

## 6. Start, stop, sleep and wake

- Menu bar icon → **开启语音监听** (Start Voice Listening). The button becomes **暂停监听** (Pause Listening) while active.
- Or press the configured wake shortcut. The default is `option+cmd+space`; if it collides with Finder search on your macOS version, change it in **设置 → 唤醒快捷键** (for example `ctrl+option+shift+space`).
- Clicking the notch/island area wakes a sleeping session.
- Clicking **停止** (Stop) stops the current task and silences TTS. **双击 Esc** is the global emergency stop.

After five minutes without voice activity and without an active task, OpenDive releases the microphone and folds the island into the notch. Voice models stay loaded; clicking the notch or pressing the wake shortcut resumes capture. The same behavior is covered by the integration test with a shortened idle window.

## 7. Execution modes

| Mode | Behavior |
| :--- | :--- |
| **Drive** | Default. Performs real actions with aiming highlights and click ripples. Physical mouse movement >30 px during thinking/execution hands control back to you. |
| **Dry-run** | Shows where actions would happen; does not perform real input. Useful for demonstration and inspection. |
| **Background** | Prefers quiet AX actions where safe; browsers remain on CGEvent for reliability. |

In Drive mode, if the host pauses after physical mouse takeover, speak a new instruction or click **开启语音监听** to continue.

## 8. Talking to OpenDive

### Smart Turn and natural pauses

OpenDive uses ~150 ms of trailing silence as a candidate endpoint, then runs Smart Turn v3.2:

- `probability ≥ 0.5` → finalize the transcript and act.
- Lower probability → keep the same utterance open and keep listening.
- A bounded hold prevents waiting indefinitely; there is also a forced fallback if the model is unavailable.

Short thinking pauses such as “帮我打开那个……呃……浏览器” can continue in the same turn instead of being cut at “那个”. Speak normally; you do not need to press a button.

### Local fast path

These commands avoid a cloud round trip:

- open or switch to an installed app (“打开 Edge”, “切到终端”)
- open an http(s) URL (“打开 https://example.com”)
- scroll vertically (“向下滚动”, “向上滚动”)
- next/previous page (“下一页”, “上一页”)
- volume up/down/mute/unmute
- stop/pause words while a task is active

The fast path is intentionally conservative: anything that looks like page content (“打开第一个链接”, “打开 Chrome 搜索 DeepSeek”) goes to the model instead of being treated as an app name.

### Cloud CUA and reasoning

- Simple instructions go to DeepSeek with thinking disabled where the provider supports it.
- Complex multi-step tasks (for example, collecting content and moving it elsewhere), or two rounds of no visual progress / repeated action failure, temporarily enable reasoning.
- After the planning round, follow-up micro-actions return to fast mode.
- A single-step task finishes automatically once the action succeeded and the interface changed; OpenDive does not ask the cloud for an unnecessary confirmation round.

### Guardrails

OpenDive records action signatures and the pre-action frame hash. If the model asks for the same action on the same unchanged screen in adjacent rounds, the action is blocked and the rejection is fed back to the next model context. Every mutating action also gets a 200 ms settle window. If the active window or popup changes, queued actions from that batch are discarded and perception runs again.

These guardrails are why “下一页” or “点一下提交” is executed once, even when the model stream includes multiple micro-actions.

### Common phrases

| Say | Result |
| :--- | :--- |
| 打开 Edge / 打开 Edge 浏览器 | Launch or switch to Edge. |
| 向下滚动 / 下一页 | Local scroll or Page Down. |
| 点一下提交 | Find the Submit button, click it, and finish the single-step task. |
| 一直玩 2048 到我说停 | Continuous loop with visual refresh; say 停 to stop. |
| 把这一页用一句话总结给我 | Read/summarize with temporary reasoning. |
| 停 / 停止 / 暂停 | Stop the current task. |

## 9. Island, captions and focus

- A non-activating island/notch reflects listening, thinking, executing, speaking, and stopping states.
- User transcripts and the assistant's final answer appear in the center caption panel. The panel is a `.nonactivatingPanel`, so it does not take keyboard focus from the active app.
- Only the final user-facing answer is shown; chain-of-thought is not displayed.
- Answers can be placed below the island or at the bottom center in Settings; default is below the island.

## 10. Safety

- **Double-Esc:** global emergency stop. Cancels the streaming request, stops TTS, clears the action queue, and releases modifiers.
- **Voice stop words:** 停 / 停止 / 暂停 / stop, etc.
- **Physical mouse takeover:** Drive mode pauses when you move the mouse more than 30 px during thinking/execution.
- **Local safety rules:** terminal destructive commands (`rm -rf`, `sudo`), Cmd+Backspace and Cmd+Return need confirmation.
- **Privacy blocking:** known password managers and secure text fields are excluded before reading/screenshots.

## 11. Privacy and data

- Audio is processed on-device; raw audio is not uploaded to the model provider.
- Cloud requests contain the current prompt, recent action history, the active window's AX summary, and, when needed, the latest screenshot. The provider's data policy applies to that request.
- API keys are in the macOS Keychain. The repository contains no keys, certificates, or user settings.
- No analytics or telemetry is sent to the OpenDive project. Runtime diagnostics are local JSONL files under `~/Library/Logs/OpenDive/`.
- To remove the app, quit it and move `/Applications/OpenDive.app` to Trash. Optional cleanup:
  - `~/Library/Application Support/OpenDive/` (Smart Turn + app settings)
  - `~/Library/Logs/OpenDive/` (runtime diagnostics)
  - Keychain entries under service `com.opendive.app`
  - FluidAudio model caches under `~/Library/Application Support/FluidAudio/` or `~/.cache/fluidaudio/` — only remove these if no other app uses them.

## 12. Troubleshooting

| Symptom | What to check |
| :--- | :--- |
| Voice icon is blue/orange but no transcript | Microphone permission; is another app using the mic; check that the menu bar button says **暂停监听** (meaning listening is active). |
| No speech response / no TTS | Check output volume and mute; TTS audio is separate from the model reply. |
| Permission switch is on but the app says missing | Quit all copies; keep one `/Applications` copy; reset old `Accessibility`/`ScreenCapture` TCC entries; reopen and re-grant; restart after Screen Recording. |
| Gatekeeper blocks launch | Right-click → Open, or allow in Privacy & Security. The build is ad-hoc signed. |
| Model download fails | Switch model mirror in Settings; check network; retry in the model window. |
| “401 / API key” error | Re-enter and save the key; test connection; confirm provider/model ID. |
| Gemini handshake says credits depleted | Billing issue at Google AI Studio; top up or use the default DeepSeek-compatible path. |
| Default wake shortcut opens Finder search | It is the same chord; set a custom wake shortcut in Settings, or click the notch/island. |
| App opens the wrong app on a near-miss | Speak the exact installed app name; ASR near-matches can resolve to a similar app name. |

If the issue is not listed, open a GitHub issue with the macOS version, app version, provider, and a short description of the last action. Do not paste API keys or private screen contents.

## 13. Known limitations (v0.1.0)

- Chinese-first UI; this guide and the README are bilingual.
- Apple Silicon only; no Intel build.
- Ad-hoc signed, not notarized.
- Screen Recording can require a quit/reopen, and stale TCC entries can mislead the onboarding switch.
- Default wake chord may conflict with Finder search.
- The app operates through accessibility and visual fallbacks; some custom-drawn apps or sites may not expose reliable controls.
- Gemini Live is optional and billing is handled by Google.
- LLM output and computer-use behavior can be unpredictable; keep a stop word / double-Esc handy and avoid unattended use on sensitive accounts.

For development, architecture details, and contribution guidelines, see the [README](../README.md) and [CONTRIBUTING.md](../CONTRIBUTING.md).
