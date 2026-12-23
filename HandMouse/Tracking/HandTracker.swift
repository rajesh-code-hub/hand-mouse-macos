//
//  HandTracker.swift
//  HandMouse
//
//  Turns hand samples from the camera into pointer movement, clicks and drags.
//

import AVFoundation
import Combine
import Foundation

@MainActor
final class HandTracker: ObservableObject {
    /// Starting values, used until a slider is moved. Changes are then remembered.
    private enum Defaults {
        static let boxSize = 0.66
        static let pointerSpeed = 0.5
        static let boxPosition = 0.8
        static let steadiness = 1.0
        static let pinchThreshold = 0.12   // fingertips fully touching
    }

    // MARK: Live state

    /// Index fingertip in the camera image (0...1), for the on-screen dot.
    @Published private(set) var pointer: CGPoint?
    @Published private(set) var isPinching = false
    /// The pointer is held still so a click lands where it was aimed.
    @Published private(set) var isLocked = false
    /// Current pinch distance, or nil when it can't be measured.
    @Published private(set) var pinchLevel: Double?
    @Published private(set) var status = "Starting camera…"
    /// Camera image width ÷ height, so the preview and its dot match the real image.
    @Published private(set) var videoAspect: CGFloat = 16.0 / 9.0

    @Published var isEnabled = false {
        didSet { enabledChanged() }
    }

    // MARK: Settings

    /// Width of the tracking box as a fraction of the image. Smaller needs less hand movement.
    @Published var boxSize = HandTracker.saved("horizontalArea", default: Defaults.boxSize) {
        didSet { UserDefaults.standard.set(boxSize, forKey: "horizontalArea") }
    }
    /// Vertical center of the tracking box (0 = top, 1 = bottom).
    @Published var boxPosition = HandTracker.saved("verticalCenter", default: Defaults.boxPosition) {
        didSet { UserDefaults.standard.set(boxPosition, forKey: "verticalCenter") }
    }
    /// Sensitivity in the middle of the box. The box edges always map to the screen edges.
    @Published var pointerSpeed = HandTracker.saved("pointerSpeed", default: Defaults.pointerSpeed) {
        didSet { UserDefaults.standard.set(pointerSpeed, forKey: "pointerSpeed") }
    }
    /// 0 = fast but jittery, 1 = very steady.
    @Published var steadiness = HandTracker.saved("steadiness", default: Defaults.steadiness) {
        didSet { UserDefaults.standard.set(steadiness, forKey: "steadiness") }
    }
    /// How close the fingertips must be to click, relative to hand size.
    @Published var pinchThreshold = HandTracker.saved("indexPinchThreshold", default: Defaults.pinchThreshold) {
        didSet { UserDefaults.standard.set(pinchThreshold, forKey: "indexPinchThreshold") }
    }

    private static func saved(_ key: String, default value: Double) -> Double {
        UserDefaults.standard.object(forKey: key) as? Double ?? value
    }

    // MARK: Tracking box

    /// The part of the camera image that maps to the whole screen, in fractions of the image.
    /// It has the screen's shape, so equal hand movements move the pointer equally in both directions.
    var trackingBox: CGRect {
        let aspectRatio = videoAspect / cursor.screenAspect
        let width = min(CGFloat(boxSize), 0.86 / aspectRatio)
        let height = min(width * aspectRatio, 0.86)
        // Stay out of the bottom 12% of the image. Reaching the bottom of the screen
        // must not push the hand out of the camera's view.
        let top = min(max(CGFloat(boxPosition) - height / 2, 0.02), max(0.02, 0.88 - height))
        return CGRect(x: (1 - width) / 2, y: top, width: width, height: height)
    }

    var session: AVCaptureSession { pipeline.session }

    // MARK: Internals

    private let pipeline = CameraPipeline()
    private let cursor = CursorController()
    private var hasStarted = false
    private var needsAccessibility = false

    private var spikeFilter = MedianFilter()
    private var filterX = OneEuroFilter()
    private var filterY = OneEuroFilter()
    private var lastSampleTime: Double = -1
    /// The last pointer position we computed, in screen points.
    private var position: CGPoint?

    // Pinch, click and drag
    private var pinch = PinchDetector()
    private var isDragging = false
    /// True only while a mouse-down event we posted has not been released.
    private var isButtonDown = false
    private var pressAnchor: CGPoint?
    private var filteredAtPress: CGPoint?
    private let dragThreshold: CGFloat = 50   // points the hand must move while pinched to start a drag

    // Click lock
    private var lockedAt: CGPoint?
    private var calmFrames = 0
    private var holdUntil: Double = 0
    private var glideOffset: CGPoint = .zero  // lets the pointer glide back instead of jumping
    private let deadZone: CGFloat = 3         // points: ignore tinier movements to hold still on small buttons
    private let holdAfterRelease = 0.35       // seconds: stay locked while the fingers open again

