import SwiftUI

// Admin area for the website's admin role: Platform overview, the film review queue, Revenue
// (same /api/admin/payment endpoint as the site), Accounts, and the invite / assignment tools.
// Everything reads through the admin's own login (is_admin() in the database), never a service key.

// MARK: - Data

struct AccessRow: Decodable {
    let userId: String
    let plan: String?
    let status: String?
    let gameCredits: Int?
    let accessUntil: Date?
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: AnyKey.self)
        userId = c.flexString(AnyKey("user_id")) ?? ""
        plan = c.flexString(AnyKey("plan")); status = c.flexString(AnyKey("status"))
        gameCredits = c.flexInt(AnyKey("game_credits"))
        accessUntil = DateParse.parse(c.flexString(AnyKey("access_until")))
    }
    /// Website accessIsActive.
    var isActive: Bool { ["comp", "trial", "active"].contains(status ?? "") && (accessUntil.map { $0 > Date() } ?? true) }
    /// Website adminGamesLeft: only pay-per-game accounts with live access have a count.
    var gamesLeft: Int? { plan == "pay_per_game" && ["active", "comp", "trial"].contains(status ?? "") ? max(0, gameCredits ?? 0) : nil }
}

struct AssignmentRow: Decodable {
    let coachId: String, goalieId: String, active: Bool
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: AnyKey.self)
        coachId = c.flexString(AnyKey("coach_id")) ?? ""; goalieId = c.flexString(AnyKey("goalie_id")) ?? ""
        active = c.flexBool(AnyKey("active")) ?? true
    }
}

struct PurchaseRow: Decodable, Identifiable {
    var id: String { sessionId }
    let sessionId: String, userId: String, credits: Int, amountCents: Int, createdAt: Date?
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: AnyKey.self)
        sessionId = c.flexString(AnyKey("stripe_session_id")) ?? UUID().uuidString
        userId = c.flexString(AnyKey("user_id")) ?? ""
        credits = c.flexInt(AnyKey("credits")) ?? 0
        amountCents = c.flexInt(AnyKey("amount_total")) ?? 0
        createdAt = DateParse.parse(c.flexString(AnyKey("created_at")))
    }
    /// Website revMethod / revSourceLabel.
    var method: String {
        guard sessionId.hasPrefix("manual_") else { return "stripe" }
        let parts = sessionId.split(separator: "_")
        let t = parts.count > 2 ? String(parts[2]) : ""
        return ["stripe", "cash", "other", "etransfer"].contains(t) ? t : "etransfer"
    }
    var sourceLabel: String {
        switch method {
        case "stripe": return sessionId.hasPrefix("manual_") ? "Stripe (logged by hand)" : "Stripe"
        case "cash": return "Cash"
        case "other": return "Other"
        default: return "E-transfer"
        }
    }
}

struct GameOwnerRow: Decodable { let userId: String
    init(from decoder: Decoder) throws { userId = (try decoder.container(keyedBy: AnyKey.self)).flexString(AnyKey("user_id")) ?? "" } }
struct RequestRow: Decodable { let userId: String
    init(from decoder: Decoder) throws { userId = (try decoder.container(keyedBy: AnyKey.self)).flexString(AnyKey("user_id")) ?? "" } }

@MainActor
final class AdminStore: ObservableObject {
    @Published var profiles: [Profile] = []
    @Published var assignments: [AssignmentRow] = []
    @Published var access: [AccessRow] = []
    @Published var accessRequests: Set<String> = []
    @Published var gameOwners: [String] = []
    @Published var purchases: [PurchaseRow] = []
    @Published var queue: [GameVideo] = []
    @Published var loading = false
    @Published var error: String?
    @Published var revenueError: String?

    var goalies: [Profile] { profiles.filter { $0.role == .goalie }.sorted { ($0.fullName ?? "") < ($1.fullName ?? "") } }
    var coaches: [Profile] { profiles.filter { $0.role == .coach }.sorted { ($0.fullName ?? "") < ($1.fullName ?? "") } }
    func name(_ id: String) -> String { profiles.first { $0.id == id }?.fullName ?? "Unnamed" }

