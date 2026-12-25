#if canImport(SwiftUI)
import SwiftUI
import Foundation
import NexusHermesKit

public struct HermesApprovalCard: View {
    @ObservedObject var model: HermesWorkspaceModel
    let item: PendingInteraction

    @State private var reason = ""
    @State private var submitting = false
    @State private var localError: String?

    public init(model: HermesWorkspaceModel, item: PendingInteraction) {
        self.model = model
        self.item = item
    }

    private var approval: ApprovalRequest { item.approval ?? ApprovalRequest() }

    private var choices: [String] {
        let values = approval.choices ?? item.choices ?? []
        return values.isEmpty ? ["deny"] : values
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: HermesSpace.sm) {
            HStack(alignment: .top, spacing: HermesSpace.sm) {
                Image(systemName: "checkmark.shield.fill")
                    .foregroundStyle(HermesPalette.warning)
                VStack(alignment: .leading, spacing: 2) {
                    Text(titleText)
                        .font(HermesFont.headline)
                        .foregroundStyle(HermesPalette.textPrimary)
                    Text(L10n.string("approval.waiting"))
                        .font(HermesFont.caption)
                        .foregroundStyle(HermesPalette.textSecondary)
                }
                Spacer(minLength: 0)
                countdown
            }

            if let command = approval.command, !command.isEmpty {
                detailBlock(L10n.string("approval.command"), value: command, mono: true)
            }
            if let description = approval.description, !description.isEmpty {
                detailBlock(L10n.string("approval.description"), value: description)
            }
            if let why = approval.why, !why.isEmpty {
                detailBlock(L10n.string("approval.description"), value: why)
            }
            if let path = approval.path, !path.isEmpty {
                detailBlock(L10n.string("approval.path"), value: path, mono: true)
            }
            if let access = approval.access, !access.isEmpty {
                detailBlock(L10n.string("approval.access"), value: accessText(access))
            }
            if let host = approval.host, !host.isEmpty {
                detailBlock(L10n.string("approval.network"), value: host, mono: true)
            }
            if let risk = approval.risk, !risk.isNull {
                detailBlock(L10n.string("approval.risk"), value: risk.displayText)
            }
            if let jobs = approval.jobs, !jobs.isEmpty {
                VStack(alignment: .leading, spacing: HermesSpace.xs) {
                    Text(L10n.string("approval.jobs"))
                        .font(HermesFont.caption.weight(.semibold))
                        .foregroundStyle(HermesPalette.textSecondary)
                    ForEach(Array(jobs.enumerated()), id: \.offset) { _, job in
                        VStack(alignment: .leading, spacing: 1) {
                            if let summary = job.summary, !summary.isEmpty {
                                Text(summary)
                                    .font(HermesFont.footnote)
                                    .foregroundStyle(HermesPalette.textPrimary)
                            }
                            if let detail = job.detail, !detail.isNull {
                                Text(detail.displayText)
                                    .font(HermesFont.monoSmall)
                                    .foregroundStyle(HermesPalette.textSecondary)
                                    .lineLimit(3)
                            }
                        }
                    }
                }
            }

            VStack(alignment: .leading, spacing: HermesSpace.xs) {
                    Text(L10n.string("approval.reason.placeholder"))
                        .font(HermesFont.caption)
                        .foregroundStyle(HermesPalette.textSecondary)
                    TextField("", text: $reason)
                        .textFieldStyle(.roundedBorder)
                        .overlay(alignment: .leading) {
                            if reason.isEmpty {
                                Text(L10n.string("approval.reason.placeholder"))
                                    .font(HermesFont.footnote)
                                    .foregroundStyle(HermesPalette.textTertiary)
                                    .padding(.leading, 8)
                                    .allowsHitTesting(false)
                            }
                        }
                        .accessibilityLabel(Text(L10n.string("approval.reason.placeholder")))
            }

            if let error = localError {
                HermesErrorBanner(error)
            }

            HStack(spacing: HermesSpace.sm) {
                ForEach(choices, id: \.self) { choice in
                    Button {
                        submit(choice)
                    } label: {
                        Text(choiceLabel(choice))
                            .font(HermesFont.footnote.weight(.semibold))
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(choiceTone(choice).color)
                    .disabled(submitting || isExpired || item.state == .answering)
                }
            }

            if submitting {
                HermesLoadingRow(L10n.string("approval.submitting"))
            }
        }
        .padding(HermesSpace.md)
        .background(RoundedRectangle(cornerRadius: HermesRadius.lg, style: .continuous)
            .fill(HermesPalette.stateTintWarning))
        .overlay(RoundedRectangle(cornerRadius: HermesRadius.lg, style: .continuous)
            .stroke(HermesPalette.warning, lineWidth: 1))
        .padding(.horizontal, HermesSpace.xs)
    }

