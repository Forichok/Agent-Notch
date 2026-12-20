import SwiftUI
import NotchCore

/// All user-facing text of the answer rows, in one place.
private enum AnswerText {
    static var answer: String { Loc.t("Answer", "Ответить") }
    static var own: String { Loc.t("Your own answer…", "Свой ответ…") }
    static var ownHint: String { Loc.t("Your answer", "Ваш ответ") }
    static var inAgent: String { Loc.t("In the agent window", "В окне агента") }
    static var accept: String { Loc.t("Approve", "Принять") }
    static var comment: String { Loc.t("Send back with a comment…", "Вернуть с комментарием…") }
    static var commentHint: String { Loc.t("What to change in the plan", "Что поправить в плане") }
    static var send: String { Loc.t("Send back", "Вернуть") }
}

/// A question of the agent with its options as buttons. One single-choice question answers on the click;
/// several questions or a multi-select collect the choices first and send them with "Ответить".
struct QuestionChoices: View {
    let ask: PendingAsk
    @Environment(\.theme) private var theme
    let store: Store
    @State private var picked: [String: [String]] = [:]
    @State private var own: [String: String] = [:]
    @State private var ownOpen: Set<String> = []

    private var questions: [Question] { ask.event.questions }
    private var instant: Bool { questions.count == 1 && !questions[0].multiSelect }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(questions) { q in block(q) }
            DecisionButtons {
                if !instant {
                    Button(AnswerText.answer) { send() }.buttonStyle(Pill(primary: true)).disabled(answers() == nil)
                }
                Button(AnswerText.inAgent) { store.decide(ask, .pass) }
                    .buttonStyle(.plain).foregroundStyle(dim).font(.system(size: 11))
            }
        }
        .padding(.top, 7)
    }

    @ViewBuilder private func block(_ q: Question) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(q.header.isEmpty ? q.question : "\(q.header) · \(q.question)")
                .fontWeight(.medium).foregroundStyle(Ink.text).fixedSize(horizontal: false, vertical: true)
            ForEach(q.options, id: \.label) { o in
                let on = picked[q.question]?.contains(o.label) == true
                Button { choose(q, o.label) } label: {
                    HStack(alignment: .firstTextBaseline, spacing: 5) {
                        Image(systemName: q.multiSelect ? (on ? "checkmark.square.fill" : "square") :
                                    (on ? "checkmark.circle.fill" : "circle"))
                            .foregroundStyle(on ? Ink.accent : dim)
                        VStack(alignment: .leading, spacing: 0) {
                            Text(o.label).foregroundStyle(Ink.strong)
                            if !o.description.isEmpty {
                                Text(o.description).font(.system(size: 10.5)).foregroundStyle(dim)
                                    .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 7).padding(.vertical, 6)
                    .background(RoundedRectangle(cornerRadius: 6, style: theme.cornerStyle).fill(on ? Ink.optionOn : Ink.option))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
            }
            if ownOpen.contains(q.question) {
                TextField(AnswerText.ownHint, text: Binding(get: { own[q.question] ?? "" }, set: { own[q.question] = $0 }))
                    .textFieldStyle(.roundedBorder).onSubmit { send() }
            } else {
                Button(AnswerText.own) { ownOpen.insert(q.question); picked[q.question] = [] }
                    .buttonStyle(.plain).foregroundStyle(dim)
            }
        }
    }

    private func choose(_ q: Question, _ label: String) {
        ownOpen.remove(q.question)
        var now = picked[q.question] ?? []
        if q.multiSelect {
            if let i = now.firstIndex(of: label) { now.remove(at: i) } else { now.append(label) }
        } else {
            now = [label]
        }
        picked[q.question] = now
        if instant { send() }
    }

    /// Question text → answer, or nil while a question has none. Chosen labels keep the order of the options.
    private func answers() -> [String: String]? {
        QuestionAnswers.build(questions: questions, picked: picked, own: own, ownOpen: ownOpen)
    }

    private func send() {
        if let a = answers() { store.answer(ask, a) }
    }
}

/// The plan the agent wants approved: its text, "Принять", or back with a comment.
struct PlanChoices: View {
    let ask: PendingAsk
    let store: Store
    @State private var commenting = false
    @State private var comment = ""

