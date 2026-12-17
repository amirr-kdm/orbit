import SwiftUI

enum TaskFilter: String, CaseIterable, Identifiable {
    case today, upcoming, inbox, all, done, skipped

    var id: String { rawValue }
    var title: String {
        switch self {
        case .today: "Today"
        case .upcoming: "Upcoming"
        case .inbox: "No Date"
        case .all: "All Open"
        case .done: "Done"
        case .skipped: "Skipped"
        }
    }
}

enum TasksMode: String, CaseIterable, Identifiable {
    case day, week, list, graph
    var id: String { rawValue }
    var title: String {
        switch self {
        case .day: "Day"
        case .week: "Week"
        case .list: "List"
        case .graph: "Graph"
        }
    }
    var icon: String {
        switch self {
        case .day: "sun.max"
        case .week: "calendar.day.timeline.left"
        case .list: "list.bullet"
        case .graph: "point.3.connected.trianglepath.dotted"
        }
    }
}

struct TasksView: View {
    @Environment(AppStore.self) private var store
    @Environment(Router.self) private var router
    // CS_TASKS_MODE=graph opens a given view (handy for testing)
    /// Remembered, so coming back to Tasks opens the same view
    @AppStorage("tasksMode") private var mode: TasksMode = ProcessInfo.processInfo.environment["CS_TASKS_MODE"].flatMap(TasksMode.init(rawValue:)) ?? .week
    @State private var anchor = Date()
    @State private var filter: TaskFilter = .all
    @State private var categoryFilter: UUID?
    @State private var search = ""
    @State private var editing: TaskItem?
    @State private var newTodo: NewTodo?
    @AppStorage("tasks.noDateOpen") private var noDateOpen = true
    @State private var board = BoardScroll()
    @State private var selection = BoardSelection()
    @State private var askDelete = false

    private var kind: CalendarKind { store.settings.primaryCalendar }

    var body: some View {
        VStack(spacing: 14) {
            topBar
            switch mode {
            case .day: dayView
            case .week: weekView
            case .list: listView
            case .graph: CategoryGraphView(categoryFilter: categoryFilter, search: search)
            }
            if mode == .week && selection.isOn { selectionBar }
        }
        .environment(selection)
        .onChange(of: mode) { _, m in if m != .week { selection.stop() } }
        .padding(20)
        .navigationTitle("Tasks")
        .searchable(text: $search, prompt: "Search tasks")
        .toolbar {
            Button {
                editing = TaskItem(title: "", categoryID: categoryFilter,
                                   dueDate: mode == .list ? nil : Cal.persian.startOfDay(for: anchor))
            } label: {
                Label("New Task", systemImage: "plus")
            }
            .keyboardShortcut("n")
        }
        .sheet(item: $editing) { TaskEditor(task: $0) }
        .sheet(item: $newTodo) { NewTodoSheet(todo: $0, categoryID: categoryFilter) }
        .onAppear {
            if let m = ProcessInfo.processInfo.environment["CS_TASKS_MODE"].flatMap(TasksMode.init(rawValue:)) { mode = m }
            consumeFocusDate()
        }
        .onChange(of: router.tasksFocusDate) { _, _ in consumeFocusDate() }
    }

    /// Another screen (e.g. Calendar) asked to open a specific day
    private func consumeFocusDate() {
        guard let date = router.tasksFocusDate else { return }
        anchor = date
        mode = .day
        router.tasksFocusDate = nil
    }

    // MARK: Top bar

