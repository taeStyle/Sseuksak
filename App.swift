// 쓱싹의 화면. 메뉴 막대 항목, 누르면 열리는 창(①), 청소 창(②), 설정 창.
import AppKit
import SwiftUI
import ServiceManagement

// MARK: - 색 (design/mockup.html 과 같은 값)

extension Color {
    init(hex: UInt32) {
        self.init(red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }
}

enum Palette {
    static let bg = Color(hex: 0xF4F7FA), card = Color.white, side = Color(hex: 0xEBF0F5)
    static let text = Color(hex: 0x0F172A), sub = Color(hex: 0x334155), muted = Color(hex: 0x64748B), faint = Color(hex: 0x94A3B8)
    static let line = Color(hex: 0xE2E8F0), teal = Color(hex: 0x14B8A6), sky = Color(hex: 0x0EA5E9), indigo = Color(hex: 0x6366F1)
    static let amber = Color(hex: 0xF59E0B), amberBg = Color(hex: 0xFEF3C7), amberText = Color(hex: 0x92400E)
    static let grad = LinearGradient(colors: [teal, sky], startPoint: .topLeading, endPoint: .bottomTrailing)

    static func color(_ c: Category) -> Color {
        switch c {
        case .system: return teal
        case .dev: return sky
        case .installers: return indigo
        case .iphone: return Color(hex: 0xDB2777)
        case .bigFiles: return Color(hex: 0xD97706)
        case .apps: return Color(hex: 0xE11D48)
        case .duplicates: return Color(hex: 0x7C3AED)
        }
    }
    static func tint(_ c: Category) -> Color {
        switch c {
        case .system: return Color(hex: 0xCCFBF1)
        case .dev: return Color(hex: 0xE0F2FE)
        case .installers: return Color(hex: 0xE0E7FF)
        case .iphone: return Color(hex: 0xFCE7F3)
        case .bigFiles: return Color(hex: 0xFEF3C7)
        case .apps: return Color(hex: 0xFFE4E6)
        case .duplicates: return Color(hex: 0xEDE9FE)
        }
    }
    static func icon(_ c: Category) -> String {
        switch c {
        case .system: return "trash"
        case .dev: return "chevron.left.forwardslash.chevron.right"
        case .installers: return "arrow.down.to.line"
        case .iphone: return "iphone"
        case .bigFiles: return "doc"
        case .apps: return "square.grid.2x2"
        case .duplicates: return "square.on.square"
        }
    }
    static let danger = LinearGradient(colors: [Color(hex: 0xF97316), Color(hex: 0xEF4444)], startPoint: .topLeading, endPoint: .bottomTrailing)
}

// MARK: - 앱 시작

#if !SNAPSHOT
@main enum Main {
    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        withExtendedLifetime(delegate) { app.run() }
    }
}
#endif

final class AppDelegate: NSObject, NSApplicationDelegate {
    let model = Model()
    private var item: NSStatusItem!
    private let popover = NSPopover()
    private var cleanWindow: NSWindow?
    private var settingsWindow: NSWindow?
    private var timer: Timer?
    private let dot = CALayer()

    func applicationDidFinishLaunching(_ n: Notification) {
        Updates.start()
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let b = item.button {
            let img = NSImage(systemSymbolName: "sparkles", accessibilityDescription: T("쓱싹", "Sseuksak"))?
                .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 15, weight: .semibold))
            img?.isTemplate = true
            b.image = img
            b.target = self
            b.action = #selector(toggle)
            b.wantsLayer = true
            dot.backgroundColor = NSColor(Palette.amber).cgColor
            dot.cornerRadius = 3.5
            dot.isHidden = true
            b.layer?.addSublayer(dot)
        }

        let host = NSHostingController(rootView: MenuRoot(model: model, actions: MenuActions(
            clean: { [weak self] in self?.openClean() },
            scan: { [weak self] in self?.model.scan() },
            settings: { [weak self] in self?.openSettings() })))
        host.sizingOptions = [.preferredContentSize]
        popover.contentViewController = host
        popover.behavior = .transient
        popover.appearance = NSAppearance(named: .aqua)

        model.onChange = { [weak self] in self?.refreshBar() }
        if model.lastScan == nil { model.scan() }
        refreshBar()

        let t = Timer(timeInterval: 60, repeats: true) { [weak self] _ in self?.model.tick(); self?.refreshBar() }
        RunLoop.main.add(t, forMode: .common)
        timer = t
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            self?.model.tick()
        }

        // /Applications 에 넣은 앱만 처음 켤 때 로그인 항목에 넣는다. 끄는 것은 설정에서.
        if Bundle.main.bundlePath.hasPrefix("/Applications/"), !UserDefaults.standard.bool(forKey: "loginSet") {
            try? SMAppService.mainApp.register()
            UserDefaults.standard.set(true, forKey: "loginSet")
        }
    }

    /// 메뉴 막대 아이콘이 가려져 있어도 쓸 수 있게, 실행 중에 앱을 다시 열면 청소 창을 띄운다.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        openClean()
        return false
    }

    @objc private func toggle() {
        if popover.isShown { popover.performClose(nil); return }
        guard let b = item.button else { return }
        model.disk = readDisk()
        NSApp.activate(ignoringOtherApps: true)
        popover.show(relativeTo: b.bounds, of: b, preferredEdge: .minY)
        popover.contentViewController?.view.window?.makeKey()
    }

    /// 청소할 때가 되면 반짝이 오른쪽 위에 주황 점.
    private func refreshBar() {
        guard let b = item?.button else { return }
        let due = model.isDue
        CATransaction.begin(); CATransaction.setDisableActions(true)
        dot.frame = CGRect(x: b.bounds.midX + 4, y: b.bounds.midY + 2, width: 7, height: 7)
        dot.isHidden = !due
        CATransaction.commit()
        b.toolTip = due ? T("쓱싹 · 청소할 때예요", "Sseuksak · Time to clean") : T("쓱싹", "Sseuksak")
    }

    private func openClean() {
        popover.performClose(nil)
        if cleanWindow == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1120, height: 760),
                             styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                             backing: .buffered, defer: false)
            w.titlebarAppearsTransparent = true
            w.titleVisibility = .hidden
            w.isMovableByWindowBackground = true
            w.appearance = NSAppearance(named: .aqua)
            w.minSize = NSSize(width: 960, height: 640)
            w.contentViewController = NSHostingController(rootView: CleanRoot(model: model, openSettings: { [weak self] in self?.openSettings() }))
            w.setContentSize(NSSize(width: 1120, height: 760))
            w.isReleasedWhenClosed = false
            w.center()
            cleanWindow = w
        }
        cleanWindow?.title = T("쓱싹", "Sseuksak")
        if model.result == nil { model.scan() }
        NSApp.activate(ignoringOtherApps: true)
        cleanWindow?.makeKeyAndOrderFront(nil)
    }

    private func openSettings() {
        popover.performClose(nil)
        if settingsWindow == nil {
            let w = NSWindow(contentViewController: NSHostingController(rootView: SettingsRoot(model: model)))
            w.styleMask = [.titled, .closable]
            w.isReleasedWhenClosed = false
            w.center()
            settingsWindow = w
        }
        settingsWindow?.title = T("쓱싹 설정", "Sseuksak Settings")
        NSApp.activate(ignoringOtherApps: true)
        settingsWindow?.makeKeyAndOrderFront(nil)
    }
}

// MARK: - 작은 조각

struct AppIconTile: View {
    var size: CGFloat = 40
    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.26, style: .continuous).fill(Palette.grad)
            .frame(width: size, height: size)
            .overlay(Image(systemName: "sparkles").font(.system(size: size * 0.46, weight: .semibold)).foregroundStyle(.white))
            .shadow(color: Palette.teal.opacity(0.3), radius: size * 0.15, y: size * 0.08)
    }
}

