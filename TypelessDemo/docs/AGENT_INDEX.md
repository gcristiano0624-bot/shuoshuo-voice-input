# AI Agent Index

> 面向 **其他 AI Agent** 的入口索引，告诉你要读哪些文档、读哪些代码、按什么顺序读。
> 人类用户请改看 `docs/DOCUMENTATION_INDEX.md`；如果你只想读一段紧凑的项目背景，请改看 `docs/AI_CONTEXT.md`。
>
> 触发场景：一个新的 AI agent 被指派来修改、调试、扩展或审查本项目（"说说" iOS 语音输入法）。

## 0. 速查卡片（30 秒读完）

- **项目名**：说说（Shuoshuo）。源码根目录：`TypelessDemo/`。
- **当前版本**：`v2.1`（build `39`，`MARKETING_VERSION=2.1`，`CURRENT_PROJECT_VERSION=39`）。
- **Bundle IDs**：
  - 主 App：`com.hugoguan.shuoshuo`
  - 键盘扩展：`com.hugoguan.shuoshuo.keyboard`
  - 灵动岛 Widget：`com.hugoguan.shuoshuo.widget`
- **App Group**：`group.com.hugoguan.shuoshuo`（主 App、键盘扩展、Widget 三端共享，必须一致）。
- **URL Scheme**：`shuoshuo://record?autoStart=1`（已从历史 `typetype://record` 迁移）。
- **构建工具链**：`xcodegen` → `xcodebuild`（不要手动改 `.xcodeproj`，改 `project.yml` 后跑 `xcodegen generate`）。
- **部署目标**：iOS 17.0+。
- **白名单回跳 scheme**：`weixin / mqq / dingtalk / feishu / slack / tg / weibo / snssdk1233 / xhsdiscover / bilibili / message / mobilenotes`（声明在 `project.yml` 的 `LSApplicationQueriesSchemes`）。

## 1. 三条硬约束（先看这个再动手）

1. **iOS 第三方键盘扩展不能访问麦克风**，录音/ASR/LLM 全部由主 App 执行，键盘只做状态展示 + 自动插入。
2. **iOS 没有公开 API 让第三方键盘"自动返回原宿主输入框"**。当前实现是飞书方案的多级 best-effort 链路（KVC → audit token → PID → proc_name → 白名单 scheme），不要把它当作已解决的问题写注释或文档。
3. **不要再启用静音音频保活**。历史 `OSStatus 560557684`（`!int`）音频会话冲突就是这条路径引出的。当前待机用 `后台任务 + 定时轮询` 实现。

## 2. 必读顺序（按这个顺序读，不要跳）

| 步骤 | 文档 / 文件 | 读完应该能回答什么 |
| --- | --- | --- |
| ① 项目是什么 | `README.md` | 产品目标、当前功能总览、阶段路线、限制 |
| ② 当前实现状态 | `docs/AI_CONTEXT.md` | 紧凑版"现在做到了哪一步、未做到哪一步" |
| ③ 整体架构 | `docs/ARCHITECTURE.md` | Target 划分、运行时数据流、启动/待机/回跳流程 |
| ④ 代码地图 | `docs/CODE_GUIDE.md` | 每个 Swift 文件负责什么、模块划分、编码规则 |
| ⑤ 已实现功能与缺口 | `docs/FEATURE_MAP.md` | 哪些做完、哪些部分可用、哪些未做 |
| ⑥ 已知问题 | `docs/KNOWN_ISSUES.md` | 飞书方案调试历史、设备日志检查清单、`OSStatus 560557684` |
| ⑦ 下一步路线 | `docs/NEXT_STEPS.md` | 最高优先级、ASR 待办、产品功能、工程质量 |
| ⑧ 运行手册 | `docs/RUNBOOK.md` | 构建命令、真机验证步骤、发布流程、常见失败 |
| ⑨ 跳转技术细节 | `docs/ios_voice_keyboard_jumpback_note.md` | 飞书方案的设计落地、白名单 scheme、关键日志关键字 |
| ⑩ 跳转变更历史 | `docs/superpowers/specs/2026-06-25-host-app-return-design.md` | v1.17→v2.1 之间历次设计与回退（参考价值，历史部分带"historical note"标记） |
| ⑪ 最近变更 | `CHANGELOG.md` | v2.1 新增了 KVC/audit/PID/proc_name、白名单 scheme 合并、悬浮回退移除 |
| ⑫ 人类入口 | `docs/DOCUMENTATION_INDEX.md` | 给人类读的索引；如需写 PR 描述或 release notes 时可参考 |

