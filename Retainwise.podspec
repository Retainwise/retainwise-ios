Pod::Spec.new do |s|
  s.name             = 'Retainwise'
  s.version          = '0.1.0'
  s.summary          = 'In-app NPS and feedback surveys for iOS, from retainwise.'
  s.description      = <<-DESC
    Show retainwise surveys (NPS, CSAT, CES, ratings, choices, open questions with voice notes) inside your iOS app,
    targeted by screen, event and person. SwiftUI views in a UIKit bottom sheet or centred card, offline-safe answers.
  DESC
  s.homepage         = 'https://retainwise.io'
  s.license          = { :type => 'MIT', :file => 'LICENSE' }
  s.author           = { 'retainwise' => 'hello@retainwise.io' }
  # The public mirror of sdks/ios (see PUBLISHING.md): Swift Package Manager needs Package.swift at a repository's root.
  s.source           = { :git => 'https://github.com/retainwise/retainwise-ios.git', :tag => s.version.to_s }

  s.ios.deployment_target = '15.0'
  s.swift_versions   = ['5.9', '5.10'] # Swift 5 language mode, as Package.swift (tools 5.9); apps in Swift 6 mode can still use it
  s.frameworks       = 'Foundation', 'UIKit', 'SwiftUI', 'AVFoundation'

  # One module named Retainwise: the core and the UI are compiled together, so `import Retainwise` is all an app
  # needs (the `#if canImport(RetainwiseCore)` imports are skipped here).
  s.source_files     = 'Sources/RetainwiseCore/**/*.swift', 'Sources/Retainwise/**/*.swift'
end
