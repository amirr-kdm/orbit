import SwiftUI

/// What the weekly schedule's small window is opened for
struct CellSheetTarget: Identifiable {
    enum Mode { case new(day: Int, start: Int, end: Int), edit(entryID: UUID) }
    let id = UUID()
    let mode: Mode
    /// Any date inside the week being viewed (decides which week "This week only" belongs to)
    let viewDate: Date
}

/// The small window for one cell of the weekly schedule: title, from and to time, which weeks it comes back in, type, category, colour.
/// It opens when you add a cell (click or drag on a day) and when you edit one.
struct ScheduleCellSheet: View {
    let target: CellSheetTarget
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    enum Weeks: String, CaseIterable, Identifiable {
        case weekly = "Every week", even = "Even weeks", odd = "Odd weeks", once = "This week only"
        var id: String { rawValue }
        var recurrence: Recurrence { switch self { case .weekly: .weekly; case .even: .even; case .odd: .odd; case .once: .once } }
        init(_ r: Recurrence) { switch r { case .weekly: self = .weekly; case .even: self = .even; case .odd: self = .odd; case .once: self = .once } }
    }

    @State private var text = ""
    @State private var start = 9 * 60
    @State private var end = 10 * 60 + 30
    @State private var weeks = Weeks.weekly
    @State private var kind = EntryKind.todo
    @State private var category: UUID?
    @State private var colorHex: String?
    @State private var days: Set<Int> = []
    @State private var hasNeed = false
    @State private var need = 60
    @State private var message = ""
    @State private var loaded = false
    @FocusState private var titleFocus: Bool

    private var editingID: UUID? { if case .edit(let id) = target.mode { return id }; return nil }
    private var isNew: Bool { editingID == nil }
    private var accent: Color { store.settings.template.style.accent }
    private var length: Int { end - start }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    HStack(spacing: 10) {
                        Image(systemName: isNew ? "plus" : "pencil").foregroundStyle(.white).frame(width: 34, height: 34)
                            .background(RoundedRectangle(cornerRadius: 10).fill(accent.gradient))
                        Text(isNew ? "New cell" : "Edit cell").font(.title2.weight(.bold))
                        Spacer()
                        if let id = editingID, let e = store.entry(id) { Text(Cal.weekdayNames[e.weekday]).font(.callout.weight(.semibold)).foregroundStyle(.secondary) }
                    }

                    TextField("What is it? (e.g. Robotics class)", text: $text, axis: .vertical)
                        .textFieldStyle(.roundedBorder).font(.title3).lineLimit(1...3)
                        .focused($titleFocus)

                    section("Time") {
                        HStack(spacing: 14) {
                            timeField("From", minutes: $start)
                            Image(systemName: "arrow.right").foregroundStyle(.tertiary)
                            timeField("To", minutes: $end)
                            Spacer()
                            Text(Fmt.duration(TimeInterval(max(0, length) * 60))).font(.callout.weight(.semibold).monospacedDigit())
                                .padding(.horizontal, 10).padding(.vertical, 4).background(Capsule().fill(accent.opacity(0.18))).foregroundStyle(accent)
                        }
                        HStack(spacing: 6) {
                            ForEach([30, 45, 60, 90, 120, 180], id: \.self) { m in
                                Button { end = min(24 * 60, start + m) } label: {
                                    Text(m % 60 == 0 ? "\(m / 60) h" : (m > 60 ? "\(m / 60).5 h" : "\(m) m")).font(.caption.weight(.semibold))
                                        .padding(.horizontal, 10).padding(.vertical, 5)
                                        .background(Capsule().fill(length == m ? accent : Color.primary.opacity(0.08)))
                                        .foregroundStyle(length == m ? Color.white : Color.primary)
                                }.buttonStyle(.plain)
                            }
                        }
                    }

                    section("Repeat") {
                        Picker("", selection: $weeks) { ForEach(Weeks.allCases) { Text($0.rawValue).tag($0) } }
                            .pickerStyle(.segmented).labelsHidden()
                        Text(weeks == .once ? "Only in the week you are looking at." :
                                weeks == .weekly ? "Comes back every week." :
                                "Comes back in \(weeks == .even ? "even" : "odd") weeks only.")
                            .font(.caption).foregroundStyle(.secondary)
                        if isNew {
                            HStack(spacing: 4) {
                                ForEach(0..<7, id: \.self) { d in
                                    Button { if days.contains(d) { if days.count > 1 { days.remove(d) } } else { days.insert(d) } } label: {
                                        Text(Cal.weekdayShort[d]).font(.caption.weight(.bold)).frame(maxWidth: .infinity).padding(.vertical, 6)
                                            .background(RoundedRectangle(cornerRadius: 7).fill(days.contains(d) ? accent : Color.primary.opacity(0.1)))
                                            .foregroundStyle(days.contains(d) ? Color.white : Color.primary)
                                    }.buttonStyle(.plain)
                                }
                            }
                            Text("Days: tick more to add the same cell on several days.").font(.caption).foregroundStyle(.secondary)
                        }
                    }

