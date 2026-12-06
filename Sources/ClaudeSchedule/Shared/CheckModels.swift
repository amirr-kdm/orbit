import SwiftUI

/// One thing on a checklist category. Ticking it stamps the moment; un-ticking asks first and clears the stamp.
struct CheckItem: Identifiable, Codable, Hashable {
    var id = UUID()
    var title = ""
    var created = Date()
    /// When it was ticked (nil: not done yet)
    var doneAt: Date?
    /// For exams: when each skill part (listening, reading, writing, speaking) was ticked. The exam is done when all four are.
    var parts: [String: Date] = [:]
    /// Sub-items (and their own sub-items): used by the "Others" part of the checklist. A parent with sub-items is done when all of them are.
    var children: [CheckItem] = []
    var isDone: Bool { doneAt != nil }

    init(title: String = "") { self.title = title }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decodeIfPresent(UUID.self, forKey: .id)) ?? UUID()
        title = (try? c.decodeIfPresent(String.self, forKey: .title)) ?? ""
        created = (try? c.decodeIfPresent(Date.self, forKey: .created)) ?? Date()
        doneAt = try? c.decodeIfPresent(Date.self, forKey: .doneAt)
        parts = (try? c.decodeIfPresent([String: Date].self, forKey: .parts)) ?? [:]
        children = (try? c.decodeIfPresent([CheckItem].self, forKey: .children)) ?? []
        // the first version ticked a whole skill ("listening"): it now means all of that skill's parts
        for k in IELTSSkill.allCases { if let d = parts[k.rawValue] { for n in 1...k.partCount { parts[k.partKey(n)] = d }; parts[k.rawValue] = nil } }
    }

    /// An exam is done when every part of every skill is ticked
    static var totalParts: Int { IELTSSkill.allCases.reduce(0) { $0 + $1.partCount } }
    func doneParts(of k: IELTSSkill) -> Int { (1...k.partCount).filter { parts[k.partKey($0)] != nil }.count }
}

/// How an IELTS test is split: Listening 4 parts, Reading 3 passages, Writing 2 tasks, Speaking 3 parts
extension IELTSSkill {
    var partCount: Int { switch self { case .listening: 4; case .reading: 3; case .writing: 2; case .speaking: 3 } }
    var partWord: String { switch self { case .listening, .speaking: "Part"; case .reading: "Passage"; case .writing: "Task" } }
    func partKey(_ n: Int) -> String { "\(rawValue)-\(n)" }
}

/// A category: e.g. a book with its chapters, or a course with its lessons
struct CheckGroup: Identifiable, Codable, Hashable {
    var id = UUID()
    var title = ""
    var colorHex = "#6366F1"
    var collapsed = false
    var items: [CheckItem] = []
    var created = Date()
    /// "books" or "exams"
    var section = "books"
    /// For books: the IELTS skill it belongs to (listening, reading, writing, speaking)
    var skill = "listening"

    init(title: String = "", colorHex: String = "#6366F1", items: [CheckItem] = [], section: String = "books", skill: String = "listening") {
        self.title = title; self.colorHex = colorHex; self.items = items; self.section = section; self.skill = skill
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decodeIfPresent(UUID.self, forKey: .id)) ?? UUID()
        title = (try? c.decodeIfPresent(String.self, forKey: .title)) ?? ""
        colorHex = (try? c.decodeIfPresent(String.self, forKey: .colorHex)) ?? "#6366F1"
        collapsed = (try? c.decodeIfPresent(Bool.self, forKey: .collapsed)) ?? false
        items = (try? c.decodeIfPresent([CheckItem].self, forKey: .items)) ?? []
        created = (try? c.decodeIfPresent(Date.self, forKey: .created)) ?? Date()
        section = (try? c.decodeIfPresent(String.self, forKey: .section)) ?? "books"
        // older categories had no skill: guess it from the name, else Listening
        let guess = IELTSSkill.allCases.first { title.localizedCaseInsensitiveContains($0.rawValue) }?.rawValue ?? "listening"
        skill = (try? c.decodeIfPresent(String.self, forKey: .skill)) ?? guess
    }

    var doneCount: Int { items.filter(\.isDone).count }
    var isComplete: Bool { !items.isEmpty && doneCount == items.count }
    var progress: Double { items.isEmpty ? 0 : Double(doneCount) / Double(items.count) }
    var lastDone: Date? { items.compactMap(\.doneAt).max() }

    static let palette = ["#6366F1", "#8E6BD8", "#E8384F", "#F0883E", "#E8A33D", "#34C77B", "#2BB3C0", "#4C8DF6",
                          "#EC4899", "#F43F5E", "#DC2626", "#EA580C", "#F59E0B", "#EAB308", "#84CC16", "#22C55E",
                          "#10B981", "#14B8A6", "#06B6D4", "#0EA5E9", "#3B82F6", "#8B5CF6", "#A855F7", "#D946EF",
                          "#78716C", "#64748B", "#A16207", "#7C2D12"]
}


enum CheckSeries {
    /// "Chapter" + 3 → "Chapter 3"
    static func label(_ prefix: String, _ n: Int) -> String {
        let p = prefix.trimmingCharacters(in: .whitespaces)
        return p.isEmpty ? "\(n)" : "\(p) \(n)"
    }
}
