import Foundation

enum YTDLPJavaScriptRuntime {
    static func arguments(fileManager: FileManager = .default) -> [String] {
        guard let runtime = runtimeArgument(fileManager: fileManager) else { return [] }
        return ["--js-runtimes", runtime]
    }

    static func runtimeArgument(fileManager: FileManager = .default) -> String? {
        let candidates = [
            ("node", "/opt/homebrew/bin/node"),
            ("node", "/usr/local/bin/node"),
            ("node", "/usr/bin/node"),
            ("deno", "/opt/homebrew/bin/deno"),
            ("deno", "/usr/local/bin/deno"),
            ("deno", "/usr/bin/deno")
        ]

        for (name, path) in candidates where fileManager.isExecutableFile(atPath: path) {
            return "\(name):\(path)"
        }
        return nil
    }
}