                    section("Type") {
                        Picker("", selection: $kind) {
                            Label("Fixed", systemImage: "pin").tag(EntryKind.fixed)
                            Label("To-do", systemImage: "checklist").tag(EntryKind.todo)
                        }.pickerStyle(.segmented).labelsHidden()
                        Text(kind == .todo ? "A to-do also shows in that day's list, and you can study it from here." : "A class or shift: it only shows in the schedule.")
                            .font(.caption).foregroundStyle(.secondary)
                        if kind == .todo {
                            Toggle("Study time needed", isOn: $hasNeed)
                            if hasNeed {
                                Stepper(value: $need, in: 5...720, step: 5) { LabeledContent("Needs", value: Fmt.duration(TimeInterval(need * 60))) }
                            }
                        }
                        Picker("Category", selection: $category) {
                            Text("None").tag(UUID?.none)
                            ForEach(store.orderedCategories) { Text(store.categoryLabel($0.id) ?? $0.name).tag(Optional($0.id)) }
                        }
                    }

                    section("Colour") {
                        CellPaletteBar(selection: colorHex, onPick: { colorHex = $0 })
                    }

                    if !message.isEmpty {
                        Label(message, systemImage: "exclamationmark.triangle.fill").font(.callout).foregroundStyle(.orange)
                    }
                }
                .padding(20)
            }
            Divider()
            HStack {
                if let id = editingID {
                    Button(role: .destructive) { store.deleteEntry(id); dismiss() } label: { Label("Delete", systemImage: "trash") }
                }
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(isNew ? "Add" : "Save") { save() }.keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent).tint(accent)
                    .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || length < 5)
            }
            .padding(14)
        }
        .frame(width: 480, height: 640)
        .onAppear { load() }
    }

    private func section<C: View>(_ title: String, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title.uppercased()).font(.system(size: 10, weight: .heavy)).tracking(1).foregroundStyle(.tertiary)
            content()
        }
        .padding(14).frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.primary.opacity(0.05)))
    }

    private func timeField(_ title: String, minutes: Binding<Int>) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            DatePicker("", selection: Binding(
                get: { Cal.gregorian.date(bySettingHour: minutes.wrappedValue / 60 % 24, minute: minutes.wrappedValue % 60, second: 0, of: Date()) ?? Date() },
                set: { d in
                    let c = Cal.gregorian.dateComponents([.hour, .minute], from: d)
                    var m = (c.hour ?? 0) * 60 + (c.minute ?? 0)
                    if title == "To", m == 0 { m = 24 * 60 }
                    minutes.wrappedValue = m
                    // keep the end after the start
                    if title == "From", end <= start { end = min(24 * 60, start + 60) }
                }), displayedComponents: .hourAndMinute)
                .labelsHidden().datePickerStyle(.stepperField).fixedSize()
        }
    }

    private func load() {
        guard !loaded else { return }
        loaded = true
        switch target.mode {
        case .new(let day, let s, let e):
            start = s; end = e; days = [day]; weeks = .weekly; kind = .todo; category = nil
            if let last = store.schedule.last { _ = last }
        case .edit(let id):
            guard let e = store.entry(id), let slot = store.slot(e.slotID) else { dismiss(); return }
            text = e.text; start = slot.startMinute; end = slot.endMinute; weeks = Weeks(e.recurrence); kind = e.kind
            category = e.categoryID; colorHex = e.colorHex
            if let m = e.minutes { hasNeed = true; need = m }
            days = [e.weekday]
        }
        DispatchQueue.main.async { titleFocus = isNew }
    }

    private func save() {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, length >= 5 else { return }
        let mins: Int? = (kind == .todo && hasNeed) ? need : nil
        if let id = editingID {
            guard let e = store.entry(id) else { dismiss(); return }
            guard store.moveEntryTime(id, start: start, end: end) else {
                message = "Another cell already has exactly these times on \(Cal.weekdayNames[e.weekday]). Pick other times."; return
            }
            store.updateEntry(id) { $0.text = t; $0.kind = kind; $0.categoryID = category; $0.colorHex = colorHex; $0.minutes = mins }
            if e.recurrence != weeks.recurrence { store.setRecurrence(weeks.recurrence, for: id, viewingWeekOf: target.viewDate) }
            dismiss()
        } else {
            let (slot, _) = store.slotFor(start: start, end: end)
            for d in days.sorted() {
                store.setCell(weekday: d, slotID: slot.id, weekOf: target.viewDate, text: t, colorHex: colorHex,
                              kind: kind, categoryID: category, recurrence: weeks.recurrence)
                if let e = store.entry(weekday: d, slotID: slot.id, inWeekOf: target.viewDate), e.minutes != mins {
                    store.updateEntry(e.id) { $0.minutes = mins }
                }
            }
            dismiss()
        }
    }
}
