import Foundation

extension String {
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
    var lowercasedFirst: String { prefix(1).lowercased() + dropFirst() }
}

extension PullRequest {
    var shortTitle: String {
        title
            .replacing(#/^\w+(\([^)]*\))?!?:\s*/#, with: "")
            .replacing(#/\s*\(?#[A-Z]+-\d+\)?/#, with: "")
            .trimmingCharacters(in: .whitespaces)
            .capitalizedFirst
    }
    var ticket: String? { title.firstMatch(of: #/#([A-Z]+-\d+)/#).map { String($0.1) } }
    var repoName: String { repo.split(separator: "/").last.map(String.init) ?? repo }
}

extension Check {
    var shortName: String {
        let last = name.components(separatedBy: " / ").last ?? name
        let trimmed = String(last.drop { !$0.isLetter && !$0.isNumber })
        return trimmed.isEmpty ? name : trimmed
    }

    func fix(_ lines: [String]) -> String {
        let packages = lines.compactMap { $0.firstMatch(of: #/^(\S+) \S+: \d+ vulnerabilit/#).map { String($0.1) } }
        if packages.count == 1 { return "Update \(packages[0])" }
        if packages.count > 1 { return "Update \(packages.count) packages" }

        let tests = lines.filter { $0.hasSuffix("[FAIL]") }.count
        if tests > 0 { return tests == 1 ? "Fix a test" : "Fix \(tests) tests" }

        for text in [name] + lines {
            if let match = text.firstMatch(of: #/(?:Linted: |Errors found in )(\w+)/#) {
                let linter = match.1.split(separator: "_").last.map { $0.capitalized } ?? String(match.1)
                return "Fix \(linter) errors"
            }
        }
        return "Fix \(shortName)"
    }
}

func describeNextStep(for pr: PullRequest, in all: [PullRequest], details: [String: [String]]) -> String {
    let current = status(of: pr, in: all)
    var steps: [String] = []
    for reason in current.reasons where reason.kind == .problem {
        let step = switch reason.id {
        case "conflict": "Resolve a conflict"
        case "changes": "Make the requested changes"
        case "claude": "Address the Claude review"
        case "behind": "Update the branch"
        default: reason.check.map { $0.fix(details[$0.id] ?? []) } ?? "Fix a failed check"
        }
        if !steps.contains(step) { steps.append(step) }
    }
    switch steps.count {
    case 0: break
    case 1: return steps[0]
    case 2: return "\(steps[0]), then \(steps[1].lowercasedFirst)"
    default: return "\(steps[0]) and \(steps.count - 1) more"
    }
    if current.category == .ready { return "Ready to merge" }
    let order = ["running", "draft", "parent", "review", "checking", "blocked"]
    return order.lazy.compactMap { id in current.reasons.first { $0.id == id }?.text }.first ?? "Waiting"
}
