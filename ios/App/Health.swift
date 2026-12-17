import Foundation
import HealthKit

/// Writes a finished ride to Apple Health as an indoor cycling workout. Only writes, never reads.
final class Health {
    private let store = HKHealthStore()
    private static let perMinute = HKUnit.count().unitDivided(by: .minute())
    private static let metersPerSecond = HKUnit.meter().unitDivided(by: .second())

    /// Page field -> Health type. Power, cadence and speed exist from iOS 17.
    private static let series: [(key: String, type: HKQuantityType, unit: HKUnit)] = {
        var all: [(String, HKQuantityType, HKUnit)] = [
            ("distance", HKQuantityType(.distanceCycling), .meter()),
            ("energy", HKQuantityType(.activeEnergyBurned), .kilocalorie()),
            ("hr", HKQuantityType(.heartRate), Health.perMinute),
        ]
        if #available(iOS 17.0, *) {
            all += [("power", HKQuantityType(.cyclingPower), .watt()),
                    ("cadence", HKQuantityType(.cyclingCadence), Health.perMinute),
                    ("speed", HKQuantityType(.cyclingSpeed), Health.metersPerSecond)]
        }
        return all
    }()

    private static func numbers(_ value: Any?) -> [[Double]] {
        (value as? [[Any]] ?? []).map { row in row.compactMap { ($0 as? NSNumber)?.doubleValue } }
    }

    private static func date(_ milliseconds: Double) -> Date { Date(timeIntervalSince1970: milliseconds / 1000) }

    func save(_ ride: Message) async -> Message {
        guard HKHealthStore.isHealthDataAvailable(),
              let start = (ride["start"] as? NSNumber)?.doubleValue,
              let end = (ride["end"] as? NSNumber)?.doubleValue, end > start else { return ["ok": false, "reason": "failed"] }
        do {
            let types = Set<HKSampleType>([HKObjectType.workoutType()] + Self.series.map(\.type))
            try await store.requestAuthorization(toShare: types, read: [])
            guard store.authorizationStatus(for: HKObjectType.workoutType()) == .sharingAuthorized else {
                return ["ok": false, "reason": "denied"]
            }

            let config = HKWorkoutConfiguration()
            config.activityType = .cycling
            config.locationType = .indoor
            let builder = HKWorkoutBuilder(healthStore: store, configuration: config, device: nil)
            try await builder.beginCollection(at: Self.date(start))

            var samples: [HKSample] = []
            for (key, type, unit) in Self.series where store.authorizationStatus(for: type) == .sharingAuthorized {
                for row in Self.numbers(ride[key]) {
                    // Totals are [from, to, amount]; readings are [time, value].
                    guard row.count >= 2, let value = row.last, value >= 0 else { continue }
                    let from = max(row[0], start), to = row.count == 3 ? min(row[1], end) : from
                    guard to >= from, from <= end else { continue }
                    samples.append(HKQuantitySample(type: type, quantity: HKQuantity(unit: unit, doubleValue: value),
                                                    start: Self.date(from), end: Self.date(to)))
                }
            }
            if !samples.isEmpty { try await builder.addSamples(samples) }

            let pauses = Self.numbers(ride["pauses"]).filter { $0.count == 2 && $0[1] > $0[0] }
            let events = pauses.flatMap { pause in
                [HKWorkoutEvent(type: .pause, dateInterval: DateInterval(start: Self.date(pause[0]), duration: 0), metadata: nil),
                 HKWorkoutEvent(type: .resume, dateInterval: DateInterval(start: Self.date(pause[1]), duration: 0), metadata: nil)]
            }
            if !events.isEmpty { try await builder.addWorkoutEvents(events) }

            try await builder.addMetadata([HKMetadataKeyIndoorWorkout: true])
            try await builder.endCollection(at: Self.date(end))
            _ = try await builder.finishWorkout()
            return ["ok": true, "samples": samples.count]
        } catch {
            print("Health save failed: \(error)")
            return ["ok": false, "reason": "failed"]
        }
    }
}
