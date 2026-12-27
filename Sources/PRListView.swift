import SwiftUI

struct PRListView: View {
    @Environment(Store.self) private var store

    var body: some View {
        VStack(spacing: 0) {
            if let message = store.errorMessage {
                Label(message, systemImage: "wifi.exclamationmark")
                    .font(.callout)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10)
                    .background(.orange.opacity(0.15))
            }
            if store.visible.isEmpty {
                emptyState
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 18) {
                        ForEach(Category.allCases) { category in
                            let items = store.pullRequests(in: category)
                            if !items.isEmpty { section(category, items) }
                        }
                    }
                    .padding(14)
                }
            }
        }
    }

    @ViewBuilder private var emptyState: some View {
        Group {
            if store.lastUpdated == nil && store.errorMessage == nil {
                ProgressView("Checking GitHub")
            } else if store.lastUpdated != nil {
                ContentUnavailableView("No open pull requests", systemImage: "checkmark.circle")
            } else {
                ContentUnavailableView("Could not load pull requests", systemImage: "exclamationmark.triangle")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func section(_ category: Category, _ items: [PullRequest]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: category.symbol).foregroundStyle(category.color)
                Text(category.rawValue).font(.headline)
                Text("\(items.count)").foregroundStyle(.secondary)
            }
            ForEach(items) { PRRow(pr: $0, category: category) }
        }
    }
}

struct PRRow: View {
    @Environment(Store.self) private var store
    @Environment(\.openURL) private var openURL
    let pr: PullRequest
    let category: Category

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            Rectangle().fill(category.color).frame(width: 3)
            VStack(alignment: .leading, spacing: 8) {
                Button { openURL(pr.url) } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(pr.title).fontWeight(.medium).multilineTextAlignment(.leading)
                        Text(verbatim: "\(pr.repo) #\(pr.number)").font(.caption).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Open on GitHub")

                VStack(alignment: .leading, spacing: 5) {
                    ForEach(status(of: pr, in: store.pullRequests).reasons) { reasonRow($0) }
                }
                stackRow
                trialMergeRow
            }
            .padding(10)
        }
        .background(.quaternary.opacity(0.5))
        .clipShape(RoundedRectangle(cornerRadius: 6))
    }

    private func reasonRow(_ reason: Reason) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Button { if let url = reason.url { openURL(url) } } label: {
                Label(reason.text, systemImage: reason.kind.symbol)
                    .foregroundStyle(reason.kind.color)
                    .font(.callout)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(reason.url == nil)
            if let check = reason.check, let lines = store.details[check.id], !lines.isEmpty {
                Text(lines.prefix(4).joined(separator: "\n"))
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                    .lineLimit(6)
                    .textSelection(.enabled)
                    .padding(.leading, 22)
            }
        }
    }

    @ViewBuilder private var stackRow: some View {
        let chain = stack(containing: pr, in: store.pullRequests)
        if chain.count > 1 {
            HStack(spacing: 4) {
                Image(systemName: "square.stack.3d.up")
                ForEach(Array(chain.enumerated()), id: \.element.id) { index, item in
                    if index > 0 { Image(systemName: "arrow.right").imageScale(.small) }
                    Text(verbatim: "#\(item.number)").fontWeight(item.id == pr.id ? .bold : .regular)
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .help("Merge from left to right")
        }
    }

    @ViewBuilder private var trialMergeRow: some View {
        if pr.conflict == .conflicting { trialMerge(into: pr.base, prompt: "Show conflicting files") }
        if pr.isStacked { trialMerge(into: pr.defaultBranch, prompt: "Check for conflicts with \(pr.defaultBranch)") }
    }

    @ViewBuilder private func trialMerge(into base: String, prompt: String) -> some View {
        switch store.trialMerge(pr, into: base) {
        case nil:
            Button(prompt) { store.runTrialMerge(pr, into: base) }.controlSize(.small)
        case .checking:
            HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                Text("Trying the merge with \(base)").font(.caption)
            }
        case .clean:
            Label("Merges cleanly with \(base)", systemImage: "checkmark").font(.caption).foregroundStyle(.green)
        case .conflicts(let files):
            VStack(alignment: .leading, spacing: 2) {
                Text("Conflicts with \(base) in \(files.count) \(files.count == 1 ? "file" : "files")").font(.caption).foregroundStyle(.red)
                Text(files.joined(separator: "\n")).font(.caption.monospaced()).textSelection(.enabled)
            }
        case .failed(let message):
            HStack {
                Text(message).font(.caption).foregroundStyle(.red)
                Button("Try again") { store.runTrialMerge(pr, into: base) }.controlSize(.small)
            }
        }
    }
}

extension Category {
    var symbol: String {
        switch self {
        case .needsYou: "exclamationmark.circle.fill"
        case .ready: "checkmark.circle.fill"
        case .running: "clock.fill"
        case .waiting: "hourglass"
        }
    }
    var color: Color {
        switch self {
        case .needsYou: .red
        case .ready: .green
        case .running: .blue
        case .waiting: .gray
        }
    }
}

extension Reason.Kind {
    var symbol: String {
        switch self {
        case .problem: "xmark.circle.fill"
        case .good: "checkmark.circle"
        case .info: "circle"
        }
    }
    var color: Color {
        switch self {
        case .problem: .red
        case .good: .green
        case .info: .secondary
        }
    }
}
