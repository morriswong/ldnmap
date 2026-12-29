import Foundation

/// A fake `FuelDataProviding` for `FuelModel` tests. Queued answers can carry a delay, so a test
/// can script two outstanding requests resolving out of order (the later one finishing first) to
/// check "newest request wins" without relying on `Task.yield()` timing.
final class FakeFuelData: FuelDataProviding, @unchecked Sendable {
    private let lock = NSLock()
    private var priceAnswers: [FuelKind: [(delayNanos: UInt64, result: Result<FuelPrices, Error>)]] = [:]
    private var weeksAnswer: Result<[FuelWeek], Error> = .success([])
    private var priceCalls: [FuelKind] = []

    func queuePrices(_ kind: FuelKind, delayNanos: UInt64 = 0, _ result: Result<FuelPrices, Error>) {
        lock.lock(); priceAnswers[kind, default: []].append((delayNanos, result)); lock.unlock()
    }
    func setWeeks(_ result: Result<[FuelWeek], Error>) { lock.lock(); weeksAnswer = result; lock.unlock() }
    func callCount(_ kind: FuelKind) -> Int { lock.lock(); defer { lock.unlock() }; return priceCalls.filter { $0 == kind }.count }

    func prices(_ kind: FuelKind) async throws -> FuelPrices {
        lock.lock()
        priceCalls.append(kind)
        guard var list = priceAnswers[kind], !list.isEmpty else {
            lock.unlock()
            throw FuelDataError.noStations
        }
        let next = list.removeFirst()
        priceAnswers[kind] = list
        lock.unlock()
        if next.delayNanos > 0 { try await Task.sleep(nanoseconds: next.delayNanos) }
        return try next.result.get()
    }

    func weeks() async throws -> [FuelWeek] {
        lock.lock(); let result = weeksAnswer; lock.unlock()
        return try result.get()
    }
}

/// A minimal, valid `FuelPrices` for tests that don't care about its contents.
func fuelPricesFixture(_ kind: FuelKind = .e10, typical: Double = 140, stationCount: Int = 2) -> FuelPrices {
    let stations = (0..<stationCount).map { i in
        FuelStation(id: "s\(i)", name: "Station \(i)", brand: nil, address: nil, postcode: nil,
                    borough: "Camden", latitude: 51.5 + Double(i) * 0.01, longitude: -0.1,
                    pence: typical + Double(i), updated: nil)
    }
    return FuelPrices(kind: kind, stations: stations, typical: typical, fetched: nil, isStale: false)
}
