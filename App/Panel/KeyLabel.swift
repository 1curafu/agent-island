import IslandCore
import SwiftUI

/// The words on a button, and beside them its key while ⌃⌥ is held.
struct KeyLabel: View {
    let text: LocalizedStringKey
    /// `nil` hides it.
    let key: Shortcut?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 0) {
            Text(text)
                .contentTransition(.opacity)
                .animation(.easeOut(duration: 0.16), value: text)
            if let key {
                Text(key.title)
                    .font(.system(size: 13, weight: .medium))
                    .opacity(0.55)
                    .padding(.leading, 8)
                    .fixedSize()
                    .transition(.opacity.animation(.easeOut(duration: 0.16)))
                    .accessibilityHidden(true)
            }
        }
        .animation(reduceMotion ? nil : .timingCurve(0.2, 0.8, 0.2, 1, duration: 0.22), value: key)
    }
}
