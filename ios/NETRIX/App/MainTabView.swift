import SwiftUI

enum MainTab: Hashable { case home, history, stats, profile }

/// Floating tab bar from the design: a pill with Home / History / Stats / Profile and a
/// separate round "+" that starts a game submission.
struct MainTabView: View {
    @EnvironmentObject private var app: AppState
    @EnvironmentObject private var store: GoalieStore
    @State private var tab: MainTab = .home
    @State private var showSubmit = false
    @State private var homePath = NavigationPath()
    @State private var historyPath = NavigationPath()
    @State private var statsPath = NavigationPath()
    @State private var profilePath = NavigationPath()
    /// The bar slides away while scrolling down a page and comes back on the way up.
    @State private var barHidden = false

    /// Detail screens hide the tab bar, as in the designs.
    private var atRoot: Bool {
        switch tab {
        case .home: homePath.isEmpty
        case .history: historyPath.isEmpty
        case .stats: statsPath.isEmpty
        case .profile: profilePath.isEmpty
        }
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            Group {
                switch tab {
                case .home:
                    NavigationStack(path: $homePath) {
                        HomeView(onSubmit: { showSubmit = true }, onSeeAll: { tab = .history })
                            .withAppDestinations()
                    }
                case .history:
                    NavigationStack(path: $historyPath) { HistoryView(onSubmit: { showSubmit = true }).withAppDestinations() }
                case .stats:
                    NavigationStack(path: $statsPath) { PerformanceView(onSubmit: { showSubmit = true }).withAppDestinations() }
                case .profile:
                    NavigationStack(path: $profilePath) { ProfileView().withAppDestinations() }
                }
            }
            .environment(\.isTabBarHidden, barHidden)
            .environment(\.setTabBarHidden) { hide in
                guard hide != barHidden else { return }
                withAnimation(.spring(response: 0.35, dampingFraction: 0.9)) { barHidden = hide }
            }

            if atRoot && !barHidden {
                // Content fades out behind the bar instead of colliding with it.
                // Figma "Bottom fade": 170pt, clear → 85% at 55% → solid.
                LinearGradient(stops: [.init(color: NX.base.opacity(0), location: 0), .init(color: NX.base.opacity(0.85), location: 0.55),
                                       .init(color: NX.base, location: 1)], startPoint: .top, endPoint: .bottom)
                    .frame(height: 150)
                    .ignoresSafeArea(edges: .bottom)
                    .allowsHitTesting(false)
                    .transition(.opacity)
                TabBar(tab: $tab, onPlus: { showSubmit = true })
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.easeInOut(duration: 0.2), value: atRoot)
        .onChange(of: tab) { _, _ in barHidden = false }
        .onChange(of: atRoot) { _, _ in barHidden = false }
        .ignoresSafeArea(.keyboard)
        .fullScreenCover(isPresented: $showSubmit) {
            SubmitFlowView()
                .environmentObject(app)
                .environmentObject(store)
                .environmentObject(UploadManager.shared)
        }
        .task(id: app.selectedGoalieId) {
            #if DEBUG
            if let screen = AppState.debugScreen {
                // A page opened while the splash is still fading out never gets touches.
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                openDebug(screen); return
            }
            #endif
            await app.refreshStore(force: false)
            // Asked once, when the goalie's games are on screen; otherwise report alerts could never arrive.
            if store.hasLoaded { await ReportWatcher.requestPermissionIfNeeded() }
        }
        .onChange(of: app.pendingRoute) { _, route in if let route { open(route); app.pendingRoute = nil } }
        .onAppear { if let route = app.pendingRoute { open(route); app.pendingRoute = nil } }
        .onChange(of: store.lastChanges) { _, changes in
            if let c = changes.first { app.toast = Toast(c.title, message: c.body, style: c.pref == .reports ? .success : .info) }
        }
        .onReceive(NotificationCenter.default.publisher(for: .filmUploadFinished)) { _ in
            app.toast = Toast("Game submitted", message: "An analyst will review it shortly.", style: .success)
            Task { await app.refreshStore() }
        }
    }
}

extension MainTabView {
    /// Opens a route from a notification, widget, Shortcut or netrix:// link.
    func open(_ route: String) {
        let parts = route.split(separator: ":", maxSplits: 1).map(String.init)
        switch parts.first {
        case "submit": showSubmit = true
        case "history": tab = .history; historyPath = NavigationPath()
        case "stats": tab = .stats; statsPath = NavigationPath()
        case "profile": tab = .profile
        case "latest":
            tab = .home; homePath = NavigationPath()
            if let m = store.games.first { homePath.append(AppRoute.game(m)) }
        case "inbox": tab = .home; homePath = NavigationPath(); homePath.append(AppRoute.inbox)
        case "game":
            tab = .home; homePath = NavigationPath()
            if parts.count > 1, let m = store.games.first(where: { $0.game.id.value == parts[1] }) { homePath.append(AppRoute.game(m)) }
            else { tab = .history }
        case "request":
            tab = .home; homePath = NavigationPath()
            if parts.count > 1, let v = store.requests.first(where: { $0.id.value == parts[1] }) { homePath.append(AppRoute.request(v)) }
            else { tab = .history }
        default: tab = .home
        }
    }
}

