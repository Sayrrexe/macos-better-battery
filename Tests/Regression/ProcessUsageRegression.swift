import Foundation

/// Checks process attribution using only synthetic ps counters.
enum ProcessUsageRegression {
    /// Builds a sample with one known application and one user-owned system agent.
    private static func sample(_ output: String, uptime: TimeInterval) -> ProcessSample? {
        ProcessSample(
            output: output,
            uptime: uptime,
            applications: [101: "Test App"],
            userID: 501,
            samplerPID: 900,
            isService: { $0 == 105 }
        )
    }

    /// Exercises interval deltas, privacy filtering, process trees and ranking.
    static func run() {
        let before = sample("""
          101 1 501 1:59.70 01-23:59:58 Test App
          102 101 501 0:10.00 59:59 Helper
          106 1 88 110:05.00 02-22:47:12 WindowServer
          107 1 501 1:00.00 02:40 Counter
          108 1 501 2:30.00 10:30 Old
          """, uptime: 100)!
        let after = sample("""
          101 1 501 2:05.70 02-00:00:58 Test App
          102 101 501 0:22.00 01:00:59 Helper
          103 102 501 0:54.00 00:57 Worker
          104 101 0 0:12.00 00:45 Service
          105 1 501 0:09.00 00:29 Agent
          106 1 88 110:11.00 02-22:48:12 WindowServer
          107 1 501 0:01.00 03:40 Counter
          108 1 501 0:03.00 00:21 New Task
          109 109 501 0:02.00 00:51 Cycle
          110 1 502 0:58.00 00:59 Other
          111 1 501 100:00.00 08:15:00 Missing
          900 1 501 0:55.00 00:55 ps
          """, uptime: 160)!
        precondition(after.top(since: before) == [
            ProcessUsage(name: "Test App", cpuPercent: 120, isSystem: false, relatedApp: nil, isApplication: true),
            ProcessUsage(name: "Service", cpuPercent: 20, isSystem: true, relatedApp: "Test App"),
            ProcessUsage(name: "Agent", cpuPercent: 15, isSystem: true, relatedApp: nil),
            ProcessUsage(name: "WindowServer", cpuPercent: 10, isSystem: true, relatedApp: nil),
            ProcessUsage(name: "New Task", cpuPercent: 5, isSystem: false, relatedApp: nil)
        ])
        precondition(before.top(since: before).isEmpty)
        precondition(sample("invalid\n12 1 501 0:nan 00:10 Invalid", uptime: 180) == nil)
    }
}
