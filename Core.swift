// 쓱싹의 계산. 화면 없이 돌아가서 Tests.swift 에서 임시 폴더로 시험한다.
// 찾기(Scanner), 휴지통으로 옮기기(clean), 청소할 때인지(dueReasons), 다음 스캔 시각(Schedule),
// 용량 지도(buildMap, squarify)가 여기 있다.
import Foundation
import CoreServices
import CryptoKit
import CoreGraphics

let appName = "Sseuksak"
let bundleID = "net.itchworks.sseuksak"

// MARK: - 글자

/// 파인더처럼 1000 단위로 센다. 숫자와 단위를 따로 돌려준다.
func sizeParts(_ bytes: Int64) -> (value: String, unit: String) {
    let b = Double(max(bytes, 0))
    if b < 1_000_000 { return ("\(Int((b / 1_000).rounded()))", "KB") }
    if b < 1_000_000_000 {
        let mb = b / 1_000_000
        if mb.rounded() >= 1000 { return ("1.0", "GB") }
        return ("\(Int(mb.rounded()))", "MB")
    }
    let gb = b / 1_000_000_000
    if gb >= 100 { return ("\(Int(gb.rounded()))", "GB") }
    return (String(format: "%.1f", gb), "GB")
}

func sizeText(_ bytes: Int64) -> String { let p = sizeParts(bytes); return p.value + p.unit }

func daysBetween(_ a: Date, _ b: Date) -> Int { max(0, Int(b.timeIntervalSince(a) / 86_400)) }

func agoText(_ date: Date?, now: Date = Date()) -> String {
    guard let date else { return T("기록 없음", "Never") }
    let d = daysBetween(date, now)
    return d == 0 ? T("오늘", "Today") : T("\(d)일 전", "\(d) days ago")
}

/// "오늘 오전 3:00", "일요일 밤 10:00", "Today 3:00 AM" 처럼 짧게.
func whenText(_ date: Date, now: Date = Date(), calendar cal: Calendar = .current) -> String {
    let h = cal.component(.hour, from: date), m = cal.component(.minute, from: date)
    let h12 = h % 12 == 0 ? 12 : h % 12
    let clock = String(format: "%d:%02d", h12, m)
    let time = Lang.korean
        ? "\(h < 12 ? "오전" : h < 18 ? "오후" : "밤") \(clock)"
        : "\(clock) \(h < 12 ? "AM" : "PM")"
    let days = cal.dateComponents([.day], from: cal.startOfDay(for: now), to: cal.startOfDay(for: date)).day ?? 0
    let day: String
    switch days {
    case 0: day = T("오늘", "Today")
    case -1: day = T("어제", "Yesterday")
    case 1: day = T("내일", "Tomorrow")
    case -6...6:
        let w = cal.component(.weekday, from: date) - 1
        day = Lang.korean ? weekdayNamesKo[w] : weekdayNamesEn[w]
    default:
        let mo = cal.component(.month, from: date), d = cal.component(.day, from: date)
        day = Lang.korean ? "\(mo)월 \(d)일" : "\(monthNamesEn[mo - 1]) \(d)"
    }
    return "\(day) \(time)"
}

let weekdayNamesKo = ["일요일", "월요일", "화요일", "수요일", "목요일", "금요일", "토요일"]
let weekdayNamesEn = ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"]
let monthNamesEn = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]

// MARK: - 무엇을 찾는지

enum Category: String, CaseIterable, Identifiable {
    case system, dev, installers, iphone, bigFiles, apps, duplicates
    var id: String { rawValue }
    /// 사이드바 "정리" 칸
    static let cleanup: [Category] = [.system, .dev, .installers, .iphone]
    /// 사이드바 "직접 골라요" 칸
    static let picks: [Category] = [.bigFiles, .apps, .duplicates]
    /// 저절로 쌓이는 것. 청소할 때인지는 이것만 보고 정한다. 큰 파일이나 앱은 일부러 둔 것일 수 있어서.
    static let junk: [Category] = [.system, .dev, .installers]

    var name: String {
        switch self {
        case .system: return T("시스템 찌꺼기", "System junk")
        case .dev: return T("개발 도구", "Developer tools")
        case .installers: return T("설치 파일·다운로드", "Installers")
        case .iphone: return T("아이폰 백업·첨부", "iPhone backups")
        case .bigFiles: return T("오래된 큰 파일", "Old large files")
        case .apps: return T("오래 안 쓴 앱", "Unused apps")
        case .duplicates: return T("중복 파일", "Duplicates")
        }
    }
    var detail: String {
        switch self {
        case .system: return T("캐시 · 오래된 로그 · 휴지통", "Caches · old logs · Trash")
        case .dev: return T("Xcode · 시뮬레이터 · 캐시", "Xcode · simulators · caches")
        case .installers: return T("다 쓴 .dmg · .pkg", "Leftover .dmg · .pkg")
        case .iphone: return T("기기 백업 · 1년 넘은 메시지 첨부", "Device backups · old message attachments")
        case .bigFiles: return T("1년 넘게 안 연 200MB 넘는 파일", "Files over 200MB unopened for a year")
        case .apps: return T("180일 넘게 안 연 앱과 남은 파일", "Apps unused for 180 days, with leftovers")
        case .duplicates: return T("내용이 똑같은 사본", "Identical copies")
        }
    }
    /// 미리 고르지 않고 사용자가 직접 확인해야 하는 분류.
    var userPicks: Bool { ![.system, .dev, .installers].contains(self) }
}

