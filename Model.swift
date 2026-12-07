// 화면이 보는 상태. 스캔 결과, 고른 항목, 설정, 정해진 시각의 스캔, 용량 지도를 맡는다.
import AppKit
import IOKit.ps

enum Key {
    static let every = "every", weekday = "weekday", hour = "hour", minute = "minute"
    static let thresholdGB = "thresholdGB", exclusions = "exclusions"
    static let lastClean = "lastClean", firstRun = "firstRun", lastScan = "lastScan", nextScan = "nextScan"
    static let reclaimedTotal = "reclaimedTotal", lastTotal = "lastTotal", lastJunk = "lastJunk", scheduleSig = "scheduleSig"
}

enum Prefs {
    static var d: UserDefaults { .standard }
    static var schedule: Schedule {
        Schedule(every: Every(rawValue: d.string(forKey: Key.every) ?? "") ?? .weekly,
                 weekday: d.object(forKey: Key.weekday) as? Int ?? 1,
                 hour: d.object(forKey: Key.hour) as? Int ?? 22,
                 minute: d.object(forKey: Key.minute) as? Int ?? 0)
    }
    static var thresholdGB: Int { d.object(forKey: Key.thresholdGB) as? Int ?? 5 }
    static var exclusions: [String] { d.stringArray(forKey: Key.exclusions) ?? [] }
    static func date(_ k: String) -> Date? { d.object(forKey: k) as? Date }
}

final class Model: ObservableObject {
    @Published var result: ScanResult?
    @Published var scanning = false
    @Published var cleaning = false
    @Published var selected: Set<String> = []
    @Published var disk = readDisk()
    @Published var lastReport: CleanReport?
    /// 용량 지도. 처음 열 때 훑는다.
    @Published var map: MapNode?
    @Published var mapLoading = false
    /// 스캔이 끝나거나 청소한 뒤 메뉴 막대 점을 다시 그리게 한다.
    var onChange: () -> Void = {}

    let home = URL(fileURLWithPath: NSHomeDirectory())

    init() {
        if Prefs.date(Key.firstRun) == nil { Prefs.d.set(Date(), forKey: Key.firstRun) }
        if Prefs.date(Key.nextScan) == nil { reschedule() }
    }

    // MARK: 읽기

    var lastScan: Date? { Prefs.date(Key.lastScan) }
    var nextScan: Date { Prefs.date(Key.nextScan) ?? Prefs.schedule.next(after: Date()) }
    var lastClean: Date? { Prefs.date(Key.lastClean) }
    var reclaimedTotal: Int64 { Int64(Prefs.d.double(forKey: Key.reclaimedTotal)) }
    /// 이번 실행에서 아직 스캔하지 않았으면 지난번 결과의 합계를 보여 준다.
    var reclaimable: Int64 { result?.total ?? Int64(Prefs.d.double(forKey: Key.lastTotal)) }
    /// 청소할 때인지 정할 때 쓰는 합계. 저절로 쌓이는 것만.
    var junk: Int64 { result?.junkTotal ?? Int64(Prefs.d.double(forKey: Key.lastJunk)) }

    var reasons: [DueReason] {
        guard result != nil || lastScan != nil else { return [] }
        return dueReasons(reclaimable: junk, free: disk.free, total: disk.total, lastClean: lastClean,
                          firstRun: Prefs.date(Key.firstRun) ?? Date(), now: Date(),
                          threshold: Int64(Prefs.thresholdGB) * 1_000_000_000)
    }
    var isDue: Bool { !reasons.isEmpty }

    func selectedItems(_ scope: Set<Category>? = nil) -> [Item] {
        result?.items.filter { selected.contains($0.path) && (scope?.contains($0.kind.category) ?? true) } ?? []
    }
    var selectedBytes: Int64 { selectedItems().reduce(0) { $0 + $1.size } }
    func selectedBytes(_ c: Category) -> Int64 { selectedItems([c]).reduce(0) { $0 + $1.size } }

