import SwiftUI

// Fight Club (experiment): you set a goal (alone, then invite friends or a whole group), a space monster appears with one health point per minute
// the goal takes. Every minute you study after it appears is a bullet; fire them from your ship.
// Beat it before the deadline and the rockets are shared by damage done; the fighter with the most damage wins the boss (shown on their profile). Rules run on the server (supabase/bosses.sql).

struct Boss: Decodable, Identifiable, Hashable {
    let id: UUID
    let creator: UUID
    let title: String
    let hp: Int
    let deadline: Date
    let monster: Int
    let status: String
    let created_at: Date
    /// Set for the weekly World Boss (the Saturday its week starts)
    var world_week: String? = nil
    /// The World Boss prize it was created with (nil = made before the admin could set it: 1000)
    var prize: Int? = nil
    var isWorld: Bool { world_week != nil }

    /// Same as the server: 45 rockets per hour of the goal, +15% per monster level above 1
    var pool: Int { isWorld ? (prize ?? 1000) : Int((Double(hp) / 60 * 45 * (1 + 0.15 * Double(monster - 1))).rounded(.down)) }
    var isAlive: Bool { status == "alive" }
}

struct BossInvite: Decodable, Hashable {
    let boss_id: UUID
    let user_id: UUID
    let from_user: UUID
}

struct BossFighter: Decodable, Hashable {
    let boss_id: UUID
    let user_id: UUID
    let minutes: Int
    let damage: Int
    /// bullets used, hit or miss
    var spent: Int? = nil
    var used: Int { spent ?? damage }
}

@MainActor @Observable
final class FightClubService {
    private(set) var bosses: [Boss] = []
    private(set) var fighters: [UUID: [BossFighter]] = [:]
    /// Invites: to me (to answer) and the ones my fights sent out
    private(set) var invites: [BossInvite] = []
    @ObservationIgnored private var notified: Set<UUID> = []
    var error: String?
    var busy = false

    @ObservationIgnored private let client = SupabaseClient.shared
    @ObservationIgnored private let store: AppStore
    @ObservationIgnored var onRocketsMoved: (() async -> Void)?

    init(store: AppStore) { self.store = store }
    /// Developer tool only: who the pretend invite comes from
    var testFriendID: (() -> UUID?)?

    func fighters(of b: Boss) -> [BossFighter] { fighters[b.id] ?? [] }
    /// What a fighter wins: the prize split by damage done
    func reward(_ b: Boss, damage: Int) -> Int {
        b.pool * damage / max(1, fighters(of: b).reduce(0) { $0 + $1.damage })
    }
    func damageDone(_ b: Boss) -> Int { fighters(of: b).reduce(0) { $0 + $1.damage } }
    func healthLeft(_ b: Boss) -> Int { max(0, b.hp - damageDone(b)) }
    func me(_ b: Boss, _ id: UUID?) -> BossFighter? { fighters(of: b).first { $0.user_id == id } }

    /// My place on this week's World Boss damage board (nil until I've hit it)
    func myRank(me id: UUID?) -> Int? {
        guard let id, let b = worldBoss else { return nil }
        let ranked = fighters(of: b).filter { $0.damage > 0 }
        guard let mine = ranked.first(where: { $0.user_id == id }) else { return nil }
        return ranked.filter { $0.damage > mine.damage }.count + 1
    }

    /// Bullets I've earned so far, counted from my own study (what the server will accept after the next report).
    /// Only the part of each session after the monster appeared counts — a timer already running when it was
    /// summoned counts from that moment. With a subject picked, only study in that subject counts.
    func earned(_ b: Boss) -> Int {
        let end = min(Date(), b.deadline)
        guard end > b.created_at else { return 0 }
        let subject = task(for: b).map(\.categoryID)
        let seconds = store.sessions.reduce(0.0) { sum, s in
            if s.isManual { return sum }   // manual logs earn no bullets
            if let subject {   // the fight's subject, its subcategories included
                if let want = subject { if !store.isInside(s.categoryID, want) { return sum } } else if s.categoryID != nil { return sum }
            }
            return sum + max(0, min(s.end, end).timeIntervalSince(max(s.start, b.created_at)))
        }
        return Int(seconds / 60)
    }

    /// The task made for this fight (it holds the subject that counts)
    func task(for b: Boss) -> TaskItem? { store.tasks.first { $0.bossID == b.id } }

    /// Pick (or change) the subject that shoots at this monster: makes or updates its task
    func setSubject(_ category: UUID, for id: UUID, title: String, deadline: Date, minutes: Int) {
        if var t = store.tasks.first(where: { $0.bossID == id }) {
            t.categoryID = category
            store.upsertTask(t)
        } else {
            store.upsertTask(TaskItem(title: "💥 \(title)", notes: "Fight Club: study this subject to earn bullets.", categoryID: category,
                                      dueDate: deadline, hasTime: true, estimatedMinutes: minutes, bossID: id))
        }
    }

    /// This week's World Boss (everyone's monster)
    var worldBoss: Boss? { bosses.first { $0.isWorld && $0.world_week == Cal.dayKey(Cal.weekStart(Date())) } ?? bosses.first(where: \.isWorld) }
    /// Usernames of World Boss fighters (they may not be friends)
    private(set) var names: [UUID: String] = [:]
    /// Admin setting: hours of health per member for the next World Bosses
    private(set) var hoursPerMember = 5
    /// Admin setting: rockets the next World Bosses pay to the top fighter
    private(set) var prizePerWeek = 1000
    /// Who has won the most World Bosses (most damage on a defeated one)
    struct Slayer: Decodable, Identifiable, Hashable { let id: UUID; let name: String; let avatar: String?; let wins: Int }
    private(set) var slayers: [Slayer] = []

    /// `light`: only the monsters and fighters (right after firing — keeps the fight smooth)
    func load(light: Bool = false) async {
        guard await client.userID != nil else { return }
        if !light {
            // make sure this week's World Boss exists (the first app to ask creates it)
            struct Week: Encodable { let week_start: String }
            _ = try? await client.rpc("world_boss", Week(week_start: Cal.dayKey(Cal.weekStart(Date()))))
            struct Setting: Decodable { let hours_per_member: Int; var prize: Int? = nil }
            if let s = try? await client.select("boss_settings?select=hours_per_member,prize", as: [Setting].self).first {
                hoursPerMember = s.hours_per_member
                prizePerWeek = s.prize ?? 1000
            }
        }
        if !light, let data = try? await client.rpc("boss_slayers", [String: String]()),
           let rows = try? SupabaseClient.decoder.decode([Slayer].self, from: data) { slayers = rows }
        let since = ISO8601DateFormatter().string(from: Date().addingTimeInterval(-7 * 86400))
        do {
            let list = try await client.select("bosses?or=(status.eq.alive,deadline.gt.\(since))&order=created_at.desc", as: [Boss].self)
            var by: [UUID: [BossFighter]] = [:]
            if !list.isEmpty {
                let ids = list.map { $0.id.uuidString.lowercased() }.joined(separator: ",")
                for r in try await client.select("boss_fighters?boss_id=in.(\(ids))", as: [BossFighter].self) { by[r.boss_id, default: []].append(r) }
            }
            let inv = try await client.select("boss_invites?select=boss_id,user_id,from_user", as: [BossInvite].self)
            bosses = list
            fighters = by
            invites = inv
            notifyNewInvites()
            if let w = list.first(where: \.isWorld) { await loadNames(Set((by[w.id] ?? []).map(\.user_id))) }
        } catch {}
        // Developer tool: CS_TEST_BOSS=1 shows a pretend monster (local only, firing does nothing)
        if ProcessInfo.processInfo.environment["CS_TEST_BOSS"] != nil, let me = await client.userID {
            let fake = Boss(id: UUID(uuidString: "00000000-0000-0000-0000-00000000B055")!, creator: UUID(), title: "Test monster",
                            hp: 900, deadline: Date().addingTimeInterval(86400 * 2), monster: 3, status: "alive", created_at: Date().addingTimeInterval(-86400 * 3))
            if !bosses.contains(where: { $0.id == fake.id }) { bosses.insert(fake, at: 0) }
            fighters[fake.id] = [BossFighter(boss_id: fake.id, user_id: me, minutes: 300, damage: 240)]
            // and a pretend invite from a friend, to see what an invite looks like
            let inviteBoss = Boss(id: UUID(uuidString: "00000000-0000-0000-0000-0000000B0551")!, creator: UUID(), title: "Finish chapter 5",
                                  hp: 600, deadline: Date().addingTimeInterval(86400 * 3), monster: 2, status: "alive", created_at: Date())
            if !bosses.contains(where: { $0.id == inviteBoss.id }) { bosses.append(inviteBoss) }
            let from = testFriendID?() ?? UUID()
            if !invites.contains(where: { $0.boss_id == inviteBoss.id }) {
                invites.append(BossInvite(boss_id: inviteBoss.id, user_id: me, from_user: from))
            }
        }
    }

