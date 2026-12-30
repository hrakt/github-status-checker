import SwiftUI

struct PRDetailView: View {
    @Environment(Store.self) private var store
    let pr: PullRequest

    var body: some View {
        let reasons = status(of: pr, in: store.pullRequests).reasons
        let notes = reasons.filter { $0.kind != .problem }
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(store.nextStep(for: pr)).font(.title2.bold()).accessibilityAddTraits(.isHeader)
                        Text(pr.shortTitle).foregroundStyle(.secondary)
                        Text(verbatim: "\(pr.repoName) #\(pr.number)" + (pr.ticket.map { ", \($0)" } ?? ""))
                            .foregroundStyle(.secondary)
                    }
                    .textSelection(.enabled)
                    Spacer(minLength: 16)
                    Link("Open pull request", destination: pr.url).buttonStyle(.borderedProminent)
                }
                .padding(.bottom, 22)

                ForEach(reasons.filter { $0.kind == .problem }) { problem($0) }

                if !notes.isEmpty || pr.isStacked {
                    Divider()
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(notes) { note in
                            Label {
                                Text(note.text)
                            } icon: {
                                if note.id == "claude" {
                                    claudeDot
                                } else {
                                    Image(systemName: note.kind == .good ? "checkmark" : "minus")
                                }
                            }
                            .foregroundStyle(.secondary)
                        }
                        if pr.isStacked {
                            TrialMergeView(pr: pr, base: pr.defaultBranch, showsTitle: true)
                        }
                    }
                    .padding(.vertical, 14)
                }
            }
            .frame(maxWidth: 720, alignment: .leading)
            .padding(28)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var claudeDot: some View {
        Image(systemName: "circle.fill").foregroundStyle(pr.claude?.color?.tint ?? .secondary)
    }

    private func problem(_ reason: Reason) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Divider()
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .firstTextBaseline) {
                    Label {
                        Text(reason.text)
                    } icon: {
                        if reason.id == "claude" {
                            claudeDot
                        } else {
                            Image(systemName: "xmark.circle.fill").foregroundStyle(.white, .red)
                        }
                    }
                    .font(.headline)
                    Spacer()
                    if let url = reason.url, url != pr.url {
                        Link(reason.check == nil ? "Open review" : "Open check", destination: url).buttonStyle(.bordered)
                    }
                }
                if reason.id == "conflict" {
                    TrialMergeView(pr: pr, base: pr.base, showsTitle: false)
                } else if let check = reason.check, let lines = store.details[check.id], !lines.isEmpty {
                    CodeBox {
                        ForEach(Array(lines.prefix(8).enumerated()), id: \.offset) { Text($0.element) }
                    }
                }
            }
            .padding(.vertical, 14)
        }
    }
}

extension ClaudeReview.Color {
    var tint: SwiftUI.Color {
        switch self {
        case .green: .green
        case .yellow: .yellow
        case .orange: .orange
        case .red: .red
        }
    }
}

struct CodeBox<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 4) { content }
            .font(.callout.monospaced())
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(10)
            .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 5))
    }
}

struct TrialMergeView: View {
    @Environment(Store.self) private var store
    let pr: PullRequest
    let base: String
    let showsTitle: Bool

    var body: some View {
        switch store.trialMerge(pr, into: base) {
        case nil:
            Button("Check for conflicts with \(base)") { store.runTrialMerge(pr, into: base) }
        case .checking:
            HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                Text("Looking for conflicting files").foregroundStyle(.secondary)
            }
        case .clean:
            Label("Merges cleanly with \(base)", systemImage: "checkmark").foregroundStyle(.secondary)
        case .conflicts(let files):
            if showsTitle { Text("Conflicts with \(base)").font(.headline) }
            Text("\(files.count) \(files.count == 1 ? "file" : "files")").foregroundStyle(.secondary)
            CodeBox { ForEach(files, id: \.self) { FileLine(path: $0) } }
        case .failed(let message):
            HStack {
                Text(message).foregroundStyle(.secondary)
                Button("Try again") { store.runTrialMerge(pr, into: base) }
            }
        }
    }
}

struct FileLine: View {
    let path: String

    var body: some View {
        let parts = path.split(separator: "/")
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(parts.last ?? "").layoutPriority(1)
            Text(parts.dropLast().joined(separator: "/")).font(.caption).foregroundStyle(.secondary).truncationMode(.head)
        }
        .lineLimit(1)
        .help(path)
    }
}
