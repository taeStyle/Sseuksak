// ./test.sh 로 돌린다. 화면 없이 Core.swift 의 찾기, 휴지통 옮기기, 청소할 때 판단을 임시 폴더로 본다.
// REAL_TRASH=1 ./test.sh 로 돌리면 임시 폴더의 시험 파일 하나를 진짜 휴지통으로 옮겨 보고 다시 꺼낸다.
import Foundation

@main enum Tests {
    nonisolated(unsafe) static var failed = 0
    static func check(_ ok: Bool, _ what: String) { print(ok ? "ok  " : "FAIL", what); if !ok { failed += 1 } }

    static let fm = FileManager.default

    static func write(_ url: URL, bytes: Int, age days: Double? = nil, now: Date = Date()) {
        try? fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        fm.createFile(atPath: url.path, contents: Data(repeating: 7, count: bytes))
        if let days { try? fm.setAttributes([.modificationDate: now.addingTimeInterval(-days * 86_400)], ofItemAtPath: url.path) }
    }

    /// 실제 크기는 블록 단위로 잡히므로 대략 맞는지만 본다.
    static func about(_ size: Int64, _ bytes: Int) -> Bool { size >= Int64(bytes) && size < Int64(bytes) + 64 * 1024 }

    /// 시험용 찾기. Spotlight 대신 직접 훑고, 앱은 임시 홈의 Applications 에서만 찾는다.
    static func testScanner(_ home: URL, now: Date, sims: [String] = []) -> Scanner {
        var s = Scanner(home: home, now: now, unavailableSimulators: { sims })
        s.findFiles = { _, _ in nil }
        s.lastUsed = { _ in nil }
        s.appFolders = [home.appendingPathComponent("Applications")]
        s.bigMin = 3_000_000
        return s
    }

    static func put(_ url: URL, _ data: Data, created: Date? = nil, age days: Double? = nil, now: Date = Date()) {
        try? fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        fm.createFile(atPath: url.path, contents: data)
        if let created { try? fm.setAttributes([.creationDate: created], ofItemAtPath: url.path) }
        if let days { try? fm.setAttributes([.modificationDate: now.addingTimeInterval(-days * 86_400)], ofItemAtPath: url.path) }
    }

    static func main() {
        Lang.forced = .ko

        // 글자
        check(sizeText(0) == "0KB", "0 바이트")
        check(sizeText(410_000_000) == "410MB", "410MB")
        check(sizeText(17_700_000_000) == "17.7GB", "17.7GB")
        check(sizeText(999_700_000) == "1.0GB", "999.7MB 는 1.0GB 로 올린다")
        check(sizeText(494_000_000_000) == "494GB", "100GB 넘으면 소수점 없이")
        var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "Asia/Seoul")!
        let sunNight = cal.date(from: DateComponents(year: 2026, month: 12, day: 6, hour: 21, minute: 41))! // 일요일
        let threeAM = cal.date(from: DateComponents(year: 2026, month: 12, day: 6, hour: 3))!
        let nextSun = cal.date(from: DateComponents(year: 2026, month: 12, day: 13, hour: 22))!
        check(whenText(threeAM, now: sunNight, calendar: cal) == "오늘 오전 3:00", "오늘 오전 3:00")
        check(whenText(nextSun, now: sunNight.addingTimeInterval(86_400), calendar: cal) == "일요일 밤 10:00", "일요일 밤 10:00")
        check(whenText(nextSun, now: sunNight, calendar: cal) == "12월 13일 밤 10:00", "일주일 뒤는 날짜로")
        Lang.forced = .en
        check(whenText(threeAM, now: sunNight, calendar: cal) == "Today 3:00 AM", "영어 시각")
        check(Category.dev.name == "Developer tools", "영어 분류 이름")
        Lang.forced = .ko