    /// Every minute: report my bullets for living monsters, let late ones escape
    func tick() async {
        await load()
        for b in bosses where b.isAlive {
            if Date() > b.deadline {
                _ = try? await client.rpc("expire_boss", ["b": b.id.uuidString])
            } else if store.accountReady {
                struct Body: Encodable { let b: String; let mins: Int }
                _ = try? await client.rpc("report_boss", Body(b: b.id.uuidString, mins: earned(b)))
            }
        }
        await load()
    }

    /// Summon a monster on your own; invite people afterwards. Returns its id.
    func create(title: String, minutes: Int, deadline: Date) async -> UUID? {
        struct Body: Encodable { let title: String; let goal: Int; let ends: String }
        busy = true
        defer { busy = false }
        do {
            let data = try await client.rpc("create_boss", Body(title: title, goal: minutes, ends: ISO8601DateFormatter().string(from: deadline)))
            let id = (try? JSONDecoder().decode(UUID.self, from: data))
            error = nil
            await load()
            return id
        } catch {
            self.error = (error as? SupabaseClient.APIError)?.message ?? "Can't reach the server."
            return nil
        }
    }

    // MARK: Invites

    func invitesToMe(_ me: UUID?) -> [BossInvite] { invites.filter { $0.user_id == me } }
    func invited(to b: Boss) -> [BossInvite] { invites.filter { $0.boss_id == b.id } }

    func invite(_ b: Boss, friend: UUID) async {
        struct Body: Encodable { let b: String; let who: String }
        await perform { _ = try await self.client.rpc("invite_boss", Body(b: b.id.uuidString, who: friend.uuidString)) }
    }

    /// Everyone in the group gets the invite
    func invite(_ b: Boss, group: UUID) async {
        struct Body: Encodable { let b: String; let g: String }
        await perform { _ = try await self.client.rpc("invite_boss_group", Body(b: b.id.uuidString, g: group.uuidString)) }
    }

    /// Invite some friends and whole groups in one go
    func sendInvites(_ b: Boss, friends: Set<UUID>, groups: Set<UUID>) async {
        for f in friends { await invite(b, friend: f) }
        for g in groups { await invite(b, group: g) }
    }

    /// Only the one who summoned it
    func delete(_ b: Boss) async {
        await perform { _ = try await self.client.rpc("delete_boss", ["b": b.id.uuidString]) }
    }

    func answer(_ b: UUID, accept: Bool) async {
        struct Body: Encodable { let b: String; let accept: Bool }
        await perform { _ = try await self.client.rpc("answer_boss_invite", Body(b: b.uuidString, accept: accept)) }
    }

    private func perform(_ work: @escaping () async throws -> Void) async {
        busy = true
        defer { busy = false }
        do { try await work(); error = nil } catch { self.error = (error as? SupabaseClient.APIError)?.message ?? "Can't reach the server." }
        await load()
    }

    private func notifyNewInvites() {
        Task {
            guard let me = await client.userID else { return }
            for inv in invitesToMe(me) where !notified.contains(inv.boss_id) {
                notified.insert(inv.boss_id)
                if let b = bosses.first(where: { $0.id == inv.boss_id }) {
                    Inbox.shared.post(id: "boss-\(b.id)", title: "👾 You're invited to fight “\(b.title)”",
                                      body: "Open Fight Club to join — study to earn bullets and share the prize.", kind: .boss, route: .fightClub)
                }
            }
        }
    }

    private func loadNames(_ ids: Set<UUID>) async {
        let missing = ids.filter { names[$0] == nil }
        guard !missing.isEmpty else { return }
        struct Body: Encodable { let ids: [String] }
        struct Row: Decodable { let id: UUID; let name: String }
        guard let data = try? await client.rpc("boss_names", Body(ids: missing.map(\.uuidString))),
              let rows = try? SupabaseClient.decoder.decode([Row].self, from: data) else { return }
        for r in rows { names[r.id] = r.name }
    }

    /// Admin only: hours of health per member for the next World Bosses
    func setHoursPerMember(_ h: Int) async {
        struct Body: Encodable { let hours: Int }
        await perform { _ = try await self.client.rpc("admin_set_boss_hours", Body(hours: h)) }
        if error == nil { hoursPerMember = h }
    }

    /// Admin only: the prize of the next World Bosses
    func setPrize(_ amount: Int) async {
        struct Body: Encodable { let amount: Int }
        await perform { _ = try await self.client.rpc("admin_set_boss_prize", Body(amount: amount)) }
        if error == nil { prizePerWeek = amount }
    }

    /// Bullets left for me
    func ammo(_ b: Boss, me: UUID?) -> Int {
        let f = self.me(b, me)
        return max(0, max(earned(b), f?.minutes ?? 0) - (f?.used ?? 0))
    }

    /// Send a burst: `shots` bullets used, `hits` of them landed. Returns the damage the server counted.
    @discardableResult
    func fire(_ b: Boss, shots: Int, hits: Int) async -> Int {
        struct Report: Encodable { let b: String; let mins: Int }
        struct Fire: Encodable { let b: String; let shots: Int; let hits: Int }
        let before = healthLeft(b)
        do {
            // make sure the server knows about my latest study first
            if store.accountReady { _ = try await client.rpc("report_boss", Report(b: b.id.uuidString, mins: earned(b))) }
            _ = try await client.rpc("fire_boss", Fire(b: b.id.uuidString, shots: shots, hits: hits))
            error = nil
            await load(light: true)
            let after = bosses.first { $0.id == b.id }.map(healthLeft) ?? before
            if after == 0 { await onRocketsMoved?() }
            return max(0, before - after)
        } catch {
            self.error = (error as? SupabaseClient.APIError)?.message ?? "Can't reach the server."
            await load()
            return 0
        }
    }
}

// MARK: - Views

func monsterImage(_ n: Int) -> NSImage? { PlanetPainter.bundleImage("boss\(min(7, max(1, n)))") }

/// Monsters you fight
struct FightClubCard: View {
    @Environment(FightClubService.self) private var fc
    @Environment(FriendsService.self) private var friends
    @State private var creating = false
    @State private var battle: Boss?
    @State private var deleting: Boss?