struct DueBadge: View {
    var body: some View {
        HStack(spacing: 6) {
            Circle().fill(Palette.amber).frame(width: 7, height: 7)
            Text(T("청소할 때예요", "Time to clean")).font(.system(size: 12, weight: .bold)).foregroundStyle(Palette.amberText)
        }
        .padding(.horizontal, 11).padding(.vertical, 5)
        .background(Capsule().fill(Palette.amberBg))
    }
}

struct CheckBox: View {
    let state: Model.Check
    var disabled = false
    var body: some View {
        ZStack {
            if state == .none {
                RoundedRectangle(cornerRadius: 6).fill(Color.white)
                RoundedRectangle(cornerRadius: 6).strokeBorder(Color(hex: 0xCBD5E1), lineWidth: 1.5)
            } else {
                RoundedRectangle(cornerRadius: 6).fill(Palette.teal)
                Image(systemName: state == .all ? "checkmark" : "minus").font(.system(size: 11, weight: .heavy)).foregroundStyle(.white)
            }
        }
        .frame(width: 20, height: 20)
        .opacity(disabled ? 0.35 : 1)
    }
}

struct GradientButton: View {
    let title: String
    var icon = "sparkles"
    var height: CGFloat = 40
    var danger = false
    var disabled = false
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) { Image(systemName: icon); Text(title) }
                .font(.system(size: 14, weight: .semibold)).foregroundStyle(.white)
                .frame(maxWidth: .infinity).frame(height: height)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(danger ? Palette.danger : Palette.grad))
                .shadow(color: (danger ? Color(hex: 0xEF4444) : Palette.sky).opacity(disabled ? 0 : 0.28), radius: 8, y: 4)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .opacity(disabled ? 0.45 : 1)
        .disabled(disabled)
    }
}

struct OutlineButton: View {
    let title: String
    let icon: String
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: 7) { Image(systemName: icon); Text(title) }
                .font(.system(size: 13, weight: .semibold)).foregroundStyle(Palette.sub)
                .padding(.horizontal, 16).frame(height: 40)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.white))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Palette.line))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// 사용 중 · 정리할 수 있음 · 남은 공간 세 칸 막대.
struct DiskBar: View {
    let disk: Disk
    let reclaimable: Int64
    var body: some View {
        GeometryReader { g in
            let total = Double(max(disk.total, 1))
            let used = Double(max(disk.total - disk.free, 0))
            let rec = min(Double(reclaimable), used)
            HStack(spacing: 0) {
                Rectangle().fill(Palette.sub).frame(width: g.size.width * (used - rec) / total)
                Rectangle().fill(Palette.grad).frame(width: max(g.size.width * rec / total, reclaimable > 0 ? 3 : 0))
                Spacer(minLength: 0)
            }
            .background(Palette.line)
            .clipShape(Capsule())
        }
        .frame(height: 10)
    }
}

func freePercent(_ d: Disk) -> Int { d.total > 0 ? Int((Double(d.free) / Double(d.total) * 100).rounded()) : 0 }

// MARK: - ① 메뉴 막대 창

struct MenuActions { let clean: () -> Void; let scan: () -> Void; let settings: () -> Void }

struct MenuRoot: View {
    @ObservedObject var model: Model
    let actions: MenuActions
    @AppStorage(Lang.key) private var language = Lang.auto.rawValue
    var body: some View { MenuView(model: model, actions: actions).id(language) }
}

struct MenuView: View {
    @ObservedObject var model: Model
    let actions: MenuActions

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                AppIconTile(size: 40)
                VStack(alignment: .leading, spacing: 2) {
                    Text(T("쓱싹", "Sseuksak")).font(.system(size: 16, weight: .bold)).foregroundStyle(Palette.text)
                    Text(T("맥 청소 도우미", "Mac cleaning helper")).font(.system(size: 12)).foregroundStyle(Palette.muted)
                }
                Spacer()
                if model.isDue { DueBadge() }
            }
            card
            GradientButton(title: T("지금 청소하기", "Clean now"), height: 44, action: actions.clean)
            VStack(spacing: 8) {
                timeRow(T("마지막 스캔", "Last scan"), model.scanning ? T("스캔하는 중…", "Scanning…") : model.lastScan.map { whenText($0) } ?? "—")
                timeRow(T("다음 스캔", "Next scan"), whenText(model.nextScan))
            }
            .padding(.horizontal, 4)
            Divider()
            VStack(spacing: 2) {
                MenuRow(icon: "macwindow", title: T("청소 창 열기", "Open Cleaner"), keys: "⌘O", action: actions.clean)
                    .keyboardShortcut("o", modifiers: .command)
                MenuRow(icon: "arrow.triangle.2.circlepath", title: T("지금 스캔하기", "Scan Now"), keys: "⌘R", action: actions.scan)
                    .keyboardShortcut("r", modifiers: .command)
                MenuRow(icon: "gearshape", title: T("설정…", "Settings…"), keys: "⌘,", action: actions.settings)
                    .keyboardShortcut(",", modifiers: .command)
                MenuRow(icon: "arrow.down.circle", title: Updates.title, keys: "") { Updates.check() }
            }
            Divider()
            MenuRow(icon: "power", title: T("쓱싹 종료", "Quit Sseuksak"), keys: "⌘Q") { NSApp.terminate(nil) }
                .keyboardShortcut("q", modifiers: .command)
        }
        .padding(16)
        .frame(width: 330)
        .background(Palette.bg)
    }

    private var card: some View {
        let p = sizeParts(model.reclaimable)
        let low = model.disk.total > 0 && Double(model.disk.free) / Double(model.disk.total) < lowDiskFraction
        return VStack(alignment: .leading, spacing: 10) {
            Text(T("정리할 수 있는 용량", "Space you can free")).font(.system(size: 13)).foregroundStyle(Palette.muted)
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(model.lastScan == nil && model.scanning ? "…" : p.value).font(.system(size: 42, weight: .heavy, design: .rounded)).foregroundStyle(Palette.text)
                Text(p.unit).font(.system(size: 18, weight: .bold, design: .rounded)).foregroundStyle(Palette.muted)
            }
            DiskBar(disk: model.disk, reclaimable: model.reclaimable).padding(.top, 2)
            HStack {
                Text(T("남은 공간 \(sizeText(model.disk.free)) (\(freePercent(model.disk))%)", "\(sizeText(model.disk.free)) free (\(freePercent(model.disk))%)"))
                    .font(.system(size: 12, weight: .semibold)).foregroundStyle(low ? Palette.amberText : Palette.sub)
                Spacer()
                Text(T("전체 \(sizeText(model.disk.total))", "\(sizeText(model.disk.total)) total")).font(.system(size: 12)).foregroundStyle(Palette.muted)
            }
            HStack(spacing: 14) {
                legend(AnyShapeStyle(Palette.sub), T("사용 중", "Used"))
                legend(AnyShapeStyle(Palette.grad), T("정리할 수 있음", "Can free"))
            }
        }
        .padding(16)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Palette.card))
        .shadow(color: .black.opacity(0.04), radius: 6, y: 2)
    }

    private func legend(_ fill: AnyShapeStyle, _ text: String) -> some View {
        HStack(spacing: 5) {
            RoundedRectangle(cornerRadius: 2).fill(fill).frame(width: 9, height: 9)
            Text(text).font(.system(size: 11)).foregroundStyle(Palette.muted)
        }
    }

    private func timeRow(_ a: String, _ b: String) -> some View {
        HStack {
            Text(a).foregroundStyle(Palette.muted)
            Spacer()
            Text(b).fontWeight(.medium).foregroundStyle(Palette.text)
        }
        .font(.system(size: 12))
    }
}