        // 다음 스캔: 기본은 매주 일요일 밤 10시
        let s = Schedule()
        check(s.next(after: sunNight, calendar: cal) == cal.date(from: DateComponents(year: 2026, month: 12, day: 6, hour: 22)), "일요일 21:41 다음은 같은 날 22:00")
        check(s.next(after: cal.date(from: DateComponents(year: 2026, month: 12, day: 6, hour: 22, minute: 1))!, calendar: cal) == nextSun, "22:01 다음은 다음 주 일요일")
        check(Schedule(every: .daily, hour: 3).next(after: sunNight, calendar: cal) == cal.date(from: DateComponents(year: 2026, month: 12, day: 7, hour: 3)), "매일 새벽 3시")
        check(Schedule(every: .monthly, hour: 9).next(after: sunNight, calendar: cal) == cal.date(from: DateComponents(year: 2027, month: 1, day: 1, hour: 9)), "매달 1일")
        check(shouldPostpone(battery: 15, charging: false), "배터리 15% 면 미룬다")
        check(!shouldPostpone(battery: 15, charging: true), "충전 중이면 미루지 않는다")
        check(!shouldPostpone(battery: nil, charging: false), "배터리 없는 맥은 미루지 않는다")

        // 청소할 때인지
        let now = Date()
        let GB: Int64 = 1_000_000_000
        func due(_ r: Int64, free: Int64 = 200 * GB, last: Date? = now) -> [DueReason] {
            dueReasons(reclaimable: r, free: free, total: 500 * GB, lastClean: last, firstRun: now, now: now, threshold: 5 * GB)
        }
        check(due(4 * GB).isEmpty, "4GB 는 아직")
        check(due(5 * GB) == [.piledUp], "5GB 넘으면 청소할 때")
        check(due(1 * GB, free: 40 * GB) == [.lowDisk], "남은 공간 8% 면 청소할 때")
        check(due(1 * GB, last: now.addingTimeInterval(-31 * 86_400)) == [.longTime], "31일 지나고 1GB 쌓이면 청소할 때")
        check(due(100_000_000, last: now.addingTimeInterval(-31 * 86_400)).isEmpty, "31일 지나도 쌓인 게 거의 없으면 아직")
        check(due(1 * GB, last: now.addingTimeInterval(-29 * 86_400)).isEmpty, "29일은 아직")
        check(dueReasons(reclaimable: GB, free: 200 * GB, total: 500 * GB, lastClean: nil, firstRun: now.addingTimeInterval(-40 * 86_400), now: now, threshold: 5 * GB) == [.longTime], "청소한 적 없으면 처음 켠 날부터")

        // 안전 확인
        let h = "/Users/u"
        check(isSafeToTrash("/Users/u/Library/Caches/com.x", kind: .cache, home: h), "캐시 안쪽은 된다")
        check(!isSafeToTrash("/Users/u/Library/Caches", kind: .cache, home: h), "캐시 폴더 자체는 안 된다")
        check(!isSafeToTrash("/Users/u/Library/Preferences/x.plist", kind: .cache, home: h), "허용하지 않은 곳은 안 된다")
        check(!isSafeToTrash("/System/Library/Caches/x", kind: .cache, home: h), "시스템 경로는 안 된다")
        check(!isSafeToTrash("/Library/Caches/x", kind: .cache, home: h), "/Library 는 안 된다")
        check(!isSafeToTrash("/Users/u/Library/Caches/../Preferences/x", kind: .cache, home: h), "../ 로 빠져나가기는 안 된다")
        check(!isSafeToTrash("/Users/u/.Trash/x", kind: .cache, home: h), "휴지통 안은 안 된다")
        check(!isSafeToTrash("/Library/Caches/x", kind: .cache, home: "/"), "홈이 / 면 안 된다")
        check(isSafeToTrash("/Users/u/Downloads/a.dmg", kind: .installer, home: h), "다운로드의 설치 파일은 된다")
        check(isSafeToTrash("/Applications/Foo.app", kind: .app, home: h) && isSafeToTrash("/Users/u/Applications/Tools/Foo.app", kind: .app, home: h), "앱은 Applications 의 .app")
        check(!isSafeToTrash("/System/Applications/Mail.app", kind: .app, home: h) && !isSafeToTrash("/Applications/a/b/c.app", kind: .app, home: h)
              && !isSafeToTrash("/Applications/Foo.app/Contents", kind: .app, home: h) && !isSafeToTrash("/Applications", kind: .app, home: h), "앱이 아닌 것, 너무 깊은 것은 안 된다")
        check(isSafeToTrash("/Users/u/Library/Preferences/com.x.plist", kind: .leftover, home: h) && !isSafeToTrash("/Users/u/Library/Preferences", kind: .leftover, home: h), "남은 파일")
        check(isSafeToTrash("/Users/u/Documents/a.mov", kind: .bigFile, home: h) && !isSafeToTrash("/Users/u/Library/a.mov", kind: .bigFile, home: h)
              && !isSafeToTrash("/Users/u/Dev/node_modules/a", kind: .duplicate, home: h), "큰 파일·중복은 사용자 파일만")
        check(isExcluded("/a/b/c", ["/a/b"]) && isExcluded("/a/b", ["/a/b/c/"]) && !isExcluded("/a/bc", ["/a/b"]), "제외 목록")