    private var topBar: some View {
        HStack(spacing: 12) {
            Picker("", selection: $mode) {
                ForEach(TasksMode.allCases) { Label($0.title, systemImage: $0.icon).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 300)

            if mode == .graph {
                Text("Tasks and to-dos grouped by category").font(.headline)
            } else if mode != .list {
                HStack(spacing: 2) {
                    Button { shift(-1) } label: { Image(systemName: "chevron.left").frame(width: 24, height: 20) }
                        .help(mode == .day ? "Previous day" : "Previous week")
                    Button("Today") { withAnimation { anchor = Date() } }
                    Button { shift(1) } label: { Image(systemName: "chevron.right").frame(width: 24, height: 20) }
                        .help(mode == .day ? "Next day" : "Next week")
                }
                .buttonStyle(.borderless)
                .padding(.horizontal, 6)
                .padding(.vertical, 3)
                .background(Capsule().fill(.quaternary.opacity(0.6)))

                VStack(alignment: .leading, spacing: 0) {
                    Text(periodTitle(kind)).font(.headline)
                    Text(periodTitle(kind.other)).font(.caption).foregroundStyle(.secondary)
                }
                ParityBadge(parity: store.parity(ofWeek: anchor))
            } else {
                Picker("", selection: $filter) {
                    ForEach(TaskFilter.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(maxWidth: 420)
            }

            Spacer()

            if mode == .week {
                Button { withAnimation(.snappy) { if selection.isOn { selection.stop() } else { selection.isOn = true } } } label: {
                    Label(selection.isOn ? "Done" : "Select", systemImage: selection.isOn ? "checkmark" : "checkmark.circle")
                }
                .help("Tick several to-dos and tasks, then delete them together")
            }

            Picker("Category", selection: $categoryFilter) {
                Text("All categories").tag(UUID?.none)
                ForEach(store.orderedCategories) { Text(store.categoryLabel($0.id) ?? $0.name).tag(Optional($0.id)) }
            }
            .frame(width: 210)
        }
    }

    // MARK: Select and delete

    private var selectionBar: some View {
        HStack(spacing: 12) {
            Image(systemName: "checkmark.circle.fill").foregroundStyle(selection.count > 0 ? Color.red : Color.secondary)
            Text(selection.count == 0 ? "Click the cards to select them" : "\(selection.count) selected").font(.callout.weight(.semibold))
            Spacer()
            Button("Select all this week") { selectAllThisWeek() }
            Button("Clear") { selection.clear() }.disabled(selection.count == 0)
            Button(role: .destructive) { askDelete = true } label: { Label("Delete…", systemImage: "trash") }
                .buttonStyle(.borderedProminent).tint(.red).disabled(selection.count == 0)
            Button("Cancel") { withAnimation(.snappy) { selection.stop() } }
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(.softRegular))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.red.opacity(0.35)))
        .confirmationDialog(deleteTitle, isPresented: $askDelete, titleVisibility: .visible) {
            if selection.occurrences.isEmpty {
                Button("Delete \(selection.count) task\(selection.count == 1 ? "" : "s")", role: .destructive) { performDelete(futureWeeks: false) }
            } else {
                Button("Only this week", role: .destructive) { performDelete(futureWeeks: false) }
                Button("This week and all coming weeks", role: .destructive) { performDelete(futureWeeks: true) }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            if selection.occurrences.isEmpty { Text("They are removed for good.") }
            else { Text("\(selection.occurrences.count) weekly to-do\(selection.occurrences.count == 1 ? "" : "s") repeat every week. “Only this week” removes just these days and keeps them in the other weeks. “This week and all coming weeks” stops them from here on; the weeks before stay as they were." + (selection.tasks.isEmpty ? "" : " The \(selection.tasks.count) one-off task\(selection.tasks.count == 1 ? "" : "s") are removed for good.")) }
        }
    }

    private var deleteTitle: String {
        selection.occurrences.isEmpty ? "Delete the selected tasks?" : "Delete the selected to-dos in the coming weeks too?"
    }

    private func selectAllThisWeek() {
        let week = Cal.persian.dateInterval(of: .weekOfYear, for: anchor)!
        for d in Cal.persian.days(in: week) {
            for r in scheduleTodos(on: d) where !r.isMovedAway { selection.add(entry: r.entry.id, day: d) }
            for t in tasks(on: d) { selection.add(task: t.id) }
        }
    }

    private func performDelete(futureWeeks: Bool) {
        withAnimation(.snappy) {
            for t in selection.tasks { store.deleteTask(t) }
            for (_, o) in selection.occurrences {
                if futureWeeks { store.endEntry(o.entry, fromWeekOf: o.day) } else { store.deleteOccurrence(o.entry, on: o.day) }
            }
            selection.stop()
        }
    }

    private func periodTitle(_ k: CalendarKind) -> String {
        if mode == .day { return Fmt.fullDate(anchor, k) }
        let week = Cal.persian.dateInterval(of: .weekOfYear, for: anchor)!
        let last = week.end.addingTimeInterval(-1)
        return "\(Fmt.date(week.start, "MMM d", k)) – \(Fmt.date(last, "MMM d, y", k))"
    }

    private func shift(_ delta: Int) {
        let days = mode == .day ? delta : delta * 7
        withAnimation(.easeInOut(duration: 0.2)) {
            anchor = Cal.persian.date(byAdding: .day, value: days, to: anchor) ?? anchor
        }
    }

    // MARK: Filtering helpers

    private func matches(_ task: TaskItem) -> Bool {
        if let categoryFilter, !store.isInside(task.categoryID, categoryFilter) { return false }
        if !search.isEmpty {
            return task.title.localizedCaseInsensitiveContains(search) || task.notes.localizedCaseInsensitiveContains(search)
        }
        return true
    }

    private func matches(_ row: ScheduleTodoRow) -> Bool {
        if let categoryFilter, !store.isInside(row.entry.categoryID, categoryFilter) { return false }
        if !search.isEmpty {
            return row.entry.text.localizedCaseInsensitiveContains(search)
                || (store.categoryLabel(row.entry.categoryID)?.localizedCaseInsensitiveContains(search) ?? false)
        }
        return true
    }

    private func scheduleTodos(on day: Date) -> [ScheduleTodoRow] {
        store.scheduleRows(on: day, kinds: [.todo], includeMoved: true).filter(matches)
    }

    private func tasks(on day: Date) -> [TaskItem] {
        store.tasks(on: day).filter(matches)
    }

    private var inbox: [TaskItem] {
        store.tasks.filter { $0.dueDate == nil && !$0.isDone && !$0.isSkipped && matches($0) }
            .sorted { $0.createdAt < $1.createdAt }
    }

    /// Typing a title and pressing Return on a day asks whether it repeats before anything is created
    private func askNew(_ title: String, on day: Date) {
        let t = title.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty else { return }
        newTodo = NewTodo(title: t, day: day)
    }

    private func addTask(_ title: String, on day: Date?) {
        store.upsertTask(TaskItem(title: title, categoryID: categoryFilter,
                                  dueDate: day.map { Cal.persian.startOfDay(for: $0) }))
    }

    // MARK: Day

    private var dayView: some View {
        let rows = scheduleTodos(on: anchor)
        let items = tasks(on: anchor)
        let all = rows.count + items.count
        let done = rows.filter(\.isDone).count + items.filter(\.isDone).count
        let skipped = rows.filter(\.isSkipped).count + items.filter(\.isSkipped).count
        let fixed = store.scheduleRows(on: anchor, kinds: [.fixed])

        return ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 16) {
                    ZStack {
                        ProgressRing(progress: all > 0 ? Double(done) / Double(all) : 0, lineWidth: 6)
                        Text("\(done)/\(all)").font(.caption.weight(.semibold).monospacedDigit())
                    }
                    .frame(width: 48, height: 48)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(Cal.persian.isDateInToday(anchor) ? "Today" : Fmt.date(anchor, "EEEE", .gregorian))
                            .font(.title2.weight(.bold))
                        Text(all == 0 ? "Nothing planned" : "\(all - done - skipped) left · \(done) done" + (skipped > 0 ? " · \(skipped) skipped" : ""))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    if !fixed.isEmpty {
                        HStack(spacing: 6) {
                            Image(systemName: "pin.fill").rotationEffect(.degrees(45))
                            Text(fixed.map { "\($0.entry.title) \($0.slot.title)" }.joined(separator: "  ·  "))
                                .lineLimit(1)
                        }
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .help("Fixed classes on this day")
                    }
                }

                QuickAddField(placeholder: "Add a task for this day and press Enter…") { askNew($0, on: anchor) }

                Card(title: "From your weekly schedule", systemImage: "tablecells") {
                    if rows.isEmpty {
                        Text("No schedule to-dos on this day.").foregroundStyle(.secondary).font(.callout)
                    }
                    ForEach(rows) { row in
                        if row.isMovedAway { MovedAwayCard(row: row) } else { ScheduleTaskRow(row: row) }
                        if row.id != rows.last?.id { Divider() }
                    }
                }

                Card(title: "Tasks", systemImage: "tray.full") {
                    if items.isEmpty {
                        Text("No one-off tasks on this day.").foregroundStyle(.secondary).font(.callout)
                    }
                    ForEach(items) { task in
                        TaskRow(task: task) { editing = task }
                        if task.id != items.last?.id { Divider() }
                    }
                }

                if !inbox.isEmpty {
                    Card(title: "No date", systemImage: "tray") {
                        ForEach(inbox) { task in
                            HStack {
                                TaskRow(task: task) { editing = task }
                                Button("Move Here") { withAnimation { store.moveTask(task.id, to: anchor) } }
                                    .controlSize(.small)
                            }
                        }
                    }
                }
            }
        }
    }

    // MARK: Week

    private var weekView: some View {
        let week = Cal.persian.dateInterval(of: .weekOfYear, for: anchor)!
        let days = Cal.persian.days(in: week)

        let cols = days.map { ($0, scheduleTodos(on: $0), tasks(on: $0)) }
        let accent = store.settings.template.style.accent
        let kind = store.settings.primaryCalendar

        return VStack(spacing: 12) {
            ZStack(alignment: .top) {
                ScrollView {
                    VStack(spacing: 0) {
                        // room for the day headers, which float above and shrink as you scroll
                        Color.clear.frame(height: DayHeader.fullHeight + 8)
                        HStack(alignment: .top, spacing: 10) {
                            ForEach(cols, id: \.0) { day, rows, tasksOfDay in
                                DayColumn(day: day,
                                          rows: rows,
                                          tasks: tasksOfDay,
                                          onAdd: { askNew($0, on: day) },
                                          onEdit: { editing = $0 },
                                          onOpenDay: { anchor = day; mode = .day })
                            }
                        }
                    }
                    .padding(.bottom, 4)
                    .environment(\.weekOver, (days.last ?? Date()) < Cal.persian.startOfDay(for: Date()))
                    .background(ScrollOffsetReader { off in
                        // the headers shrink exactly as fast as the content scrolls: no jump, no layout change in the scroll view
                        let p = min(1, max(0, off / (DayHeader.fullHeight - DayHeader.compactHeight)))
                        if abs(p - board.progress) > 0.004 { board.progress = p }
                    })
                }
                HStack(alignment: .top, spacing: 10) {
                    ForEach(cols, id: \.0) { day, rows, tasksOfDay in
                        let live = rows.filter { !$0.isMovedAway }
                        let plan = dayStudyPlan(store, rows: rows, tasks: tasksOfDay, day: day)
                        DayHeader(day: day, isToday: Cal.persian.isDateInToday(day), accent: accent, kind: kind,
                                  total: live.count + tasksOfDay.count, done: live.filter(\.isDone).count + tasksOfDay.filter(\.isDone).count,
                                  needTotal: plan.need, gotTotal: plan.got, leftTotal: max(0, plan.need - plan.got),
                                  studied: store.studyTime(on: day), onOpen: { anchor = day; mode = .day })
                            .frame(maxWidth: .infinity)
                    }
                }
            }
            .environment(board)

            LeftoversBar(days: days, scheduleTodos: { scheduleTodos(on: $0) }, tasks: { tasks(on: $0) }, onEdit: { editing = $0 })

            if !inbox.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Button { withAnimation(.snappy) { noDateOpen.toggle() } } label: {
                        HStack(spacing: 6) {
                            Image(systemName: noDateOpen ? "chevron.down" : "chevron.right").font(.caption.weight(.bold))
                            Label("No date — drag a task onto a day", systemImage: "tray")
                                .font(.caption.weight(.semibold))
                            Text("\(inbox.count)").font(.caption2.weight(.heavy)).padding(.horizontal, 6).padding(.vertical, 1)
                                .background(Capsule().fill(.secondary.opacity(0.3)))
                            Spacer()
                        }
                        .foregroundStyle(.secondary)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    if noDateOpen {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 180, maximum: 240), spacing: 8)],
                                  alignment: .leading, spacing: 8) {
                            ForEach(inbox) { task in
                                BoardTaskCard(task: task) { editing = task }
                            }
                        }
                    }
                }
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 12).fill(.quaternary.opacity(0.4)))
                .dropDestination(for: String.self) { items, _ in
                    DragPayload.drop(items, on: nil, store: store)
                }
            }
        }
    }

    // MARK: List

    private var filtered: [TaskItem] {
        let cal = Cal.persian
        let todayStart = cal.startOfDay(for: Date())
        let tomorrow = cal.date(byAdding: .day, value: 1, to: todayStart)!

        let list = store.tasks.filter { t in
            guard matches(t) else { return false }
            switch filter {
            case .today: return t.dueDate.map { $0 >= todayStart && $0 < tomorrow } ?? false
            case .upcoming: return !t.isDone && !t.isSkipped && (t.dueDate.map { $0 >= tomorrow } ?? false)
            case .inbox: return !t.isDone && !t.isSkipped && t.dueDate == nil
            case .all: return !t.isDone && !t.isSkipped
            case .done: return t.isDone
            case .skipped: return t.isSkipped
            }
        }
        if filter == .done {
            return list.sorted { ($0.completedAt ?? .distantPast) > ($1.completedAt ?? .distantPast) }
        }
        return list.sorted { a, b in
            let da = a.dueDate ?? .distantFuture, db = b.dueDate ?? .distantFuture
            if !cal.isDate(da, inSameDayAs: db) { return da < db }
            return AppStore.dayOrder(a, b)
        }
    }

    /// This week's To-do cells from the weekly schedule, filtered like the tasks
    private var scheduleRows: [ScheduleTodoRow] {
        let todayStart = Cal.persian.startOfDay(for: Date())
        return store.scheduleTodoRows().filter { r in
            guard matches(r) else { return false }
            switch filter {
            case .today: return Cal.persian.isDate(r.date, inSameDayAs: todayStart)
            case .upcoming: return !r.isDone && !r.isSkipped && r.date > todayStart
            case .inbox: return false
            case .all: return !r.isDone && !r.isSkipped
            case .done: return r.isDone
            case .skipped: return r.isSkipped
            }
        }
    }

    private var listView: some View {
        let items = filtered
        let rows = scheduleRows
        return VStack(spacing: 12) {
            if filter != .done {
                QuickAddField { title in
                    addTask(title, on: filter == .today ? Date() : nil)
                }
            }
            if items.isEmpty && rows.isEmpty {
                ContentUnavailableView("Nothing here", systemImage: "checklist",
                                       description: Text("Add a task with the field above or the + button, or mark cells as To-do in the weekly schedule."))
                    .frame(maxHeight: .infinity)
            } else {
                List {
                    if !rows.isEmpty {
                        Section {
                            ForEach(rows) { ScheduleTaskRow(row: $0) }
                        } header: {
                            Label("Weekly schedule · this week", systemImage: "tablecells")
                        }
                    }
                    if !items.isEmpty {
                        Section {
                            ForEach(items) { task in
                                TaskRow(task: task, showDate: true) { editing = task }
                            }
                        } header: {
                            Label("Tasks", systemImage: "tray.full")
                        }
                    }
                }
                .listStyle(.inset)
                .scrollContentBackground(.hidden)
            }
        }
    }
}