enum Kind: String, CaseIterable {
    case cache, log, trash, derivedData, simulator, npm, homebrew, installer
    case iosBackup, attachment, bigFile, app, leftover, duplicate
    var category: Category {
        switch self {
        case .cache, .log, .trash: return .system
        case .derivedData, .simulator, .npm, .homebrew: return .dev
        case .installer: return .installers
        case .iosBackup, .attachment: return .iphone
        case .bigFile: return .bigFiles
        case .app, .leftover: return .apps
        case .duplicate: return .duplicates
        }
    }
    var name: String {
        switch self {
        case .cache: return T("앱 캐시", "App cache")
        case .log: return T("오래된 로그", "Old log")
        case .trash: return T("휴지통", "Trash")
        case .derivedData: return T("Xcode 빌드 파일", "Xcode DerivedData")
        case .simulator: return T("쓸 수 없는 시뮬레이터", "Unavailable simulator")
        case .npm: return T("npm 캐시", "npm cache")
        case .homebrew: return T("Homebrew 캐시", "Homebrew cache")
        case .installer: return T("설치 파일", "Installer")
        case .iosBackup: return T("기기 백업", "Device backup")
        case .attachment: return T("메시지 첨부", "Message attachment")
        case .bigFile: return T("큰 파일", "Large file")
        case .app: return T("앱", "App")
        case .leftover: return T("남은 파일", "Leftover")
        case .duplicate: return T("사본", "Copy")
        }
    }
}

struct Item: Identifiable, Equatable {
    let path: String
    let size: Int64
    let kind: Kind
    var modified: Date? = nil
    /// 합계에 넣는 것. 최근에 쓴 앱과 그 남은 파일, 중복 중 남겨 둘 원본은 false.
    var counted = true
    /// 남은 파일은 앱 경로, 중복은 같은 내용끼리 묶는 값.
    var group: String? = nil
    /// 이름 대신 보일 글자(앱 이름, 기기 이름).
    var title: String? = nil
    /// 이름 아래에 보일 설명.
    var info: String? = nil
    var lastUsed: Date? = nil

    var id: String { path }
    var name: String {
        if let title { return title }
        return kind == .npm || kind == .homebrew ? kind.name : (path as NSString).lastPathComponent
    }
    /// 휴지통 안의 것은 다시 휴지통으로 옮길 수 없다. 비우기는 파인더에서 한다.
    var movable: Bool { kind != .trash }
}

struct ScanResult: Equatable {
    var items: [Item] = []
    var date = Date()
    /// 전체 디스크 접근 권한이 없으면 휴지통 안을 읽을 수 없어서 크기가 0으로 보인다. 그때 안내한다.
    var trashReadable = true
    func items(_ c: Category) -> [Item] { items.filter { $0.kind.category == c } }
    func total(_ c: Category) -> Int64 { items(c).filter(\.counted).reduce(0) { $0 + $1.size } }
    var total: Int64 { items.filter(\.counted).reduce(0) { $0 + $1.size } }
    var junkTotal: Int64 { Category.junk.reduce(0) { $0 + total($1) } }
    var apps: [Item] { items.filter { $0.kind == .app } }
    func leftovers(of app: Item) -> [Item] { items.filter { $0.kind == .leftover && $0.group == app.path } }
    var unusedApps: [Item] { apps.filter(\.counted) }
    /// 같은 내용끼리 묶은 중복. 묶음마다 원본(counted == false)이 맨 앞.
    var duplicateGroups: [[Item]] {
        var order: [String] = [], byGroup: [String: [Item]] = [:]
        for i in items where i.kind == .duplicate {
            let g = i.group ?? i.path
            if byGroup[g] == nil { order.append(g) }
            byGroup[g, default: []].append(i)
        }
        return order.compactMap { byGroup[$0]?.sorted { !$0.counted && $1.counted } }
    }
}

// MARK: - 크기 재기

private let sizeKeys: [URLResourceKey] = [.isDirectoryKey, .isSymbolicLinkKey, .isRegularFileKey, .isPackageKey,
                                          .totalFileAllocatedSizeKey, .fileAllocatedSizeKey, .fileSizeKey,
                                          .contentModificationDateKey, .creationDateKey]

/// 디스크에서 실제로 차지하는 크기. 바로가기(심볼릭 링크)는 따라가지 않는다.
func diskSize(_ url: URL) -> Int64 {
    guard let v = try? url.resourceValues(forKeys: Set(sizeKeys)) else { return 0 }
    if v.isSymbolicLink == true { return 0 }
    if v.isDirectory != true { return Int64(v.totalFileAllocatedSize ?? v.fileAllocatedSize ?? 0) }
    var sum: Int64 = 0
    let e = FileManager.default.enumerator(at: url, includingPropertiesForKeys: sizeKeys, options: [], errorHandler: { _, _ in true })
    while let f = e?.nextObject() as? URL {
        guard let fv = try? f.resourceValues(forKeys: Set(sizeKeys)), fv.isDirectory != true, fv.isSymbolicLink != true else { continue }
        sum += Int64(fv.totalFileAllocatedSize ?? fv.fileAllocatedSize ?? 0)
    }
    return sum
}

