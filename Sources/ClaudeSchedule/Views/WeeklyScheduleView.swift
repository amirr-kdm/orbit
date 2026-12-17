import AppKit
import SwiftUI

/// The fixed weekly timetable: days × time slots.
/// Cells marked "To-do" also show up in that day's to-do list.
struct WeeklyScheduleView: View {
    @Environment(AppStore.self) private var store
    @Environment(TimerEngine.self) private var timer
    @Environment(Router.self) private var router
    @Environment(\.colorScheme) private var scheme

    struct CellKey: Hashable {
        let weekday: Int
        let slotID: UUID
    }

    @State private var editing: CellKey?
    @State private var confirmClearTodos = false
    @State private var selected: CellKey?
    @State private var hovered: CellKey?
    @State private var draft = ""
    @State private var editColor: String?
    /// Colour and type used for newly typed cells
    @State private var paletteColor: String?
    @State private var newKind: EntryKind = .todo
    @State private var newCategory: UUID?
    @State private var newRecurrence: Recurrence = .weekly
    /// 0 = this week, 1 = next week, -1 = last week…
    @State private var weekOffset = 0
    /// The cell whose info card is showing (after the mouse rests on it for a moment)
    @State private var infoKey: CellKey?
    @State private var infoTask: Task<Void, Never>?
    /// The mouse is over the card itself, or the member clicked inside it (typing a note): it stays open
    @State private var overInfo = false
    @State private var infoPinned = false
    /// Slots made for a new cell that has not been saved yet (removed again if it stays empty)
    @State private var pendingSlots: Set<UUID> = []
    /// The small window for adding or editing a cell
    @State private var sheet: CellSheetTarget?
    /// Where the mouse is over an empty part of a day (shows a faint "add here" cell)
    @State private var ghost: (day: Int, minute: Int)?

    /// Any date inside the week being viewed
    private var viewDate: Date {
        Cal.persian.date(byAdding: .day, value: 7 * weekOffset, to: Date()) ?? Date()
    }

