<p align="center">
  <img src="docs/assets/icon.png" width="112" height="112" alt="OpenDive 图标">
</p>

<h1 align="center">OpenDive</h1>

<p align="center"><strong>用嘴操作 Mac。OpenDive 在本地听你说话，判断你什么时候说完，再用 AI 帮你操作桌面。</strong></p>

<p align="center">
  <a href="README.md">English</a> · <a href="README.zh-CN.md">简体中文</a>
</p>

<p align="center">
  <a href="https://github.com/yang-yizhe/OpenDive/stargazers">
    <img alt="GitHub stars" src="https://img.shields.io/github/stars/yang-yizhe/OpenDive?style=flat-square&label=Stars">
  </a>
  <a href="https://github.com/yang-yizhe/OpenDive/releases/latest">
    <img alt="最新版本" src="https://img.shields.io/github/v/release/yang-yizhe/OpenDive?style=flat-square&label=Release">
  </a>
  <a href="https://github.com/yang-yizhe/OpenDive/releases">
    <img alt="下载次数" src="https://img.shields.io/github/downloads/yang-yizhe/OpenDive/total?style=flat-square&label=Downloads">
  </a>
  <a href="LICENSE">
    <img alt="License: MIT" src="https://img.shields.io/badge/License-MIT-blue.svg?style=flat-square">
  </a>
  <img alt="平台：macOS 14+，Apple Silicon" src="https://img.shields.io/badge/macOS-14%2B%20%C2%B7%20Apple%20Silicon-black.svg?style=flat-square">
  <img alt="Swift 6" src="https://img.shields.io/badge/Swift-6-orange.svg?style=flat-square">
</p>

<p align="center">
  <a href="https://github.com/yang-yizhe/OpenDive/releases/latest">
    <img alt="下载最新 OpenDive DMG" src="https://img.shields.io/badge/Download-v0.2.0-111111?style=for-the-badge&logo=apple">
  </a>
</p>

<p align="center">
  <a href="https://yang-yizhe.github.io/OpenDive/"><strong>官网与四段演示视频 →</strong></a>
</p>

OpenDive 是一款 **100% 原生 Swift 6 macOS 桌面操控应用**。它把四层端侧全双工语音流水线、语义判停、统一坐标的桌面感知、本地极速通道、全屏悬浮批注和高频云端 Computer Use 串成一条链路：不需要 Python、Node.js、Electron、本地 WebSocket 服务或任何随附运行时。