private func children(_ url: URL) -> [URL] {
    (try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: sizeKeys, options: [])) ?? []
}

private func values(_ url: URL) -> URLResourceValues? { try? url.resourceValues(forKeys: Set(sizeKeys)) }
private func modified(_ url: URL) -> Date? { values(url)?.contentModificationDate }
private func isDir(_ url: URL) -> Bool { values(url)?.isDirectory == true }

/// 바로가기를 풀어 진짜 경로로. /var 와 /private/var 처럼 같은 곳이 두 이름을 갖는 것을 맞춘다.
func canonical(_ path: String) -> String {
    guard let p = realpath(path, nil) else { return path }
    defer { free(p) }
    return String(cString: p)
}

// MARK: - Spotlight

/// Spotlight 가 기억하는 값. 색인이 없는 곳(임시 폴더 등)은 nil.
func spotlightValue(_ path: String, _ attr: CFString) -> Any? {
    guard let item = MDItemCreate(kCFAllocatorDefault, path as CFString) else { return nil }
    return MDItemCopyAttribute(item, attr)
}
func spotlightLastUsed(_ path: String) -> Date? { spotlightValue(path, kMDItemLastUsedDate) as? Date }

/// 홈 폴더에서 이 크기 넘는 파일 경로. Spotlight 를 못 쓰면 nil 을 돌려서 직접 훑게 한다.
func spotlightFiles(in home: URL, atLeast bytes: Int64) -> [String]? {
    guard let out = run("/usr/bin/mdfind", ["-onlyin", home.path, "kMDItemFSSize >= \(bytes)"]) else { return nil }
    return out.split(separator: "\n").map(String.init)
}

// MARK: - 지울 수 있는 곳

/// 앱이 남기는 파일이 있는 ~/Library 안의 폴더.
let leftoverRoots = ["Application Support", "Caches", "Preferences", "Containers", "Group Containers", "Saved Application State",
                     "HTTPStorages", "WebKit", "Cookies", "LaunchAgents", "Application Scripts"]

/// 종류마다 쓱싹이 휴지통으로 옮길 수 있는 곳. 홈 폴더 안의 이 폴더들 "안쪽"만 되고, 폴더 자체나 그 밖은 절대 안 된다.
func allowedRoots(_ kind: Kind) -> [String] {
    switch kind {
    case .cache, .homebrew: return ["Library/Caches"]
    case .log: return ["Library/Logs"]
    case .derivedData: return ["Library/Developer/Xcode/DerivedData"]
    case .simulator: return ["Library/Developer/CoreSimulator/Devices"]
    case .npm: return [".npm"]
    case .installer: return ["Downloads"]
    case .iosBackup: return ["Library/Application Support/MobileSync/Backup"]
    case .attachment: return ["Library/Messages/Attachments"]
    case .leftover: return leftoverRoots.map { "Library/" + $0 }
    case .trash, .bigFile, .duplicate, .app: return []
    }
}

/// 캐시 폴더에 있어도 지우면 다시 받느라 오래 걸리거나 맥이 다시 설정해야 하는 것. 다른 분류가 따로 세는 것도 뺀다.
let cacheSkip: Set<String> = ["Homebrew", "com.apple.bird", "CloudKit", "com.apple.containermanagerd", "FamilyCircle",
                              "com.apple.HomeKit", "com.apple.ap.adprivacyd", "com.apple.akd", bundleID]

/// 열면 폴더처럼 보여도 하나의 문서인 것(사진 보관함, 앱 등). 그 안의 파일은 건드리지 않는다.
let packageExtensions: Set<String> = ["app", "photoslibrary", "photolibrary", "musiclibrary", "tvlibrary", "imovielibrary", "fcpbundle",
                                      "logicx", "band", "xcodeproj", "xcworkspace", "xcarchive", "playground", "bundle", "framework",
                                      "plugin", "kext", "dsym", "sparsebundle", "pkg", "mpkg", "rtfd", "pages", "numbers", "key",
                                      "lrdata", "lrlibrary", "aplibrary", "vmwarevm", "pvm", "utm"]
/// 프로그램이 만들어 쓰는 폴더. 같은 파일이 많아도 지우면 안 되므로 큰 파일·중복 찾기에서 뺀다.
let toolFolders: Set<String> = ["node_modules", "Pods", "site-packages", "DerivedData", "Carthage", "vendor", "venv"]

/// 사용자가 직접 만든 파일로 볼 수 있는 곳. ~/Library, ~/Applications, 숨은 폴더, 문서 묶음 안, 개발 도구 폴더는 아니다.
func isUserFile(_ path: String, home: String) -> Bool {
    guard path.hasPrefix(home + "/") else { return false }
    let comps = path.dropFirst(home.count + 1).split(separator: "/").map(String.init)
    guard let first = comps.first, first != "Library", first != "Applications" else { return false }
    for (i, c) in comps.enumerated() {
        if c.hasPrefix(".") || toolFolders.contains(c) { return false }
        if i < comps.count - 1, packageExtensions.contains((c as NSString).pathExtension.lowercased()) { return false }
    }
    return true
}

