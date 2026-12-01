import Foundation
import MacMaxxingNetworkGuardShared
import NetworkExtension

/// Drops new connections of apps whose rule is blocked.
@objc(FilterDataProvider)
final class FilterDataProvider: NEFilterDataProvider, @unchecked Sendable {
    override func startFilter(completionHandler: @escaping (Error?) -> Void) {
        let everything = NENetworkRule.anyTraffic()
        let settings = NEFilterSettings(
            rules: [NEFilterRule(networkRule: everything, action: .filterData)],
            defaultAction: .allow
        )
        let handler = UncheckedBox(completionHandler)
        apply(settings) { error in handler.value(error) }
    }

    override func stopFilter(with reason: NEProviderStopReason, completionHandler: @escaping () -> Void) {
        completionHandler()
    }

    override func handleNewFlow(_ flow: NEFilterFlow) -> NEFilterNewFlowVerdict {
        let resolver = FlowAppResolver.shared
        let resolved = resolver.resolve(flow: flow)
        if resolver.isExempt(resolved) { return .allow() }
        if let match = resolver.match(resolved, in: GuardRuleStore.shared.current), match.rule.blocked {
            GuardRuleStore.shared.noteDropped()
            return .drop()
        }
        return .allow()
    }
}
