# Architecture

Version: `v2.1`

## Purpose

说说 is an iOS AI voice input prototype. It separates voice capture and AI processing into the main app, while the Keyboard Extension focuses on displaying status and inserting final text.

This split is required by iOS: third-party keyboard extensions cannot access the microphone and have strict memory limits.

Current caveat: the project now requests return immediately, records any visible host bundle/PID/process-name clues, attempts whitelist URL-scheme return from the main app, and prepares voice standby while deferring recording until the keyboard becomes active again. iOS still may not automatically return from the main app to the exact previous host input field.

## Targets

### Shuoshuo

Main iOS app.

Responsibilities:

- Request microphone permission.
- Capture the hardware-native input format with `AVAudioEngine`, synchronously convert it to 16kHz mono Int16 PCM, and write WAV through `PCM16AudioWriter`.
- Run Doubao streaming ASR or Xiaomi MiMo ASR.
- Run 说说/Typeless-style Quick/Pro LLM polishing.
- Show raw and polished text.
- Save latest result and processing status to App Group.
- Maintain the current best-effort voice standby polling loop when enabled.
- Attempt direct return-to-host through saved session candidates, KVC host identifiers, audit-token identifiers, PID resolution, PID process-name mapping, and known URL schemes.

### ShuoshuoKeyboard

Keyboard Extension.

Responsibilities:

- Render 说说 voice-first keyboard panel.
- Write standby/start/stop request timestamps, `VoiceSession`, and visible host bundle/PID/process-name clues into App Group.
- Read latest processing status and polished result from App Group.
- Insert latest finished text through `textDocumentProxy.insertText` when `ShuoshuoSharedStore.shouldAutoInsertLatestResult()` is true.
- Delete through `textDocumentProxy.deleteBackward`.
- Switch to the next system keyboard through `advanceToNextInputMode`.

## Runtime Data Flow

```text
Keyboard Extension
mic tap
  -> ShuoshuoSharedStore.markStandbyRequested / markRecordingRequested / markRecordingStopRequested
  -> ShuoshuoSharedStore.saveVoiceSession
  -> shuoshuo://record?autoStart=1 launch attempt when standby is not active

Main App
ContentView voice standby polling
  -> DictationViewModel.startRecordingFromKeyboard / stopRecordingFromKeyboard
  -> AudioRecorder
    -> hardware-format tap -> synchronous PCM16AudioWriter -> 16kHz mono WAV
  -> Transcriber
    -> DoubaoStreamingASRTranscriber / XiaomiMiMoASRTranscriber
  -> Polisher
    -> OnDevicePolisher / ShuoshuoCloudPipeline
  -> ShuoshuoSharedStore.saveResult

Keyboard Extension
ShuoshuoSharedStore.loadStatus/loadResult
  -> ShuoshuoKeyboardView status/result card
  -> KeyboardViewController.autoInsertIfNeeded
  -> textDocumentProxy.insertText
```

## Launch / Standby / Return Architecture

The current launch flow is best-effort:

1. If the keyboard is idle, tapping the mic writes a standby request and tries to open `shuoshuo://record?autoStart=1`.
2. The keyboard tries responder-chain `openURL:`, `UIApplication.openURL` runtime, modern `openURL:options:completionHandler:`, then `extensionContext.open`.
3. The main app handles the URL or pending App Group flag and enables “免跳转语音待机”.
4. If this was an autoStart launch, the main app writes `keyboardDeferredRecordingRequestedAt` immediately and requests return before standby preparation completes.
5. Return attempts prefer saved session candidates, KVC host bundle identifiers, audit-token identifiers, PID-resolved bundle identifiers, PID process-name host keys, and previous foreground candidates.
6. Voice standby no longer uses silent audio playback because that caused `OSStatus 560557684` (`!int`) audio-session contention. It now uses a short background task plus timer polling.
7. When the keyboard becomes active again in the host input field, it consumes the deferred flag and writes `recordingRequestAt`.
8. The main app polling loop starts real recording.
9. Tapping again writes `recordingStopRequestAt`.
9. The main app stops recording, runs ASR and polishing, saves the result, and the keyboard auto-inserts.

Known architectural gap: iOS does not expose a general third-party-keyboard API to programmatically return to the original host app after opening the containing app. The direct-return path therefore follows the Feishu document's best-effort model: capture host clues in the keyboard, persist them through App Group, map them to known URL schemes in the containing app, and fail visibly without jumping to the Home Screen when no returnable host is known. PiP/Live Activity/floating standby remains a separate keep-alive path and should not be conflated with direct return.

## Cloud Model Architecture

`ShuoshuoCloudPipeline` implements the model layering inspired by Typeless/Shandianshuo-style configuration:

- Speech recognition model: Doubao streaming ASR or Xiaomi MiMo-V2.5-ASR.
- Quick LLM: low-latency cleanup, punctuation, filler removal.
- Pro LLM: deeper long-form understanding, restructuring, and tone adaptation.

Configuration rules:

- Quick and Pro models always use the values from `云端配置 (OpenAI 兼容)`.
- Manual model names are allowed; the client no longer switches to a separate MiMo config just because a model name starts with `mimo-`.
- Compatible endpoints accept either a base such as `https://host/v1` or a full path such as `https://host/v1/chat/completions`.
- Xiaomi MiMo ASR remains a separate ASR-only config path.

Pipeline modes:

- Fast: Quick LLM only.
- Smart: Quick LLM, then Pro LLM for long or complex content.
- Advanced: Quick LLM, then Pro LLM always.

## App Group

Shared group:

```text
group.com.hugoguan.shuoshuo
```

Important shared state:

- `standbyRequestAt`
- `recordingRequestAt`
- `recordingStopRequestAt`
- `keyboardDeferredRecordingRequestedAt`
- `currentVoiceSession`
- `insertedResultAt`
- `phase`
- `statusMessage`
- `rawText`
- `polishedText`

## Release Packaging

This is an iOS project. macOS `.dmg` packaging is not applicable. Release distribution uses source checkout and Xcode build.
