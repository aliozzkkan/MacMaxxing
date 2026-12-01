import Darwin
import XCTest
@testable import MacMaxxingCore

final class ProcessCommandRunnerTests: LocalizedTestCase {
    func testLargeStderrCannotBlockSuccessfulStdout() {
        let output = ProcessCommandRunner.run(executablePath: "/usr/bin/perl",
            arguments: ["-e", "print STDERR 'x' x 200000; print STDOUT 'complete'"], timeoutSeconds: 2)
        XCTAssertEqual(output, "complete")
    }

    func testInheritedOutputPipeDoesNotExtendCompletedCommandDeadline() {
        let start = Date()
        let output = ProcessCommandRunner.run(executablePath: "/bin/sh",
            arguments: ["-c", "sleep 2 & printf complete"], timeoutSeconds: 1)
        XCTAssertEqual(output, "complete")
        XCTAssertLessThan(Date().timeIntervalSince(start), 1.5)
    }

    func testStandardInputIsDeliveredAndStderrCanBeMerged() {
        let output = ProcessCommandRunner.run(executablePath: "/bin/sh",
            arguments: ["-c", "read line; echo \"in:$line\"; echo err >&2"], timeoutSeconds: 2,
            standardInput: Data("hello\n".utf8), mergeStandardError: true)
        XCTAssertEqual(output, "in:hello\nerr\n")
    }

    func testReturnsStandardOutputForSuccessfulCommand() {
        let output = ProcessCommandRunner.run(
            executablePath: "/bin/echo",
            arguments: ["MacMaxxing"],
            timeoutSeconds: 1
        )

        XCTAssertEqual(output?.trimmingCharacters(in: .whitespacesAndNewlines), "MacMaxxing")
    }

    func testReturnsNilWhenCommandTimesOut() {
        let start = Date()
        let output = ProcessCommandRunner.run(
            executablePath: "/bin/sleep",
            arguments: ["2"],
            timeoutSeconds: 0.1
        )

        XCTAssertNil(output)
        XCTAssertLessThan(Date().timeIntervalSince(start), 1)
    }

    func testDrainsLargeOutputWhileCommandIsRunning() {
        let output = ProcessCommandRunner.run(
            executablePath: "/usr/bin/perl",
            arguments: ["-e", "print \"MacMaxxing\\n\" x 20000"],
            timeoutSeconds: 1
        )

        XCTAssertEqual(output?.split(separator: "\n").count, 20000)
    }

    func testExactByteBudgetAcceptsWholeOutputAndRejectsOneByteOverWithoutTruncation() {
        for limit in [1_024, 1_023] {
            let output = ProcessCommandRunner.run(executablePath: "/usr/bin/perl",
                arguments: ["-e", "print 'x' x 1024"], timeoutSeconds: 2, maximumOutputBytes: limit)
            if limit == 1_024 { XCTAssertEqual(output, String(repeating: "x", count: 1_024)) }
            else { XCTAssertNil(output) }
        }
    }

    func testDefaultBudgetRejectsTwelveMiBInsteadOfReturningOversizedDocument() {
        let output = ProcessCommandRunner.run(executablePath: "/usr/bin/perl",
            arguments: ["-e", "print 'x' x (12 * 1024 * 1024)"], timeoutSeconds: 3)
        XCTAssertNil(output)
    }

    func testContinuouslyWritingCommandStopsAtBudgetBeforeLongTimeout() {
        let started = Date()
        let output = ProcessCommandRunner.run(executablePath: "/usr/bin/perl",
            arguments: ["-e", "$| = 1; while (1) { print 'x' x 65536 }"],
            timeoutSeconds: 8, maximumOutputBytes: 128 * 1_024)
        XCTAssertNil(output)
        XCTAssertLessThan(Date().timeIntervalSince(started), 1.5)
    }

    func testSlowContinuousWriterStillRespectsDeadlineBelowByteBudget() {
        let started = Date()
        let output = ProcessCommandRunner.run(executablePath: "/usr/bin/perl",
            arguments: ["-e", "$| = 1; while (1) { print 'x'; select undef, undef, undef, 0.01 }"],
            timeoutSeconds: 0.1)
        XCTAssertNil(output)
        XCTAssertLessThan(Date().timeIntervalSince(started), 1.5)
    }

    func testCancellationStopsContinuousReaderWithoutWaitingForTimeout() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("command-cancel-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let marker = root.appendingPathComponent("started")
        let task = Task.detached {
            ProcessCommandRunner.run(executablePath: "/usr/bin/perl", arguments: ["-e",
                "open my $f, '>', $ARGV[0] or die; print $f $$; close $f; $| = 1; while (1) { print 'x'; select undef, undef, undef, 0.001 }",
                marker.path], timeoutSeconds: 8)
        }
        let deadline = Date().addingTimeInterval(2)
        while !FileManager.default.fileExists(atPath: marker.path), Date() < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        let didStart = FileManager.default.fileExists(atPath: marker.path)
        let started = Date()
        task.cancel()
        let output = await task.value
        XCTAssertTrue(didStart)
        XCTAssertNil(output)
        XCTAssertLessThan(Date().timeIntervalSince(started), 1.5)
        if let pidText = try? String(contentsOf: marker, encoding: .utf8), let pid = Int32(pidText) {
            XCTAssertEqual(kill(pid, 0), -1, "Owned command must exit before returning cancellation")
        }
    }

    func testEmptyBudgetAllowsEmptyOutputOnlyAndRejectsInvalidLimits() {
        XCTAssertEqual(ProcessCommandRunner.run(executablePath: "/usr/bin/true", arguments: [],
                                                timeoutSeconds: 1, maximumOutputBytes: 0), "")
        for limit in [-1, 0, ProcessCommandRunner.maximumOutputBytes + 1] {
            XCTAssertNil(ProcessCommandRunner.run(executablePath: "/bin/echo", arguments: ["x"],
                                                  timeoutSeconds: 1, maximumOutputBytes: limit))
        }
    }

    func testBudgetCountsUTF8BytesAndDoesNotReturnPartialUnicode() {
        let value = "😀日本語"
        let bytes = value.utf8.count
        XCTAssertEqual(ProcessCommandRunner.run(executablePath: "/bin/echo", arguments: ["-n", value],
                                                timeoutSeconds: 1, maximumOutputBytes: bytes), value)
        XCTAssertNil(ProcessCommandRunner.run(executablePath: "/bin/echo", arguments: ["-n", value],
                                              timeoutSeconds: 1, maximumOutputBytes: bytes - 1))
    }
}
