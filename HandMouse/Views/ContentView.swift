//
//  ContentView.swift
//  HandMouse
//

import SwiftUI

struct ContentView: View {
    @EnvironmentObject var tracker: HandTracker

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ZStack {
                CameraPreview(session: tracker.session)
                    .scaleEffect(x: -1, y: 1) // mirror, like a selfie view

                GeometryReader { geo in
                    let w = geo.size.width, h = geo.size.height
                    let box = tracker.trackingBox

                    // Region of the frame that maps to the whole screen
                    Rectangle()
                        .stroke(.white.opacity(0.7), style: StrokeStyle(lineWidth: 1, dash: [6]))
                        .frame(width: w * box.width, height: h * box.height)
                        .position(x: box.midX * w, y: box.midY * h)

                    if let p = tracker.pointer {
                        Circle()
                            .fill(tracker.isPinching ? Color.green : (tracker.isLocked ? Color.orange : Color.red))
                            .frame(width: 18, height: 18)
                            .position(x: p.x * w, y: p.y * h)
                    }
                }
            }
            .frame(width: 640, height: 640 / max(tracker.videoAspect, 0.5))
            .background(.black)
            .clipShape(RoundedRectangle(cornerRadius: 10))

            Toggle("Control the mouse pointer", isOn: $tracker.isEnabled)
                .toggleStyle(.switch)

            PercentSlider(title: "Box size", value: $tracker.boxSize, range: 0.2...1.0)
            PercentSlider(title: "Pointer speed", value: $tracker.pointerSpeed, range: 0.5...3.0, step: 0.1,
                          extra: String(format: "%.1f×", tracker.pointerSpeed))
            PercentSlider(title: "Box position (up/down)", value: $tracker.boxPosition, range: 0.2...0.8)
            Text("Make the dashed box smaller to need less hand movement.")
                .font(.caption)
                .foregroundStyle(.secondary)
            PercentSlider(title: "Steadiness", value: $tracker.steadiness, range: 0...1)
            PercentSlider(title: "Pinch sensitivity", value: $tracker.pinchThreshold, range: 0.05...0.40)
            HStack {
                Text("Pinch meter")
                ProgressView(value: min(tracker.pinchLevel ?? 1, 1))
                    .tint(tracker.isPinching ? .green : .orange)
                Text(tracker.pinchLevel.map { String(format: "%.2f", $0) } ?? "—")
                    .monospacedDigit()
                Text("clicks below \(String(format: "%.2f", tracker.pinchThreshold))")
                    .foregroundStyle(.secondary)
            }
            .font(.caption)

            Text(tracker.status)
                .font(.callout)
                .foregroundStyle(.secondary)
        }
        .padding()
        .frame(width: 672)
        .onAppear { tracker.start() }
    }
}
