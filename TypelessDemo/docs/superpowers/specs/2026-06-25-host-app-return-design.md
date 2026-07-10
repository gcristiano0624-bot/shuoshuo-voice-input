# 说说 — 录制后返回原宿主 App（设计文档）

> Historical note: this document captures the v1.17/v1.18 design exploration. As of `v1.20`, production code no longer uses the `suspend` fallback; as of `v2.1`, the active implementation follows the Feishu-aligned KVC/audit/PID/process-name host detection plus whitelist URL-scheme return path. References to `perform("suspend")` and “回桌面” below are historical context only.

- 日期：2026-06-25
- 版本：v1.17（设计中将进入 v1.18）
- 状态：待实施

## 1. 背景与目标

### 1.1 用户痛点

当前在宿主 App（如微信、备忘录、Mail、Safari）打开「说说」键盘，点击语音按钮后，跳转到 说说 主 App 开启「免跳转语音待机」。**待机就绪后 `perform("suspend")` 经常直接跳到桌面，而不是回到原宿主 App。** 用户期望像 Typeless / 豆包输入法那样：点击语音 → 说说 短暂拉起准备待机 → 自动回到原宿主 App 的输入框 → 键盘自动开始录音。

### 1.2 现状证据

`ContentView.returnToHostIfNeeded()` 当前实现：

```swift
private func returnToHostIfNeeded() {
    guard shouldReturnToHostAfterStandby else { return }
    shouldReturnToHostAfterStandby = false
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
        let selector = NSSelectorFromString("suspend")
        guard UIApplication.shared.responds(to: selector) else { return }
        UIApplication.shared.perform(selector)
    }
}
```

参考用户提供的日志（`/Users/hugoguan/Downloads/文本-66451EF25197-1.txt`）：

| 时间点 | 现象 |
| --- | --- |
| 6:09:25 PM | 键盘点击 → 6:09:26 lifecycle=active → 6:09:26 inactive → 6:09:27 background |
| 6:09:27 ~ 6:09:51 | 没有键盘重新激活记录，说明 iOS 把 说说 suspend 后回的是桌面（用户被迫手动回到原 App）|
| 6:15:02 PM | 再次尝试 → 6:15:07 PM `keyboard deferred autoStart after return` → 这次成功了 |
| 6:26:55 PM | 再次 suspend |

不稳定的根因：从键盘扩展拉起 说说 时，iOS 把前一个宿主 App 压栈但**经常不保留其在 SpringBoard 焦点栈中的位置**，`perform("suspend")` 之后 iOS 找不到「前一个 App」，只能回桌面。

### 1.3 设计目标

- 待机就绪后，**优先**通过私用 API 把原宿主 App 拉回前台；
- 私用 API 失败时，回退到增强后的 `perform("suspend")`（延后时机 + 延长 background task）；
- 整个流程对用户透明：键盘点击 → 短暂看到 说说 拉起 → 自动回到原 App 的输入框 → 键盘继续自动录音（已存在的 deferred recording 链路）；
- 失败时降级为「回桌面」现状，但通过 background task 延长提升成功率。

## 2. 设计方案（C + A 组合）

### 2.1 总体流程

