import SwiftUI

/// What the user is being asked to confirm
private enum CheckAsk: Identifiable {
    case untick(group: UUID, item: CheckItem)
    case untickPart(group: UUID, item: CheckItem, skill: IELTSSkill, part: Int)
    case deleteItem(group: UUID, item: CheckItem)
    case deleteGroup(CheckGroup)
    var id: String {
        switch self {
        case .untick(_, let i): "u\(i.id)"
        case .untickPart(_, let i, let k, let n): "p\(i.id)\(k.rawValue)\(n)"
        case .deleteItem(_, let i): "d\(i.id)"
        case .deleteGroup(let g): "g\(g.id)"
        }
    }
}

/// Where a new category is being made
private struct NewTarget: Identifiable {
    let section: String
    let skill: String
    var id: String { section + skill }
}

/// Tasks → Checklist: two big parts, Books (one block per IELTS skill) and Exams. Each holds categories with things to tick off.
struct ChecklistView: View {
    let search: String
    @Environment(AppStore.self) private var store
    @AppStorage("checklist.section") private var section = "books"
    /// The skill opened inside Books ("" = the four big tiles)
    @AppStorage("checklist.skill") private var openSkill = ""
    @State private var ask: CheckAsk?
    @State private var target: NewTarget?

    private let green = Color(hex: "#34C77B")
    private let booksTint = Color(hex: "#8E6BD8")
    private let examsTint = Color(hex: "#E8384F")
    private let othersTint = Color(hex: "#2BB3C0")
    private var accent: Color { store.settings.template.style.accent }

