# 说说

版本：`v2.1` / build `39`

说说是一个 iOS AI 语音输入法原型，目标是复刻 Typeless/豆包输入法一类的核心体验：用户自然说出大段内容后，系统将语音转写、清洗、归纳，并输出可直接发送的消息、邮件或笔记。

当前版本包含主 App、“说说” Keyboard Extension、Live Activity/灵动岛状态和 PiP 驻留实验路径。键盘点击录音时会尝试拉起主 App 准备“免跳转待机”，同时按飞书技术文档建议采集宿主线索：优先尝试 `_hostBundleID` / `__hostBundleIdentifier` 这类运行时字段，其次尝试 audit token 签名/entitlement、宿主 PID、PID 进程名映射。主 App 会基于 `VoiceSession` 和白名单 URL scheme 尝试回跳；如果没有识别到可回跳宿主，会保留在说说并记录原因，不再把回桌面作为直接方案兜底。iOS 是否能从主 App 自动返回原宿主输入框仍受系统限制，详见 `docs/KNOWN_ISSUES.md`。

## 核心能力

- 语音录制：主 App 使用硬件原生格式的 `AVAudioEngine` tap，在回调内同步转换并写入 16kHz 单声道 PCM WAV。
- ASR Provider：当前设置页仅保留豆包流式语音识别 2.0 与小米 MiMo-V2.5-ASR。
- 豆包 ASR：已接入 WebSocket 二进制协议路径，支持新式 `X-Api-Key` 配置；仍需继续真机长语音和异常帧验证。
- 小米 MiMo ASR：通过 `/chat/completions` + base64 WAV 输入。
- 三模型编排：语音识别模型 + 快速大模型 + 高级大模型。
- Typeless 风格输出：快速清洗口语稿，必要时升级高级模型做结构化归纳。
- 键盘扩展：说说语音按钮、状态刷新、删除、系统键盘切换入口、自动插入最新整理结果。
- App Group：主 App 与键盘扩展共享请求时间戳、处理状态与整理结果。
- 配置备份：设置页支持导入/导出 JSON 配置，覆盖 ASR、LLM、Base URL 与 API Key。
- 个人词典：设置页提供个人词典入口，支持术语/人名管理和候选错词确认。
- 用量统计：本地记录日/周/月使用次数、字数、时长、连续天数与近 7 天趋势，不上传云端。
- 调试日志：默认隐藏，保留最近 7 天，可复制或分享，用于定位录音、ASR 与 LLM 链路问题。
- 失败恢复：识别失败后保留录音，可从首页重新识别；最近 20 条结果可在设置中恢复。
- 返回宿主诊断：键盘会记录 `_hostBundleID` / audit token / `_hostPID` / PID 进程名等宿主线索，主 App 会尝试 session、PID bundle、PID process name 到白名单 scheme 的回跳路径并记录完整结果。
- 强触觉交互：录音开始/结束使用不同的双段反馈；删除、连续删除与上滑清空各有清晰可辨的触觉节奏。
- 强录音态：键盘与主 App 统一显示红色 `REC`、等宽计时、实时波形、呼吸光晕和明确停止符号。
- 键盘快捷操作：麦克风下方提供“发送”，删除键下方提供独立换行键；不显示 `@` 按钮。
- MiMo/OpenAI-compatible 云端调用：支持填写到 `/v1`，也支持直接填写完整 `/v1/chat/completions` 地址。

## 快速开始

```bash
./run.command
```

或手动：

```bash
xcodegen generate
open Shuoshuo.xcodeproj
```

> 模拟器麦克风输入受限，建议用真机体验完整语音效果。
> 真机使用键盘扩展需要在 Signing & Capabilities 中配置 App Group：`group.com.hugoguan.shuoshuo`。

## 架构（当前真实数据流）

```text
键盘按钮 -> App Group 请求状态 -> 主 App 待机/录音/ASR/润色 -> App Group 结果 -> 键盘自动插入
```

| 层 | 文件 | 当前实现 | 说明 |
|---|---|---|---|
| 录音 | `Sources/Audio/AudioRecorder.swift` / `PCM16AudioWriter.swift` | AVAudioEngine 硬件格式 tap + 同步 16kHz PCM 转换写盘 | 不让 tap buffer 跨线程逃逸，停止时与写盘互斥 |
| 转写 | `Sources/Transcribe/` | DoubaoStreamingASRTranscriber / XiaomiMiMoASRTranscriber | Apple/Whisper/OpenAI-compatible 旧类仍在源码中，但设置页不再暴露 |
| 归纳 | `Sources/Polish/` | OnDevicePolisher / ShuoshuoCloudPipeline | 端侧兜底 + 云端 Quick/Pro 编排 |
| 编排 | `Sources/App/DictationViewModel.swift` | 录音、转写、润色、保存共享结果 | 键盘触发入口在这里转入主流程 |
| 主界面 | `Sources/Views/ContentView.swift` | 设置、录音、免跳转待机、回宿主策略 | 待机当前是后台任务 + 轮询，不再用静音音频 |
| 键盘扩展 | `KeyboardExtension/` | 状态展示、请求写入、自动插入 | 键盘内不直接录音 |