func isExcluded(_ path: String, _ exclusions: [String]) -> Bool {
    exclusions.contains { ex in
        let ex = ex.hasSuffix("/") ? String(ex.dropLast()) : ex
        // 제외한 곳이 이 항목 안에 있어도 통째로 옮기면 같이 사라지므로 뺀다
        return path == ex || path.hasPrefix(ex + "/") || ex.hasPrefix(path + "/")
    }
}

/// 마지막 확인. 홈 폴더 밖, 시스템 경로, 허용한 폴더 자체는 거절한다.
/// 앱만 /Applications 와 ~/Applications 의 .app 을 받는다.
func isSafeToTrash(_ path: String, kind: Kind, home: String) -> Bool {
    let home = home.hasSuffix("/") ? String(home.dropLast()) : home
    guard home.count > 1, !path.contains("/../"), !path.hasSuffix("/.."), kind != .trash else { return false }
    if kind == .app {
        guard path.hasSuffix(".app") else { return false }
        for root in ["/Applications", home + "/Applications"] where path.hasPrefix(root + "/") {
            return path.dropFirst(root.count + 1).split(separator: "/").count <= 2
        }
        return false
    }
    guard path.hasPrefix(home + "/") else { return false }
    for sys in ["/System", "/Library", "/usr", "/bin", "/sbin", "/private/etc", "/Applications", "/opt"] where path == sys || path.hasPrefix(sys + "/") {
        // 시험용 임시 폴더(/private/var/folders)는 이 목록에 없다
        return false
    }
    let rel = String(path.dropFirst(home.count + 1))
    if rel.hasPrefix(".Trash") { return false }
    if kind == .bigFile || kind == .duplicate { return isUserFile(path, home: home) }
    return allowedRoots(kind).contains { rel.hasPrefix($0 + "/") && rel.count > $0.count + 1 }
}

// MARK: - 찾기

let bigFileMin: Int64 = 200_000_000
let duplicateMin: Int64 = 1_000_000
let attachmentMin: Int64 = 1_000_000
let yearAge: TimeInterval = 365 * 86_400
let appUnusedAge: TimeInterval = 180 * 86_400

struct Scanner {
    let home: URL
    var exclusions: [String] = []
    var now = Date()
    /// 이보다 오래된 로그만 센다.
    var logAge: TimeInterval = 7 * 86_400
    /// 쓸 수 없는 시뮬레이터 번호. 시험에서는 바꿔 끼운다.
    var unavailableSimulators: () -> [String] = simctlUnavailable
    /// 크기가 이만큼 넘는 파일. nil 이면 직접 훑는다. 시험에서는 바꿔 끼운다.
    var findFiles: (URL, Int64) -> [String]? = spotlightFiles
    /// 마지막으로 연 날. 없으면 수정한 날을 쓴다.
    var lastUsed: (String) -> Date? = spotlightLastUsed
    /// 앱을 찾을 곳. nil 이면 /Applications 와 ~/Applications.
    var appFolders: [URL]? = nil
    /// 지금 켜져 있는 앱. 메뉴 막대 앱처럼 늘 켜져 있으면 마지막 사용일이 오래돼 보여도 쓰는 앱이다.
    var isRunning: (String) -> Bool = { _ in false }
    /// 큰 파일·중복·앱도 찾을지.
    var deep = true
    var bigMin = bigFileMin
    var dupMin = duplicateMin

