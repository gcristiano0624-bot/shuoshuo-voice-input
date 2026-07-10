# CHANGELOG

## v2.1 - 2026-07-10

### Added

- 按飞书技术文档补齐键盘侧宿主识别链路：新增 `_hostBundleID` / `__hostBundleIdentifier` 等 KVC 字段探测。
- audit token 识别从 signing identifier 扩展到 `application-identifier` / `com.apple.application-identifier` entitlement，便于在系统拒绝签名读取时继续留痕。
- PID 路径新增 `proc_name` 进程名读取，并把微信、备忘录、飞书、小红书等常见进程名映射为回跳候选。
- 主 App 回跳日志新增 PID 进程名和 hostKey 候选，便于区分“没识别到宿主”和“识别到但 scheme 打不开”。

### Changed

- 工程版本更新为 `2.1`，构建号更新为 `39`。
- 合并“后台待机”和“返回宿主实验”的可见入口为“免跳转待机”：两个旧枚举值仍兼容历史设置，但设置页只展示一个主方案。
- 直接返回宿主方案失败时保留在说说并记录原因，不再自动 `suspend` 到桌面；PiP/浮层仍作为独立驻留方案存在。
- README、技术文档、发布说明、AI 交接文档和问题清单已按飞书方案重新对齐。

### Verified

- `AudioWriterRegressionTests` 通过，覆盖 KVC 宿主识别、audit entitlement 解析、PID 进程名映射和模式合并。
- `xcodebuild -project Shuoshuo.xcodeproj -scheme Shuoshuo -destination 'generic/platform=iOS' -configuration Debug build` 通过。
- 真机 Debug 构建与安装目标：`HUGO's iPhone Pro Max`。

## v1.34 - 2026-07-07

### Added

- 新增键盘侧宿主进程号记录：当 iOS 不暴露宿主 bundle id 时，从 `_UIViewServiceViewControllerOperator` 等运行时对象记录 `_hostPID`。
- 新增主 App 侧 PID 反查路径：优先通过 `LSApplicationWorkspace.runningApplications` 匹配进程号，失败后通过 `proc_pidpath` 解析 `.app` bundle。
- 新增返回宿主诊断日志，覆盖 `savedPID`、`pidHost`、`pid resolve ...` 和具体 return strategy。
- 新增 Live Activity / Dynamic Island 与 PiP 保活相关代码路径，作为独立于“直接回宿主”的第二套驻留方案。

### Fixed

- 避免把 `com.hugoguan.shuoshuo.keyboard.viewservice` 等 viewservice 标识误判为宿主 App。
- 回跳候选过滤现在排除说说自身、键盘扩展、SpringBoard 和无效 bundle id，避免错误跳转。

### Changed

- 工程版本更新为 `1.34`，构建号更新为 `35`。
- 继续保留“无法识别宿主时不盲猜、不乱跳”的行为，便于后续根据日志定位真实系统限制。

### Verified

- `AudioWriterRegressionTests` 通过。
- `xcodebuild -project Shuoshuo.xcodeproj -scheme Shuoshuo -configuration Debug -destination 'id=C435F99D-3A2D-5916-9325-3365E6B875E5' -derivedDataPath build/DerivedData build` 通过。
- `1.34(35)` 已安装到 `HUGO's iPhone Pro Max` 通过。

## v1.24 - 2026-07-05

### Fixed

- 修复 URL 拉起说说后，`scenePhase.active` / `onAppear` 抢先消费持久 autoStart 标志，导致 deep link 路径被误判成 manual open path 的竞态。
- deep link 到达时取消延迟的持久 autoStart 消费，避免同一次键盘启动触发两次待机准备和两次回跳。

### Changed

- 工程版本更新为 `1.24`，构建号更新为 `25`。

### Verified

- `xcodebuild -project Shuoshuo.xcodeproj -scheme Shuoshuo -configuration Debug -destination 'id=C435F99D-3A2D-5916-9325-3365E6B875E5' -derivedDataPath build/DerivedData build` 通过。
- 安装到 `HUGO's iPhone Pro Max` 通过。
- `AudioWriterRegressionTests` 未通过：现有断言仍要求 autoStart deep link 在待机准备前立即回跳，而当前实现是待机准备完成后回跳。

