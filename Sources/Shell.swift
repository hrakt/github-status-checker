import Foundation

struct ShellResult { var code: Int32; var output: String; var error: String }

func run(_ executable: String, _ arguments: [String], environment: [String: String] = [:]) async throws -> ShellResult {
    try await withCheckedThrowingContinuation { continuation in
        DispatchQueue.global().async {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: executable)
            process.arguments = arguments
            process.environment = ProcessInfo.processInfo.environment.merging(["GIT_TERMINAL_PROMPT": "0"]) { $1 }
                .merging(environment) { $1 }
            process.standardInput = FileHandle.nullDevice
            let output = Pipe(), error = Pipe()
            process.standardOutput = output
            process.standardError = error
            do { try process.run() } catch { return continuation.resume(throwing: error) }

            var errorData = Data()
            let group = DispatchGroup()
            DispatchQueue.global().async(group: group) { errorData = error.fileHandleForReading.readDataToEndOfFile() }
            let outputData = output.fileHandleForReading.readDataToEndOfFile()
            group.wait()
            process.waitUntilExit()
            continuation.resume(returning: ShellResult(
                code: process.terminationStatus,
                output: String(decoding: outputData, as: UTF8.self),
                error: String(decoding: errorData, as: UTF8.self)))
        }
    }
}

// An app opened from Finder does not get the shell's PATH.
let ghPath: String? = ["/opt/homebrew/bin/gh", "/usr/local/bin/gh", NSHomeDirectory() + "/.local/bin/gh"]
    .first { FileManager.default.isExecutableFile(atPath: $0) }

let supportDirectory = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    .appendingPathComponent("PR Status")