    func scan() -> ScanResult {
        let home = URL(fileURLWithPath: canonical(self.home.path))
        let exclusions = self.exclusions.map(canonical)
        let fm = FileManager.default
        var items: [Item] = []
        var seen = Set<String>()
        @discardableResult
        func add(_ url: URL, _ kind: Kind, size: Int64? = nil, _ edit: (inout Item) -> Void = { _ in }) -> Bool {
            let path = url.path
            guard !seen.contains(path), !isExcluded(path, exclusions) else { return false }
            let s = size ?? diskSize(url)
            guard s > 0 else { return false }
            var item = Item(path: path, size: s, kind: kind, modified: modified(url))
            edit(&item)
            items.append(item)
            seen.insert(path)
            return true
        }
        let lib = home.appendingPathComponent("Library")

        // 시스템 찌꺼기
        for c in children(lib.appendingPathComponent("Caches")) where !cacheSkip.contains(c.lastPathComponent) { add(c, .cache) }
        let cutoff = now.addingTimeInterval(-logAge)
        if let e = fm.enumerator(at: lib.appendingPathComponent("Logs"), includingPropertiesForKeys: sizeKeys, options: [], errorHandler: { _, _ in true }) {
            while let f = e.nextObject() as? URL {
                guard let v = values(f), v.isDirectory != true, v.isSymbolicLink != true,
                      let d = v.contentModificationDate, d < cutoff else { continue }
                add(f, .log)
            }
        }
        let trashURL = home.appendingPathComponent(".Trash")
        let trashReadable = !fm.fileExists(atPath: trashURL.path) || (try? fm.contentsOfDirectory(atPath: trashURL.path)) != nil
        for c in children(trashURL) where c.lastPathComponent != ".DS_Store" { add(c, .trash) }

        // 개발 도구
        for c in children(lib.appendingPathComponent("Developer/Xcode/DerivedData")) { add(c, .derivedData) }
        let devices = lib.appendingPathComponent("Developer/CoreSimulator/Devices")
        if fm.fileExists(atPath: devices.path) {
            for id in unavailableSimulators() {
                let d = devices.appendingPathComponent(id)
                if fm.fileExists(atPath: d.path) { add(d, .simulator) }
            }
        }
        let npm = home.appendingPathComponent(".npm/_cacache")
        if fm.fileExists(atPath: npm.path) { add(npm, .npm) }
        let brew = lib.appendingPathComponent("Caches/Homebrew")
        if fm.fileExists(atPath: brew.path) { add(brew, .homebrew) }

        // 설치 파일
        for c in children(home.appendingPathComponent("Downloads")) where ["dmg", "pkg", "mpkg"].contains(c.pathExtension.lowercased()) {
            add(c, .installer)
        }

        if deep {
            // 아이폰 백업과 오래된 메시지 첨부
            for b in children(lib.appendingPathComponent("Application Support/MobileSync/Backup")) where isDir(b) {
                let info = NSDictionary(contentsOf: b.appendingPathComponent("Info.plist"))
                let device = info?["Device Name"] as? String
                let date = info?["Last Backup Date"] as? Date ?? modified(b)
                add(b, .iosBackup) {
                    $0.title = device ?? b.lastPathComponent
                    $0.info = T("\(agoText(date, now: now)) 백업", "Backed up \(agoText(date, now: now).lowercased())")
                    $0.lastUsed = date
                }
            }
            if let e = fm.enumerator(at: lib.appendingPathComponent("Messages/Attachments"), includingPropertiesForKeys: sizeKeys, options: [], errorHandler: { _, _ in true }) {
                while let f = e.nextObject() as? URL {
                    guard let v = values(f), v.isRegularFile == true, Int64(v.fileSize ?? 0) >= attachmentMin,
                          let d = v.contentModificationDate, d < now.addingTimeInterval(-yearAge) else { continue }
                    add(f, .attachment) { $0.info = T("받은 지 \(agoText(d, now: now))", "Received \(agoText(d, now: now).lowercased())") }
                }
            }

            // 앱과 남은 파일
            let fullAccess = trashReadable
            for app in findApps(home: home) { scanApp(app, lib: lib, fullAccess: fullAccess, add: add) }

            // 중복을 먼저 찾고, 중복이 아닌 큰 파일을 그다음에
            let candidates = (findFiles(home, dupMin) ?? walkUserFiles(home, atLeast: dupMin))
                .map(canonical).filter { isUserFile($0, home: home.path) && !seen.contains($0) && !isExcluded($0, exclusions) }
            for group in findDuplicates(candidates) {
                let urls = group.map { URL(fileURLWithPath: $0) }
                // 가장 먼저 만든 것을 원본으로 남긴다
                let sorted = urls.sorted { (values($0)?.creationDate ?? .distantFuture) < (values($1)?.creationDate ?? .distantFuture) }
                let key = sorted[0].path
                for (i, u) in sorted.enumerated() {
                    add(u, .duplicate) {
                        $0.group = key
                        $0.counted = i > 0
                        $0.info = i == 0 ? T("원본으로 남겨 둘 것", "Original to keep") : T("\(urls.count)개 중 사본", "Copy of \(urls.count)")
                    }
                }
            }
            for path in candidates where !seen.contains(path) {
                let u = URL(fileURLWithPath: path)
                guard let v = values(u), v.isRegularFile == true, Int64(v.fileSize ?? 0) >= bigMin else { continue }
                let used = lastUsed(path) ?? v.contentModificationDate
                guard let used, used < now.addingTimeInterval(-yearAge) else { continue }
                add(u, .bigFile) {
                    $0.lastUsed = used
                    $0.info = T("\(daysBetween(used, now))일 동안 안 열었어요", "Not opened for \(daysBetween(used, now)) days")
                }
            }
        }

        items.sort { $0.size > $1.size }
        return ScanResult(items: items, date: now, trashReadable: trashReadable)
    }

    private func findApps(home: URL) -> [URL] {
        var apps: [URL] = []
        let roots = appFolders ?? [URL(fileURLWithPath: "/Applications"), home.appendingPathComponent("Applications")]
        for root in roots {
            for c in children(root) {
                if c.pathExtension == "app" { apps.append(c) }
                else if isDir(c), !packageExtensions.contains(c.pathExtension.lowercased()) {
                    apps += children(c).filter { $0.pathExtension == "app" }
                }
            }
        }
        return apps
    }