    private var titleText: String {
        if let name = approval.toolName, !name.isEmpty {
            return L10n.format("approval.title.named", name)
        }
        return L10n.string("approval.title")
    }

    @ViewBuilder
    private var countdown: some View {
        if let expiresAt = item.expiresAt {
            TimelineView(.periodic(from: .now, by: 1)) { context in
                let remaining = Int(expiresAt.timeIntervalSince(context.date))
                if remaining <= 0 {
                    HermesStatusPill(L10n.string("approval.expired"), tone: .danger)
                } else {
                    HermesStatusPill(L10n.format("approval.expiresIn", Int64(remaining)), tone: .warning)
                }
            }
        } else {
            HermesStatusPill(L10n.string("approval.waiting"), tone: .warning)
        }
    }

    private var isExpired: Bool {
        guard let expiresAt = item.expiresAt else { return false }
        return expiresAt <= Date()
    }

    private func submit(_ choice: String) {
        guard !submitting else { return }
        submitting = true
        localError = nil
        Task { @MainActor in
            let error = await model.answerApproval(id: item.id, choice: choice, reason: reason.isEmpty ? nil : reason)
            submitting = false
            localError = error
        }
    }

    private func choiceLabel(_ choice: String) -> String {
        switch choice.lowercased() {
        case "once", "allow_once": return L10n.string("approval.allowOnce")
        case "session", "allow_session": return L10n.string("approval.allowSession")
        case "always", "allow_always": return L10n.string("approval.alwaysAllow")
        case "deny", "reject": return L10n.string("approval.deny")
        default: return choice
        }
    }

    private func choiceTone(_ choice: String) -> HermesTone {
        switch choice.lowercased() {
        case "deny", "reject": return .danger
        case "always", "allow_always": return .warning
        default: return .accent
        }
    }

    private func accessText(_ access: String) -> String {
        switch access.lowercased() {
        case "read", "ro": return L10n.string("approval.access.read")
        case "write", "rw", "read_write", "readwrite": return L10n.string("approval.access.readWrite")
        default: return access
        }
    }