    var body: some View {
        let me = friends.me?.id
        let list = fc.bosses.filter { b in !b.isWorld && (fc.fighters(of: b).contains { $0.user_id == me } || b.id.uuidString.hasSuffix("B055")) }
        Card(title: "Your earlier monsters", systemImage: "burst.fill") {
            Text("Monsters summoned before the World Boss — you can still finish them.")
                .font(.caption).foregroundStyle(.secondary)
            if list.isEmpty { Text("None left.").font(.callout).foregroundStyle(.secondary) }
            ForEach(list) { b in
                Button { battle = b } label: {
                    HStack(spacing: 12) {
                        if let img = monsterImage(b.monster) {
                            Image(nsImage: img).resizable().scaledToFit().frame(width: 54, height: 54)
                                .saturation(b.isAlive ? 1 : 0.2)
                        }
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text(b.title).font(.headline)
                                Text("LV \(b.monster)").font(.caption2.weight(.heavy)).padding(.horizontal, 6).padding(.vertical, 1)
                                    .background(Capsule().fill(Color.red.opacity(0.25)))
                                Text(b.status == "defeated" ? "Defeated 🏆" : b.status == "escaped" ? "Escaped 💨" : "Due \(b.deadline.formatted(.relative(presentation: .named)))")
                                    .font(.caption).foregroundStyle(.secondary)
                                Spacer()
                                Label("\(fc.fighters(of: b).count)", systemImage: "person.2.fill").font(.caption).foregroundStyle(.secondary)
                            }
                            ProgressView(value: Double(fc.healthLeft(b)), total: Double(b.hp)).tint(.red)
                            Text("\(hm(fc.healthLeft(b))) of \(hm(b.hp)) health left · \(b.pool) 🚀 prize").font(.caption).foregroundStyle(.secondary)
                        }
                        Image(systemName: "chevron.right").foregroundStyle(.tertiary)
                    }
                    .padding(10)
                    .background(RoundedRectangle(cornerRadius: 12).fill(.quaternary.opacity(0.5)))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .contextMenu {
                    if b.creator == me { Button("Delete Monster…", role: .destructive) { deleting = b } }
                }
            }
        }
        .confirmationDialog("Delete “\(deleting?.title ?? "")”?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } })) {
            Button("Delete", role: .destructive) { if let d = deleting { Task { await fc.delete(d) } } }
        } message: { Text("It disappears for everyone fighting it. Bullets already fired are lost and nobody gets a prize.") }
        .sheet(isPresented: $creating) { NewBossSheet { id in creating = false; Task { await fc.load(); battle = fc.bosses.first { $0.id == id } } } }
        .sheet(item: $battle) { BattleView(bossID: $0.id) }
    }
}

/// Invites waiting for my answer
struct FightInvitesCard: View {
    @Environment(FightClubService.self) private var fc
    @Environment(FriendsService.self) private var friends
    @State private var joining: Boss?

    var body: some View {
        let mine = fc.invitesToMe(friends.me?.id)
        if !mine.isEmpty {
            Card(title: "Invitations", systemImage: "envelope.badge.fill") {
                ForEach(mine, id: \.boss_id) { inv in
                    if let b = fc.bosses.first(where: { $0.id == inv.boss_id }) {
                        HStack(spacing: 12) {
                            if let img = monsterImage(b.monster) { Image(nsImage: img).resizable().scaledToFit().frame(width: 44, height: 44) }
                            VStack(alignment: .leading, spacing: 2) {
                                Text("\(friends.people[inv.from_user]?.profile.name ?? "A friend") invites you to fight “\(b.title)”").font(.callout.weight(.semibold))
                                Text("LV \(b.monster) · \(hm(b.hp)) of health · \(b.pool) 🚀 prize · due \(b.deadline.formatted(.relative(presentation: .named)))")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button("Decline") { Task { await fc.answer(b.id, accept: false) } }
                            Button("Join the Fight") { joining = b }.buttonStyle(.borderedProminent).tint(.red)
                        }
                        .disabled(fc.busy)
                    }
                }
            }
            .sheet(item: $joining) { b in JoinSubjectSheet(boss: b) }
        }
    }
}

/// Which subject shoots at the monster (one of your categories)
struct SubjectPicker: View {
    @Binding var categoryID: UUID?
    @Environment(AppStore.self) private var store

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("SUBJECT · only study in it gives bullets").font(.caption2.weight(.bold)).foregroundStyle(.secondary)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(store.orderedCategories) { c in
                        let on = categoryID == c.id
                        Button { categoryID = c.id } label: {
                            HStack(spacing: 5) {
                                Circle().fill(c.color).frame(width: 8, height: 8)
                                Text(store.categoryLabel(c.id) ?? c.name).font(.callout)
                            }
                            .padding(.horizontal, 10).padding(.vertical, 5)
                            .background(Capsule().fill(on ? c.color.opacity(0.35) : Color.primary.opacity(0.07)))
                            .overlay(Capsule().strokeBorder(on ? c.color : .clear, lineWidth: 1.5))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            if store.categories.isEmpty { Text("Add a category in Settings first.").font(.caption).foregroundStyle(.orange) }
        }
    }
}

/// Joining a fight (or an older one without a subject): pick the subject that counts
struct JoinSubjectSheet: View {
    let boss: Boss
    var joining = true
    @Environment(FightClubService.self) private var fc
    @Environment(\.dismiss) private var dismiss
    @State private var categoryID: UUID?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label(joining ? "Join the fight against “\(boss.title)”" : "Subject for “\(boss.title)”", systemImage: "burst.fill")
                .font(.title3.weight(.bold))
            SubjectPicker(categoryID: $categoryID)
            Text("A task “💥 \(boss.title)” is added to your Tasks. Study it with the timer to earn bullets.")
                .font(.caption).foregroundStyle(.secondary)
            if let e = fc.error { Text(e).font(.caption).foregroundStyle(.red) }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(joining ? "Join the Fight" : "Save") {
                    guard let categoryID else { return }
                    Task {
                        if joining { await fc.answer(boss.id, accept: true) }
                        guard fc.error == nil else { return }
                        fc.setSubject(categoryID, for: boss.id, title: boss.title, deadline: boss.deadline, minutes: boss.hp)
                        dismiss()
                    }
                }
                .buttonStyle(.borderedProminent).tint(.red).keyboardShortcut(.defaultAction)
                .disabled(categoryID == nil || fc.busy)
            }
        }
        .padding(20).frame(width: 520)
        .onAppear { categoryID = fc.task(for: boss)?.categoryID }
    }
}

/// Pick who to invite: tap friends' avatars and whole groups
struct InvitePicker: View {
    @Binding var friendIDs: Set<UUID>
    @Binding var groupIDs: Set<UUID>
    /// Already fighting or invited (shown, not selectable)
    var taken: Set<UUID> = []
    @Environment(FriendsService.self) private var friends

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if friends.friends.isEmpty && friends.groups.isEmpty {
                Text("Add friends or join a group to fight together — or just fight alone.").font(.caption).foregroundStyle(.secondary)
            }
            if !friends.friends.isEmpty {
                Text("FRIENDS").font(.caption2.weight(.bold)).foregroundStyle(.secondary)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(friends.friends) { f in
                            let on = friendIDs.contains(f.id), done = taken.contains(f.id)
                            Button {
                                if on { friendIDs.remove(f.id) } else { friendIDs.insert(f.id) }
                            } label: {
                                VStack(spacing: 4) {
                                    Avatar(name: f.profile.name, color: .accentColor, size: 40, planet: f.profile.avatar)
                                        .overlay(alignment: .bottomTrailing) {
                                            if on || done {
                                                Image(systemName: "checkmark.circle.fill").foregroundStyle(done ? .gray : .green)
                                                    .background(Circle().fill(Color.softCard)).offset(x: 4, y: 4)
                                            }
                                        }
                                    Text(f.profile.name).font(.caption).lineLimit(1).frame(width: 64)
                                    if done { Text("already in").font(.caption2).foregroundStyle(.secondary) }
                                }
                                .padding(6)
                                .background(RoundedRectangle(cornerRadius: 10).fill(on ? Color.red.opacity(0.18) : .clear))
                            }
                            .buttonStyle(.plain)
                            .disabled(done)
                        }
                    }
                }
            }
            if !friends.groups.isEmpty {
                Text("WHOLE GROUP").font(.caption2.weight(.bold)).foregroundStyle(.secondary)
                HStack(spacing: 8) {
                    ForEach(friends.groups) { g in
                        let on = groupIDs.contains(g.id)
                        Button {
                            if on { groupIDs.remove(g.id) } else { groupIDs.insert(g.id) }
                        } label: {
                            Label("\(g.name) · \(g.members.count)", systemImage: on ? "checkmark.circle.fill" : "person.3.fill")
                                .font(.callout)
                                .padding(.horizontal, 10).padding(.vertical, 5)
                                .background(Capsule().fill(on ? Color.red.opacity(0.25) : Color.primary.opacity(0.07)))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }
}

/// Invite from the battle screen
struct InviteSheet: View {
    let boss: Boss
    @Environment(FightClubService.self) private var fc
    @Environment(\.dismiss) private var dismiss
    @State private var friendIDs: Set<UUID> = []
    @State private var groupIDs: Set<UUID> = []

    var body: some View {
        let taken = Set(fc.fighters(of: boss).map(\.user_id) + fc.invited(to: boss).map(\.user_id))
        VStack(alignment: .leading, spacing: 14) {
            Label("Invite to fight “\(boss.title)”", systemImage: "person.badge.plus").font(.title3.weight(.bold))
            InvitePicker(friendIDs: $friendIDs, groupIDs: $groupIDs, taken: taken)
            if let e = fc.error { Text(e).font(.caption).foregroundStyle(.red) }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Send Invites") {
                    Task { await fc.sendInvites(boss, friends: friendIDs, groups: groupIDs); dismiss() }
                }
                .buttonStyle(.borderedProminent).tint(.red).keyboardShortcut(.defaultAction)
                .disabled(friendIDs.isEmpty && groupIDs.isEmpty || fc.busy)
            }
        }
        .padding(20).frame(width: 480)
    }
}

