# iOS 语音输入法跳转与驻留技术设计文档

## 0. 说说 v2.1 实现口径

本版本已按飞书文档里的核心思路更新，但实现时刻意保留 iOS 能力边界：

- 键盘扩展不录音，只负责写入会话、宿主线索和打开容器 App。
- 容器 App 负责待机、录音、ASR、Live Activity / PiP 相关驻留实验，以及返回宿主尝试。
- 宿主识别采用多级 best-effort 链路：
  1. KVC 读取 `_hostBundleID`、`__hostBundleIdentifier` 等运行时字段。
  2. audit token 读取 signing identifier。
  3. audit token 读取 `application-identifier` / `com.apple.application-identifier` entitlement。
  4. `_hostPID` -> `LSApplicationWorkspace.runningApplications` / `proc_pidpath`。
  5. `_hostPID` -> `proc_name` -> 常见宿主 hostKey 映射。
- 返回宿主采用 App Store 相对安全的白名单 URL scheme 路径，例如 `weixin://`、`mobilenotes://`、`feishu://`、`xhsdiscover://`。
- 直接返回宿主失败时，保持在说说并记录日志；不再把 `UIApplication.shared.perform(Selector("suspend"))` / 回桌面作为直接方案兜底。
- PiP、Live Activity、灵动岛驻留是第二套驻留能力，不替代“拉起后返回宿主 App”的主方案。

下一轮测试应重点查看日志里是否出现：

```text
keyboard host bundleId=... source=kvc
keyboard audit token signingIdentifier=...
keyboard audit token entitlement appIdentifier=...
keyboard captured host PID=...
keyboard resolved host PID=... processName=... hostKey=...
returnToHost candidates ... pidName=...
returnToHost attempts ...
return failed mode=standbyReturn keep foreground
```

## 1. 目标

本文档用于指导实现 iOS 语音输入法中的以下链路：

1. 用户在任意宿主 App 的输入框内调起自定义输入法。
2. 点击输入法中的“说话”按钮。
3. 输入法快速拉起容器 App。
4. 容器 App 启动录音 / 识别，并在 Dynamic Island 显示持续状态。[cite:28]
5. 容器 App 尝试返回目标宿主 App；若无法确定目标，则保留在说说并提示/记录原因，不直接回桌面。[cite:12][cite:16]

**注意：** iOS Custom Keyboard 没有公开 API 能通用识别当前宿主 App，也没有官方“返回上一个宿主 App”的能力。[cite:26][cite:12]

## 2. 设计边界

### 2.1 系统能力边界

根据 Apple 的 Custom Keyboard 文档，键盘扩展的主要能力集中在 `textDocumentProxy`、输入文本、读取有限上下文、处理键盘视图等范围；Apple 没有提供读取宿主 App bundle id / URL scheme 的公开接口。[cite:26]

根据现有公开讨论，Keyboard Extension 无法可靠知道“当前正在输入的是哪个 App”，因此不存在“对所有宿主 App 自动精确回跳”的通用实现路径。[cite:12]

### 2.2 可实现目标

本方案只追求以下能力：

- 支持键盘按钮触发容器 App 前台拉起。
- 支持容器 App 启动录音 / ASR。
- 支持容器 App 启动 Live Activity 并在 Dynamic Island 驻留状态。[cite:28]
- 支持对少量高频 App 做 URL Scheme 白名单回跳。[cite:12][cite:16]
- 对无法回跳的宿主 App 提供明确降级策略：保留在说说、展示提示、记录可诊断日志。

### 2.3 不作为目标的能力

以下能力不纳入目标：

- 任意第三方 App 的通用自动回跳。
- 键盘扩展侧直接识别宿主 App 身份。
- 完全无前台切换痕迹的系统级“隐形”跳转。[cite:26][cite:12]

## 3. 总体架构

### 3.1 组件划分

| 组件 | 职责 |
|---|---|
| Keyboard Extension | 用户点击“说话”；写入会话状态；触发打开容器 App |
| Containing App | 承担录音、识别、Live Activity、目标回跳、结果展示 |
| App Group Shared Store | 在扩展与容器 App 间共享 session、状态、识别结果 |
| Live Activity | 在锁屏 / Dynamic Island 展示“录音中 / 识别中 / 已完成”状态。[cite:28] |
| Return Target Resolver | 根据白名单和策略推断可回跳目标 |
| Fallback Controller | 未命中白名单时负责兜底体验 |

### 3.2 数据流