struct MenuRow: View {
    let icon: String
    let title: String
    let keys: String
    let action: () -> Void
    @State private var hover = false
    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: icon).font(.system(size: 14)).foregroundStyle(Palette.muted).frame(width: 20)
                Text(title).font(.system(size: 14)).foregroundStyle(Palette.text)
                Spacer()
                Text(keys).font(.system(size: 11)).foregroundStyle(Palette.faint)
            }
            .padding(.horizontal, 10).padding(.vertical, 7)
            .background(RoundedRectangle(cornerRadius: 8).fill(hover ? Palette.line.opacity(0.7) : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
    }
}

// MARK: - ② 청소 창

enum Page: Hashable { case summary, category(Category), map }

struct CleanRoot: View {
    @ObservedObject var model: Model
    let openSettings: () -> Void
    @AppStorage(Lang.key) private var language = Lang.auto.rawValue
    var body: some View { CleanView(model: model, openSettings: openSettings).id(language) }
}

struct CleanView: View {
    @ObservedObject var model: Model
    let openSettings: () -> Void
    @State var page: Page = .summary
    @State private var confirm = false
    @State private var scope: Set<Category>? = nil

    var body: some View {
        HStack(spacing: 0) {
            Sidebar(model: model, page: $page)
            VStack(spacing: 0) {
                Group {
                    switch page {
                    case .summary: SummaryPage(model: model, page: $page)
                    case .category(.apps): AppsPage(model: model)
                    case .category(.duplicates): DuplicatesPage(model: model, page: $page)
                    case .category(let c): CategoryPage(model: model, category: c, page: $page)
                    case .map: MapPage(model: model)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                if page != .map { bottomBar }
            }
            .background(Palette.bg)
        }
        .frame(minWidth: 960, minHeight: 640)
        .ignoresSafeArea()
        .alert(T("\(sizeText(pending.reduce(0) { $0 + $1.size }))를 휴지통으로 옮길까요?", "Move \(sizeText(pending.reduce(0) { $0 + $1.size })) to the Trash?"),
               isPresented: $confirm) {
            Button(T("휴지통으로 옮기기", "Move to Trash")) { model.cleanSelected(scope) }
            Button(T("취소", "Cancel"), role: .cancel) {}
        } message: { Text(confirmMessage) }
    }

    private var appsScope: Bool { page == .category(.apps) }
    /// 요약에서는 고른 것 모두, 분류 화면에서는 그 분류에서 고른 것만 옮긴다.
    private var pageScope: Set<Category>? {
        if case .category(let c) = page { return [c] }
        return nil
    }
    private var pending: [Item] { model.selectedItems(scope) }

    private var confirmMessage: String {
        let items = pending
        var s = T("고른 항목 \(items.count)개를 옮겨요. 휴지통에서 언제든 되돌릴 수 있어요.",
                  "\(items.count) items will be moved. You can put them back from the Trash.")
        if items.contains(where: { $0.kind.category.userPicks }) {
            s += T("\n직접 고른 파일·앱이 들어 있어요. 한 번 더 확인해 주세요.", "\nThis includes files or apps you picked yourself. Please double-check.")
        }
        let running = model.runningApps(items).map(\.name)
        if !running.isEmpty {
            s += T("\n켜져 있는 \(running.joined(separator: ", "))은(는) 건너뛰어요. 끄고 다시 해 주세요.",
                   "\n\(running.joined(separator: ", ")) is running and will be skipped. Quit it and try again.")
        }
        return s
    }

    private var bottomBar: some View {
        let sc = pageScope
        let items = model.selectedItems(sc)
        let bytes = items.reduce(0) { $0 + $1.size }
        return HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(appsScope ? T("선택한 앱 \(items.filter { $0.kind == .app }.count)개 ·", "\(items.filter { $0.kind == .app }.count) apps ·")
                         : sc == nil ? T("선택한 항목", "Selected") : T("이 화면에서 선택", "Selected here"))
                        .font(.system(size: 14)).foregroundStyle(Palette.muted)
                    Text(sizeText(bytes)).font(.system(size: 19, weight: .bold, design: .rounded)).foregroundStyle(Palette.text)
                }
                HStack(spacing: 5) {
                    Image(systemName: "checkmark.shield")
                    Text(appsScope ? T("앱이 켜져 있으면 건너뛰어요. 휴지통에서 되돌릴 수 있어요", "Running apps are skipped. You can undo from the Trash")
                                   : T("모두 휴지통으로 옮겨서, 언제든 되돌릴 수 있어요", "Everything goes to the Trash, so you can always undo"))
                }
                .font(.system(size: 12)).foregroundStyle(Palette.faint)
            }
            Spacer()
            OutlineButton(title: model.scanning ? T("스캔하는 중…", "Scanning…") : T("다시 스캔", "Rescan"), icon: "arrow.clockwise") { model.scan() }
                .disabled(model.scanning || model.cleaning)
            GradientButton(title: model.cleaning ? T("옮기는 중…", "Moving…") : appsScope ? T("앱과 남은 파일 지우기", "Remove apps & leftovers") : T("휴지통으로 옮기기", "Move to Trash"),
                           icon: appsScope ? "trash.fill" : "sparkles", danger: appsScope,
                           disabled: bytes == 0 || model.cleaning || model.scanning) { scope = sc; confirm = true }
                .frame(width: appsScope ? 230 : 200)
        }
        .padding(.horizontal, 28).padding(.vertical, 16)
        .background(Color.white.opacity(0.7))
        .overlay(Rectangle().fill(Palette.line).frame(height: 1), alignment: .top)
    }
}

struct Sidebar: View {
    @ObservedObject var model: Model
    @Binding var page: Page

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 10) {
                AppIconTile(size: 30)
                Text(T("쓱싹", "Sseuksak")).font(.system(size: 17, weight: .bold)).foregroundStyle(Palette.text)
            }
            .padding(.leading, 8).padding(.top, 44).padding(.bottom, 16)

            SideRow(icon: "house", title: T("요약", "Summary"), value: model.result.map { sizeText($0.total) } ?? (model.scanning ? "…" : ""),
                    selected: page == .summary) { page = .summary }
            label(T("정리", "Clean up"))
            ForEach(Category.cleanup) { row($0) }
            label(T("직접 골라요", "You choose"))
            ForEach(Category.picks) { row($0) }
            label(T("살펴보기", "Look around"))
            SideRow(icon: "chart.pie", title: T("용량 지도", "Disk map"), selected: page == .map) { page = .map }
            Spacer(minLength: 12)
            VStack(alignment: .leading, spacing: 8) {
                Text(T("지금까지 쓱싹으로 확보한 공간", "Freed with Sseuksak so far")).font(.system(size: 11)).foregroundStyle(Palette.muted)
                Text(sizeText(model.reclaimedTotal)).font(.system(size: 22, weight: .bold, design: .rounded)).foregroundStyle(Palette.text)
                Capsule().fill(Palette.grad).frame(height: 4)
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.white))
        }
        .padding(.horizontal, 12).padding(.bottom, 14)
        .frame(width: 236)
        .frame(maxHeight: .infinity)
        .background(Palette.side)
        .overlay(Rectangle().fill(Palette.line).frame(width: 1), alignment: .trailing)
    }

    private func row(_ c: Category) -> some View {
        let value: String
        if let r = model.result { value = c == .apps ? T("\(r.unusedApps.count)개", "\(r.unusedApps.count)") : sizeText(r.total(c)) }
        else { value = model.scanning ? "…" : "" }
        return SideRow(icon: Palette.icon(c), title: c == .apps ? T("앱 지우기", "Uninstall apps") : c.name, value: value,
                       selected: page == .category(c)) { page = .category(c) }
    }

    private func label(_ s: String) -> some View {
        Text(s).font(.system(size: 11, weight: .medium)).foregroundStyle(Palette.faint)
            .padding(.leading, 10).padding(.top, 12).padding(.bottom, 2)
    }
}