/// Pick a deadline: year → month → day in the Persian calendar, then a time (presets or custom)
private struct PersianDuePicker: View {
    @Binding var date: Date
    @State private var customTime = false

    private static let months = ["Farvardin", "Ordibehesht", "Khordad", "Tir", "Mordad", "Shahrivar",
                                 "Mehr", "Aban", "Azar", "Dey", "Bahman", "Esfand"]
    private static let times: [(String, Int, Int)] = [("Noon", 12, 0), ("6 PM", 18, 0), ("9 PM", 21, 0), ("Midnight", 23, 59)]

    private var cal: Calendar { Cal.persian }
    private var parts: DateComponents { cal.dateComponents([.year, .month, .day, .hour, .minute], from: date) }
    private var thisYear: Int { cal.component(.year, from: Date()) }
    private func daysIn(year: Int, month: Int) -> Int {
        guard let d = cal.date(from: DateComponents(year: year, month: month, day: 1)) else { return 30 }
        return cal.range(of: .day, in: .month, for: d)?.count ?? 30
    }

    var body: some View {
        let p = parts
        let y = p.year ?? thisYear, m = p.month ?? 1, d = p.day ?? 1
        let hour = p.hour ?? 23, minute = p.minute ?? 59
        let preset = Self.times.first { $0.1 == hour && $0.2 == minute }
        VStack(alignment: .leading, spacing: 10) {
            Label("Today is \(Fmt.date(Date(), "EEEE d MMMM y", .persian))", systemImage: "calendar")
                .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            HStack(spacing: 8) {
                Picker("Year", selection: Binding(get: { y }, set: { set(year: $0, month: m, day: d) })) {
                    ForEach(thisYear...(thisYear + 1), id: \.self) { Text(String($0)).tag($0) }
                }
                .frame(width: 110)
                Picker("Month", selection: Binding(get: { m }, set: { set(year: y, month: $0, day: d) })) {
                    ForEach(1...12, id: \.self) { Text("\($0) · \(Self.months[$0 - 1])").tag($0) }
                }
                .frame(width: 190)
                Picker("Day", selection: Binding(get: { d }, set: { set(year: y, month: m, day: $0) })) {
                    ForEach(1...daysIn(year: y, month: m), id: \.self) { Text(String($0)).tag($0) }
                }
                .frame(width: 90)
            }
            .labelsHidden()
            HStack(spacing: 6) {
                ForEach(Self.times, id: \.0) { t in
                    let on = !customTime && preset?.0 == t.0
                    timeButton(t.0, on: on) { customTime = false; set(hour: t.1, minute: t.2) }
                }
                timeButton("Custom", on: customTime || preset == nil) { customTime = true }
            }
            if customTime || preset == nil {
                HStack(spacing: 6) {
                    Text("Time")
                    Picker("Hour", selection: Binding(get: { hour }, set: { set(hour: $0, minute: minute) })) {
                        ForEach(0..<24, id: \.self) { Text(String(format: "%02d", $0)).tag($0) }
                    }
                    .frame(width: 70)
                    Text(":")
                    Picker("Minute", selection: Binding(get: { minute }, set: { set(hour: hour, minute: $0) })) {
                        ForEach(Array(stride(from: 0, through: 55, by: 5)) + (minute % 5 == 0 ? [] : [minute]), id: \.self) { Text(String(format: "%02d", $0)).tag($0) }
                    }
                    .frame(width: 70)
                }
                .labelsHidden()
            }
        }
    }

    /// The chosen option is filled red; the others stay plain
    @ViewBuilder
    private func timeButton(_ title: String, on: Bool, action: @escaping () -> Void) -> some View {
        if on {
            Button(title, action: action).buttonStyle(.borderedProminent).tint(.red)
        } else {
            Button(title, action: action).buttonStyle(.bordered)
        }
    }

    private func set(year: Int, month: Int, day: Int) {
        let p = parts
        let dd = min(day, daysIn(year: year, month: month))
        if let n = cal.date(from: DateComponents(year: year, month: month, day: dd, hour: p.hour ?? 23, minute: p.minute ?? 59)) { date = n }
    }
    private func set(hour: Int, minute: Int) {
        let p = parts
        if let n = cal.date(from: DateComponents(year: p.year, month: p.month, day: p.day, hour: hour, minute: minute)) { date = n }
    }
}

/// Quick deadlines instead of a date picker
private enum Due: String, CaseIterable, Identifiable {
    case tonight = "Tonight", tomorrow = "Tomorrow", days3 = "3 days", week = "A week", custom = "Pick…"
    var id: String { rawValue }
    func date(custom: Date) -> Date {
        let cal = Calendar.current, now = Date()
        let tonight = cal.date(bySettingHour: 23, minute: 59, second: 0, of: now) ?? now
        switch self {
        case .tonight: return now.addingTimeInterval(3600 * 2) > tonight ? tonight.addingTimeInterval(86400) : tonight
        case .tomorrow: return tonight.addingTimeInterval(86400)
        case .days3: return tonight.addingTimeInterval(3 * 86400)
        case .week: return tonight.addingTimeInterval(7 * 86400)
        case .custom: return custom
        }
    }
}

struct NewBossSheet: View {
    var onCreated: (UUID) -> Void = { _ in }
    @Environment(FightClubService.self) private var fc
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var hours = 5.0
    @State private var due: Due = .days3
    @State private var customDate = Calendar.current.date(bySettingHour: 23, minute: 59, second: 0, of: Date().addingTimeInterval(5 * 86400)) ?? Date()
    @State private var friendIDs: Set<UUID> = []
    @State private var groupIDs: Set<UUID> = []
    @State private var categoryID: UUID?

