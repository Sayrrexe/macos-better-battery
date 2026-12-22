import AppKit
import Darwin

/// Average CPU load over one sample interval, with 100% representing one core.
struct ProcessUsage: Equatable, Sendable {
    let name: String
    let cpuPercent: Double
    let isSystem: Bool
    let relatedApp: String?
    var isApplication = false
}

/// An in-memory snapshot of process counters without arguments or window titles.
struct ProcessSample: Sendable {
    /// Process age distinguishes newly launched processes from reused identifiers.
    private struct Entry: Sendable {
        let parent: pid_t
        let name: String
        let cpu: TimeInterval
        let age: TimeInterval
        let isSystem: Bool
    }

    /// Services keep their own totals even when an application launched them.
    private struct Group: Hashable {
        let name: String
        let isSystem: Bool
        let app: String?
    }

    private let uptime: TimeInterval
    private let entries: [pid_t: Entry]
    private let applications: [pid_t: String]

    /// Reads cumulative CPU time and short executable names off the main thread.
    static func capture() -> ProcessSample? {
        let process = Process()
        let pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: "/bin/ps")
        process.arguments = ["-A", "-o", "pid=,ppid=,uid=,time=,etime=,ucomm="]
        process.environment = ["LC_ALL": "C"]
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        let uptime = ProcessInfo.processInfo.systemUptime
        guard (try? process.run()) != nil,
              let data = try? pipe.fileHandleForReading.readToEnd() else { return nil }
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { return nil }

        var applications: [pid_t: String] = [:]
        for app in NSWorkspace.shared.runningApplications {
            let isMenuApp = app.activationPolicy == .accessory && app.bundleURL?.pathExtension == "app"
                && app.bundleURL?.deletingLastPathComponent().path.contains(".app/") == false
            guard app.activationPolicy == .regular || isMenuApp else { continue }
            applications[app.processIdentifier] = app.localizedName
        }
        return ProcessSample(
            output: String(decoding: data, as: UTF8.self),
            uptime: uptime,
            applications: applications,
            userID: getuid(),
            samplerPID: process.processIdentifier,
            isService: isSystemService
        )
    }

    /// Identifies macOS agents running as the current user without retaining paths.
    private static func isSystemService(_ pid: pid_t) -> Bool {
        var buffer = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        guard proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 else { return false }
        let path = String(cString: buffer)
        return path.hasPrefix("/System/Library/") || path.hasPrefix("/usr/libexec/")
    }

    /// Keeps system accounts and the current user's processes, excluding ps itself.
    init?(
        output: String,
        uptime: TimeInterval,
        applications: [pid_t: String],
        userID: uid_t,
        samplerPID: pid_t,
        isService: (pid_t) -> Bool
    ) {
        var entries: [pid_t: Entry] = [:]
        for line in output.split(separator: "\n") {
            let fields = line.split(maxSplits: 5, whereSeparator: \.isWhitespace)
            guard fields.count == 6,
                  let pid = pid_t(fields[0]), pid > 0, pid != samplerPID,
                  let parent = pid_t(fields[1]),
                  let uid = uid_t(fields[2]), uid < 500 || uid == userID,
                  let cpu = Self.seconds(fields[3]),
                  let age = Self.seconds(fields[4]) else { continue }
            let name = fields[5].trimmingCharacters(in: .whitespaces)
            guard !name.isEmpty else { continue }
            entries[pid] = Entry(
                parent: parent,
                name: name,
                cpu: cpu,
                age: age,
                isSystem: uid < 500 || (applications[pid] == nil && isService(pid))
            )
        }
        guard !entries.isEmpty else { return nil }
        self.uptime = uptime
        self.entries = entries
        self.applications = applications
    }

    /// Parses ps CPU minutes:seconds and elapsed [[days-]hours:]minutes:seconds.
    private static func seconds(_ text: Substring) -> TimeInterval? {
        let parts = text.split(omittingEmptySubsequences: false) { $0 == "-" || $0 == ":" }
        guard (2...4).contains(parts.count) else { return nil }
        var total = 0.0
        for (part, scale) in zip(parts.reversed(), [1.0, 60, 3600, 86400]) {
            guard let value = Double(part), value.isFinite, value >= 0 else { return nil }
            total += value * scale
        }
        return total.isFinite ? total : nil
    }

    /// Finds the nearest known application and stops at launchd or a broken tree.
    private func application(for pid: pid_t) -> String? {
        var current = pid
        var visited = Set<pid_t>()
        while current > 1, visited.insert(current).inserted, let entry = entries[current] {
            if let app = applications[current] { return app }
            current = entry.parent
        }
        return nil
    }

    /// Ranks CPU time gained since the last sample, including newly started tasks.
    func top(since previous: ProcessSample) -> [ProcessUsage] {
        let interval = uptime - previous.uptime
        guard interval > 0 else { return [] }
        var totals: [Group: TimeInterval] = [:]
        for (pid, entry) in entries {
            let delta: TimeInterval
            // ps reports elapsed age in whole seconds.
            if let old = previous.entries[pid], abs(entry.age - old.age - interval) < 2 {
                delta = entry.cpu - old.cpu
            } else if entry.age <= interval + 1 {
                delta = entry.cpu
            } else {
                continue
            }
            guard delta > 0 else { continue }
            let app = application(for: pid)
            let name = entry.isSystem ? entry.name : app ?? entry.name
            totals[Group(name: name, isSystem: entry.isSystem, app: app), default: 0] += delta
        }
        return totals.sorted {
            $0.value == $1.value ? $0.key.name < $1.key.name : $0.value > $1.value
        }.prefix(5).map { group, seconds in
            ProcessUsage(
                name: group.name,
                cpuPercent: seconds * 100 / interval,
                isSystem: group.isSystem,
                relatedApp: group.isSystem ? group.app : nil,
                isApplication: !group.isSystem && group.app != nil
            )
        }
    }
}