    private func detailBlock(_ label: String, value: String, mono: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(HermesFont.caption.weight(.semibold))
                .foregroundStyle(HermesPalette.textSecondary)
            Text(value)
                .font(mono ? HermesFont.monoSmall : HermesFont.footnote)
                .foregroundStyle(HermesPalette.textPrimary)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

public struct HermesClarifyCard: View {
    @ObservedObject var model: HermesWorkspaceModel
    let item: PendingInteraction

    @State private var textAnswers: [String: String] = [:]
    @State private var selections: [String: Set<String>] = [:]
    @State private var submitting = false
    @State private var localError: String?

    public init(model: HermesWorkspaceModel, item: PendingInteraction) {
        self.model = model
        self.item = item
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: HermesSpace.sm) {
            HStack {
                Image(systemName: "questionmark.bubble.fill")
                    .foregroundStyle(HermesPalette.info)
                Text(L10n.string("clarify.title"))
                    .font(HermesFont.headline)
                    .foregroundStyle(HermesPalette.textPrimary)
                Spacer()
                Text(L10n.format("clarify.answerCount", Int64(questions.count)))
                    .font(HermesFont.caption)
                    .foregroundStyle(HermesPalette.textSecondary)
            }

            if questions.isEmpty {
                Text(L10n.string("clarify.noQuestions"))
                    .font(HermesFont.footnote)
                    .foregroundStyle(HermesPalette.textSecondary)
            } else {
                ForEach(Array(questions.enumerated()), id: \.offset) { index, question in
                    questionBlock(question, index: index)
                }
            }

            if let error = localError {
                HermesErrorBanner(error)
            }

            HStack(spacing: HermesSpace.sm) {
                Button {
                    submit(skip: false)
                } label: {
                    Text(L10n.string("clarify.submit"))
                        .font(HermesFont.footnote.weight(.semibold))
                }
                .buttonStyle(.borderedProminent)
                .disabled(submitting || questions.isEmpty || item.state == .answering)
                Button {
                    submit(skip: true)
                } label: {
                    Text(L10n.string("clarify.skip"))
                        .font(HermesFont.footnote)
                }
                .buttonStyle(.bordered)
                .disabled(submitting || item.state == .answering)
                Spacer()
                Button {
                    guard !submitting else { return }
                    submitting = true
                    localError = nil
                    Task { @MainActor in
                        let error = await model.cancelInteraction(id: item.id)
                        submitting = false
                        localError = error
                    }
                } label: {
                    Text(L10n.string("clarify.cancel"))
                        .font(HermesFont.footnote)
                }
                .buttonStyle(.borderless)
                .disabled(submitting)
            }

            if submitting {
                HermesLoadingRow(L10n.string("clarify.submitting"))
            }
        }
        .padding(HermesSpace.md)
        .background(RoundedRectangle(cornerRadius: HermesRadius.lg, style: .continuous)
            .fill(HermesPalette.stateTintInfo))
        .overlay(RoundedRectangle(cornerRadius: HermesRadius.lg, style: .continuous)
            .stroke(HermesPalette.info, lineWidth: 1))
        .padding(.horizontal, HermesSpace.xs)
    }

    @ViewBuilder
    private func questionBlock(_ question: HermesQuestion, index: Int) -> some View {
        VStack(alignment: .leading, spacing: HermesSpace.xs) {
            Text(question.question.isEmpty ? L10n.string("clarify.question") : question.question)
                .font(HermesFont.footnote.weight(.medium))
                .foregroundStyle(HermesPalette.textPrimary)
            if question.multiSelect {
                Text(L10n.string("clarify.multiSelect"))
                    .font(HermesFont.caption2)
                    .foregroundStyle(HermesPalette.textTertiary)
            }
            ForEach(Array(question.choices.enumerated()), id: \.offset) { _, choice in
                Button {
                    toggle(question, choice: choice)
                } label: {
                    HStack(spacing: HermesSpace.xs) {
                        Image(systemName: isSelected(question, choice: choice) ? "checkmark.circle.fill" : "circle")
                        Text(choice)
                            .font(HermesFont.footnote)
                        Spacer()
                    }
                    .foregroundStyle(isSelected(question, choice: choice) ? HermesPalette.accent : HermesPalette.textPrimary)
                    .padding(.horizontal, HermesSpace.sm)
                    .padding(.vertical, 6)
                    .background(RoundedRectangle(cornerRadius: HermesRadius.sm, style: .continuous)
                        .fill(isSelected(question, choice: choice) ? HermesPalette.stateTintAccent : HermesPalette.surface))
                    .overlay(RoundedRectangle(cornerRadius: HermesRadius.sm, style: .continuous)
                        .stroke(isSelected(question, choice: choice) ? HermesPalette.accent : HermesPalette.separator, lineWidth: 1))
                }
                .buttonStyle(.plain)
            }
            TextField(
                "",
                text: Binding(
                    get: { textAnswers[question.id] ?? "" },
                    set: { textAnswers[question.id] = $0 }
                )
            )
            .textFieldStyle(.roundedBorder)
            .overlay(alignment: .leading) {
                if (textAnswers[question.id] ?? "").isEmpty {
                    Text(L10n.string(question.choices.isEmpty ? "clarify.freeText.placeholder" : "clarify.other.placeholder"))
                        .font(HermesFont.footnote)
                        .foregroundStyle(HermesPalette.textTertiary)
                        .padding(.leading, 8)
                        .allowsHitTesting(false)
                }
            }
            .accessibilityLabel(Text(L10n.string("clarify.answer")))
        }
        .padding(HermesSpace.sm)
        .background(RoundedRectangle(cornerRadius: HermesRadius.sm, style: .continuous)
            .fill(HermesPalette.surface))
    }

    private var questions: [HermesQuestion] {
        let clarify = item.clarify
        if let raw = clarify?.questions, !raw.isEmpty {
            return raw.enumerated().map { index, question in
                HermesQuestion(
                    id: question.qid ?? "q\(index)",
                    question: question.question ?? "",
                    choices: (question.choices ?? []).compactMap(\.stringValue),
                    multiSelect: question.multiSelect ?? false
                )
            }
        }
        if let clarify, clarify.question != nil || (clarify.choices?.isEmpty == false) {
            return [HermesQuestion(
                id: "q0",
                question: clarify.question ?? "",
                choices: (clarify.choices ?? []).compactMap(\.stringValue),
                multiSelect: clarify.multiSelect ?? false
            )]
        }
        return []
    }

    private func toggle(_ question: HermesQuestion, choice: String) {
        var current = selections[question.id] ?? []
        if question.multiSelect {
            if current.contains(choice) { current.remove(choice) } else { current.insert(choice) }
        } else {
            current = [choice]
        }
        selections[question.id] = current
    }

    private func isSelected(_ question: HermesQuestion, choice: String) -> Bool {
        selections[question.id]?.contains(choice) ?? false
    }

    private func submit(skip: Bool) {
        guard !submitting else { return }
        localError = nil
        if skip {
            submitting = true
            Task { @MainActor in
                let error = await model.answerClarify(id: item.id, answers: nil, outcome: "skipped")
                submitting = false
                localError = error
            }
            return
        }
        var answers: [String: JSONValue] = [:]
        for question in questions {
            let chosen = selections[question.id] ?? []
            let text = (textAnswers[question.id] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if question.multiSelect, !chosen.isEmpty {
                answers[question.id] = .array(chosen.sorted().map { .string($0) })
            } else if !text.isEmpty {
                answers[question.id] = .string(text)
            } else if let first = chosen.first {
                answers[question.id] = .string(first)
            }
        }
        guard !answers.isEmpty else {
            localError = L10n.string("clarify.required")
            return
        }
        submitting = true
        Task { @MainActor in
            let error = await model.answerClarify(id: item.id, answers: answers, outcome: nil)
            submitting = false
            localError = error
        }
    }
}

private struct HermesQuestion {
    let id: String
    let question: String
    let choices: [String]
    let multiSelect: Bool
}

public struct HermesEditResendSheet: View {
    @ObservedObject var model: HermesWorkspaceModel
    let sessionID: String
    let message: ChatMessage
    @Environment(\.dismiss) private var dismiss
    @State private var text: String
    @State private var saving = false

    public init(model: HermesWorkspaceModel, sessionID: String, message: ChatMessage) {
        self.model = model
        self.sessionID = sessionID
        self.message = message
        _text = State(initialValue: message.text)
    }

    public var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: HermesSpace.md) {
                Text(L10n.string("chat.editResend.message"))
                    .font(HermesFont.footnote)
                    .foregroundStyle(HermesPalette.textSecondary)
                TextEditor(text: $text)
                    .font(HermesFont.body)
                    .frame(minHeight: 120)
                    .padding(HermesSpace.xs)
                    .background(RoundedRectangle(cornerRadius: HermesRadius.md, style: .continuous)
                        .fill(HermesPalette.surface))
                    .overlay(RoundedRectangle(cornerRadius: HermesRadius.md, style: .continuous)
                        .stroke(HermesPalette.separator, lineWidth: 1))
                if let error = model.errorMessage {
                    HermesErrorBanner(error)
                }
                Spacer()
            }
            .padding(HermesSpace.lg)
            .navigationTitle(Text(L10n.string("chat.editResend.title")))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button {
                        dismiss()
                    } label: {
                        Text(L10n.string("common.cancel"))
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button {
                        saving = true
                        Task { @MainActor in
                            let ok = await model.editResend(
                                sessionID: sessionID,
                                messageID: message.serverMessageID ?? message.id,
                                text: text
                            )
                            saving = false
                            if ok { dismiss() }
                        }
                    } label: {
                        if saving {
                            ProgressView().controlSize(.small)
                        } else {
                            Text(L10n.string("chat.editResend.confirm"))
                        }
                    }
                    .disabled(saving || text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }
}

#endif