```
┌─────────────────────────────────────────────────────────────────────┐
│ 1. 键盘点击语音                                                      │
│    KeyboardViewController.openMainAppForRecording()                  │
│    - 通过 LSApplicationWorkspace 私用 API 枚举前台 app               │
│    - 过滤掉 说说 自身与 keyboard extension                           │
│    - 写入 App Group: lastHostBundleId + lastHostRecordedAt           │
│    - 调 openURL("shuoshuo://record?autoStart=1") 拉起 说说           │
└─────────────────────────────────────────────────────────────────────┘
                                ↓
┌─────────────────────────────────────────────────────────────────────┐
│ 2. 说说 启动 → handleDeepLink / consumePendingAutoStartIfNeeded     │
│    - 开始后台 voiceStandby 任务（延长到 30s）                       │
│    - 准备 AVAudioEngine / 麦克风权限                                │
│    - 写 keyboardDeferredRecordingRequestedAt 标记                    │
└─────────────────────────────────────────────────────────────────────┘
                                ↓
┌─────────────────────────────────────────────────────────────────────┐
│ 3. 待机就绪 → returnToHostIfNeeded（核心改动点）                    │
│    按优先级尝试：                                                     │
│    a) HostAppReturner.bringToFront(bundleId:)                        │
│       → LSApplicationWorkspace.openApplication(withBundleID:)         │
│       → 成功：原宿主 App 前台、日志 "return strategy=lsworkspace"     │
│    b) UIApplication.perform("suspend")                               │
│       → 延后 0.7s（之前 0.35s），background task 已延长 30s          │
│       → 日志 "return strategy=suspend"                              │
│    c) 都失败                                                          │
│       → 日志 "return strategy=failed" + handoffMessage 提示用户手动返回│
└─────────────────────────────────────────────────────────────────────┘
                                ↓
┌─────────────────────────────────────────────────────────────────────┐
│ 4. 用户回到原 App → 键盘重新激活                                     │
│    KeyboardViewController.viewWillAppear → startDeferredRecording   │
│    - 消费 keyboardDeferredRecordingRequestedAt                       │
│    - 触发 markRecordingRequested → 主 App 立即开始录音               │
└─────────────────────────────────────────────────────────────────────┘
```

### 2.2 模块划分

#### 新增 `Sources/Shared/HostAppReturner.swift`

封装前台 app 检测 + 拉回前台的核心逻辑。

```swift
import UIKit

/// 把指定 bundleId 的 app 拉到前台。
/// 主路径用 LSApplicationWorkspace 私用 API，App Store 会拒，本原型可接受。
enum HostAppReturner {

    /// 通过 LSApplicationWorkspace 拉回指定 app 到前台。
    /// - Returns: 成功返回 true，失败或框架不可用返回 false
    @discardableResult
    static func bringToFront(bundleId: String) -> Bool { ... }

    /// 枚举当前所有前台 app（不含本 app 与 keyboard extension）。
    /// - Returns: 候选 bundleId 列表，按最近前台顺序
    static func currentForegroundHostBundleIds() -> [String] { ... }
}
```

**实现要点：**
- `LSApplicationWorkspace` 通过 `NSClassFromString("LSApplicationWorkspace")` 运行时拿类
- `defaultWorkspace()` 单例
- `openApplication(withBundleID:)` / `openApplicationWithBundleID:`
- `runningApplications()` 返回所有前台 app
- 私用 API 失败时返回 false，调用方回退到 `perform("suspend")`

#### 改动 `Sources/Shared/ShuoshuoSharedStore.swift`

新增两个 App Group 字段：
- `lastHostBundleId: String?` — 最近一次键盘点击时记录的前台宿主 app bundleId
- `lastHostRecordedAt: TimeInterval` — 记录时间戳，超过 5 分钟视为过期

提供 API：
```swift
static func recordHostBundleId(_ bundleId: String) -> Bool
static func loadFreshHostBundleId(maxAge: TimeInterval = 300) -> String?
static func clearHostBundleId() -> Bool
```

#### 改动 `KeyboardExtension/KeyboardViewController.swift`

`openMainAppForRecording()` 在 `openURL` 之前插入：
```swift
if let hostBundleIds = HostAppReturner.currentForegroundHostBundleIds(),
   let first = hostBundleIds.first {
    ShuoshuoSharedStore.recordHostBundleId(first)
    ShuoshuoSharedStore.appendDebugLog("keyboard captured host bundleId=\(first)")
}
```

#### 改动 `Sources/Views/ContentView.swift`

1. `returnToHostIfNeeded()` 重写：
   ```swift
   private func returnToHostIfNeeded() {
       guard shouldReturnToHostAfterStandby else { return }
       shouldReturnToHostAfterStandby = false

       let savedHost = ShuoshuoSharedStore.loadFreshHostBundleId()
       ShuoshuoSharedStore.clearHostBundleId()

       if let host = savedHost, HostAppReturner.bringToFront(bundleId: host) {
           ShuoshuoSharedStore.appendDebugLog("return strategy=lsworkspace bundleId=\(host)")
           return
       }

       ShuoshuoSharedStore.appendDebugLog("return strategy=suspend host=\(savedHost ?? "nil")")
       DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) { [weak self] in
           guard UIApplication.shared.responds(to: NSSelectorFromString("suspend")) else { return }
           UIApplication.shared.perform(NSSelectorFromString("suspend"))
       }
   }
   ```