struct SideRow: View {
    let icon: String
    let title: String
    var value = ""
    var selected = false
    var action: () -> Void = {}
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: icon).font(.system(size: 13)).frame(width: 18)
                    .foregroundStyle(selected ? Palette.teal : Palette.muted)
                Text(title).font(.system(size: 13, weight: selected ? .semibold : .regular)).foregroundStyle(Palette.text).lineLimit(1).layoutPriority(1)
                Spacer()
                Text(value).lineLimit(1).fixedSize().font(.system(size: 12, weight: selected ? .semibold : .regular))
                    .foregroundStyle(selected ? Palette.teal : Palette.faint).monospacedDigit()
            }
            .padding(.horizontal, 10).frame(height: 34)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(selected ? Color.white : hover ? Color.white.opacity(0.5) : .clear)
                .shadow(color: .black.opacity(selected ? 0.05 : 0), radius: 3, y: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
    }
}

struct SummaryPage: View {
    @ObservedObject var model: Model
    @Binding var page: Page

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                HStack(alignment: .top, spacing: 24) {
                    VStack(alignment: .leading, spacing: 12) {
                        if model.isDue { DueBadge() }
                        Text(headline).font(.system(size: 28, weight: .heavy)).foregroundStyle(Palette.text)
                        Text(subline).font(.system(size: 14)).foregroundStyle(Palette.muted).lineSpacing(5)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                    Ring(model: model).frame(width: 150, height: 150)
                }
                if let rep = model.lastReport { ReportBanner(report: rep) { model.lastReport = nil } }
                if model.result?.trashReadable == false { AccessBanner() }
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 14), GridItem(.flexible())], spacing: 14) {
                    ForEach(Category.allCases) { c in CategoryCard(model: model, category: c) { page = .category(c) } }
                    MapCard { page = .map }
                }
            }
            .padding(.horizontal, 40).padding(.top, 44).padding(.bottom, 24)
        }
    }

    private var headline: String {
        guard let r = model.result else { return model.scanning ? T("맥을 살펴보는 중이에요…", "Looking through your Mac…") : T("스캔해 볼까요?", "Ready to scan") }
        if r.total == 0 { return T("깨끗해요!", "All clean!") }
        return model.lastClean != nil
            ? T("지난 청소 후 \(sizeText(r.total))가 쌓였어요", "\(sizeText(r.total)) has piled up since your last clean")
            : T("정리할 수 있는 공간이 \(sizeText(r.total)) 있어요", "You can free up \(sizeText(r.total))")
    }

    private var subline: String {
        let pct = freePercent(model.disk)
        let first = model.reasons.contains(.lowDisk)
            ? T("남은 공간이 \(pct)%까지 줄었어요.", "Free space is down to \(pct)%.")
            : T("남은 공간은 \(pct)%예요.", "\(pct)% of your disk is free.")
        return first + " " + T("안전한 항목은 미리 골라 두었고,\n파일과 앱은 직접 확인한 뒤에만 정리해요.",
                               "Safe items are already selected;\nfiles and apps are only cleaned after you check them.")
    }
}

struct Ring: View {
    @ObservedObject var model: Model
    var body: some View {
        let total = Double(max(model.result?.total ?? 0, 1))
        var start = 0.0
        let segs: [(Category, Double, Double)] = Category.allCases.map { c in
            let f = min(Double(model.selectedBytes(c)) / total, 1 - start)
            defer { start += f }
            return (c, start, start + f)
        }
        return ZStack {
            Circle().stroke(Palette.line, lineWidth: 14)
            ForEach(segs, id: \.0) { s in
                Circle().trim(from: s.1, to: max(s.1, s.2 - 0.004))
                    .stroke(Palette.color(s.0), style: StrokeStyle(lineWidth: 14, lineCap: .butt))
                    .rotationEffect(.degrees(-90))
            }
            VStack(spacing: 2) {
                Text(T("선택한 항목", "Selected")).font(.system(size: 11)).foregroundStyle(Palette.muted)
                Text(sizeText(model.selectedBytes)).font(.system(size: 24, weight: .heavy, design: .rounded)).foregroundStyle(Palette.text)
                Text("/ " + sizeText(model.result?.total ?? 0)).font(.system(size: 11)).foregroundStyle(Palette.muted)
            }
        }
        .padding(7)
    }
}

struct ReportBanner: View {
    let report: CleanReport
    let close: () -> Void
    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "checkmark.circle.fill").foregroundStyle(Palette.teal).font(.system(size: 18))
            VStack(alignment: .leading, spacing: 2) {
                Text(T("\(sizeText(report.moved))를 휴지통으로 옮겼어요", "Moved \(sizeText(report.moved)) to the Trash"))
                    .font(.system(size: 13, weight: .semibold)).foregroundStyle(Palette.text)
                Text(T("휴지통을 비우면 그만큼 공간이 생겨요.", "Empty the Trash to get the space back.")
                     + (report.running.isEmpty ? "" : T(" 켜져 있던 \(report.running.joined(separator: ", "))은(는) 건너뛰었어요.", " Skipped running \(report.running.joined(separator: ", ")).") )
                     + (report.failed.isEmpty ? "" : T(" \(report.failed.count)개는 쓰는 중이거나 권한이 없어 옮기지 못했어요.", " \(report.failed.count) items were in use or protected and stayed put.")))
                    .font(.system(size: 12)).foregroundStyle(Palette.muted)
            }
            Spacer()
            Button(action: close) { Image(systemName: "xmark").foregroundStyle(Palette.faint) }.buttonStyle(.plain)
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color(hex: 0xF0FDFA)))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Palette.teal.opacity(0.3)))
    }
}

/// 휴지통을 읽지 못할 때. 권한은 사용자가 시스템 설정에서 직접 준다.
struct AccessBanner: View {
    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "lock.shield").font(.system(size: 18)).foregroundStyle(Palette.amberText)
            VStack(alignment: .leading, spacing: 2) {
                Text(T("휴지통을 보려면 전체 디스크 접근 권한이 필요해요", "Full Disk Access is needed to see the Trash"))
                    .font(.system(size: 13, weight: .semibold)).foregroundStyle(Palette.amberText)
                Text(T("지금은 휴지통에 쌓인 크기가 0으로 보이고, 아이폰 백업과 앱 보관함도 다 못 찾아요. 설정에서 쓱싹을 켠 뒤 다시 열고 스캔해 주세요.",
                       "Until then the Trash shows as empty and backups or app containers may be missed. Turn on Sseuksak in Settings, then reopen it and scan again."))
                    .font(.system(size: 12)).foregroundStyle(Palette.amberText.opacity(0.85))
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            Button(T("설정 열기", "Open Settings")) {
                NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")!)
            }
            .buttonStyle(.plain).font(.system(size: 12, weight: .semibold)).foregroundStyle(.white)
            .padding(.horizontal, 12).padding(.vertical, 7)
            .background(Capsule().fill(Palette.amber))
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Palette.amberBg))
    }
}

struct PickChip: View {
    var body: some View {
        Text(T("직접 골라요", "You pick")).font(.system(size: 10, weight: .bold)).foregroundStyle(Palette.amberText)
            .padding(.horizontal, 7).padding(.vertical, 2).background(Capsule().fill(Palette.amberBg))
    }
}

struct CategoryCard: View {
    @ObservedObject var model: Model
    let category: Category
    let open: () -> Void
    @State private var hover = false