```text
Host App
  -> Custom Keyboard
  -> tap Speak
Keyboard Extension
  -> create session
  -> write session to App Group
  -> open containing app (custom URL)
Containing App
  -> load session from App Group
  -> start recording
  -> start ASR
  -> start Live Activity
  -> resolve return target
  -> if known target: open target scheme
  -> else: keep foreground and log reason
```

## 4. 关键时序

### 4.1 主流程

```text
User
  -> 在宿主 App 中唤起自定义键盘
  -> 点击“说话”

Keyboard Extension
  1. 生成 sessionId
  2. 写入 App Group:
     - sessionId
     - createdAt
     - triggerSource=keyboard
     - candidateHost (来自 KVC / audit token / PID / process-name 的 best-effort 结果，可选)
  3. 调用 extensionContext.open(myapp://voice/start?sessionId=...)

Containing App
  4. 在 application(_:open:options:) 接收深链
  5. 读取 App Group 中的 session
  6. 初始化录音状态与识别引擎
  7. 请求启动 Live Activity
  8. 执行 ReturnTargetResolver
  9. 若命中回跳目标，调用 UIApplication.open(targetScheme)
  10. 若未命中，进入 fallback UI
```

### 4.2 结果回传流程

```text
Containing App / ASR Engine
  -> 识别到中间结果 / 最终结果
  -> 写入 App Group Shared Store
Keyboard Extension
  -> 轮询 / 监听 shared state
  -> 在键盘 UI 中展示最新转写文本
  -> 用户点击“插入”或自动提交到 textDocumentProxy
```

## 5. 模块设计

### 5.1 Keyboard Extension

#### 职责

- 展示“说话”按钮。
- 创建语音会话。
- 通过 App Group 与容器 App 通信。
- 尽量少做耗时逻辑。

#### 输入

- 用户点击操作。
- 当前键盘内部上下文（如是否有选中文本、当前语言等）。

#### 输出

- App Group session 数据。
- 对容器 App 的唤起请求。

#### 建议数据结构

```swift
struct VoiceSession: Codable {
    let sessionId: String
    let createdAt: TimeInterval
    let triggerSource: String
    let candidateHost: String?
    let locale: String?
    let selectedText: String?
}
```

#### 伪代码

```swift
final class KeyboardVoiceCoordinator {
    func onTapSpeak() {
        let session = VoiceSession(
            sessionId: UUID().uuidString,
            createdAt: Date().timeIntervalSince1970,
            triggerSource: "keyboard",
            candidateHost: inferCandidateHost(),
            locale: currentLocaleIdentifier(),
            selectedText: currentSelectedText()
        )

        SharedStore.save(session)

        guard let url = URL(string: "myinput://voice/start?sessionId=\(session.sessionId)") else {
            return
        }

        extensionContext?.open(url) { success in
            // no-op or metric logging
        }
    }
}
```

#### 实现要点

- 不在扩展里承担完整录音引擎主逻辑。
- 不把获取宿主 App bundle id 视为稳定系统能力。
- `candidateHost` 只能来自 KVC、audit token、PID、process-name 或你自己的规则推断，不应假设一定准确。[cite:12]

### 5.2 Containing App

#### 职责

- 作为语音主进程。
- 处理深链打开。
- 启动录音与 ASR。
- 启动 / 更新 / 结束 Live Activity。[cite:28]
- 尝试执行回跳逻辑。

#### 输入

- 自定义 URL scheme 深链。
- App Group 中共享 session。

#### 输出

- Live Activity 状态。
- App Group 中间结果与最终结果。
- 可能的目标 App 回跳请求。

#### 深链处理伪代码

```swift
final class VoiceStartRouter {
    func handle(url: URL) {
        guard let sessionId = url.queryValue(for: "sessionId"),
              let session = SharedStore.loadSession(sessionId: sessionId) else {
            return
        }

        VoiceEngine.shared.start(session: session)
    }
}
```

#### 语音控制伪代码

```swift
final class VoiceEngine {
    static let shared = VoiceEngine()

    func start(session: VoiceSession) {
        AudioRecorder.shared.start()
        ASRService.shared.begin(sessionId: session.sessionId)
        LiveActivityManager.shared.start(session: session)
        ReturnFlowController.shared.tryReturn(session: session)
    }
}
```

### 5.3 App Group Shared Store

#### 用途

- 在键盘扩展与容器 App 间共享状态。
- 共享 session、录音状态、ASR 中间结果、最终文本。

#### 建议存储项

