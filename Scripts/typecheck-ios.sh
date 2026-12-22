#!/bin/sh
# Type-checks both targets for iOS 15 using the Mac Catalyst (iOS on Mac) SDK that ships with the Command Line Tools.
# This catches UIKit, AVFoundation and iOS-only SwiftUI mistakes without Xcode. It is not a full iOS build: run
# `xcodebuild -scheme Retainwise -destination 'generic/platform=iOS'` where Xcode is installed.
set -e
cd "$(dirname "$0")/.."
SDK=$(xcrun --sdk macosx --show-sdk-path)
TARGET=arm64-apple-ios15.0-macabi
OUT=.build/typecheck-ios
mkdir -p "$OUT"
FLAGS="-swift-version 5 -target $TARGET -sdk $SDK -F $SDK/System/iOSSupport/System/Library/Frameworks -I $SDK/System/iOSSupport/usr/lib/swift"
swiftc $FLAGS -parse-as-library -module-name RetainwiseCore -emit-module -emit-module-path "$OUT/RetainwiseCore.swiftmodule" Sources/RetainwiseCore/*.swift
swiftc $FLAGS -parse-as-library -module-name Retainwise -emit-module -emit-module-path "$OUT/Retainwise.swiftmodule" -I "$OUT" Sources/Retainwise/*.swift
swiftc $FLAGS -parse-as-library -module-name RetainwiseDemo -typecheck -I "$OUT" Examples/RetainwiseDemo/*.swift
# CocoaPods compiles both folders as one module named Retainwise (Retainwise.podspec).
swiftc $FLAGS -parse-as-library -module-name Retainwise -typecheck Sources/RetainwiseCore/*.swift Sources/Retainwise/*.swift
echo "iOS (Mac Catalyst) type-check passed (also as one CocoaPods module): RetainwiseCore, Retainwise and Examples/RetainwiseDemo"
