# retainwise for iOS

In-app NPS and feedback surveys for iOS 15+. Hear why customers stay or leave, right inside your app: surveys show
on the screens and after the actions you choose, in your brand's colours, and answers arrive in retainwise even when
the phone was offline.

- Every question type the web widget has: NPS, rating, stars, customer effort (CES), single and multiple choice,
  yes/no, open questions (with optional voice notes), contact details, messages, buttons, thank-you and redirect.
- Your survey's look (colour, corner radius, light, dark or automatic, font style, logo), its translations and the
  built-in strings in English, French, German and Spanish, logic (only show if, hide if, jumps), and personal text
  like `{{first_name | there}}`.
- A bottom sheet, or a centred card for surveys set to "pop-up" (modal). Dynamic Type, VoiceOver labels and focus,
  44 pt tap targets.
- No dependencies. Install with Swift Package Manager.

## Install

**Swift Package Manager.** In Xcode: File → Add Package Dependencies… →
`https://github.com/retainwise/retainwise-ios`, version
`0.2.0` or later, and add the **Retainwise** library to your app target. Or in `Package.swift`:

```swift
.package(url: "https://github.com/retainwise/retainwise-ios", from: "0.2.0"),
// …
.target(name: "YourApp", dependencies: [.product(name: "Retainwise", package: "retainwise-ios")]),
```

**CocoaPods.** The CocoaPods trunk stopped taking new pods in December 2026, so `Retainwise` is not on it. If your
app still uses CocoaPods, install from this repository's tag:
`pod 'Retainwise', :git => 'https://github.com/retainwise/retainwise-ios.git', :tag => '0.2.0'`.

`RetainwiseCore` is also a product: the engine without any UI (for apps that draw their own survey). Most apps want
`Retainwise`.

### Voice notes: Info.plist

Open questions can offer "Record a voice note": you play it in retainwise and read it written out. iOS needs a reason
before an app may use the microphone, so add this to your app's Info.plist (Target → Info → Custom iOS Target
Properties), in your own words:

```xml
<key>NSMicrophoneUsageDescription</key>
<string>To answer a survey with a voice note. It is sent with your answer and written out as text.</string>
```

Without the key the button is simply not shown and people type instead.

- **When it records.** The microphone is asked for only when someone taps the button, and released as soon as they stop
  (2 minutes at most). They can play the note, delete it or record it again. Nothing is sent until they press Next or
  Submit. If they delete it or close the survey first, the recording is deleted.
- **What is sent.** First the answer, as text: `Voice note (0:12)`, after what they typed, if anything. Then the
  recording (AAC in an .m4a file, about 0.25 MB a minute), to your data region over https. It is stored encrypted there,
  and its words are added to the answer.
- **On a bad network.** The recording goes up on its own, so the survey and the other answers never wait for it. If it
  fails it is tried again after 3, 15 and 60 seconds, then every 5 minutes and when the app is opened again, for an
  hour. Offline, it waits with its answer and goes when that is saved, also after a restart.
- **If it never gets through,** the recording is deleted from the phone and the answer stays as text: you see
  `Voice note (0:12)` with nothing to play. The server takes a recording for 2 hours after the survey's first saved
  answer, so a phone that is offline for longer loses it.
- **On the phone** it is a file in the app's caches folder, never in a backup. It is deleted once the server has it.
- If retainwise can't take recordings, the button goes away and people type.

The recording is personal data. In App Store Connect, add **Audio Data** to your app's privacy answers when you turn voice
notes on, and make sure your privacy notice covers it.

## Quick start

```swift
import Retainwise

// 1. At launch (App.init or application(_:didFinishLaunchingWithOptions:)).
//    Your publishable key and your data region's host are in retainwise → Settings → Install code and API.
Retainwise.configure(key: "pk_live_…", apiHost: "https://api.retainwise.io")

// 2. When someone logs in.
Retainwise.identify(userId: user.id, traits: ["email": .string(user.email), "first_name": .string(user.firstName), "plan": "pro"])

// 3. Tell retainwise where people are and what they do.
Retainwise.screen("Settings")                       // or .retainwiseScreen("Settings") on a SwiftUI view
Retainwise.track("report_exported", properties: ["format": "csv"])

// 4. When they log out.
Retainwise.reset()
```

