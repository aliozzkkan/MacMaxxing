import XCTest
@testable import MacMaxxingCore

final class ProcessPowerEstimatorTests: LocalizedTestCase {
    func testParsesFullApplicationNameFromCommandPath() {
        let output = "101 /System/Library/CoreServices/Applications/StorageManagement.app/Contents/MacOS/StorageManagement 76.5"

        XCTAssertEqual(
            ProcessPowerEstimator.parseProcessSamples(output),
            [ProcessSample(name: "StorageManagement", cpuPercent: 76.5)]
        )
    }

    func testParsesAndAggregatesProcessCpuRows() {
        let output = """
          PID COMM              %CPU
          101 Microsoft Edge    30.0
          102 Microsoft Edge    10.0
          103 WindowServer      20.0
          104 OneDrive           0.5
        """

        let samples = ProcessPowerEstimator.parseProcessSamples(output)

        XCTAssertEqual(samples, [
            ProcessSample(name: "Microsoft Edge", cpuPercent: 40.0),
            ProcessSample(name: "WindowServer", cpuPercent: 20.0),
            ProcessSample(name: "OneDrive", cpuPercent: 0.5)
        ])
    }

    func testParsesProcessNamesFromFullExecutablePaths() {
        let output = """
          PID COMM              %CPU
          201 /Applications/Xcode.app/Contents/MacOS/Xcode 42.4
          202 /System/Library/CoreServices/WindowServer 15.2
        """

        let samples = ProcessPowerEstimator.parseProcessSamples(output)

        XCTAssertEqual(samples.map(\.name), ["Xcode", "WindowServer"])
    }

    func testEstimatesWattsByCpuShare() {
        let samples = [
            ProcessSample(name: "Microsoft Edge", cpuPercent: 40.0),
            ProcessSample(name: "WindowServer", cpuPercent: 20.0)
        ]

        let estimates = ProcessPowerEstimator.estimate(samples: samples, totalWatts: 6.0, limit: 2)

        XCTAssertEqual(estimates, [
            ProcessPowerEstimate(name: "Microsoft Edge", estimatedWatts: 4.0, cpuPercent: 40.0),
            ProcessPowerEstimate(name: "WindowServer", estimatedWatts: 2.0, cpuPercent: 20.0)
        ])
    }
}