    private var template: ScheduleTemplate { store.settings.template }
    private var style: TemplateStyle { template.style }
    private var font: FontChoice { store.settings.font }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            content(now: context.date)
        }
        .navigationTitle("Weekly Schedule")
    }

    private func content(now: Date) -> some View {
        let slots = store.settings.timeSlots.sorted { $0.startMinute < $1.startMinute }
        let today = Cal.weekdayIndex(now)
        let currentSlot = store.currentSlot(at: now)
        let viewDate = self.viewDate

        return ZStack {
            AmbientBackground(style: style)
                .onTapGesture { commitEditing() }

            VStack(spacing: 14) {
                header(now: now, today: today, currentSlot: currentSlot, slots: slots)
                weekBar(viewDate: viewDate)
                board(now: now, viewDate: viewDate, today: weekOffset == 0 ? today : -1,
                      currentSlot: weekOffset == 0 ? currentSlot : nil, slots: slots)
                AnytimeBox(compact: true)
                toolbar
            }
            .padding(.horizontal, 26)
            .padding(.vertical, 20)
        }
        // Never ask for more room than the window has (that pushed the sidebar's account chip around)
        .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
        .clipped()
        .sheet(item: $sheet) { ScheduleCellSheet(target: $0) }
    }

    // MARK: Header

    private func header(now: Date, today: Int, currentSlot: TimeSlot?, slots: [TimeSlot]) -> some View {
        return HStack(alignment: .center, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text("WEEKLY SCHEDULE")
                    .font(.system(size: 11, weight: .bold))
                    .tracking(2.2)
                    .foregroundStyle(style.accent)
                // Always today's date; the week bar below shows the week being viewed
                Text(Fmt.dualDate(now))
                    .font(font.font(size: 30, weight: .bold))
                Text("Today · \(Fmt.date(now, "EEEE", .gregorian)) · \(store.parity(ofWeek: now).title)")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 12)
            ViewThatFits(in: .horizontal) { weekStats; Color.clear.frame(width: 0, height: 0) }
            nowCard(now: now, today: today, currentSlot: currentSlot, slots: slots)
        }
    }

    // MARK: Week bar

    private func weekBar(viewDate: Date) -> some View {
        let week = Cal.persian.dateInterval(of: .weekOfYear, for: viewDate)!
        let last = week.end.addingTimeInterval(-1)
        let kind = store.settings.primaryCalendar
        let parity = store.parity(ofWeek: viewDate)

        return HStack(spacing: 12) {
            HStack(spacing: 2) {
                Button { changeWeek(-1) } label: { Image(systemName: "chevron.left").frame(width: 26, height: 22) }
                    .help("Previous week")
                Button { changeWeek(1) } label: { Image(systemName: "chevron.right").frame(width: 26, height: 22) }
                    .help("Next week")
            }
            .buttonStyle(.borderless)
            .font(.system(size: 13, weight: .semibold))
            .padding(3)
            .background(Capsule().fill(.softRegular))

            VStack(alignment: .leading, spacing: 1) {
                Text("\(Fmt.date(week.start, "MMMM d", kind)) – \(Fmt.date(last, "MMMM d, y", kind))")
                    .font(font.font(size: 17, weight: .semibold))
                Text("\(Fmt.date(week.start, "MMM d", kind.other)) – \(Fmt.date(last, "MMM d, y", kind.other))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Text(parity == .even ? "EVEN WEEK" : "ODD WEEK")
                .font(.system(size: 12, weight: .heavy))
                .tracking(1.4)
                .foregroundStyle(.white)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(Capsule().fill((parity == .even ? style.accent : Color.orange).gradient))
                .shadow(color: (parity == .even ? style.accent : Color.orange).opacity(0.35), radius: 6, y: 2)
                .help("Right-click to swap even and odd weeks")
                .contextMenu {
                    Button("Swap Even and Odd Weeks") {
                        store.setParity(parity == .even ? .odd : .even, forWeekOf: viewDate)
                    }
                }

            if weekOffset != 0 {
                Text(weekOffset > 0 ? "\(weekOffset) week\(weekOffset == 1 ? "" : "s") ahead"
                                    : "\(-weekOffset) week\(weekOffset == -1 ? "" : "s") ago")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Button("Back to This Week") { changeWeek(-weekOffset) }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
            }
            Spacer()
        }
    }

    private func changeWeek(_ delta: Int) {
        commitEditing()
        selected = nil
        withAnimation(.easeInOut(duration: 0.2)) { weekOffset += delta }
    }

    private var weekStats: some View {
        let week = store.entries(inWeekOf: viewDate)
        let todos = week.filter { $0.kind == .todo }.count
        let fixed = week.filter { $0.kind == .fixed }.count
        let planned = week.reduce(0.0) { $0 + (store.slot($1.slotID)?.duration ?? 0) }

        return HStack(spacing: 18) {
            miniStat("\(todos)", "To-dos", "checklist")
            miniStat("\(fixed)", "Fixed", "pin")
            miniStat(Fmt.duration(planned), "Planned", "clock")
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(.softRegular))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Color.primary.opacity(0.06)))
    }

    private func miniStat(_ value: String, _ label: String, _ icon: String) -> some View {
        VStack(spacing: 2) {
            Text(value).font(.system(size: 18, weight: .bold, design: .rounded))
            Label(label, systemImage: icon).font(.caption2).foregroundStyle(.secondary)
        }
    }

    private func nowCard(now: Date, today: Int, currentSlot: TimeSlot?, slots: [TimeSlot]) -> some View {
        let minute = Cal.minuteOfDay(now)
        let entry = currentSlot.flatMap { store.entry(weekday: today, slotID: $0.id, inWeekOf: now) }
        let next = slots.first { $0.startMinute > minute && store.entry(weekday: today, slotID: $0.id, inWeekOf: now) != nil }
        let active = currentSlot != nil

        return VStack(alignment: .leading, spacing: 6) {
            if let slot = currentSlot {
                let progress = Double(minute - slot.startMinute) / Double(max(1, slot.endMinute - slot.startMinute))
                HStack {
                    Text("NOW · \(slot.title)").font(.system(size: 11, weight: .bold)).tracking(1.2)
                    Spacer()
                    Text("\(slot.endMinute - minute)m left").font(.caption.monospacedDigit())
                }
                .opacity(0.85)
                Text(entry?.title ?? "Free slot")
                    .font(font.font(size: 17, weight: .semibold))
                    .lineLimit(1)
                ProgressView(value: min(1, max(0, progress)))
                    .tint(.white)
                if let entry, entry.kind == .todo {
                    Button {
                        timer.studyNow(.schedule(entry.id))
                        router.selection = .timer
                    } label: {
                        Label("Study now", systemImage: "play.fill").font(.caption.weight(.semibold))
                    }
                    .buttonStyle(.plain)
                    .disabled(timer.isActive)
                }
            } else {
                Text("OUTSIDE SCHEDULE HOURS").font(.system(size: 11, weight: .bold)).tracking(1.2)
                    .foregroundStyle(.secondary)
                if let next, let e = store.entry(weekday: today, slotID: next.id, inWeekOf: now) {
                    Text("Next: \(e.title)").font(font.font(size: 16, weight: .semibold)).lineLimit(1)
                    Text("Starts at \(Fmt.slotTime(next.startMinute))").font(.caption).foregroundStyle(.secondary)
                } else {
                    Text("Nothing else today").font(font.font(size: 16, weight: .semibold))
                    Text("Enjoy the free time ✨").font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .foregroundStyle(active ? Color.white : Color.primary)
        .padding(14)
        .frame(width: 270, alignment: .leading)
        .background {
            let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
            if active {
                shape.fill(LinearGradient(colors: [style.accent, style.accent.opacity(0.7)],
                                          startPoint: .topLeading, endPoint: .bottomTrailing))
                    .shadow(color: style.accent.opacity(0.45), radius: 12, y: 5)
            } else {
                shape.fill(.softRegular)
                    .overlay(shape.strokeBorder(Color.primary.opacity(0.06)))
            }
        }
    }

    // MARK: Board

    // MARK: Timeline board: a row per day, time runs left to right, every cell is as long as its class

    private struct Block: Identifiable {
        let entry: ScheduleEntry?
        let key: CellKey
        let slot: TimeSlot
        var lane = 0
        var id: String { "\(key.weekday)|\(key.slotID)" }
    }

    /// Cells of one day with their lane (cells that overlap in time sit one above the other)
    private func blocks(day: Int, viewDate: Date) -> (list: [Block], lanes: Int) {
        var list: [Block] = []
        for e in store.entries(inWeekOf: viewDate) where e.weekday == day {
            guard let slot = store.slot(e.slotID), !slot.isAnytime else { continue }
            list.append(Block(entry: e, key: CellKey(weekday: day, slotID: e.slotID), slot: slot))
        }
        // a cell that is being typed into, or only selected, and has no entry yet
        for k in [editing, selected] {
            if let k, k.weekday == day, !list.contains(where: { $0.key == k }), let slot = store.slot(k.slotID), !slot.isAnytime {
                list.append(Block(entry: nil, key: k, slot: slot))
            }
        }
        list.sort { ($0.slot.startMinute, $0.slot.endMinute) < ($1.slot.startMinute, $1.slot.endMinute) }
        var laneEnds: [Int] = []
        for i in list.indices {
            if let l = laneEnds.firstIndex(where: { $0 <= list[i].slot.startMinute }) { list[i].lane = l; laneEnds[l] = list[i].slot.endMinute }
            else { list[i].lane = laneEnds.count; laneEnds.append(list[i].slot.endMinute) }
        }
        return (list, max(1, laneEnds.count))
    }

    /// The hours shown: 6:00 to 22:00, wider if a cell needs it
    private func timeRange(viewDate: Date) -> (lo: Int, hi: Int) {
        var lo = 6 * 60, hi = 22 * 60
        var slots = store.entries(inWeekOf: viewDate).compactMap { store.slot($0.slotID) }
        for k in [editing, selected] { if let k, let s = store.slot(k.slotID) { slots.append(s) } }
        for s in slots where !s.isAnytime {
            lo = min(lo, s.startMinute / 60 * 60)
            hi = max(hi, (s.endMinute + 59) / 60 * 60)
        }
        return (max(0, lo), min(24 * 60, hi))
    }

    private func board(now: Date, viewDate: Date, today: Int, currentSlot: TimeSlot?, slots: [TimeSlot]) -> some View {
        let week = Cal.persian.dateInterval(of: .weekOfYear, for: viewDate)!
        let minute = Cal.minuteOfDay(now)
        let range = timeRange(viewDate: viewDate)
        let labelW: CGFloat = 118
        let gap = style.spacing

        return GeometryReader { geo in
            let avail = max(320, geo.size.width - labelW - gap - (style.fill == .grid ? 28 : 32))
            let ppm = max(0.7, avail / CGFloat(range.hi - range.lo))
            let width = ppm * CGFloat(range.hi - range.lo)
            let totalLanes = max(7, (0..<7).reduce(0) { $0 + blocks(day: $1, viewDate: viewDate).lanes })
            let laneH = max(54, min(96, (geo.size.height - 70 - gap * 7) / CGFloat(totalLanes)))
            ScrollView([.horizontal, .vertical], showsIndicators: false) {
                VStack(spacing: gap) {
                    HStack(spacing: gap) {
                        Color.clear.frame(width: labelW, height: 1)
                        hourAxis(range: range, ppm: ppm, now: today >= 0 ? minute : nil).frame(width: width, height: 24)
                    }
                    ForEach(0..<7, id: \.self) { day in
                        let date = Cal.persian.date(byAdding: .day, value: day, to: week.start) ?? now
                        let b = blocks(day: day, viewDate: viewDate)
                        HStack(spacing: gap) {
                            dayLabel(day: day, date: date, isToday: day == today)
                            dayTrack(day: day, date: date, blocks: b.list, lanes: b.lanes, range: range, ppm: ppm, laneH: laneH,
                                     isToday: day == today, minute: minute, viewDate: viewDate)
                                .frame(width: width, height: laneH * CGFloat(b.lanes))
                        }
                    }
                }
                .padding(style.fill == .grid ? 14 : 16)
                .frame(minWidth: geo.size.width, minHeight: geo.size.height, alignment: .topLeading)
            }
            .background {
                if style.fill != .grid {
                    RoundedRectangle(cornerRadius: 22, style: .continuous)
                        .fill(scheme == .light ? AnyShapeStyle(style.accent.opacity(0.13)) : AnyShapeStyle(.softRegular))
                        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(scheme == .light ? style.accent.opacity(0.25) : Color.primary.opacity(0.07)))
                        .shadow(color: .black.opacity(0.08), radius: 18, y: 8)
                }
            }
        }
        .frame(maxHeight: .infinity)
    }

    private func hourAxis(range: (lo: Int, hi: Int), ppm: CGFloat, now: Int?) -> some View {
        let step = ppm * 60 < 34 ? 2 : 1
        return ZStack(alignment: .topLeading) {
            ForEach(Array(stride(from: range.lo, through: range.hi, by: 60 * step)).filter { m in
                guard let now, now >= range.lo, now <= range.hi else { return true }
                return abs(m - now) * Int(ppm * 100) > 44 * 100   // hide an hour label the "now" pill would cover
            }, id: \.self) { m in
                VStack(spacing: 2) {
                    Text(String(format: "%d:00", m / 60))
                        .font(.system(size: 11, weight: .semibold, design: .rounded).monospacedDigit())
                        .foregroundStyle(.secondary)
                    Rectangle().fill(Color.primary.opacity(0.18)).frame(width: 1, height: 5)
                }
                .fixedSize()
                .position(x: CGFloat(m - range.lo) * ppm, y: 12)
            }
            if let now, now >= range.lo, now <= range.hi {
                Text(String(format: "%d:%02d", now / 60, now % 60))
                    .font(.system(size: 10, weight: .bold, design: .rounded).monospacedDigit())
                    .foregroundStyle(.white)
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background(Capsule().fill(style.accent.gradient))
                    .fixedSize()
                    .position(x: CGFloat(now - range.lo) * ppm, y: 12)
            }
        }
    }

    private func snapped(_ x: CGFloat, range: (lo: Int, hi: Int), ppm: CGFloat) -> Int {
        let m = range.lo + Int((x / ppm).rounded())
        return min(range.hi, max(range.lo, Int((Double(m) / 15).rounded()) * 15))
    }

    /// One day: a soft rounded track with hour lines, the cells, and the empty space where you click (one hour) or drag (any length) to add a cell
    private func dayTrack(day: Int, date: Date, blocks: [Block], lanes: Int, range: (lo: Int, hi: Int), ppm: CGFloat, laneH: CGFloat,
                          isToday: Bool, minute: Int, viewDate: Date) -> some View {
        let shape = RoundedRectangle(cornerRadius: max(12, style.corner + 4), style: .continuous)
        let h = laneH * CGFloat(lanes)
        return ZStack(alignment: .topLeading) {
            shape.fill(isToday ? AnyShapeStyle(style.accent.opacity(scheme == .light ? 0.16 : 0.10))
                              : AnyShapeStyle(scheme == .light ? Color.white.opacity(0.75) : Color.primary.opacity(0.04)))
            shape.strokeBorder(isToday ? style.accent.opacity(0.55) : Color.primary.opacity(scheme == .light ? 0.12 : 0.06), lineWidth: isToday ? 1.5 : 1)
            // half hours (dotted) and hours (solid)
            ForEach(Array(stride(from: range.lo + 30, to: range.hi, by: 60)), id: \.self) { m in
                Path { p in p.move(to: CGPoint(x: 0, y: 10)); p.addLine(to: CGPoint(x: 0, y: h - 10)) }
                    .stroke(Color.primary.opacity(0.06), style: StrokeStyle(lineWidth: 1, dash: [2, 5]))
                    .offset(x: CGFloat(m - range.lo) * ppm)
            }
            ForEach(Array(stride(from: range.lo + 60, to: range.hi, by: 60)), id: \.self) { m in
                Rectangle().fill(Color.primary.opacity(scheme == .light ? 0.14 : 0.09)).frame(width: 1, height: max(0, h - 16))
                    .offset(x: CGFloat(m - range.lo) * ppm, y: 8)
            }
            Color.clear.contentShape(Rectangle())
                .onContinuousHover { phase in
                    switch phase {
                    case .active(let p): ghost = (day, min(range.hi - 60, snapped(p.x, range: range, ppm: ppm)))
                    case .ended: if ghost?.day == day { ghost = nil }
                    }
                }
                .gesture(DragGesture(minimumDistance: 0).onEnded { v in
                    let a = snapped(v.startLocation.x, range: range, ppm: ppm), b = snapped(v.location.x, range: range, ppm: ppm)
                    var start = min(a, b), end = max(a, b)
                    if end - start < 15 { start = min(a, range.hi - 60); end = start + 60 }
                    createBlock(day: day, start: start, end: end)
                })
            if let g = ghost, g.day == day, blocks.allSatisfy({ !($0.slot.startMinute < g.minute + 60 && $0.slot.endMinute > g.minute) || $0.lane != 0 }) {
                RoundedRectangle(cornerRadius: style.corner, style: .continuous)
                    .strokeBorder(style.accent.opacity(0.55), style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
                    .background(RoundedRectangle(cornerRadius: style.corner, style: .continuous).fill(style.accent.opacity(0.08)))
                    .overlay {
                        HStack(spacing: 4) {
                            Image(systemName: "plus")
                            Text(String(format: "%d:%02d", g.minute / 60, g.minute % 60)).monospacedDigit()
                        }
                        .font(.system(size: 11, weight: .bold, design: .rounded)).foregroundStyle(style.accent)
                    }
                    .frame(width: 60 * ppm - 3, height: laneH - 8)
                    .offset(x: CGFloat(g.minute - range.lo) * ppm + 1, y: 4)
                    .allowsHitTesting(false)
            }
            ForEach(blocks) { blk in
                let w = max(24, CGFloat(blk.slot.endMinute - blk.slot.startMinute) * ppm - 3)
                cellView(blk, date: date, day: day, isToday: isToday, minute: minute, viewDate: viewDate)
                    .frame(width: w, height: laneH - 8)
                    .offset(x: CGFloat(blk.slot.startMinute - range.lo) * ppm + 1, y: CGFloat(blk.lane) * laneH + 4)
            }
            if isToday, minute >= range.lo, minute <= range.hi {
                Capsule().fill(style.accent).frame(width: 2.5, height: max(0, h - 8))
                    .offset(x: CGFloat(minute - range.lo) * ppm - 1, y: 4).allowsHitTesting(false)
            }
        }
        .clipShape(shape)
    }

    private func cellView(_ blk: Block, date: Date, day: Int, isToday: Bool, minute: Int, viewDate: Date) -> some View {
        let key = blk.key, entry = blk.entry, slot = blk.slot
        let isNow = isToday && minute >= slot.startMinute && minute < slot.endMinute
        return ScheduleCellView(
            entry: entry,
            colorHex: editing == key ? editColor : store.colorHex(of: entry),
            category: nil,
            recurrence: entry?.recurrence,
            template: template,
            font: font,
            fontSize: store.settings.scheduleFontSize,
            isEditing: editing == key,
            isSelected: selected == key,
            isHovered: hovered == key,
            isNow: isNow,
            isTodayRow: isToday,
            isDone: entry.map { $0.kind == .todo && store.isDone(.schedule($0.id), on: date) } ?? false,
            isSkipped: entry.map { $0.kind == .todo && store.isSkipped(.schedule($0.id), on: date) } ?? false,
            slotProgress: isNow ? Double(minute - slot.startMinute) / Double(max(1, slot.endMinute - slot.startMinute)) : nil,
            draft: $draft,
            onCommit: { commit(key) },
            onCancel: { cancel(key) },
            onToggleDone: entry.map { e in { store.tapStatus(.schedule(e.id), on: date) } },
            onStart: entry.map { e in { timer.studyNow(.schedule(e.id)); router.selection = .timer } }
        )
        .overlay(alignment: .bottomTrailing) {
            Text(String(format: "%d:%02d–%d:%02d", slot.startMinute / 60, slot.startMinute % 60, slot.endMinute / 60, slot.endMinute % 60))
                .font(.system(size: 9, weight: .semibold, design: .rounded).monospacedDigit())
                .foregroundStyle(.secondary).padding(.horizontal, 5).padding(.bottom, 2)
                .allowsHitTesting(false).lineLimit(1).minimumScaleFactor(0.6)
        }
        .popover(isPresented: Binding(get: { infoKey == key && entry != nil && editing == nil },
                                      set: { if !$0 && infoKey == key { infoKey = nil; infoPinned = false; overInfo = false } }), arrowEdge: .bottom) {
            if let entry {
                ScheduleHoverCard(entryID: entry.id, isDone: store.isDone(.schedule(entry.id), on: date),
                                  onStart: { infoKey = nil; timer.studyNow(.schedule(entry.id)); router.selection = .timer },
                                  onEdit: { infoKey = nil; infoPinned = false; beginEditing(key) })
                    .onHover { inside in overInfo = inside; if !inside { closeInfoSoon(key) } }
                    .simultaneousGesture(TapGesture().onEnded { infoPinned = true })
            }
        }
        .onTapGesture {
            infoTask?.cancel(); infoPinned = false
            if entry != nil { infoKey = (infoKey == key ? nil : key) } else { infoKey = nil }
            selected = key
        }
        .onHover { inside in
            if inside { hovered = key; infoTask?.cancel() }
            else { if hovered == key { hovered = nil }; closeInfoSoon(key) }
        }
        .contextMenu { contextMenu(key: key, entry: entry) }
    }

    /// A new cell from a click or a drag: the small window asks for its title, times and repeat
    private func createBlock(day: Int, start: Int, end: Int) {
        sheet = CellSheetTarget(mode: .new(day: day, start: start, end: end), viewDate: viewDate)
    }

    /// "Odd weeks: Robotics" for a slot that is empty this week but used in other weeks
    private func otherWeeks(day: Int, slotID: UUID) -> String? {
        let others = store.schedule.filter { $0.weekday == day && $0.slotID == slotID && ($0.recurrence == .even || $0.recurrence == .odd) }
        guard !others.isEmpty else { return nil }
        return others.map { "\($0.recurrence.title): \($0.title)" }.joined(separator: "\n")
    }

    private func slotHeader(_ slot: TimeSlot, isCurrent: Bool) -> some View {
        Text(slot.title)
            .font(.system(size: 12, weight: .semibold, design: .rounded).monospacedDigit())
            .foregroundStyle(isCurrent ? Color.white : Color.secondary)
            .padding(.horizontal, style.pillHeaders ? 10 : 0)
            .padding(.vertical, style.pillHeaders ? 5 : 0)
            .background {
                if style.pillHeaders || isCurrent {
                    Capsule().fill(isCurrent ? AnyShapeStyle(style.accent.gradient) : AnyShapeStyle(Color.primary.opacity(0.06)))
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.bottom, 4)
    }

    private func dayLabel(day: Int, date: Date, isToday: Bool) -> some View {
        VStack(alignment: .trailing, spacing: 2) {
            Text(Cal.weekdayNames[day])
                .font(font.font(size: 14, weight: .semibold))
            Text(Fmt.date(date, "MMM d", store.settings.primaryCalendar))
                .font(.caption2)
                .opacity(0.7)
        }
        .foregroundStyle(isToday ? Color.white : (day == 6 ? Color.red.opacity(0.85) : Color.primary))
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background {
            if isToday {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(style.accent.gradient)
                    .shadow(color: style.accent.opacity(0.4), radius: 6, y: 2)
            }
        }
        .frame(width: 118, alignment: .trailing)
    }

    // MARK: Toolbar

    private var toolbar: some View {
        @Bindable var store = store
        // Scrolls sideways when the window is narrow, so it never squeezes the sidebar
        return ScrollView(.horizontal, showsIndicators: false) { HStack(spacing: 14) {
            HStack(spacing: 12) {
                HStack(spacing: 6) {
                    Button { store.settings.scheduleFontSize = max(10, store.settings.scheduleFontSize - 1) } label: {
                        Image(systemName: "textformat.size.smaller")
                    }
                    .buttonStyle(.borderless)
                    .help("Smaller text")
                    Slider(value: Binding(get: { store.settings.scheduleFontSize },
                                          set: { store.settings.scheduleFontSize = $0.rounded() }),
                           in: 10...28)
                        .frame(width: 90)
                        .controlSize(.small)
                    Button { store.settings.scheduleFontSize = min(28, store.settings.scheduleFontSize + 1) } label: {
                        Image(systemName: "textformat.size.larger")
                    }
                    .buttonStyle(.borderless)
                    .help("Larger text")
                    Text("\(Int(store.settings.scheduleFontSize))pt")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .frame(width: 30)
                }

                divider

                Menu {
                    Picker("Template", selection: $store.settings.template) {
                        ForEach(ScheduleTemplate.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.inline)
                } label: {
                    Label(template.title, systemImage: "paintpalette")
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .help("Design template")

                Menu {
                    Picker("Appearance", selection: $store.settings.appearance) {
                        ForEach(Appearance.allCases) { Label($0.title, systemImage: $0.icon).tag($0) }
                    }
                    .pickerStyle(.inline)
                } label: {
                    Image(systemName: store.settings.appearance.icon)
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .help("Light / Dark mode")

                Button { confirmClearTodos = true } label: { Image(systemName: "trash") }
                    .buttonStyle(.borderless)
                    .help("Clear every to-do from the weekly schedule (classes stay)")
                    .disabled(!store.schedule.contains { $0.kind == .todo })
                    .confirmationDialog("Clear all \(store.schedule.filter { $0.kind == .todo }.count) to-dos from the weekly schedule?", isPresented: $confirmClearTodos) {
                        Button("Clear all to-dos", role: .destructive) { store.clearScheduleTodos() }
                    } message: { Text("Every To-do cell in every week goes, with its done marks. Fixed cells (classes) stay. A copy of your data is kept next to it first.") }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 9)
            .background(Capsule().fill(.softRegular))
            .overlay(Capsule().strokeBorder(Color.primary.opacity(0.07)))
            .shadow(color: .black.opacity(0.1), radius: 10, y: 4)

            Text("Click or drag on a day to add a cell · click a cell to see it, right-click to edit")
                .font(.caption)
                .foregroundStyle(.tertiary)
                .lineLimit(1)
                .fixedSize()
                .help("Right-click a cell to edit it, change its type or colour, clear it, or study it now")
        }
        .padding(.vertical, 12).padding(.horizontal, 4)
        }
        .padding(.vertical, -12)
    }

    /// Close the card shortly after the mouse leaves the cell, unless it moved onto the card (or the member is using it)
    private func closeInfoSoon(_ key: CellKey) {
        infoTask?.cancel()
        infoTask = Task {
            try? await Task.sleep(for: .milliseconds(220))
            if !Task.isCancelled, infoKey == key, hovered != key, !overInfo, !infoPinned { infoKey = nil }
        }
    }

    private func timePicker(_ title: String, minutes: Int, set: @escaping (Int) -> Void) -> some View {
        HStack(spacing: 4) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            DatePicker("", selection: Binding(
                get: { Cal.gregorian.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: Date()) ?? Date() },
                set: { d in
                    let c = Cal.gregorian.dateComponents([.hour, .minute], from: d)
                    set((c.hour ?? 0) * 60 + (c.minute ?? 0))
                }), displayedComponents: .hourAndMinute)
                .labelsHidden().fixedSize()
        }
        .help("Any start and end time, for example 9:15 to 10:45")
    }

    private func moveSelected(_ e: ScheduleEntry, start: Int, end: Int) {
        guard end > start, store.moveEntryTime(e.id, start: start, end: end),
              let updated = store.entry(e.id) else { return }
        selected = CellKey(weekday: updated.weekday, slotID: updated.slotID)
    }

    private var divider: some View {
        Rectangle().fill(Color.primary.opacity(0.12)).frame(width: 1, height: 20)
    }

    // MARK: Context menu

    @ViewBuilder
    private func contextMenu(key: CellKey, entry: ScheduleEntry?) -> some View {
        Button("Edit") { beginEditing(key) }
        if let entry { Button("Copy") { store.copyEntry(entry.id) } }
        Button(entry == nil ? "Paste" : "Paste (replace this)") { store.pasteIntoCell(weekday: key.weekday, slotID: key.slotID, weekOf: viewDate) }
            .disabled(!store.hasTodoClip)
        if let entry {
            Picker("Type", selection: Binding(
                get: { entry.kind },
                set: { k in store.updateEntry(entry.id) { $0.kind = k } }
            )) {
                ForEach(EntryKind.allCases) { Text($0.title).tag($0) }
            }
            Picker("Repeat", selection: Binding(
                get: { entry.recurrence },
                set: { r in store.setRecurrence(r, for: entry.id, viewingWeekOf: viewDate) }
            )) {
                ForEach(Recurrence.allCases) { Text($0.title).tag($0) }
            }
            Picker("Category", selection: Binding(
                get: { entry.categoryID },
                set: { id in store.updateEntry(entry.id) { $0.categoryID = id } }
            )) {
                Text("No category").tag(UUID?.none)
                ForEach(store.orderedCategories) { Text(store.categoryLabel($0.id) ?? $0.name).tag(Optional($0.id)) }
            }
            Menu("Colour") {
                Button("Template colour") { store.updateEntry(entry.id) { $0.colorHex = nil } }
                ForEach(store.settings.cellPalette, id: \.self) { hex in
                    Button(hex) { store.updateEntry(entry.id) { $0.colorHex = hex } }
                }
            }
            if entry.kind == .todo {
                Divider()
                StatusMenuItems(ref: .schedule(entry.id), day: store.occurrence(of: entry, inWeekOf: viewDate))
                Button("Study This Now") {
                    timer.studyNow(.schedule(entry.id))
                    router.selection = .timer
                }
            }
            Divider()
            Button("Clear Cell", role: .destructive) {
                store.deleteEntry(entry.id)
                if selected == key { selected = nil }
            }
        }
    }

    // MARK: Editing

    private var selectedEntry: ScheduleEntry? {
        selected.flatMap { store.entry(weekday: $0.weekday, slotID: $0.slotID, inWeekOf: viewDate) }
    }

    private var kindBinding: Binding<EntryKind> {
        Binding(
            get: { selectedEntry?.kind ?? newKind },
            set: { k in
                newKind = k
                if let e = selectedEntry { store.updateEntry(e.id) { $0.kind = k } }
            }
        )
    }

    private var recurrenceBinding: Binding<Recurrence> {
        Binding(
            get: { selectedEntry?.recurrence ?? newRecurrence },
            set: { r in
                newRecurrence = r
                if let e = selectedEntry { store.setRecurrence(r, for: e.id, viewingWeekOf: viewDate) }
            }
        )
    }

    private var categoryBinding: Binding<UUID?> {
        Binding(
            get: { selectedEntry?.categoryID ?? newCategory },
            set: { id in
                newCategory = id
                if let e = selectedEntry { store.updateEntry(e.id) { $0.categoryID = id } }
            }
        )
    }

    /// Open the small window for this cell (a new one if the cell is empty)
    private func beginEditing(_ key: CellKey) {
        selected = key
        if let e = store.entry(weekday: key.weekday, slotID: key.slotID, inWeekOf: viewDate) {
            sheet = CellSheetTarget(mode: .edit(entryID: e.id), viewDate: viewDate)
        } else if let slot = store.slot(key.slotID) {
            sheet = CellSheetTarget(mode: .new(day: key.weekday, start: slot.startMinute, end: slot.endMinute), viewDate: viewDate)
        }
    }

    private func commitEditing() {
        if let editing { commit(editing) }
    }

    private func commit(_ key: CellKey) {
        // Ignore late callbacks from an editor that is already gone
        guard editing == key else { return }
        store.setCell(weekday: key.weekday, slotID: key.slotID, weekOf: viewDate, text: draft,
                      colorHex: editColor, kind: newKind, categoryID: newCategory, recurrence: newRecurrence)
        editing = nil
        if pendingSlots.remove(key.slotID) != nil { store.removeSlotIfUnused(key.slotID); if selected == key, store.entry(weekday: key.weekday, slotID: key.slotID, inWeekOf: viewDate) == nil { selected = nil } }
    }

    private func cancel(_ key: CellKey) {
        guard editing == key else { return }
        editing = nil
        if pendingSlots.remove(key.slotID) != nil { store.removeSlotIfUnused(key.slotID); if selected == key { selected = nil } }
    }

    private func applyColor(_ hex: String?) {
        paletteColor = hex
        if editing != nil {
            editColor = hex
        } else if let e = selectedEntry {
            store.updateEntry(e.id) { $0.colorHex = hex }
        }
    }
}

// MARK: - Cell

/// One cell of the schedule, drawn in the style of the chosen template
struct ScheduleCellView: View {
    let entry: ScheduleEntry?
    let colorHex: String?
    var category: Category?
    var recurrence: Recurrence?
    let template: ScheduleTemplate
    let font: FontChoice
    let fontSize: Double
    var isEditing = false
    var isSelected = false
    var isHovered = false
    var isNow = false
    var isTodayRow = false
    var isDone = false
    var isSkipped = false
    var slotProgress: Double?
    var draft: Binding<String> = .constant("")
    var onCommit: () -> Void = {}
    var onCancel: () -> Void = {}
    var onToggleDone: (() -> Void)?
    /// Study this now (shown on to-do cells while the mouse is over them)
    var onStart: (() -> Void)?
    var minHeight: CGFloat = 54
    var showBadge = true

    private var style: TemplateStyle { template.style }
    private var hasContent: Bool { entry != nil || isEditing }
    private var hex: String { colorHex ?? template.defaultCellColor }
    private var color: Color { Color(hex: hex) }
    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: style.corner, style: .continuous) }

    private var textColor: Color {
        guard hasContent else { return .primary }
        switch style.fill {
        case .gradient: return Color.isLight(hex: hex) ? Color.black.opacity(0.8) : .white
        case .neon: return color
        default: return .primary
        }
    }

    private var nsTextColor: NSColor {
        switch style.fill {
        case .gradient: return Color.isLight(hex: hex) ? NSColor.black.withAlphaComponent(0.85) : .white
        case .neon: return NSColor(color)
        default: return .labelColor
        }
    }

    var body: some View {
        ZStack {
            background

            if isEditing {
                CellTextEditor(text: draft,
                               font: font.nsFont(size: fontSize, weight: .semibold),
                               textColor: nsTextColor,
                               onCommit: onCommit,
                               onCancel: onCancel)
                    .padding(4)
            } else if let entry {
                VStack(spacing: 3) {
                    Text(entry.text)
                        .font(font.font(size: fontSize, weight: .semibold))
                        .multilineTextAlignment(.center)
                        .strikethrough(isDone || isSkipped)
                        .minimumScaleFactor(0.5)
                        .lineLimit(5)
                    if let category {
                        HStack(spacing: 3) {
                            Image(systemName: "tag.fill").font(.system(size: max(7, fontSize * 0.5)))
                            Text(category.name).lineLimit(1)
                        }
                        .font(.system(size: max(9, fontSize * 0.68), weight: .medium))
                        .opacity(0.75)
                    }
                }
                .foregroundStyle(textColor)
                .opacity(isDone || isSkipped ? 0.6 : 1)
                .padding(.top, showBadge && recurrence?.badge != nil ? 10 : 0)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 10)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)

                if showBadge { badge(entry) }

                if isHovered, entry.kind == .todo, let onStart, !isDone {
                    VStack { Spacer(); HStack { Spacer()
                        Button(action: onStart) { Image(systemName: "play.circle.fill").font(.system(size: 15)).foregroundStyle(textColor.opacity(0.9)) }
                            .buttonStyle(.plain).help(entry.minutes.map { "Study this now — \($0)-minute Pomodoro" } ?? "Study this now")
                    } }.padding(5)
                }
            } else if isHovered {
                Image(systemName: "plus")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(style.accent.opacity(0.8))
            }

            if let slotProgress {
                VStack {
                    Spacer()
                    GeometryReader { geo in
                        Capsule().fill(textColor.opacity(0.18))
                            .overlay(alignment: .leading) {
                                Capsule().fill(hasContent ? textColor.opacity(0.85) : style.accent)
                                    .frame(width: geo.size.width * min(1, max(0, slotProgress)))
                            }
                    }
                    .frame(height: 3)
                }
                .padding(.horizontal, 10)
                .padding(.bottom, 6)
            }
        }
        .frame(maxWidth: .infinity, minHeight: minHeight, maxHeight: .infinity)
        .overlay {
            if style.fill == .grid {
                Rectangle().stroke(Color.secondary.opacity(0.35), lineWidth: 0.5)
            }
        }
        .overlay {
            if isNow {
                shape.strokeBorder(style.accent, lineWidth: 2.5)
                    .shadow(color: style.accent, radius: 8)
                    .phaseAnimator([0.45, 1.0]) { view, phase in view.opacity(phase) } animation: { _ in
                        .easeInOut(duration: 1.3)
                    }
            } else if isEditing || isSelected {
                shape.strokeBorder(style.accent, lineWidth: 2)
            }
        }
        .shadow(color: style.shadow && hasContent ? color.opacity(0.3) : .clear, radius: 6, y: 3)
        .scaleEffect(isHovered && hasContent && !isEditing && style.fill != .grid ? 1.03 : 1)
        .animation(.spring(duration: 0.25), value: isHovered)
        .contentShape(shape)
    }

    @ViewBuilder
    private var background: some View {
        if !hasContent {
            if style.fill == .grid {
                Rectangle().fill(isTodayRow ? style.accent.opacity(0.07) : Color.softCard)
            } else {
                shape.fill(isTodayRow ? style.accent.opacity(0.08) : Color.primary.opacity(0.035))
                    .overlay(shape.strokeBorder(isHovered ? style.accent.opacity(0.6) : Color.primary.opacity(0.08),
                                                style: StrokeStyle(lineWidth: 1, dash: [4, 4])))
            }
        } else {
            switch style.fill {
            case .gradient:
                shape.fill(LinearGradient(colors: [color, color.opacity(0.72)],
                                          startPoint: .topLeading, endPoint: .bottomTrailing))
                    .overlay(shape.strokeBorder(Color.white.opacity(0.22), lineWidth: 1))
            case .tint:
                shape.fill(color.opacity(0.22))
                    .overlay(shape.strokeBorder(color.opacity(0.4), lineWidth: 1))
            case .neon:
                shape.fill(color.opacity(0.08))
                    .overlay(shape.strokeBorder(color, lineWidth: 1.5))
                    .shadow(color: color.opacity(0.7), radius: 6)
            case .card:
                shape.fill(Color.softCard)
                    .overlay(alignment: .leading) { Rectangle().fill(color).frame(width: 5) }
                    .clipShape(shape)
                    .overlay(shape.strokeBorder(Color.primary.opacity(0.08)))
            case .glass:
                shape.fill(.softThin)
                    .overlay(shape.fill(color.opacity(0.28)))
                    .overlay(shape.strokeBorder(Color.white.opacity(0.35), lineWidth: 1))
            case .paper:
                // a sheet of ruled paper: faint blue lines, a coloured margin line on the left
                shape.fill(Color.softCard)
                    .overlay {
                        Canvas { ctx, size in
                            var y: CGFloat = 14
                            while y < size.height {
                                ctx.stroke(Path { $0.move(to: CGPoint(x: 0, y: y)); $0.addLine(to: CGPoint(x: size.width, y: y)) },
                                           with: .color(Color(hex: "#93C5FD").opacity(0.45)), lineWidth: 0.6)
                                y += 14
                            }
                            ctx.stroke(Path { $0.move(to: CGPoint(x: 9, y: 0)); $0.addLine(to: CGPoint(x: 9, y: size.height)) },
                                       with: .color(color.opacity(0.85)), lineWidth: 1.4)
                        }
                    }
                    .clipShape(shape)
                    .overlay(shape.strokeBorder(Color.primary.opacity(0.1)))
            case .outline:
                shape.fill(color.opacity(0.06))
                    .overlay(shape.strokeBorder(color.opacity(0.9), lineWidth: 1))
                    .shadow(color: color.opacity(0.35), radius: 4)
            case .grid:
                Rectangle().fill(color.opacity(0.3))
            }
        }
    }

    /// Pin for fixed cells, a tickable circle for to-dos
    @ViewBuilder
    private func badge(_ entry: ScheduleEntry) -> some View {
        let icon = entry.kind == .fixed ? "pin.fill" : (isSkipped ? "xmark.circle.fill" : (isDone ? "checkmark.circle.fill" : "circle"))
        let image = Image(systemName: icon)
            .font(.system(size: entry.kind == .fixed ? 8 : 11, weight: .semibold))
            .foregroundStyle(isSkipped ? Color.orange : (isDone ? Color.green : textColor.opacity(0.65)))
            .rotationEffect(.degrees(entry.kind == .fixed ? 45 : 0))
        VStack {
            HStack {
                if let badge = recurrence?.badge {
                    Text(badge)
                        .font(.system(size: 7.5, weight: .heavy))
                        .tracking(0.6)
                        .padding(.horizontal, 4)
                        .padding(.vertical, 1.5)
                        .background(Capsule().fill(textColor.opacity(0.18)))
                        .foregroundStyle(textColor.opacity(0.85))
                        .help(recurrence?.title ?? "")
                }
                Spacer()
                if entry.kind == .todo, let onToggleDone {
                    Button(action: onToggleDone) { image }
                        .buttonStyle(.plain)
                        .help(isDone ? "Mark as not done" : "Mark as done for this day")
                } else {
                    image.help(entry.kind == .fixed ? "Fixed" : "To-do")
                }
            }
            Spacer()
        }
        .padding(6)
    }
}