## v1.23 - 2026-07-05

### Fixed

- 调整键盘拉起说说的顺序：优先使用自定义 URL 路径，让 iOS 保留从宿主 App 跳转到说说的上下文；`LSApplicationWorkspace` 只作为延迟兜底。
- 恢复 responder-chain、UIApplication runtime、extensionContext 三级 URL 拉起路径，并保留日志区分实际命中的路径。

### Changed

- 工程版本更新为 `1.23`，构建号更新为 `24`。

### Verified

- `xcodebuild -project Shuoshuo.xcodeproj -scheme Shuoshuo -configuration Debug -destination 'id=C435F99D-3A2D-5916-9325-3365E6B875E5' -derivedDataPath build/DerivedData build` 通过。
- 安装到 `HUGO's iPhone Pro Max` 通过。
- `AudioWriterRegressionTests` 未通过：现有断言仍要求 autoStart deep link 在待机准备前立即回跳，而当前实现是待机准备完成后回跳。

## v1.22 - 2026-07-05

### Fixed

- 恢复无法识别宿主 App 时的 `suspend` 兜底，避免回跳失败后停留在说说内。
- 保留 v1.21 增加的宿主识别诊断日志，用于继续定位 `runningApplications` 在真机上不可用的问题。

### Changed

- 工程版本更新为 `1.22`，构建号更新为 `23`。

### Verified

- `xcodebuild -project Shuoshuo.xcodeproj -scheme Shuoshuo -configuration Debug -destination 'id=C435F99D-3A2D-5916-9325-3365E6B875E5' -derivedDataPath build/DerivedData build` 通过。
- 安装到 `HUGO's iPhone Pro Max` 通过。

## v1.21 - 2026-07-05

### Fixed

- 修复返回宿主 App 时把 bundleId 直接作为 URL scheme hostKey 使用的问题；现在会先映射为 `weixin`、`qq` 等白名单 key。
- 修复键盘创建 `VoiceSession` 时未保存可回跳 `candidateHost` 的问题。
- 回跳失败且无法确定宿主时，不再强制 suspend 到桌面，改为保留在说说并提示手动切回宿主 App。
- 增加 LSApplicationWorkspace / runningApplications / frontmostApplication 的诊断日志，便于下次真机复现时判断是系统枚举失败还是目标解析失败。

### Changed

- 工程版本更新为 `1.21`，构建号更新为 `22`。

### Verified

- 开发前 `1.21(22)` 真机构建并安装到 `HUGO's iPhone Pro Max` 通过。
- 修改后 `xcodebuild -project Shuoshuo.xcodeproj -scheme Shuoshuo -configuration Debug -destination 'id=C435F99D-3A2D-5916-9325-3365E6B875E5' -derivedDataPath build/DerivedData build` 通过。
- 修改后安装到 `HUGO's iPhone Pro Max` 通过。
- `xcodebuild -project Shuoshuo.xcodeproj -scheme Shuoshuo -configuration Debug -destination 'generic/platform=iOS Simulator' build -quiet` 通过。
- `AudioWriterRegressionTests` 未通过：现有断言仍要求键盘保留 responder-chain / UIApplication runtime 拉起路径，而当前工程已改为 LSApplicationWorkspace + extensionContext 路径。

## v1.20 - 2026-06-29

### Fixed

- 修复键盘 deep link 拉起说说后，必须等待音频待机准备完成才回跳的问题；autoStart 场景现在会先写入“回键盘后自动录音”标记并立即发起回跳。
- 修复 URL scheme 回跳在主线程同步等待 `UIApplication.open` 回调的问题，避免误判微信打开失败。
- 移除回跳失败后的 `suspend` 兜底，避免说说最小化后直接返回 iOS 桌面。

### Changed

- 回跳策略调整为优先使用 `VoiceSession`/已知 bundleId 映射出的白名单 URL scheme，再尝试 LSApplicationWorkspace。
- 工程版本更新为 `1.20`，构建号更新为 `21`。

### Verified

