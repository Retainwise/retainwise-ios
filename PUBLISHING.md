# Releasing the iOS SDK

The package is installed with Swift Package Manager straight from this repository. A release is a git tag.

1. Bump `RetainwiseSDK.version` (Sources/RetainwiseCore/Support.swift), `s.version` in `Retainwise.podspec` and
   CHANGELOG.md together.
2. Push to `main` and wait for CI (tests, iOS and Simulator builds, type-check, `pod lib lint`) to pass.
3. Tag the commit with a plain semantic version and push the tag:

   ```sh
   git tag 0.2.0 && git push origin 0.2.0
   ```

4. Check it in a new Xcode project: File → Add Package Dependencies… → `https://github.com/retainwise/retainwise-ios`.
5. Create a GitHub release for the tag with the CHANGELOG entry.

CocoaPods: the trunk stopped taking new pods in December 2026, so there is no `pod trunk push`. Apps that use
CocoaPods install from the git tag (see README).

Before 1.0, also check by hand on an iPhone and an iPad simulator and a real phone: each question type in light and
dark mode and at the largest text size, VoiceOver focus and labels, the sheet resizing, and a voice note:
record, play, delete, record again, send, then hear it and read it in retainwise. Send one in airplane mode too, then
switch the network back on.
