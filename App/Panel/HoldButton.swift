import IslandCore
import SwiftUI

/// "Allow" for a dangerous request: it fills up while it is held, and only counts when it is full.
struct HoldButton: View {
    let isHeld: Bool
    let time: Duration
    let key: Shortcut?
    let hold: (Bool) -> Void
    /// Instead of a hold, for those who can only press: VoiceOver, Switch Control, Voice Control.
    let confirm: () -> Void

    /// Ends by itself when the press ends, however that happens.
    @GestureState private var isPressed = false
    @State private var size = CGSize.zero

    var body: some View {
        KeyLabel(text: "Hold to allow", key: key)
            .foregroundStyle(Color(red: 1, green: 0xD2 / 255, blue: 0xC9 / 255))
            .panelButton(isPressed: isHeld, corner: .trailing) {
                ZStack(alignment: .leading) {
                    Color(red: 0x3B / 255, green: 0x13 / 255, blue: 0x0D / 255)
                    Color(red: 0xD9 / 255, green: 0x3A / 255, blue: 0x24 / 255)
                        .scaleEffect(x: isHeld ? 1 : 0, anchor: .leading)
                        // Stays with Reduce Motion: it says how long is left.
                        .animation(isHeld ? .linear(duration: time / .seconds(1)) : .easeOut(duration: 0.16), value: isHeld)
                }
            }
            .onGeometryChange(for: CGSize.self) { $0.size } action: { size = $0 }
            .gesture(DragGesture(minimumDistance: 0).updating($isPressed) { [size] drag, isPressed, _ in
                isPressed = CGRect(origin: .zero, size: size).contains(drag.location)
            })
            .onChange(of: isPressed) { hold($1) }
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Allow")
            .accessibilityHint("Press twice, with a second in between")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { confirm() }
    }
}