- `AudioWriterRegressionTests` 通过。
- `xcodebuild -project Shuoshuo.xcodeproj -scheme Shuoshuo -destination 'generic/platform=iOS Simulator' build -quiet` 通过。

## v1.19 - 2026-06-29

### Changed

- 按最新跳转技术方案补齐 VoiceSession：键盘点击语音时生成 `sessionId`、`createdAt`、`triggerSource`、`candidateHost`、`locale` 并写入 App Group。
- 新增 `ReturnTargetResolver` 和白名单 `KnownAppTarget`，URL Scheme 回跳只在 session 的 `candidateHost` 命中白名单时执行。
- 移除 URL Scheme 回跳中的“微信优先 / fallbackSchemes 逐个尝试”盲目回跳逻辑，避免无法识别宿主时把用户错误带到其他 App。
- 键盘 deep link 增加 `sessionId` 参数，便于后续串联 Live Activity、埋点和结果回传。
- 工程版本更新为 `1.19`，构建号更新为 `20`。

### Verified

- `AudioWriterRegressionTests` 通过。
- `xcodebuild -project Shuoshuo.xcodeproj -scheme Shuoshuo -destination 'generic/platform=iOS Simulator' build -quiet` 通过。

## v1.18 - 2026-06-24

### Fixed

- 修复键盘点击麦克风后无法拉起主 App 并自动开始录音的问题。
  - 根因：`RecordingRequestTracker.beginSession()` 用键盘写入的时间戳初始化 `handledStart`，导致 polling 的 `consumeStart()` 因 `timestamp == handledStart` 返回 `false`，录音请求被静默吞掉。
  - 修复：`ContentView.startVoiceStandby()` 在待机就绪后直接检测新鲜录音请求（`isFreshRecordingRequest()`），绕过 tracker。
- 修复 `extensionContext?.open()` 返回 `success=true` 但 App 实际未到前台时键盘不轮询的问题。
  - 键盘现在无论 `success` 值都启动轮询（8 次 × 0.6s），检查 App 是否真正激活。
- 修复 `.requested` 阶段永久阻塞重试的问题，超时 8s 后允许重新点击麦克风。
- 修正 `project.pbxproj` 中三个已改名文件的引用：`TypelessKeyboardView.swift` → `ShuoshuoKeyboardView.swift`、`TypelessSharedStore.swift` → `ShuoshuoSharedStore.swift`、`TypelessCloudPipeline.swift` → `ShuoshuoCloudPipeline.swift`。
- 补充缺失的 `TypelessDemo.entitlements` 和 `TypelessKeyboard.entitlements` 文件。

### Changed

- 工程版本更新为 `1.18`，构建号更新为 `19`。

## v1.17 - 2026-06-25

### Added

- 品牌与工程迁移为“说说”：新增 `Shuoshuo.xcodeproj`、`com.hugoguan.shuoshuo` 与 `com.hugoguan.shuoshuo.keyboard`。
- 设置页新增配置文件导入/导出，支持备份 ASR、LLM、Base URL、API Key、豆包和 MiMo 配置。
- 设置页新增个人词典入口，支持术语/人名管理和候选错词确认。
- 新增键盘拉起主 App 的多路径诊断：responder-chain `openURL:`、`UIApplication.openURL` runtime、现代 `openURL:options:completionHandler:`、`extensionContext.open`。
- 新增“回到键盘后自动录音”状态机：主 App 只负责准备免跳转待机并写入 deferred recording 标记，真正录音由键盘重新出现在输入框后触发。

### Changed

- URL Scheme 从 `typetype://record` 迁移为 `shuoshuo://record?autoStart=1`。
- App Group 从 `group.com.hugoguan.typelessdemo` 迁移为 `group.com.hugoguan.shuoshuo`。
- autoStart 手动补救窗口从 10 秒扩展到 120 秒，避免用户手动打开说说后请求已过期。
- 主 App 不再在前台待机完成后直接开始录音；录音启动职责移回键盘侧。
- 工程版本更新为 `1.17`，构建号更新为 `18`。

### Verified