#if DEBUG
extension MainTabView {
    func openDebug(_ screen: String) {
        switch screen {
        case "history": tab = .history
        case "stats": tab = .stats
        case "profile": tab = .profile
        case "submit": showSubmit = true
        case "report": if let g = store.games.first { homePath.append(AppRoute.report(g)) }
        case "summary": if let g = store.games.first { homePath.append(AppRoute.game(g)) }
        case "skills": homePath.append(AppRoute.skills)
        case "patterns": homePath.append(AppRoute.patterns)
        case "periods": tab = .stats; statsPath.append(AppRoute.periods)
        case "situations": tab = .stats; statsPath.append(AppRoute.situations)
        case "rebounds": tab = .stats; statsPath.append(AppRoute.rebounds)
        case "puck": tab = .stats; statsPath.append(AppRoute.puck)
        case "opponents": tab = .stats; statsPath.append(AppRoute.opponents)
        case "opponent": if let o = OpponentRecord.all(store.seasonGames).first { tab = .stats; statsPath.append(AppRoute.opponent(o.name)) }
        case "trends": tab = .stats; statsPath.append(AppRoute.skills)
        case "admin": tab = .profile; profilePath.append(AppRoute.admin)
        case "progress": if let v = store.requests.first { homePath.append(AppRoute.request(v)) }
        case "account": tab = .profile; profilePath.append(AppRoute.accountSettings)
        case "inbox": homePath.append(AppRoute.inbox)
        case "notifsettings": tab = .profile; profilePath.append(AppRoute.notifications)
        case "avatar": tab = .profile
        case "scout": homePath.append(AppRoute.scout)
        case "link": if let v = store.requests.first(where: { $0.link != nil }) { homePath.append(AppRoute.request(v)) }
        default: break
        }
    }
}
#endif

private struct TabBar: View {
    @Binding var tab: MainTab
    let onPlus: () -> Void

    private let items: [(MainTab, String, String)] = [
        (.home, "house", "Home"), (.history, "clock", "History"), (.stats, "chart.bar", "Stats"), (.profile, "person", "Profile"),
    ]

    // Figma "Tab bar": 268×64 pill (radius 32) with a 76×52 active capsule, and a 68pt round "+".
    private let barFill = LinearGradient(colors: [Color(hex: 0x262933).opacity(0.92), Color(hex: 0x14171F).opacity(0.92)], startPoint: .top, endPoint: .bottom)

    var body: some View {
        HStack(spacing: 14) {
            HStack(spacing: 0) {
                ForEach(items, id: \.0) { item in
                    Button {
                        if tab != item.0 { Haptics.select() }
                        withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) { tab = item.0 }
                    } label: {
                        Image(systemName: item.1)
                            .font(.system(size: 17, weight: .regular))
                            .foregroundStyle(tab == item.0 ? .white : .white.opacity(0.45))
                            .frame(maxWidth: .infinity).frame(height: 52)
                            .background {
                                if tab == item.0 {
                                    Capsule()
                                        .fill(LinearGradient(colors: [Color(hex: 0x3D424F), Color(hex: 0x292B36)], startPoint: .top, endPoint: .bottom))
                                        .overlay(Capsule().strokeBorder(LinearGradient(colors: [.white.opacity(0.25), .white.opacity(0.02)], startPoint: .top, endPoint: .bottom), lineWidth: 1))
                                        .frame(width: 76)
                                }
                            }
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(item.2)
                    .accessibilityAddTraits(tab == item.0 ? .isSelected : [])
                }
            }
            .padding(6)
            .frame(height: 64)
            .background(Capsule().fill(.ultraThinMaterial).environment(\.colorScheme, .dark))
            .background(Capsule().fill(barFill))
            .overlay(Capsule().strokeBorder(LinearGradient(colors: [.white.opacity(0.22), .white.opacity(0.04)], startPoint: .top, endPoint: .bottom), lineWidth: 1))
            .shadow(color: .black.opacity(0.45), radius: 15, y: 14)

            Button { Haptics.tap(.medium); onPlus() } label: {
                Image(systemName: "plus")
                    .font(.system(size: 19, weight: .medium))
                    .foregroundStyle(.white)
                    .frame(width: 68, height: 68)
                    .background(Circle().fill(.ultraThinMaterial).environment(\.colorScheme, .dark))
                    .background(Circle().fill(barFill))
                    .overlay(Circle().strokeBorder(LinearGradient(colors: [.white.opacity(0.35), .white.opacity(0.04)], startPoint: .top, endPoint: .bottom), lineWidth: 1.2))
                    .shadow(color: .black.opacity(0.45), radius: 15, y: 14)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Submit a game")
        }
        .padding(.horizontal, NX.margin)
        .padding(.bottom, 2)
    }
}

/// Admin screen; "view goalie" switches the app to that goalie and goes Home.
private struct AdminRoute: View {
    @EnvironmentObject private var app: AppState
    var body: some View {
        AdminView(onViewGoalie: { id in app.selectedGoalieId = id; app.pendingRoute = "home" })
    }
}

// MARK: - Bar hides while scrolling

private struct SetTabBarHiddenKey: EnvironmentKey { static let defaultValue: (Bool) -> Void = { _ in } }
extension EnvironmentValues {
    var isTabBarHidden: Bool {
        get { self[IsTabBarHiddenKey.self] }
        set { self[IsTabBarHiddenKey.self] = newValue }
    }
    var setTabBarHidden: (Bool) -> Void {
        get { self[SetTabBarHiddenKey.self] }
        set { self[SetTabBarHiddenKey.self] = newValue }
    }
}

private struct IsTabBarHiddenKey: EnvironmentKey { static let defaultValue = false }

/// On a tab's main page: scrolling down hides the floating bar, scrolling up (or reaching the
/// top) brings it back, so it never sits over what you're reading or about to tap.
private struct HidesTabBarOnScroll: ViewModifier {
    @Environment(\.setTabBarHidden) private var setHidden
    // The real state: the bar also comes back on its own when a page opens or closes.
    @Environment(\.isTabBarHidden) private var hidden
    @State private var anchor: CGFloat = 0

