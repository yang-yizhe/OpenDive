import Foundation

struct TestFailure: Error, CustomStringConvertible {
    let message: String
    let file: String
    let line: UInt

    var description: String {
        "\(file):\(line): \(message)"
    }
}

@MainActor
final class TestReporter {
    private(set) var passed = 0
    private(set) var failed = 0
    private(set) var skipped = 0

    func test(_ name: String, _ body: () async throws -> Void) async {
        do {
            try await body()
            passed += 1
            print("✅ \(name)")
        } catch {
            failed += 1
            print("❌ \(name)")
            print("   \(error)")
        }
    }

    func recordPass(_ name: String) {
        passed += 1
        print("✅ \(name)")
    }

    func skip(_ name: String, reason: String) {
        skipped += 1
        print("⏭️  \(name) — \(reason)")
    }

    static func expect(
        _ condition: @autoclosure () throws -> Bool,
        _ message: @autoclosure () -> String = "expectation failed",
        file: String = #filePath,
        line: UInt = #line
    ) throws {
        if try !condition() {
            throw TestFailure(message: message(), file: file, line: line)
        }
    }

    static func require<T>(
        _ value: T?,
        _ message: @autoclosure () -> String = "required value was nil",
        file: String = #filePath,
        line: UInt = #line
    ) throws -> T {
        guard let value else {
            throw TestFailure(message: message(), file: file, line: line)
        }
        return value
    }

    static func expectEqual<T: Equatable>(
        _ actual: T,
        _ expected: T,
        _ message: @autoclosure () -> String = "",
        file: String = #filePath,
        line: UInt = #line
    ) throws {
        if actual != expected {
            let detail = message().isEmpty ? "" : " — \(message())"
            throw TestFailure(
                message: "expected \(expected), got \(actual)\(detail)",
                file: file,
                line: line
            )
        }
    }

    static func expectNear(
        _ actual: Double,
        _ expected: Double,
        tolerance: Double = 0.001,
        file: String = #filePath,
        line: UInt = #line
    ) throws {
        if abs(actual - expected) > tolerance {
            throw TestFailure(
                message: "expected \(expected) ± \(tolerance), got \(actual)",
                file: file,
                line: line
            )
        }
    }

    static func expectThrows<E: Error & Equatable>(
        _ expected: E,
        file: String = #filePath,
        line: UInt = #line,
        _ body: () throws -> Void
    ) throws {
        do {
            try body()
            throw TestFailure(message: "expected error \(expected), but nothing was thrown", file: file, line: line)
        } catch let error as E {
            if error != expected {
                throw TestFailure(message: "expected error \(expected), got \(error)", file: file, line: line)
            }
        }
    }
}