    func load() async {
        #if DEBUG
        if AppState.debugScreen == "admin" { loadSample(); return }
        #endif
        loading = true; error = nil
        defer { loading = false }
        let db = SupabaseClient.shared
        do {
            async let p: [Profile] = db.select("profiles", query: "select=*")
            async let a: [AssignmentRow] = db.select("coach_goalie_assignments", query: "select=*")
            async let ac: [AccessRow] = db.select("goalie_access", query: "select=*")
            async let rq: [RequestRow] = (try? await db.select("feedback", query: "category=eq.access_request&select=user_id")) ?? []
            async let g: [GameOwnerRow] = db.select("Games", query: "select=user_id")
            async let v: [GameVideo] = (try? await db.select("game_videos",
                query: "parent_video_id=is.null&or=(status.is.null,status.neq.clip)&review_status=neq.approved&select=*&order=created_at.desc&limit=200")) ?? []
            (profiles, assignments, access, gameOwners, queue) = try await (p, a, ac, g.map(\.userId), v)
            accessRequests = Set(await rq.map(\.userId))
        } catch {
            self.error = error.localizedDescription
        }
        await loadRevenue()
    }

    func loadRevenue() async {
        struct R: Decodable { let purchases: [PurchaseRow]? }
        do {
            let r: R = try await APIClient.admin("payment", ["op": AnyEncodable("list")])
            purchases = (r.purchases ?? []).sorted { ($0.createdAt ?? .distantPast) > ($1.createdAt ?? .distantPast) }
            revenueError = nil
        } catch {
            revenueError = "Could not load revenue: \(error.localizedDescription)"
        }
    }

    /// Website accessBadgeHtml: Paid, Free trial, Free, Requested or No access.
    func accessLabel(_ goalieId: String) -> (String, Color) {
        guard let row = access.first(where: { $0.userId == goalieId }) else {
            return accessRequests.contains(goalieId) ? ("Requested", NX.warning) : ("No access", NX.textMuted)
        }
        guard row.isActive else { return ("No access", NX.textMuted) }
        if row.status == "comp" { return ("Free", NX.ice) }
        return purchases.contains { $0.userId == goalieId } ? ("Paid", NX.success) : ("Free trial", NX.warning)
    }
}

