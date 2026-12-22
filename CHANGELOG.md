# Changelog

All notable changes to the retainwise iOS SDK (the `Retainwise` Swift package). This project follows
[Semantic Versioning](https://semver.org/).

## 0.1.0 - 2026-12-22

First release, a beta, on Swift Package Manager.

- `Retainwise.configure(key:apiHost:options:)`, `identify(userId:traits:userHash:)`, `track(_:properties:)`,
  `screen(_:)`, `group(id:traits:)`, `set(language:country:)`, `show(survey:force:)`, `close()`, `reset()`,
  `preview(_:traits:)`, `flush()`, a `RetainwiseDelegate` and closure events (`on` / `off`).
- `.retainwiseScreen("Name")` SwiftUI modifier.
- One serial request queue: calls before `configure` are replayed in order, identity is stamped when a call is made.
- Anonymous id (`a_` + 32 hex) and user id in a UserDefaults suite of their own; `reset()` clears both.
- App facts on every call: `platform: "ios"`, `screen`, `app_version`, `os_version`, `device`, and the
  `X-Retainwise-Client: ios/0.1.0` header.
- Every question type, logic, personal text, translations and built-in strings in four languages, the survey's look
  and dark mode, a bottom sheet or centred card, Dynamic Type, VoiceOver labels and focus, 44 pt targets.
- Voice notes with AVAudioRecorder: shown only when the app declares `NSMicrophoneUsageDescription`; the audio stays on
  the device and the answer is `Voice note (0:12)`.
- Answers saved after every question with one client-made response id; kept and retried with backoff when offline
  or on 5xx, never on 4xx; never sent to another region's host.
