import Foundation

/// Append-only JSONL diagnostics for the pure-Swift voice cascade. The UI log
/// stays bounded for rendering; this file keeps latency, endpointing,
/// guardrail and task-stop evidence across runs.
public actor OpenDiveDiagnosticsLog {
    public static let shared = OpenDiveDiagnosticsLog()

    private var fileHandle: FileHandle?
    private var currentDay = ""
    private let isoFormatter = ISO8601DateFormatter()
    private let dayFormatter = DateFormatter()

    public init() {
        isoFormatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        dayFormatter.locale = Locale(identifier: "en_US_POSIX")
        dayFormatter.dateFormat = "yyyy-MM-dd"
    }

    public func logDirectory() -> URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Logs/OpenDive", isDirectory: true)
    }

    public func currentLogPath() -> String {
        let day = dayFormatter.string(from: Date())
        return logDirectory().appendingPathComponent("runtime-\(day).jsonl").path
    }

    public func record(_ event: String, _ fields: [String: String] = [:]) {
        var payload: [String: String] = fields
        payload["ts"] = isoFormatter.string(from: Date())
        payload["event"] = event
        guard let data = try? JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys]),
              var line = String(data: data, encoding: .utf8)
        else { return }
        line += "\n"
        let day = dayFormatter.string(from: Date())
        do {
            let directory = logDirectory()
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            if currentDay != day || fileHandle == nil {
                try? fileHandle?.close()
                let url = directory.appendingPathComponent("runtime-\(day).jsonl")
                if !FileManager.default.fileExists(atPath: url.path) {
                    FileManager.default.createFile(atPath: url.path, contents: nil)
                }
                fileHandle = try FileHandle(forWritingTo: url)
                currentDay = day
            }
            if let fileHandle {
                try fileHandle.seekToEnd()
                try fileHandle.write(contentsOf: Data(line.utf8))
            }
        } catch {
            NSLog("OpenDiveDiagnosticsLog write failed: %@", error.localizedDescription)
        }
    }
}
