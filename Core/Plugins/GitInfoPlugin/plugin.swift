import Foundation
import PackagePlugin

@main
struct GitInfoPlugin: BuildToolPlugin {
    func createBuildCommands(context: PluginContext, target: Target) throws -> [Command] {
        let tool = try context.tool(named: "git-info-generator")
        let outputFile = context.pluginWorkDirectoryURL.appending(path: "GitInfo.swift")
        print(outputFile)
        #if os(Windows)
        // The tool finds the Swift runtime's DLLs and git by PATH, which a build command does not have otherwise
        let environment = ProcessInfo.processInfo.environment
        #else
        let environment: [String: String] = [:]
        #endif

        return [
            .buildCommand(
                displayName: "Generate Git Info",
                executable: tool.url,
                // Not percent-encoded: the file's own path, also on Windows
                arguments: [outputFile.path(percentEncoded: false)],
                environment: environment,
                outputFiles: [outputFile]
            )
        ]
    }
}
