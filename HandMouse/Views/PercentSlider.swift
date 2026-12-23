//
//  PercentSlider.swift
//  HandMouse
//

import SwiftUI

/// A labeled slider that shows how far along it is as a percentage (0% = left end, 100% = right end).
struct PercentSlider: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    var step: Double? = nil
    var extra: String? = nil

    private var percent: Int {
        let span = range.upperBound - range.lowerBound
        guard span > 0 else { return 0 }
        return Int(((value - range.lowerBound) / span * 100).rounded())
    }

    var body: some View {
        LabeledContent(title) {
            HStack {
                if let step {
                    Slider(value: $value, in: range, step: step)
                } else {
                    Slider(value: $value, in: range)
                }
                if let extra {
                    Text(extra)
                        .monospacedDigit()
                        .frame(width: 40, alignment: .trailing)
                }
                Text("\(percent)%")
                    .monospacedDigit()
                    .frame(width: 44, alignment: .trailing)
            }
        }
    }
}
