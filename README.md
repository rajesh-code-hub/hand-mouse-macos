# Hand Mouse

A macOS app that turns the webcam into a mouse. Point with your index finger to move the cursor, and touch your thumb to click.

Built with SwiftUI, AVFoundation, Vision and CoreGraphics. No third-party dependencies. Camera frames are processed on the Mac and never saved.

<img src="docs/demo.gif" width="720" alt="Dragging a window and clicking in the Dock with hand gestures">

## Gestures

| Gesture | Action |
| --- | --- |
| Move your index finger | Move the pointer |
| Touch index fingertip to thumb tip | Click |
| Two quick pinches | Double-click |
| Keep pinching and move your hand | Drag |

Box size, pointer speed, steadiness and pinch sensitivity can be adjusted in the app.

## How it works

```
Camera ─▶ Vision hand pose ─▶ spike filter ─▶ One Euro filter ─▶ 120 Hz glide ─▶ CGEvent
                 └─▶ pinch distance ─▶ PinchDetector ─▶ click, drag, release
```

Detecting a hand was the easy part. Most of the work went into making the pointer feel steady.

### Smooth movement

- **Median of three frames** removes single-frame misdetections.
- **One Euro filter** smooths slow movement heavily and fast movement lightly, so the pointer is steady without feeling slow.
- **120 Hz output:** the camera delivers 30 to 60 frames per second, so a timer glides the cursor between frames instead of moving it in steps.

### Reliable clicks

- **Works at any distance:** fingertip distance is divided by hand size, so a pinch means the same thing near and far from the camera.
- **Separate press and release thresholds**, held for a few frames, stop a click from flickering.
- **Click lock:** pinching moves the index finger, so the pointer freezes during a click and lands where it was aimed.
- **No stuck button:** if the hand leaves the frame, a held click is released.

### Concurrency

Capture and Vision run on a background queue. Results go to the main actor in frame order, and duplicate or late frames are dropped.

## Structure

```
HandMouse/
├── App/
├── Camera/      Capture session and Vision hand pose
├── Tracking/    Filters, pinch detection, pointer states, CGEvent output
└── Views/
```

## Run it

Requires Xcode 27 or later, macOS 27.2 or later, and a camera.

1. Open `HandMouse.xcodeproj` and choose your team under **Signing & Capabilities**.
2. Run the app and allow camera access.
3. Turn on **Control the mouse pointer**. macOS asks for Accessibility permission, which any app needs to move the pointer. Allow it in **System Settings › Privacy & Security › Accessibility**, then turn the switch on again.

The app isn't sandboxed, because a sandboxed app can't send mouse events to other apps.

## Limitations

- One hand, on the main display only.
- Left click only. There is no right-click or scrolling yet.

## Author

Rajesh Gondaliya · [Portfolio](https://rajesh-code-hub.github.io/portfolio/) · [LinkedIn](https://www.linkedin.com/in/rajesh-gondaliya-8a40a1190)
