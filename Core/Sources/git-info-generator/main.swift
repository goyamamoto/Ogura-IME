import Foundation

var tag = git(["for-each-ref", "refs/tags", "--points-at", "HEAD", "--sort=-creatordate", "--format=%(refname:short)"])?
    .split(separator: "\n", omittingEmptySubsequences: false).first.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
var commit = git(["rev-parse", "HEAD"])
if tag?.isEmpty == true {
    tag = nil
}
if commit?.isEmpty == true {
    commit = nil
}

let outputPath = CommandLine.arguments[1]
let contents = """
// This file is auto-generated.

let gitTagFromPlugin: String? = \(tag as String?)
let gitCommitFromPlugin: String? = \(commit as String?)
"""

try contents.write(toFile: outputPath, atomically: true, encoding: .utf8)

/// What git prints for `arguments`, trimmed. Nil when git cannot be run. git is the first in PATH, run directly (no shell:
/// Windows has none at /bin/bash)
func git(_ arguments: [String]) -> String? {
    guard let executable = programInPath("git") else {
        return nil
    }
    let process = Process()
    let pipe = Pipe()
    process.standardOutput = pipe
    process.executableURL = executable
    process.arguments = arguments
    do {
        try process.run()
    } catch {
        return nil
    }
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    return String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
}

/// The program `name` in the first folder of PATH that has it. Without PATH, the folders a shell takes then
func programInPath(_ name: String) -> URL? {
    let environment = ProcessInfo.processInfo.environment
    #if os(Windows)
    // Windows' names of variables are in any case ("Path")
    let path = environment.first { $0.key.uppercased() == "PATH" }?.value ?? ""
    let folders = path.split(separator: ";")
    let file = name + ".exe"
    #else
    let folders = (environment["PATH"] ?? "/usr/local/bin:/usr/bin:/bin").split(separator: ":")
    let file = name
    #endif
    for folder in folders where !folder.isEmpty {
        let url = URL(fileURLWithPath: String(folder), isDirectory: true).appendingPathComponent(file, isDirectory: false)
        if FileManager.default.isExecutableFile(atPath: url.path) {
            return url
        }
    }
    return nil
}