        // 임시 폴더로 찾기
        let home = fm.temporaryDirectory.appendingPathComponent("sseuksak-test-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: home) }
        let L = home.appendingPathComponent("Library")
        write(L.appendingPathComponent("Caches/com.example.app/a.bin"), bytes: 300_000)
        write(L.appendingPathComponent("Caches/com.example.app/sub/b.bin"), bytes: 200_000)
        write(L.appendingPathComponent("Caches/com.other/c.bin"), bytes: 100_000)
        write(L.appendingPathComponent("Caches/com.apple.bird/skip.bin"), bytes: 100_000)
        write(L.appendingPathComponent("Caches/Homebrew/downloads/x.tar.gz"), bytes: 400_000)
        write(L.appendingPathComponent("Logs/old.log"), bytes: 50_000, age: 10, now: now)
        write(L.appendingPathComponent("Logs/App/old2.log"), bytes: 50_000, age: 30, now: now)
        write(L.appendingPathComponent("Logs/new.log"), bytes: 50_000, age: 1, now: now)
        write(home.appendingPathComponent(".Trash/gone.txt"), bytes: 70_000)
        write(L.appendingPathComponent("Developer/Xcode/DerivedData/Proj-abc/Build/x.o"), bytes: 600_000)
        write(L.appendingPathComponent("Developer/CoreSimulator/Devices/DEAD-1/data/x"), bytes: 250_000)
        write(L.appendingPathComponent("Developer/CoreSimulator/Devices/LIVE-2/data/x"), bytes: 250_000)
        write(home.appendingPathComponent(".npm/_cacache/content/x"), bytes: 150_000)
        write(home.appendingPathComponent("Downloads/Old.dmg"), bytes: 500_000, age: 20, now: now)
        write(home.appendingPathComponent("Downloads/New.PKG"), bytes: 80_000, age: 1, now: now)
        write(home.appendingPathComponent("Downloads/photo.jpg"), bytes: 80_000)
        try? fm.createSymbolicLink(at: L.appendingPathComponent("Caches/com.other/link"), withDestinationURL: home.appendingPathComponent("Downloads"))


        // 2단계 시험 자료: 아이폰 백업, 첨부, 앱과 남은 파일, 중복, 큰 파일
        let backup = L.appendingPathComponent("Application Support/MobileSync/Backup/ABC123")
        write(backup.appendingPathComponent("data/x"), bytes: 400_000)
        (["Device Name": "시험 아이폰", "Last Backup Date": now.addingTimeInterval(-800 * 86_400)] as NSDictionary).write(to: backup.appendingPathComponent("Info.plist"), atomically: true)
        write(L.appendingPathComponent("Messages/Attachments/aa/01/old.heic"), bytes: 2_000_000, age: 400, now: now)
        write(L.appendingPathComponent("Messages/Attachments/aa/02/new.heic"), bytes: 2_000_000, age: 10, now: now)
        func makeApp(_ rel: String, id: String, age: Double) {
            let app = home.appendingPathComponent(rel)
            write(app.appendingPathComponent("Contents/MacOS/bin"), bytes: 300_000)
            let name = ((rel as NSString).lastPathComponent as NSString).deletingPathExtension
            (["CFBundleIdentifier": id, "CFBundleName": name] as NSDictionary).write(to: app.appendingPathComponent("Contents/Info.plist"), atomically: true)
            try? fm.setAttributes([.modificationDate: now.addingTimeInterval(-age * 86_400)], ofItemAtPath: app.path)
        }
        makeApp("Applications/Old.app", id: "com.example.old", age: 200)
        makeApp("Applications/New.app", id: "com.example.new", age: 3)
        makeApp("Applications/Tools/Nested.app", id: "com.example.nested", age: 300)
        makeApp("Applications/Builtin.app", id: "com.apple.builtin", age: 300)
        write(L.appendingPathComponent("Application Support/com.example.old/db"), bytes: 100_000)
        write(L.appendingPathComponent("Application Support/Old/stuff"), bytes: 50_000)
        write(L.appendingPathComponent("Preferences/com.example.old.plist"), bytes: 4_000)
        write(L.appendingPathComponent("LaunchAgents/com.example.old.helper.plist"), bytes: 1_000)
        write(L.appendingPathComponent("Containers/com.example.old/Data/x"), bytes: 10_000)
        write(L.appendingPathComponent("Application Support/com.example.new/db"), bytes: 100_000)
        let blob = Data((0..<1_500_000).map { UInt8(truncatingIfNeeded: $0 &* 31 &+ $0 / 7) })
        put(home.appendingPathComponent("Documents/a.bin"), blob, created: now.addingTimeInterval(-900))
        put(home.appendingPathComponent("Pictures/a copy.bin"), blob, created: now.addingTimeInterval(-100))
        var head = blob; head[0] ^= 0xFF
        put(home.appendingPathComponent("Desktop/b.bin"), head)
        var tail = blob; tail[tail.count - 1] ^= 0xFF
        put(home.appendingPathComponent("Desktop/c.bin"), tail)
        put(home.appendingPathComponent("Dev/proj/node_modules/x/a.bin"), blob)
        put(home.appendingPathComponent("Pictures/Photos.photoslibrary/originals/a.bin"), blob)
        try? fm.linkItem(at: home.appendingPathComponent("Documents/a.bin"), to: home.appendingPathComponent("Documents/hard.bin"))
        put(home.appendingPathComponent("Movies/old.mov"), Data(repeating: 1, count: 3_500_000), age: 400, now: now)
        put(home.appendingPathComponent("Movies/new.mov"), Data(repeating: 2, count: 3_500_000), age: 10, now: now)

        var scanner = testScanner(home, now: now, sims: ["DEAD-1", "MISSING-3"])
        var r = scanner.scan()
        func one(_ name: String) -> Item? { r.items.first { $0.name == name } }
        check(r.items(.system).filter { $0.kind == .cache }.map(\.name).sorted() == ["com.example.app", "com.other"], "캐시는 앱 폴더별로, 건너뛸 것은 빼고")
        check(about(one("com.example.app")?.size ?? 0, 500_000), "하위 폴더까지 더한 크기")
        check(about(one("com.other")?.size ?? 0, 100_000), "바로가기는 따라가지 않는다")
        check(r.items.filter { $0.kind == .log }.map(\.name).sorted() == ["old.log", "old2.log"], "7일 넘은 로그만")
        check(one("gone.txt")?.kind == .trash && one("gone.txt")?.movable == false, "휴지통은 세기만 하고 옮기지 않는다")
        check(one("Proj-abc")?.kind == .derivedData, "DerivedData")
        check(r.items.filter { $0.kind == .simulator }.map(\.name) == ["DEAD-1"], "쓸 수 없는 시뮬레이터만")
        check(r.items.first { $0.kind == .npm }?.path.hasSuffix("_cacache") == true && r.items.first { $0.kind == .homebrew }?.path.hasSuffix("Caches/Homebrew") == true, "npm·Homebrew 캐시")
        check(r.items(.installers).map(\.name).sorted() == ["New.PKG", "Old.dmg"], "다운로드의 .dmg·.pkg 만")
        check(about(r.total(.dev), 600_000 + 250_000 + 150_000 + 400_000), "개발 도구 합계")
        check(r.items == r.items.sorted { $0.size > $1.size }, "큰 순서")
        check(preselected(one("Old.dmg")!, now: now) && !preselected(one("New.PKG")!, now: now), "2주 넘은 설치 파일만 미리 고른다")
        check(preselected(one("com.other")!, now: now) && !preselected(one("gone.txt")!, now: now), "캐시는 고르고 휴지통은 안 고른다")


        // 아이폰
        let backupItem = r.items.first { $0.kind == .iosBackup }
        check(backupItem?.name == "시험 아이폰" && backupItem?.info?.contains("800일 전") == true, "아이폰 백업은 기기 이름과 날짜로")
        check(r.items.filter { $0.kind == .attachment }.map(\.name) == ["old.heic"], "1년 넘은 메시지 첨부만")
        check(!preselected(backupItem!, now: now), "아이폰 백업은 미리 고르지 않는다")

        // 앱과 남은 파일
        check(r.apps.map(\.name).sorted() == ["Nested", "New", "Old"], "앱 찾기: 폴더 안의 앱까지, 맥에 딸린 애플 앱은 빼고")
        check(r.unusedApps.map(\.name).sorted() == ["Nested", "Old"], "180일 넘게 안 쓴 앱")
        let oldApp = r.apps.first { $0.name == "Old" }!, newApp = r.apps.first { $0.name == "New" }!
        let rel = { (i: Item) in String(i.path.dropFirst(canonical(L.path).count + 1)) }
        check(Set(r.leftovers(of: oldApp).map(rel)) == ["Application Support/com.example.old", "Application Support/Old", "Preferences/com.example.old.plist",
                                                        "LaunchAgents/com.example.old.helper.plist", "Containers/com.example.old"], "남은 파일: 번들 ID·이름·보관함")
        check(r.leftovers(of: newApp).count == 1 && r.leftovers(of: newApp).allSatisfy { !$0.counted }, "최근에 쓴 앱의 남은 파일은 합계에 넣지 않는다")
        check(r.total(.apps) == r.items(.apps).filter { $0.group == oldApp.path || $0.name == "Nested" || $0.group?.hasSuffix("Nested.app") == true }.reduce(0) { $0 + $1.size }, "앱 합계는 안 쓴 앱만")
        check(!preselected(oldApp, now: now), "앱은 미리 고르지 않는다")
        var runScanner = testScanner(home, now: now)
        runScanner.isRunning = { $0 == "com.example.old" }
        check(runScanner.scan().unusedApps.map(\.name) == ["Nested"], "켜져 있는 앱은 안 쓴 앱으로 치지 않는다")

        // 중복
        let groups = r.duplicateGroups
        check(groups.count == 1 && groups[0].count == 2, "똑같은 파일만 중복으로 (앞·뒤가 다른 것, 개발 폴더, 사진 보관함, 하드 링크는 빼고)")
        if let g = groups.first {
            check(!g[0].counted && g[0].path.contains("/Documents/") && g[1].counted && g[1].path.hasSuffix("Pictures/a copy.bin"), "먼저 만든 것을 원본으로 남긴다")
            check(canSelect(g[1], selected: [], in: r) && !canSelect(g[0], selected: [g[1].path], in: r), "사본은 하나는 꼭 남는다")
            check(about(r.total(.duplicates), 1_500_000), "중복 합계는 사본만")
        }

        // 큰 파일
        check(r.items(.bigFiles).map(\.name) == ["old.mov"], "1년 넘게 안 연 큰 파일만")
        check(r.junkTotal == r.total(.system) + r.total(.dev) + r.total(.installers), "청소할 때인지는 저절로 쌓이는 것만 본다")
        check(isUserFile(canonical(home.path) + "/Documents/x", home: canonical(home.path)) && !isUserFile(canonical(home.path) + "/Library/x", home: canonical(home.path))
              && !isUserFile(canonical(home.path) + "/a/.git/x", home: canonical(home.path)) && !isUserFile(canonical(home.path) + "/P/x.photoslibrary/y", home: canonical(home.path)), "사용자 파일 구분")

        check(r.trashReadable, "읽을 수 있는 휴지통")
        let locked = home.appendingPathComponent(".Trash")
        chmod(locked.path, 0)
        check(!scanner.scan().trashReadable, "휴지통을 못 읽으면 알아챈다")
        chmod(locked.path, 0o755)
        check(testScanner(home.appendingPathComponent("NoSuchHome"), now: now).scan().trashReadable, "휴지통이 없으면 권한 문제가 아니다")

        // 제외 목록
        scanner.exclusions = [L.appendingPathComponent("Caches/com.other").path, home.appendingPathComponent("Downloads").path]
        r = scanner.scan()
        check(one("com.other") == nil && r.items(.installers).isEmpty && one("com.example.app") != nil, "제외한 곳은 찾지 않는다")

        // 휴지통으로 옮기기 (시험용 휴지통 폴더)
        r = testScanner(home, now: now).scan()
        let fakeTrash = home.appendingPathComponent("FakeTrash")
        try? fm.createDirectory(at: fakeTrash, withIntermediateDirectories: true)
        let moveToFake: (URL) throws -> Void = { try fm.moveItem(at: $0, to: fakeTrash.appendingPathComponent(UUID().uuidString.prefix(6) + "-" + $0.lastPathComponent)) }
        let pick = [one("com.example.app")!, one("Old.dmg")!, one("gone.txt")!,
                    Item(path: "/System/Library/x", size: 1, kind: .cache),
                    Item(path: L.appendingPathComponent("Preferences/p.plist").path, size: 1, kind: .cache)]
        let rep = clean(pick, home: home.path, exclusions: [], trash: moveToFake)
        check(rep.count == 2 && rep.failed.count == 3, "안전한 두 개만 옮기고 휴지통·시스템·허용 밖은 거절")
        check(about(rep.moved, 1_000_000), "옮긴 크기를 더한다")
        check(!fm.fileExists(atPath: pick[0].path) && ((try? fm.contentsOfDirectory(atPath: fakeTrash.path)) ?? []).contains { $0.hasSuffix("-com.example.app") }, "캐시가 휴지통으로 갔다")
        check(fm.fileExists(atPath: home.appendingPathComponent(".Trash/gone.txt").path), "휴지통 안의 것은 그대로")
        let rep2 = clean([one("com.other")!], home: home.path, exclusions: [one("com.other")!.path], trash: moveToFake)
        check(rep2.count == 0 && fm.fileExists(atPath: one("com.other")!.path), "제외한 것은 옮기지 않는다")

        // 앱과 남은 파일, 중복 옮기기
        let app = r.apps.first { $0.name == "Old" }!
        let appRep = clean([app] + r.leftovers(of: app), home: home.path, exclusions: [], trash: moveToFake)
        check(appRep.count == 6 && appRep.failed.isEmpty && !fm.fileExists(atPath: app.path), "앱과 남은 파일 다섯 개를 옮겼다")
        let dirAsCopy = Item(path: canonical(home.path) + "/Documents", size: 1, kind: .duplicate)
        check(clean([dirAsCopy], home: home.path, exclusions: [], trash: moveToFake).count == 0, "폴더는 중복으로 옮기지 않는다")

        // 용량 지도
        let map = buildMap(home, depth: 2)
        check(map.size > 0 && map.size == map.children.values.reduce(0) { $0 + $1.size }, "지도: 안쪽을 더하면 전체")
        check(map.children["Library"]?.children["Caches"]?.cut == true && map.children["Library"]?.cut == false && map.children["Movies"]?.children["new.mov"]?.isDirectory == false, "지도: 깊은 곳은 나중에, 파일은 파일로")
        let sizes: [Double] = [6, 6, 4, 3, 2, 2, 1]
        let rects = squarify(sizes, in: CGRect(x: 0, y: 0, width: 600, height: 400))
        let bounds = CGRect(x: -0.01, y: -0.01, width: 600.02, height: 400.02)
        check(zip(sizes, rects).allSatisfy { abs(Double($1.width * $1.height) - $0 / 24 * 240_000) < 1 && bounds.contains($1) }, "지도: 크기에 비례한 사각형")

        // 진짜 휴지통 (REAL_TRASH=1 일 때만)
        if ProcessInfo.processInfo.environment["REAL_TRASH"] == "1" {
            let realHome = home.appendingPathComponent("RealHome")
            let file = realHome.appendingPathComponent("Downloads/sseuksak-trash-test-\(UUID().uuidString.prefix(8)).dmg")
            write(file, bytes: 120_000)
            let item = testScanner(realHome, now: Date()).scan().items.first { $0.path == canonical(file.path) }
            var landed: URL?
            let rr = clean(item.map { [$0] } ?? [], home: realHome.path, exclusions: []) { url in
                var out: NSURL?
                try fm.trashItem(at: url, resultingItemURL: &out)
                landed = out as URL?
            }
            check(rr.count == 1 && !fm.fileExists(atPath: file.path), "진짜 휴지통으로 옮겼다")
            check(landed.map { fm.fileExists(atPath: $0.path) && $0.path.contains("/.Trash/") } ?? false, "휴지통에 있다: \(landed?.path ?? "-")")
            // 시험 파일만 다시 꺼내서 임시 폴더와 함께 치운다
            if let landed { try? fm.moveItem(at: landed, to: file) }
            check(fm.fileExists(atPath: file.path), "휴지통에서 되돌릴 수 있다")
        }

        // 이 맥의 디스크
        let d = readDisk()
        check(d.total > 10 * GB && d.free > 0 && d.free < d.total, "디스크 읽기 \(sizeText(d.free)) / \(sizeText(d.total))")

        print(failed == 0 ? "\nall passed" : "\n\(failed) failed")
        exit(failed == 0 ? 0 : 1)
    }
}