    private var level: Int { let m = hours * 60; return m <= 300 ? 1 : m <= 600 ? 2 : m <= 1200 ? 3 : m <= 2400 ? 4 : 5 }
    private var pool: Int { Int(hours * 45 * (1 + 0.15 * Double(level - 1))) }
    private var deadline: Date { due.date(custom: customDate) }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Label("Summon a monster", systemImage: "burst.fill").font(.title3.weight(.bold))
            HStack(alignment: .top, spacing: 18) {
                VStack(spacing: 6) {
                    if let img = monsterImage(level) {
                        Image(nsImage: img).resizable().scaledToFit()
                            .frame(width: 70 + CGFloat(level) * 14, height: 70 + CGFloat(level) * 14)
                            .animation(.spring(duration: 0.3), value: level)
                    }
                    Text("Level \(level)").font(.caption.weight(.heavy)).padding(.horizontal, 8).padding(.vertical, 2).background(Capsule().fill(Color.red.opacity(0.25)))
                    Text("\(pool) 🚀 prize").font(.caption.weight(.semibold))
                }
                .frame(width: 150)
                VStack(alignment: .leading, spacing: 12) {
                    TextField("Goal, e.g. Finish chapter 5", text: $title).textFieldStyle(.roundedBorder)
                    SubjectPicker(categoryID: $categoryID)
                    VStack(alignment: .leading, spacing: 6) {
                        Text("HOW MUCH STUDY").font(.caption2.weight(.bold)).foregroundStyle(.secondary)
                        HStack(spacing: 6) {
                            ForEach([2.0, 5, 10, 20], id: \.self) { h in
                                Button("\(Int(h))h") { hours = h }
                                    .buttonStyle(.bordered).tint(hours == h ? .red : nil)
                            }
                            Divider().frame(height: 18)
                            Text(hm(Int(hours * 60))).monospacedDigit().fontWeight(.semibold).frame(width: 64, alignment: .trailing)
                            Stepper("", value: $hours, in: 0.5...100, step: 0.5).labelsHidden()
                        }
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        Text("DEADLINE").font(.caption2.weight(.bold)).foregroundStyle(.secondary)
                        Picker("", selection: $due) { ForEach(Due.allCases) { Text($0.rawValue).tag($0) } }
                            .pickerStyle(.segmented).labelsHidden()
                        if due == .custom { PersianDuePicker(date: $customDate) }
                        Text("Escapes \(Fmt.date(deadline, "EEEE d MMMM · HH:mm", .persian)) · \(deadline.formatted(.relative(presentation: .named)))")
                            .font(.caption).foregroundStyle(.secondary)
                        if deadline < Date().addingTimeInterval(1800) {
                            Text("That's too soon — pick a time at least 30 minutes from now.").font(.caption).foregroundStyle(.red)
                        }
                    }
                }
            }
            Divider()
            VStack(alignment: .leading, spacing: 6) {
                Text(friendIDs.isEmpty && groupIDs.isEmpty ? "Fight alone, or tap friends and groups to invite them" : "Invites go out when you summon")
                    .font(.callout.weight(.semibold))
                InvitePicker(friendIDs: $friendIDs, groupIDs: $groupIDs)
            }
            Text("Each minute you study the subject after it appears is one bullet — a task for it is added to your Tasks. Only hits count. If the deadline comes first, it escapes and nobody wins.")
                .font(.caption).foregroundStyle(.secondary)
            if let e = fc.error { Text(e).font(.caption).foregroundStyle(.red) }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(friendIDs.isEmpty && groupIDs.isEmpty ? "Summon & Fight Alone" : "Summon & Invite") {
                    Task {
                        let goal = title.isEmpty ? "Study goal" : title
                        if let id = await fc.create(title: goal, minutes: Int(hours * 60), deadline: deadline) {
                            if let categoryID { fc.setSubject(categoryID, for: id, title: goal, deadline: deadline, minutes: Int(hours * 60)) }
                            if let b = fc.bosses.first(where: { $0.id == id }) { await fc.sendInvites(b, friends: friendIDs, groups: groupIDs) }
                            onCreated(id)
                        }
                    }
                }
                .buttonStyle(.borderedProminent).tint(.red).keyboardShortcut(.defaultAction)
                .disabled(fc.busy || categoryID == nil || deadline < Date().addingTimeInterval(1800))
            }
        }
        .padding(20).frame(width: 600)
    }
}

/// The fight: a living monster drifts and dodges up top; move your jet with the mouse (or ← →)
/// and click or press Space to fire. Only bullets that hit do damage — misses still cost a bullet.
struct BattleView: View {
    @Environment(\.colorScheme) private var scheme
    let bossID: UUID
    @Environment(FightClubService.self) private var fc
    @Environment(FriendsService.self) private var friends
    @Environment(\.dismiss) private var dismiss
    @State private var shipX: CGFloat = 0.5          // 0…1 across the arena
    @State private var bullets: [Bullet] = []
    @State private var pendingShots = 0
    @State private var pendingHits = 0
    @State private var arenaSize = CGSize(width: 760, height: 420)
    @State private var flushing = false
    @FocusState private var focused: Bool
    @State private var confirmDelete = false
    @State private var inviting = false
    @State private var pickingSubject = false
    @Environment(AppStore.self) private var store
    @State private var holdLeft = false
    @State private var holdRight = false
    @State private var holdFire = false
    @State private var spaceSeen = Date.distantPast
    @State private var lastShot = Date.distantPast
    /// Sent to the server but not answered yet: still counted, so health and bullets never jump back
    @State private var inFlightShots = 0
    @State private var inFlightHits = 0
    /// The monster's pace for this visit: fixed, so its path never jumps when its health changes
    @State private var fixedPace: Double?
    /// When this fight opened — kept in state: a plain `let` would reset every time the view is rebuilt
    /// (after each server reply), sending the monster back to the start of its path
    @State private var start = Date()

    struct Bullet: Identifiable { let id = UUID(); let x: CGFloat; let t0: Double; let hit: Bool }
    static let flight = 0.55   // seconds from ship to monster height

    var body: some View {
        if let b = fc.bosses.first(where: { $0.id == bossID }) {
            let ammo = max(0, fc.ammo(b, me: friends.me?.id) - pendingShots - inFlightShots)
            let left = max(0, fc.healthLeft(b) - pendingHits - inFlightHits)
            VStack(spacing: 0) {
                header(b, left: left)
                arena(b, left: left, ammo: ammo)
                footer(b, ammo: ammo)
            }
            .frame(width: 760, height: 660)
            // night: deep space; day: a bright sky
            .background(scheme == .dark ? AnyShapeStyle(Color(hex: "#070B1A"))
                                         : AnyShapeStyle(LinearGradient(colors: [Color(hex: "#8FBFF3"), Color(hex: "#DCEAFB"), Color(hex: "#FFF1DC")], startPoint: .top, endPoint: .bottom)))
            .focusable()
            .focused($focused)
            .focusEffectDisabled()
            .onAppear { focused = true; fixedPace = pace(b, left) }
            // Keyboard: hold ← → (or A D) to fly, Space to fire (hold for rapid fire)
            .onKeyPress(keys: [.leftArrow, .rightArrow, "a", "d"], phases: [.down, .repeat, .up]) { press in
                let left = press.key == .leftArrow || press.key.character == "a"
                if press.phase == .up { if left { holdLeft = false } else { holdRight = false } }
                else { if left { holdLeft = true } else { holdRight = true } }
                return .handled
            }
            // Space: one shot per press; hold it for a steady stream (about 8 a second, no key-repeat delay)
            .onKeyPress(.space, phases: [.down, .repeat, .up]) { press in
                if press.phase == .up { holdFire = false; return .handled }
                // while held the keyboard keeps repeating; each signal keeps the stream going a little longer
                spaceSeen = Date()
                if press.phase == .down {
                    holdFire = true
                    if Date().timeIntervalSince(lastShot) > 0.12 { lastShot = Date(); shoot(b, ammo: ammo, left: left) }
                }
                return .handled
            }
            .task { while !Task.isCancelled { try? await Task.sleep(for: .seconds(1.2)); await flush(b) } }
            .task {
                // smooth flying while a key is held
                while !Task.isCancelled {
                    try? await Task.sleep(for: .milliseconds(16))
                    let dir: CGFloat = (holdRight ? 1 : 0) - (holdLeft ? 1 : 0)
                    if dir != 0 { shipX = min(0.96, max(0.04, shipX + dir * 0.011)) }
                    // rapid fire while Space is held
                    // (if the key's release is ever missed, the stream stops by itself once the repeats stop)
                    if holdFire, Date().timeIntervalSince(spaceSeen) > 1.0 { holdFire = false }
                    if holdFire, Date().timeIntervalSince(lastShot) > 0.12,
                       let b = fc.bosses.first(where: { $0.id == bossID }) {
                        lastShot = Date()
                        shoot(b, ammo: max(0, fc.ammo(b, me: friends.me?.id) - pendingShots - inFlightShots),
                              left: max(0, fc.healthLeft(b) - pendingHits - inFlightHits))
                    }
                }
            }
            .onDisappear { holdFire = false; Task { await flush(b) } }
        } else {
            Text("Loading…").frame(width: 300, height: 200).task { await fc.load() }
        }
    }

    // MARK: The monster's life

    private var now: Double { Date().timeIntervalSince(start) }

