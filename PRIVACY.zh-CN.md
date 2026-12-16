# 隐私说明

OpenDive 是本地优先、自带 Key（BYOK）的 macOS 应用。本文说明哪些数据留在你的 Mac 上，哪些会发送给你选择的模型服务商。

## 留在本地的数据

- **麦克风音频** 由 FluidAudio/CoreML 在端侧处理（LocalVQE、Silero VAD、Smart Turn、SenseVoice）。原始音频不会发送给 OpenDive 项目或模型服务商。
- **API Key** 存放在 macOS Keychain（`service = com.opendive.app`），不写入 `UserDefaults`、源码、日志或发布产物。
- **运行诊断** 写入本地 `~/Library/Logs/OpenDive/runtime-YYYY-MM-DD.jsonl`，可能包含指令与动作摘要，不会自动上传。
- **应用偏好设置** 保存在 `com.opendive.app` 的 `UserDefaults` 中。下载的模型位于 `~/Library/Application Support/` 与 FluidAudio 模型缓存；Smart Turn 模型位于 `~/Library/Application Support/OpenDive/Models/SmartTurn-v3.2/`。
- OpenDive **没有账户系统、分析、遥测或崩溃上报服务** 向项目发送数据。

## 会发送给模型服务商的数据

当 OpenDive 需要云端 Computer Use 推理时，会向你配置的服务商（DeepSeek、OpenRouter 或自定义端点）发送请求。请求可能包含：

- 当前语音指令；
- 最近动作历史与任务状态；
- 当前窗口的辅助功能摘要；
- 需要视觉定位时的当前窗口截图；
- 模型 ID 与请求设置。

服务商自身的隐私政策与数据保留条款适用。请勿在你不希望发送给该服务商的屏幕或账户上使用 OpenDive。

Gemini Live 是可选 Provider。启用时，其音频/文本/会话数据由 Google 按你的 Gemini API 条款处理。默认语音链路不使用 Gemini。

## 应用内的隐私保护

- 已知密码管理器在读取 AX 文本或截图前会被屏蔽。
- 安全输入框（`AXSecureTextField`）会被脱敏。
- 只有最新一次请求会附带截图；旧截图不会保留在发送给模型的对话历史中。
- 字幕只显示用户转写与助手最终可见回答，不显示隐藏的思维链。

## 删除数据

退出应用后删除：

- `/Applications/OpenDive.app`
- `~/Library/Application Support/OpenDive/`（Smart Turn 缓存）
- 应用偏好：`defaults delete com.opendive.app`（或删除应用的 defaults plist）
- `~/Library/Logs/OpenDive/`（本地诊断）
- Keychain 中 service 为 `com.opendive.app` 的条目
- 可选：`~/Library/Application Support/FluidAudio/` 与 `~/.cache/fluidaudio/` 下的 FluidAudio 模型缓存（仅在没有其他应用使用时删除）

## 网络访问

OpenDive 使用网络用于：

- 下载语音模型（FluidAudio ModelHub 与 Smart Turn 模型）；
- 你配置的云端推理端点；
- 启用时的可选 Gemini Live。

OpenDive 项目没有运营任何使用情况上报端点。

## 联系

隐私问题请开一个公开 GitHub Issue，但不要包含个人数据、API Key 或私人截图。安全漏洞披露见 [SECURITY.md](SECURITY.md)。