/// "EVEN WEEK" / "ODD WEEK" capsule
struct ParityBadge: View {
    let parity: WeekParity
    @Environment(AppStore.self) private var store

    var body: some View {
        let color = parity == .even ? store.settings.template.style.accent : Color.orange
        Text(parity == .even ? "EVEN WEEK" : "ODD WEEK")
            .font(.system(size: 10, weight: .heavy))
            .tracking(1.2)
            .foregroundStyle(.white)
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .background(Capsule().fill(color.gradient))
    }
}

// MARK: - Week board

/// One day of the week board: its schedule to-dos and tasks, plus an add field. Tasks can be dropped here.
struct DayColumn: View {
    let day: Date
    let rows: [ScheduleTodoRow]
    let tasks: [TaskItem]
    var onAdd: (String) -> Void
    var onEdit: (TaskItem) -> Void
    var onOpenDay: () -> Void

    @Environment(AppStore.self) private var store
    @State private var newTitle = ""
    @State private var isTargeted = false

    private var addField: some View {
            HStack(spacing: 4) {
                Image(systemName: "plus").font(.caption.weight(.bold)).foregroundStyle(.secondary)
                TextField("Add", text: $newTitle)
                    .textFieldStyle(.plain)
                    .font(.callout)
                    .onSubmit {
                        let t = newTitle.trimmingCharacters(in: .whitespaces)
                        guard !t.isEmpty else { return }
                        onAdd(t)
                        newTitle = ""
                    }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.primary.opacity(0.1), style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
    }

    var body: some View {
        let accent = store.settings.template.style.accent

        VStack(alignment: .leading, spacing: 8) {
            ForEach(rows) { r in
                if r.isMovedAway { MovedAwayCard(row: r) } else { BoardScheduleCard(row: r) }
            }
            ForEach(tasks) { task in
                BoardTaskCard(task: task) { onEdit(task) }
            }
            addField
            Spacer(minLength: 0)
        }
        .padding(8)
        .frame(maxWidth: .infinity, minHeight: 420, alignment: .top)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(isTargeted ? accent.opacity(0.12) : Color.softCard.opacity(0.6))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(isTargeted ? accent : Color.primary.opacity(0.06), lineWidth: isTargeted ? 2 : 1)
        )
        .dropDestination(for: String.self) { items, _ in
            DragPayload.drop(items, on: day, store: store)
        } isTargeted: { isTargeted = $0 }
        .contextMenu {
            Button("Paste Here") { withAnimation { store.pasteAsTask(on: day) } }.disabled(!store.hasTodoClip)
        }
    }
}


/// The study time of a day: what its to-dos need and how much of it is already studied (each to-do counts at most what it needs)
@MainActor func dayStudyPlan(_ store: AppStore, rows: [ScheduleTodoRow], tasks: [TaskItem], day: Date) -> (need: Double, got: Double) {
    var need = 0.0, got = 0.0
    for r in rows where !r.isSkipped {
        if r.isMovedAway {
            // moved to another day: what was studied here stays here; the rest is needed on the new day
            let done = store.studiedSeconds(for: .schedule(r.entry.id), on: r.date)
            need += done; got += done
            continue
        }
        if let m = r.entry.minutes {
            let n = Double(m * 60)
            need += n; got += min(n, store.studiedSeconds(for: .schedule(r.entry.id), on: r.date))
        }
    }
    for t in tasks where !t.isSkipped {
        if let m = t.needMinutes {
            let n = Double(m * 60)
            need += n; got += min(n, store.studiedSeconds(for: .task(t.id), on: day))
        }
    }
    return (need, got)
}

/// The top of a day column. A view of its own, so that switching between the big and the one-line form while scrolling
/// only redraws the headers and not the whole board.
struct DayHeader: View {
    let day: Date
    let isToday: Bool
    let accent: Color
    let kind: CalendarKind
    let total: Int
    let done: Int
    let needTotal: Double
    let gotTotal: Double
    let leftTotal: Double
    let studied: TimeInterval
    let onOpen: () -> Void
    @Environment(BoardScroll.self) private var board

