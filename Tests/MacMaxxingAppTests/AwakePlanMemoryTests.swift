import Foundation
import Testing
@testable import MacMaxxingApp

@MainActor
@Suite struct AwakePlanMemoryTests {
    private func freshDefaults() -> UserDefaults {
        let name = "AwakePlanMemoryTests.\(UUID().uuidString)"
        let defaults = InMemoryTestDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    @Test func nothingSavedKeepsTheOldDefault() {
        let defaults = freshDefaults()
        #expect(AwakeControlDetailView.PlanMemory.load(from: defaults) == nil)
        let plan = AwakeControlDetailView.initialPlan(from: .inactive, saved: nil)
        #expect(plan.mode == .duration)
        #expect(plan.minutes == 15)
    }

    @Test func savedPlanComesBackAfterRestart() throws {
        let defaults = freshDefaults()
        AwakeControlDetailView.PlanMemory(mode: .endTime, minutes: 90, endMinuteOfDay: 22 * 60 + 30).save(to: defaults)

        let saved = try #require(AwakeControlDetailView.PlanMemory.load(from: defaults))
        #expect(saved.mode == .endTime)
        #expect(saved.minutes == 90)

        let now = Calendar.current.date(bySettingHour: 9, minute: 0, second: 0, of: Date())!
        let plan = AwakeControlDetailView.initialPlan(from: .inactive, saved: saved, now: now)
        #expect(plan.mode == .endTime)
        #expect(plan.minutes == 90)
        let parts = Calendar.current.dateComponents([.hour, .minute], from: plan.endTime)
        #expect(parts.hour == 22 && parts.minute == 30)
    }

    @Test func runningSessionWinsOverSavedPlan() {
        let saved = AwakeControlDetailView.PlanMemory(mode: .indefinite, minutes: 60, endMinuteOfDay: nil)
        let timed = AwakeSessionStatus(isActive: true, mode: "timed", remainingSeconds: 25 * 60, endsAt: Date().addingTimeInterval(25 * 60))
        let plan = AwakeControlDetailView.initialPlan(from: timed, saved: saved)
        #expect(plan.mode == .duration)
        #expect(plan.minutes == 25)
    }
}