#if DEBUG
extension AdminStore {
    /// Debug-only sample for visual QA (-NXScreen admin). Never in Release builds.
    func loadSample() {
        func d<T: Decodable>(_ j: String) -> [T] { (try? JSONDecoder().decode([T].self, from: Data(j.utf8))) ?? [] }
        let now = ISO8601DateFormatter().string(from: Date())
        profiles = d(#"[{"id":"g1","full_name":"Alex Morgan","role":"goalie","team":"Northside Wolves","birth_year":2009},{"id":"g2","full_name":"Sam Rivera","role":"goalie","team":"Bay Storm","birth_year":2010},{"id":"g3","full_name":"Jordan Lee","role":"goalie","team":"River City","birth_year":2008},{"id":"c1","full_name":"Coach Dana","role":"coach"}]"#)
        assignments = d(#"[{"coach_id":"c1","goalie_id":"g1","active":true},{"coach_id":"c1","goalie_id":"g2","active":true}]"#)
        access = d(#"[{"user_id":"g1","plan":"pay_per_game","status":"active","game_credits":3},{"user_id":"g2","plan":"pay_per_game","status":"trial","game_credits":0},{"user_id":"g3","plan":"free","status":"comp"}]"#)
        gameOwners = ["g1", "g1", "g1", "g1", "g1", "g2", "g2", "g3"]
        purchases = d(#"[{"stripe_session_id":"cs_live_1","user_id":"g1","credits":5,"amount_total":9000,"created_at":"\#(now)"},{"stripe_session_id":"manual_2026-10-12_etransfer_ab12","user_id":"g1","credits":3,"amount_total":5400,"created_at":"2026-10-12T17:00:00Z"}]"#)
        queue = d(#"[{"id":99,"user_id":"g2","review_status":"in_review","created_at":"\#(now)","requested_game":{"date":"2026-11-30","opponent":"East Valley"}},{"id":98,"user_id":"g3","review_status":"received","created_at":"\#(now)","requested_game":{"date":"2026-11-29","opponent":"Harbour Kings"}}]"#)
    }
}
#endif

extension APIClient {
    /// POST /api/admin/:action with the admin's own access token.
    static func admin<T: Decodable>(_ action: String, _ fields: [String: AnyEncodable]) async throws -> T {
        try await adminPost("api/admin/\(action)", fields)
    }
}

// MARK: - Screen

struct AdminView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var app: AppState
    @StateObject private var admin = AdminStore()
    @State private var cue: FilmCue?
    @State private var showLogPayment = false
    @State private var showInvite = false
    @State private var showAssign = false
    @State private var goalieQuery = ""
    var onViewGoalie: (String) -> Void = { _ in }

    var body: some View {
        VStack(spacing: 0) {
            AppBar(title: "Admin", onBack: { dismiss() })
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if let e = admin.error { ErrorStateCard(message: e) { Task { await admin.load() } } }
                    overview
                    reviewQueue
                    revenue
                    accounts
                    tools
                }
                .padding(.horizontal, NX.margin).padding(.bottom, 40)
            }
            .refreshable { await admin.load() }
        }
        .nxScreen()
        .task { if admin.profiles.isEmpty { await admin.load() } }
        .fullScreenCover(item: $cue) { FilmPlayerView(cue: $0) }
        .sheet(isPresented: $showLogPayment) { LogPaymentSheet(admin: admin) }
        .sheet(isPresented: $showInvite) { InviteGoaliesSheet(admin: admin) }
        .sheet(isPresented: $showAssign) { AssignmentSheet(admin: admin) }
    }

    // Platform overview
    private var overview: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Platform overview").font(.fgSection).foregroundStyle(.white).padding(.top, 6)
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
                tile("Goalies", "\(admin.goalies.count)")
                tile("Coaches", "\(admin.coaches.count)")
                tile("Games tracked", "\(admin.gameOwners.count)")
                tile("Active assignments", "\(admin.assignments.filter(\.active).count)")
            }
        }
    }

    private func tile(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            FGCardLabel(text: label)
            Text(admin.loading && admin.profiles.isEmpty ? "—" : value).font(.sora(28, .light)).foregroundStyle(.white).monospacedDigit()
        }
        .fgCard(padding: 16, radius: 22)
    }

    // Review queue
    private var reviewQueue: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Review").font(.fgSection).foregroundStyle(.white)
                Spacer()
                Text("\(admin.queue.count) waiting").font(.sora(12)).foregroundStyle(.white.opacity(0.55))
            }
            .padding(.top, 10)
            VStack(spacing: 0) {
                if admin.queue.isEmpty {
                    Text(admin.loading ? "Loading…" : "Nothing waiting for review.").font(.sora(13)).foregroundStyle(.white.opacity(0.6)).padding(.vertical, 14)
                }
                ForEach(Array(admin.queue.prefix(40).enumerated()), id: \.element.id) { i, v in
                    Button { cue = FilmCue(videoId: v.id.value, start: 0, title: "vs \(v.requested?.opponent ?? "Opponent")") } label: {
                        HStack(spacing: 12) {
                            FGThumb(size: 44)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(admin.name(v.userId ?? "")).font(.sora(14, .semibold)).foregroundStyle(.white).lineLimit(1)
                                Text("vs \(v.requested?.opponent ?? "Opponent") · \(v.requested?.date ?? "") · sent \(Fmt.relative(v.createdAt))")
                                    .font(.sora(11)).foregroundStyle(.white.opacity(0.55)).lineLimit(1)
                            }
                            Spacer(minLength: 6)
                            FGStatusChip(status: status(v))
                        }
                        .padding(.vertical, 10)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    if i < min(40, admin.queue.count) - 1 { Rectangle().fill(Color.white.opacity(0.07)).frame(height: 1) }
                }
            }
            .padding(.horizontal, 14)
            .background(FGCardBackground())
            Link(destination: AppConfig.apiBaseURL) {
                Label("Tag shots and approve on the website", systemImage: "safari").font(.sora(13, .semibold)).foregroundStyle(NX.ice)
            }
            Text("Tap a film to watch it. Running the AI, tagging shots on the video and approving to publish stay on the website, where there's room for the tagging tools.")
                .font(.nxCaption).foregroundStyle(NX.textMuted)
        }
    }

    private func status(_ v: GameVideo) -> GameStatus {
        switch v.reviewStatus { case .received: .pending; case .inReview: .inReview; case .needsAttention: .needsAction; case .approved: .completed }
    }

    // Revenue (website renderRevenueTab)
    private var revenue: some View {
        let rows = admin.purchases
        let total = rows.reduce(0) { $0 + $1.amountCents }
        let thisMonth = monthKey(Date())
        let month = rows.filter { $0.createdAt.map(monthKey) == thisMonth }.reduce(0) { $0 + $1.amountCents }
        let games = rows.reduce(0) { $0 + $1.credits }
        let customers = Set(rows.map(\.userId)).count
        let byMonth = Dictionary(grouping: rows) { $0.createdAt.map(monthKey) ?? "—" }.sorted { $0.key > $1.key }
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Revenue").font(.fgSection).foregroundStyle(.white)
                Spacer()
                Button("Log a payment") { showLogPayment = true }.font(.sora(13, .semibold)).foregroundStyle(NX.ice)
            }
            .padding(.top, 10)
            if let e = admin.revenueError { Text(e).font(.sora(12)).foregroundStyle(NX.error) }
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
                tile("All-time revenue", money(total))
                tile("This month", money(month))
                tile("Games sold", "\(games)")
                tile("Paying customers", "\(customers)")
            }
            TableCard(title: "By month", headers: ["Month", "Payments", "Games", "Stripe", "Other", "Total"],
                      rows: byMonth.map { k, list in
                          let stripe = list.filter { $0.method == "stripe" }.reduce(0) { $0 + $1.amountCents }
                          let other = list.filter { $0.method != "stripe" }.reduce(0) { $0 + $1.amountCents }
                          return [monthLabel(k), "\(list.count)", "\(list.reduce(0) { $0 + $1.credits })", money(stripe), money(other), money(stripe + other)]
                      })
            VStack(alignment: .leading, spacing: 8) {
                FGCardLabel(text: "All payments")
                if rows.isEmpty { Text("No payments yet.").font(.sora(13)).foregroundStyle(.white.opacity(0.6)) }
                ForEach(rows.prefix(60)) { r in
                    HStack(alignment: .firstTextBaseline) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(admin.name(r.userId)).font(.sora(13, .semibold)).foregroundStyle(.white)
                            Text("\(r.createdAt.map { Fmt.shortDate.string(from: $0) } ?? "—") · \(r.sourceLabel) · \(r.credits) game\(r.credits == 1 ? "" : "s")")
                                .font(.sora(11)).foregroundStyle(.white.opacity(0.55))
                        }
                        Spacer()
                        Text(money(r.amountCents)).font(.sora(14, .semibold)).foregroundStyle(.white).monospacedDigit()
                    }
                    .padding(.vertical, 4)
                }
            }
            .fgCard(padding: 16)
        }
    }

    private func money(_ cents: Int) -> String {
        let f = NumberFormatter(); f.numberStyle = .currency; f.currencyCode = "CAD"; f.maximumFractionDigits = cents % 100 == 0 ? 0 : 2
        return f.string(from: NSNumber(value: Double(cents) / 100)) ?? "$\(cents / 100)"
    }
    /// Calendar month in Ontario, so a late-night payment lands in the right month (website revMonthKey).
    private func monthKey(_ d: Date) -> String {
        var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "America/Toronto")!
        let c = cal.dateComponents([.year, .month], from: d)
        return String(format: "%04d-%02d", c.year ?? 0, c.month ?? 0)
    }
    private func monthLabel(_ k: String) -> String {
        let p = k.split(separator: "-").compactMap { Int($0) }
        guard p.count == 2, let d = Calendar.current.date(from: DateComponents(year: p[0], month: p[1], day: 1)) else { return k }
        return d.formatted(.dateTime.month(.abbreviated).year())
    }

    // Accounts (website renderAdminGoalies / renderAdminCoaches)
    private var accounts: some View {
        let list = admin.goalies.filter { goalieQuery.isEmpty || ($0.fullName ?? "").localizedCaseInsensitiveContains(goalieQuery) || ($0.team ?? "").localizedCaseInsensitiveContains(goalieQuery) }
        return VStack(alignment: .leading, spacing: 12) {
            Text("Accounts").font(.fgSection).foregroundStyle(.white).padding(.top, 10)
            NXTextField(label: "Search goalies", icon: "magnifyingglass", text: $goalieQuery, autocapitalization: .never)
            VStack(spacing: 0) {
                ForEach(Array(list.enumerated()), id: \.element.id) { i, g in
                    let games = admin.gameOwners.filter { $0 == g.id }.count
                    let coaches = admin.assignments.filter { $0.goalieId == g.id && $0.active }.count
                    let left = admin.access.first { $0.userId == g.id }?.gamesLeft
                    let badge = admin.accessLabel(g.id)
                    Button { onViewGoalie(g.id); dismiss() } label: {
                        HStack(spacing: 12) {
                            AvatarView(profile: g, size: 36)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(g.fullName ?? "Unnamed").font(.sora(14, .semibold)).foregroundStyle(.white).lineLimit(1)
                                Text([g.team, g.birthYear.map(String.init)].compactMap { $0 }.joined(separator: " · ").ifBlank("—") + " · \(games) game\(games == 1 ? "" : "s") · \(coaches) coach\(coaches == 1 ? "" : "es")")
                                    .font(.sora(11)).foregroundStyle(.white.opacity(0.55)).lineLimit(1)
                            }
                            Spacer(minLength: 6)
                            VStack(alignment: .trailing, spacing: 4) {
                                Text(badge.0).font(.sora(10, .semibold)).foregroundStyle(badge.1)
                                    .padding(.horizontal, 8).padding(.vertical, 3).background(Capsule().fill(badge.1.opacity(0.14)))
                                if let left { Text("\(left) left").font(.sora(11, .semibold)).foregroundStyle(left == 0 ? NX.error : .white.opacity(0.7)) }
                            }
                        }
                        .padding(.vertical, 10)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint("Opens this goalie's stats")
                    if i < list.count - 1 { Rectangle().fill(Color.white.opacity(0.07)).frame(height: 1) }
                }
            }
            .padding(.horizontal, 14)
            .background(FGCardBackground())
            Text("Tap a goalie to see their stats, games and film in the app.").font(.nxCaption).foregroundStyle(NX.textMuted)
            TableCard(title: "Coaches", headers: ["Coach", "Goalies"],
                      rows: admin.coaches.map { c in
                          let names = admin.assignments.filter { $0.coachId == c.id && $0.active }.map { admin.name($0.goalieId) }
                          return [c.fullName ?? "Unnamed", names.isEmpty ? "—" : names.joined(separator: ", ")]
                      })
        }
    }

    private var tools: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Tools").font(.fgSection).foregroundStyle(.white).padding(.top, 10)
            Button("Invite goalies by email") { showInvite = true }.buttonStyle(.nxSecondary)
            Button("Create assignment") { showAssign = true }.buttonStyle(.nxSecondary)
            Text("Moving games between accounts, email recaps, editing access, buying games for someone and deleting accounts are on the website.")
                .font(.nxCaption).foregroundStyle(NX.textMuted)
        }
    }
}

