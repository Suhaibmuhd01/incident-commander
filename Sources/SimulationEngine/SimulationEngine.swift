import Foundation

/// Deterministic random number generator (SplitMix64).
/// Same seed always produces the same sequence, on every platform.
/// This is what makes replays, golden tests and fair leaderboards possible.
public struct SeededGenerator: RandomNumberGenerator, Equatable {
    private var state: UInt64

    public init(seed: UInt64) {
        state = seed
    }

    public mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

/// Everything the player can do during a shift.
public enum PlayerAction: String, Codable, CaseIterable {
    case wait
    case scaleUp
    case enableCache
    case addQueue
    case rateLimit
    case rollbackDeploy

    /// One-off cost charged when the action is taken.
    public var upfrontCost: Double {
        switch self {
        case .wait, .rateLimit: return 0
        case .scaleUp: return 120
        case .enableCache: return 80
        case .addQueue: return 90
        case .rollbackDeploy: return 50
        }
    }
}

/// The full state of one shift. Value type, Codable, Equatable:
/// a replay is just a seed plus the list of actions taken.
public struct GameState: Codable, Equatable {
    public var minute: Int
    public var replicas: Int
    public var cacheEnabled: Bool
    public var queueEnabled: Bool
    public var rateLimited: Bool
    public var deployRolledBack: Bool
    public var budget: Double
    public var sloRemaining: Double
    public var log: [String]
    public var finished: Bool

    public init(startingBudget: Double) {
        minute = 0
        replicas = 2
        cacheEnabled = false
        queueEnabled = false
        rateLimited = false
        deployRolledBack = false
        budget = startingBudget
        sloRemaining = 100
        log = ["Shift started. Launch traffic is climbing."]
        finished = false
    }

    /// Final score: surviving SLO matters most, unspent budget breaks ties.
    public var score: Int {
        max(0, Int((sloRemaining * 10 + max(0, budget) * 0.5).rounded()))
    }
}

/// Signals shown to the player for a given state.
public struct Metrics: Equatable {
    public let trafficRPS: Double
    public let capacityRPS: Double
    public let utilization: Double
    public let p95LatencyMs: Double
    public let errorRatePercent: Double
    public let costPerMinute: Double
}

/// A scenario is data, not code: traffic shape, fault timing and scoring
/// inputs. New scenarios should not require engine changes.
public struct Scenario: Codable, Equatable {
    public var name: String
    public var durationMinutes: Int
    public var startingBudget: Double
    public var baseTrafficRPS: Double
    public var trafficGrowthPerMinute: Double
    public var spikeMinute: Int
    public var spikeTrafficRPS: Double
    public var badDeployMinute: Int

    public init(
        name: String,
        durationMinutes: Int,
        startingBudget: Double,
        baseTrafficRPS: Double,
        trafficGrowthPerMinute: Double,
        spikeMinute: Int,
        spikeTrafficRPS: Double,
        badDeployMinute: Int
    ) {
        self.name = name
        self.durationMinutes = durationMinutes
        self.startingBudget = startingBudget
        self.baseTrafficRPS = baseTrafficRPS
        self.trafficGrowthPerMinute = trafficGrowthPerMinute
        self.spikeMinute = spikeMinute
        self.spikeTrafficRPS = spikeTrafficRPS
        self.badDeployMinute = badDeployMinute
    }

    /// Scenario 1, also the tutorial. Matches the playable prototype.
    public static let launchDay = Scenario(
        name: "Launch Day",
        durationMinutes: 10,
        startingBudget: 1000,
        baseTrafficRPS: 700,
        trafficGrowthPerMinute: 180,
        spikeMinute: 6,
        spikeTrafficRPS: 650,
        badDeployMinute: 4
    )
}

/// The simulation. Pure and deterministic: no clocks, no global state,
/// no UI. Given the same scenario and actions it always produces the
/// same outcome.
public struct SimulationEngine {
    public let scenario: Scenario

    public init(scenario: Scenario) {
        self.scenario = scenario
    }

    public func initialState() -> GameState {
        GameState(startingBudget: scenario.startingBudget)
    }