// MARK: - Editor

/// Multi-line cell editor, text centred both ways.
/// Enter saves, Shift+Enter inserts a new line, Esc cancels.
struct CellTextEditor: NSViewRepresentable {
    @Binding var text: String
    var font: NSFont
    var textColor: NSColor
    var onCommit: () -> Void
    var onCancel: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> CenteredTextView {
        let tv = CenteredTextView(frame: .zero)
        tv.delegate = context.coordinator
        tv.drawsBackground = false
        tv.isRichText = false
        tv.allowsUndo = true
        tv.isVerticallyResizable = false
        tv.isHorizontallyResizable = false
        tv.textContainer?.widthTracksTextView = true
        tv.textContainer?.lineFragmentPadding = 0
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        tv.defaultParagraphStyle = paragraph
        tv.typingAttributes = [.font: font, .foregroundColor: textColor, .paragraphStyle: paragraph]
        tv.font = font
        tv.textColor = textColor
        tv.insertionPointColor = textColor
        tv.string = text
        tv.alignment = .center
        DispatchQueue.main.async {
            tv.window?.makeFirstResponder(tv)
            tv.setSelectedRange(NSRange(location: (tv.string as NSString).length, length: 0))
            tv.recenter()
        }
        return tv
    }

    func updateNSView(_ tv: CenteredTextView, context: Context) {
        context.coordinator.parent = self
        if tv.string != text { tv.string = text }
        if tv.font != font { tv.font = font }
        tv.textColor = textColor
        tv.insertionPointColor = textColor
        tv.alignment = .center
        tv.recenter()
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: CellTextEditor
        private var finished = false

        init(_ parent: CellTextEditor) { self.parent = parent }

        func textDidChange(_ notification: Notification) {
            guard let tv = notification.object as? NSTextView else { return }
            parent.text = tv.string
        }

        func textView(_ textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            switch selector {
            case #selector(NSResponder.insertNewline(_:)):
                if NSApp.currentEvent?.modifierFlags.contains(.shift) == true {
                    textView.insertNewlineIgnoringFieldEditor(nil)
                } else {
                    finish(commit: true)
                }
                return true
            case #selector(NSResponder.insertLineBreak(_:)):
                textView.insertNewlineIgnoringFieldEditor(nil)
                return true
            case #selector(NSResponder.cancelOperation(_:)):
                finish(commit: false)
                return true
            default:
                return false
            }
        }

        func textDidEndEditing(_ notification: Notification) {
            finish(commit: true)
        }

        private func finish(commit: Bool) {
            guard !finished else { return }
            finished = true
            commit ? parent.onCommit() : parent.onCancel()
        }
    }
}