private extension String { func ifBlank(_ s: String) -> String { isEmpty ? s : self } }

// MARK: - Log a payment (website "Log a payment", /api/admin/payment op add)

private struct LogPaymentSheet: View {
    @ObservedObject var admin: AdminStore
    @Environment(\.dismiss) private var dismiss
    @State private var who = ""
    @State private var amount = ""
    @State private var games = "1"
    @State private var date = Date()
    @State private var method = "etransfer"
    @State private var addCredits = true
    @State private var saving = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                Picker("Who paid", selection: $who) {
                    Text("Choose…").tag("")
                    Section("Coaches") { ForEach(admin.coaches) { Text($0.fullName ?? "Unnamed coach").tag($0.id) } }
                    Section("Goalies") { ForEach(admin.goalies) { Text($0.fullName ?? "Unnamed goalie").tag($0.id) } }
                }
                TextField("Amount (CAD)", text: $amount).keyboardType(.decimalPad)
                TextField("Games bought", text: $games).keyboardType(.numberPad)
                DatePicker("Date", selection: $date, displayedComponents: .date)
                Picker("Method", selection: $method) {
                    Text("E-transfer").tag("etransfer"); Text("Cash").tag("cash"); Text("Stripe (missed)").tag("stripe"); Text("Other").tag("other")
                }
                Toggle("Add the games to their balance", isOn: $addCredits)
                if let error { Text(error).foregroundStyle(.red) }
            }
            .navigationTitle("Log a payment")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(saving ? "Saving…" : "Log payment") { Task { await save() } }.disabled(saving || who.isEmpty || amount.isEmpty)
                }
            }
        }
    }

    private func save() async {
        saving = true; defer { saving = false }
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"; f.timeZone = TimeZone(identifier: "America/Toronto")
        struct Ok: Decodable {}
        do {
            let _: Ok = try await APIClient.admin("payment", [
                "op": AnyEncodable("add"), "userId": AnyEncodable(who), "amount": AnyEncodable(Double(amount.replacingOccurrences(of: ",", with: ".")) ?? 0),
                "credits": AnyEncodable(Int(games) ?? 0), "date": AnyEncodable(f.string(from: date)), "method": AnyEncodable(method), "addCredits": AnyEncodable(addCredits),
            ])
            Haptics.success()
            await admin.load()
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }
}

