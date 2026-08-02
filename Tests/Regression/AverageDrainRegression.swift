import Foundation

protocol SystemHistoryReading {
    func readRecentHistory(since cutoff: Date) -> PMSetImportedHistory
}

@main
struct AverageDrainRegression {
    static func main() throws {
        try averageDrainUsesFirstOnBatterySampleAsBaseline()
        try spentLastHourUsesOnBatterySampleAsBaseline()
        try pmsetParserAcceptsCompleteCharge()
        try pmsetParserRejectsTruncatedCharge()

        if let historyPath = CommandLine.arguments.dropFirst().first {
            try verifyPersistedHistory(at: historyPath)
        }
    }

    private static func verifyPersistedHistory(at path: String) throws {
        let fileURL = URL(fileURLWithPath: path)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let persisted = try decoder.decode(
            PersistedHistory.self,
            from: Data(contentsOf: fileURL)
        )
        guard let current = persisted.samples.last(where: \.isOnBattery) else {
            throw RegressionFailure("Persisted history has no on-battery sample")
        }

        let stats = BatteryHistoryStore(fileURL: fileURL).record(
            BatterySnapshot(
                timestamp: current.timestamp,
                powerSource: .battery,
                stateOfChargePercent: current.percent,
                isExternalPowerConnected: false
            )
        )

        guard let averageDrain = stats.averageDrainPercentPerHour, averageDrain > 0 else {
            throw RegressionFailure(
                "Expected positive drain for persisted history, got \(String(describing: stats.averageDrainPercentPerHour))"
            )
        }

        print(
            "persisted-history average=\(averageDrain)%/h "
                + "spent=\(String(describing: stats.spentLastHourPercent))%"
        )
    }

    private static func averageDrainUsesFirstOnBatterySampleAsBaseline() throws {
        let sessionStart = Date(timeIntervalSince1970: 1_000_000)
        let now = sessionStart.addingTimeInterval(2 * 60 * 60)
        let fileURL = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
            .appendingPathComponent("battery-history.json")
        let store = BatteryHistoryStore(fileURL: fileURL)

        let stats = store.importSystemHistory(
            PMSetImportedHistory(samples: [
                BatterySample(timestamp: sessionStart, percent: 8, isOnBattery: false),
                BatterySample(
                    timestamp: sessionStart.addingTimeInterval(1),
                    percent: 83,
                    isOnBattery: true
                )
            ]),
            currentSnapshot: BatterySnapshot(
                timestamp: now,
                powerSource: .battery,
                stateOfChargePercent: 73,
                isExternalPowerConnected: false
            )
        )

        guard stats.averageDrainPercentPerHour == 5.0 else {
            throw RegressionFailure(
                "Expected average drain 5.0%/h, got \(String(describing: stats.averageDrainPercentPerHour))"
            )
        }
    }

    private static func pmsetParserAcceptsCompleteCharge() throws {
        let output = """
        2026-07-12 13:07:01 +0300 Sleep Using Batt (Charge:83%)
        """
        let history = PMSetLogReader().parseRecentHistory(
            from: output,
            since: Date(timeIntervalSince1970: 0)
        )

        guard history.samples == [
            BatterySample(
                timestamp: Date(timeIntervalSince1970: 1_783_850_821),
                percent: 83,
                isOnBattery: true
            )
        ] else {
            throw RegressionFailure(
                "Expected complete pmset charge to be parsed, got \(history.samples)"
            )
        }
    }

    private static func spentLastHourUsesOnBatterySampleAsBaseline() throws {
        let sessionStart = Date(timeIntervalSince1970: 2_000_000)
        let now = sessionStart.addingTimeInterval(30 * 60)
        let fileURL = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
            .appendingPathComponent("battery-history.json")
        let store = BatteryHistoryStore(fileURL: fileURL)

        let stats = store.importSystemHistory(
            PMSetImportedHistory(samples: [
                BatterySample(timestamp: sessionStart, percent: 8, isOnBattery: false),
                BatterySample(
                    timestamp: sessionStart.addingTimeInterval(1),
                    percent: 83,
                    isOnBattery: true
                )
            ]),
            currentSnapshot: BatterySnapshot(
                timestamp: now,
                powerSource: .battery,
                stateOfChargePercent: 73,
                isExternalPowerConnected: false
            )
        )

        guard stats.spentLastHourPercent == 10 else {
            throw RegressionFailure(
                "Expected last-hour drain 10%, got \(String(describing: stats.spentLastHourPercent))"
            )
        }
    }

    private static func pmsetParserRejectsTruncatedCharge() throws {
        let output = """
        2026-07-12 13:06:46 +0300 Assertions Summary Using AC(Charge: 8
        """
        let history = PMSetLogReader().parseRecentHistory(
            from: output,
            since: Date(timeIntervalSince1970: 0)
        )

        guard history.samples.isEmpty else {
            throw RegressionFailure(
                "Expected truncated pmset charge to be ignored, got \(history.samples)"
            )
        }
    }
}

private struct PersistedHistory: Decodable {
    let samples: [BatterySample]
}

private struct RegressionFailure: Error, CustomStringConvertible {
    let description: String

    init(_ description: String) {
        self.description = description
    }
}
