import AppKit
import IslandCore
import SwiftUI

/// Something in a few words, and two buttons: an agent waits for you in its own window, or has choices to show.
struct NoticeView: View {
    struct Way {
        let title: LocalizedStringKey
        var icon: NSImage?
        let action: () -> Void
    }

    let agent: AgentKind
    let project: String
    let headline: String
    let note: String?
    /// `nil`: all of the headline.
    let maxLines: Int?
    let left: Way
    let right: Way
    let model: PanelModel

    @State private var hasArrived = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PanelNames(agent: agent, project: project, geometry: model.geometry)
                .arriving(hasArrived, after: 0.06)
            VStack(alignment: .leading, spacing: 4) {
                QuestionText(text: headline, geometry: model.geometry, maxLines: maxLines)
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
            buttons
                .padding(.top, 18)
                .padding([.horizontal, .bottom], 8)
                .arriving(hasArrived, after: 0.19, for: 0.24)
        }
        .onAppear { hasArrived = true }
    }

    private var buttons: some View {
        HStack(spacing: 6) {
            Button(action: left.action) { KeyLabel(text: left.title, key: shown(.deny)) }
                .buttonStyle(PanelButtonStyle(fill: .fill, text: .white, corner: .leading))
            Button(action: right.action) {
                HStack(spacing: 9) {
                    if let icon = right.icon { Image(nsImage: icon).resizable().frame(width: 24, height: 24).accessibilityHidden(true) }
                    KeyLabel(text: right.title, key: shown(.allow)).lineLimit(1)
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

    private func shown(_ key: Shortcut) -> Shortcut? { model.showsKeys && model.keys.contains(key) ? key : nil }
}

extension NoticeView {
    /// Somebody waits, and the answer is given in the agent's window.
    init(item: PanelModel.Item, notice: Notice, model: PanelModel) {
        let way: LocalizedStringKey = switch (item.app?.name, notice.kind) {
        // Inside tmux and the like nobody knows where the window is.
        case (nil, _): "Got it"
        case (let name?, .question), (let name?, .choice), (let name?, .permission): "Answer in \(name)"
        case (let name?, .plan): "Read it in \(name)"
        case (let name?, .access): "Open \(name)"
        }
        self.init(
            agent: notice.agent, project: notice.project, headline: notice.headline, note: notice.note, maxLines: nil,
            left: .init(title: "Later") { model.putAway(item.id) },
            right: .init(title: way, icon: item.app?.icon) { model.goThere(item.id) }, model: model
        )
    }

    /// Access to an app: refused here, or decided there.
    init(item: PanelModel.Item, access request: PermissionRequest, model: PanelModel) {
        self.init(
            agent: request.agent, project: request.project, headline: request.headline, note: request.note.isEmpty ? nil : request.note, maxLines: nil,
            left: .init(title: "Deny") { _ = model.answer(item.id, .deny(message: nil)) },
            right: .init(title: item.app.map { "Continue in \($0.name)" } ?? "Answer there", icon: item.app?.icon) { model.goThere(item.id) }, model: model
        )
    }

    /// A question whose choices you have not asked for yet.
    init(item: PanelModel.Item, folded choice: Choice, of request: PermissionRequest, model: PanelModel) {
        let count = choice.questions.count
        self.init(
            agent: request.agent, project: request.project, headline: choice.questions[0].inShort,
            note: count > 1 ? String(localized: "\(count) questions") : String(localized: "\(choice.questions[0].options.count) choices"), maxLines: 3,
            left: .init(title: "Later") { model.putAway(item.id) }, right: .init(title: "Choose") { model.unfold(item.id) }, model: model
        )
    }
}