    /// Heights of the header: full (all details) and one line
    static let fullHeight: CGFloat = 112
    static let compactHeight: CGFloat = 36

    var body: some View {
        let p = board.progress
        let h = Self.fullHeight - (Self.fullHeight - Self.compactHeight) * p
        Button(action: onOpen) {
            ZStack(alignment: .top) {
                ZStack {
                    RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.softCard)
                    RoundedRectangle(cornerRadius: 10, style: .continuous).fill(isToday ? AnyShapeStyle(accent.gradient) : AnyShapeStyle(Color.primary.opacity(0.05)))
                }
                // all the details, fading out as the header shrinks
                fullContent
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                    .opacity(max(0, 1 - p * 1.8))
                // the one-line form, fading in
                compactContent
                    .padding(.horizontal, 10).padding(.vertical, 6)
                    .frame(maxWidth: .infinity, alignment: .top)
                    .opacity(max(0, (p - 0.45) / 0.55))
            }
            .frame(height: h, alignment: .top)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Open this day")
    }

    private var compactContent: some View {
                VStack(spacing: 3) {
                    HStack(spacing: 6) {
                        Text(Cal.weekdayShort[Cal.weekdayIndex(day)].uppercased()).font(.caption.weight(.heavy)).tracking(1).lineLimit(1).fixedSize()
                            .foregroundStyle(isToday ? Color.white : (Cal.isFriday(day) ? Color.red : Color.secondary))
                        Text(Fmt.date(day, "MMM d", kind)).font(.callout.weight(.bold)).foregroundStyle(isToday ? Color.white : Color.primary).lineLimit(1).fixedSize()
                        Spacer(minLength: 2)
                        Text(needTotal > 0 ? (leftTotal == 0 ? "✓" : Fmt.duration(leftTotal)) : (total > 0 ? "\(done)/\(total)" : ""))
                            .font(.system(size: 10, weight: .bold)).monospacedDigit().lineLimit(1)
                            .foregroundStyle(needTotal > 0 && leftTotal == 0 ? Color.green : (isToday ? Color.white.opacity(0.9) : Color.orange))
                    }
                    GeometryReader { geo in
                        Capsule().fill((isToday ? Color.white : accent).opacity(0.2))
                            .overlay(alignment: .leading) {
                                Capsule().fill(isToday ? Color.white : accent)
                                    .frame(width: geo.size.width * (needTotal > 0 ? min(1, gotTotal / needTotal) : (total > 0 ? Double(done) / Double(total) : 0)))
                            }
                    }
                    .frame(height: 3)
                }
    }

    private var fullContent: some View {
                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Text(Cal.weekdayShort[Cal.weekdayIndex(day)].uppercased())
                            .font(.caption.weight(.heavy))
                            .tracking(1)
                            .foregroundStyle(isToday ? Color.white : (Cal.isFriday(day) ? Color.red : Color.secondary))
                        Spacer()
                        if total > 0 {
                            Text("\(done)/\(total)")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(isToday ? Color.white.opacity(0.85) : Color.secondary)
                        }
                    }
                    Text(Fmt.date(day, "MMM d", kind))
                        .font(.title3.weight(.bold))
                        .foregroundStyle(isToday ? Color.white : Color.primary)
                    Text(Fmt.date(day, "MMM d", kind.other))
                        .font(.caption2)
                        .foregroundStyle(isToday ? Color.white.opacity(0.8) : Color.secondary)
                    if needTotal > 0 {
                        // study-time bar for the day, with how much is studied, needed and left
                        GeometryReader { geo in
                            Capsule().fill((isToday ? Color.white : accent).opacity(0.2))
                                .overlay(alignment: .leading) {
                                    Capsule().fill(leftTotal == 0 ? Color.green : (isToday ? Color.white : accent))
                                        .frame(width: geo.size.width * min(1, gotTotal / needTotal))
                                }
                        }
                        .frame(height: 6)
                        .padding(.top, 4)
                        Text("\(Fmt.duration(max(gotTotal, studied))) of \(Fmt.duration(needTotal))")
                            .font(.system(size: 10, weight: .semibold)).monospacedDigit()
                            .foregroundStyle(isToday ? Color.white.opacity(0.9) : Color.secondary)
                        Text(leftTotal == 0 ? "All studied ✓" : "\(Fmt.duration(leftTotal)) left")
                            .font(.system(size: 10, weight: .bold)).monospacedDigit()
                            .foregroundStyle(leftTotal == 0 ? Color.green : (isToday ? Color.white : Color.orange))
                    } else if total > 0 {
                        GeometryReader { geo in
                            Capsule().fill((isToday ? Color.white : accent).opacity(0.2))
                                .overlay(alignment: .leading) {
                                    Capsule().fill(isToday ? Color.white : accent)
                                        .frame(width: geo.size.width * Double(done) / Double(total))
                                }
                        }
                        .frame(height: 3)
                        .padding(.top, 3)
                    }
                }
    }
}

/// Compact card for a schedule to-do on the week board
struct BoardScheduleCard: View {
    let row: ScheduleTodoRow
    @Environment(AppStore.self) private var store
    @Environment(TimerEngine.self) private var timer
    @Environment(Router.self) private var router
    @State private var hovering = false
    @State private var editing = false

    var body: some View {
        let e = row.entry
        let category = store.category(e.categoryID)
        let color = store.color(of: e) ?? category?.color ?? .accentColor

        BoardCard(color: color, isDone: row.isDone, isSkipped: row.isSkipped, hovering: hovering,
                  toggle: { store.tapStatus(.schedule(e.id), on: row.date) },
                  playHelp: timer.isActive ? "A timer is running — open it" : "Study in the timer",
                  play: row.isDone || row.isSkipped ? nil : {
                      if !timer.isActive { timer.studyNow(.schedule(e.id)) }
                      router.selection = .timer
                  },
                  progress: e.minutes.map { (store.studiedSeconds(for: .schedule(e.id), on: row.date), $0) }) {
            Text(e.title).strikethrough(row.isDone || row.isSkipped)
        } meta: {
            Text(row.slot.title).monospacedDigit()
            if let badge = e.recurrence.badge { Text(badge).fontWeight(.heavy) }
            else if let category { Text(store.categoryLabel(category.id) ?? category.name) }
        }
        .onHover { hovering = $0 }
        .draggable(DragPayload.occurrence(e.id, row.date)) {
            Label(e.title, systemImage: "arrow.right")
                .padding(8)
                .background(RoundedRectangle(cornerRadius: 8).fill(.softRegular))
        }
        .help("Drag to another day to move just this day's session")
        .boardSelectable(.occurrence(e.id, row.date))
        .sheet(isPresented: $editing) { ScheduleEntryEditor(entryID: e.id, day: row.date) }
        .contextMenu {
            Button("Edit…") { editing = true }
            Divider()
            StatusMenuItems(ref: .schedule(e.id), day: row.date)
            MoveToMenu(from: row.date) { day in withAnimation { store.moveOccurrence(e.id, from: row.date, to: day) } }
            Button("Study Now") { timer.studyNow(.schedule(e.id)); router.selection = .timer }
                .disabled(timer.isActive)
            Button("Copy") { store.copyEntry(e.id) }
            Button("Show in Weekly Schedule") { router.selection = .schedule }
        }
    }
}

/// Compact, draggable card for a one-off task on the week board
struct BoardTaskCard: View {
    let task: TaskItem
    var onEdit: () -> Void
    @Environment(AppStore.self) private var store
    @Environment(TimerEngine.self) private var timer
    @Environment(Router.self) private var router
    @State private var hovering = false

