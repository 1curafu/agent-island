import AppKit
import IslandCore
import SwiftUI

/// An agent waits for you in its own window, or will when you allow it to ask: what it wants, and the way there.
struct NoticeView: View {
    let item: PanelModel.Item
    let agent: AgentKind
    let project: String
    let headline: String
    let note: String?
    /// What else has to be read first.
    let content: String?
    let model: PanelModel

    @State private var hasArrived = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PanelNames(agent: agent, project: project, geometry: model.geometry)
                .arriving(hasArrived, after: 0.06)
            VStack(alignment: .leading, spacing: 4) {
                QuestionText(text: headline, geometry: model.geometry)
                    .arriving(hasArrived, after: 0.06)
                if note != nil || model.othersWaiting > 0 {
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text(note ?? "")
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
            if let content {
                let width = model.geometry.width - 2 * PanelGeometry.padding, maxHeight = model.geometry.scrollHeight
                CodeText(text: content, size: CodeText.size(of: content, width: width, maxHeight: maxHeight, upTo: .small), maxHeight: maxHeight)
                    .padding(.horizontal, PanelGeometry.padding)
                    .padding(.top, 14)
                    .arriving(hasArrived, after: 0.09)
            }
            buttons
                .padding(.top, 18)
                .padding([.horizontal, .bottom], 8)
                .arriving(hasArrived, after: 0.19, for: 0.24)
        }
        .onAppear { hasArrived = true }
    }

    private var buttons: some View {
        HStack(spacing: 6) {
            Button {
                if item.request == nil { model.putAway(item.id) } else { _ = model.answer(item.id, .deny(message: nil)) }
            } label: {
                KeyLabel(text: item.request == nil ? "Later" : "Deny", key: shown(.deny))
            }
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
        switch (item.content, item.app?.name) {
        case (.request, nil): "Allow"
        case (.request, let name?): "Continue in \(name)"
        case (.notice, nil): "Got it"
        case (.notice(let notice), let name?):
            switch notice.kind {
            case .question, .choice, .permission: "Answer in \(name)"
            case .plan: "Read it in \(name)"
            case .access: "Open \(name)"
            }
        }
    }

    private func shown(_ key: Shortcut) -> Shortcut? { model.showsKeys && model.keys.contains(key) ? key : nil }
}