That is all: when a survey is due (its screen, event, audience and timing rules all match), it appears by itself.

Hosts by data region: US `https://api.retainwise.io`, EU `https://api.eu.retainwise.io`, India
`https://api.in.retainwise.io`. Use the one in your install code; the SDK never sends anything to another region.

### Screens

Surveys can be limited to screens (in the survey builder: "Where people answer" → "In your mobile app, as a pop-up", then "Which screens in your mobile app", matched on the names you
send). Name screens the way you think of them, and keep the names stable:

```swift
// SwiftUI
SettingsView().retainwiseScreen("Settings")

// UIKit
override func viewDidAppear(_ animated: Bool) {
    super.viewDidAppear(animated)
    Retainwise.screen("Settings")
}
```

Each `screen` call also checks whether a survey is due. The current screen is sent with every call, so displays and
answers show where they happened.

### Identity verification

The publishable key is public, so a user id alone proves nothing. Turn on identity verification (retainwise →
Settings → Install code and API) and send a `userHash` with `identify`: HMAC-SHA256 of the user id with your identity secret,
in lower-case hex, **made on your server** and sent to the app with the user's session. Never put the identity secret
in the app. The server SDKs have a helper (`identityHash(userId, secret)` in Node, `identity_hash` in Python and Ruby,
`Retainwise::identityHash` in PHP).

```swift
Retainwise.identify(userId: session.userId, traits: ["email": .string(session.email)], userHash: session.retainwiseHash)
```

### Everything else

| Call | What it does |
|---|---|
| `Retainwise.configure(key:apiHost:options:)` | Start. `RetainwiseOptions(debug:locale:timeout:autoShow:)` |
| `Retainwise.identify(userId:traits:userHash:)` | Who is using the app. `email` and `name` traits go on the person, the rest become attributes |
| `Retainwise.track(_:properties:)` | Something they did; may show a survey waiting for this event |
| `Retainwise.screen(_:)` | The screen they are on |
| `Retainwise.group(id:traits:)` | Their company (account) |
| `Retainwise.set(language:country:)` | Language and country, when the app knows better than the device. `nil` leaves a value as it is, `""` clears it |
| `Retainwise.show(survey:force:)` | Open a survey by key from code (its trigger and delay are skipped; audience and frequency still apply). `force: true` skips every rule, with a test key only |
| `Retainwise.close()` | Close the survey on screen (not counted as dismissed) |
| `Retainwise.reset()` | Log out: new anonymous id, no user |
| `Retainwise.preview(_:traits:)` | Show a survey payload without saving anything, for design checks |
| `Retainwise.flush()` | Send answers kept while offline now (also done at launch, on foreground and when the network is back) |
| `Retainwise.delegate` / `Retainwise.on(_:_:)` | Survey events, on the main thread |

Traits and properties are `[String: RetainwiseValue]`, which takes literals (`"pro"`, `3`, `true`) and `.string(x)`
for variables; nested values are dropped and strings are cut to 500 characters, like the web widget.

```swift
final class Analytics: RetainwiseDelegate {
    func retainwiseDidCompleteSurvey(surveyId: String, responseId: String) { /* … */ }
}
Retainwise.delegate = analytics          // held weakly

let sub = Retainwise.on(.completed) { event in print(event.surveyId) }
Retainwise.off(sub)
```

Events: `shown`, `answered` (each answer saved), `completed`, `thanks`, `closed(completed:)`.

## How it behaves

- **Safe anywhere.** Every call can be made from any thread, at any time; calls made before `configure` are kept and
  run in order once it is called. Nothing throws, and the SDK logs only with `debug: true` (plus a warning for a wrong
  key or region).
- **In order.** Requests go out one at a time, in the order the calls were made, so `identify` reaches the server
  before the next survey check and answers arrive in order. Who is asking is fixed when a call is made, so a later
  `reset()` never re-labels an earlier call.