| Key | 说明 |
|---|---|
| `voice.current.session` | 当前语音 session |
| `voice.current.state` | idle / recording / transcribing / finished / failed |
| `voice.current.partialText` | 中间识别结果 |
| `voice.current.finalText` | 最终结果 |
| `voice.current.error` | 错误信息 |
| `voice.current.updatedAt` | 最近更新时间 |

#### 抽象接口建议

```swift
protocol SharedVoiceStore {
    func saveSession(_ session: VoiceSession)
    func loadSession(sessionId: String) -> VoiceSession?
    func updateState(_ state: VoiceState)
    func updatePartialText(_ text: String)
    func updateFinalText(_ text: String)
}
```

### 5.4 Live Activity

#### 目标

在容器 App 被拉起后，立即让用户在 Dynamic Island 看见录音 / 转写状态，这能显著增强“任务仍在继续”的感知。[cite:28]

#### 状态定义建议

```swift
struct VoiceActivityAttributes: ActivityAttributes {
    public struct ContentState: Codable, Hashable {
        var status: String
        var transcriptPreview: String
        var duration: Int
    }

    var sessionId: String
}
```

#### 状态机建议

| 状态 | 含义 |
|---|---|
| `starting` | 刚启动，准备录音 |
| `recording` | 正在录音 |
| `transcribing` | 正在识别 |
| `completed` | 已完成 |
| `failed` | 失败 |

#### 伪代码

```swift
final class LiveActivityManager {
    static let shared = LiveActivityManager()

    private var activity: Activity<VoiceActivityAttributes>?

    func start(session: VoiceSession) {
        let attributes = VoiceActivityAttributes(sessionId: session.sessionId)
        let state = VoiceActivityAttributes.ContentState(
            status: "recording",
            transcriptPreview: "",
            duration: 0
        )
        activity = try? Activity.request(attributes: attributes, contentState: state)
    }

    func update(status: String, preview: String, duration: Int) {
        Task {
            await activity?.update(
                using: .init(status: status, transcriptPreview: preview, duration: duration)
            )
        }
    }

    func end() {
        Task {
            await activity?.end(dismissalPolicy: .immediate)
        }
    }
}
```

## 6. 回跳策略设计

### 6.1 ReturnTargetResolver

该模块不负责“识别真实宿主 App”，只负责根据已知信息选择**是否尝试回跳**。

#### 输入来源

- `candidateHost`：来自键盘规则推断。
- 白名单映射表。
- 当前设备安装情况校验。

#### 白名单表示例

```swift
struct KnownAppTarget {
    let hostKey: String
    let scheme: String
}

let knownTargets: [KnownAppTarget] = [
    .init(hostKey: "weixin", scheme: "weixin://"),
    .init(hostKey: "whatsapp", scheme: "whatsapp://")
]
```

#### 决策逻辑

```swift
final class ReturnTargetResolver {
    func resolve(session: VoiceSession) -> URL? {
        guard let host = session.candidateHost else { return nil }
        guard let target = knownTargets.first(where: { $0.hostKey == host }) else { return nil }
        return URL(string: target.scheme)
    }
}
```

### 6.2 回跳控制器

```swift
final class ReturnFlowController {
    static let shared = ReturnFlowController()

    func tryReturn(session: VoiceSession) {
        guard let url = ReturnTargetResolver().resolve(session: session) else {
            FallbackController.shared.enterFallback(session: session)
            return
        }

        UIApplication.shared.open(url) { success in
            if !success {
                FallbackController.shared.enterFallback(session: session)
            }
        }
    }
}
```

### 6.3 风险说明

- 该策略只适用于少量已知 App。[cite:12]
- 不能保证所有宿主 App 都具备可用 scheme。[cite:16]
- 即使 scheme 存在，也不能保证所有版本都稳定工作。

## 7. 降级策略

### 7.1 进入条件

以下任一场景均进入 fallback：

- `candidateHost` 为空。
- 不在白名单内。
- scheme 打开失败。
- 用户未授权录音。
- Live Activity 启动失败。

### 7.2 fallback 行为

- 容器 App 保持最简录音界面。
- 灵动岛保留状态（若已启动成功）。[cite:28]
- 识别完成后将最终文本写回 App Group。
- 键盘扩展重新活跃时可读取最终结果并提供“插入文本”按钮。

### 7.3 fallback UI 建议

- 录音中：显示波形、时长、停止按钮。
- 转写中：显示 loading + partial text。
- 完成后：显示最终文本、“复制”“插入到最近会话”入口。

## 8. 状态机设计

### 8.1 统一状态机

```text
idle
  -> starting
  -> recording
  -> transcribing
  -> completed
  -> inserted

idle
  -> starting
  -> failed
```