    private func groups(_ sec: String, skill: String? = nil) -> [CheckGroup] {
        let q = search.trimmingCharacters(in: .whitespaces)
        return store.checkGroups.filter { $0.section == sec && (skill == nil || $0.skill == skill) }.compactMap { g in
            if q.isEmpty || g.title.localizedCaseInsensitiveContains(q) { return g }
            var m = g; m.items = g.items.filter { $0.title.localizedCaseInsensitiveContains(q) }
            return m.items.isEmpty ? nil : m
        }
    }
    private func stats(_ list: [CheckGroup]) -> (done: Int, total: Int) {
        let all = list.flatMap(\.items); return (all.filter(\.isDone).count, all.count)
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                HStack(spacing: 14) {
                    partCard("books", "Books", "books.vertical.fill", booksTint)
                    partCard("exams", "Exams", "doc.text.fill", examsTint)
                    partCard("others", "Others", "square.grid.2x2.fill", othersTint)
                }
                if section == "books" {
                    if let skill = IELTSSkill(rawValue: openSkill) {
                        Button { withAnimation(.snappy) { openSkill = "" } } label: { Label("All books", systemImage: "chevron.left").font(.callout.weight(.semibold)) }
                            .buttonStyle(.borderless).frame(maxWidth: .infinity, alignment: .leading)
                        skillBlock(skill)
                    } else {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 170), spacing: 14)], spacing: 14) {
                            ForEach(IELTSSkill.allCases) { skillTile($0) }
                        }
                    }
                } else if section == "others" {
                    othersBlock
                } else {
                    examsBlock
                }
            }
            .frame(maxWidth: 800)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 4).padding(.horizontal, 2)
        }
        .sheet(item: $target) { t in NewCheckGroupSheet(section: t.section, skill: t.skill) }
        .confirmationDialog(askTitle, isPresented: Binding(get: { ask != nil }, set: { if !$0 { ask = nil } }), presenting: ask) { a in
            switch a {
            case .untick(let g, let i):
                Button("Yes, remove the tick", role: .destructive) { withAnimation(.snappy) { store.setCheck(group: g, item: i.id, done: false) } }
            case .untickPart(let g, let i, let k, let n):
                Button("Yes, remove the tick", role: .destructive) { withAnimation(.snappy) { store.setCheckPart(group: g, item: i.id, key: k.partKey(n), done: false) } }
            case .deleteItem(let g, let i):
                Button("Delete", role: .destructive) { withAnimation(.snappy) { store.deleteCheckItem(group: g, item: i.id) } }
            case .deleteGroup(let g):
                Button("Delete", role: .destructive) { withAnimation(.snappy) { store.deleteCheckGroup(g.id) } }
            }
            Button("Cancel", role: .cancel) {}
        } message: { a in
            switch a {
            case .untick(_, let i): Text("“\(i.title)” goes back to not done and its done date is cleared.")
            case .untickPart(_, let i, let k, let n): Text("\(k.title) \(k.partWord.lowercased()) \(n) of “\(i.title)” goes back to not done" + (i.isDone ? ", and the whole exam is no longer done." : "."))
            case .deleteItem(_, let i): Text("“\(i.title)” is removed from the list.")
            case .deleteGroup(let g): Text("“\(g.title)” and its \(g.items.count) item\(g.items.count == 1 ? "" : "s") are removed. This can't be undone.")
            }
        }
    }

    private var askTitle: String {
        switch ask {
        case .untick, .untickPart: "Remove the tick?"
        case .deleteItem: "Delete this item?"
        case .deleteGroup: "Delete this category?"
        case nil: ""
        }
    }

    // MARK: the two big parts

    private func partCard(_ id: String, _ title: String, _ icon: String, _ tint: Color) -> some View {
        let list = store.checkGroups.filter { $0.section == id }
        let st = stats(list)
        let p = st.total == 0 ? 0 : Double(st.done) / Double(st.total)
        let on = section == id
        return Button { withAnimation(.snappy) { section = id; if id == "books" { openSkill = "" } } } label: {
            HStack(spacing: 14) {
                ZStack {
                    Circle().stroke(Color.white.opacity(on ? 0.25 : 0.1), lineWidth: 6)
                    Circle().trim(from: 0, to: p).stroke(on ? Color.white : tint, style: StrokeStyle(lineWidth: 6, lineCap: .round)).rotationEffect(.degrees(-90))
                    Image(systemName: icon).font(.system(size: 17, weight: .semibold)).foregroundStyle(on ? Color.white : tint)
                }
                .frame(width: 52, height: 52)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.system(.title2, design: .rounded).weight(.bold))
                    Text(st.total == 0 ? "Nothing yet" : "\(st.done) of \(st.total) done").font(.caption.weight(.semibold)).opacity(0.85)
                }
                Spacer(minLength: 0)
                Text("\(Int((p * 100).rounded()))%").font(.system(.title3, design: .rounded).weight(.heavy)).monospacedDigit().opacity(st.total == 0 ? 0.4 : 1)
            }
            .foregroundStyle(on ? Color.white : Color.primary)
            .padding(16).frame(maxWidth: .infinity)
            .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(on ? AnyShapeStyle(LinearGradient(colors: [tint, tint.opacity(0.65)], startPoint: .topLeading, endPoint: .bottomTrailing)) : AnyShapeStyle(Color(nsColor: .controlBackgroundColor))))
            .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(on ? Color.white.opacity(0.2) : tint.opacity(0.3), lineWidth: 1))
            .shadow(color: on ? tint.opacity(0.35) : .clear, radius: 10, y: 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: books: four big tiles, one per skill

    private func skillTile(_ skill: IELTSSkill) -> some View {
        let list = store.checkGroups.filter { $0.section == "books" && $0.skill == skill.rawValue }
        let st = stats(list)
        let p = st.total == 0 ? 0 : Double(st.done) / Double(st.total)
        let tint = skill.color
        return Button { withAnimation(.snappy) { openSkill = skill.rawValue } } label: {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Image(systemName: skill.icon).font(.system(size: 22, weight: .semibold)).foregroundStyle(.white).frame(width: 52, height: 52)
                        .background(RoundedRectangle(cornerRadius: 15, style: .continuous).fill(LinearGradient(colors: [tint, tint.opacity(0.6)], startPoint: .topLeading, endPoint: .bottomTrailing)))
                    Spacer()
                    ZStack {
                        Circle().stroke(Color.primary.opacity(0.1), lineWidth: 5)
                        Circle().trim(from: 0, to: p).stroke(tint, style: StrokeStyle(lineWidth: 5, lineCap: .round)).rotationEffect(.degrees(-90))
                        Text("\(Int((p * 100).rounded()))%").font(.system(size: 10, weight: .heavy, design: .rounded)).monospacedDigit()
                    }
                    .frame(width: 44, height: 44)
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text(skill.title).font(.system(.title, design: .rounded).weight(.bold))
                    Text(list.isEmpty ? "No books yet" : "\(list.count) book\(list.count == 1 ? "" : "s") · \(st.done)/\(st.total) done").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                }
                ProgressBar(value: p, tint: tint).frame(height: 6)
            }
            .padding(16).frame(maxWidth: .infinity, minHeight: 190, alignment: .topLeading)
            .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(LinearGradient(colors: [tint.opacity(0.2), tint.opacity(0.04)], startPoint: .topLeading, endPoint: .bottomTrailing)))
            .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(tint.opacity(0.35)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: books of one skill

    private func skillBlock(_ skill: IELTSSkill) -> some View {
        let list = groups("books", skill: skill.rawValue)
        let st = stats(store.checkGroups.filter { $0.section == "books" && $0.skill == skill.rawValue })
        let p = st.total == 0 ? 0 : Double(st.done) / Double(st.total)
        let tint = skill.color
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 14) {
                Image(systemName: skill.icon).font(.system(size: 18, weight: .semibold)).foregroundStyle(.white).frame(width: 44, height: 44)
                    .background(RoundedRectangle(cornerRadius: 13, style: .continuous).fill(LinearGradient(colors: [tint, tint.opacity(0.6)], startPoint: .topLeading, endPoint: .bottomTrailing)))
                VStack(alignment: .leading, spacing: 5) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(skill.title).font(.system(.title2, design: .rounded).weight(.bold))
                        Text(list.isEmpty && search.isEmpty ? "no books yet" : "\(list.count) book\(list.count == 1 ? "" : "s") · \(st.done)/\(st.total)").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    }
                    ProgressBar(value: p, tint: tint).frame(height: 6)
                }
                Button { target = NewTarget(section: "books", skill: skill.rawValue) } label: { Label("New book", systemImage: "plus") }
                    .buttonStyle(.borderedProminent).tint(tint).controlSize(.regular)
            }
            .padding(14)
            .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(LinearGradient(colors: [tint.opacity(0.16), tint.opacity(0.04)], startPoint: .topLeading, endPoint: .bottomTrailing)))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(tint.opacity(0.3)))
            if list.isEmpty {
                Text(search.isEmpty ? "Add a \(skill.title.lowercased()) book and tick off its chapters." : "Nothing matches your search.")
                    .font(.callout).foregroundStyle(.secondary).padding(.horizontal, 6).padding(.bottom, 4)
            }
            ForEach(list) { g in card(g) }
        }
    }

    // MARK: exams

    private var examsBlock: some View {
        let list = groups("exams")
        let tint = examsTint
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 14) {
                Image(systemName: "doc.text.fill").font(.system(size: 18, weight: .semibold)).foregroundStyle(.white).frame(width: 44, height: 44)
                    .background(RoundedRectangle(cornerRadius: 13, style: .continuous).fill(LinearGradient(colors: [tint, tint.opacity(0.6)], startPoint: .topLeading, endPoint: .bottomTrailing)))
                VStack(alignment: .leading, spacing: 3) {
                    Text("Exams").font(.system(.title2, design: .rounded).weight(.bold))
                    Text("Practice tests, mock exams, anything you sit").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                }
                Spacer()
                Button { target = NewTarget(section: "exams", skill: "") } label: { Label("New exam", systemImage: "plus") }
                    .buttonStyle(.borderedProminent).tint(tint)
            }
            .padding(14)
            .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(LinearGradient(colors: [tint.opacity(0.16), tint.opacity(0.04)], startPoint: .topLeading, endPoint: .bottomTrailing)))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(tint.opacity(0.3)))
            if list.isEmpty {
                Text(search.isEmpty ? "Add an exam, for example “Cambridge 18”, and tick off each test you finish." : "Nothing matches your search.")
                    .font(.callout).foregroundStyle(.secondary).padding(.horizontal, 6)
            }
            ForEach(list) { g in card(g) }
        }
    }

    // MARK: others: anything else, with sub-items and sub-sub-items

    private var othersBlock: some View {
        let list = groups("others")
        let tint = othersTint
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 14) {
                Image(systemName: "square.grid.2x2.fill").font(.system(size: 18, weight: .semibold)).foregroundStyle(.white).frame(width: 44, height: 44)
                    .background(RoundedRectangle(cornerRadius: 13, style: .continuous).fill(LinearGradient(colors: [tint, tint.opacity(0.6)], startPoint: .topLeading, endPoint: .bottomTrailing)))
                VStack(alignment: .leading, spacing: 3) {
                    Text("Others").font(.system(.title2, design: .rounded).weight(.bold))
                    Text("Any list you need. Each item can have sub-items, and those can have their own").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                }
                Spacer()
                Button { target = NewTarget(section: "others", skill: "") } label: { Label("New list", systemImage: "plus") }
                    .buttonStyle(.borderedProminent).tint(tint)
            }
            .padding(14)
            .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(LinearGradient(colors: [tint.opacity(0.16), tint.opacity(0.04)], startPoint: .topLeading, endPoint: .bottomTrailing)))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(tint.opacity(0.3)))
            if list.isEmpty {
                Text(search.isEmpty ? "Make a list, for example “University applications”, add items, and break each item into sub-items." : "Nothing matches your search.")
                    .font(.callout).foregroundStyle(.secondary).padding(.horizontal, 6)
            }
            ForEach(list) { g in card(g) }
        }
    }

    private func card(_ g: CheckGroup) -> some View {
        CheckGroupCard(group: g, askUntick: { ask = .untick(group: g.id, item: $0) },
                       askUntickPart: { ask = .untickPart(group: g.id, item: $0, skill: $1, part: $2) },
                       askDeleteItem: { ask = .deleteItem(group: g.id, item: $0) },
                       askDeleteGroup: { ask = .deleteGroup(g) })
    }
}

