# Incident Commander

A systems simulation game for iOS, built with Swift and SwiftUI. You are the
on-call commander for a growing platform: diagnose incidents from real
signals, act under time and budget pressure, and keep the SLO alive.

## Status

Design and engine scaffold, started 1 January 2027. The simulation engine in
`Sources/SimulationEngine` is pure Swift with no Apple-framework imports, so
it builds and tests on Windows and Linux as well as macOS. The SwiftUI app
target comes after the engine and prototype are validated.

Note: this scaffold was written on a machine without a Swift toolchain, so
it has not been compiled yet. First task on a Swift-capable machine:
`swift test` and fix anything the compiler flags.

## Development without a Mac

- Engine, scenarios, balancing and tests: Swift toolchain on Windows
  (official toolchain via WinGet) with VS Code and the Swift extension.
- SwiftUI interface: written as source, compiled and screenshot-tested on
  GitHub Actions macOS runners. Standard runners are free for public
  repositories; private repositories draw from the plan's included compute.
- TestFlight and App Store builds: CI archive and upload, or Xcode Cloud
  (25 compute hours per month included with the Apple Developer Program).
- Interactive Xcode sessions when truly needed: rent a cloud Mac by the
  hour or day instead of buying hardware before the game is proven fun.
- A used Mac mini (M1 or later, 16 GB RAM preferred) remains the best
  long-term purchase once the project passes its fun test.

## Architecture

- `SimulationEngine`: deterministic simulation, seeded RNG, scenario data,
  actions, scoring and replay. Fully unit-tested, including golden replay
  tests. No UI imports, ever.
- App (planned): SwiftUI ops-console interface, live charts, haptics,
  SF Symbols, SwiftData progress, Game Center leaderboards.
- No backend, no accounts and no ads in v1.

## Run the engine tests

```bash
swift test
```
