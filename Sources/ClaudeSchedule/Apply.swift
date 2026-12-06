import SwiftUI

extension AppStore {
    func applyProgram(_ id: UUID?) -> ApplyProgram? { id.flatMap { i in applyPrograms.first { $0.id == i } } }
    func upsertApply(_ p: ApplyProgram) {
        if let i = applyPrograms.firstIndex(where: { $0.id == p.id }) {
            let old = applyPrograms[i]
            if old != p { applyPrograms[i] = p }
            // what belongs to the university (place, QS ranking, website) is the same in all its programs
            let key = Self.uniKey(p.university)
            if !key.isEmpty, old.country != p.country || old.city != p.city || old.qsRank != p.qsRank || old.website != p.website {
                for j in applyPrograms.indices where applyPrograms[j].id != p.id && Self.uniKey(applyPrograms[j].university) == key {
                    var q = applyPrograms[j]
                    if old.country != p.country { q.country = p.country }
                    if old.city != p.city { q.city = p.city }
                    if old.qsRank != p.qsRank { q.qsRank = p.qsRank }
                    if old.website != p.website { q.website = p.website }
                    if q != applyPrograms[j] { applyPrograms[j] = q }
                }
            }
        } else { applyPrograms.append(p) }
    }

    static func uniKey(_ name: String) -> String { name.trimmingCharacters(in: .whitespaces).lowercased() }

    /// The programs of the same university (including this one)
    func siblings(of p: ApplyProgram) -> [ApplyProgram] {
        let key = Self.uniKey(p.university)
        return key.isEmpty ? [p] : applyPrograms.filter { Self.uniKey($0.university) == key }
    }

    /// The professors of a university: shared by all its programs
    func universityProfessors(of p: ApplyProgram) -> [(program: ApplyProgram, prof: ApplyProfessor)] {
        siblings(of: p).flatMap { q in q.professors.map { (program: q, prof: $0) } }
    }

    /// One program per university already in the list, to suggest and to copy the shared details from
    func knownUniversities() -> [ApplyProgram] {
        var seen = Set<String>()
        return applyPrograms.filter { !Self.uniKey($0.university).isEmpty && seen.insert(Self.uniKey($0.university)).inserted }
            .sorted { $0.university.localizedCaseInsensitiveCompare($1.university) == .orderedAscending }
    }
    func deleteApply(_ id: UUID) { applyPrograms.removeAll { $0.id == id } }
}

