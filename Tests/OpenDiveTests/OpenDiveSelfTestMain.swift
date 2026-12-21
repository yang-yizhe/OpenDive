import Foundation

@main
struct OpenDiveSelfTestMain {
    static func main() async {
        let args = CommandLine.arguments
        var only: Set<String>?
        if let idx = args.firstIndex(of: "--only"), idx + 1 < args.count {
            only = Set(args[idx + 1].split(separator: ",").map { $0.lowercased() })
        }
        let shouldRun: (String) -> Bool = { name in
            guard let only else { return true }
            return only.contains(name.lowercased())
        }

        let reporter = await MainActor.run { TestReporter() }
        if shouldRun("actions") { await runAgentActionTests(reporter: reporter) }
        if shouldRun("phase1") { await runPhase1Tests(reporter: reporter) }
        if shouldRun("phase2") { await runPhase2Tests(reporter: reporter) }
        if shouldRun("phase3") { await runPhase3Tests(reporter: reporter) }
        if shouldRun("phase4") { await runPhase4Tests(reporter: reporter) }
        if shouldRun("phase5") { await runPhase5Tests(reporter: reporter) }
        if shouldRun("phase6") { await runPhase6Tests(reporter: reporter) }
        if shouldRun("phase7") { await runPhase7Tests(reporter: reporter) }
        if shouldRun("phase8") { await runPhase8Tests(reporter: reporter) }

        let summary = await MainActor.run {
            (reporter.passed, reporter.failed, reporter.skipped)
        }
        print("")
        print("OpenDiveSelfTest: \(summary.0) passed, \(summary.1) failed, \(summary.2) skipped")
        exit(summary.1 == 0 ? 0 : 1)
    }
}