    var body: some View {
        let state = model.check(category)
        let total = model.result?.total(category) ?? 0
        let sel = model.selectedBytes(category)
        return HStack(spacing: 12) {
            Button { model.toggle(category) } label: { CheckBox(state: state).padding(4).contentShape(Rectangle()) }
                .buttonStyle(.plain)
            Button(action: open) {
                HStack(spacing: 12) {
                    RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Palette.tint(category)).frame(width: 44, height: 44)
                        .overlay(Image(systemName: Palette.icon(category)).font(.system(size: 17, weight: .medium)).foregroundStyle(Palette.color(category)))
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text(category.name).font(.system(size: 15, weight: .bold)).foregroundStyle(Palette.text).lineLimit(1)
                        }
                        Text(detail).font(.system(size: 12)).foregroundStyle(Palette.muted).lineLimit(1)
                    }
                    Spacer(minLength: 4)
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(sizeText(state == .some ? sel : total)).font(.system(size: 17, weight: .bold, design: .rounded)).foregroundStyle(Palette.text)
                        if Category.picks.contains(category) && total > 0 && state == .none { PickChip() }
                        else { Text(caption(state: state, total: total)).font(.system(size: 11)).foregroundStyle(Palette.faint) }
                    }
                    .fixedSize()
                    Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold)).foregroundStyle(Palette.faint)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 16).frame(height: 76)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.white))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
            .strokeBorder(state == .none ? Palette.line.opacity(hover ? 1 : 0) : Palette.teal.opacity(0.45), lineWidth: 1.5))
        .shadow(color: .black.opacity(0.03), radius: 4, y: 1)
        .onHover { hover = $0 }
    }

    private func caption(state: Model.Check, total: Int64) -> String {
        if total == 0 { return T("없어요", "None") }
        if state == .some { return T("\(sizeText(total)) 중", "of \(sizeText(total))") }
        if category == .installers || category == .iphone { return T("확인 필요", "Check first") }
        return category.userPicks ? "" : T("안전", "Safe")
    }

    private var detail: String {
        guard let r = model.result else { return category.detail }
        let items = r.items(category)
        switch category {
        case .iphone:
            let b = items.filter { $0.kind == .iosBackup }.count, a = items.filter { $0.kind == .attachment }.count
            return T("백업 \(b)개 · 첨부 \(a)개", "\(b) backup\(b == 1 ? "" : "s") · \(a) attachment\(a == 1 ? "" : "s")")
        case .bigFiles: return T("1년 넘게 안 연 파일 \(items.count)개", "\(items.count) files unopened 1y+")
        case .apps: return T("180일 넘게 안 연 앱 \(r.unusedApps.count)개", "\(r.unusedApps.count) apps unused 180d+")
        case .duplicates:
            let g = r.duplicateGroups
            return T("사본 \(g.reduce(0) { $0 + $1.count - 1 })개 · \(g.count)묶음", "\(g.reduce(0) { $0 + $1.count - 1 }) copies in \(g.count) groups")
        default: return category.detail
        }
    }
}

struct MapCard: View {
    let open: () -> Void
    var body: some View {
        Button(action: open) {
            HStack(spacing: 12) {
                Color.clear.frame(width: 28, height: 28)
                RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color(hex: 0xF1F5F9)).frame(width: 44, height: 44)
                    .overlay(Image(systemName: "chart.pie").font(.system(size: 17, weight: .medium)).foregroundStyle(Palette.sub))
                VStack(alignment: .leading, spacing: 3) {
                    Text(T("용량 지도", "Disk map")).font(.system(size: 15, weight: .bold)).foregroundStyle(Palette.text)
                    Text(T("무엇이 공간을 차지하는지 한눈에 보기", "See what takes up space")).font(.system(size: 12)).foregroundStyle(Palette.muted).lineLimit(1)
                }
                Spacer()
                Text(T("살펴보기", "Explore")).font(.system(size: 13, weight: .semibold)).foregroundStyle(Palette.teal)
                Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold)).foregroundStyle(Palette.teal)
            }
            .padding(.horizontal, 16).frame(height: 76)
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.white))
            .shadow(color: .black.opacity(0.03), radius: 4, y: 1)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

struct BackLink: View {
    @Binding var page: Page
    var body: some View {
        Button { page = .summary } label: {
            HStack(spacing: 4) { Image(systemName: "chevron.left"); Text(T("요약", "Summary")) }
                .font(.system(size: 12, weight: .semibold)).foregroundStyle(Palette.teal)
        }
        .buttonStyle(.plain)
    }
}

struct PageTitle: View {
    let title: String
    let sub: String
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.system(size: 28, weight: .heavy)).foregroundStyle(Palette.text)
            Text(sub).font(.system(size: 14)).foregroundStyle(Palette.muted)
        }
    }
}

struct EmptyBox: View {
    @ObservedObject var model: Model
    var body: some View {
        Text(model.scanning ? T("스캔하는 중…", "Scanning…") : T("정리할 것이 없어요.", "Nothing to clean here."))
            .font(.system(size: 13)).foregroundStyle(Palette.muted)
            .frame(maxWidth: .infinity, minHeight: 120)
            .background(RoundedRectangle(cornerRadius: 16).fill(Color.white))
    }
}

struct CategoryPage: View {
    @ObservedObject var model: Model
    let category: Category
    @Binding var page: Page

    var body: some View {
        let items = model.result?.items(category) ?? []
        let trash = items.filter { !$0.movable }.reduce(Int64(0)) { $0 + $1.size }
        return VStack(alignment: .leading, spacing: 16) {
            BackLink(page: $page)
            PageTitle(title: category.name, sub: category.detail)
            if category == .system, model.result?.trashReadable == false { AccessBanner() }
            if category.userPicks {
                HStack(spacing: 8) {
                    Image(systemName: "hand.raised").foregroundStyle(Palette.amberText)
                    Text(T("미리 고르지 않았어요. 필요 없는 것만 골라 주세요.", "Nothing is selected for you. Pick only what you don't need."))
                        .font(.system(size: 12)).foregroundStyle(Palette.amberText)
                }
            }
            if trash > 0 {
                HStack(spacing: 10) {
                    Image(systemName: "info.circle").foregroundStyle(Palette.amberText)
                    Text(T("휴지통에 \(sizeText(trash))가 있어요. 쓱싹은 아무것도 바로 지우지 않으니, Finder에서 휴지통을 비워 주세요.",
                           "\(sizeText(trash)) is sitting in the Trash. Sseuksak never deletes anything, so empty it in Finder."))
                        .font(.system(size: 12)).foregroundStyle(Palette.amberText)
                    Spacer()
                    Button(T("휴지통 열기", "Open Trash")) {
                        NSWorkspace.shared.open(URL(fileURLWithPath: NSHomeDirectory() + "/.Trash"))
                    }
                    .buttonStyle(.plain).font(.system(size: 12, weight: .semibold)).foregroundStyle(Palette.amberText)
                }
                .padding(12)
                .background(RoundedRectangle(cornerRadius: 12).fill(Palette.amberBg))
            }
            HStack(spacing: 10) {
                Button { model.toggle(category) } label: {
                    HStack(spacing: 8) {
                        CheckBox(state: model.check(category))
                        Text(T("모두 고르기", "Select all")).font(.system(size: 13, weight: .medium)).foregroundStyle(Palette.sub)
                    }
                }
                .buttonStyle(.plain)
                Spacer()
                Text(T("\(items.count)개 · \(sizeText(model.result?.total(category) ?? 0))", "\(items.count) items · \(sizeText(model.result?.total(category) ?? 0))"))
                    .font(.system(size: 12)).foregroundStyle(Palette.muted)
            }
            if items.isEmpty {
                EmptyBox(model: model)
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(items) { item in
                            ItemRow(model: model, item: item)
                            if item.id != items.last?.id { Divider().padding(.leading, 52) }
                        }
                    }
                }
                .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.white))
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
            Text(T("오른쪽 클릭으로 Finder에서 보거나, 다음부터 빼 둘 수 있어요.", "Right-click to show in Finder or to always skip it."))
                .font(.system(size: 11)).foregroundStyle(Palette.faint)
        }
        .padding(.horizontal, 40).padding(.top, 40).padding(.bottom, 16)
    }
}

struct ItemRow: View {
    @ObservedObject var model: Model
    let item: Item