    private func scanApp(_ url: URL, lib: URL, fullAccess: Bool, add: (URL, Kind, Int64?, (inout Item) -> Void) -> Bool) {
        guard let info = NSDictionary(contentsOf: url.appendingPathComponent("Contents/Info.plist")),
              let id = info["CFBundleIdentifier"] as? String, id != bundleID else { return }
        // 맥에 딸린 애플 앱은 지울 수 없다. 앱 스토어에서 받은 애플 앱(GarageBand 등)만 된다.
        if id.hasPrefix("com.apple."), !FileManager.default.fileExists(atPath: url.appendingPathComponent("Contents/_MASReceipt").path) { return }
        let name = (info["CFBundleDisplayName"] as? String) ?? (info["CFBundleName"] as? String) ?? url.deletingPathExtension().lastPathComponent
        let size = (spotlightValue(url.path, "kMDItemPhysicalSize" as CFString) as? NSNumber)?.int64Value ?? diskSize(url)
        let used = isRunning(id) ? now : lastUsed(url.path) ?? modified(url)
        let unused = (used ?? now) < now.addingTimeInterval(-appUnusedAge)
        let added = add(url, .app, size) {
            $0.title = name
            $0.info = id
            $0.lastUsed = used
            $0.counted = unused
            $0.group = url.path
        }
        guard added else { return }
        for l in leftoverCandidates(id: id, name: name, lib: lib, fullAccess: fullAccess) where FileManager.default.fileExists(atPath: l.path) {
            _ = add(l, .leftover, nil) { $0.group = url.path; $0.counted = unused }
        }
    }
}

/// 앱 이름이나 번들 ID 로 ~/Library 에서 그 앱이 남긴 것을 찾는다.
/// 남의 앱 보관함(Containers)은 전체 디스크 접근 권한이 있을 때만 본다. 없으면 macOS 가 허락을 묻는다.
func leftoverCandidates(id: String, name: String, lib: URL, fullAccess: Bool) -> [URL] {
    func at(_ p: String) -> URL { lib.appendingPathComponent(p) }
    var r = [at("Application Support/\(id)"), at("Caches/\(id)"), at("Preferences/\(id).plist"),
             at("Saved Application State/\(id).savedState"), at("HTTPStorages/\(id)"), at("HTTPStorages/\(id).binarycookies"),
             at("WebKit/\(id)"), at("Cookies/\(id).binarycookies"), at("Application Scripts/\(id)")]
    // 이름으로 된 폴더는 이름이 너무 흔하지 않을 때만
    if name.count >= 3, !["Google", "Microsoft", "Adobe", "Apple", "Mozilla", "JetBrains", "Steam Library"].contains(name) {
        r += [at("Application Support/\(name)"), at("Caches/\(name)")]
    }
    r += children(at("Preferences/ByHost")).filter { $0.lastPathComponent.hasPrefix(id + ".") }
    r += children(at("LaunchAgents")).filter { $0.lastPathComponent.hasPrefix(id) && $0.pathExtension == "plist" }
    if fullAccess {
        r.append(at("Containers/\(id)"))
        r += children(at("Group Containers")).filter { $0.lastPathComponent == id || $0.lastPathComponent.hasSuffix("." + id) }
    }
    var seen = Set<String>()
    return r.filter { seen.insert($0.path).inserted }
}

/// Spotlight 를 못 쓸 때 홈 폴더를 직접 훑는다. 사용자 파일로 볼 수 없는 곳은 들어가지 않는다.
func walkUserFiles(_ home: URL, atLeast bytes: Int64) -> [String] {
    var out: [String] = []
    let homePath = canonical(home.path)
    guard let e = FileManager.default.enumerator(at: URL(fileURLWithPath: homePath), includingPropertiesForKeys: sizeKeys, options: [], errorHandler: { _, _ in true }) else { return [] }
    while let f = e.nextObject() as? URL {
        guard let v = values(f) else { continue }
        if v.isDirectory == true {
            let name = f.lastPathComponent
            let rel = f.path.dropFirst(homePath.count + 1)
            if name.hasPrefix(".") || toolFolders.contains(name) || rel == "Library" || rel == "Applications"
                || packageExtensions.contains(f.pathExtension.lowercased()) { e.skipDescendants() }
            continue
        }
        if v.isRegularFile == true, Int64(v.fileSize ?? 0) >= bytes { out.append(f.path) }
    }
    return out
}

/// 크기가 같은 것끼리 묶고, 앞부분을 비교하고, 마지막에 전체 내용을 비교한다.
/// 하드 링크처럼 같은 파일을 가리키는 두 이름은 사본으로 치지 않는다.
func findDuplicates(_ paths: [String]) -> [[String]] {
    var bySize: [Int64: [String]] = [:]
    var inodes = Set<String>()
    for p in paths {
        var st = stat()
        guard lstat(p, &st) == 0, (st.st_mode & S_IFMT) == S_IFREG, st.st_size > 0 else { continue }
        guard inodes.insert("\(st.st_dev)-\(st.st_ino)").inserted else { continue }
        bySize[Int64(st.st_size), default: []].append(p)
    }
    var groups: [[String]] = []
    for (_, same) in bySize where same.count > 1 {
        let byHead = Dictionary(grouping: same) { hash($0, limit: 64 * 1024) ?? UUID().uuidString }
        for (_, h) in byHead where h.count > 1 {
            let byFull = Dictionary(grouping: h) { hash($0, limit: nil) ?? UUID().uuidString }
            groups += byFull.values.filter { $0.count > 1 }.map { $0.sorted() }
        }
    }
    return groups.sorted { $0[0] < $1[0] }
}

private func hash(_ path: String, limit: Int?) -> String? {
    guard let h = FileHandle(forReadingAtPath: path) else { return nil }
    defer { try? h.close() }
    var hasher = SHA256()
    var left = limit ?? Int.max
    while left > 0 {
        let chunk = (try? h.read(upToCount: min(1 << 20, left))) ?? nil
        guard let chunk, !chunk.isEmpty else { break }
        hasher.update(data: chunk)
        left -= chunk.count
    }
    return hasher.finalize().map { String(format: "%02x", $0) }.joined()
}

