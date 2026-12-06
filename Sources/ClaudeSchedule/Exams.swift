import SwiftUI

extension AppStore {
    func upsertIELTS(_ t: IELTSTest) {
        if let i = ieltsTests.firstIndex(where: { $0.id == t.id }) { ieltsTests[i] = t } else { ieltsTests.append(t) }
    }
    func ieltsCategory(_ id: UUID?) -> IELTSCategory? { id.flatMap { i in ieltsCategories.first { $0.id == i } } }
    func addIELTSCategory(_ name: String) {
        let n = name.trimmingCharacters(in: .whitespaces)
        guard !n.isEmpty, !ieltsCategories.contains(where: { $0.name.caseInsensitiveCompare(n) == .orderedSame }) else { return }
        ieltsCategories.append(IELTSCategory(name: n))
    }
    func deleteIELTSCategory(_ id: UUID) {
        ieltsCategories.removeAll { $0.id == id }
        for i in ieltsTests.indices where ieltsTests[i].categoryID == id { ieltsTests[i].categoryID = nil }
    }
    func deleteIELTS(_ id: UUID) { ieltsTests.removeAll { $0.id == id } }

    /// Newest first
    var ieltsByDate: [IELTSTest] { ieltsTests.sorted { $0.date > $1.date } }

    /// Average band of one skill over all tests that have it
    func ieltsAverage(_ s: IELTSSkill) -> Double? {
        let v = ieltsTests.compactMap { $0.band(s) }
        return v.isEmpty ? nil : v.reduce(0, +) / Double(v.count)
    }

    /// Your overall band now: the average of each skill over all tests, then the four averaged and rounded like IELTS does.
    /// Needs at least one score for every skill.
    var ieltsOverall: Double? {
        let a = IELTSSkill.allCases.compactMap { ieltsAverage($0) }
        guard a.count == 4 else { return nil }
        return IELTSTest.roundBand(a.reduce(0, +) / 4)
    }
}