    private static let maxLines = 14
    private var plan: String { ask.event.plan ?? "" }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            let text = Text(plan).font(.system(size: 12)).lineSpacing(3).foregroundStyle(Ink.text)
                .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            // Longer than ~14 lines scrolls; a short plan is drawn plainly.
            if plan.split(separator: "\n", omittingEmptySubsequences: false).count > Self.maxLines || plan.count > 900 {
                ScrollView { text.frame(maxWidth: .infinity, alignment: .leading) }.frame(height: 14 * 15)
            } else {
                text
            }
            if commenting {
                TextField(AnswerText.commentHint, text: $comment).textFieldStyle(.roundedBorder).onSubmit { returnPlan() }
            }
            DecisionButtons {
                Button(AnswerText.accept) { store.approvePlan(ask) }.buttonStyle(Pill(primary: true))
                if commenting {
                    Button(AnswerText.send) { returnPlan() }.buttonStyle(Pill(primary: false))
                        .disabled(comment.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                } else {
                    Button(AnswerText.comment) { commenting = true }.buttonStyle(Pill(primary: false))
                }
                Button(AnswerText.inAgent) { store.decide(ask, .pass) }
                    .buttonStyle(.plain).foregroundStyle(Ink.secondary).font(.system(size: 11))
            }
        }
        .padding(.top, 7)
    }

    private func returnPlan() {
        let text = comment.trimmingCharacters(in: .whitespacesAndNewlines)
        if !text.isEmpty { store.returnPlan(ask, feedback: text) }
    }
}

/// A failed answer stays actionable without offering another approval on a dead hook.
struct DeliveryStatus: View {
    let ask: PendingAsk
    let agent: Agent
    let store: Store

    var body: some View {
        switch ask.delivery {
        case .notDelivered:
            VStack(alignment: .leading, spacing: 4) {
                Label(DeliveryText.notDelivered, systemImage: "exclamationmark.circle.fill")
                    .foregroundStyle(Ink.error).font(.system(size: 11, weight: .medium))
                DecisionButtons {
                    Button(DeliveryText.openTerminal) { store.open(agent) }.buttonStyle(Pill(primary: false))
                    Button(DeliveryText.dismiss) { store.dismiss(ask) }
                        .buttonStyle(.plain).foregroundStyle(dim).font(.system(size: 11))
                }
            }
        case .sent:
            Text(DeliveryText.sent).foregroundStyle(dim).font(.system(size: 11))
        case .waiting:
            SurfaceTimeline(every: 1) { date in
                if let seconds = ask.secondsRemaining(now: date.timeIntervalSince1970) {
                    Label(DeliveryText.countdown(seconds), systemImage: "timer").foregroundStyle(Ink.waiting).padding(.top, 4)
                        .font(.system(size: 11)).monospacedDigit()
                }
            }
        case .delivered:
            EmptyView()
        }
    }
}

/// Keep every decision readable in the 260 pt widget as well as in the main panel.
struct DecisionButtons: Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        arrange(subviews, width: proposal.width ?? .infinity).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let layout = arrange(subviews, width: bounds.width)
        for (index, view) in subviews.enumerated() {
            let frame = layout.frames[index]
            view.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY),
                       proposal: ProposedViewSize(frame.size))
        }
    }

    private func arrange(_ subviews: Subviews, width: CGFloat) -> (size: CGSize, frames: [CGRect]) {
        var frames: [CGRect] = []
        var x: CGFloat = 0, y: CGFloat = 0, height: CGFloat = 0, used: CGFloat = 0
        var start = 0
        func centerLine() {
            for i in start..<frames.count { frames[i].origin.y += (height - frames[i].height) / 2 }
            start = frames.count
        }
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > 0 && x + size.width > width {
                centerLine()
                x = 0
                y += height + 6
                height = 0
            }
            frames.append(CGRect(x: x, y: y, width: size.width, height: size.height))
            height = max(height, size.height)
            used = max(used, x + size.width)
            x += size.width + 7
        }
        centerLine()
        return (CGSize(width: used, height: y + height), frames)
    }
}
