import AppKit
import Foundation

enum AppResourceLocator {
    static func image(named name: String, extension fileExtension: String = "png") -> NSImage? {
        for url in resourceFileCandidates(named: name, extension: fileExtension) {
            guard FileManager.default.fileExists(atPath: url.path),
                  let image = NSImage(contentsOf: url) else {
                continue
            }
            return image
        }
        return nil
    }

    static func bundledExecutable(named name: String) -> URL? {
        let candidates = [
            Bundle.main.resourceURL?.appendingPathComponent("Binaries/\(name)"),
            Bundle.main.bundleURL.appendingPathComponent("Contents/Resources/Binaries/\(name)")
        ]

        return candidates
            .compactMap { $0?.standardizedFileURL }
            .first { FileManager.default.isExecutableFile(atPath: $0.path) }
    }

    private static func resourceFileCandidates(named name: String, extension fileExtension: String) -> [URL] {
        let bundleName = "TubeCatch_TubeCatch.bundle"
        let fileName = "\(name).\(fileExtension)"
        let mainResourceURL = Bundle.main.resourceURL
        let bundleURL = Bundle.main.bundleURL

        let candidates: [URL?] = [
            mainResourceURL?.appendingPathComponent(bundleName).appendingPathComponent(fileName),
            bundleURL.appendingPathComponent(bundleName).appendingPathComponent(fileName),
            mainResourceURL?.appendingPathComponent(fileName),
            bundleURL.appendingPathComponent("Contents/Resources").appendingPathComponent(fileName),
            URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
                .appendingPathComponent("Sources/TubeCatch/Resources")
                .appendingPathComponent(fileName)
        ]

        var seen = Set<String>()
        return candidates
            .compactMap { $0?.standardizedFileURL }
            .filter { seen.insert($0.path).inserted }
    }
}
