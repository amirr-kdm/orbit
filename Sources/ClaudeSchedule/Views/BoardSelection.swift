import SwiftUI

/// Select mode of the week board: tick several to-dos and tasks, then delete them together
@MainActor @Observable
final class BoardSelection {
    var isOn = false
    /// A weekly to-do on one day, as "entryID|time"
    private(set) var occurrences: [String: (entry: UUID, day: Date)] = [:]
    private(set) var tasks: Set<UUID> = []

    var count: Int { occurrences.count + tasks.count }

    private func key(_ entry: UUID, _ day: Date) -> String { "\(entry.uuidString)|\(Int(Cal.persian.startOfDay(for: day).timeIntervalSince1970))" }
    func has(entry: UUID, day: Date) -> Bool { occurrences[key(entry, day)] != nil }
    func has(task: UUID) -> Bool { tasks.contains(task) }
    func toggle(entry: UUID, day: Date) {
        let k = key(entry, day)
        if occurrences[k] != nil { occurrences[k] = nil } else { occurrences[k] = (entry, Cal.persian.startOfDay(for: day)) }
    }
    func toggle(task: UUID) { if tasks.contains(task) { tasks.remove(task) } else { tasks.insert(task) } }
    func add(entry: UUID, day: Date) { occurrences[key(entry, day)] = (entry, Cal.persian.startOfDay(for: day)) }
    func add(task: UUID) { tasks.insert(task) }
    func clear() { occurrences = [:]; tasks = [] }
    func stop() { isOn = false; clear() }
}

/// A card that can be ticked while the board is in select mode
struct BoardSelectable: ViewModifier {
    enum Target { case occurrence(UUID, Date), task(UUID) }
    let target: Target
    /// Optional: pages without select mode (Calendar) use the same cards
    @Environment(BoardSelection.self) private var sel: BoardSelection?

    private var selected: Bool {
        switch target {
        case .occurrence(let e, let d): sel?.has(entry: e, day: d) ?? false
        case .task(let t): sel?.has(task: t) ?? false
        }
    }

    func body(content: Content) -> some View {
        if let sel, sel.isOn {
            content
                .allowsHitTesting(false)
                .overlay {
                    ZStack(alignment: .topLeading) {
                        Color.clear.contentShape(Rectangle())
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(selected ? Color.red : Color.clear, lineWidth: 2)
                        Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                            .font(.title3).foregroundStyle(selected ? Color.red : Color.secondary).padding(6)
                            .background(Circle().fill(.background.opacity(0.8)).padding(3))
                    }
                    .onTapGesture {
                        switch target {
                        case .occurrence(let e, let d): sel.toggle(entry: e, day: d)
                        case .task(let t): sel.toggle(task: t)
                        }
                    }
                }
        } else {
            content
        }
    }
}

extension View {
    func boardSelectable(_ target: BoardSelectable.Target) -> some View { modifier(BoardSelectable(target: target)) }
}