## 3. 代码定位：按任务找文件

### 3.1 录音链路（硬件 tap → WAV）

- `Sources/Audio/AudioRecorder.swift` — 麦克风权限、`AVAudioSession`、tap 生命周期。
- `Sources/Audio/PCM16AudioWriter.swift` — 同步硬件格式 → 16kHz 单声道 Int16 → WAV。**tap buffer 不能跨线程逃逸**这条不变量在这里守住。
- `Sources/Audio/AudioStandbyRecoveryPolicy.swift` — 音频引擎复用/重建策略。
- `Sources/Shared/InteractionFeedback.swift` — 触觉模式（开始/结束/删除/清空）。
- `Sources/Shared/DeleteGestureStateMachine.swift` — 删除手势状态机。

### 3.2 ASR（语音转写）

- `Sources/Transcribe/Transcriber.swift` — 协议和错误。
- `Sources/Transcribe/DoubaoStreamingASRTranscriber.swift` — 豆包流式 ASR 2.0 WebSocket 二进制协议（真机仍有边界 case 待验）。
- `Sources/Transcribe/XiaomiMiMoASRTranscriber.swift` — 小米 MiMo-V2.5-ASR（HTTP + base64 WAV）。
- ⚠️ 仍在源码中但设置页不暴露：`AppleTranscriber.swift` / `CloudASRTranscriber.swift` / `WhisperKitTranscriber.swift`。**别在用户文档里宣称它们可用**。

### 3.3 润色（LLM）

- `Sources/Polish/Polisher.swift` — 协议和 Prompt 模板（迭代 Prompt 改这里）。
- `Sources/Polish/OnDevicePolisher.swift` — 端侧优先 + 规则兜底。
- `Sources/Cloud/ShuoshuoCloudPipeline.swift` — Quick + Pro 编排（Fast / Smart / Advanced 三种模式）。
- `Sources/Cloud/OpenAICompatibleClient.swift` — 通用 OpenAI 兼容 Chat Completions 客户端。
- ⚠️ `Sources/Polish/CloudPolisher.swift` 已被 `ShuoshuoCloudPipeline` 取代，可清理。
- ⚠️ **云端配置规则**：Quick / Pro 始终用 `云端配置 (OpenAI 兼容)` 的 Base URL + API Key；不再因为模型名以 `mimo-` 开头而切到独立 MiMo ASR 配置。MiMo ASR 走独立 ASR 配置。

### 3.4 启动 → 待机 → 回跳（最复杂的一段）

