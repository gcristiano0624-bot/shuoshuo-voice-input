# Feature Map

Version: `v1.17`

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

## Partial

| Feature | Current Shape | Gap |
|---|---|---|
| Typeless-like launch/standby | Keyboard can request standby setup; main app defers recording until keyboard becomes active again | iOS may still return to Home Screen instead of the original host app/input field. |
| Keyboard mic button | Opens main app through `shuoshuo://record?autoStart=1` when standby is not active; starts/stops via App Group when standby is active | `extensionContext.open` can return false; responder-chain and UIApplication runtime calls are host/iOS-policy dependent. |
| Voice standby | Uses background task + timer polling, no silent audio keep-alive | iOS may suspend polling in background; previous silent-audio strategy caused `OSStatus 560557684` audio-session contention. |
| EN / Pinyin modes | Switches to next system keyboard | Cannot select a specific system keyboard. |
| Red error display | Keyboard shows App Group `.error` status | Audio-session errors may still appear if real recording fails; next debugging should collect live device logs. |

## Not Yet Implemented

- PiP continuous recording.
- Reliable automatic return from main app to the exact previous host input field.
- Commercial-keyboard-style voice standby that survives background suspension without audio-session contention.
- App-aware tone profiles.
- Translation mode.
- Voice editing selected text.
- Custom English/Pinyin keyboard layouts.
- Automated UI tests and network-client mock tests.

## Product Priorities

1. Validate or redesign the Typeless-like launch/return/standby flow.
2. Add live device logging around `AVAudioSession`, app lifecycle, extension open URL, and App Group timestamps.
3. Validate Doubao and MiMo ASR with 20-30 second Chinese recordings on device.
4. Improve Typeless-style output prompt quality with real recordings.
5. Add personal dictionary and model preset management.