    // Output smoothing. The camera gives 30 to 60 fps and the display refreshes at up to 120 Hz,
    // so a 120 Hz timer glides the real cursor toward the latest target.
    private var outputTimer: Timer?
    private var outputTarget: CGPoint?
    private var outputCurrent: CGPoint?

    // MARK: Lifecycle

    func start() {
        guard !hasStarted else { return }
        hasStarted = true

        let timer = Timer(timeInterval: 1.0 / 120.0, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.glideCursor() }
        }
        RunLoop.main.add(timer, forMode: .common)
        outputTimer = timer

        pipeline.onSample = { [weak self] sample in
            // DispatchQueue.main keeps frames in order. Task does not guarantee order.
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self?.handle(sample) }
            }
        }

        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            startCamera()
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { granted in
                Task { @MainActor in
                    if granted { self.startCamera() } else { self.status = "Camera access denied" }
                }
            }
        default:
            status = "Camera access denied. Enable it in System Settings › Privacy & Security › Camera."
        }
    }

    private func startCamera() {
        status = pipeline.configureAndStart() ?? "Show your hand to the camera"
    }

    private func enabledChanged() {
        if isEnabled && !cursor.hasAccessibility {
            needsAccessibility = true
            cursor.requestAccessibility()
            isEnabled = false
            updateStatus(didPress: false)
            return
        }
        if isEnabled {
            needsAccessibility = false
        } else {
            endPinch()
        }
        outputTarget = nil
        outputCurrent = nil
    }

    // MARK: Frame handling

    private func handle(_ sample: HandSample?) {
        guard let sample else {
            handLost()
            return
        }
        if sample.time.isFinite {
            guard sample.time > lastSampleTime else { return }   // duplicate or out-of-order frame
            lastSampleTime = sample.time
        }
        if abs(sample.aspect - videoAspect) > 0.01 { videoAspect = sample.aspect }
        pinchLevel = sample.pinchRatio.map(Double.init)
        pointer = sample.pointer

        // If Vision is unsure where the fingertip is, hold still rather than follow a guess.
        // Accept a less certain fingertip while pinching, so a drag doesn't stall in shadow.
        let isFingertipReliable = sample.indexConfidence > (pinch.isDown ? 0.3 : 0.4)

        // Capture time, not arrival time, so the filters see evenly spaced frames.
        let now = sample.time.isFinite ? sample.time : ProcessInfo.processInfo.systemUptime
        let target = smooth(screenPoint(for: sample.pointer), at: now)

        let event = pinch.update(ratio: sample.pinchRatio, threshold: CGFloat(pinchThreshold), isDragging: isDragging)
        isPinching = pinch.isDown

        // Freeze the pointer during a click, and briefly after while the fingers open.
        let shouldLock = !isFingertipReliable || (pinch.isDown && !isDragging) || now < holdUntil
        calmFrames = shouldLock ? 0 : calmFrames + 1
        if shouldLock, lockedAt == nil, !isDragging {
            lockedAt = position ?? cursor.currentLocation
        }

        switch event {
        case .pressed:
            position = press(target)
        case .released:
            position = release(target, now: now)
        case nil where pinch.isDown:
            position = followPinch(target, isFingertipReliable: isFingertipReliable)
        case nil:
            position = follow(target)
        }

        isLocked = lockedAt != nil || (pinch.isDown && !isDragging)
        updateStatus(didPress: event == .pressed)
    }

    /// Maps the fingertip from the tracking box to the screen.
    private func screenPoint(for fingertip: CGPoint) -> CGPoint {
        let box = trackingBox
        // The screen edge is reached 2% inside the box line, so touching the line is enough.
        let margin: CGFloat = 0.02
        func normalize(_ value: CGFloat) -> CGFloat {
            min(max((value - margin) / (1 - 2 * margin), 0), 1)
        }
        return cursor.screenPoint(normalized: CGPoint(
            x: speedCurve(normalize((fingertip.x - box.minX) / box.width)),
            y: speedCurve(normalize((fingertip.y - box.minY) / box.height))
        ))
    }

    /// Maps 0...1 to 0...1 with slope `pointerSpeed` at the center.
    /// f(u) = u·s / (1 + (s − 1)·|u|) is smooth and always increasing, so the pointer never jumps.
    private func speedCurve(_ value: CGFloat) -> CGFloat {
        let speed = CGFloat(pointerSpeed)
        let u = value * 2 - 1
        let curved = u * speed / (1 + (speed - 1) * abs(u))
        return min(max((curved + 1) / 2, 0), 1)
    }

    private func smooth(_ point: CGPoint, at time: Double) -> CGPoint {
        let target = spikeFilter.filter(point)
        // Even at full steadiness, 0.5 Hz lets the pointer catch up within about half a second.
        let minCutoff = 0.5 + (1 - steadiness) * 3.0
        let beta = 0.004
        return CGPoint(
            x: filterX.filter(Double(target.x), at: time, minCutoff: minCutoff, beta: beta),
            y: filterY.filter(Double(target.y), at: time, minCutoff: minCutoff, beta: beta)
        )
    }

    // MARK: Pointer states

    private func press(_ target: CGPoint) -> CGPoint {
        let anchor = lockedAt ?? position ?? target
        lockedAt = anchor
        pressAnchor = anchor
        filteredAtPress = target
        isDragging = false
        if isEnabled {
            snapCursor(to: anchor)
            cursor.press(at: anchor)
            isButtonDown = true
        }
        return anchor
    }

    private func followPinch(_ target: CGPoint, isFingertipReliable: Bool) -> CGPoint {
        // It becomes a drag only when the whole hand clearly moves after the press.
        if !isDragging, let start = filteredAtPress, let anchor = pressAnchor,
           hypot(target.x - start.x, target.y - start.y) > dragThreshold {
            isDragging = true
            lockedAt = nil
            // Start the drag exactly at the click point, then follow the hand.
            glideOffset = CGPoint(x: anchor.x - start.x, y: anchor.y - start.y)
        }
        guard isDragging else { return lockedAt ?? pressAnchor ?? target }
        if !isFingertipReliable, let position { return position }

        let point = target.offset(by: glideOffset)
        moveCursor(to: point)
        return point
    }

    private func release(_ target: CGPoint, now: Double) -> CGPoint {
        let point = isDragging ? target.offset(by: glideOffset) : (pressAnchor ?? lockedAt ?? target)
        if isButtonDown {
            snapCursor(to: point)
            cursor.release(at: point)
            isButtonDown = false
        }
        lockedAt = point
        holdUntil = now + holdAfterRelease
        pressAnchor = nil
        filteredAtPress = nil
        isDragging = false
        return point
    }

    private func follow(_ target: CGPoint) -> CGPoint {
        if let locked = lockedAt {
            if calmFrames >= 4 {
                // Unlock: continue from the locked spot and glide back to the finger.
                glideOffset = CGPoint(x: locked.x - target.x, y: locked.y - target.y)
                lockedAt = nil
            }
            return locked
        }

        glideOffset = CGPoint(x: glideOffset.x * 0.85, y: glideOffset.y * 0.85)
        let point = target.offset(by: glideOffset)
        if let position, hypot(point.x - position.x, point.y - position.y) < deadZone {
            return position
        }
        moveCursor(to: point)
        return point
    }

    private func handLost() {
        endPinch()
        spikeFilter.reset()
        filterX.reset()
        filterY.reset()
        outputTarget = outputCurrent
        pointer = nil
        pinchLevel = nil
        position = nil
        lockedAt = nil
        isLocked = false
        calmFrames = 0
        holdUntil = 0
        glideOffset = .zero
        updateStatus(didPress: false)
    }

    /// Ends any pinch and makes sure the mouse button isn't left stuck down.
    private func endPinch() {
        if isButtonDown {
            cursor.release(at: (isDragging ? position : pressAnchor) ?? cursor.currentLocation)
            isButtonDown = false
        }
        pinch.reset()
        isPinching = false
        isDragging = false
        pressAnchor = nil
        filteredAtPress = nil
    }

    private func updateStatus(didPress: Bool) {
        if needsAccessibility {
            status = "Allow HandMouse in System Settings › Privacy & Security › Accessibility, then turn this on again."
        } else if pointer == nil {
            status = "No hand detected"
        } else if !isEnabled {
            status = "Tracking. Turn on control to move the pointer."
        } else if didPress {
            status = "Click"
        } else if isDragging {
            status = "Dragging. Open your fingers to drop."
        } else if pinch.isDown {
            status = "Clicked. Open your fingers to release, or move your hand to drag."
        } else if lockedAt != nil {
            status = "Pointer locked for clicking"
        } else {
            status = "Tracking. Touch index fingertip to thumb tip to click."
        }
    }

    // MARK: Cursor output

    private func moveCursor(to point: CGPoint) {
        guard isEnabled else { return }
        if outputCurrent == nil { outputCurrent = cursor.currentLocation }
        outputTarget = point
    }

    /// Jumps straight to a point, so clicks land exactly.
    private func snapCursor(to point: CGPoint) {
        outputTarget = point
        outputCurrent = point
        cursor.move(to: point, dragging: isButtonDown)
    }

    private func glideCursor() {
        guard isEnabled, let target = outputTarget, let current = outputCurrent else { return }
        let dx = target.x - current.x, dy = target.y - current.y
        if abs(dx) < 0.25 && abs(dy) < 0.25 { return }   // arrived
        let next = CGPoint(x: current.x + dx * 0.35, y: current.y + dy * 0.35)
        outputCurrent = next
        cursor.move(to: next, dragging: isButtonDown)
    }
}

private extension CGPoint {
    func offset(by other: CGPoint) -> CGPoint {
        CGPoint(x: x + other.x, y: y + other.y)
    }
}