/// 처음부터 골라 둘 항목. 캐시·로그·개발 도구는 다시 생기는 것이라 안전하고,
/// 설치 파일은 2주가 지나 이미 설치했을 만한 것만 고른다. 휴지통, 직접 골라야 하는 것은 고르지 않는다.
func preselected(_ item: Item, now: Date = Date()) -> Bool {
    switch item.kind {
    case .trash: return false
    case .installer: return (item.modified ?? now) < now.addingTimeInterval(-14 * 86_400)
    default: return !item.kind.category.userPicks
    }
}

/// Xcode 가 있을 때만 simctl 에 묻는다. Xcode 가 없으면 xcrun 이 설치 창을 띄울 수 있어서 부르지 않는다.
func simctlUnavailable() -> [String] {
    guard let dev = run("/usr/bin/xcode-select", ["-p"]), dev.contains(".app/") else { return [] }
    guard let out = run("/usr/bin/xcrun", ["simctl", "list", "devices", "unavailable", "-j"]),
          let json = try? JSONSerialization.jsonObject(with: Data(out.utf8)) as? [String: Any],
          let byRuntime = json["devices"] as? [String: [[String: Any]]] else { return [] }
    return byRuntime.values.flatMap { $0 }.filter { ($0["isAvailable"] as? Bool) == false }.compactMap { $0["udid"] as? String }
}

private func run(_ tool: String, _ args: [String]) -> String? {
    let p = Process(), pipe = Pipe()
    p.executableURL = URL(fileURLWithPath: tool)
    p.arguments = args
    p.standardOutput = pipe
    p.standardError = FileHandle.nullDevice
    do { try p.run() } catch { return nil }
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    p.waitUntilExit()
    return p.terminationStatus == 0 ? String(data: data, encoding: .utf8) : nil
}

// MARK: - 휴지통으로 옮기기

struct CleanReport: Equatable {
    var moved: Int64 = 0
    var count = 0
    var failed: [String] = []
    /// 켜져 있어서 건너뛴 앱 이름
    var running: [String] = []
}

/// 고른 항목을 휴지통으로 옮긴다. 절대 바로 지우지 않는다.
func clean(_ items: [Item], home: String, exclusions: [String],
           trash: (URL) throws -> Void = { try FileManager.default.trashItem(at: $0, resultingItemURL: nil) }) -> CleanReport {
    var r = CleanReport()
    let home = canonical(home), exclusions = exclusions.map(canonical)
    for item in items {
        var isDirectory: ObjCBool = false
        guard item.movable, isSafeToTrash(item.path, kind: item.kind, home: home), !isExcluded(item.path, exclusions),
              FileManager.default.fileExists(atPath: item.path, isDirectory: &isDirectory),
              !((item.kind == .bigFile || item.kind == .duplicate) && isDirectory.boolValue) else { r.failed.append(item.path); continue }
        do {
            try trash(URL(fileURLWithPath: item.path))
            r.moved += item.size
            r.count += 1
        } catch { r.failed.append(item.path) }
    }
    return r
}

/// 중복 묶음마다 사본이 하나는 남아야 한다. 모두 고르면 원본까지 사라지므로 막는다.
func canSelect(_ item: Item, selected: Set<String>, in result: ScanResult) -> Bool {
    guard item.kind == .duplicate, let g = item.group else { return item.movable }
    let group = result.items.filter { $0.kind == .duplicate && $0.group == g }
    return group.filter { $0.path != item.path && !selected.contains($0.path) }.count >= 1
}

// MARK: - 청소할 때인지

enum DueReason: Equatable { case piledUp, lowDisk, longTime }

let lowDiskFraction = 0.10
let staleDays = 30.0
/// 한 달이 지났어도 이만큼은 쌓여야 알린다.
let staleMinimum: Int64 = 500_000_000

/// 정리할 공간이 기준을 넘거나, 남은 공간이 10% 아래이거나, 마지막 청소 후 30일이 지나고 뭔가 쌓였을 때.
/// lastClean 이 없으면 처음 켠 날부터 센다.
func dueReasons(reclaimable: Int64, free: Int64, total: Int64, lastClean: Date?, firstRun: Date, now: Date, threshold: Int64) -> [DueReason] {
    var r: [DueReason] = []
    if reclaimable >= threshold { r.append(.piledUp) }
    if total > 0, Double(free) / Double(total) < lowDiskFraction { r.append(.lowDisk) }
    let since = lastClean ?? firstRun
    if now.timeIntervalSince(since) > staleDays * 86_400, reclaimable >= staleMinimum { r.append(.longTime) }
    return r
}

// MARK: - 언제 스캔할지

enum Every: String, CaseIterable, Identifiable {
    case daily, weekly, monthly
    var id: String { rawValue }
    var name: String {
        switch self {
        case .daily: return T("매일", "Every day")
        case .weekly: return T("매주", "Every week")
        case .monthly: return T("매달 1일", "Monthly (1st)")
        }
    }
}

struct Schedule: Equatable {
    var every: Every = .weekly
    /// 1 = 일요일 … 7 = 토요일
    var weekday = 1
    var hour = 22
    var minute = 0

