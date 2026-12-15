import Foundation

@main
struct OpenDiveSelfTestMain {
    static func main() async {
        let reporter = await MainActor.run { TestReporter() }
        await runAgentActionTests(reporter: reporter)
        await runPhase1Tests(reporter: reporter)
        await runPhase2Tests(reporter: reporter)
        await runPhase3Tests(reporter: reporter)
        await runPhase4Tests(reporter: reporter)
        await runPhase5Tests(reporter: reporter)
        await runPhase6Tests(reporter: reporter)
        await runPhase7Tests(reporter: reporter)
        await runPhase8Tests(reporter: reporter)

        let summary = await MainActor.run {
            (reporter.passed, reporter.failed, reporter.skipped)
        }
        print("")
        print("OpenDiveSelfTest: \(summary.0) passed, \(summary.1) failed, \(summary.2) skipped")
        exit(summary.1 == 0 ? 0 : 1)
    }
}