private struct ProgressBar: View {
    let value: Double
    let tint: Color
    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(0.1))
                Capsule().fill(LinearGradient(colors: [tint, tint.opacity(0.6)], startPoint: .leading, endPoint: .trailing))
                    .frame(width: g.size.width * value).animation(.snappy, value: value)
            }
        }
    }
}

// MARK: - One category

private struct CheckGroupCard: View {
    let group: CheckGroup
    let askUntick: (CheckItem) -> Void
    let askUntickPart: (CheckItem, IELTSSkill, Int) -> Void
    let askDeleteItem: (CheckItem) -> Void
    let askDeleteGroup: () -> Void
    @Environment(AppStore.self) private var store
    @State private var renaming = false
    @State private var draftTitle = ""
    @State private var newItem = ""
    @State private var showMany = false
    @State private var manyPrefix = "Chapter"
    @State private var manyFrom = 1
    @State private var manyTo = 8
    @FocusState private var addFocused: Bool

    private var tint: Color { Color(hex: group.colorHex) }
    private let green = Color(hex: "#34C77B")
    private var kind: CalendarKind { store.settings.primaryCalendar }

    var body: some View {
        VStack(spacing: 0) {
            header
            if !group.collapsed {
                Divider().opacity(0.5)
                VStack(spacing: 6) {
                    ForEach(group.items) { item in
                        CheckItemRow(item: item, tint: tint, green: green, kind: kind, isExam: group.section == "exams",
                                     groupID: group.id, allowsChildren: group.section == "others", askUntick: askUntick, askDeleteItem: askDeleteItem,
                                     togglePart: { k, n in
                                         if item.parts[k.partKey(n)] != nil { askUntickPart(item, k, n) } else { withAnimation(.snappy) { store.setCheckPart(group: group.id, item: item.id, key: k.partKey(n), done: true) } }
                                     },
                                     toggle: {
                                         if item.isDone { askUntick(item) } else { withAnimation(.snappy) { store.setCheck(group: group.id, item: item.id, done: true) } }
                                     },
                                     rename: { store.renameCheckItem(group: group.id, item: item.id, $0) },
                                     delete: { askDeleteItem(item) })
                    }
                    adder
                }
                .padding(12)
            }
        }
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Color(nsColor: .controlBackgroundColor)))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(group.isComplete ? green.opacity(0.5) : tint.opacity(0.25), lineWidth: group.isComplete ? 1.5 : 1))
        .alert("Rename category", isPresented: $renaming) {
            TextField("Category name", text: $draftTitle)
            Button("Save") { store.renameCheckGroup(group.id, draftTitle) }
            Button("Cancel", role: .cancel) {}
        }
    }

    private var header: some View {
        VStack(spacing: 10) {
            HStack(spacing: 12) {
                Image(systemName: "chevron.right").font(.caption.weight(.bold)).foregroundStyle(.secondary)
                    .rotationEffect(.degrees(group.collapsed ? 0 : 90)).frame(width: 16)
                Image(systemName: group.isComplete ? "checkmark.seal.fill" : "book.closed.fill")
                    .font(.system(size: 14, weight: .semibold)).foregroundStyle(.white).frame(width: 32, height: 32)
                    .background(RoundedRectangle(cornerRadius: 9).fill((group.isComplete ? green : tint).gradient))
                VStack(alignment: .leading, spacing: 2) {
                    Text(group.title).font(.system(.title3, design: .rounded).weight(.bold)).lineLimit(1)
                    if group.isComplete, let d = group.lastDone {
                        Label("Finished \(Fmt.date(d, "EEE, MMM d, y", kind))", systemImage: "party.popper.fill").font(.caption.weight(.semibold)).foregroundStyle(green)
                    } else {
                        Text(group.items.isEmpty ? "No items yet" : "\(group.doneCount) of \(group.items.count) done").font(.caption).foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 8)
                if !group.items.isEmpty {
                    Text("\(Int((group.progress * 100).rounded()))%").font(.system(.callout, design: .rounded).weight(.bold)).monospacedDigit()
                        .foregroundStyle(group.isComplete ? green : tint)
                }
                menu
            }
            if !group.items.isEmpty {
                GeometryReader { g in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.primary.opacity(0.1))
                        Capsule().fill(LinearGradient(colors: [group.isComplete ? green : tint, group.isComplete ? green.opacity(0.7) : tint.opacity(0.65)], startPoint: .leading, endPoint: .trailing))
                            .frame(width: g.size.width * group.progress)
                            .animation(.snappy, value: group.progress)
                    }
                }
                .frame(height: 6)
            }
        }
        .padding(14)
        .contentShape(Rectangle())
        .onTapGesture { withAnimation(.snappy) { store.toggleCheckGroupCollapsed(group.id) } }
    }

    private var menu: some View {
        Menu {
            Button { draftTitle = group.title; renaming = true } label: { Label("Rename…", systemImage: "pencil") }
            Button { showMany = true } label: { Label("Add numbered items…", systemImage: "list.number") }
            Menu("Color") {
                ForEach(CheckGroup.palette, id: \.self) { hex in
                    Button { store.setCheckGroupColor(group.id, hex) } label: { Label(hex == group.colorHex ? "Current" : " ", systemImage: hex == group.colorHex ? "checkmark.circle.fill" : "circle.fill") }
                        .tint(Color(hex: hex))
                }
            }
            Divider()
            Button(role: .destructive, action: askDeleteGroup) { Label("Delete category", systemImage: "trash") }
        } label: {
            Image(systemName: "ellipsis.circle").font(.title3).foregroundStyle(.secondary)
        }
        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        .popover(isPresented: $showMany, arrowEdge: .bottom) { manyPopover }
    }

    private var adder: some View {
        HStack(spacing: 10) {
            Image(systemName: "plus.circle.fill").foregroundStyle(newItem.trimmingCharacters(in: .whitespaces).isEmpty ? Color.secondary : tint)
            TextField("Add an item…", text: $newItem).textFieldStyle(.plain).focused($addFocused).onSubmit(add)
            Button { showMany = true } label: { Label("Many", systemImage: "list.number").font(.caption.weight(.semibold)) }
                .buttonStyle(.borderless).foregroundStyle(.secondary).help("Add numbered items, like Chapter 1 to 8")
        }
        .padding(.horizontal, 12).padding(.vertical, 9)
        .background(RoundedRectangle(cornerRadius: 11).strokeBorder(addFocused ? tint.opacity(0.8) : Color.primary.opacity(0.12), style: StrokeStyle(lineWidth: 1, dash: addFocused ? [] : [4, 3])))
    }

    private func add() {
        let t = newItem.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty else { return }
        withAnimation(.snappy) { store.addCheckItem(group: group.id, t) }
        newItem = ""; addFocused = true
    }

    private var manyPopover: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Add numbered items").font(.headline)
            HStack(spacing: 8) {
                TextField("Name", text: $manyPrefix).textFieldStyle(.roundedBorder).frame(width: 130)
                TextField("", value: $manyFrom, format: .number).textFieldStyle(.roundedBorder).frame(width: 54).multilineTextAlignment(.trailing)
                Text("to").foregroundStyle(.secondary)
                TextField("", value: $manyTo, format: .number).textFieldStyle(.roundedBorder).frame(width: 54).multilineTextAlignment(.trailing)
            }
            Text("Makes “\(CheckSeries.label(manyPrefix, manyFrom))” … “\(CheckSeries.label(manyPrefix, max(manyFrom, manyTo)))”").font(.caption).foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button("Add") {
                    withAnimation(.snappy) { store.addCheckSeries(group: group.id, prefix: manyPrefix, from: manyFrom, to: manyTo) }
                    showMany = false
                }
                .buttonStyle(.borderedProminent).tint(tint).disabled(manyTo < manyFrom)
            }
        }
        .padding(16).frame(width: 330)
    }
}


