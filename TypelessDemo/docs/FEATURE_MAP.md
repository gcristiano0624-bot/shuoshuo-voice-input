# Feature Map

Version: `v2.1`

## Implemented

| Feature | Status | Notes |
|---|---:|---|
| Main app recording | Done | Hardware-native AVAudioEngine tap is synchronously converted to 16kHz mono PCM WAV; tap buffers never escape callback lifetime. |
| Recording command isolation | Done | Each standby session ignores persisted start/stop timestamps from older app processes. |
| Local usage statistics | Done | Daily/weekly/monthly counts, characters, duration, streak and seven-day trend; stored locally. |
| Shareable diagnostics | Done | Seven-day rolling logs with copy/share and Doubao response-frame details. |
| Failed recording recovery | Done | Failed ASR keeps a private local WAV for one-tap retry; successful processing removes the temporary audio. |
| Recent result history | Done | Keeps the latest 20 local results/recovery states with copy and delete actions. |
| Processing latency diagnostics | Done | Logs ASR, polish, and total processing duration. |
| Strong haptic language | Done | Distinct double-pulse voice start/stop, rigid delete, paced repeat delete and warning clear feedback. |
| Unified recording UX | Done | Keyboard and main app share red REC, timer, live waveform, pulse glow and explicit stop affordance. |
| Doubao streaming ASR | Partial/usable | WebSocket binary protocol path exists and `X-Api-Key` mode is supported; needs more real-device edge-case validation. |
| Xiaomi MiMo ASR | Done | Supports `mimo-v2.5-asr` through `/chat/completions` with base64 WAV input. |
| Quick/Pro cloud LLM pipeline | Done | Fast, Smart, Advanced modes; manual model names always use the configured cloud Base URL and API key. |
| On-device polish fallback | Done | Foundation Models when available, rule fallback otherwise. |
| Settings UI | Done | Language, scene, cloud toggle, Doubao/MiMo ASR settings, Quick/Pro models, full-endpoint cloud Base URL support. |
| Config import/export | Done | Settings can export/import JSON with ASR, LLM, Base URL, API key, Doubao, and MiMo options. |
| Personal dictionary | Partial/usable | Settings exposes dictionary management and pending candidate review; needs broader real-world validation. |
| Keyboard Extension target | Done | Embedded in main app. |
| 说说 keyboard UI | Done | Voice-first panel, status/result card, delete, next-keyboard buttons, auto-refresh status. |
| Send and line-break controls | Experimental | Send uses normal return semantics; line break uses marked-text insertion and requires host-app validation. |
| App Group result/status sharing | Done | Main app and keyboard share standby/start/stop request timestamps, phase/status, result, and insertion tracking. |
| Keyboard auto-insert | Partial | Keyboard can auto-insert latest finished text through `textDocumentProxy.insertText`; depends on keyboard being active again after processing. |
| Haptic feedback | Done | Keyboard mic taps trigger iOS haptics for start/stop/warning states. |
| Host return diagnostics | Partial/usable | Keyboard records KVC host id, audit-token identifiers, host PID, and PID process names; main app maps those clues to known URL schemes when possible. |
| Live Activity status | Experimental | Live Activity / Dynamic Island state exists for voice sessions and is separate from the direct return-to-host path. |
| PiP keep-alive | Experimental | PiP keep-alive manager exists as a second strategy and does not replace the direct return-to-host path. |

## Partial

| Feature | Current Shape | Gap |
|---|---|---|
| Typeless-like launch/standby | Keyboard can request standby setup; main app writes deferred recording intent, records Feishu-aligned host clues when visible, and requests return immediately | iOS still may fail to reactivate the exact original host app/input field even though the app no longer forces a Home Screen fallback. |
| Keyboard mic button | Opens main app through `shuoshuo://record?autoStart=1` when standby is not active; starts/stops via App Group when standby is active | `extensionContext.open` can return false; responder-chain, `UIApplication.open`, and host policy remain iOS-dependent. |
| Voice standby | Uses background task + timer polling, no silent audio keep-alive | iOS may suspend polling in background; previous silent-audio strategy caused `OSStatus 560557684` audio-session contention. |
| EN / Pinyin modes | Switches to next system keyboard | Cannot select a specific system keyboard. |
| Red error display | Keyboard shows App Group `.error` status | Audio-session errors may still appear if real recording fails; next debugging should collect live device logs. |

## Not Yet Implemented

- Fully reliable automatic return from main app to the exact previous host input field.
- Commercial-keyboard-style voice standby that survives background suspension without audio-session contention.
- App-aware tone profiles.
- Translation mode.
- Voice editing selected text.
- Custom English/Pinyin keyboard layouts.
- Automated UI tests and network-client mock tests.

## Product Priorities

1. Validate the Feishu-aligned KVC/audit/PID/process-name return flow on the user's device.
2. Add live device logging around `AVAudioSession`, app lifecycle, extension open URL, URL scheme return, and App Group timestamps.
3. Validate Doubao and MiMo ASR with 20-30 second Chinese recordings on device.
4. Improve Typeless-style output prompt quality with real recordings.
5. Add personal dictionary and model preset management.
