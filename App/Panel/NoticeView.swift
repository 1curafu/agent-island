import AppKit
import IslandCore
import SwiftUI

/// An agent waits for you in its own window: what it wants, and the way there.
struct NoticeView: View {
    let item: PanelModel.Item
    let notice: Notice
    let model: PanelModel

    @State private var hasArrived = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PanelNames(agent: notice.agent, project: notice.project, geometry: model.geometry)
                .arriving(hasArrived, after: 0.06)
            VStack(alignment: .leading, spacing: 4) {
                QuestionText(text: notice.headline, geometry: model.geometry)
                    .arriving(hasArrived, after: 0.06)
                if notice.note != nil || model.othersWaiting > 0 {
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text(notice.note ?? "")
                            .foregroundStyle(Color.dim)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                        OthersWaiting(model: model)
                    }
                    .font(.system(size: 13.5))
                    .arriving(hasArrived, after: 0.09)
                }
            }
            .frame(minHeight: 42, alignment: .top)
            .padding(.top, 14)
            .padding(.leading, PanelGeometry.textLeading)
            .padding(.trailing, PanelGeometry.padding)
            buttons
                .padding(.top, 18)
                .padding([.horizontal, .bottom], 8)
                .arriving(hasArrived, after: 0.19, for: 0.24)
        }
        .onAppear { hasArrived = true }
    }

    private var buttons: some View {
        HStack(spacing: 6) {
            Button { model.putAway(item.id) } label: { KeyLabel(text: "Later", key: shown(.deny)) }
                .buttonStyle(PanelButtonStyle(fill: .fill, text: .white, corner: .leading))
            Button { model.goThere(item.id) } label: {
                HStack(spacing: 9) {
                    if let icon = item.app?.icon { Image(nsImage: icon).resizable().frame(width: 24, height: 24).accessibilityHidden(true) }
                    KeyLabel(text: way, key: shown(.allow)).lineLimit(1)
                }
                .padding(.horizontal, 12)
            }
            .buttonStyle(PanelButtonStyle(fill: .white, text: .black, corner: .trailing))
            // One and a half times as wide as the other.
            .frame(width: (model.geometry.width - 2 * 8 - 6) * 0.6)
        }
        .opacity(model.isArmed ? 1 : 0.4)
        .animation(.easeOut(duration: 0.15), value: model.isArmed)
        .allowsHitTesting(model.isArmed)
    }

    private var way: LocalizedStringKey {
        // Inside tmux and the like nobody knows where the window is.
        guard let name = item.app?.name else { return "Got it" }
        return switch notice.kind {
        case .question, .choice, .permission: "Answer in \(name)"
        case .plan: "Read it in \(name)"
        case .access: "Open \(name)"
        }
    }

    private func shown(_ key: Shortcut) -> Shortcut? { model.showsKeys && model.keys.contains(key) ? key : nil }
}