// MARK: - One item

private struct CheckItemRow: View {
    let item: CheckItem
    let tint: Color
    let green: Color
    let kind: CalendarKind
    var isExam = false
    var groupID: UUID = UUID()
    var allowsChildren = false
    var depth = 0
    var askUntick: (CheckItem) -> Void = { _ in }
    var askDeleteItem: (CheckItem) -> Void = { _ in }
    @Environment(AppStore.self) private var store
    @State private var newChild = ""
    @State private var expanded = true
    @State private var addingChild = false
    @FocusState private var childFocus: Bool
    var togglePart: (IELTSSkill, Int) -> Void = { _, _ in }
    let toggle: () -> Void
    let rename: (String) -> Void
    let delete: () -> Void
    @State private var hover = false
    @State private var text = ""

    /// The four skills side by side; under each, one numbered circle per part. Tick the parts you finish.
    private var examParts: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 8)], alignment: .leading, spacing: 8) {
            ForEach(IELTSSkill.allCases) { k in
                let done = item.doneParts(of: k)
                let full = done == k.partCount
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 6) {
                        Image(systemName: full ? "checkmark.circle.fill" : k.icon).font(.system(size: 11, weight: .bold)).foregroundStyle(k.color)
                        Text(k.title).font(.caption.weight(.bold)).foregroundStyle(full ? k.color : Color.primary.opacity(0.85))
                        Spacer(minLength: 0)
                        Text("\(done)/\(k.partCount)").font(.system(size: 10, weight: .heavy, design: .rounded)).monospacedDigit().foregroundStyle(.secondary)
                    }
                    HStack(spacing: 6) {
                        ForEach(1...k.partCount, id: \.self) { n in
                            let d = item.parts[k.partKey(n)]
                            Button { togglePart(k, n) } label: {
                                ZStack {
                                    Circle().fill(d != nil ? k.color : Color.clear)
                                    Circle().strokeBorder(k.color.opacity(d != nil ? 0 : 0.55), lineWidth: 1.5)
                                    if d != nil { Image(systemName: "checkmark").font(.system(size: 10, weight: .heavy)).foregroundStyle(.white) }
                                    else { Text("\(n)").font(.system(size: 10, weight: .bold, design: .rounded)).foregroundStyle(k.color) }
                                }
                                .frame(width: 24, height: 24).contentShape(Circle())
                            }
                            .buttonStyle(.plain)
                            .help(d.map { "\(k.title) \(k.partWord.lowercased()) \(n): done " + Fmt.date($0, "EEE, MMM d · h:mm a", kind) + " (click to remove)" } ?? "Tick \(k.title) \(k.partWord.lowercased()) \(n)")
                        }
                    }
                }
                .padding(.horizontal, 10).padding(.vertical, 8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(k.color.opacity(full ? 0.16 : 0.07)))
            }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            mainRow
            if allowsChildren && (expanded || addingChild) {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(item.children) { c in
                        CheckItemRow(item: c, tint: tint, green: green, kind: kind, groupID: groupID, allowsChildren: depth < 2, depth: depth + 1,
                                     askUntick: askUntick, askDeleteItem: askDeleteItem,
                                     toggle: { if c.isDone { askUntick(c) } else { withAnimation(.snappy) { store.setCheck(group: groupID, item: c.id, done: true) } } },
                                     rename: { store.renameCheckItem(group: groupID, item: c.id, $0) },
                                     delete: { askDeleteItem(c) })
                    }
                    if depth < 2 && addingChild {
                        HStack(spacing: 8) {
                            Image(systemName: "plus.circle").foregroundStyle(tint.opacity(0.8))
                            TextField(depth == 0 ? "Sub-item…  (Return adds, Esc closes)" : "Sub-sub-item…  (Return adds, Esc closes)", text: $newChild).textFieldStyle(.plain).font(.callout)
                                .focused($childFocus)
                                .onSubmit {
                                    let t = newChild.trimmingCharacters(in: .whitespaces)
                                    if t.isEmpty { withAnimation(.snappy) { addingChild = false } }
                                    else { withAnimation(.snappy) { store.addCheckChild(group: groupID, parent: item.id, t) }; newChild = ""; childFocus = true }
                                }
                                .onExitCommand { withAnimation(.snappy) { addingChild = false; newChild = "" } }
                        }
                        .padding(.horizontal, 10).padding(.vertical, 5)
                    }
                }
                .padding(.leading, 26)
                .overlay(alignment: .leading) { Capsule().fill(tint.opacity(0.25)).frame(width: 2).padding(.leading, 10).padding(.vertical, 4) }
            }
        }
    }

    private var mainRow: some View {
        HStack(alignment: .center, spacing: 12) {
            Button(action: toggle) {
                ZStack {
                    Circle().strokeBorder(item.isDone ? green : tint.opacity(0.7), lineWidth: 2)
                    if item.isDone { Circle().fill(green); Image(systemName: "checkmark").font(.system(size: 11, weight: .heavy)).foregroundStyle(.white) }
                }
                .frame(width: 24, height: 24)
                .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .disabled(isExam && !item.isDone)
            .help(isExam ? (item.isDone ? "Done: every part is ticked" : "Ticks itself when every part is done") : (item.isDone ? "Done: click to remove the tick" : "Tick it when it is done"))

            VStack(alignment: .leading, spacing: 2) {
                TextField("Title", text: $text)
                    .textFieldStyle(.plain).font(.system(.body, design: .rounded).weight(.medium))
                    .strikethrough(item.isDone, color: .secondary)
                    .foregroundStyle(item.isDone ? Color.secondary : Color.primary)
                    .onSubmit { if text.trimmingCharacters(in: .whitespaces).isEmpty { text = item.title } }
                if isExam { examParts.padding(.top, 6) }
                if let d = item.doneAt {
                    Label("Done \(Fmt.date(d, "EEE, MMM d, y · h:mm a", kind))", systemImage: "checkmark.seal.fill")
                        .font(.caption.weight(.semibold)).foregroundStyle(green)
                }
            }
            Spacer(minLength: 8)
            if allowsChildren && !item.children.isEmpty {
                let d = item.children.filter(\.isDone).count
                Text("\(d)/\(item.children.count)").font(.caption.weight(.bold)).monospacedDigit().foregroundStyle(.secondary)
                Button { withAnimation(.snappy) { expanded.toggle() } } label: { Image(systemName: "chevron.down").font(.caption.weight(.bold)).rotationEffect(.degrees(expanded ? 0 : -90)).foregroundStyle(.secondary) }.buttonStyle(.plain)
            }
            if allowsChildren && depth < 2 {
                Button { withAnimation(.snappy) { addingChild = true; expanded = true }; DispatchQueue.main.async { childFocus = true } } label: { Image(systemName: "text.badge.plus").foregroundStyle(.secondary) }
                    .buttonStyle(.plain).help(depth == 0 ? "Add a sub-item" : "Add a sub-sub-item").opacity(hover ? 1 : 0)
            }
            Button(action: delete) { Image(systemName: "trash").foregroundStyle(.secondary) }
                .buttonStyle(.plain).help("Delete").opacity(hover ? 1 : 0)
        }
        .padding(.horizontal, 12).padding(.vertical, 9)
        .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(item.isDone ? green.opacity(0.09) : Color.primary.opacity(0.04)))
        .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(item.isDone ? green.opacity(0.25) : Color.primary.opacity(hover ? 0.14 : 0.0)))
        .onHover { hover = $0 }
        .onAppear { text = item.title }
        .onChange(of: item.title) { _, v in if v != text { text = v } }
        .onChange(of: text) { _, v in rename(v) }
    }
}