    var body: some View {
        let category = store.category(task.categoryID)

        BoardCard(color: category?.color ?? .gray, isDone: task.isDone, isSkipped: task.isSkipped, hovering: hovering,
                  toggle: { store.tapStatus(.task(task.id), on: task.dueDate ?? Date()) },
                  edit: onEdit,
                  playHelp: timer.isActive ? "A timer is running — open it" : "Study in the timer",
                  play: task.isDone || task.isSkipped ? nil : {
                      if !timer.isActive { timer.studyNow(.task(task.id)) }
                      router.selection = .timer
                  },
                  progress: task.needMinutes.map { (store.studiedSeconds(for: .task(task.id), on: Date()), $0) },
                  note: task.carryDay.map { ("Moved from " + Fmt.date($0, "EEE MMM d", store.settings.primaryCalendar), "arrow.uturn.left") }) {
            Text(task.title).strikethrough(task.isDone || task.isSkipped)
        } meta: {
            if task.hasTime, let d = task.dueDate { Label(Fmt.time(d), systemImage: "clock") }
            if let category { Text(store.categoryLabel(category.id) ?? category.name) }
            if task.priority == .high { Image(systemName: "flag.fill").foregroundStyle(.red) }
        }
        .onHover { hovering = $0 }
        .boardSelectable(.task(task.id))
        .draggable(DragPayload.task(task.id)) {
            Text(task.title)
                .padding(8)
                .background(RoundedRectangle(cornerRadius: 8).fill(.softRegular))
        }
        .contextMenu {
            Button("Edit", action: onEdit)
            Button("Copy") { store.copyTask(task.id) }
            StatusMenuItems(ref: .task(task.id), day: task.dueDate ?? Date())
            MoveToMenu(from: task.dueDate ?? Date()) { day in withAnimation { store.moveTask(task.id, to: day) } }
            Divider()
            Button("Delete", role: .destructive) { store.deleteTask(task.id) }
        }
    }
}

/// True while the week board is scrolled down: the day headers shrink to one line and stay on top
/// How far the week board is scrolled, as 0 (top: big day headers) … 1 (one-line headers)
@Observable final class BoardScroll { var progress: CGFloat = 0 }
/// Tells how far the scroll view around it is scrolled (watches its AppKit clip view)
private struct ScrollOffsetReader: NSViewRepresentable {
    let onChange: (CGFloat) -> Void
    func makeNSView(context: Context) -> NSView {
        let v = Hook()
        v.onAttach = { [weak v, weak c = context.coordinator] in if let v, let c { c.attach(to: v) } }
        return v
    }
    /// Reports when it is placed in a window, which is when the scroll view around it can be found
    final class Hook: NSView {
        var onAttach: (() -> Void)?
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            DispatchQueue.main.async { [weak self] in self?.onAttach?() }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in self?.onAttach?() }
        }
    }
    func updateNSView(_ nsView: NSView, context: Context) { context.coordinator.onChange = onChange; if context.coordinator.observed == nil { context.coordinator.attach(to: nsView) } }
    func makeCoordinator() -> Coordinator { Coordinator(onChange) }
    final class Coordinator: NSObject {
        var onChange: (CGFloat) -> Void
        weak var observed: NSClipView?
        init(_ f: @escaping (CGFloat) -> Void) { onChange = f }
        func attach(to v: NSView) {
            guard observed == nil, let clip = v.enclosingScrollView?.contentView else { return }
            observed = clip
            clip.postsBoundsChangedNotifications = true
            NotificationCenter.default.addObserver(self, selector: #selector(changed), name: NSView.boundsDidChangeNotification, object: clip)
        }
        @objc func changed() { if let c = observed { onChange(c.bounds.origin.y) } }
        deinit { NotificationCenter.default.removeObserver(self) }
    }
}

/// Shared look of the week-board cards
private struct WeekOverKey: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues { var weekOver: Bool { get { self[WeekOverKey.self] } set { self[WeekOverKey.self] = newValue } } }

struct BoardCard<Title: View, Meta: View>: View {
    /// The week is over: what was not done is shown in red as missed
    @Environment(\.weekOver) private var weekOver
    private var missed: Bool { weekOver && !isDone && !isSkipped }

    let color: Color
    let isDone: Bool
    var isSkipped = false
    let hovering: Bool
    var toggle: () -> Void
    var edit: (() -> Void)? = nil
    var playHelp = "Study in the timer"
    var play: (() -> Void)?
    var progress: (studied: TimeInterval, needed: Int)? = nil
    /// A line of its own under the details (e.g. "from Sat 7"), so it is never squeezed out
    var note: (text: String, icon: String)? = nil
    @ViewBuilder var title: Title
    @ViewBuilder var meta: Meta

    var body: some View {
        HStack(alignment: .top, spacing: 7) {
            Button(action: { withAnimation { toggle() } }) {
                StatusIcon(done: isDone, skipped: isSkipped)
            }
            .buttonStyle(.plain)
            .padding(.top, 1)

            VStack(alignment: .leading, spacing: 3) {
                title
                    .font(.callout.weight(.medium))
                    .lineLimit(3)
                    .foregroundStyle(isDone || isSkipped ? .secondary : .primary)
                HStack(spacing: 6) { meta }
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                if let note { Label(note.text, systemImage: note.icon).font(.caption2.weight(.bold)).foregroundStyle(.orange).lineLimit(2) }
                if let progress { NeedProgress(studied: progress.studied, needed: progress.needed) }
                if missed { Label("Not done", systemImage: "xmark.circle.fill").font(.caption2.weight(.bold)).foregroundStyle(.red) }
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 7)
        .padding(.horizontal, 8)
        // (no blurred shadow and no whole-card opacity: with fifty cards on the board both are redrawn off-screen at every scroll step)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(missed ? Color.red.opacity(0.16) : Color.softCard.opacity(isDone || isSkipped ? 0.7 : 1))
        )
        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(missed ? Color.red.opacity(0.5) : Color.primary.opacity(hovering ? 0.16 : 0.07), lineWidth: 1))
        .overlay(alignment: .leading) {
            UnevenRoundedRectangle(topLeadingRadius: 9, bottomLeadingRadius: 9)
                .fill((missed ? Color.red : color).opacity(isDone || isSkipped ? 0.7 : 1))
                .frame(width: 4)
        }
        // edit / play float over the card's corner, so showing them never re-wraps the text
        .overlay(alignment: .topTrailing) {
            if hovering, edit != nil || play != nil {
                HStack(spacing: 4) {
                    if let edit {
                        Button(action: edit) { Image(systemName: "pencil.circle") .font(.title3) }
                            .buttonStyle(.plain).foregroundStyle(.secondary).help("Edit")
                    }
                    if let play {
                        Button(action: play) { Image(systemName: "play.circle.fill").font(.title3) }
                            .buttonStyle(.plain).foregroundStyle(Color.accentColor).help(playHelp)
                    }
                }
                .padding(3)
                .background(Capsule().fill(Color.softCard))
                .padding(4)
            }
        }
        .contentShape(Rectangle())
    }
}