    var body: some View {
        HStack(spacing: 12) {
            Button { model.toggle(item) } label: {
                CheckBox(state: model.selected.contains(item.path) ? .all : .none, disabled: !model.canToggle(item)).padding(2)
            }
            .buttonStyle(.plain).disabled(!model.canToggle(item))
            VStack(alignment: .leading, spacing: 2) {
                Text(item.name).font(.system(size: 13, weight: .semibold)).foregroundStyle(Palette.text).lineLimit(1)
                Text([item.info ?? item.kind.name, tilde(item.path)].joined(separator: " · ")).font(.system(size: 11)).foregroundStyle(Palette.muted)
                    .lineLimit(1).truncationMode(.middle)
            }
            Spacer(minLength: 12)
            Text(sizeText(item.size)).font(.system(size: 13, weight: .semibold, design: .rounded)).foregroundStyle(Palette.sub).monospacedDigit()
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
        .contentShape(Rectangle())
        .contextMenu { ItemMenu(model: model, item: item) }
    }
}

struct ItemMenu: View {
    let model: Model
    let item: Item
    var body: some View {
        Button(T("Finder에서 보기", "Show in Finder")) { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: item.path)]) }
        if item.movable { Button(T("항상 제외하기", "Always skip this")) { model.exclude(item.path) } }
    }
}

func tilde(_ path: String) -> String {
    let home = canonical(NSHomeDirectory())
    return path.hasPrefix(home) ? "~" + path.dropFirst(home.count) : path
}

// MARK: - 앱 지우기 (③)

struct Chip: View {
    let title: String
    let on: Bool
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Text(title).font(.system(size: 13, weight: .semibold)).foregroundStyle(on ? Color.white : Palette.text)
                .padding(.horizontal, 16).frame(height: 34)
                .background(Capsule().fill(on ? Palette.text : Color.white))
                .overlay(Capsule().strokeBorder(on ? Color.clear : Palette.line))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}

struct SearchField: View {
    @Binding var text: String
    let prompt: String
    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(Palette.faint)
            TextField(prompt, text: $text).textFieldStyle(.plain).font(.system(size: 13))
            if !text.isEmpty {
                Button { text = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(Palette.faint) }.buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 12).frame(height: 34)
        .background(Capsule().fill(Color.white))
        .overlay(Capsule().strokeBorder(Palette.line))
    }
}

struct AppsPage: View {
    @ObservedObject var model: Model
    @State private var onlyUnused = true
    @State private var bySize = false
    @State private var query = ""
    @State private var expanded: Set<String> = []

    var body: some View {
        let r = model.result
        let all = r?.apps ?? []
        let apps = shown(all, r)
        return VStack(alignment: .leading, spacing: 18) {
            PageTitle(title: T("앱 지우기", "Uninstall apps"),
                      sub: T("앱과 함께 설정, 캐시, 지원 파일까지 찾아서 남김없이 지워요.", "Removes apps along with their settings, caches and support files."))
            HStack(spacing: 10) {
                Chip(title: T("180일 넘게 안 씀 · \(r?.unusedApps.count ?? 0)", "Unused 180+ days · \(r?.unusedApps.count ?? 0)"), on: onlyUnused) { onlyUnused = true }
                Chip(title: T("모든 앱 · \(all.count)", "All apps · \(all.count)"), on: !onlyUnused) { onlyUnused = false }
                Chip(title: T("큰 앱 순", "Largest first"), on: bySize) { bySize.toggle() }
                Spacer()
                SearchField(text: $query, prompt: T("앱 이름으로 찾기", "Search apps")).frame(width: 240)
            }
            VStack(spacing: 0) {
                HStack(spacing: 12) {
                    Text(T("앱", "App")).padding(.leading, 84)
                    Spacer()
                    Text(T("마지막 사용", "Last used")).frame(width: 100, alignment: .trailing)
                    Text(T("앱 크기", "App size")).frame(width: 86, alignment: .trailing)
                    Text(T("남은 파일", "Leftovers")).frame(width: 86, alignment: .trailing)
                    Color.clear.frame(width: 24, height: 1)
                }
                .font(.system(size: 11, weight: .medium)).foregroundStyle(Palette.faint)
                .padding(.horizontal, 16).padding(.vertical, 10)
                Divider()
                if apps.isEmpty {
                    Text(model.scanning ? T("스캔하는 중…", "Scanning…") : T("해당하는 앱이 없어요.", "No apps here."))
                        .font(.system(size: 13)).foregroundStyle(Palette.muted).frame(maxWidth: .infinity, minHeight: 120)
                } else {
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            ForEach(apps) { app in
                                AppRow(model: model, app: app, expanded: Binding(
                                    get: { expanded.contains(app.path) },
                                    set: { if $0 { expanded.insert(app.path) } else { expanded.remove(app.path) } }))
                                Divider()
                            }
                        }
                    }
                }
            }
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.white))
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .padding(.horizontal, 40).padding(.top, 44).padding(.bottom, 16)
    }

    private func shown(_ all: [Item], _ r: ScanResult?) -> [Item] {
        var apps = onlyUnused ? all.filter(\.counted) : all
        if !query.isEmpty { apps = apps.filter { $0.name.localizedCaseInsensitiveContains(query) || ($0.info ?? "").localizedCaseInsensitiveContains(query) } }
        func whole(_ a: Item) -> Int64 { a.size + (r?.leftovers(of: a).reduce(0) { $0 + $1.size } ?? 0) }
        return bySize ? apps.sorted { whole($0) > whole($1) }
                      : apps.sorted { ($0.lastUsed ?? .distantPast) < ($1.lastUsed ?? .distantPast) }
    }
}

struct AppRow: View {
    @ObservedObject var model: Model
    let app: Item
    @Binding var expanded: Bool

    var body: some View {
        let left = model.result?.leftovers(of: app) ?? []
        let leftSize = left.reduce(0) { $0 + $1.size }
        let on = model.selected.contains(app.path)
        let some = left.contains { model.selected.contains($0.path) }
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                Button { model.toggleApp(app) } label: { CheckBox(state: on ? .all : some ? .some : .none).padding(2) }
                    .buttonStyle(.plain)
                Image(nsImage: NSWorkspace.shared.icon(forFile: app.path)).resizable().frame(width: 36, height: 36)
                VStack(alignment: .leading, spacing: 2) {
                    Text(app.name).font(.system(size: 14, weight: .semibold)).foregroundStyle(Palette.text).lineLimit(1)
                    Text(app.info ?? "").font(.system(size: 11)).foregroundStyle(Palette.muted).lineLimit(1)
                }
                Spacer(minLength: 8)
                Text(agoText(app.lastUsed)).font(.system(size: 13, weight: app.counted ? .semibold : .regular))
                    .foregroundStyle(app.counted ? Palette.amberText : Palette.sub).frame(width: 100, alignment: .trailing)
                Text(sizeText(app.size)).font(.system(size: 13, design: .rounded)).foregroundStyle(Palette.sub).frame(width: 86, alignment: .trailing)
                Text(left.isEmpty ? "—" : sizeText(leftSize)).font(.system(size: 13, weight: .semibold, design: .rounded)).foregroundStyle(Palette.text)
                    .frame(width: 86, alignment: .trailing)
                Button { expanded.toggle() } label: {
                    Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold)).foregroundStyle(Palette.faint)
                        .rotationEffect(.degrees(expanded ? 90 : 0)).frame(width: 24, height: 24).contentShape(Rectangle())
                }
                .buttonStyle(.plain).opacity(left.isEmpty ? 0 : 1).disabled(left.isEmpty)
            }
            .padding(.horizontal, 16).padding(.vertical, 10)
            .contentShape(Rectangle())
            .contextMenu { ItemMenu(model: model, item: app) }
            if expanded && !left.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text(T("함께 지울 남은 파일 \(left.count)개 · \(sizeText(leftSize))", "\(left.count) leftovers · \(sizeText(leftSize))"))
                        .font(.system(size: 12)).foregroundStyle(Palette.muted)
                    ForEach(left) { l in
                        HStack(spacing: 10) {
                            Button { model.toggle(l) } label: { CheckBox(state: model.selected.contains(l.path) ? .all : .none) }.buttonStyle(.plain)
                            Text(tilde(l.path)).font(.system(size: 12, design: .monospaced)).foregroundStyle(Palette.sub)
                                .lineLimit(1).truncationMode(.middle)
                            Spacer()
                            Text(sizeText(l.size)).font(.system(size: 12, weight: .semibold, design: .rounded)).foregroundStyle(Palette.sub)
                        }
                        .padding(.horizontal, 12).padding(.vertical, 7)
                        .background(RoundedRectangle(cornerRadius: 8).fill(Color.white))
                        .contextMenu { ItemMenu(model: model, item: l) }
                    }
                }
                .padding(.leading, 76).padding(.trailing, 16).padding(.bottom, 12)
            }
        }
        .background(on ? Color(hex: 0xF0FDFA) : Color.clear)
    }
}