// MARK: - New category

private struct NewCheckGroupSheet: View {
    let section: String
    let skill: String
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var colorHex = CheckGroup.palette[0]
    @State private var withItems: Bool
    @State private var prefix = ""
    private var isExam: Bool { section == "exams" }
    private var isOthers: Bool { section == "others" }
    init(section: String, skill: String) {
        self.section = section; self.skill = skill
        _withItems = State(initialValue: section != "others")
    }
    @State private var from = 1
    @State private var to = 8
    @FocusState private var nameFocused: Bool

    private var tint: Color { Color(hex: colorHex) }
    private var count: Int { withItems && to >= from ? min(300, to - from + 1) : 0 }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 10) {
                Image(systemName: "book.closed.fill").foregroundStyle(.white).frame(width: 34, height: 34).background(RoundedRectangle(cornerRadius: 10).fill(tint.gradient))
                Text(isOthers ? "New list" : isExam ? "New exam" : "New \(skill.capitalized) book").font(.title2.weight(.bold))
            }
            VStack(alignment: .leading, spacing: 6) {
                Text("Name").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                TextField(isOthers ? "e.g. University applications" : isExam ? "e.g. Cambridge IELTS 18" : "e.g. Mindset 1, Collins Listening…", text: $name).textFieldStyle(.roundedBorder).focused($nameFocused).onSubmit(create)
            }
            VStack(alignment: .leading, spacing: 8) {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 24, maximum: 26), spacing: 8)], alignment: .leading, spacing: 8) {
                    ForEach(CheckGroup.palette, id: \.self) { hex in
                        Button { colorHex = hex } label: {
                            Circle().fill(Color(hex: hex)).frame(width: 22, height: 22)
                                .overlay(Circle().strokeBorder(Color.white, lineWidth: colorHex == hex ? 2.5 : 0))
                                .shadow(color: Color(hex: hex).opacity(colorHex == hex ? 0.6 : 0), radius: 4)
                        }
                        .buttonStyle(.plain)
                    }
                }
                ColorPicker("Any other color…", selection: Binding(
                    get: { Color(hex: colorHex) },
                    set: { c in
                        if let n = NSColor(c).usingColorSpace(.sRGB) {
                            colorHex = String(format: "#%02X%02X%02X", Int((n.redComponent * 255).rounded()), Int((n.greenComponent * 255).rounded()), Int((n.blueComponent * 255).rounded()))
                        }
                    }), supportsOpacity: false)
                    .font(.callout)
            }
            VStack(alignment: .leading, spacing: 10) {
                Toggle("Start with numbered items", isOn: $withItems).toggleStyle(.switch)
                if withItems {
                    HStack(spacing: 8) {
                        TextField("Name", text: $prefix).textFieldStyle(.roundedBorder).frame(width: 140)
                        TextField("", value: $from, format: .number).textFieldStyle(.roundedBorder).frame(width: 56).multilineTextAlignment(.trailing)
                        Text("to").foregroundStyle(.secondary)
                        TextField("", value: $to, format: .number).textFieldStyle(.roundedBorder).frame(width: 56).multilineTextAlignment(.trailing)
                    }
                    Text(count > 0 ? "\(count) items: “\(CheckSeries.label(prefix, from))” … “\(CheckSeries.label(prefix, from + count - 1))”" : "The last number must be at least the first.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            .padding(12).frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 12).fill(Color.primary.opacity(0.05)))
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Create", action: create).buttonStyle(.borderedProminent).tint(tint)
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty).keyboardShortcut(.defaultAction)
            }
        }
        .padding(22).frame(width: 440)
        .onAppear {
            nameFocused = true
            if prefix.isEmpty { prefix = isExam ? "Test" : "Chapter" }
            colorHex = ["listening": "#3FB6C8", "reading": "#6E8BD8", "writing": "#E8A33D", "speaking": "#E8384F"][skill] ?? (isExam ? "#E8384F" : colorHex)
        }
    }

    private func create() {
        let n = name.trimmingCharacters(in: .whitespaces)
        guard !n.isEmpty else { return }
        let items = count > 0 ? (0..<count).map { CheckItem(title: CheckSeries.label(prefix, from + $0)) } : []
        withAnimation(.snappy) { store.addCheckGroup(CheckGroup(title: n, colorHex: colorHex, items: items, section: section, skill: skill)) }
        dismiss()
    }
}

/// The Checklist page of the sidebar
struct ChecklistPage: View {
    @State private var search = ""
    var body: some View {
        ChecklistView(search: search)
            .padding(20)
            .navigationTitle("Checklist")
            .searchable(text: $search, prompt: "Search the checklist")
    }
}
