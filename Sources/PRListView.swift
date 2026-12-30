import SwiftUI

struct PRListView: View {
    @Environment(Store.self) private var store

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(store.groups) { group in
                    Text(store.hasSeveralOwners ? group.id : group.id.split(separator: "/").last.map(String.init) ?? group.id)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .help(group.id)
                        .padding(.horizontal, 8)
                        .padding(.top, 14)
                        .padding(.bottom, 4)
                    ForEach(group.stacks, id: \.first?.id) { StackView(stack: $0) }
                }
            }
            .padding(.horizontal, 10)
            .padding(.bottom, 12)
        }
        .focusable()
        .focusEffectDisabled()
        .onMoveCommand { direction in
            if direction == .up { store.moveSelection(by: -1) }
            if direction == .down { store.moveSelection(by: 1) }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { footer }
    }

    private var footer: some View {
        VStack(spacing: 0) {
            if let message = store.errorMessage { ErrorBanner(message: message) }
            Divider()
            HStack {
                if let date = store.lastUpdated {
                    Text("Updated \(date.formatted(date: .omitted, time: .shortened))")
                }
                Spacer()
                Button("Refresh", systemImage: "arrow.clockwise") { store.restartLoop() }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .disabled(store.isRefreshing)
                    .help("Refresh")
            }
            .font(.callout)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 18)
            .padding(.vertical, 9)
        }
        .background(.bar)
    }
}

struct StackView: View {
    @Environment(Store.self) private var store
    let stack: [PullRequest]

    private var showsLine: Bool { stack.count > 1 || stack.last?.isStacked == true }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(stack.enumerated()), id: \.element.id) { index, pr in
                PRRow(pr: pr, isSelected: store.selected?.id == pr.id,
                      line: showsLine ? (index == 0 ? .below : .through) : .none) { store.selectedID = pr.id }
            }
            if showsLine, let base = stack.last?.base {
                HStack(spacing: 9) {
                    RoundedRectangle(cornerRadius: 3).strokeBorder(.secondary, lineWidth: 2).frame(width: 13, height: 13)
                    Text(base).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(alignment: .topLeading) { StackLine().frame(height: 7).padding(.leading, 15.5) }
            }
        }
        .padding(.bottom, showsLine ? 6 : 0)
    }
}

private struct StackLine: View {
    var body: some View { Rectangle().fill(.tertiary).frame(width: 2) }
}

struct PRRow: View {
    enum Line { case none, below, through }

    @Environment(Store.self) private var store
    let pr: PullRequest
    let isSelected: Bool
    var line = Line.none
    let action: () -> Void

    var body: some View {
        let category = status(of: pr, in: store.pullRequests).category
        Button(action: action) {
            HStack(alignment: .top, spacing: 9) {
                Image(systemName: category.symbol)
                    .foregroundStyle(category.color)
                    .frame(width: 13)
                    .padding(.top, 1)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(pr.shortTitle).fontWeight(.semibold).lineLimit(2).multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 4)
                        Text(verbatim: "#\(pr.number)").foregroundStyle(.secondary).monospacedDigit()
                    }
                    Text(store.nextStep(for: pr))
                        .foregroundStyle(category == .waiting ? AnyShapeStyle(.secondary) : AnyShapeStyle(category.color))
                        .multilineTextAlignment(.leading)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(alignment: .topLeading) { lineSegments }
            .background(isSelected ? AnyShapeStyle(.quaternary) : AnyShapeStyle(.clear), in: RoundedRectangle(cornerRadius: 7))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(pr.shortTitle), number \(pr.number), \(store.nextStep(for: pr))")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    @ViewBuilder private var lineSegments: some View {
        if line != .none {
            VStack(spacing: 18) {
                StackLine().frame(height: 7).opacity(line == .through ? 1 : 0)
                StackLine()
            }
            .padding(.leading, 15.5)
        }
    }
}

struct ErrorBanner: View {
    let message: String

    var body: some View {
        Label(message, systemImage: "wifi.exclamationmark")
            .font(.callout)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(10)
            .background(.orange.opacity(0.18))
    }
}

extension Category {
    var symbol: String {
        switch self {
        case .needsYou: "exclamationmark.circle.fill"
        case .ready: "checkmark.circle.fill"
        case .running: "clock.fill"
        case .waiting: "circle.fill"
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