## 键盘扩展

当前键盘扩展实现：

- 说说语音面板：品牌、语音/EN/拼分段、主麦克风按钮、删除键。
- 结果卡片：从 App Group 读取主 App 生成的整理结果；不再提供键盘内“插入/复制”按钮，完成后走自动插入。
- 系统键盘切换：`EN` / `拼` 调用 `advanceToNextInputMode()` 切到用户已启用的下一个系统键盘。
- App Group：主 App 写入 `group.com.hugoguan.shuoshuo`，键盘扩展读取请求、状态和结果。

限制：

- iOS 第三方键盘扩展不能访问麦克风，因此录音/ASR/LLM 仍由主 App 执行。
- 不能直接嵌入 iOS 系统英文/拼音键盘，只能提供切换入口。
- 当前通过 `shuoshuo://record?autoStart=1`、responder-chain、`UIApplication.openURL` runtime 和 `extensionContext.open` 多路径尝试唤起主 App；回跳侧会尝试 session 候选、KVC 宿主 bundle、audit token、PID 反查、PID 进程名映射和白名单 scheme，但 iOS 不保证第三方键盘能自动返回原宿主 App。
- 真机调试需要在系统设置中启用“说说”键盘并打开“允许完全访问”。

## 云端模型配置

设置页打开“使用云端润色”，填 Base URL / API Key，并配置：

- 语音识别模型：豆包流式语音识别 2.0 或小米 MiMo-V2.5-ASR。
- 快速大模型：低延迟清洗，去口水词、断句、补标点、处理改口。
- 高级大模型：深度理解归纳，生成说说风格最终输出。
- 编排模式：极速模式、智能模式、高级模式。

当前规则：

- 快速大模型和高级大模型始终只使用“云端配置 (OpenAI 兼容)”里的 Base URL 和 API Key。
- 允许手动填写任意模型名，不再因为模型名是 `mimo-*` 自动切到单独的 MiMo ASR 配置。
- 云端 Base URL 既可以填 `https://.../v1`，也可以直接填 `https://.../v1/chat/completions`。
- 小米 MiMo ASR 仍使用设置页里的独立 ASR Base URL / API Key。

云端模式文本会发送到服务商，敏感内容请用端侧模式或谨慎配置。

## 阶段路线

- [x] 阶段 0：纯主 App 验证归纳体验。
- [x] 阶段 1：键盘扩展 + App Group 往返。
- [x] 阶段 1.5：豆包/MiMo ASR 配置与基础接入。
- [x] 阶段 1.6：键盘 UX 升级（录音实时波纹、强震动、UI 精简、App 不自动启麦）。
- [x] 阶段 1.7：品牌迁移为“说说”、配置导入导出、个人词典入口、回键盘后自动录音状态机。
- [ ] 阶段 2：继续验证飞书方案中的宿主识别与白名单 scheme 回跳能力；优化 ASR+LLM 链路速度。
- [ ] 阶段 3：按 App 调语气 / 翻译 / 选中文本语音编辑。

## 文档

- [文档索引](docs/DOCUMENTATION_INDEX.md)
- [架构文档](docs/ARCHITECTURE.md)
- [代码文档](docs/CODE_GUIDE.md)
- [功能文档](docs/FEATURE_MAP.md)
- [运行手册](docs/RUNBOOK.md)
- [AI 交接上下文](docs/AI_CONTEXT.md)
- [已知问题与交接清单](docs/KNOWN_ISSUES.md)

## 最近验证

```bash
xcrun --sdk macosx swiftc tests/AudioWriterRegressionTests.swift Sources/Audio/PCM16AudioWriter.swift Sources/Audio/AudioStandbyRecoveryPolicy.swift Sources/Shared/InteractionFeedback.swift Sources/Shared/DeleteGestureStateMachine.swift Sources/Shared/KeyboardTextCommand.swift Sources/Shared/RecordingRequestTracker.swift Sources/Shared/ShuoshuoSharedStore.swift Sources/Shared/HostAppReturner.swift Sources/Shared/VoiceSession.swift Sources/Recovery/DictationRecoveryStore.swift -o /tmp/shuoshuo-regression-tests && /tmp/shuoshuo-regression-tests
xcodebuild -project Shuoshuo.xcodeproj -scheme Shuoshuo -destination 'generic/platform=iOS' -configuration Debug build
xcodebuild -project Shuoshuo.xcodeproj -scheme Shuoshuo -configuration Debug -destination 'id=C435F99D-3A2D-5916-9325-3365E6B875E5' -derivedDataPath build/DerivedData build
```

PCM、待机恢复、配置导入导出、键盘 openURL 兜底、回键盘后自动录音、KVC 宿主识别、audit token 诊断、PID 进程名映射等回归测试通过；真机 Debug 构建和安装已通过（`HUGO's iPhone Pro Max`）。产品目标里的“系统自动返回原宿主输入框”仍需继续真机验证。