- **Ids.** An anonymous id (`a_` + 32 hex) and the user id are kept in a UserDefaults suite of their own
  (`com.retainwise.sdk`). `reset()` clears both.
- **Answers are saved after every question** with the same response id, and once more marked complete at the end.
  Closing a survey before the end records a dismissal.
- **Offline.** Answers that fail with a network error or a server error (5xx) are kept on the device and retried with
  the same ids (backoff from 5 seconds to 10 minutes; at launch, on foreground and as soon as any request succeeds).
  Errors like a refused answer (4xx) are never retried. At most 50 surveys' answers are kept, for at most 7 days.
  A voice note waiting to be sent is kept too (see "Voice notes"). Nothing else is stored.
- **What is sent.** With every call: the anonymous id, the user id and hash after `identify`, `platform: "ios"`, the
  current screen, the app version, the iOS version and `phone` or `tablet`, plus the header
  `X-Retainwise-Client: ios/0.2.0`. With survey checks: the device's preferred languages (or the one you set), the
  country you set, and how long this visit and this person have been around (for "show after N seconds" rules).
  After an answer with a voice note is saved: its recording. Never a web address.
- **Delays.** A survey's "wait N seconds" runs on the device; a survey waiting for a later moment is checked again when
  it is due.

## Differences from the web widget

- Positions: `modal` is a centred card over a dimmed screen; the corner, side panel and banner positions are a bottom
  sheet (sized to the question on iOS 16+, half height on iOS 15). Swiping the sheet down closes the survey.
- Custom CSS from the survey's design does not apply in the app.
- Buttons and redirects open `https://` links in the browser; links that are only a path on your website (`/pricing`)
  are not opened from the app.
- Large text: the 0–10 scale wraps onto two rows whenever 11 buttons cannot each be 44 pt wide.

## What was built and tested where

This SDK was written on a Mac with the Swift 6 command line tools, without Xcode:

- **Compiled and tested on macOS:** `RetainwiseCore` and the SwiftUI views (`swift build`), and 52 offline tests with a
  mock server (`swift test`, swift-testing): voice note uploads (order, retries, refusals, a restart, deleting the
  file), queue order, identify before the next check, ids, the mobile fields,
  survey decoding from real server payloads (every question type), logic, personal text, strings, the full survey
  flow with a fake presenter, offline retry with backoff, region and 4xx handling.
- **Live:** `RETAINWISE_LIVE=1 swift test --filter LiveTests` against the local dev server: identify, track, group,
  mobile eligibility, displays and answers for the seeded surveys, and a voice note: an .m4a made on a Mac with the
  recorder's settings (6 seconds, and 2 minutes at 514 KB) was taken, played back in Chrome and read by the server's
  ffmpeg (stored by the server as channel `ios`, client `ios/0.2.0`).
- **Type-checked for iOS, not built:** `Scripts/typecheck-ios.sh` type-checks every file for iOS 15 against the
  Mac Catalyst SDK in the command line tools, including the UIKit presenter, voice notes (AVFoundation), the demo
  app, and the single-module CocoaPods layout.
- **Built with Xcode on every push** (GitHub Actions, `.github/workflows/ci.yml`): the tests, an iOS build, an iOS
  Simulator build, the type-check, and `pod lib lint` for the git-based pod.
- **Not done yet (0.2.0 is a beta):** running the UI by hand on iPhone and iPad, VoiceOver and Dynamic Type checks,
  and recording a real voice note on a phone. Please report anything that looks wrong in Issues.

Tests need Xcode 16 or the Swift 6 toolchain (swift-testing); the package itself builds with Swift 5.9 and later.

## Example app

`Examples/RetainwiseDemo/` has the sources of a small SwiftUI app (two screens, identify, track, show, a preview of
every question type, and the events as they happen). In Xcode: File → New → Project → iOS App (SwiftUI), add this
package as a local package (File → Add Package Dependencies… → Add Local…), replace the generated Swift files with the
demo's two files, add `NSMicrophoneUsageDescription` to Info.plist, and put your test key in `RetainwiseDemoApp.swift`.