    /// How lively it is: faster when bigger and when it's hurt
    private func pace(_ b: Boss, _ left: Int) -> Double {
        0.55 + 0.12 * Double(b.monster) + 0.9 * (1 - Double(left) / Double(max(1, b.hp)))
    }

    /// Where the monster's centre is (0…1 across) at time t — a wandering, dodging path
    private func monsterX(_ b: Boss, _ left: Int, at t: Double) -> CGFloat {
        let p = fixedPace ?? pace(b, left)
        let wander = sin(t * p) * 0.7 + sin(t * p * 2.3 + 1.1) * 0.25 + sin(t * p * 0.37 + 2) * 0.2
        return 0.5 + CGFloat(wander) * 0.33
    }

    /// Half the monster's visible width on screen (its picture is fitted in a square, so a tall monster is
    /// narrower than the square) — any bullet that touches the body or the arms counts, plus the bullet's own width
    private func hitHalfWidth(_ b: Boss) -> CGFloat {
        let size = monsterSize(b)
        guard let img = monsterImage(b.monster), img.size.height > 0 else { return size * 0.4 }
        let shown = size * min(1, img.size.width / img.size.height)
        return shown / 2 + 4
    }

    private func monsterSize(_ b: Boss) -> CGFloat { b.isWorld ? min(arenaSize.height * 0.5, 190) : min(arenaSize.height * 0.5, 120 + CGFloat(b.monster) * 18) }

    // MARK: Views

    private func header(_ b: Boss, left: Int) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(b.title).font(.title2.weight(.bold))
                if !b.isWorld {
                    Text("LV \(b.monster)").font(.caption.weight(.heavy)).padding(.horizontal, 7).padding(.vertical, 2).background(Capsule().fill(Color.red.opacity(0.3)))
                }
                Spacer()
                Text(b.status == "defeated" ? "Defeated 🏆" : b.status == "escaped" ? "Escaped 💨" : "Escapes \(b.deadline.formatted(.relative(presentation: .named)))")
                    .font(.callout).foregroundStyle(.secondary)
                if b.isAlive && !b.isWorld {
                    let task = fc.task(for: b), cat = store.category(task?.categoryID)
                    Button { pickingSubject = true } label: {
                        if let cat { Label(store.categoryLabel(cat.id) ?? cat.name, systemImage: "book.fill") } else { Label("Pick a subject", systemImage: "book") }
                    }
                    .tint(cat == nil ? .orange : nil)
                    .help(cat == nil ? "All your study counts until you pick a subject" : "Only study in this subject gives bullets · click to change")
                    Button { inviting = true } label: { Label("Invite", systemImage: "person.badge.plus") }
                }
                if b.creator == friends.me?.id && !b.isWorld {
                    Button(role: .destructive) { confirmDelete = true } label: { Image(systemName: "trash") }
                        .help("Delete this monster")
                }
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
            .sheet(isPresented: $inviting) { InviteSheet(boss: b) }
            .sheet(isPresented: $pickingSubject) { JoinSubjectSheet(boss: b, joining: false) }
            .confirmationDialog("Delete “\(b.title)”?", isPresented: $confirmDelete) {
                Button("Delete", role: .destructive) { Task { await fc.delete(b); dismiss() } }
            } message: { Text("It disappears for everyone fighting it. Bullets already fired are lost and nobody gets a prize.") }
            HStack(spacing: 8) {
                Image(systemName: "heart.fill").foregroundStyle(.red)
                ProgressView(value: Double(left), total: Double(b.hp)).tint(.red)
                Text("\(left) / \(b.hp)").font(.callout.monospacedDigit().weight(.semibold))
            }
        }
        .padding(16)
    }

    private func arena(_ b: Boss, left: Int, ammo: Int) -> some View {
        GeometryReader { geo in
            let w = geo.size.width, h = geo.size.height
            let size = monsterSize(b)
            let monsterY = size / 2 + 16
            let shipY = h - 56
            TimelineView(.animation) { tl in
                let t = tl.date.timeIntervalSince(start)
                let mx = monsterX(b, left, at: t) * w
                let p = fixedPace ?? pace(b, left)
                // alive: breathing, swaying, a little hop; flinches when hit
                let breath = 1 + 0.045 * sin(t * 3.1 * p)
                let sway = 5 * sin(t * 1.7 * p)
                let hop = abs(sin(t * 2.2 * p)) * -7
                let hitNow = bullets.contains { $0.hit && (0...0.18).contains(t - ($0.t0 + Self.flight)) }
                ZStack {
                    if let img = monsterImage(b.monster) {
                        Image(nsImage: img).resizable().scaledToFit()
                            .frame(width: size, height: size)
                            .scaleEffect(x: 2 - breath, y: breath, anchor: .bottom)
                            .rotationEffect(.degrees(b.isAlive ? sway : 18))
                            .colorMultiply(hitNow ? Color(red: 1, green: 0.45, blue: 0.45) : .white)
                            .offset(x: hitNow ? CGFloat.random(in: -6...6) : 0)
                            .saturation(b.status == "defeated" ? 0 : 1)
                            .opacity(b.status == "defeated" ? 0.35 : 1)
                            .position(x: b.isAlive ? mx : w / 2, y: monsterY + (b.isAlive ? hop : 0))
                    }
                    // bullets and hits
                    Canvas { ctx, _ in
                        for bl in bullets {
                            let k = (t - bl.t0) / Self.flight
                            if k < 0 { continue }
                            if bl.hit && k >= 1 {
                                // a hit: burst + "-1" floating up
                                let e = (t - bl.t0 - Self.flight) / 0.5
                                guard e < 1 else { continue }
                                let hx = monsterX(b, left, at: bl.t0 + Self.flight) * w
                                let r = 8 + 18 * e
                                ctx.fill(Path(ellipseIn: CGRect(x: hx - r, y: monsterY - r, width: r * 2, height: r * 2)),
                                         with: .color(.orange.opacity(0.7 * (1 - e))))
                                ctx.draw(Text("-1").font(.system(size: 18, weight: .heavy, design: .rounded)).foregroundColor(.yellow.opacity(1 - e)),
                                         at: CGPoint(x: hx + 18, y: monsterY - 20 - 30 * e))
                                continue
                            }
                            // flying (misses keep going off the top)
                            let y = shipY - 30 - (shipY - monsterY) * k
                            if y < -20 { continue }
                            let x = bl.x * w
                            ctx.fill(Path(roundedRect: CGRect(x: x - 2.5, y: y - 9, width: 5, height: 18), cornerRadius: 2.5),
                                     with: .linearGradient(Gradient(colors: [.yellow, .orange]), startPoint: CGPoint(x: x, y: y - 9), endPoint: CGPoint(x: x, y: y + 9)))
                        }
                    }
                    .allowsHitTesting(false)
                    // the jet
                    if let ship = PlanetPainter.bundleImage("fighter") {
                        Image(nsImage: ship).resizable().scaledToFit().frame(width: 96, height: 96)
                            .rotationEffect(.degrees(Double((shipX - 0.5) * 10)))
                            .position(x: shipX * w, y: shipY)
                    }
                    if b.isAlive && ammo == 0 {
                        Text("Out of bullets — study to reload 📚").font(.callout.weight(.semibold))
                            .padding(.horizontal, 12).padding(.vertical, 6).background(Capsule().fill(scheme == .dark ? Color.black.opacity(0.6) : Color.white.opacity(0.75)))
                            .position(x: w / 2, y: h / 2)
                    }
                }
            }
            // the starfield is drawn once behind the moving parts, not every frame
            .background { if scheme == .dark { StarsBackground().drawingGroup() } }
            .contentShape(Rectangle())
            .onTapGesture { focused = true }   // clicking the arena gives the keyboard back to the game
            .onAppear { arenaSize = geo.size }
            .onChange(of: geo.size) { _, s in arenaSize = s }
        }
        .clipped()
    }

    private func footer(_ b: Boss, ammo: Int) -> some View {
        let people = fc.fighters(of: b).filter { $0.damage > 0 }.sorted { $0.damage > $1.damage }
        let total = max(1, fc.damageDone(b) + pendingHits)
        return HStack(alignment: .top, spacing: 20) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: "bolt.horizontal.fill").foregroundStyle(.yellow)
                    Text("\(ammo) bullets").font(.headline.monospacedDigit())
                    Text(fc.task(for: b).flatMap { store.category($0.categoryID) }.map { "· 1 per minute of \($0.name) since it appeared" } ?? "· 1 per minute studied since it appeared").font(.caption).foregroundStyle(.secondary)
                }
                HStack(spacing: 2) {
                    ForEach(0..<30, id: \.self) { i in
                        Capsule().fill(i < min(30, ammo) ? (scheme == .dark ? Color.yellow : Color.orange) : Color.primary.opacity(0.12)).frame(width: 5, height: 16)
                    }
                    if ammo > 30 { Text("+\(ammo - 30)").font(.caption2).foregroundStyle(.secondary) }
                }
                Text(b.isAlive ? "Hold ← → (or A D) to fly  ·  Space to fire (hold for rapid fire)  ·  only hits count" : "This fight is over.")
                    .font(.caption).foregroundStyle(.secondary)
                if let e = fc.error { Text(e).font(.caption).foregroundStyle(.red) }
            }
            Spacer()
            VStack(alignment: .leading, spacing: 4) {
                Text("Damage · prize \(b.pool) 🚀").font(.caption.weight(.bold)).foregroundStyle(.secondary)
                if people.isEmpty && pendingHits == 0 { Text("No hits yet").font(.caption).foregroundStyle(.tertiary) }
                ForEach(people.prefix(5), id: \.user_id) { f in
                    let isMe = f.user_id == friends.me?.id
                    let name = isMe ? "You" : (friends.people[f.user_id]?.profile.name ?? "Member")
                    let dmg = f.damage + (isMe ? pendingHits : 0)
                    HStack {
                        Text(name).lineLimit(1)
                        Spacer()
                        Text("\(dmg) · ~\(fc.reward(b, damage: dmg)) 🚀").monospacedDigit().foregroundStyle(.secondary)
                    }
                    .font(.caption).frame(width: 220)
                }
            }
        }
        .padding(16)
    }

    // MARK: Shooting

    private func shoot(_ b: Boss, ammo: Int, left: Int) {
        guard b.isAlive, ammo > 0, left > 0 else { return }
        let t = now
        let w = arenaSize.width
        // where the monster will be when the bullet gets there
        let target = monsterX(b, left, at: t + Self.flight) * w
        let hit = abs(shipX * w - target) < hitHalfWidth(b)
        bullets.append(Bullet(x: shipX, t0: t, hit: hit))
        pendingShots += 1
        if hit { pendingHits += 1 }
        // forget old bullets
        bullets.removeAll { now - $0.t0 > 2.5 }
    }

    /// Send what was fired since the last flush
    private func flush(_ b: Boss) async {
        guard !flushing, pendingShots > 0 else { return }
        flushing = true
        let shots = pendingShots, hits = pendingHits
        inFlightShots = shots; inFlightHits = hits
        pendingShots = 0; pendingHits = 0
        await fc.fire(b, shots: shots, hits: hits)
        inFlightShots = 0; inFlightHits = 0
        flushing = false
    }
}

