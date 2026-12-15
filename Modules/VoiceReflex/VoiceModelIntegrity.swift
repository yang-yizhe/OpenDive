import CryptoKit
import Foundation

/// Computes a stable SHA256 digest over all files under the model cache
/// directories. FluidAudio validates individual HF LFS files against their
/// upstream SHA256 OIDs during download; this digest adds a local baseline so
/// later corruption or partial deletion is detected at startup.
public enum VoiceModelIntegrity {
    public static func digest(of directories: [URL]) throws -> String {
        let fileManager = FileManager.default
        var treeHasher = SHA256()
        let sortedDirectories = directories.sorted { $0.standardizedFileURL.path < $1.standardizedFileURL.path }

        for directory in sortedDirectories {
            guard fileManager.fileExists(atPath: directory.path) else { continue }
            treeHasher.update(data: Data("[\(directory.lastPathComponent)]\n".utf8))
            let keys: [URLResourceKey] = [.isRegularFileKey]
            guard let enumerator = fileManager.enumerator(
                at: directory,
                includingPropertiesForKeys: keys,
                options: []
            ) else {
                continue
            }
            var files: [URL] = []
            for case let fileURL as URL in enumerator {
                let values = try? fileURL.resourceValues(forKeys: Set(keys))
                if values?.isRegularFile == true {
                    files.append(fileURL)
                }
            }
            files.sort { $0.path < $1.path }
            let rootPath = directory.standardizedFileURL.path
            for file in files {
                let relative = file.standardizedFileURL.path.replacingOccurrences(of: rootPath, with: "")
                let fileDigest = try sha256(of: file)
                treeHasher.update(data: Data("\(relative)=\(fileDigest)\n".utf8))
            }
        }
        return treeHasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    private static func sha256(of url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        while true {
            try Task.checkCancellation()
            let data = try handle.read(upToCount: 1_048_576) ?? Data()
            if data.isEmpty { break }
            hasher.update(data: data)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}