struct TaskEditor: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var task: TaskItem
    @State private var hasDate: Bool
    private let isNew: Bool

    init(task: TaskItem) {
        _task = State(initialValue: task)
        _hasDate = State(initialValue: task.dueDate != nil)
        isNew = task.title.isEmpty
    }

    private var kind: CalendarKind { store.settings.primaryCalendar }

    private var dateBinding: Binding<Date> {
        Binding(get: { task.dueDate ?? Cal.persian.startOfDay(for: Date()) },
                set: { task.dueDate = $0 })
    }

    var body: some View {
        VStack(spacing: 0) {
            Form {
                TextField("Title", text: $task.title)
                Picker("Category", selection: $task.categoryID) {
                    Text("None").tag(UUID?.none)
                    ForEach(store.orderedCategories) { Text(store.categoryLabel($0.id) ?? $0.name).tag(Optional($0.id)) }
                }
                Picker("Priority", selection: $task.priority) {
                    ForEach(Priority.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)

                Section {
                    Toggle("Has date", isOn: $hasDate)
                    if hasDate {
                        DatePicker("Date", selection: dateBinding, displayedComponents: .date)
                        LabeledContent("\(kind.other.title) date",
                                       value: Fmt.fullDate(dateBinding.wrappedValue, kind.other))
                        Toggle("Specific time", isOn: $task.hasTime)
                        if task.hasTime {
                            DatePicker("Time", selection: dateBinding, displayedComponents: .hourAndMinute)
                        }
                    }
                }

                Toggle("Time needed", isOn: Binding(get: { task.needMinutes != nil },
                                                    set: { on in task.needMinutes = on ? task.estimatedMinutes : nil }))
                if let m = task.needMinutes {
                    Stepper(value: Binding(get: { m }, set: { task.needMinutes = $0; task.estimatedMinutes = $0 }), in: 5...720, step: 5) {
                        LabeledContent("Study time", value: Fmt.duration(TimeInterval(m * 60)))
                    }
                    Text("In the Pomodoro this task sets the focus length by itself, and a bar shows how much of it is done.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                TextField("Notes", text: $task.notes, axis: .vertical)
                    .lineLimit(3...6)
            }
            .formStyle(.grouped)

            HStack {
                if !isNew {
                    Button("Delete", role: .destructive) {
                        store.deleteTask(task.id)
                        dismiss()
                    }
                }
                Spacer()
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Save") { save() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(task.title.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            .padding()
        }
        .frame(width: 480)
        .environment(\.calendar, kind.calendar)
        .onChange(of: hasDate) { _, on in
            if on, task.dueDate == nil { task.dueDate = Cal.persian.startOfDay(for: Date()) }
        }
    }

    private func save() {
        task.title = task.title.trimmingCharacters(in: .whitespaces)
        if !hasDate {
            task.dueDate = nil
            task.hasTime = false
        } else if !task.hasTime, let d = task.dueDate {
            task.dueDate = Cal.persian.startOfDay(for: d)
        }
        store.upsertTask(task)
        dismiss()
    }
}

/// A To-do cell from the weekly schedule, shown as a recurring task
struct ScheduleTaskRow: View {
    let row: ScheduleTodoRow
    @State private var editingEntry = false

    @Environment(AppStore.self) private var store
    @Environment(TimerEngine.self) private var timer
    @Environment(Router.self) private var router
    /// Not done, and its week is over: shown in red
    private var missedRow: Bool { !row.isDone && !row.isSkipped && Cal.weekIsOver(row.date) }

    var body: some View {
        let entry = row.entry
        let category = store.category(entry.categoryID)
        let isToday = Cal.persian.isDateInToday(row.date)

        HStack(spacing: 10) {
            Button {
                withAnimation { store.tapStatus(.schedule(entry.id), on: row.date) }
            } label: {
                StatusIcon(done: row.isDone, skipped: row.isSkipped).font(.title3)
            }
            .buttonStyle(.plain)

            RoundedRectangle(cornerRadius: 2)
                .fill(store.color(of: entry) ?? category?.color ?? .accentColor)
                .frame(width: 4, height: 30)

            VStack(alignment: .leading, spacing: 3) {
                Text(entry.text.replacingOccurrences(of: "\n", with: " · "))
                    .strikethrough(row.isDone || row.isSkipped)
                    .foregroundStyle(row.isDone || row.isSkipped ? .secondary : .primary)
                HStack(spacing: 8) {
                    CategoryChip(category: category)
                    Label(isToday ? "Today" : (entry.recurrence == .weekly ? "Every \(Cal.weekdayNames[entry.weekday])"
                                                                         : "\(Cal.weekdayNames[entry.weekday]) · \(entry.recurrence.title)"),
                          systemImage: entry.recurrence.icon)
                    Label(row.slot.title, systemImage: "clock")
                    Label(Fmt.date(row.date, "MMM d", store.settings.primaryCalendar), systemImage: "calendar")
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                if let m = entry.minutes { NeedProgress(studied: store.studiedSeconds(for: .schedule(entry.id), on: row.date), needed: m).frame(maxWidth: 260) }
                if missedRow { Label("Not done", systemImage: "xmark.circle.fill").font(.caption.weight(.bold)).foregroundStyle(.red) }
            }

            Spacer()

            Menu {
                Picker("Category", selection: Binding(
                    get: { entry.categoryID },
                    set: { id in store.updateEntry(entry.id) { $0.categoryID = id } }
                )) {
                    Text("No category").tag(UUID?.none)
                    ForEach(store.orderedCategories) { Text(store.categoryLabel($0.id) ?? $0.name).tag(Optional($0.id)) }
                }
                .pickerStyle(.inline)
            } label: {
                Image(systemName: category == nil ? "tag" : "tag.fill")
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("Set category")

            if row.isSkipped {
                Text("Skipped").font(.caption.weight(.semibold)).foregroundStyle(.orange)
            } else if !row.isDone {
                Button {
                    timer.studyNow(.schedule(entry.id))
                    router.selection = .timer
                } label: {
                    Image(systemName: "play.circle").font(.title3)
                }
                .buttonStyle(.plain)
                .foregroundStyle(Color.accentColor)
                .disabled(timer.isActive)
                .help("Study this in the timer")
            }
        }
        .padding(.vertical, 4)
        .padding(.horizontal, missedRow ? 8 : 0)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(missedRow ? Color.red.opacity(0.14) : .clear))
        .overlay(alignment: .leading) { if missedRow { RoundedRectangle(cornerRadius: 2).fill(Color.red).frame(width: 3).padding(.vertical, 3) } }
        .contentShape(Rectangle())
        .sheet(isPresented: $editingEntry) { ScheduleEntryEditor(entryID: entry.id, day: row.date) }
        .contextMenu {
            Button("Edit…") { editingEntry = true }
            Divider()
            StatusMenuItems(ref: .schedule(entry.id), day: row.date)
            Button("Show in Weekly Schedule") { router.selection = .schedule }
        }
    }
}

/// What gets dragged on the week board: a task, or one day's occurrence of a schedule to-do
enum DragPayload {
    static func task(_ id: UUID) -> String { "task:\(id.uuidString)" }
    static func occurrence(_ id: UUID, _ day: Date) -> String {
        "occ:\(id.uuidString)|\(Int(Cal.persian.startOfDay(for: day).timeIntervalSince1970))"
    }

    /// Handles a drop onto a day (nil = "No date")
    @MainActor
    static func drop(_ items: [String], on day: Date?, store: AppStore) -> Bool {
        var handled = false
        for item in items {
            if item.hasPrefix("occ:") {
                let parts = item.dropFirst(4).split(separator: "|")
                guard parts.count == 2, let id = UUID(uuidString: String(parts[0])),
                      let secs = TimeInterval(String(parts[1])) else { continue }
                withAnimation { store.moveOccurrence(id, from: Date(timeIntervalSince1970: secs), to: day) }
                handled = true
            } else {
                let raw = item.hasPrefix("task:") ? String(item.dropFirst(5)) : item
                guard let id = UUID(uuidString: raw) else { continue }
                withAnimation { store.moveTask(id, to: day) }
                handled = true
            }
        }
        return handled
    }
}

/// "Move to ▸" submenu: any day of the same week, the same day next week, or no date
struct MoveToMenu: View {
    let from: Date
    var onMove: (Date?) -> Void
    @Environment(AppStore.self) private var store

    var body: some View {
        let week = Cal.persian.dateInterval(of: .weekOfYear, for: from)!
        let days = Cal.persian.days(in: week)
        let kind = store.settings.primaryCalendar
        Menu("Move to") {
            ForEach(days, id: \.self) { day in
                Button("\(Cal.weekdayNames[Cal.weekdayIndex(day)]) · \(Fmt.date(day, "MMM d", kind))") { onMove(day) }
                    .disabled(Cal.persian.isDate(day, inSameDayAs: from))
            }
            Divider()
            if let next = Cal.persian.date(byAdding: .day, value: 7, to: from) {
                Button("Same Day Next Week · \(Fmt.date(next, "MMM d", kind))") { onMove(next) }
            }
            Button("No Date") { onMove(nil) }
        }
    }
}


/// Edits a to-do of the weekly schedule from the Tasks page: its text, category, day and time slot in the week, how often it repeats, study time and notes
struct ScheduleEntryEditor: View {
    let entryID: UUID
    /// The day it was opened from (decides which week "This week only" belongs to)
    let day: Date
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var categoryID: UUID?
    @State private var weekday = 0
    @State private var slotID = UUID()
    @State private var recurrence = Recurrence.weekly
    @State private var hasMinutes = false
    @State private var minutes = 30
    @State private var notes = ""
    @State private var loaded = false

    private var slots: [TimeSlot] { store.settings.timeSlots.sorted { $0.startMinute < $1.startMinute } }

    /// Another cell that this one would replace if saved here
    private var clash: ScheduleEntry? {
        slotID == TimeSlot.anytimeID ? nil : store.schedule.first { $0.id != entryID && $0.weekday == weekday && $0.slotID == slotID && Self.overlap($0.recurrence, recurrence) }
    }
    private static func overlap(_ a: Recurrence, _ b: Recurrence) -> Bool {
        // only two cells that repeat the same way fight for the cell (an every-week one can sit beside an even / odd / this-week one)
        a == b
    }

    var body: some View {
        VStack(spacing: 0) {
            Form {
                TextField("Title", text: $text, axis: .vertical).lineLimit(1...4)
                Picker("Category", selection: $categoryID) {
                    Text("None").tag(UUID?.none)
                    ForEach(store.orderedCategories) { Text(store.categoryLabel($0.id) ?? $0.name).tag(Optional($0.id)) }
                }
                Section("When in the week") {
                    Picker("Day", selection: $weekday) {
                        ForEach(0..<7, id: \.self) { Text(Cal.weekdayNames[$0]).tag($0) }
                    }
                    Picker("Time", selection: $slotID) {
                        Text("No specific time").tag(TimeSlot.anytimeID)
                        Divider()
                        ForEach(slots) { Text($0.title).tag($0.id) }
                    }
                    Picker("Repeats", selection: $recurrence) {
                        ForEach(Recurrence.allCases) { Text($0.title).tag($0) }
                    }
                    if let clash {
                        Label("This cell already has “\(clash.title)”. Saving replaces it.", systemImage: "exclamationmark.triangle.fill")
                            .font(.caption).foregroundStyle(.orange)
                    }
                }
                Section {
                    Toggle("Study time", isOn: $hasMinutes)
                    if hasMinutes {
                        Stepper(value: $minutes, in: 1...180) { LabeledContent("Pomodoro focus", value: "\(minutes) min") }
                    }
                }
                TextField("Notes", text: $notes, axis: .vertical).lineLimit(3...6)
            }
            .formStyle(.grouped)
            HStack {
                Button("Delete", role: .destructive) { store.deleteEntry(entryID); dismiss() }
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save") { save() }.keyboardShortcut(.defaultAction).disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .padding()
        }
        .frame(width: 480)
        .onAppear {
            guard !loaded, let e = store.entry(entryID) else { return }
            loaded = true
            text = e.text; categoryID = e.categoryID; weekday = e.weekday; slotID = e.slotID; recurrence = e.recurrence
            hasMinutes = e.minutes != nil; minutes = e.minutes ?? 30; notes = e.notes
        }
    }

    private func save() {
        if let clash { store.deleteEntry(clash.id) }
        store.updateEntry(entryID) {
            $0.text = text.trimmingCharacters(in: .whitespacesAndNewlines)
            $0.categoryID = categoryID
            $0.weekday = weekday
            $0.slotID = slotID
            $0.recurrence = recurrence
            $0.weekStart = recurrence == .once ? ($0.weekStart ?? Cal.weekStart(day)) : nil
            $0.minutes = hasMinutes ? minutes : nil
            $0.notes = notes
        }
        store.normalizeSchedule()
        dismiss()
    }
}


/// What was not finished on the days of this week that are already over. Drag a card onto any day to do it there (only that day's
/// session moves: the weekly cell keeps repeating in the next weeks), or press "Today".
struct LeftoversBar: View {
    let days: [Date]
    let scheduleTodos: (Date) -> [ScheduleTodoRow]
    let tasks: (Date) -> [TaskItem]
    let onEdit: (TaskItem) -> Void
    @Environment(AppStore.self) private var store
    @AppStorage("tasks.leftoversOpen") private var open = true

    var body: some View {
        let today = Cal.persian.startOfDay(for: Date())
        // a week that is already over has nothing left to save: what was not done shows in red on the board instead
        let weekIsOver = (days.last ?? today) < today
        let past = weekIsOver ? [] : days.filter { $0 < today }
        let rows = past.flatMap { scheduleTodos($0) }.filter { !$0.isDone && !$0.isSkipped }
        let loose = past.flatMap { tasks($0) }.filter { !$0.isDone && !$0.isSkipped }
        let count = rows.count + loose.count
        if count > 0 {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Button { withAnimation(.snappy) { open.toggle() } } label: {
                        HStack(spacing: 6) {
                            Image(systemName: open ? "chevron.down" : "chevron.right").font(.caption.weight(.bold))
                            Label("Left over this week", systemImage: "arrow.uturn.right.circle.fill")
                                .font(.callout.weight(.bold)).foregroundStyle(.orange)
                            Text("\(count)").font(.caption.weight(.heavy)).padding(.horizontal, 7).padding(.vertical, 1)
                                .background(Capsule().fill(.orange)).foregroundStyle(.white)
                        }
                    }
                    .buttonStyle(.plain)
                    Text("Drag one onto a day to do it there. The weekly plan itself does not change.").font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button("Move all to today") {
                        withAnimation {
                            for r in rows { store.moveOccurrence(r.entry.id, from: r.date, to: today) }
                            for t in loose { store.moveTask(t.id, to: today) }
                        }
                    }.controlSize(.small)
                }
                if open {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(rows) { r in scheduleChip(r, today: today) }
                            ForEach(loose) { t in taskChip(t, today: today) }
                        }
                        .padding(.vertical, 2)
                    }
                }
            }
            .padding(10)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.orange.opacity(0.10)))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.orange.opacity(0.35), lineWidth: 1))
        }
    }

    private func chip(color: Color, title: String, detail: String, done: @escaping () -> Void, today: @escaping () -> Void) -> some View {
        HStack(spacing: 8) {
            RoundedRectangle(cornerRadius: 2).fill(color).frame(width: 4, height: 34)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.callout.weight(.semibold)).lineLimit(1)
                Text(detail).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 4)
            Button(action: done) { Image(systemName: "checkmark.circle") }.buttonStyle(.plain).help("Mark as done")
            Button(action: today) { Text("Today").font(.caption2.weight(.bold)).padding(.horizontal, 7).padding(.vertical, 3)
                .background(Capsule().fill(Color.accentColor.opacity(0.25))) }.buttonStyle(.plain).help("Do it today")
        }
        .padding(.horizontal, 10).padding(.vertical, 7)
        .frame(width: 250)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.softCard))
    }

    private func scheduleChip(_ r: ScheduleTodoRow, today: Date) -> some View {
        let e = r.entry, kind = store.settings.primaryCalendar
        let color = store.color(of: e) ?? store.category(e.categoryID)?.color ?? .accentColor
        return chip(color: color, title: e.title, detail: "\(Cal.weekdayNames[Cal.weekdayIndex(r.date)]) \(Fmt.date(r.date, "MMM d", kind)) · \(r.slot.title)",
                    done: { withAnimation { store.tapStatus(.schedule(e.id), on: r.date) } },
                    today: { withAnimation { store.moveOccurrence(e.id, from: r.date, to: today) } })
            .draggable(DragPayload.occurrence(e.id, r.date)) {
                Label(e.title, systemImage: "arrow.right").padding(8).background(RoundedRectangle(cornerRadius: 8).fill(.softRegular))
            }
            .contextMenu {
                StatusMenuItems(ref: .schedule(e.id), day: r.date)
                MoveToMenu(from: r.date) { day in withAnimation { store.moveOccurrence(e.id, from: r.date, to: day) } }
            }
    }

    private func taskChip(_ t: TaskItem, today: Date) -> some View {
        let kind = store.settings.primaryCalendar
        let color = store.category(t.categoryID)?.color ?? .gray
        let due = t.dueDate ?? today
        return chip(color: color, title: t.title, detail: "\(Cal.weekdayNames[Cal.weekdayIndex(due)]) \(Fmt.date(due, "MMM d", kind))",
                    done: { withAnimation { store.tapStatus(.task(t.id), on: due) } },
                    today: { withAnimation { store.moveTask(t.id, to: today) } })
            .draggable(DragPayload.task(t.id)) {
                Label(t.title, systemImage: "arrow.right").padding(8).background(RoundedRectangle(cornerRadius: 8).fill(.softRegular))
            }
            .onTapGesture(count: 2) { onEdit(t) }
    }
}