- `AudioWriterRegressionTests` 通过。
- `xcodebuild -project Shuoshuo.xcodeproj -scheme Shuoshuo -destination 'generic/platform=iOS Simulator' build -quiet` 通过。
- 真机 Debug 构建和安装到 `HUGO's iPhone Pro Max` 通过。

## v1.16 - 2026-06-22

### Fixed

- 修复豆包流式 ASR 在服务端会话异常（连续返回二进制乱码帧 / 半死状态）时无限卡死的问题。
  - 新增帧解析熔断：连续 20 帧返回非 JSON payload 时主动抛错，触发文件兜底重试，不再死等 final 帧。
  - 新增底层请求超时：`URLSessionConfiguration.timeoutIntervalForRequest = 20s`，键盘扩展被 iOS 挂起、`Task.sleep` 协程不调度时，卡死的 `receive()` 仍能靠系统层报 `URLError.timedOut`。
  - 区分"合法 JSON 但 text 为空"（流式 ASR 正常积累）与"二进制乱码"（服务端异常），避免误熔断。

### Added

- 豆包 ASR 从非流式重构为真流式 `StreamingTranscriber`：录音期间同步把 PCM 推到 WebSocket，停止后直接拿结果，省去文件回读环节。
- 录音 recovery 机制：失败的录音本地保留，支持一键重试；新增 `AudioStandbyRecoveryPolicy` 决定音频引擎复用/重建策略。
- LLM 流式润色：润色结果按 chunk 写入 App Group，键盘侧边收边显示。
- 录音写入回归测试 `AudioWriterRegressionTests`。

### Changed

- 工程版本更新为 `1.16`，构建号更新为 `11`。

## v1.15 - 2026-06-21

### Changed

- 录音按钮与发送按钮间距由 20pt 增加到 32pt。
- 动作区高度调整为 192pt，键盘高度调整为 252pt，保证录音动画不裁切。
- 工程版本更新为 `1.15`，构建号更新为 `10`。

## v1.14 - 2026-06-21

### Fixed

- 通过公开 `inputAssistantItem` 接口尝试清空 Spotlight 搜索附加的空快捷栏。
- 键盘根视图填满系统分配高度，避免透明区域露出宿主背景。

### Changed

- 录音按钮与发送按钮间距由 8pt 增加到 20pt。
- 键盘动作区调整为 180pt，扩展高度调整为 240pt，避免录音动画裁切。
- 工程版本更新为 `1.14`，构建号更新为 `9`。

## v1.13 - 2026-06-21

### Fixed

- 修复蓝牙 A2DP/HFP 路由切换后复用失效音频图，导致 CoreAudio `2003329396` 连续录音失败。
- 已准备但停止的音频引擎现在会按当前硬件格式完整重建 tap、转换器和 writer。
- 音频准备失败时不再错误发布“语音待机中”心跳。

### Changed

- 工程版本更新为 `1.13`，构建号更新为 `8`。

## v1.12 - 2026-06-21

### Added

- 麦克风按钮下方新增尺寸较小的“发送”按钮，通过普通回车交由宿主处理。
- 删除按钮下方新增换行按钮，通过标记文本尝试插入换行。
- 新增发送/换行语义和禁止 `@` 按钮的回归测试。

### Changed

- 工程版本更新为 `1.12`，构建号更新为 `7`。

## v1.11 - 2026-06-21

### Fixed

- 移除键盘内误加的识别结果、插入和复制卡片，修复由此造成的键盘布局裁切。
- 恢复唯一产品路径：录音完成后自动把整理结果写入当前宿主输入框。

### Changed

- 工程版本更新为 `1.11`，构建号更新为 `6`。

## v1.10 - 2026-06-21

### Added

- 识别失败后保留录音，并支持从首页重新识别。
- 最近 20 条语音结果与失败恢复记录。
- 键盘自动插入失败时的手动插入与复制兜底。
- ASR、润色和总处理耗时诊断。

### Changed

- 成功处理后只保留文字并删除临时恢复音频。
- 工程版本更新为 `1.10`，构建号更新为 `5`。

## v1.03 - 2026-06-21

### Added

