import SwiftUI

/// A byte count that rolls up when its value is animated ("1.2 GB" ticking up).
/// Animate it with `withAnimation { bytes = newValue }`.
struct RollingBytesText: View, Animatable {
    var bytes: Double

    var animatableData: Double {
        get { bytes }
        set { bytes = newValue }
    }

    var body: some View {
        Text(ByteFormatter.string(Int64(max(0, bytes))))
            .monospacedDigit()
    }
}

/// An integer that rolls up when its value is animated.
struct RollingCountText: View, Animatable {
    var value: Double

    var animatableData: Double {
        get { value }
        set { value = newValue }
    }

    var body: some View {
        Text("\(Int(value.rounded()))")
            .monospacedDigit()
    }
}

/// Shows `bytes`, rolling up from zero on appear and to each new value after that.
struct AnimatedBytesLabel: View {
    let bytes: Int64
    var duration: Double = 1.2

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown: Double = 0

    var body: some View {
        RollingBytesText(bytes: shown)
            .onAppear { roll(to: bytes) }
            .onChange(of: bytes) { _, newValue in roll(to: newValue) }
            .accessibilityLabel(ByteFormatter.string(bytes))
    }

    private func roll(to value: Int64) {
        if reduceMotion {
            shown = Double(value)
        } else {
            withAnimation(.easeOut(duration: duration)) {
                shown = Double(value)
            }
        }
    }
}

/// Shows `value`, rolling up from zero on appear.
struct AnimatedCountLabel: View {
    let value: Int
    var duration: Double = 0.9

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown: Double = 0

    var body: some View {
        RollingCountText(value: shown)
            .onAppear { roll(to: value) }
            .onChange(of: value) { _, newValue in roll(to: newValue) }
            .accessibilityLabel("\(value)")
    }

    private func roll(to target: Int) {
        if reduceMotion {
            shown = Double(target)
        } else {
            withAnimation(.easeOut(duration: duration)) {
                shown = Double(target)
            }
        }
    }
}