struct NewTodo: Identifiable {
    let id = UUID()
    var title: String
    var day: Date
}

/// Asked after typing a task on a day: a one-off task, or a to-do that comes back on this weekday in the next weeks.
/// A weekly one is a normal cell of the weekly schedule (without a time, or in a time slot you pick); moving one of its days later
/// only moves that day, the weekly plan itself stays as it is.
struct NewTodoSheet: View {
    let todo: NewTodo
    let categoryID: UUID?
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    enum Repeat: String, CaseIterable, Identifiable {
        case once = "Just this once", weekly = "Every week", even = "Even weeks", odd = "Odd weeks"
        var id: String { rawValue }
    }
    @State private var title = ""
    @State private var rep = Repeat.once
    @State private var slotID: UUID = TimeSlot.anytimeID
    @State private var category: UUID?
    @State private var days: Set<Int> = []
    @State private var hasNeed = false
    @State private var need = 30
    @State private var loaded = false

    private var slots: [TimeSlot] { store.settings.timeSlots.sorted { $0.startMinute < $1.startMinute } }
    private var weekday: Int { Cal.weekdayIndex(todo.day) }
    private var recurrence: Recurrence { rep == .even ? .even : rep == .odd ? .odd : .weekly }
    /// Cells at the same time on the chosen days that this would replace
    private var clashes: [ScheduleEntry] {
        guard rep != .once, slotID != TimeSlot.anytimeID else { return [] }
        return store.schedule.filter { days.contains($0.weekday) && $0.slotID == slotID && $0.recurrence == recurrence }
    }