// MARK: - Invite goalies (/api/admin/invite-goalies)

private struct InviteGoaliesSheet: View {
    @ObservedObject var admin: AdminStore
    @Environment(\.dismiss) private var dismiss
    @State private var coachId = ""
    @State private var rows: [(name: String, email: String)] = [("", "")]
    @State private var sending = false
    @State private var result: String?

    var body: some View {
        NavigationStack {
            Form {
                Picker("Coach", selection: $coachId) {
                    Text("Choose…").tag("")
                    ForEach(admin.coaches) { Text($0.fullName ?? "Unnamed coach").tag($0.id) }
                }
                Section("Goalies") {
                    ForEach(rows.indices, id: \.self) { i in
                        TextField("Name", text: Binding(get: { rows[i].name }, set: { rows[i].name = $0 }))
                        TextField("Email", text: Binding(get: { rows[i].email }, set: { rows[i].email = $0 }))
                            .keyboardType(.emailAddress).textInputAutocapitalization(.never).autocorrectionDisabled()
                    }
                    Button("Add another") { rows.append(("", "")) }
                }
                if let result { Text(result) }
            }
            .navigationTitle("Invite goalies")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(sending ? "Sending…" : "Send invites") { Task { await send() } }
                        .disabled(sending || coachId.isEmpty || !rows.contains { $0.email.contains("@") })
                }
            }
        }
    }

    private func send() async {
        sending = true; defer { sending = false }
        struct G: Encodable { let email: String; let name: String }
        struct R: Decodable { let results: [Item]?; struct Item: Decodable { let email: String?; let status: String?; let link: String? } }
        let list = rows.filter { $0.email.contains("@") }.map { G(email: $0.email.trimmingCharacters(in: .whitespaces), name: $0.name) }
        do {
            let r: R = try await APIClient.admin("invite-goalies", ["coachId": AnyEncodable(coachId), "goalies": AnyEncodable(list)])
            let n = r.results?.count ?? list.count
            let links = (r.results ?? []).compactMap { $0.link }.count
            result = "Done: \(n) goalie\(n == 1 ? "" : "s") set up.\(links > 0 ? " \(links) invite email\(links == 1 ? "" : "s") couldn't be sent; send those links from the website." : "")"
            Haptics.success()
            await admin.load()
        } catch {
            result = error.localizedDescription
        }
    }
}