- 新增 App 生命周期、音频中断、音频路由变化和媒体服务状态的真机诊断日志。
- 新增待机启动时的音频会话快照与诊断事件稳定性回归测试。

### Changed

- 工程版本更新为 `1.03`，构建号更新为 `4`。

### Verified

- PCM、录音命令、触觉模式与诊断事件回归测试通过。
- iOS 模拟器和真机目标构建通过。

## v1.02 - 2026-06-20

### Added

- 新增共享 `InteractionFeedback` 触觉模式：开始录音使用 heavy + rigid 双段反馈，结束录音使用 rigid + success 确认反馈。
- 单次删除升级为满强度 rigid；连续删除开始时重震，并以节奏脉冲持续反馈；上滑清空使用 heavy + warning 双段反馈。
- 键盘与主 App 统一强化录音态：红色 `REC` 指示、等宽计时、真实音量波形、双层呼吸光晕、停止符号和按压缩放反馈。
- 新增触觉模式回归测试，固定开始、结束、删除和清空的反馈语义与强度。

### Changed

- 工程版本更新为 `1.02`，构建号更新为 `3`，发布标签为 `v1.02`。
- 将主 App 录音控制抽离为独立 `RecordingControlBar`，并保持核心源码文件不超过 500 行。

### Verified

- PCM、录音命令与触觉模式回归测试通过。
- iOS 真机签名构建成功。
- 已覆盖安装并启动到 `HUGO's iPhone Pro Max`（iPhone 15 Pro Max）。

## v1.01 - 2026-06-20

### Fixed

- 修复录音 tap buffer 跨线程延迟读取导致 PCM 静音、内容损坏和录音时长膨胀的问题；转换与写盘现在在 tap 回调内同步完成。
- 新增线程安全的 `PCM16AudioWriter`，使用持久 `AVAudioConverter` 将硬件输入格式稳定转换为 16kHz / 16-bit / mono PCM，并在停止时安全 flush 尾帧。
- 修复 App/语音待机重启后重放历史 `recordingRequestAt` / `recordingStopRequestAt`，导致新录音刚开始即停止的问题。
- 保留硬件原生 tap 格式，避免在部分真机上直接安装 16kHz tap 引发 `AVAudioEngine` 崩溃。

### Added

- 本地用量统计：日/周/月使用次数、输出字数、录音时长、连续使用天数和近 7 天趋势。
- 调试日志按 7 天自动滚删，并支持在设置页复制或分享完整日志。
- 豆包 ASR 响应帧诊断日志，记录帧序号、最终帧和返回文本长度。
- 回归测试覆盖 48kHz → 16kHz PCM 时长一致性，以及待机会话不重放历史录音命令。

### Changed

- 工程版本更新为 `1.01`，构建号更新为 `2`，发布标签为 `v1.01`。

### Verified

- PCM/录音命令回归测试通过。
- iOS 真机签名构建成功。
- 已安装并启动到 `HUGO's iPhone Pro Max`（iPhone 15 Pro Max）。

## v1.0 - 2026-06-20

### Added

- 录音实时音量电平：`AudioRecorder` 在音频 tap 回调里计算 RMS→dB→0…1 归一化电平，平滑后写入 App Group `shared.audioLevel`。
- 键盘录音波纹：语音按钮在 `.recording` 阶段显示 7 根实时波纹条 + 红色光晕，跟随主 App 通过 App Group 共享的真实音量呼吸。
- `TypelessSharedStore` 新增 `audioLevel` / `audioLevelAt` 字段及 `writeAudioLevel` / `loadAudioLevel(maxAge:)` / `clearAudioLevel` 方法。
- 键盘删除键、语音按钮、主 App 录音按钮的触觉反馈统一为 `heavy` 1.0 强度，并加 `prepare()` 降低首次触发延迟。

### Changed

