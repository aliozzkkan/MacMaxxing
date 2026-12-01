import XCTest
@testable import MacMaxxingCore

final class LocalServersSnapshotBuilderTests: LocalizedTestCase {
    func testBuildsRowsFromListeningTCPProcessesAndDeduplicatesDualStackSockets() {
        let output = """
        p120
        cnode
        f12
        n127.0.0.1:3000
        f13
        n[::1]:3000
        p240
        cpostgres
        f8
        n*:5432
        """

        let snapshot = LocalServersSnapshotBuilder.make(fromLsofOutput: output)

        XCTAssertEqual(snapshot.primaryText, "2 açık port")
        XCTAssertEqual(snapshot.rows.count, 2)
        XCTAssertEqual(snapshot.rows[0].id, "120-3000")
        XCTAssertEqual(snapshot.rows[0].title, "Node.js")
        XCTAssertEqual(snapshot.rows[0].value, ":3000")
        XCTAssertEqual(snapshot.rows[0].detail, "Yalnızca bu Mac · PID 120")
        XCTAssertEqual(snapshot.rows[0].localServer?.protocolHint, "HTTP / web servisi olabilir")
        XCTAssertEqual(snapshot.rows[1].title, "PostgreSQL")
        XCTAssertEqual(snapshot.rows[1].detail, "Tüm ağ arayüzleri · PID 240")
    }

    func testEmptyOutputProducesAnEmptyState() {
        let snapshot = LocalServersSnapshotBuilder.make(fromLsofOutput: "")

        XCTAssertEqual(snapshot.primaryText, "Açık sunucu yok")
        XCTAssertTrue(snapshot.rows.isEmpty)
    }

    func testMaximumRowsLimitsVisibleRowsWithoutHidingTotalCount() {
        let output = """
        p1
        cnode
        n127.0.0.1:3000
        p2
        cpython3
        n127.0.0.1:8000
        p3
        cruby
        n127.0.0.1:9292
        """

        let snapshot = LocalServersSnapshotBuilder.make(fromLsofOutput: output, maximumRows: 2)

        XCTAssertEqual(snapshot.primaryText, "3 açık port")
        XCTAssertEqual(snapshot.rows.count, 2)
        XCTAssertEqual(snapshot.secondaryText, "3 işlem · 1 port daha")
    }

    func testAddsPurposeCommandAndProjectDetailsForLocalDevelopmentServers() throws {
        let snapshot = LocalServersSnapshotBuilder.make(
            fromLsofOutput: """
            p828
            cpython3.11
            n127.0.0.1:8766
            """,
            processOutput: """
              828 /Users/test/VidCut/.venv/bin/python /Users/test/VidCut/work/run_dashboard_service.py
            """,
            workingDirectoriesOutput: """
            p828
            fcwd
            n/Users/test/VidCut
            """
        )

        let metadata = try XCTUnwrap(snapshot.rows.first?.localServer)
        XCTAssertEqual(metadata.pid, 828)
        XCTAssertEqual(metadata.workingDirectory, "/Users/test/VidCut")
        XCTAssertEqual(metadata.executablePath, "/Users/test/VidCut/.venv/bin/python")
        XCTAssertTrue(metadata.purpose.contains("VidCut"))
        XCTAssertTrue(metadata.purpose.contains("run_dashboard_service.py"))
    }

    func testRecognizesLogitechGHubWebSocketService() throws {
        let snapshot = LocalServersSnapshotBuilder.make(
            fromLsofOutput: """
            p938
            clghub_agent
            n127.0.0.1:9010
            """,
            processOutput: """
              938 /Applications/lghub.app/Contents/MacOS/lghub_agent.app/Contents/MacOS/lghub_agent
            """
        )

        let metadata = try XCTUnwrap(snapshot.rows.first?.localServer)
        XCTAssertEqual(metadata.protocolHint, "Yerel WebSocket")
        XCTAssertTrue(metadata.purpose.contains("Logitech G HUB"))
    }
}