// MARK: - Create assignment (coach_goalie_assignments insert, as the website does)

private struct AssignmentSheet: View {
    @ObservedObject var admin: AdminStore
    @Environment(\.dismiss) private var dismiss
    @State private var coachId = ""
    @State private var goalieId = ""
    @State private var saving = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                Picker("Coach", selection: $coachId) { Text("Choose…").tag(""); ForEach(admin.coaches) { Text($0.fullName ?? "Unnamed coach").tag($0.id) } }
                Picker("Goalie", selection: $goalieId) { Text("Choose…").tag(""); ForEach(admin.goalies) { Text($0.fullName ?? "Unnamed goalie").tag($0.id) } }
                if admin.assignments.contains(where: { $0.coachId == coachId && $0.goalieId == goalieId && $0.active }) {
                    Text("This coach already has this goalie.").foregroundStyle(.secondary)
                }
                if let error { Text(error).foregroundStyle(.red) }
            }
            .navigationTitle("Create assignment")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(saving ? "Saving…" : "Create") { Task { await save() } }.disabled(saving || coachId.isEmpty || goalieId.isEmpty)
                }
            }
        }
    }

    private func save() async {
        saving = true; defer { saving = false }
        struct Row: Encodable { let coach_id: String; let goalie_id: String; let active: Bool }
        do {
            try await SupabaseClient.shared.insertIgnoringResult("coach_goalie_assignments", Row(coach_id: coachId, goalie_id: goalieId, active: true))
            Haptics.success()
            await admin.load()
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }
}
