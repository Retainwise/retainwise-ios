# Changelog

All notable changes to the retainwise iOS SDK (the `Retainwise` Swift package). This project follows
[Semantic Versioning](https://semver.org/).

## 0.2.0

- Voice notes reach you: the recording is sent after its answer is saved, stored encrypted in your data region and
  written out as text. Before this version only the text `Voice note (0:12)` was saved and the audio stayed on the phone.
- The recording is sent on its own and tried again for an hour, so it never holds up the survey or the other answers.
  It is deleted from the phone once it is sent, when it can't be, and when the person deletes it or closes the survey.
- The line under the button now says the note "is written out as text" (English, French, German, Spanish).
- "Powered by retainwise" shows our blue mark, as on websites, and a thank-you starts with a green tick. When the thank-you has no
  words of its own under it, a line says "Your feedback is on its way." (English, French, German, Spanish).
- If the server takes no recordings the button is not shown, and a placeholder that talks about voice is replaced.
- For apps that draw their own survey: `SurveySession.answer(_:_:voice:)`, `SurveySession.takesVoice(_:)`, `VoiceClip`
  and `RetainwiseClient.unsentVoiceNoteCount`.
- Before you update: change your `NSMicrophoneUsageDescription`, your App Store privacy answers (Audio Data) and your
  privacy notice, since recordings now leave the phone. See "Voice notes" in the README.

## 0.1.1

- The company's privacy notice shows under the survey: its own line and a "Privacy notice" link, in the survey's
  language (English, French, German, Spanish), opened in the browser. On when it is on in Settings, Privacy.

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
  the device and the answer is `Voice note (0:12)` (changed in 0.2.0).
- Answers saved after every question with one client-made response id; kept and retried with backoff when offline
  or on 5xx, never on 4xx; never sent to another region's host.