    enum Check { case all, some, none }
    /// 분류의 체크 상태는 합계에 들어가는 항목(안 쓴 앱, 사본 등)으로 정한다.
    func check(_ c: Category) -> Check {
        let movable = result?.items(c).filter { $0.movable && $0.counted } ?? []
        let n = movable.filter { selected.contains($0.path) }.count
        return movable.isEmpty || n == 0 ? .none : n == movable.count ? .all : .some
    }
    func toggle(_ c: Category) {
        let items = result?.items(c) ?? []
        let paths = items.filter { $0.movable && $0.counted }.map(\.path)
        if check(c) == .all { selected.subtract(paths) }
        else {
            selected.formUnion(paths)
            // 중복은 원본을 남긴다
            selected.subtract(items.filter { $0.kind == .duplicate && !$0.counted }.map(\.path))
        }
    }
    func canToggle(_ item: Item) -> Bool {
        guard let r = result else { return false }
        return selected.contains(item.path) || canSelect(item, selected: selected, in: r)
    }
    func toggle(_ item: Item) {
        if selected.contains(item.path) { selected.remove(item.path) }
        else if canToggle(item) { selected.insert(item.path) }
    }
    /// 앱을 고르면 남은 파일도 함께.
    func toggleApp(_ app: Item) {
        let paths = [app.path] + (result?.leftovers(of: app).map(\.path) ?? [])
        if selected.contains(app.path) { selected.subtract(paths) } else { selected.formUnion(paths) }
    }

    // MARK: 스캔

    /// background 는 정해진 시각에 돌 때. 낮은 우선순위로 디스크도 천천히 읽는다.
    func scan(background: Bool = false) {
        guard !scanning, !cleaning else { return }
        scanning = true
        disk = readDisk()
        var scanner = Scanner(home: home, exclusions: Prefs.exclusions)
        let running = Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
        scanner.isRunning = { running.contains($0) }
        DispatchQueue.global(qos: background ? .background : .utility).async {
            if background { setiopolicy_np(IOPOL_TYPE_DISK, IOPOL_SCOPE_THREAD, IOPOL_THROTTLE) }
            let r = scanner.scan()
            DispatchQueue.main.async {
                self.result = r
                self.selected = Set(r.items.filter { preselected($0, now: r.date) }.map(\.path))
                self.disk = readDisk()
                self.scanning = false
                Prefs.d.set(r.date, forKey: Key.lastScan)
                Prefs.d.set(Double(r.total), forKey: Key.lastTotal)
                Prefs.d.set(Double(r.junkTotal), forKey: Key.lastJunk)
                self.onChange()
            }
        }
    }

    /// 1분마다 부른다. 정한 시각이 지났으면 스캔하고, 배터리가 모자라면 한 시간 미룬다.
    func tick(now: Date = Date()) {
        if Prefs.d.string(forKey: Key.scheduleSig) != scheduleSig { reschedule(); return }
        guard now >= nextScan else { return }
        let p = battery()
        if shouldPostpone(battery: p.level, charging: p.charging) {
            Prefs.d.set(now.addingTimeInterval(3600), forKey: Key.nextScan)
        } else {
            scan(background: true)
            Prefs.d.set(Prefs.schedule.next(after: now), forKey: Key.nextScan)
        }
    }

    private var scheduleSig: String { let s = Prefs.schedule; return "\(s.every.rawValue)-\(s.weekday)-\(s.hour)-\(s.minute)" }

    /// 설정에서 일정을 바꾸면 다음 스캔을 새로 정한다.
    func reschedule() {
        objectWillChange.send()
        Prefs.d.set(scheduleSig, forKey: Key.scheduleSig)
        Prefs.d.set(Prefs.schedule.next(after: Date()), forKey: Key.nextScan)
    }

