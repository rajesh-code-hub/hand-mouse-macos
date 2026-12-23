//
//  PinchDetector.swift
//  HandMouse
//
//  Turns a noisy distance between two fingertips into clean press and release events.
//

import CoreGraphics

struct PinchDetector {
    enum Event {
        case pressed, released
    }

    private(set) var isDown = false
    private var closeFrames = 0
    private var openFrames = 0
    private var unknownFrames = 0

    /// Fingers must open this much wider than the press threshold to release.
    /// The gap stops the click from flickering when the distance sits near the threshold.
    private let releaseMargin: CGFloat = 0.10

    /// - Parameters:
    ///   - ratio: thumb to index distance divided by hand size, or nil when it can't be measured.
    ///   - threshold: a smaller ratio than this counts as touching.
    ///   - isDragging: rides through short tracking gaps instead of dropping what is being dragged.
    mutating func update(ratio: CGFloat?, threshold: CGFloat, isDragging: Bool) -> Event? {
        if let ratio {
            unknownFrames = 0
            if ratio < threshold {
                closeFrames += 1
                openFrames = 0
            } else if ratio > threshold + releaseMargin {
                openFrames += 1
                closeFrames = 0
            } else {
                closeFrames = 0
                openFrames = 0
            }
        } else {
            unknownFrames += 1
            closeFrames = 0
        }

        if !isDown, closeFrames >= 3 {
            isDown = true
            return .pressed
        }
        if isDown, openFrames >= (isDragging ? 3 : 2) || unknownFrames >= (isDragging ? 15 : 5) {
            isDown = false
            return .released
        }
        return nil
    }

    mutating func reset() {
        self = PinchDetector()
    }
}
