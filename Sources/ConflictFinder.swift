import Foundation

enum TrialMerge: Equatable {
    case checking
    case clean
    case conflicts([String])
    case failed(String)
}

// Merges in a private bare copy of the repo, so no working checkout is touched.
actor ConflictFinder {
    func merge(repo: String, number: Int, into base: String, token: String) async -> TrialMerge {
        guard let ghPath else { return .failed("The GitHub CLI (gh) is not installed.") }
        let folder = supportDirectory.appendingPathComponent("repos/\(repo).git").path
        let git = ["-c", "credential.helper=", "-c", "credential.helper=!'\(ghPath)' auth git-credential", "--git-dir", folder]
        let environment = ["GH_TOKEN": token]
        do {
            if !FileManager.default.fileExists(atPath: folder + "/HEAD") {
                _ = try await run("/usr/bin/git", ["init", "--quiet", "--bare", folder])
            }
            _ = try await run("/usr/bin/git", git + ["config", "remote.origin.url", "https://github.com/\(repo).git"])
            let fetch = try await run("/usr/bin/git", git + [
                "fetch", "--quiet", "--no-tags", "--filter=blob:none", "origin",
                "+refs/heads/\(base):refs/trial/base/\(base)", "+refs/pull/\(number)/head:refs/trial/pr/\(number)",
            ], environment: environment)
            guard fetch.code == 0 else { return .failed(lastLine(fetch.error)) }
            let merge = try await run("/usr/bin/git", git + [
                "merge-tree", "--write-tree", "--name-only", "--no-messages",
                "refs/trial/base/\(base)", "refs/trial/pr/\(number)",
            ], environment: environment)
            switch merge.code {
            case 0: return .clean
            case 1: return .conflicts(merge.output.split(separator: "\n").dropFirst().map(String.init))
            default: return .failed(lastLine(merge.error))
            }
        } catch {
            return .failed(error.localizedDescription)
        }
    }

    private func lastLine(_ text: String) -> String {
        text.split(separator: "\n").last.map(String.init) ?? "Git could not run the trial merge."
    }
}