- 工程版本统一为 `1.0`，发布标签为 `v1.0`。
- 键盘 UI 精简：删除底部整行切换键盘区，globe 缩小为 14pt 弱化色移到 header 右上角；语音交互区高度 142 → 118；键盘容器最小高度 286 → 220，整体键盘面积明显缩小。
- 键盘刷新轮询从 0.5s 缩短到 0.12s，让录音波纹与状态更新更跟手。
- 主 App 不再在 `onAppear` 自动启动语音待机/麦克风；若持久化的待机开关在冷启动时仍为 on 但实际未运行，则静默关闭。`typetype://record` deeplink 路径不受影响。
- 主 App 底部录音按钮点击时触发 heavy 1.0 触觉反馈。

### Verified

- `xcodegen generate`
- `xcodebuild -project TypelessDemo.xcodeproj -scheme TypelessDemo -configuration Debug -destination 'generic/platform=iOS' build`
- 真机安装并启动到 `HUGO's iPhone Pro Max` (iPhone 15 Pro Max)。

### Known Limitations

- iOS Keyboard Extension 不能访问麦克风，录音仍必须由主 App 完成。
- 当前仍未稳定实现 Typeless/豆包输入法那种从宿主输入框启动、自动返回宿主 App、再在原输入框继续录音的体验。
- 录音 → ASR → LLM 归纳的端到端链路速度仍偏慢，待优化（默认 Smart 模式存在 Quick+Pro 两次串行 LLM 往返；ASR 发送与接收为串行）。

## v0.1 - 2026-06-19

### Added

- iOS SwiftUI 主 App 原型。
- `AudioRecorder`：16kHz 单声道 WAV 录音，当前基于 `AVAudioRecorder`。
- `DoubaoStreamingASRTranscriber`：豆包流式语音识别 2.0，支持新式 `X-Api-Key` 配置路径。
- `XiaomiMiMoASRTranscriber`：小米 MiMo-V2.5-ASR，支持 base64 WAV 输入。
- `OpenAICompatibleClient`：OpenAI-compatible Chat Completions 通用 LLM 客户端。
- `TypelessCloudPipeline`：快速大模型 + 高级大模型的 Typeless 风格输出编排。
- `OnDevicePolisher`：端侧优先的归纳接口，支持 Foundation Models 可用时调用，兜底规则清理。
- `TypelessKeyboard` Keyboard Extension。
- `TypelessSharedStore`：App Group 共享整理结果、处理状态、录音请求时间戳和自动插入状态。
- Typeless 风格键盘面板：语音主按钮、EN/拼系统键盘切换入口、删除键、状态/结果卡片。
- 键盘按钮 haptic feedback。
- 自定义 App Icon 与 `typetype` 显示名。
- `docs/KNOWN_ISSUES.md` 交接文档。

### Changed

- 工程版本统一为 `0.1`，发布标签为 `v0.1`。
- 主 App 构建时嵌入 `TypelessKeyboard.appex`。
- 设置页语音识别模型收敛为豆包流式 ASR 2.0 与小米 MiMo。
- 快速大模型 / 高级大模型改为始终使用“云端配置 (OpenAI 兼容)”中的 Base URL 与 API Key，支持手动填写任意模型名。
- URL Scheme 改为 `typetype://record`。
- 键盘结果卡片移除手动“插入/复制”按钮，改为结果完成后自动插入。
- 免跳转语音待机移除静音音频保活，改为后台任务 + App Group 轮询，避免音频会话占用。
- OpenAI-compatible 与 MiMo 调用地址兼容 `/v1` 和完整 `/v1/chat/completions` 两种写法。

### Verified

- `xcodegen generate`
- `xcodebuild -project TypelessDemo.xcodeproj -scheme TypelessDemo -configuration Debug -destination 'generic/platform=iOS' build`
- 真机安装并启动到 `HUGO's iPhone Pro Max`。

### Known Limitations

- iOS Keyboard Extension 不能访问麦克风，录音仍必须由主 App 完成。
- `EN` / `拼` 不能直接嵌入系统键盘，只能调用系统键盘切换。
- 当前仍未稳定实现 Typeless/豆包输入法那种从宿主输入框启动、自动返回宿主 App、再在原输入框继续录音的体验。
- 曾出现 `OSStatus 560557684` 音频会话占用错误；已移除静音音频待机，但仍需真机复测。
- 尚未实现 PiP 常驻录音、可靠自动回到宿主 App、个人词典、按 App 场景调语气。
