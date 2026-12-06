import Foundation

/// Automatic backups of everything Orbit keeps on this Mac (data.json and the Leitner boxes).
/// Every snapshot is written to TWO places, so one mistake can never remove both:
///   1. ~/Library/Application Support/Orbit/Backups
///   2. ~/Documents/Orbit Backups
/// A snapshot is made when Orbit opens, every 2 hours while it runs, and right before a sync changes anything.
/// The newest 40 snapshots of each place are kept, plus the first one of each of the last 14 days.
@MainActor
enum Backup {
    private static var dataFolder: URL?
    private static var leitnerFolder: URL?
    private static var timer: Timer?
    private static var lastRun = Date.distantPast

    static var locations: [URL] {
        let fm = FileManager.default
        let support = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Orbit/Backups", isDirectory: true)
        let docs = fm.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("Orbit Backups", isDirectory: true)
        return [support, docs]
    }

    static func start(dataFolder: URL, leitnerFolder: URL) {
        self.dataFolder = dataFolder
        self.leitnerFolder = leitnerFolder
        run("open")
        let t = Timer(timeInterval: 2 * 3600, repeats: true) { _ in MainActor.assumeIsolated { Backup.run("hourly") } }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    /// `force` skips the "not more than once every 10 minutes" rule
    static func run(_ reason: String, force: Bool = false) {
        guard let data = dataFolder, let leitner = leitnerFolder else { return }
        if !force && Date().timeIntervalSince(lastRun) < 600 { return }
        lastRun = Date()
        let fm = FileManager.default
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd_HHmmss"; f.locale = Locale(identifier: "en_US_POSIX")
        let name = "\(f.string(from: Date()))-\(reason)"
        for base in locations {
            let dir = base.appendingPathComponent(name, isDirectory: true)
            do {
                try fm.createDirectory(at: dir, withIntermediateDirectories: true)
                let json = data.appendingPathComponent("data.json")
                if fm.fileExists(atPath: json.path) { try fm.copyItem(at: json, to: dir.appendingPathComponent("data.json")) }
                if fm.fileExists(atPath: leitner.path) { try fm.copyItem(at: leitner, to: dir.appendingPathComponent("Leitner")) }
            } catch { /* one place failing must not stop the other */ }
            prune(base)
        }
    }

    private static func prune(_ base: URL) {
        let fm = FileManager.default
        guard let items = try? fm.contentsOfDirectory(at: base, includingPropertiesForKeys: nil).filter({ $0.hasDirectoryPath }) else { return }
        let sorted = items.sorted { $0.lastPathComponent > $1.lastPathComponent }   // newest first (names start with the date)
        var keep = Set(sorted.prefix(40).map(\.lastPathComponent))
        var days = Set<String>()
        for u in sorted.reversed() {   // oldest first: the first snapshot of each day
            let day = String(u.lastPathComponent.prefix(10))
            if days.insert(day).inserted { keep.insert(u.lastPathComponent) }
        }
        let recentDays = Set(sorted.map { String($0.lastPathComponent.prefix(10)) }.sorted(by: >).prefix(14))
        for u in sorted where !keep.contains(u.lastPathComponent) || (!recentDays.contains(String(u.lastPathComponent.prefix(10))) && !sorted.prefix(40).contains(u)) {
            if u.lastPathComponent.hasSuffix("-manual") { continue }
            try? fm.removeItem(at: u)
        }
    }
}