    struct Position: Equatable { let y: CGFloat; let maxY: CGFloat }

    func body(content: Content) -> some View {
        // Room for the floating bar, so the last row always scrolls clear of it. It has to sit on the page
        // itself: an inset outside the NavigationStack doesn't reach the scroll view.
        tracked(content.contentMargins(.bottom, 112, for: .scrollContent))
    }

    @ViewBuilder private func tracked(_ content: some View) -> some View {
        if #available(iOS 18.0, *) {
            content.onScrollGeometryChange(for: Position.self, of: { g in
                Position(y: g.contentOffset.y + g.contentInsets.top,
                         maxY: g.contentSize.height + g.contentInsets.top + g.contentInsets.bottom - g.bounds.height)
            }) { _, p in update(p) }
        } else {
            // iOS 17 can't report the scroll position, so follow the finger instead.
            content.simultaneousGesture(DragGesture(minimumDistance: 12).onChanged { v in
                if v.translation.height < -24 { set(true) } else if v.translation.height > 24 { set(false) }
            })
        }
    }

    private func update(_ p: Position) {
        // The bounce at the end of the page isn't scrolling up: without this the bar came back over the last button.
        let y = min(p.y, max(0, p.maxY))
        if y < 24 { anchor = y; set(false); return }
        if hidden {
            if y > anchor { anchor = y } else if anchor - y > 24 { anchor = y; set(false) }
        } else {
            if y < anchor { anchor = y } else if y - anchor > 16 { anchor = y; set(true) }
        }
    }

    private func set(_ h: Bool) {
        guard h != hidden else { return }
        setHidden(h)
    }
}

extension View {
    func hidesTabBarOnScroll() -> some View { modifier(HidesTabBarOnScroll()) }
}

// MARK: - Shared navigation destinations

enum AppRoute: Hashable {
    case game(GameMetrics)
    case request(GameVideo)
    case report(GameMetrics)
    case skills
    case patterns
    case periods, situations, rebounds, puck
    case opponents
    case opponent(String)
    case admin
    case personalInfo, athleteInfo, teamLevel, notifications, accountSettings, help
    case inbox
    case scout
}

extension View {
    func withAppDestinations() -> some View {
        navigationDestination(for: AppRoute.self) { route in
            switch route {
            case .game(let m): GameDetailView(metrics: m)
            case .request(let v): AnalysisProgressView(video: v)
            case .report(let m): GameDetailView(metrics: m)
            case .skills: SkillTrendsView()
            case .periods: PeriodBreakdownView()
            case .situations: ShotSituationsView()
            case .rebounds: ReboundControlView()
            case .puck: PuckPlayingView()
            case .opponents: OpponentsView()
            case .opponent(let name): OpponentDetailView(name: name)
            case .admin: AdminRoute()
            case .patterns: PatternsView()
            case .personalInfo: PersonalInfoView()
            case .athleteInfo: AthleteInfoView()
            case .teamLevel: TeamLevelEditView()
            case .notifications: NotificationsView()
            case .accountSettings: AccountSettingsView()
            case .help: HelpView()
            case .inbox: InboxView()
            case .scout: ScoutReportView()
            }
        }
    }
}