> **当前版本：v0.2.0。** Apple Silicon 安装包（`.pkg` 与 `.zip`）见 [Releases](https://github.com/yang-yizhe/OpenDive/releases/latest)。当前为 ad-hoc 签名、未经过 Apple 公证；安装注意事项见下方 [安装](#安装)。

## 演示

四段真实屏幕短片已放在 [OpenDive 官网](https://yang-yizhe.github.io/OpenDive/)：

- **从浏览器到 2048** —— 打开 Edge，搜索 2048，打开结果并操作游戏。
- **用语音处理邮箱** —— 登录演示邮箱、打开收件箱和邮件、总结页面、写新邮件。
- **删文件先确认** —— 选中演示文件，让 OpenDive 删除，在安全确认出现后再确认。
- **天气，换个城市** —— 打开天气，查看深圳南山，搜索旧金山并打开天气。

## v0.2.0 新特性

- **四层全双工语音流水线**：切换为基于 Apple Silicon ANE 的本地流式 **Paraformer-large-zh（CoreML INT8）**，说话过程中实时输出流式部分转写；结合 macOS 硬件级 **VoiceProcessingIO AEC** 与**可逆 Ducking 打断**（播报中检测到人声先将音量压低至 15%，附和词如“嗯/好/ok”自动恢复音量，停止词或真实指令立即打断并执行）。
- **Voice-Light 私有抢跑提交门**：流式 `partial` 提前触发后台预感知与预推理，但所有桌面副作用动作与语音播报都在私有提交门前等待 Smart Turn 确认 `finalTranscript`；句末一致时 0ms 直接提交，改口时丢弃旧分支并复用 1.2 秒内的新鲜感知快照。
- **彻底消除系统“语音识别”权限弹窗**：移除苹果 `SFSpeechRecognizer` 兜底与 `NSSpeechRecognitionUsageDescription`，端侧语音识别不再触发系统语音识别 TCC 弹窗。
- **全链路坐标统一与多屏加固**：回滚下拉弹窗矩形合并截屏，统一截屏、OCR、归一化 `0...1` 点击与多屏叠加层的 `captureFrame` 坐标系（含外接副屏负坐标偏移）。
- **极速点击水波纹与全屏悬浮批注（`⌥D`）**：移除阻塞式点击瞄准框，点击立即执行并展示短暂的 Apple 风格水波纹；新增全屏悬浮自由绘制批注，工具条自动跟随鼠标所在显示器，支持参数化手绘红圈、箭头与图形标注。
- **发声层默认关闭**：默认采用静音字幕反馈（`voiceReplyEnabled = false`），未开启语音播报时跳过 Kokoro 模型预热，需要时可在设置中手动开启。

## 为什么是 OpenDive

- **按真实对话节奏工作，不是按一下才说一句。** Smart Turn v3.2 CoreML 判断一句话是否说完；“那个……呃……”这类停顿不会立刻截断。
- **能本地就本地。** 打开/切换应用、滚动、翻页、音量、停止词走零网络本地极速通道。
- **真的会操作桌面。** 读取 AX 树，AX 稀疏或画布场景使用 Set-of-Mark 截图，通过 AX/CGEvent 三层降级完成点击、输入、快捷键、滚动和跨应用任务。
- **认真防连点。** 动作幂等锁、动作后稳定窗、窗口/弹窗变化时作废旧动作、步数限制和无进展熔断协同工作。
- **默认快，难时再想。** DeepSeek 默认关闭思考；复杂跨应用任务首轮临时开启思考，之后立即降回快模式；连续无变化/失败时也会临时升档。
- **隐私由架构保证。** 音频在本地处理；只有当前感知结果和你的指令会发给所配置的模型服务。API Key 存在 macOS Keychain，不写入仓库。
- **操作过程可见，但不抢焦点。** 刘海/灵动岛与中心字幕显示双端对话；字幕面板采用 `.nonactivatingPanel`，不会把焦点从当前应用抢走。
- **模型自带。** 支持 DeepSeek 官方、OpenRouter 或任意 OpenAI 兼容端点；Gemini Live 作为干净隔离的可选 Provider 保留。

## 工作方式

```mermaid
flowchart LR
    MIC[麦克风 + VoiceProcessingIO AEC] --> VQE[LocalVQE] --> VAD[Silero VAD]
    VAD --> ASR[Paraformer-large-zh INT8 ANE 流式 ASR]
    VAD --> ST[Smart Turn v3.2 CoreML]
    ASR -- partial --> SPEC[Voice-Light 私有抢跑分支]
    ST -- final 确认 --> GATE{私有提交门}
    SPEC --> GATE
    GATE --> FP{本地极速通道}
    FP -- 命中 --> EXE[动作执行器 + 水波纹 / 笔迹]
    FP -- 未命中 --> CUA[DeepSeek-V4.1-Flash CUA]
    CUA --> PER[AX 树 + 统一 captureFrame 视觉]
    PER --> CUA
    CUA --> EXE
    EXE --> MAC[macOS 桌面]
    GATE -. 可选 TTS .-> TTS[Kokoro TTS / 可逆 Ducking]
```

| 层级 | 实际发生的事情 |
| :--- | :--- |
| **听觉层（端侧流式）** | macOS 硬件 `VoiceProcessingIO` AEC → FluidAudio LocalVQE → Silero VAD → **Paraformer-large-zh（CoreML INT8 ANE）** 实时输出流式 `partial` 与本地 `final`（彻底告别系统语音识别弹窗）。 |
| **语义判停** | VAD 在约 150ms 静音后给出候选终点，交由 Smart Turn（16.8MB，CPU 推理）判断。`p ≥ 0.5` 才放行；低于阈值继续保持同一话轮；另有最长等待兜底。 |
| **本地极速通道** | 打开/切换应用、网址、滚动、上一页/下一页、静音/音量、停止词在本地直接执行，不发云端请求。 |
| **云端 CUA** | 将 AX 全量摘要与最新 Set-of-Mark 图发送给 DeepSeek，动作以 NDJSON 流式返回并实时执行。 |
| **防连点护栏** | 动作幂等锁、每个副作用动作后的 200ms 稳定窗、窗口/弹窗变化时作废剩余动作、单步任务自动收尾、步数/无进展熔断。 |
| **可观测性** | `~/Library/Logs/OpenDive/runtime-YYYY-MM-DD.jsonl` 记录 Smart Turn 概率/耗时、极速通道命中、DeepSeek TTFT、思考升档、护栏拦截、任务 StopReason 与休眠事件。 |

## 安装

系统要求：**macOS 14 Sonoma 或更新版本**、**Apple Silicon（arm64）**、可用麦克风，以及一个 DeepSeek 兼容的 API Key（或本地 OpenAI 兼容端点）。

1. 打开 [最新 Release](https://github.com/yang-yizhe/OpenDive/releases/latest)，下载 `OpenDive-v0.2.0-arm64.pkg`（安装包）或 `OpenDive-v0.2.0-arm64.zip`。
2. 运行 `.pkg` 安装包，或解压 `.zip` 后将 **OpenDive** 拖入 **Applications**。
3. 当前社区构建为 **ad-hoc 签名、未公证**。若被 Gatekeeper 拦截，请右键应用 → **打开**，或在 **系统设置 → 隐私与安全性** 中允许。
4. 启动 OpenDive。它是菜单栏应用，在菜单栏寻找闪光/放大镜图标。

安装包约 9MB。语音模型不随包分发，首次使用时会自动下载（见下文）。

### 首次运行清单

1. **授予三项权限**（在应用的权限引导窗口里）：
   - **麦克风**：本地语音识别。
   - **辅助功能**：读取 AX 树、模拟点击、全局急停。
   - **录屏权限**：AX 稀疏场景的 Set-of-Mark 截图。
   - 打开 **录屏权限** 后需要退出并重新打开 OpenDive。如果开关显示“已开”但应用仍提示未授权，通常旧构建留下了 TCC 条目；先确认只保留一份 OpenDive，再用 `tccutil reset ScreenCapture com.opendive.app` 重置旧条目，重新打开权限并重启应用。
   - 只保留 `/Applications` 里的这一份 OpenDive。`build/` 里的旧副本会让 TCC 和 Spotlight 产生混淆。
2. **下载语音模型**：在语音模型窗口下载 FluidAudio 模型组（Silero VAD、LocalVQE、Paraformer-large-zh INT8；Kokoro TTS 默认关闭可按需下载）。支持 Hugging Face 官方源、HF-Mirror 与自定义镜像。Smart Turn v3.2（约 17MB）会在首次使用时自动下载。
3. **填写 API Key**：菜单栏 → **设置** → 选择 DeepSeek 官方 / OpenRouter / 自定义端点，填写 Base URL、Model ID、API Key，保存到钥匙串并点击 **测试连接**。
4. **开始监听**：菜单栏面板 → **开启语音监听**。默认唤醒快捷键为 `option+cmd+space`，但在部分 macOS 版本上会和 Finder 搜索冲突；如遇冲突请在 **设置 → 唤醒快捷键** 中换一个组合。点击刘海/灵动岛区域也能唤醒休眠中的语音监听。

> **关于 macOS 27 的录屏权限：** 系统开关可能已经显示为打开，但当前进程仍沿用旧授权。授权后请退出并重新打开应用。该提示在后续版本中会继续改进。

## 使用方式

自然说话即可，例如：

| 说 | 会发生什么 |
| :--- | :--- |
| “打开 Edge” / “打开 Edge 浏览器” | 本地极速通道启动或切到 Edge。 |
| “打开 https://example.com” | 本地极速通道打开网址。 |
| “向下滚动” | 本地执行一次滚动。 |
| “下一页” | 本地执行一次 Page Down，只触发一次，不连点。 |
| “音量调大” / “静音” | 本地系统音量动作。 |
| “点一下提交” | 感知 → 模型动作；单步任务在界面变化后自动收尾。 |
| “一直玩 2048 到我说停” | 高频视觉刷新与连续操作；说“停”即可停止。 |
| “把这一页用一句话总结给我” | 复杂任务首轮思考，后续微操回到极速模式。 |
| “停” / “停止” | 立即停止当前任务。 |

**安全与控制：**
- **双击 Esc** 是全局急停：取消流、释放修饰键、停止 TTS、清空动作队列。
- **Drive** 模式下，OpenDive 思考或执行期间物理鼠标移动 >30px 会自动交还控制权。
- **Dry-run** 只显示点击位置与提示，不执行真实操作。
- **Background** 在浏览器之外优先使用 AX 静默执行；浏览器仍强制走 CGEvent，避免假成功。
- OpenDive 播报时，只有明确停止词、明确新指令或双击 Esc 能打断它；普通环境语音不会自打断。

**休眠与唤醒：** 连续 5 分钟无语音且没有活跃后台任务时，OpenDive 释放麦克风并把灵动岛折叠进刘海。点击刘海/灵动岛或按唤醒快捷键即可恢复监听。语音模型保持热态，恢复时不需要重新加载。

## 隐私与安全

OpenDive 采用 **BYOK（自带 Key）**，没有遥测、账户系统或内置 API Key。

- 麦克风音频用 FluidAudio/CoreML 本地处理，不会把原始音频发给模型服务。
- 需要云端 CUA 时，会发送当前用户指令、最近动作历史、当前窗口 AX 摘要，以及必要时的最新 Set-of-Mark 截图到你配置的端点。
- API Key 存放在 macOS Keychain（`service = com.opendive.app`），不写入 `UserDefaults`、日志或代码仓库。
- 隐私黑名单应用与安全输入框会在读取 AX 文本或截图前被屏蔽。
- 应用以非激活面板方式运行，灵动岛与字幕不会抢走前台应用焦点。
- 漏洞协调披露方式见 [SECURITY.md](SECURITY.md)。

## 模型与网络下载

OpenDive 在运行时下载开源模型，模型文件不在本仓库中：

| 模型 | 用途 | 来源 |
| :--- | :--- | :--- |
| Silero VAD、LocalVQE v1.3、Paraformer-large-zh INT8 ANE、Kokoro ANE（可选） | 本地全双工语音链路 | FluidAudio ModelHub（`FluidInference/paraformer-large-zh-coreml`，Hugging Face / HF-Mirror / 自定义镜像） |
| Smart Turn v3.2 CoreML（8M 参数） | 语义判停 | [`aufklarer/Smart-Turn-v3.2-CoreML`](https://huggingface.co/aufklarer/Smart-Turn-v3.2-CoreML)（BSD-2-Clause） |

Smart Turn 缓存位置：

```text
~/Library/Application Support/OpenDive/Models/SmartTurn-v3.2/
```

应用会先尝试 `huggingface.co`，失败后自动回退 `hf-mirror.com`；模型加载失败时回退固定静音超时，不会卡住语音。

## 从源码构建

要求：macOS 14+、Apple Silicon、Swift 6.2+（v0.1.0 使用 Xcode 27 / Swift 6.4 构建）。除非需要重新生成工程，否则不要求安装 XcodeGen。

```bash
# 运行 90 项自测
swift build --product OpenDiveSelfTest
.build/debug/OpenDiveSelfTest

# 调试版应用
swift build --product OpenDive

# 生成 ad-hoc 签名的 .app 与 DMG
chmod +x scripts/build_dmg.sh
./scripts/build_dmg.sh

# 修改 project.yml 后重新生成 Xcode 工程
xcodegen generate
```

`scripts/build_dmg.sh` 在选中可用 Xcode 时走 `xcodebuild archive`，否则回退到 SwiftPM Release 打包。可通过 `OPENDIVE_USE_XCODEBUILD=0` 强制使用 SwiftPM。脚本会在 `build/` 生成 `.app`、在 `dist/` 生成 DMG，并默认删除重复的 build app。

可选的签名/公证变量（`OPENDIVE_SIGN_IDENTITY`、`NOTARYTOOL_PROFILE`、`OPENDIVE_KEEP_BUILD_APP` 等）见脚本头部。

## 文档

- [官网与演示视频](https://yang-yizhe.github.io/OpenDive/)
- [用户手册（中文）](docs/USER_GUIDE.zh-CN.md) · [User guide (English)](docs/USER_GUIDE.md)
- [隐私说明（中文）](PRIVACY.zh-CN.md) · [Privacy](PRIVACY.md)
- [参与贡献](CONTRIBUTING.md) · [安全披露](SECURITY.md)
- [更新日志](CHANGELOG.md) · [v0.2.0 发布说明](docs/releases/v0.2.0.md)
- [第三方许可](THIRD_PARTY_LICENSES.md)

## 已知限制（v0.2.0）

- 首次公开发布，UI 文案和个别网站边界场景仍可能有粗糙之处。
- 仅 Apple Silicon；没有 Intel 构建。
- ad-hoc 签名、未公证：首次启动可能需要右键 → 打开。
- 录屏权限可能要求退出重开；旧构建留下的 TCC 条目会让开关状态产生误导。请只保留一份应用，必要时重置旧条目。
- 默认唤醒快捷键 `option+cmd+space` 可能与 Finder 搜索冲突；请在设置中换一个组合，或点击刘海/灵动岛唤醒。
- 端侧流式 ASR 后的应用名模糊匹配，在识别结果接近其他已安装应用名时可能选到相似应用；请把应用名说清楚或使用精确名称。
- v0.1.0 界面文案以中文为主；README 与用户手册提供中英文。
- Gemini Live 为可选 Provider，由 Google 计费；默认链路是本地语音级联 + DeepSeek 兼容 CUA。

## 许可证与致谢

MIT，见 [LICENSE](LICENSE)。FluidAudio、AXorcist、Smart Turn v3.2 等第三方许可与声明见 [THIRD_PARTY_LICENSES.md](THIRD_PARTY_LICENSES.md)。

OpenDive 是独立项目，与 Apple、DeepSeek、Google 及其所依赖的上游开源项目没有隶属关系。模型名称与商标归各自权利人所有。

如果 OpenDive 对你有帮助，欢迎点一个 ⭐。