    private func battery() -> (level: Int?, charging: Bool) {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else { return (nil, true) }
        for src in list {
            guard let d = IOPSGetPowerSourceDescription(info, src)?.takeUnretainedValue() as? [String: Any],
                  d[kIOPSTypeKey] as? String == kIOPSInternalBatteryType else { continue }
            let level = d[kIOPSCurrentCapacityKey] as? Int
            let onAC = d[kIOPSPowerSourceStateKey] as? String == kIOPSACPowerValue
            return (level, onAC)
        }
        return (nil, true)
    }

    // MARK: 청소

    /// 켜져 있는 앱. 이 앱과 그 남은 파일은 건너뛴다.
    func runningApps(_ items: [Item]) -> [Item] {
        items.filter { $0.kind == .app && !NSRunningApplication.runningApplications(withBundleIdentifier: $0.info ?? "").isEmpty }
    }

    /// scope 가 있으면 그 분류에서 고른 것만 옮긴다(앱 지우기 화면).
    func cleanSelected(_ scope: Set<Category>? = nil) {
        var items = selectedItems(scope).filter(\.movable)
        let running = runningApps(items)
        let skip = Set(running.map(\.path))
        items.removeAll { skip.contains($0.path) || ($0.kind == .leftover && skip.contains($0.group ?? "")) }
        guard !items.isEmpty || !running.isEmpty, !cleaning else { return }
        // 남은 파일을 먼저, 앱을 마지막에
        items.sort { ($0.kind == .app ? 1 : 0) < ($1.kind == .app ? 1 : 0) }
        cleaning = true
        let home = self.home.path, ex = Prefs.exclusions
        DispatchQueue.global(qos: .userInitiated).async {
            var rep = clean(items, home: home, exclusions: ex, trash: Model.moveToTrash)
            rep.running = running.map(\.name)
            DispatchQueue.main.async {
                Prefs.d.set(Double(self.reclaimedTotal + rep.moved), forKey: Key.reclaimedTotal)
                if rep.count > 0 { Prefs.d.set(Date(), forKey: Key.lastClean) }
                self.lastReport = rep
                self.cleaning = false
                self.scan()
            }
        }
    }

    /// 앱은 파인더를 거쳐 휴지통으로 보낸다. 관리자 권한이 필요하면 macOS 가 직접 묻는다.
    static func moveToTrash(_ url: URL) throws {
        guard url.pathExtension == "app" else { try FileManager.default.trashItem(at: url, resultingItemURL: nil); return }
        let done = DispatchSemaphore(value: 0)
        var failure: Error?
        DispatchQueue.main.async {
            NSWorkspace.shared.recycle([url]) { trashed, error in
                if trashed.isEmpty { failure = error ?? CocoaError(.fileWriteNoPermission) }
                done.signal()
            }
        }
        done.wait()
        if let failure { throw failure }
    }

    func exclude(_ path: String) {
        if !Prefs.exclusions.contains(path) { Prefs.d.set(Prefs.exclusions + [path], forKey: Key.exclusions) }
        if var r = result {
            r.items.removeAll { isExcluded($0.path, [path]) }
            result = r
            selected = selected.filter { !isExcluded($0, [path]) }
        }
    }

    // MARK: 용량 지도

    func loadMap() {
        guard map == nil, !mapLoading else { return }
        mapLoading = true
        let home = self.home
        DispatchQueue.global(qos: .utility).async {
            let m = buildMap(home, depth: 3)
            DispatchQueue.main.async { self.map = m; self.mapLoading = false }
        }
    }

    /// 한 번에 다 나누지 않은 폴더를 열면 그 안을 다시 훑는다.
    func expand(_ node: MapNode, then: @escaping () -> Void) {
        guard node.cut else { then(); return }
        mapLoading = true
        DispatchQueue.global(qos: .utility).async {
            let m = buildMap(URL(fileURLWithPath: node.path), depth: 3)
            DispatchQueue.main.async {
                node.children = m.children
                node.cut = false
                self.mapLoading = false
                then()
            }
        }
    }

    func reloadMap() { map = nil; loadMap() }
}