    func next(after date: Date, calendar cal: Calendar = .current) -> Date {
        var c = DateComponents(hour: hour, minute: minute, second: 0)
        switch every {
        case .daily: break
        case .weekly: c.weekday = weekday
        case .monthly: c.day = 1
        }
        return cal.nextDate(after: date, matching: c, matchingPolicy: .nextTime) ?? date.addingTimeInterval(86_400)
    }
}

/// 배터리로 돌고 20% 아래면 스캔을 미룬다.
func shouldPostpone(battery: Int?, charging: Bool) -> Bool {
    guard let b = battery, !charging else { return false }
    return b < 20
}

// MARK: - 디스크

struct Disk: Equatable { var free: Int64 = 0; var total: Int64 = 0 }

func readDisk(_ url: URL = URL(fileURLWithPath: NSHomeDirectory())) -> Disk {
    let v = try? url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeTotalCapacityKey])
    return Disk(free: v?.volumeAvailableCapacityForImportantUsage ?? 0, total: Int64(v?.volumeTotalCapacity ?? 0))
}

// MARK: - 용량 지도

/// 폴더 하나와 그 안의 크기. 한 번 훑을 때 depth 단계까지만 나누고, 더 깊은 곳은 눌렀을 때 다시 훑는다.
final class MapNode: Identifiable {
    let path: String
    let isDirectory: Bool
    var size: Int64 = 0
    var children: [String: MapNode] = [:]
    /// 이 단계에서 멈춰서 안쪽은 아직 나누지 않았다.
    var cut = false
    init(path: String, isDirectory: Bool) { self.path = path; self.isDirectory = isDirectory }
    var id: String { path }
    var name: String { (path as NSString).lastPathComponent }
    var sorted: [MapNode] { children.values.sorted { $0.size > $1.size } }
}

func buildMap(_ root: URL, depth: Int = 3) -> MapNode {
    let rootPath = canonical(root.path)
    let node = MapNode(path: rootPath, isDirectory: true)
    guard let e = FileManager.default.enumerator(at: URL(fileURLWithPath: rootPath), includingPropertiesForKeys: sizeKeys, options: [], errorHandler: { _, _ in true }) else { return node }
    while let f = e.nextObject() as? URL {
        guard let v = values(f), v.isDirectory != true, v.isSymbolicLink != true else { continue }
        let s = Int64(v.totalFileAllocatedSize ?? v.fileAllocatedSize ?? 0)
        guard s > 0 else { continue }
        let path = f.path.hasPrefix(rootPath + "/") ? f.path : canonical(f.path)
        let comps = path.dropFirst(rootPath.count + 1).split(separator: "/")
        node.size += s
        var cur = node, curPath = rootPath
        for (i, c) in comps.prefix(depth).enumerated() {
            curPath += "/" + c
            let last = i == comps.count - 1
            let next = cur.children[String(c)] ?? MapNode(path: curPath, isDirectory: !last)
            cur.children[String(c)] = next
            next.size += s
            if i == depth - 1 && !last { next.cut = true }
            cur = next
        }
    }
    return node
}

/// 크기에 비례하는 사각형들로 나눈다(squarified treemap). 결과는 sizes 와 같은 순서.
func squarify(_ sizes: [Double], in rect: CGRect) -> [CGRect] {
    let total = sizes.reduce(0, +)
    guard total > 0, rect.width > 0, rect.height > 0 else { return sizes.map { _ in .zero } }
    let scale = Double(rect.width * rect.height) / total
    let order = sizes.indices.sorted { sizes[$0] > sizes[$1] }
    var out = [CGRect](repeating: .zero, count: sizes.count)
    var free = rect
    var row: [Int] = []

    func worst(_ r: [Int], _ side: Double) -> Double {
        let areas = r.map { sizes[$0] * scale }
        let s = areas.reduce(0, +)
        guard s > 0, let mx = areas.max(), let mn = areas.min(), mn > 0 else { return .infinity }
        return max(side * side * mx / (s * s), (s * s) / (side * side * mn))
    }
    func layout(_ r: [Int]) {
        let area = r.reduce(0) { $0 + sizes[$1] * scale }
        if free.width >= free.height {
            let w = CGFloat(area / Double(free.height))
            var y = free.minY
            for i in r {
                let h = CGFloat(sizes[i] * scale) / max(w, 0.0001)
                out[i] = CGRect(x: free.minX, y: y, width: w, height: h)
                y += h
            }
            free = CGRect(x: free.minX + w, y: free.minY, width: max(free.width - w, 0), height: free.height)
        } else {
            let h = CGFloat(area / Double(free.width))
            var x = free.minX
            for i in r {
                let w = CGFloat(sizes[i] * scale) / max(h, 0.0001)
                out[i] = CGRect(x: x, y: free.minY, width: w, height: h)
                x += w
            }
            free = CGRect(x: free.minX, y: free.minY + h, width: free.width, height: max(free.height - h, 0))
        }
    }
    for i in order where sizes[i] > 0 {
        let side = Double(min(free.width, free.height))
        if row.isEmpty || worst(row + [i], side) <= worst(row, side) { row.append(i) }
        else { layout(row); row = [i] }
    }
    if !row.isEmpty { layout(row) }
    return out
}