/// Fight Club: this week's World Boss for every Orbiter
struct FightClubPage: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(FightClubService.self) private var fc
    @Environment(FriendsService.self) private var friends
    @State private var battle: Boss?
    @State private var showing: ProfileTarget?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                header
                if let w = fc.worldBoss {
                    hero(w)
                    steps
                    HStack(alignment: .top, spacing: 16) {
                        leaderboard(w)
                        VStack(spacing: 16) {
                            slayerBoard
                            graveyard(except: w)
                        }
                    }
                } else {
                    VStack(spacing: 12) {
                        ProgressView()
                        Text("Looking for this week's monster…").foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, minHeight: 300)
                }
                if fc.bosses.contains(where: { !$0.isWorld && $0.isAlive }) {
                    FightClubCard()   // older monsters still being fought
                }
                if let e = fc.error { Text(e).font(.caption).foregroundStyle(.red) }
            }
            .padding(24)
        }
        .navigationTitle("Fight Club")
        .task { await fc.load() }
        .sheet(item: $battle) { BattleView(bossID: $0.id) }
        .sheet(item: $showing) { OrbiterProfileSheet(userID: $0.id) }
    }

    // MARK: Pieces

    private var header: some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text("FIGHT CLUB").font(.caption.weight(.heavy)).tracking(3).foregroundStyle(.red)
                Text("A monster attacks Orbit every week").font(.system(size: 28, weight: .bold, design: .rounded))
                Text("Every Orbiter fights it together. Study to earn bullets, shoot it down before Friday ends.")
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if let ship = PlanetPainter.bundleImage("fighter") {
                Image(nsImage: ship).resizable().scaledToFit().frame(width: 84, height: 84)
                    .rotationEffect(.degrees(-12))
                    .shadow(color: .cyan.opacity(0.4), radius: 12)
            }
        }
    }

    private func hero(_ b: Boss) -> some View {
        let left = fc.healthLeft(b)
        let me = friends.me?.id
        let ammo = fc.ammo(b, me: me)
        let people = fc.fighters(of: b).filter { $0.minutes > 0 || $0.damage > 0 }.count
        let share = Double(left) / Double(max(1, b.hp))
        return HStack(spacing: 28) {
            // the monster (or its grave)
            ZStack {
                Circle().fill(RadialGradient(colors: [Color.red.opacity(b.isAlive ? 0.45 : 0.15), .clear], center: .center, startRadius: 10, endRadius: 150))
                if !b.isAlive, let grave = PlanetPainter.bundleImage("boss-grave") {
                    Image(nsImage: grave).resizable().scaledToFill().frame(width: 200, height: 200)
                        .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
                } else if let img = monsterImage(b.monster) {
                    TimelineView(.animation(minimumInterval: 1 / 20, paused: AppActivity.paused)) { tl in
                        let t = tl.date.timeIntervalSinceReferenceDate
                        Image(nsImage: img).resizable().scaledToFit().frame(width: 210, height: 210)
                            .scaleEffect(x: 1 - 0.02 * sin(t * 2.4), y: 1 + 0.03 * sin(t * 2.4), anchor: .bottom)
                            .rotationEffect(.degrees(3 * sin(t * 1.3)), anchor: .bottom)
                            .offset(y: -6 * abs(sin(t * 1.6)))
                    }
                }
                // shadow on the floor
                Ellipse().fill(.black.opacity(0.45)).frame(width: 150, height: 18).blur(radius: 6).offset(y: 112)
            }
            .frame(width: 260, height: 260)

            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text(b.status == "defeated" ? "DEFEATED 🏆" : b.status == "escaped" ? "ESCAPED 💨" : "WORLD BOSS · ALIVE")
                        .font(.caption.weight(.heavy)).tracking(2)
                        .foregroundStyle(b.status == "defeated" ? .green : .red)
                    Spacer()
                    if b.isAlive { countdown(to: b.deadline) }
                }
                Text(b.title).font(.system(size: 30, weight: .heavy, design: .rounded))

                // health
                VStack(alignment: .leading, spacing: 6) {
                    GeometryReader { g in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Color.primary.opacity(0.08))
                            Capsule().fill(LinearGradient(colors: [Color(hex: "#FF4D4D"), Color(hex: "#B91C1C")], startPoint: .leading, endPoint: .trailing))
                                .frame(width: g.size.width * share)
                                .shadow(color: .red.opacity(0.6), radius: 8)
                        }
                    }
                    .frame(height: 16)
                    HStack {
                        Label("\(hm(left)) of \(hm(b.hp)) health left", systemImage: "heart.fill").foregroundStyle(.red)
                        Spacer()
                        Text("\(Int((1 - share) * 100))% down").foregroundStyle(.secondary)
                    }
                    .font(.callout.weight(.semibold).monospacedDigit())
                }

                HStack(spacing: 10) {
                    chip("person.3.fill", "\(people)", "fighting")
                    chip("bolt.horizontal.fill", "\(ammo)", "your bullets")
                    chip("scope", "\(fc.me(b, me)?.damage ?? 0)", "your damage")
                    chip("gift.fill", "\(b.pool.formatted()) 🚀", "prize")
                }

                HStack(spacing: 12) {
                    Button { battle = b } label: {
                        Label(b.isAlive ? "Fight" : "View the fight", systemImage: "scope")
                            .font(.headline)
                            .frame(width: 170, height: 44)
                            .background(Capsule().fill(LinearGradient(colors: [Color(hex: "#FF4D4D"), Color(hex: "#B91C1C")], startPoint: .top, endPoint: .bottom)))
                            .shadow(color: .red.opacity(0.55), radius: 14)
                    }
                    .buttonStyle(.plain)
                    Text(b.isAlive ? (ammo > 0 ? "Hold Space for rapid fire" : "No bullets yet — study with the timer to reload")
                                   : "A new monster arrives on Saturday.")
                        .font(.callout).foregroundStyle(.secondary)
                }
            }
        }
        .padding(24)
        .background(RoundedRectangle(cornerRadius: 26, style: .continuous)
            .fill(LinearGradient(colors: scheme == .dark ? [Color(hex: "#2A0A12").opacity(0.92), Color(hex: "#0B1020").opacity(0.92)]
                                                         : [Color(hex: "#FFE4E1"), Color(hex: "#FFF1E8")], startPoint: .topLeading, endPoint: .bottomTrailing)))
        .overlay(RoundedRectangle(cornerRadius: 26, style: .continuous).strokeBorder(Color.red.opacity(scheme == .dark ? 0.35 : 0.25)))
    }

    private func countdown(to end: Date) -> some View {
        TimelineView(.periodic(from: .now, by: 30)) { tl in
            let s = max(0, Int(end.timeIntervalSince(tl.date)))
            HStack(spacing: 6) {
                Image(systemName: "hourglass").foregroundStyle(.orange)
                ForEach([(s / 86400, "d"), ((s % 86400) / 3600, "h"), ((s % 3600) / 60, "m")], id: \.1) { v, u in
                    Text("\(v)\(u)").font(.callout.weight(.bold).monospacedDigit())
                        .padding(.horizontal, 8).padding(.vertical, 3)
                        .background(RoundedRectangle(cornerRadius: 7).fill(Color.primary.opacity(0.08)))
                }
                Text("left").font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func chip(_ icon: String, _ value: String, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Label(value, systemImage: icon).font(.headline.monospacedDigit())
            Text(label).font(.caption2).foregroundStyle(.secondary)
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.primary.opacity(0.07)))
    }

    private var steps: some View {
        HStack(spacing: 12) {
            step("timer", .cyan, "1 · Study", "Every minute you study with the timer this week is one bullet.")
            step("scope", .red, "2 · Fight", "Fly with ← →, fire with Space. Only hits do damage.")
            step("trophy.fill", .yellow, "3 · Share", "Beat it before Friday ends: \((fc.worldBoss?.pool ?? fc.prizePerWeek).formatted()) 🚀 split by damage; top damage wins the boss.")
        }
    }

    private func step(_ icon: String, _ tint: Color, _ title: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon).font(.system(size: 16, weight: .bold)).foregroundStyle(tint)
                .frame(width: 36, height: 36)
                .background(Circle().fill(tint.opacity(0.15)))
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.headline)
                Text(text).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.primary.opacity(0.05)))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Color.primary.opacity(0.07)))
    }

    private func leaderboard(_ b: Boss) -> some View {
        let me = friends.me?.id
        let list = fc.fighters(of: b).filter { $0.damage > 0 }.sorted { $0.damage > $1.damage }
        let total = max(1, list.reduce(0) { $0 + $1.damage })
        return VStack(alignment: .leading, spacing: 12) {
            Label("Most damage this week", systemImage: "trophy.fill").font(.headline).foregroundStyle(scheme == .dark ? Color.yellow : Color(hex: "#B7791F"))
            if list.isEmpty {
                Text("No hits yet — be the first!").foregroundStyle(.secondary).frame(maxWidth: .infinity, minHeight: 60)
            }
            ForEach(Array(list.enumerated()), id: \.element.user_id) { i, f in
                let name = f.user_id == me ? "You" : (friends.people[f.user_id]?.profile.name ?? fc.names[f.user_id] ?? "Orbiter")
                Button { showing = ProfileTarget(id: f.user_id) } label: {
                    HStack(spacing: 10) {
                        Text(i < 3 ? ["🥇", "🥈", "🥉"][i] : "\(i + 1)").frame(width: 26)
                        Avatar(name: f.user_id == me ? (friends.me?.name ?? name) : name, color: .red, size: 30,
                               planet: f.user_id == me ? friends.me?.avatar : friends.people[f.user_id]?.profile.avatar)
                        Text(name).font(.headline).lineLimit(1)
                        if i == 0, let badge = PlanetPainter.bundleImage("badge-slayer") {
                            Image(nsImage: badge).resizable().scaledToFit().frame(width: 14, height: 22).help("Top damage")
                        }
                        Spacer()
                        VStack(alignment: .trailing, spacing: 1) {
                            Text("\(f.damage) dmg").font(.callout.weight(.semibold).monospacedDigit())
                            Text("~\(fc.reward(b, damage: f.damage)) 🚀").font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 4)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Color.primary.opacity(0.05)))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Color.primary.opacity(0.07)))
    }

    /// Earlier weeks' monsters and how they ended
    /// A small board of who has won the most World Bosses
    private var slayerBoard: some View {
        let me = friends.me?.id
        return VStack(alignment: .leading, spacing: 10) {
            Label("Boss Slayers", systemImage: "crown.fill").font(.headline).foregroundStyle(scheme == .dark ? Color.yellow : Color(hex: "#B7791F"))
            if fc.slayers.isEmpty {
                Text("Win a World Boss with the most damage to appear here.").font(.caption).foregroundStyle(.secondary)
            }
            ForEach(Array(fc.slayers.prefix(5).enumerated()), id: \.element.id) { i, s in
                Button { showing = ProfileTarget(id: s.id) } label: {
                    HStack(spacing: 8) {
                        Text(i < 3 ? ["🥇", "🥈", "🥉"][i] : "\(i + 1)").frame(width: 22)
                        Text(s.id == me ? "You" : s.name).font(.callout.weight(.semibold)).lineLimit(1)
                        Spacer()
                        if let badge = PlanetPainter.bundleImage("badge-slayer") {
                            Image(nsImage: badge).resizable().scaledToFit().frame(width: 12, height: 18)
                        }
                        Text("\(s.wins)").font(.callout.weight(.bold).monospacedDigit())
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(18)
        .frame(width: 280, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Color.primary.opacity(0.05)))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Color.primary.opacity(0.07)))
    }

    private func graveyard(except current: Boss) -> some View {
        let past = fc.bosses.filter { $0.isWorld && $0.id != current.id }
        return VStack(alignment: .leading, spacing: 12) {
            Label("Graveyard", systemImage: "moon.stars.fill").font(.headline).foregroundStyle(.orange)
            if past.isEmpty {
                VStack(spacing: 8) {
                    if let grave = PlanetPainter.bundleImage("boss-grave") {
                        Image(nsImage: grave).resizable().scaledToFill().frame(width: 120, height: 90)
                            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous)).opacity(0.85)
                    }
                    Text("Beaten monsters rest here.").font(.caption).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
            }
            ForEach(past) { p in
                HStack(spacing: 10) {
                    if let img = monsterImage(p.monster) {
                        Image(nsImage: img).resizable().scaledToFit().frame(width: 40, height: 40).saturation(0)
                    }
                    VStack(alignment: .leading, spacing: 1) {
                        Text(p.title).font(.callout.weight(.semibold))
                        Text(p.status == "defeated" ? "Defeated 🏆" : p.status == "escaped" ? "Escaped 💨" : "Still alive")
                            .font(.caption).foregroundStyle(p.status == "defeated" ? .green : .secondary)
                    }
                }
            }
        }
        .padding(18)
        .frame(width: 280, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Color.primary.opacity(0.05)))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Color.primary.opacity(0.07)))
    }
}
