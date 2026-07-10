# AI Context

Version: `v2.1` (build `39`)

## Project Intent

Build an iOS AI voice input prototype now branded as "说说", inspired by Typeless/Doubao input method behavior. The target flow is:

```text
host app input field -> 说说 keyboard mic -> open 说说 -> prepare standby -> return to the host input field -> keyboard starts recording -> ASR/polish -> insert final text
```

The product value is not raw speech transcription; it is turning long-form natural speech into concise, structured, ready-to-send text.

## Current State

- Main app records through an `AVAudioEngine` hardware-format tap. `PCM16AudioWriter` synchronously converts each callback buffer to 16kHz mono Int16 and writes WAV without allowing the temporary tap buffer to escape its callback.
- ASR settings currently expose only Doubao streaming ASR 2.0 and Xiaomi MiMo-V2.5-ASR.
- Quick/Pro cloud polish models are fully manual and always use the cloud OpenAI-compatible `Base URL + API key`.
- Keyboard extension displays shared status/result and auto-inserts the latest polished result when it becomes active and the result is newer than the request timestamp.
- Keyboard mic button writes App Group request timestamps and attempts `shuoshuo://record?autoStart=1` when standby is not active.
- Keyboard launch attempts try responder-chain `openURL:`, `UIApplication.openURL` runtime, modern `openURL:options:completionHandler:`, and `extensionContext.open`.
- Main app autoStart does not start recording in the foreground. It writes `keyboardDeferredRecordingRequestedAt`, requests return, and the keyboard consumes that flag when it becomes active again.
- Visible launch-mode settings are merged into "免跳转待机". The old `.backgroundStandby` and `.returnToHost` values remain compatible but now share the same direct-return behavior.
- v2.1 aligns the return-to-host implementation with the Feishu document:
  - keyboard tries KVC host identifiers such as `_hostBundleID` and `__hostBundleIdentifier`;
  - audit-token diagnostics attempt signing identifier and app identifier entitlement extraction;
  - PID fallback now records both bundle-path resolution and `proc_name`;
  - process-name mapping can produce host keys for common apps such as WeChat, Notes, Feishu, and Xiaohongshu;
  - direct-return failure keeps the app in 说说 instead of sending the user to the iOS Home Screen.
- PiP/Live Activity/floating standby remains a separate keep-alive direction. It must not replace the direct return-to-host experiment.
- Version is set to `2.1` (build `39`); `v2.1` is the intended next tag.
- This is an iOS source release; DMG packaging is not applicable.

## Important Constraints

- iOS Keyboard Extension cannot access microphone.
- Keyboard Extension should stay lightweight.
- System English/Pinyin keyboard UI cannot be embedded directly.
- App Group is required for main app / keyboard extension data exchange.
- iOS does not provide a general public API for a third-party keyboard to open its containing app and then force-return to the original host app/input field.
- `_hostBundleID`, audit token, PID lookup, and process-name mapping are best-effort runtime probes, not guaranteed platform contracts.
- App Store-safe return still depends on known URL schemes. If the host app has no usable scheme or iOS refuses `UIApplication.open`, automatic return may fail.
- Background polling from the main app may be suspended by iOS. Previous background audio keep-alive reduced suspension risk but introduced `OSStatus 560557684` contention.

## Key Files

- `project.yml`
- `Sources/App/AppSettings.swift`
- `Sources/App/DictationViewModel.swift`
- `Sources/Views/ContentView.swift`
- `Sources/App/URLSchemeReturner.swift`
- `Sources/Shared/VoiceSession.swift`
- `Sources/Shared/HostAppReturner.swift`
- `Sources/Shared/ShuoshuoSharedStore.swift`
- `KeyboardExtension/KeyboardViewController.swift`
- `KeyboardExtension/ShuoshuoKeyboardView.swift`
- `Sources/Audio/AudioRecorder.swift`
- `Sources/Audio/PCM16AudioWriter.swift`
- `Sources/Cloud/OpenAICompatibleClient.swift`
- `Sources/Cloud/ShuoshuoCloudPipeline.swift`
- `Sources/Transcribe/DoubaoStreamingASRTranscriber.swift`
- `Sources/Transcribe/XiaomiMiMoASRTranscriber.swift`

## Verification Snapshot

Latest verification path:

```bash
xcrun --sdk macosx swiftc tests/AudioWriterRegressionTests.swift Sources/Audio/PCM16AudioWriter.swift Sources/Audio/AudioStandbyRecoveryPolicy.swift Sources/Shared/InteractionFeedback.swift Sources/Shared/DeleteGestureStateMachine.swift Sources/Shared/KeyboardTextCommand.swift Sources/Shared/RecordingRequestTracker.swift Sources/Shared/ShuoshuoSharedStore.swift Sources/Shared/HostAppReturner.swift Sources/Shared/VoiceSession.swift Sources/Recovery/DictationRecoveryStore.swift -o /tmp/shuoshuo-regression-tests && /tmp/shuoshuo-regression-tests
xcodebuild -project Shuoshuo.xcodeproj -scheme Shuoshuo -destination 'generic/platform=iOS' -configuration Debug build
xcodebuild -project Shuoshuo.xcodeproj -scheme Shuoshuo -configuration Debug -destination 'id=00008130-001028810A10001C' -derivedDataPath build/DerivedData build
```

## Next Device Log Checklist

When the user tests "免跳转待机", inspect:

- whether the keyboard logs a KVC host bundle id;
- whether audit token signing identifier or app identifier entitlement is available;
- whether `_hostPID` is captured;
- whether `proc_name` returns a recognizable host process name;
- whether `VoiceSession.candidateHost` is non-empty before opening the main app;
- whether `ContentView.returnToHostIfNeeded()` receives host candidates;
- whether `URLSchemeReturner` attempts the expected scheme;
- whether the app logs `return failed mode=standbyReturn keep foreground`.

Do not present the current implementation as fully Typeless-equivalent until the physical-device logs show that the host is detected and returned to reliably.