/// NSTextView that keeps its text vertically centred in its frame
final class CenteredTextView: NSTextView {
    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        recenter()
    }

    override func didChangeText() {
        super.didChangeText()
        recenter()
    }

    func recenter() {
        guard let lm = layoutManager, let tc = textContainer else { return }
        lm.ensureLayout(for: tc)
        let used = lm.usedRect(for: tc).height
        let top = max(2, (bounds.height - used) / 2)
        if abs(textContainerInset.height - top) > 0.5 {
            textContainerInset = NSSize(width: 4, height: top)
        }
    }
}


// MARK: - Hover card

/// What opens when the mouse rests on a cell: its details, the time to study it (for a to-do) and its notes — all editable here
struct ScheduleHoverCard: View {
    let entryID: UUID
    let isDone: Bool
    let onStart: () -> Void
    let onEdit: () -> Void
    @Environment(AppStore.self) private var store
    @State private var appeared = false

    var body: some View {
        if let entry = store.entry(entryID) {
            let category = store.category(entry.categoryID)
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .top) {
                    Text(entry.text).font(.headline).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 8)
                    Button { store.copyEntry(entryID) } label: { Label("Copy", systemImage: "doc.on.doc") }
                        .controlSize(.small).help("Copy this to-do, then paste it into another cell or on the Tasks page")
                    Button(action: onEdit) { Label("Edit cell", systemImage: "pencil") }
                        .controlSize(.small).help("Change the cell's text")
                }
                HStack(spacing: 8) {
                    if let category { Label(category.name, systemImage: "tag.fill").foregroundStyle(category.color) }
                    Label(entry.kind == .fixed ? "Fixed" : (isDone ? "Done" : "To-do"), systemImage: entry.kind == .fixed ? "pin" : (isDone ? "checkmark.circle.fill" : "checklist"))
                    Label(entry.recurrence.title, systemImage: entry.recurrence.icon)
                }
                .font(.caption).foregroundStyle(.secondary)