// MARK: - 중복 파일

struct DuplicatesPage: View {
    @ObservedObject var model: Model
    @Binding var page: Page

    var body: some View {
        let groups = model.result?.duplicateGroups ?? []
        let copies = groups.reduce(0) { $0 + $1.count - 1 }
        return VStack(alignment: .leading, spacing: 16) {
            BackLink(page: $page)
            PageTitle(title: T("중복 파일", "Duplicates"),
                      sub: T("내용이 똑같은 파일이에요. 먼저 만든 것을 원본으로 보고, 묶음마다 하나는 꼭 남겨요.",
                             "Files with identical contents. The oldest is treated as the original, and one always stays."))
            HStack(spacing: 10) {
                Button { model.toggle(.duplicates) } label: {
                    HStack(spacing: 8) {
                        CheckBox(state: model.check(.duplicates))
                        Text(T("원본만 남기고 모두 고르기", "Select all but the originals")).font(.system(size: 13, weight: .medium)).foregroundStyle(Palette.sub)
                    }
                }
                .buttonStyle(.plain)
                Spacer()
                Text(T("\(groups.count)묶음 · 사본 \(copies)개 · \(sizeText(model.result?.total(.duplicates) ?? 0))",
                       "\(groups.count) groups · \(copies) copies · \(sizeText(model.result?.total(.duplicates) ?? 0))"))
                    .font(.system(size: 12)).foregroundStyle(Palette.muted)
            }
            if groups.isEmpty {
                EmptyBox(model: model)
            } else {
                ScrollView {
                    LazyVStack(spacing: 12) {
                        ForEach(groups, id: \.first!.path) { DupGroup(model: model, items: $0) }
                    }
                }
            }
        }
        .padding(.horizontal, 40).padding(.top, 40).padding(.bottom, 16)
    }
}

struct DupGroup: View {
    @ObservedObject var model: Model
    let items: [Item]
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "doc.on.doc").foregroundStyle(Palette.color(.duplicates))
                Text(items[0].name).font(.system(size: 14, weight: .semibold)).foregroundStyle(Palette.text).lineLimit(1)
                Text(T("\(items.count)개 · 하나에 \(sizeText(items[0].size))", "\(items.count) copies · \(sizeText(items[0].size)) each"))
                    .font(.system(size: 12)).foregroundStyle(Palette.muted)
                Spacer()
            }
            ForEach(items) { i in
                HStack(spacing: 10) {
                    Button { model.toggle(i) } label: {
                        CheckBox(state: model.selected.contains(i.path) ? .all : .none, disabled: !model.canToggle(i))
                    }
                    .buttonStyle(.plain).disabled(!model.canToggle(i))
                    .help(model.canToggle(i) ? "" : T("사본이 하나는 남아야 해요", "At least one copy has to stay"))
                    VStack(alignment: .leading, spacing: 1) {
                        HStack(spacing: 6) {
                            Text(i.name).font(.system(size: 12, weight: .medium)).foregroundStyle(Palette.text).lineLimit(1)
                            if !i.counted {
                                Text(T("원본", "Original")).font(.system(size: 10, weight: .bold)).foregroundStyle(Palette.teal)
                                    .padding(.horizontal, 6).padding(.vertical, 1).background(Capsule().fill(Color(hex: 0xCCFBF1)))
                            }
                        }
                        Text(tilde((i.path as NSString).deletingLastPathComponent)).font(.system(size: 11)).foregroundStyle(Palette.muted)
                            .lineLimit(1).truncationMode(.middle)
                    }
                    Spacer()
                    Text(i.modified.map { agoText($0) } ?? "").font(.system(size: 11)).foregroundStyle(Palette.faint)
                }
                .padding(.horizontal, 10).padding(.vertical, 6)
                .background(RoundedRectangle(cornerRadius: 8).fill(model.selected.contains(i.path) ? Color(hex: 0xF0FDFA) : Palette.bg))
                .contextMenu { ItemMenu(model: model, item: i) }
            }
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.white))
    }
}

// MARK: - 용량 지도

let mapColors: [Color] = [Palette.teal, Palette.sky, Palette.indigo, Palette.amber, Color(hex: 0xEC4899),
                          Color(hex: 0x8B5CF6), Color(hex: 0x10B981), Color(hex: 0xF97316)]

struct MapPage: View {
    @ObservedObject var model: Model
    @State private var trail: [MapNode] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .top) {
                PageTitle(title: T("용량 지도", "Disk map"),
                          sub: T("홈 폴더에서 무엇이 공간을 차지하는지 보여 줘요. 보기만 하고 아무것도 옮기지 않아요.",
                                 "Shows what takes up space in your home folder. It only looks; nothing is moved."))
                Spacer()
                OutlineButton(title: T("다시 훑기", "Rescan"), icon: "arrow.clockwise") { trail = []; model.reloadMap() }
                    .disabled(model.mapLoading)
            }
            if let root = model.map {
                let cur = trail.last ?? root
                HStack(spacing: 4) {
                    crumb(T("홈", "Home"), current: trail.isEmpty) { trail = [] }
                    ForEach(Array(trail.enumerated()), id: \.element.id) { i, n in
                        Image(systemName: "chevron.right").font(.system(size: 10, weight: .bold)).foregroundStyle(Palette.faint)
                        crumb(n.name, current: i == trail.count - 1) { trail = Array(trail.prefix(i + 1)) }
                    }
                    if model.mapLoading { ProgressView().controlSize(.small).padding(.leading, 6) }
                    Spacer()
                    Text(sizeText(cur.size)).font(.system(size: 15, weight: .bold, design: .rounded)).foregroundStyle(Palette.text)
                }
                HStack(alignment: .top, spacing: 16) {
                    Treemap(node: cur, open: drill, model: model)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    list(cur).frame(width: 260)
                }
            } else {
                VStack(spacing: 12) {
                    ProgressView()
                    Text(T("홈 폴더를 훑는 중이에요. 파일이 많으면 1~2분 걸려요.", "Going through your home folder. This can take a minute or two."))
                        .font(.system(size: 13)).foregroundStyle(Palette.muted)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .padding(.horizontal, 40).padding(.top, 44).padding(.bottom, 28)
        .onAppear { model.loadMap() }
    }

    private func drill(_ n: MapNode) {
        guard n.isDirectory, !model.mapLoading else { return }
        model.expand(n) { if !n.children.isEmpty { trail.append(n) } }
    }

    private func crumb(_ title: String, current: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.system(size: 13, weight: current ? .bold : .medium)).foregroundStyle(current ? Palette.text : Palette.teal)
        }
        .buttonStyle(.plain)
    }

    private func list(_ node: MapNode) -> some View {
        let kids = Array(node.sorted.prefix(40))
        return ScrollView {
            VStack(spacing: 4) {
                ForEach(Array(kids.enumerated()), id: \.element.id) { i, n in
                    Button { drill(n) } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 8) {
                                RoundedRectangle(cornerRadius: 3).fill(mapColors[i % mapColors.count]).frame(width: 10, height: 10)
                                Image(systemName: n.isDirectory ? "folder" : "doc").font(.system(size: 11)).foregroundStyle(Palette.muted)
                                Text(n.name).font(.system(size: 12, weight: .medium)).foregroundStyle(Palette.text).lineLimit(1).truncationMode(.middle)
                                Spacer(minLength: 4)
                                Text(sizeText(n.size)).font(.system(size: 12, weight: .semibold, design: .rounded)).foregroundStyle(Palette.sub)
                            }
                            GeometryReader { g in
                                Capsule().fill(Palette.line).overlay(alignment: .leading) {
                                    Capsule().fill(mapColors[i % mapColors.count].opacity(0.7))
                                        .frame(width: g.size.width * CGFloat(Double(n.size) / Double(max(node.size, 1))))
                                }
                            }
                            .frame(height: 4)
                        }
                        .padding(.horizontal, 8).padding(.vertical, 6)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .contextMenu { Button(T("Finder에서 보기", "Show in Finder")) { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: n.path)]) } }
                }
            }
            .padding(8)
        }
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.white))
    }
}

