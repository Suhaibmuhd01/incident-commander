import XCTest
@testable import SimulationEngine

final class SimulationEngineTests: XCTestCase {
    private let engine = SimulationEngine(scenario: .launchDay)

    func testSeededGeneratorIsDeterministic() {
        var first = SeededGenerator(seed: 42)
        var second = SeededGenerator(seed: 42)
        for _ in 0..<100 {
            XCTAssertEqual(first.next(), second.next())
        }
    }

    func testReplayIsDeterministic() {
        let actions: [PlayerAction] = [
            .scaleUp, .enableCache, .wait, .wait,
            .rollbackDeploy, .addQueue, .wait, .wait, .wait, .wait
        ]
        XCTAssertEqual(engine.replay(actions: actions), engine.replay(actions: actions))
    }

    func testDoingNothingBreachesTheSLO() {
        let final = engine.replay(actions: Array(repeating: .wait, count: 10))
        XCTAssertTrue(final.finished)
        XCTAssertLessThan(final.sloRemaining, 35)
    }

    func testSensiblePlaySurvivesTheShift() {
        // Scale and cache early, roll back the bad deploy, then rate-limit
        // the viral spike instead of buying capacity the budget cannot carry.
        let actions: [PlayerAction] = [
            .scaleUp, .enableCache, .wait, .wait,
            .rollbackDeploy, .rateLimit, .wait, .wait, .wait, .wait
        ]
        let final = engine.replay(actions: actions)
        XCTAssertTrue(final.finished)
        XCTAssertGreaterThan(final.sloRemaining, 35)
        XCTAssertGreaterThan(final.budget, 0)
    }

    func testCacheIncreasesCapacity() {
        var state = engine.initialState()
        let before = engine.metrics(for: state).capacityRPS
        engine.apply(.enableCache, to: &state)
        let after = engine.metrics(for: state).capacityRPS
        XCTAssertGreaterThan(after, before)
    }

    func testRollbackBeforeBadDeployIsRejected() {
        var state = engine.initialState()
        let applied = engine.apply(.rollbackDeploy, to: &state)
        XCTAssertFalse(applied)
        XCTAssertEqual(state.minute, 0)
        XCTAssertEqual(state.budget, Scenario.launchDay.startingBudget)
    }

    func testUnaffordableActionIsRejected() {
        var state = engine.initialState()
        state.budget = 10
        let applied = engine.apply(.scaleUp, to: &state)
        XCTAssertFalse(applied)
        XCTAssertEqual(state.replicas, 2)
    }
}
