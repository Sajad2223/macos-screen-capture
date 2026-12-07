# macOS Screen Capture

A native SwiftUI screen recorder using ScreenCaptureKit and AVFoundation. It supports display/window selection, system and microphone audio, pause/resume, recording controls and a menu-bar status item.

## Getting started

macOS 13+ and Xcode. Screen Recording and Microphone permissions are requested by the application when those capture sources are used.

Run from the repository root:

```sh
xcodebuild -project ScreenRecorder.xcodeproj -scheme ScreenRecorder -configuration Debug -derivedDataPath tmp/build CODE_SIGNING_ALLOWED=NO build
```

## Project structure

`ScreenRecorder/` contains application source. `ScreenRecorder.xcodeproj/` is the Xcode project. `Supporting/` contains entitlements and Info.plist. `Tools/` contains optional build/install helpers.

## Configuration

Open `ScreenRecorder.xcodeproj` in Xcode to run the app. macOS requests Screen Recording and Microphone permissions when those sources are selected. Build helpers are in `Tools/`.
