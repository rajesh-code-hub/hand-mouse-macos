//
//  CursorController.swift
//  HandMouse
//

import AppKit
import ApplicationServices

/// Moves the system cursor and posts clicks. Requires Accessibility permission.
@MainActor
final class CursorController {
    private var lastClickTime: TimeInterval = 0
    private var lastClickPoint: CGPoint = .zero
    private var clickCount = 1

    var hasAccessibility: Bool { AXIsProcessTrusted() }

    /// Where the system pointer is right now (global coordinates, origin top-left).
    var currentLocation: CGPoint { CGEvent(source: nil)?.location ?? .zero }

    func requestAccessibility() {
        let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
    }

    /// Width ÷ height of the main display.
    var screenAspect: CGFloat {
        let b = CGDisplayBounds(CGMainDisplayID())
        return b.height > 0 ? b.width / b.height : 16.0 / 10.0
    }

    /// Main display bounds in global coordinates (origin top-left).
    func screenPoint(normalized p: CGPoint) -> CGPoint {
        let b = CGDisplayBounds(CGMainDisplayID())
        return CGPoint(x: b.minX + p.x * (b.width - 1),
                       y: b.minY + p.y * (b.height - 1))
    }

    func move(to p: CGPoint, dragging: Bool) {
        post(dragging ? .leftMouseDragged : .mouseMoved, at: p, clicks: clickCount)
    }

    func press(at p: CGPoint) {
        let now = ProcessInfo.processInfo.systemUptime
        let near = hypot(p.x - lastClickPoint.x, p.y - lastClickPoint.y) < 12
        clickCount = (now - lastClickTime < NSEvent.doubleClickInterval && near) ? clickCount + 1 : 1
        lastClickTime = now
        lastClickPoint = p
        post(.leftMouseDown, at: p, clicks: clickCount)
    }

    func release(at p: CGPoint) {
        post(.leftMouseUp, at: p, clicks: clickCount)
    }

    private func post(_ type: CGEventType, at p: CGPoint, clicks: Int) {
        guard let event = CGEvent(mouseEventSource: nil, mouseType: type,
                                  mouseCursorPosition: p, mouseButton: .left) else { return }
        event.setIntegerValueField(.mouseEventClickState, value: Int64(clicks))
        event.post(tap: .cghidEventTap)
    }
}