    var body: some View {
        VStack(spacing: 0) {
            Form {
                TextField("Task", text: $title)
                Picker("Does it repeat?", selection: $rep) {
                    ForEach(Repeat.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                if rep == .once {
                    Text("A normal task on \(Cal.weekdayNames[weekday]) \(Fmt.date(todo.day, "MMM d", store.settings.primaryCalendar)) only.")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                } else {
                    Picker("Time", selection: $slotID) {
                        Text("No specific time").tag(TimeSlot.anytimeID)
                        Divider()
                        ForEach(slots) { Text($0.title).tag($0.id) }
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 4) {
                            ForEach(0..<7, id: \.self) { d in
                                Button { if days.contains(d) { if days.count > 1 { days.remove(d) } } else { days.insert(d) } } label: {
                                    Text(Cal.weekdayShort[d]).font(.caption.weight(.bold)).frame(maxWidth: .infinity).padding(.vertical, 6)
                                        .background(RoundedRectangle(cornerRadius: 7).fill(days.contains(d) ? Color.accentColor : Color.primary.opacity(0.1)))
                                        .foregroundStyle(days.contains(d) ? Color.white : Color.primary)
                                }.buttonStyle(.plain)
                            }
                        }
                        HStack(spacing: 8) {
                            Button("Every day") { days = Set(0..<7) }.controlSize(.small)
                            Button("Without Friday") { days = Set(0..<6) }.controlSize(.small)
                            Button("Only this day") { days = [weekday] }.controlSize(.small)
                        }
                    }
                    Text("It will come back on the days above\(rep == .even ? ", in even weeks" : rep == .odd ? ", in odd weeks" : ", every week"). If you move or skip it on one day, only that day changes.")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    if !clashes.isEmpty {
                        Label("\(clashes.count == 1 ? "This time already has" : "These times already have") “\(clashes[0].title)”\(clashes.count > 1 ? " and \(clashes.count - 1) more" : ""). Adding replaces \(clashes.count == 1 ? "it" : "them").", systemImage: "exclamationmark.triangle.fill")
                            .font(.caption).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
                    }
                }
                Toggle("Time needed", isOn: $hasNeed)
                if hasNeed {
                    Stepper(value: $need, in: 5...720, step: 5) { LabeledContent("Study time", value: Fmt.duration(TimeInterval(need * 60))) }
                    Text("The Pomodoro takes this length when you pick the task, and a bar shows the progress.")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Picker("Category", selection: $category) {
                    Text("None").tag(UUID?.none)
                    ForEach(store.orderedCategories) { Text(store.categoryLabel($0.id) ?? $0.name).tag(Optional($0.id)) }
                }
            }
            .formStyle(.grouped)
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Add") { save() }.keyboardShortcut(.defaultAction).disabled(title.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            .padding()
        }
        .frame(width: 460, height: rep == .once ? (hasNeed ? 440 : 340) : (hasNeed ? 640 : 540))
        .onAppear { if !loaded { loaded = true; title = todo.title; category = categoryID; days = [weekday] } }
    }

    private func save() {
        let t = title.trimmingCharacters(in: .whitespaces)
        if rep == .once {
            var item = TaskItem(title: t, categoryID: category, dueDate: Cal.persian.startOfDay(for: todo.day))
            if hasNeed { item.needMinutes = need; item.estimatedMinutes = need }
            store.upsertTask(item)
        } else {
            for c in clashes { store.deleteEntry(c.id) }
            for d in days.sorted() {
                var e = ScheduleEntry(weekday: d, slotID: slotID, text: t, kind: .todo, categoryID: category, recurrence: recurrence)
                if hasNeed { e.minutes = need }
                store.schedule.append(e)
            }
            store.normalizeSchedule()
        }
        dismiss()
    }
}


/// A weekly to-do that was moved to another day: it stays on its own day with a mark, and the time studied here stays here
struct MovedAwayCard: View {
    let row: ScheduleTodoRow
    @Environment(AppStore.self) private var store

    var body: some View {
        let e = row.entry
        let studied = store.studiedSeconds(for: .schedule(e.id), on: row.date)
        let kind = store.settings.primaryCalendar
        HStack(alignment: .top, spacing: 7) {
            Image(systemName: "arrow.uturn.right.circle.fill").foregroundStyle(.orange).padding(.top, 1)
            VStack(alignment: .leading, spacing: 3) {
                Text(e.title).font(.callout.weight(.medium)).foregroundStyle(.secondary).lineLimit(3)
                Label(row.movedTo.map { "Moved to " + Fmt.date($0, "EEE MMM d", kind) } ?? "Moved (no day)", systemImage: "arrow.right")
                    .font(.caption2.weight(.bold)).foregroundStyle(.orange)
                Text(studied >= 60 ? "\(Int(studied / 60))m studied here" : "nothing studied here").font(.caption2).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.orange.opacity(0.07)))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.orange.opacity(0.45), style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
        .help("This session was moved to another day. Right-click to bring it back here.")
        .contextMenu {
            Button("Bring it back to this day") { if let t = store.movedTask(e.id, on: row.date) { withAnimation { store.moveTask(t.id, to: row.date) } } }
        }
    }
}