                if entry.kind == .todo {
                    Divider()
                    HStack {
                        Toggle("Study time", isOn: Binding(get: { entry.minutes != nil },
                                                           set: { on in store.updateEntry(entryID) { $0.minutes = on ? 30 : nil } }))
                        Spacer()
                        if let m = entry.minutes {
                            MinutesField(title: "", icon: "⏱", minutes: Binding(get: { m }, set: { v in store.updateEntry(entryID) { $0.minutes = v } }),
                                         range: 1...180, ink: .primary)
                        }
                    }
                }

                Text("Notes").font(.subheadline.weight(.semibold))
                TextEditor(text: Binding(get: { entry.notes }, set: { v in store.updateEntry(entryID) { $0.notes = v } }))
                    .font(.callout).scrollContentBackground(.hidden)
                    .padding(4).frame(height: 96)
                    .background(RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(0.06)))
                    .overlay(alignment: .topLeading) {
                        if entry.notes.isEmpty { Text("Write a note…").font(.callout).foregroundStyle(.tertiary).padding(9).allowsHitTesting(false) }
                    }

                if entry.kind == .todo, !isDone {
                    Button(action: onStart) {
                        Label(entry.minutes.map { "Study now · \($0) min Pomodoro" } ?? "Study now", systemImage: "play.fill").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent).tint(.orange)
                }
            }
            .padding(14).frame(width: 320, alignment: .leading)
            // it grows in from the cell with a little spring
            .scaleEffect(appeared ? 1 : 0.9, anchor: .top).opacity(appeared ? 1 : 0)
            .onAppear { withAnimation(.spring(response: 0.3, dampingFraction: 0.78)) { appeared = true } }
        }
    }
}
