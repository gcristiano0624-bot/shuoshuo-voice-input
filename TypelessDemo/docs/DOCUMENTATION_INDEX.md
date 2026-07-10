# Documentation Index

Current version: `v2.1`

## User And Release Docs

- `README.md` — user-facing project overview, quick start, feature summary, and current limitations.
- `CHANGELOG.md` — versioned change history.
- `docs/RELEASE_NOTES.md` — GitHub Release notes for the latest source release, `v2.1`.

## Engineering Docs

- `docs/ARCHITECTURE.md` — runtime architecture, target layout, data flow, and launch/standby architecture.
- `docs/CODE_GUIDE.md` — source map, module responsibilities, coding rules.
- `docs/FEATURE_MAP.md` — implemented features, partial features, known gaps.
- `docs/RUNBOOK.md` — build, validation, release, and troubleshooting commands.
- `docs/NEXT_STEPS.md` — current follow-up roadmap after `v2.1`.
- `docs/AI_CONTEXT.md` — compact handoff for future AI-assisted development.
- `docs/AGENT_INDEX.md` — entry-point index for **AI agents**: what to read, what to edit, what to avoid, and how to verify. Distinct from the human-oriented `DOCUMENTATION_INDEX.md` and the compact `AI_CONTEXT.md`.
- `docs/KNOWN_ISSUES.md` — current unresolved Typeless-style launch/standby issue, red error history, and next debugging plan.

## Release Snapshot

- App display name: `说说`
- App target: `Shuoshuo`
- Keyboard extension: `ShuoshuoKeyboard`
- Version: `2.1` (build `39`)
- Latest planned tag: `v2.1`
- Platform: iOS 17+
- Build tool: `xcodegen` + `xcodebuild`
- Packaging: source release; DMG not applicable for iOS.

## Current Critical Gap

The project now performs session-based jump handoff, immediate return request, deferred keyboard recording, Feishu-aligned KVC/audit/PID/process-name host capture, and whitelist URL-scheme return attempts. iOS still may not automatically return from the main app to the exact previous host input field; start new debugging from `docs/KNOWN_ISSUES.md`.

Cloud configuration has also changed recently: Quick/Pro model names are fully manual and always use the cloud OpenAI-compatible Base URL/API key, while MiMo ASR stays separate.