- `KeyboardExtension/KeyboardViewController.swift` — `openMainAppForRecording()`、KVC / audit / PID / proc_name 宿主线索采集、多路径 URL 拉起（responder-chain → `UIApplication.openURL` runtime → `openURL:options:completionHandler:` → `extensionContext.open`）。
- `KeyboardExtension/ShuoshuoKeyboardView.swift` — SwiftUI 面板。**结果卡片没有"插入/复制"按钮**——完成后走自动插入。
- `Sources/Views/ContentView.swift` — `handleDeepLink(_:)`、`prepareImmediateKeyboardReturnForAutoStartIfNeeded()`、`startVoiceStandby()`、`returnToHostIfNeeded()`、`handleStandbyRequests()`。
- `Sources/Shared/HostAppReturner.swift` — `bundleIdentifier(forProcessId:)`、`processName(forProcessId:)`、`bringToFront(bundleId:)`。
- `Sources/Shared/VoiceSession.swift` — `ReturnTargetResolver`、hostKey 映射（weixin / qq / feishu / xhsdiscover…）。
- `Sources/App/URLSchemeReturner.swift` — 白名单 URL scheme 解析 + 异步 `UIApplication.open`。
- `Sources/App/AppSettings.swift` — 合并后的"免跳转待机"启动模式枚举（兼容旧值 `.backgroundStandby` / `.returnToHost`）。
- `Sources/App/DictationViewModel.swift` — 录音/转写/润色编排 + 共享结果写入。

### 3.5 App Group 共享状态

- `Sources/Shared/ShuoshuoSharedStore.swift` — 唯一边界。共享字段：`standbyRequestAt` / `recordingRequestAt` / `recordingStopRequestAt` / `keyboardDeferredRecordingRequestedAt` / `currentVoiceSession` / `insertedResultAt` / `phase` / `statusMessage` / `rawText` / `polishedText`。

### 3.6 设置 / 统计 / 词典 / 恢复

- `Sources/Views/SettingsView.swift` — 设置入口；包括 JSON 导入/导出。
- `Sources/Views/DictionaryManagerView.swift` — 个人词典。
- `Sources/Views/StatsView.swift` — 本地用量统计。
- `Sources/Views/RecoveryHistoryView.swift` — 最近 20 条结果与失败恢复。
- `Sources/Recovery/DictationRecoveryStore.swift` — 失败录音保留 + 一键重试。
- `Sources/Shared/PersonalDictionary.swift` — 个人词典 + 候选错词。

### 3.7 灵动岛 / 浮窗（第二套驻留方案，**不是**主回跳路径）

- `Sources/App/LiveActivityManager.swift`
- `Sources/App/PictureInPictureKeepAliveManager.swift`
- `ShuoshuoWidget/`
- `Sources/LiveActivity/`

### 3.8 回归测试

- `tests/AudioWriterRegressionTests.swift` — PCM 时长一致性、待机恢复、键盘 openURL 兜底、回键盘后自动录音、KVC 宿主识别、audit token 诊断、PID 进程名映射、模式合并。

## 4. 修改前的最小检查清单

按顺序执行，不要跳步：

1. **读一遍**你要修改的文件（CLAUDE.md 要求，强制）。
2. **判断影响面**：
   - 改了 App Group 字段 → 主 App / 键盘扩展 / Widget 三端都要同步。
   - 改了 `AVAudioSession` 类别或静音保活路径 → 必须用 `OSStatus 560557684` 历史教训反向验证。
   - 改了 `HostAppReturner` / `VoiceSession` / `URLSchemeReturner` → 同步 `docs/ios_voice_keyboard_jumpback_note.md`。
   - 改了启动模式枚举 → 兼容旧值 `.backgroundStandby` / `.returnToHost`。
   - 改了 ASR 客户端或 Cloud 客户端 → 检查 `Base URL` 同时兼容 `/v1` 与完整 `/v1/chat/completions` 的写法。
3. **同步文档**（按 `docs/CODE_GUIDE.md` 末尾的规则）：
   - `CHANGELOG.md`
   - `docs/RELEASE_NOTES.md`
   - `docs/AI_CONTEXT.md`
   - `docs/KNOWN_ISSUES.md`（仅当影响回跳链路）
   - 若行为变化较大：`docs/DOCUMENTATION_INDEX.md` / `docs/FEATURE_MAP.md` / `docs/NEXT_STEPS.md` / `docs/RUNBOOK.md`。
4. **构建/测试**：
   - `xcodegen generate`
   - 真机构建：见 `docs/RUNBOOK.md` §Device Validation。
   - 回归测试：`tests/AudioWriterRegressionTests.swift`（用 `swiftc` 命令行跑，见 `README.md` 末尾）。