    public func metrics(for state: GameState) -> Metrics {
        var traffic = scenario.baseTrafficRPS
            + Double(state.minute) * scenario.trafficGrowthPerMinute
        if state.minute >= scenario.spikeMinute {
            traffic += scenario.spikeTrafficRPS
        }
        let effectiveTraffic = traffic * (state.rateLimited ? 0.8 : 1.0)

        var capacity = Double(state.replicas) * 550
        if state.cacheEnabled { capacity *= 1.35 }
        if state.queueEnabled { capacity *= 1.15 }

        let utilization = effectiveTraffic / capacity
        // Latency rises non-linearly near saturation. This single property
        // is the main systems lesson the game teaches.
        let latency = 70 + 850 * pow(min(utilization, 1.6), 4)
            + (state.queueEnabled ? 45 : 0)

        let badDeployActive = state.minute >= scenario.badDeployMinute
            && !state.deployRolledBack
        var errorRate = max(0, (utilization - 0.85) * 42)
        if badDeployActive { errorRate += 6 }
        if state.rateLimited { errorRate += 1.5 }
        errorRate = min(45, errorRate)

        let cost = Double(state.replicas) * 18
            + (state.cacheEnabled ? 10 : 0)
            + (state.queueEnabled ? 12 : 0)

        return Metrics(
            trafficRPS: traffic,
            capacityRPS: capacity,
            utilization: utilization,
            p95LatencyMs: latency,
            errorRatePercent: errorRate,
            costPerMinute: cost
        )
    }

    /// Applies one player action and advances the shift by one minute.
    /// Invalid or unaffordable actions are rejected with a log entry and
    /// do not advance time.
    @discardableResult
    public func apply(_ action: PlayerAction, to state: inout GameState) -> Bool {
        guard !state.finished else { return false }

        switch action {
        case .wait:
            state.log.append("You watch the dashboards for a minute.")
        case .scaleUp:
            guard charge(action, in: &state) else { return false }
            state.replicas += 1
            state.log.append("New replica warming up. Capacity rises, so does cost.")
        case .enableCache:
            guard !state.cacheEnabled else {
                state.log.append("Cache is already enabled.")
                return false
            }
            guard charge(action, in: &state) else { return false }
            state.cacheEnabled = true
            state.log.append("Cache enabled. Database load drops; stale data is now a risk.")
        case .addQueue:
            guard !state.queueEnabled else {
                state.log.append("Queue is already in place.")
                return false
            }
            guard charge(action, in: &state) else { return false }
            state.queueEnabled = true
            state.log.append("Queue added. Bursts are absorbed, processing delay rises.")
        case .rateLimit:
            guard !state.rateLimited else {
                state.log.append("Rate limiting is already on.")
                return false
            }
            state.rateLimited = true
            state.log.append("Rate limiting on. The system breathes; some real users are rejected.")
        case .rollbackDeploy:
            guard state.minute >= scenario.badDeployMinute, !state.deployRolledBack else {
                state.log.append("Nothing to roll back yet.")
                return false
            }
            guard charge(action, in: &state) else { return false }
            state.deployRolledBack = true
            state.log.append("Deploy rolled back. The feature is gone, the errors should follow.")
        }

        state.minute += 1
        let current = metrics(for: state)
        state.budget -= current.costPerMinute
        state.sloRemaining = max(0, state.sloRemaining - current.errorRatePercent * 0.55)

        if state.minute == scenario.badDeployMinute {
            state.log.append("Alert: error rate jumped right after the latest deploy shipped.")
        }
        if state.minute == scenario.spikeMinute {
            state.log.append("Traffic spike: a launch post just went viral.")
        }
        if current.utilization > 1.05 {
            state.log.append("System saturated. Latency and errors are compounding.")
        }
        if state.minute >= scenario.durationMinutes
            || state.sloRemaining <= 0
            || state.budget <= 0 {
            state.finished = true
            state.log.append("Shift over. Time for the debrief.")
        }
        return true
    }

    /// Replays a full run. Used for replays, tests and leaderboard checks.
    public func replay(actions: [PlayerAction]) -> GameState {
        var state = initialState()
        for action in actions {
            apply(action, to: &state)
        }
        return state
    }

    private func charge(_ action: PlayerAction, in state: inout GameState) -> Bool {
        guard state.budget >= action.upfrontCost else {
            state.log.append("Not enough budget for that action.")
            return false
        }
        state.budget -= action.upfrontCost
        return true
    }
}