struct Treemap: View {
    let node: MapNode
    let open: (MapNode) -> Void
    @ObservedObject var model: Model

    var body: some View {
        GeometryReader { g in
            let kids = Array(node.sorted.prefix(40)).filter { $0.size > 0 }
            let rest = node.size - kids.reduce(0) { $0 + $1.size }
            let sizes = kids.map { Double($0.size) } + (rest > 0 ? [Double(rest)] : [])
            let rects = squarify(sizes, in: CGRect(origin: .zero, size: g.size))
            ZStack(alignment: .topLeading) {
                ForEach(Array(rects.enumerated()), id: \.offset) { i, r in
                    tile(i < kids.count ? kids[i] : nil, index: i, rect: r)
                        .frame(width: max(r.width - 3, 0), height: max(r.height - 3, 0))
                        .offset(x: r.minX, y: r.minY)
                }
            }
        }
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.white))
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    @ViewBuilder
    private func tile(_ n: MapNode?, index i: Int, rect r: CGRect) -> some View {
        let color = n == nil ? Palette.faint : mapColors[i % mapColors.count]
        let label = n?.name ?? T("그 밖의 작은 것", "Everything else")
        let size = n?.size ?? (node.size - node.sorted.prefix(40).reduce(0) { $0 + $1.size })
        RoundedRectangle(cornerRadius: 6, style: .continuous)
            .fill(color.opacity(n?.isDirectory == false ? 0.45 : 0.8))
            .overlay(alignment: .topLeading) {
                if r.width > 70 && r.height > 36 {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(label).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                        Text(sizeText(size)).font(.system(size: 11)).opacity(0.85)
                    }
                    .foregroundStyle(.white).padding(7)
                }
            }
            .help("\(label) · \(sizeText(size))")
            .onTapGesture { if let n { open(n) } }
            .contextMenu {
                if let n { Button(T("Finder에서 보기", "Show in Finder")) { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: n.path)]) } }
            }
    }
}

// MARK: - 설정 창

struct SettingsRoot: View {
    let model: Model
    @AppStorage(Lang.key) private var language = Lang.auto.rawValue
    var body: some View { SettingsView(model: model).id(language) }
}

struct SettingsView: View {
    @ObservedObject var model: Model
    @AppStorage(Key.every) private var every = Every.weekly.rawValue
    @AppStorage(Key.weekday) private var weekday = 1
    @AppStorage(Key.hour) private var hour = 22
    @AppStorage(Key.minute) private var minute = 0
    @AppStorage(Key.thresholdGB) private var threshold = 5
    @State private var exclusions = Prefs.exclusions
    @State private var login = SMAppService.mainApp.status == .enabled
    @State private var lang = Lang.choice

    var body: some View {
        Form {
            Section(T("정해진 스캔", "Scheduled scan")) {
                Picker(T("얼마나 자주", "How often"), selection: $every) {
                    ForEach(Every.allCases) { Text($0.name).tag($0.rawValue) }
                }
                if every == Every.weekly.rawValue {
                    Picker(T("요일", "Day"), selection: $weekday) {
                        ForEach(1...7, id: \.self) { Text(Lang.korean ? weekdayNamesKo[$0 - 1] : weekdayNamesEn[$0 - 1]).tag($0) }
                    }
                }
                DatePicker(T("시각", "Time"), selection: time, displayedComponents: .hourAndMinute)
                LabeledContent(T("다음 스캔", "Next scan"), value: whenText(model.nextScan))
                Text(T("낮은 우선순위로 조용히 돌아요. 배터리가 20% 아래면 한 시간씩 미뤄요.",
                       "Runs quietly at low priority. Waits an hour at a time if the battery is under 20%."))
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section(T("청소할 때 알리기", "When to remind")) {
                Picker(T("정리할 공간이 이만큼 쌓이면", "When this much can be freed"), selection: $threshold) {
                    ForEach([1, 2, 5, 10, 20, 50], id: \.self) { Text("\($0)GB").tag($0) }
                }
                Text(T("남은 공간이 10% 아래이거나, 마지막 청소 후 30일이 지나고 뭔가 쌓였을 때도 메뉴 막대에 주황 점이 생겨요.",
                       "The orange dot also appears when free space is under 10%, or 30 days after your last clean if something has piled up."))
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section(T("일반", "General")) {
                Toggle(T("로그인할 때 열기", "Open at login"), isOn: $login)
                    .onChange(of: login) { _, on in
                        do { if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() } }
                        catch { login = SMAppService.mainApp.status == .enabled }
                    }
                Picker(T("언어", "Language"), selection: $lang) {
                    ForEach(Lang.allCases) { Text($0.name).tag($0) }
                }
                .onChange(of: lang) { _, v in Lang.choice = v }
            }
            Section {
                if exclusions.isEmpty {
                    Text(T("없어요", "None")).foregroundStyle(.secondary)
                }
                ForEach(exclusions, id: \.self) { p in
                    HStack {
                        Image(systemName: "folder").foregroundStyle(.secondary)
                        Text(tilde(p)).lineLimit(1).truncationMode(.middle)
                        Spacer()
                        Button { setExclusions(exclusions.filter { $0 != p }) } label: { Image(systemName: "minus.circle") }
                            .buttonStyle(.borderless)
                    }
                }
                Button(T("폴더나 파일 추가…", "Add folder or file…"), action: addExclusion)
            } header: {
                Text(T("제외 목록", "Never touch"))
            } footer: {
                Text(T("여기 넣은 곳은 찾지도, 옮기지도 않아요.", "Sseuksak never scans or moves anything here."))
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .frame(width: 480)
        .fixedSize(horizontal: false, vertical: true)
        .onChange(of: every) { _, _ in model.reschedule() }
        .onChange(of: weekday) { _, _ in model.reschedule() }
        .onChange(of: hour) { _, _ in model.reschedule() }
        .onChange(of: minute) { _, _ in model.reschedule() }
        .onChange(of: threshold) { _, _ in model.onChange() }
    }

    private var time: Binding<Date> {
        Binding(get: { Calendar.current.date(bySettingHour: hour, minute: minute, second: 0, of: Date()) ?? Date() },
                set: { let c = Calendar.current.dateComponents([.hour, .minute], from: $0); hour = c.hour ?? 22; minute = c.minute ?? 0 })
    }

    private func setExclusions(_ list: [String]) {
        exclusions = list
        UserDefaults.standard.set(list, forKey: Key.exclusions)
    }

    private func addExclusion() {
        let p = NSOpenPanel()
        p.canChooseDirectories = true
        p.canChooseFiles = true
        p.allowsMultipleSelection = true
        p.directoryURL = URL(fileURLWithPath: NSHomeDirectory() + "/Library/Caches")
        guard p.runModal() == .OK else { return }
        let new = p.urls.map { canonical($0.path) }.filter { !exclusions.contains($0) }
        setExclusions(exclusions + new)
        new.forEach(model.exclude)
    }
}