5. **版本号**：`MARKETING_VERSION` 与 `CURRENT_PROJECT_VERSION` 在 `project.yml` 中同步递增；App 与 Keyboard 版本号保持一致。
6. **不要**：自动 commit / push / tag / release / merge。

## 5. 设备验证日志关键字（出问题就 grep 这个）

`docs/KNOWN_ISSUES.md` 列出完整顺序，这里给最常搜的几个：

```text
keyboard host bundleId=... source=kvc
keyboard audit token signingIdentifier=...
keyboard audit token entitlement appIdentifier=...
keyboard captured host PID=...
keyboard resolved host PID=... processName=... hostKey=...
returnToHost candidates ... pidName=...
returnToHost attempts ...
return failed mode=standbyReturn keep foreground
OSStatus 560557684
```

## 6. 常见误判（别踩这些坑）

- ❌ 把"键盘点击 → 短暂看到 说说 → 自动回到原 App"当成已实现功能。**目前仍然依赖用户手动切回宿主 App**。
- ❌ 在 Keyboard Extension 中读麦克风 / 跑 ASR / 跑 LLM。
- ❌ 因为模型名是 `mimo-*` 就把云端请求切到 MiMo ASR 配置。
- ❌ 在 standby 期间播放静音音频。
- ❌ 启动回跳时使用 `UIApplication.shared.perform(Selector("suspend"))` 直接退到桌面（v1.20 已移除）。
- ❌ 让 Quick / Pro 走独立 MiMo 配置（应始终走 OpenAI 兼容云端配置）。
- ❌ 在 `CloudPolisher` 上继续开发（已废弃）。
- ❌ 在文档里宣称 Apple/OpenAI-compatible ASR 仍可用（设置页不暴露）。

## 7. 任务路由

| 你被指派的修改 | 必读文件（除第 2 节基线外） |
| --- | --- |
| ASR 协议 / 解析 | `Sources/Transcribe/Transcriber.swift` + 目标客户端 + `CHANGELOG.md` v1.16 / v2.1 |
| LLM 编排 / Prompt | `Sources/Cloud/ShuoshuoCloudPipeline.swift` + `Sources/Polish/Polisher.swift` + `docs/FEATURE_MAP.md` |
| 回跳 / 启动链路 | `docs/ios_voice_keyboard_jumpback_note.md` + `docs/KNOWN_ISSUES.md` + §3.4 列出的所有文件 |
| 键盘 UI / 自动插入 | `KeyboardExtension/KeyboardViewController.swift` + `KeyboardExtension/ShuoshuoKeyboardView.swift` + `Sources/Shared/ShuoshuoSharedStore.swift` |
| 录音 / PCM | `Sources/Audio/AudioRecorder.swift` + `Sources/Audio/PCM16AudioWriter.swift` + `tests/AudioWriterRegressionTests.swift` |
| App Group / 共享状态 | `Sources/Shared/ShuoshuoSharedStore.swift`（注意三端都要同步） |
| 设置页 / 配置 | `Sources/Views/SettingsView.swift` + `Sources/App/AppSettings.swift` |
| Live Activity / PiP | `Sources/App/LiveActivityManager.swift` + `Sources/App/PictureInPictureKeepAliveManager.swift`（明确告知不是回跳主方案） |
| 发布 / 打包 | `docs/RUNBOOK.md` + `CHANGELOG.md` + `docs/RELEASE_NOTES.md` |

## 8. 一句话总结

这是一个把 iOS 键盘扩展当作"远程控制台"、把主 App 当作"录音/AI 引擎"、把 App Group 当作"总线"、把"回到原宿主输入框"当作"产品级研究课题"的 iOS 语音输入法原型。先读 §0 速查卡片 + §1 硬约束，再按 §2 顺序读，最后按 §3 按需定位代码。
