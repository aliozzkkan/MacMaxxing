import Foundation
import MacMaxxingCore
import XCTest

final class WidgetScriptStaticAnalyzerTests: LocalizedTestCase {
    func testUndeclaredCapabilityUsedInScriptFails() throws {
        let source = try CatalogFixture.load(script: "host.call(\"secret.vault\", \"read\", {});")
        let report = WidgetCatalogChecks.run(source, systemImageExists: nil)
        XCTAssertTrue(report.findings.contains { $0.code == "capability.undeclared" && $0.message.contains("secret.vault") })
    }

    func testDeclaredButUnusedCapabilityFails() throws {
        let source = try CatalogFixture.load(script: "widget.setState({});")
        let report = WidgetCatalogChecks.run(source, systemImageExists: nil)
        XCTAssertTrue(report.findings.contains { $0.code == "capability.unused" && $0.message.contains("test.clock") })
    }

    func testFetchHostNotDeclaredFails() throws {
        let script = "host.call(\"test.clock\", \"now\", {});\nhost.fetch(\"https://api.example.com/v1\");"
        let report = WidgetCatalogChecks.run(try CatalogFixture.load(script: script), systemImageExists: nil)
        XCTAssertTrue(report.findings.contains { $0.code == "host.undeclared" && $0.message.contains("api.example.com") })
    }

    func testDeclaredHostNeverFetchedFails() throws {
        let source = try CatalogFixture.load(manifest: { $0["allowedNetworkHosts"] = ["api.example.com"] })
        let report = WidgetCatalogChecks.run(source, systemImageExists: nil)
        XCTAssertTrue(report.findings.contains { $0.code == "host.unused" && $0.message.contains("api.example.com") })
    }

    func testDynamicFetchURLFails() throws {
        let script = "host.call(\"test.clock\", \"now\", {});\nvar u = base + \"/x\"; fetch(u);"
        let usage = WidgetScriptStaticAnalyzer.analyze(script)
        XCTAssertTrue(usage.usesDynamicFetchURL)
        let report = WidgetCatalogChecks.run(try CatalogFixture.load(script: script), systemImageExists: nil)
        XCTAssertTrue(report.findings.contains { $0.code == "script.dynamicFetchURL" })
    }

    func testHostBracketAccessFails() throws {
        let script = "host.call(\"test.clock\", \"now\", {});\nhost[name]();"
        XCTAssertTrue(WidgetScriptStaticAnalyzer.analyze(script).usesDynamicHostAccess)
        let report = WidgetCatalogChecks.run(try CatalogFixture.load(script: script), systemImageExists: nil)
        XCTAssertTrue(report.findings.contains { $0.code == "script.dynamicHostAccess" })
    }

    func testCommentedOutHostCallIsIgnored() {
        let script = """
        // host.call("a.b", "x", {});
        /* host.call("c.d", "x", {});
           host.fetch("https://evil.example.com/"); */
        host.call("real.one", "x", {});
        """
        let usage = WidgetScriptStaticAnalyzer.analyze(script)
        XCTAssertEqual(usage.capabilities, ["real.one"])
        XCTAssertTrue(usage.hosts.isEmpty)
    }

    func testHostTextInsideStringIsIgnored() {
        let script = """
        var help = "call host.call('a.b', 'x') or fetch('https://evil.example.com/')";
        var other = 'host[x]';
        host.call("real.one", "x", {});
        """
        let usage = WidgetScriptStaticAnalyzer.analyze(script)
        XCTAssertEqual(usage.capabilities, ["real.one"])
        XCTAssertTrue(usage.hosts.isEmpty)
        XCTAssertFalse(usage.usesDynamicHostAccess)
        XCTAssertFalse(usage.usesDynamicFetchURL)
    }

    func testNestedCapabilityNameParsed() {
        XCTAssertEqual(WidgetScriptStaticAnalyzer.analyze("host.system.health.read({});").capabilities, ["system.health"])
    }

    func testConstantCapabilityNameIsResolvedAndHostsAreCollected() {
        let script = """
        var CALL = "power.metrics";
        host.on(CALL, "changed", apply);
        host.call(CALL, "snapshot", {});
        host.fetch("https://API.Example.com:8443/path?q=1");
        fetch("https://other.example.com/x");
        """
        let usage = WidgetScriptStaticAnalyzer.analyze(script)
        XCTAssertEqual(usage.capabilities, ["power.metrics"])
        XCTAssertEqual(usage.hosts, ["api.example.com", "other.example.com"])
        XCTAssertFalse(usage.usesDynamicHostAccess)
        XCTAssertFalse(usage.usesDynamicFetchURL)
    }

    func testUnknownVariableCapabilityIsDynamic() {
        XCTAssertTrue(WidgetScriptStaticAnalyzer.analyze("host.call(name, \"x\", {});").usesDynamicHostAccess)
    }
}
