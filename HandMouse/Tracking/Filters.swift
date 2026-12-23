//
//  Filters.swift
//  HandMouse
//
//  Signal filters that make the pointer steady without making it slow.
//

import CoreGraphics

/// Median of the last three points. Removes single-frame misdetections.
struct MedianFilter {
    private var points: [CGPoint] = []

    mutating func filter(_ point: CGPoint) -> CGPoint {
        points.append(point)
        if points.count > 3 { points.removeFirst() }
        let xs = points.map(\.x).sorted()
        let ys = points.map(\.y).sorted()
        return CGPoint(x: xs[xs.count / 2], y: ys[ys.count / 2])
    }

    mutating func reset() {
        points.removeAll()
    }
}

/// One Euro filter: low lag for fast movement, strong smoothing for slow movement.
/// Casiez, Roussel and Vogel, CHI 2012.
struct OneEuroFilter {
    private var value: Double?
    private var lastTime: Double?
    private var derivative: Double = 0
    private let derivativeCutoff = 1.0

    mutating func filter(_ x: Double, at time: Double, minCutoff: Double, beta: Double) -> Double {
        guard let previous = value, let lastTime else {
            value = x
            self.lastTime = time
            return x
        }
        guard time > lastTime else { return previous }   // duplicate or out-of-order frame

        let dt = time - lastTime
        let rawDerivative = (x - previous) / dt
        derivative += Self.alpha(dt: dt, cutoff: derivativeCutoff) * (rawDerivative - derivative)
        let cutoff = minCutoff + beta * abs(derivative)
        let result = previous + Self.alpha(dt: dt, cutoff: cutoff) * (x - previous)
        value = result
        self.lastTime = time
        return result
    }

    mutating func reset() {
        value = nil
        lastTime = nil
        derivative = 0
    }

    private static func alpha(dt: Double, cutoff: Double) -> Double {
        let tau = 1 / (2 * Double.pi * cutoff)
        return 1 / (1 + tau / dt)
    }
}