### 8.2 状态说明

| 状态 | 触发条件 | 负责模块 |
|---|---|---|
| `starting` | 点击说话后 session 创建 | Keyboard Extension / App |
| `recording` | 录音开始 | App |
| `transcribing` | 录音停止并送入识别 | App |
| `completed` | 获得最终文本 | App |
| `inserted` | 文本已由键盘插入宿主输入框 | Keyboard Extension |
| `failed` | 任一关键步骤失败 | 任一模块 |

## 9. 日志与埋点

### 9.1 关键埋点

| 事件名 | 说明 |
|---|---|
| `keyboard_voice_tap` | 点击说话 |
| `keyboard_open_container_app` | 扩展发起唤起容器 App |
| `app_voice_start` | 容器 App 启动录音 |
| `live_activity_start_success` | Live Activity 启动成功 |
| `return_target_resolved` | 命中回跳目标 |
| `return_target_open_success` | 回跳成功 |
| `return_target_open_fail` | 回跳失败 |
| `voice_asr_final_received` | 最终转写完成 |
| `keyboard_insert_final_text` | 文本插入成功 |
| `voice_fallback_entered` | 进入降级链路 |

### 9.2 关键指标

- 点击“说话”到容器 App 前台耗时。
- 容器 App 启动到录音开始耗时。
- Live Activity 启动成功率。[cite:28]
- 白名单回跳成功率。
- ASR 最终文本回写率。
- 最终插入输入框成功率。

## 10. 工程任务拆分

### 10.1 Keyboard Extension

- [ ] 增加“说话”按钮和 loading 状态。
- [ ] 建立 VoiceSession 数据结构。
- [ ] 建立 App Group 读写层。
- [ ] 实现 `extensionContext.open` 拉起容器 App。
- [ ] 实现识别结果轮询 / 监听。
- [ ] 实现 `textDocumentProxy` 文本插入。

### 10.2 Containing App

- [ ] 注册 URL scheme。
- [ ] 实现深链路由。
- [ ] 实现录音与权限处理。
- [ ] 接入 ASR 引擎。
- [ ] 实现 Live Activity 生命周期。[cite:28]
- [ ] 实现回跳控制器。
- [ ] 实现 fallback 界面。

### 10.3 Shared Infrastructure

- [ ] App Group 配置。
- [ ] Shared store 编解码与并发安全。
- [ ] 日志与埋点接入。
- [ ] 白名单配置管理。

## 11. 风险与审核注意事项

### 11.1 技术风险

- 键盘扩展对宿主 App 感知能力极弱，无法通用识别宿主身份。[cite:26][cite:12]
- 部分历史绕路方案存在不稳定性和审核风险。[cite:13]
- URL scheme 回跳具备强产品不确定性，不可作为主链路硬依赖。[cite:16]

### 11.2 产品风险

- 用户对“自动回去”的预期可能高于系统实际能力。
- 若回跳不稳定，体验容易被用户理解为 bug。
- 需要通过产品文案和交互降低“任意 App 都能无缝回跳”的预期。

### 11.3 审核建议

- 主链路表述应聚焦语音输入与录音状态可见性。
- 不应把“任意第三方 App 自动回跳”作为宣传承诺。
- 对不可控回跳行为保留降级和用户可感知兜底。

## 12. 推荐实现优先级

### Phase 1

- Keyboard Extension -> 容器 App 拉起。
- 容器 App -> 录音 / ASR。
- App Group -> 结果回传。
- 键盘 -> 插入最终文本。

### Phase 2

- 接入 Live Activity / Dynamic Island 驻留。[cite:28]
- 增加 partial text 同步。
- 优化状态机和时延。

### Phase 3

- 引入白名单回跳。
- 配置微信等头部 App 适配。
- 补充失败兜底和质量监控。

## 13. 最终结论

本技术方案不假设存在“系统级通用自动回跳”能力。实现重点应放在：

1. 键盘扩展到容器 App 的稳定拉起。
2. 容器 App 对录音 / ASR / Live Activity 的完整掌控。[cite:28]
3. 通过 App Group 将识别结果可靠回传给键盘。
4. 对少量已知 App 做白名单回跳，对其余场景完整降级。[cite:12][cite:16]

对于现象上类似 typeless 的体验，更合理的工程理解是：**前台瞬开 + Live Activity 驻留 + 小范围回跳适配 + 明确降级**，而不是寻找一个不存在的通用宿主回跳 API。[cite:26][cite:28][cite:12]