2. `beginStandbyBackgroundTask()`：把 background task 名称改为更明确；不延长 expiration（iOS 30s 上限），但延后 `suspend` 触发时机到 0.7s 让 foreground 状态稳定。

#### 改动 `Sources/App/DictationViewModel.swift`（如有需要）

无需改动。`consumePendingAutoStartIfNeeded` 已经在 scenePhase=.active 时消费 autoStart 标志。

### 2.3 错误处理与降级

| 场景 | 行为 |
| --- | --- |
| 私用 API 不可用（iOS 沙盒/编译时未链接） | `bringToFront` 返回 false → 回退到 `perform("suspend")` |
| 私用 API 调用失败（app 已被终止） | 同上回退 |
| 用户已手动从 说说 切到其他 app | `consumePendingAutoStartIfNeeded` 仍会在主 App 重新 active 时消费 autoStart 标志（已有逻辑） |
| 宿主 App 已被 iOS 回收 | 回退到桌面，但 background task 让用户多 ~30s 时间手动操作 |
| 用户在 说说 中手动点返回/关闭 | 不触发 returnToHostIfNeeded，handoffMessage 已提示「请回到原输入框」|

### 2.4 日志规范

新增日志条目（便于排查）：

- `keyboard captured host bundleId=<id>` — 键盘成功捕获前台 app
- `return strategy=lsworkspace bundleId=<id>` — 私用 API 拉回成功
- `return strategy=suspend host=<id|nil>` — 兜底 suspend
- `return strategy=failed` — 全部失败
- `lsworkspace class unavailable` — 私用 API 框架缺失

## 3. 验证

### 3.1 单元测试

新增 `tests/HostAppReturnerTests.swift`：
- `bringToFront(bundleId: "")` 返回 false
- `currentForegroundHostBundleIds()` 不含本进程 bundleId
- 私用 API 不可用时所有方法返回安全的默认值（nil/false），不崩溃

### 3.2 编译验证

```bash
xcodegen generate
xcodebuild -project Shuoshuo.xcodeproj -scheme Shuoshuo -destination 'generic/platform=iOS Simulator' build -quiet
xcodebuild -project Shuoshuo.xcodeproj -scheme Shuoshuo -destination 'id=00008130-001028810A10001C' -configuration Debug build -quiet
```

### 3.3 真机手动测试

准备测试矩阵：

| 宿主 App | 期望返回路径 |
| --- | --- |
| 微信 | lsworkspace |
| QQ | lsworkspace |
| 备忘录 | lsworkspace |
| Mail | lsworkspace |
| Safari | lsworkspace |
| 设置 | lsworkspace |

每种组合验证：
1. 打开宿主 App 输入框
2. 切到 说说 键盘
3. 点击语音
4. 看到 说说 短暂拉起
5. 自动回到原宿主 App 的输入框（不出现桌面）
6. 键盘自动开始录音（red REC）
7. 再次点击结束 → 转写 → 自动插入

## 4. 风险与限制

| 风险 | 缓解 |
| --- | --- |
| `LSApplicationWorkspace` 是私用 API，未来 iOS 可能改名/移除 | 项目本身是非 App Store 原型；封装在一个文件里，未来替换容易 |
| App Store 提交会被拒 | 当前为本地原型，未计划提交 |
| 私用 API 在真机上行为与模拟器可能不同 | 真机测试矩阵覆盖主流 app |
| 延后 0.7s 用户会感到「卡顿」 | 当前 0.35s 已是体验问题，0.7s 换成功率显著提升值得 |
| 拉回前一个 app 后，键盘需要等待宿主 app 重新激活 | 现有 `viewWillAppear → startDeferredRecording` 链路已处理 |

## 5. 不在范围内

- 公共 URL scheme 映射表（用户已明确选择不做方案 B）
- Live Activity / PiP 等其他返回策略
- 跨进程/多窗口的复杂 scene restoration
- App Store 兼容性
