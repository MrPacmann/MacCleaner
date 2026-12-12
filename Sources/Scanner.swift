import Foundation
import AppKit
import CryptoKit
import UniformTypeIdentifiers
import SQLite3

struct ScanResult {
    var items: [CleanItem]
    var denied: Bool
}

/// Мета папки верхнего уровня для инкрементального сканирования:
/// если mtime папки не изменился — переиспользуем сохранённые результаты
/// вместо повторного обхода всего поддерева.
struct FolderMeta: Codable {
    /// mtime папки в секундах (Double: JSON не хранит доли секунд Date)
    var mtime: TimeInterval
    var size: UInt64
    var byCategory: [FileCategory: UInt64]
    /// Файлы ≥ 2 МБ (детализация категорий, дубликаты, большие файлы)
    var large: [LargeFile]
    /// Вклад в карту диска (ключи глубины 2–3 от домашней)
    var folderSizes: [String: UInt64]
}

struct DeepScanResult: Codable {
    var byCategory: [FileCategory: UInt64]
    var large: [LargeFile]
    var dupeCandidates: [LargeFile]
    var topByCategory: [FileCategory: [LargeFile]]
    /// Самые тяжёлые папки (агрегировано по директориям глубиной 2–3)
    var topFolders: [LargeFile]
    /// Размеры папок глубиной 1 от домашней (корень карты диска)
    var topLevel: [String: UInt64]
    /// Размеры папок глубиной 2–3 (детализация карты диска)
    var folderSizes: [String: UInt64]
    /// Мета папок верхнего уровня для инкрементального пересканирования.
    /// Опционально: у кэша от старых версий приложения этого ключа нет.
    var folderMeta: [String: FolderMeta]? = nil
}

enum ScanError: LocalizedError {
    case unknownCategory
    var errorDescription: String? {
        switch self { case .unknownCategory: return "Неизвестная категория" }
    }
}

enum Scanner {
    static let home = FileManager.default.homeDirectoryForCurrentUser.path
    static let trashDir = home + "/.Trash"

    /// Флаг отмены для длинных обходов. Task.detached не наследует отмену
    /// родительской задачи, поэтому флаг передаём явно.
    final class CancelFlag: @unchecked Sendable {
        private let lock = NSLock()
        private var _cancelled = false
        var cancelled: Bool { lock.lock(); defer { lock.unlock() }; return _cancelled }
        func cancel() { lock.lock(); _cancelled = true; lock.unlock() }
    }

    // MARK: - Категории мусора (как в первой версии)

    static func scan(id: String) async throws -> ScanResult {
        switch id {
        case "caches":
            return ScanResult(items: await scanChildren(of: home + "/Library/Caches", note: nil), denied: false)
        case "logs":
            return ScanResult(items: await scanChildren(of: home + "/Library/Logs", note: nil), denied: false)
        case "xcode":
            // Полный набор тяжёлых мест разработчика: DerivedData, кэши и сами
            // симуляторы, символы подключённых устройств — всё пересоздаётся Xcode
            let dirs: [(String, String)] = [
                (home + "/Library/Developer/Xcode/DerivedData",
                 "DerivedData — пересоздаётся при сборке"),
                (home + "/Library/Developer/CoreSimulator/Caches",
                 "Кэш симулятора"),
                (home + "/Library/Developer/CoreSimulator/Devices",
                 "Симуляторы — пересоздаются в Xcode → Devices and Simulators"),
                (home + "/Library/Developer/Xcode/iOS DeviceSupport",
                 "Символы устройств — перекачаются при подключении"),
                (home + "/Library/Developer/Xcode/watchOS DeviceSupport",
                 "Символы устройств — перекачаются при подключении"),
            ]
            var all: [CleanItem] = []
            for (path, note) in dirs {
                all += await scanChildren(of: path, note: note)
            }
            return ScanResult(items: all.sorted { $0.size > $1.size }, denied: false)
        case "pkgman":
            return ScanResult(items: await scanPackageCaches(), denied: false)
        case "node_modules":
            return ScanResult(items: await scanNodeModules(), denied: false)
        case "downloads":
            return ScanResult(items: await scanOldDownloads(), denied: false)
        case "trash":
            return await scanTrash()
        case "mobilesync":
            return ScanResult(items: await scanMobileBackups(), denied: false)
        case "mail":
            return await scanMailAttachments()
        case "projjunk":
            return ScanResult(items: await scanProjectJunk(), denied: false)
        case "docker":
            return ScanResult(items: await scanDockerData(), denied: false)
        case "crashlogs":
            return ScanResult(items: await scanChildren(of: home + "/Library/Logs/DiagnosticReports",
                                                        note: nil, minSize: 4 * 1024), denied: false)
        case "partial":
            return ScanResult(items: await scanPartialDownloads(), denied: false)
        case "plist":
            return ScanResult(items: await scanBrokenPlists(), denied: false)
        case "privacy":
            return ScanResult(items: await scanPrivacy(), denied: false)
        case "steam":
            return ScanResult(items: await scanSteam(), denied: false)
        default:
            throw ScanError.unknownCategory
        }
    }

    /// Бэкапы iPhone/iPad: ~/Library/Application Support/MobileSync/Backup/*
    static func scanMobileBackups() async -> [CleanItem] {
        let root = home + "/Library/Application Support/MobileSync/Backup"
        let keys: [URLResourceKey] = [.isDirectoryKey, .contentModificationDateKey]
        guard let urls = try? FileManager.default.contentsOfDirectory(
            at: URL(fileURLWithPath: root), includingPropertiesForKeys: keys,
            options: [.skipsHiddenFiles]) else { return [] }
        var items: [CleanItem] = []
        for url in urls {
            guard let vals = try? url.resourceValues(forKeys: Set(keys)),
                  vals.isDirectory == true else { continue }
            let p = url.path
            let size = await duSizeCached(p, mtime: vals.contentModificationDate)
            if size < 64 * 1024 { continue }
            // Имя устройства и дата — из Info.plist внутри бэкапа
            var device: String? = nil
            var mtime: Date? = nil
            if let plist = NSDictionary(contentsOfFile: (p as NSString).appendingPathComponent("Info.plist")) {
                device = plist["Device Name"] as? String
                mtime = plist["Last Backup Date"] as? Date
            }
            if mtime == nil { mtime = vals.contentModificationDate }
            items.append(CleanItem(path: p,
                                   name: device ?? "Бэкап \(url.lastPathComponent.prefix(8))…",
                                   size: size, mtime: mtime, isDir: true,
                                   note: L10n.shared.t("backups.note")))
        }
        return items.sorted { $0.size > $1.size }
    }

    static func scanChildren(of root: String, note: String?, minSize: UInt64 = 64 * 1024) async -> [CleanItem] {
        // Тип и дата прилетают одной пачкой вместе с листингом — без лишних stat на файл
        let keys: [URLResourceKey] = [.isDirectoryKey, .contentModificationDateKey,
                                      .fileSizeKey, .totalFileAllocatedSizeKey]
        guard let urls = try? FileManager.default.contentsOfDirectory(
            at: URL(fileURLWithPath: root), includingPropertiesForKeys: keys) else { return [] }
        let items = await mapLimit(urls, 8) { url -> CleanItem? in
            guard let vals = try? url.resourceValues(forKeys: Set(keys)) else { return nil }
            let isDir = vals.isDirectory ?? false
            let size = isDir
                ? await duSizeCached(url.path, mtime: vals.contentModificationDate)
                : UInt64(vals.totalFileAllocatedSize ?? vals.fileSize ?? 0)
            if size < minSize { return nil }
            return CleanItem(path: url.path, name: url.lastPathComponent, size: size,
                             mtime: vals.contentModificationDate, isDir: isDir, note: note)
        }
        return items.sorted { $0.size > $1.size }
    }

    static func scanPackageCaches() async -> [CleanItem] {
        let candidates: [(String, String, String?)] = [
            (home + "/.npm/_cacache", "npm cache", "Перекачается при npm install"),
            (home + "/.cache", "~/.cache", "Кэши CLI-утилит"),
            (home + "/.bun/install/cache", "bun cache", nil),
            (home + "/Library/Caches/Homebrew", "Homebrew downloads", nil),
            (home + "/Library/Caches/pip", "pip cache", nil),
            (home + "/.yarn/cache", "yarn cache", nil),
            (home + "/.gradle/caches", "Gradle caches", "Перекачается при сборке"),
            (home + "/.cocoapods", "CocoaPods cache", "Перекачается при pod install"),
            (home + "/.m2/repository", "Maven repository", "Перекачается при сборке"),
            (home + "/Library/Caches/org.swift.swiftpm", "SwiftPM cache", "Перекачается при сборке"),
            (home + "/.cargo/registry", "Cargo registry", "Перекачается при сборке"),
            (home + "/go/pkg/mod", "Go modules", "Перекачается при сборке"),
        ]
        var items: [CleanItem] = []
        for (path, name, note) in candidates {
            guard FileManager.default.fileExists(atPath: path) else { continue }
            let size = await duSizeCached(path)
            if size >= 64 * 1024 {
                items.append(CleanItem(path: path, name: name, size: size, mtime: nil, isDir: true, note: note))
            }
        }
        return items.sorted { $0.size > $1.size }
    }

    static func scanNodeModules() async -> [CleanItem] {
        let roots = ["Documents", "Desktop", "Developer", "Projects", "dev", "work", "Kimi", "Sites"]
            .map { home + "/" + $0 }
            .filter { FileManager.default.fileExists(atPath: $0) }
        var found = Set<String>()
        for root in roots {
            guard let out = await runProc("/usr/bin/find",
                                          [root, "-maxdepth", "4", "-type", "d", "-name", "node_modules", "-prune"])
            else { continue }
            for line in out.split(separator: "\n") {
                let p = String(line).trimmingCharacters(in: .whitespaces)
                if !p.isEmpty && !p.dropFirst(p.count > root.count ? root.count : 0).contains("/node_modules/") {
                    found.insert(p)
                }
            }
        }
        let items = await mapLimit(Array(found), 6) { p -> CleanItem? in
            let size = await duSizeCached(p)
            return CleanItem(path: p, name: p.replacingOccurrences(of: home, with: "~"),
                             size: size, mtime: nil, isDir: true,
                             note: "Восстанавливается командой npm install")
        }
        return items.sorted { $0.size > $1.size }
    }

    /// Вложения, которые Apple Mail сохранил при открытии (~/Library/Containers/com.apple.mail/.../Mail Downloads),
    /// плюс кэши самой Почты. Безопасно: это копии, оригиналы остаются в письмах и перекачаются.
    static func scanMailAttachments() async -> ScanResult {
        let dirs = [
            home + "/Library/Containers/com.apple.mail/Data/Library/Mail Downloads",
            home + "/Library/Containers/com.apple.mail/Data/Library/Caches",
        ]
        var anyExists = false
        var denied = false
        var items: [CleanItem] = []
        for dir in dirs {
            guard FileManager.default.fileExists(atPath: dir) else { continue }
            anyExists = true
            guard (try? FileManager.default.contentsOfDirectory(atPath: dir)) != nil else {
                denied = true
                continue
            }
            items += await scanChildren(of: dir, note: nil)
        }
        if !anyExists { return ScanResult(items: [], denied: false) }
        return ScanResult(items: items.sorted { $0.size > $1.size },
                          denied: denied && items.isEmpty)
    }

    /// Проектный мусор: dist, .next, target, build, Pods, venv/.venv.
    /// Папка считается мусором, только если рядом лежит файл-маркер проекта.
    static func scanProjectJunk() async -> [CleanItem] {
        let roots = ["Documents", "Desktop", "Developer", "Projects", "dev", "work", "Kimi", "Sites"]
            .map { home + "/" + $0 }
            .filter { FileManager.default.fileExists(atPath: $0) }
        // (имя папки, файл-маркер в родителе, пояснение)
        let rules: [(dir: String, marker: String, note: String)] = [
            ("dist", "package.json", "Пересоздаётся командой npm run build"),
            (".next", "package.json", "Пересоздаётся командой next build"),
            ("target", "Cargo.toml", "Пересоздаётся командой cargo build"),
            ("build", "build.gradle", "Пересоздаётся при сборке Gradle"),
            ("build", "pom.xml", "Пересоздаётся при сборке Maven"),
            ("Pods", "Podfile", "Восстанавливается командой pod install"),
            ("venv", "requirements.txt", "Пересоздаётся: python -m venv venv"),
            (".venv", "pyproject.toml", "Пересоздаётся: python -m venv .venv"),
            (".venv", "requirements.txt", "Пересоздаётся: python -m venv .venv"),
        ]
        var found: [String: String] = [:]  // path → note
        for root in roots {
            var args = [root, "-maxdepth", "5", "-type", "d", "("]
            for (i, r) in rules.enumerated() {
                if i > 0 { args.append("-o") }
                args += ["-name", r.dir]
            }
            args += [")", "-prune"]
            guard let out = await runProc("/usr/bin/find", args) else { continue }
            for line in out.split(separator: "\n") {
                let p = String(line).trimmingCharacters(in: .whitespaces)
                if p.isEmpty || p.contains("/node_modules/") { continue }
                let dirName = (p as NSString).lastPathComponent
                let parent = (p as NSString).deletingLastPathComponent
                for r in rules where r.dir == dirName {
                    if FileManager.default.fileExists(atPath: parent + "/" + r.marker) {
                        if found[p] == nil { found[p] = r.note }
                        break
                    }
                }
            }
        }
        let notes = found
        let items = await mapLimit(Array(found.keys), 6) { p -> CleanItem? in
            let size = await duSizeCached(p)
            if size < 64 * 1024 { return nil }
            return CleanItem(path: p, name: p.replacingOccurrences(of: home, with: "~"),
                             size: size, mtime: nil, isDir: true,
                             note: notes[p])
        }
        return items.sorted { $0.size > $1.size }
    }

    /// Данные Docker Desktop: виртуальный диск и кэши. Перед удалением Docker должен быть закрыт.
    static func scanDockerData() async -> [CleanItem] {
        var items: [CleanItem] = []
        let container = home + "/Library/Containers/com.docker.docker/Data"
        if FileManager.default.fileExists(atPath: container) {
            // Главный кандидат — сырой диск VM, остальное по мелочи
            let vms = container + "/vms"
            if let urls = try? FileManager.default.contentsOfDirectory(
                at: URL(fileURLWithPath: vms), includingPropertiesForKeys: nil,
                options: [.skipsHiddenFiles]) {
                for url in urls {
                    let size = await duSizeCached(url.path)
                    if size >= 64 * 1024 {
                        items.append(CleanItem(path: url.path,
                                               name: "Виртуальный диск Docker (\(url.lastPathComponent))",
                                               size: size, mtime: nil, isDir: true,
                                               note: "Образы и кэши — перекачаются. Закрой Docker перед удалением"))
                    }
                }
            }
        }
        let group = home + "/Library/Group Containers/group.com.docker"
        if FileManager.default.fileExists(atPath: group) {
            let size = await duSizeCached(group)
            if size >= 64 * 1024 {
                items.append(CleanItem(path: group, name: "Group Containers Docker",
                                       size: size, mtime: nil, isDir: true,
                                       note: "Настройки и кэши Docker Desktop"))
            }
        }
        return items.sorted { $0.size > $1.size }
    }

    /// Недокачки (.download, .crdownload, .part, .partial) и виндовый мусор
    /// (Thumbs.db, desktop.ini) в Загрузках, на Рабочем столе и в Документах.
    static func scanPartialDownloads() async -> [CleanItem] {
        let partialNote = L10n.shared.t("note.partial")
        let winNote = L10n.shared.t("note.windows")
        let names: [(String, String)] = [
            ("*.download", partialNote), ("*.crdownload", partialNote),
            ("*.part", partialNote), ("*.partial", partialNote),
            ("Thumbs.db", winNote), ("desktop.ini", winNote),
        ]
        var expr: [String] = ["("]
        for (i, n) in names.enumerated() {
            if i > 0 { expr.append("-o") }
            expr += ["-name", n.0]
        }
        expr.append(")")
        let roots = ["Downloads", "Desktop", "Documents"]
            .map { home + "/" + $0 }
            .filter { FileManager.default.fileExists(atPath: $0) }
        var found: [String: String] = [:]  // path → note
        for root in roots {
            guard let out = await runProc("/usr/bin/find", [root, "-maxdepth", "6"] + expr) else { continue }
            for line in out.split(separator: "\n") {
                let p = String(line).trimmingCharacters(in: .whitespaces)
                if p.isEmpty || p.contains("/Library/") { continue }
                let base = (p as NSString).lastPathComponent.lowercased()
                let note = names.first { n, _ in
                    n.hasPrefix("*") ? base.hasSuffix(n.dropFirst()) : base == n.lowercased()
                }?.1
                if found[p] == nil { found[p] = note ?? partialNote }
            }
        }
        let notes = found
        let items = await mapLimit(Array(notes.keys), 8) { p -> CleanItem? in
            let fm = FileManager.default
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: p, isDirectory: &isDir) else { return nil }
            let size: UInt64
            if isDir.boolValue {
                size = await duSizeCached(p)  // .download — это пакеты-папки
            } else {
                size = ((try? fm.attributesOfItem(atPath: p))?[.size] as? NSNumber)?.uint64Value ?? 0
            }
            if size < 1024 { return nil }
            let attrs = try? fm.attributesOfItem(atPath: p)
            return CleanItem(path: p, name: p.replacingOccurrences(of: home, with: "~"),
                             size: size, mtime: attrs?[.modificationDate] as? Date,
                             isDir: isDir.boolValue, note: notes[p])
        }
        return items.sorted { $0.size > $1.size }
    }

    /// Битые .plist в ~/Library/Preferences: macOS не может их прочитать,
    /// из-за этого приложения иногда теряют настройки или глючат.
    /// Удалённый файл приложение создаст заново при запуске.
    static func scanBrokenPlists() async -> [CleanItem] {
        let dir = home + "/Library/Preferences"
        guard let entries = try? FileManager.default.contentsOfDirectory(atPath: dir) else { return [] }
        var items: [CleanItem] = []
        let note = L10n.shared.t("note.plist")
        for entry in entries where entry.hasSuffix(".plist") && !entry.hasPrefix("com.apple") {
            let p = dir + "/" + entry
            guard let data = try? Data(contentsOf: URL(fileURLWithPath: p)), !data.isEmpty else { continue }
            if (try? PropertyListSerialization.propertyList(from: data, format: nil)) != nil { continue }
            let attrs = try? FileManager.default.attributesOfItem(atPath: p)
            let size = (attrs?[.size] as? NSNumber)?.uint64Value ?? 0
            items.append(CleanItem(path: p, name: entry, size: size,
                                   mtime: attrs?[.modificationDate] as? Date,
                                   isDir: false, note: note))
        }
        return items.sorted { $0.size > $1.size }
    }

    /// История посещений и куки браузеров.
    /// Файлы уходят в Корзину — браузер создаст новые (закройте браузер перед удалением).
    static func scanPrivacy() async -> [CleanItem] {
        let fm = FileManager.default
        var items: [CleanItem] = []
        let histNote = L10n.shared.t("note.history")
        let cookieNote = L10n.shared.t("note.cookies")

        func add(_ path: String, _ name: String, _ note: String) {
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: path, isDirectory: &isDir), !isDir.boolValue else { return }
            guard let attrs = try? fm.attributesOfItem(atPath: path),
                  let size = (attrs[.size] as? NSNumber)?.uint64Value, size > 0 else { return }
            items.append(CleanItem(path: path, name: name, size: size,
                                   mtime: attrs[.modificationDate] as? Date,
                                   isDir: false, note: note))
        }

        // Safari (нужен Полный доступ к диску)
        add(home + "/Library/Safari/History.db", "Safari: History.db", histNote)
        add(home + "/Library/Safari/History.db-wal", "Safari: History.db-wal", histNote)
        add(home + "/Library/Safari/History.db-shm", "Safari: History.db-shm", histNote)
        add(home + "/Library/Containers/com.apple.Safari/Data/Library/Cookies/Cookies.binarycookies",
            "Safari: Cookies", cookieNote)

        // Chromium-семейство: профили Default / Profile N
        let chromiums: [(String, String)] = [
            ("Google/Chrome", "Chrome"),
            ("Microsoft Edge", "Edge"),
            ("BraveSoftware/Brave-Browser", "Brave"),
            ("Arc/User Data", "Arc"),
            ("Chromium", "Chromium"),
            ("Yandex/YandexBrowser", "Yandex"),
            ("Vivaldi", "Vivaldi"),
        ]
        for (rel, browser) in chromiums {
            let root = home + "/Library/Application Support/" + rel
            guard let profiles = try? fm.contentsOfDirectory(atPath: root) else { continue }
            for prof in profiles where prof == "Default" || prof.hasPrefix("Profile ") || prof.hasPrefix("Person ") {
                let dir = root + "/" + prof
                add(dir + "/History", "\(browser): History (\(prof))", histNote)
                add(dir + "/History-journal", "\(browser): History-journal (\(prof))", histNote)
                add(dir + "/Network/Cookies", "\(browser): Cookies (\(prof))", cookieNote)
                add(dir + "/Network/Cookies-journal", "\(browser): Cookies-journal (\(prof))", cookieNote)
                add(dir + "/Cookies", "\(browser): Cookies (\(prof))", cookieNote)
            }
        }

        // Opera (другая раскладка: файлы прямо в профиле)
        let opera = home + "/Library/Application Support/Opera Software/Opera Stable"
        add(opera + "/History", "Opera: History", histNote)
        add(opera + "/Cookies", "Opera: Cookies", cookieNote)

        // Firefox: история живёт в places.sqlite вместе с закладками — её не трогаем.
        // Чистим только куки и историю автозаполнения форм.
        let ffRoot = home + "/Library/Application Support/Firefox/Profiles"
        if let profiles = try? fm.contentsOfDirectory(atPath: ffRoot) {
            for prof in profiles {
                let dir = ffRoot + "/" + prof
                add(dir + "/cookies.sqlite", "Firefox: cookies (\(prof))", cookieNote)
                add(dir + "/cookies.sqlite-wal", "Firefox: cookies-wal (\(prof))", cookieNote)
                add(dir + "/formhistory.sqlite", "Firefox: formhistory (\(prof))",
                    L10n.shared.t("note.formhistory"))
            }
        }
        return items.sorted { $0.size > $1.size }
    }

    // MARK: - Steam

    /// Достаёт значение поля из VDF/ACF-файла Steam.
    /// Формат строки: "key"\t\t"value" — разбиваем по кавычкам.
    static func vdfValue(_ key: String, in text: String) -> String? {
        for rawLine in text.split(separator: "\n") {
            let parts = rawLine.split(separator: "\"", omittingEmptySubsequences: false)
            // ["", key, "\t\t", value, ...]
            if parts.count >= 4, parts[1] == key {
                return String(parts[3])
            }
        }
        return nil
    }

    /// Steam: установленные игры + служебный мусор (недокачки, мастерская, кэши).
    /// Игры удаляем как папки — Steam переустановит их при желании.
    /// Сохранения (userdata) и конфиги не трогаем.
    static func scanSteam() async -> [CleanItem] {
        let fm = FileManager.default
        let steamRoot = home + "/Library/Application Support/Steam"
        let mainApps = steamRoot + "/steamapps"
        guard fm.fileExists(atPath: mainApps) else { return [] }

        // Все библиотеки Steam: основная + дополнительные из libraryfolders.vdf
        var libraries = [mainApps]
        if let text = try? String(contentsOfFile: mainApps + "/libraryfolders.vdf", encoding: .utf8) {
            for rawLine in text.split(separator: "\n") {
                let parts = rawLine.split(separator: "\"", omittingEmptySubsequences: false)
                guard parts.count >= 4, parts[1] == "path" else { continue }
                let libPath = String(parts[3]).replacingOccurrences(of: "\\\\", with: "\\")
                let apps = libPath + "/steamapps"
                if apps != mainApps, fm.fileExists(atPath: apps) {
                    libraries.append(apps)
                }
            }
        }

        var items: [CleanItem] = []
        let gameNote = L10n.shared.t("note.steamgame")
        let dlNote = L10n.shared.t("note.steamdl")
        let wsNote = L10n.shared.t("note.steamws")
        let shaderNote = L10n.shared.t("note.steamshader")

        for lib in libraries {
            guard let entries = try? fm.contentsOfDirectory(atPath: lib) else { continue }
            // Игры: appmanifest_<appid>.acf → имя и папка установки в common/
            for e in entries where e.hasPrefix("appmanifest_") && e.hasSuffix(".acf") {
                guard let acf = try? String(contentsOfFile: lib + "/" + e, encoding: .utf8),
                      let dir = vdfValue("installdir", in: acf) else { continue }
                let gamePath = lib + "/common/" + dir
                guard fm.fileExists(atPath: gamePath) else { continue }
                let size = await duSizeCached(gamePath)
                guard size >= 64 * 1024 else { continue }
                let name = vdfValue("name", in: acf) ?? dir
                items.append(CleanItem(path: gamePath, name: name, size: size,
                                       mtime: nil, isDir: true, note: gameNote))
            }
            // Мусор библиотеки: недокачанные обновления, загрузки мастерской, шейдеры
            let junkDirs: [(String, String, String)] = [
                ("downloading", "Steam: downloading", dlNote),
                ("workshop/downloads", "Steam Workshop: downloads", wsNote),
                ("shadercache", "Steam: shadercache", shaderNote),
                ("temp", "Steam: temp", dlNote),
            ]
            for (sub, name, note) in junkDirs {
                let p = lib + "/" + sub
                guard fm.fileExists(atPath: p) else { continue }
                let size = await duSizeCached(p)
                guard size >= 64 * 1024 else { continue }
                items.append(CleanItem(path: p, name: name, size: size,
                                       mtime: nil, isDir: true, note: note))
            }
        }

        // Кэши самого клиента (перекачаются)
        let cacheNote = L10n.shared.t("note.steamcache")
        for (sub, name) in [("appcache", "Steam: appcache"), ("depotcache", "Steam: depotcache")] {
            let p = steamRoot + "/" + sub
            guard fm.fileExists(atPath: p) else { continue }
            let size = await duSizeCached(p)
            guard size >= 64 * 1024 else { continue }
            items.append(CleanItem(path: p, name: name, size: size,
                                   mtime: nil, isDir: true, note: cacheNote))
        }
        return items.sorted { $0.size > $1.size }
    }

    // MARK: - Расширения системы (QuickLook, интернет-плагины, службы и т.п.)

    /// Группы расширений: ключ локализации + папки (пользовательские и общесистемные).
    static let extensionDirs: [(key: String, dirs: [String])] = [
        ("ext.quicklook", ["~/Library/QuickLook", "/Library/QuickLook"]),
        ("ext.plugins", ["~/Library/Internet Plug-Ins", "/Library/Internet Plug-Ins"]),
        ("ext.services", ["~/Library/Services"]),
        ("ext.prefpanes", ["~/Library/PreferencePanes", "/Library/PreferencePanes"]),
        ("ext.spotlight", ["~/Library/Spotlight", "/Library/Spotlight"]),
    ]

    /// Сканирование расширений. Возвращает только непустые группы.
    /// Системные Apple-расширения (/System/Library/…) сюда не входят.
    static func scanExtensions() async -> [ExtensionGroup] {
        var groups: [ExtensionGroup] = []
        for g in extensionDirs {
            var items: [CleanItem] = []
            for dir in g.dirs.map({ $0.replacingOccurrences(of: "~", with: home) }) {
                let keys: [URLResourceKey] = [.isDirectoryKey, .contentModificationDateKey]
                guard let urls = try? FileManager.default.contentsOfDirectory(
                    at: URL(fileURLWithPath: dir), includingPropertiesForKeys: keys,
                    options: [.skipsHiddenFiles]) else { continue }
                for url in urls {
                    let vals = try? url.resourceValues(forKeys: Set(keys))
                    let isDir = vals?.isDirectory ?? false
                    let size = await duSizeCached(url.path, mtime: vals?.contentModificationDate)
                    items.append(CleanItem(path: url.path, name: url.lastPathComponent, size: size,
                                           mtime: vals?.contentModificationDate,
                                           isDir: isDir, note: nil))
                }
            }
            items.sort { $0.size > $1.size }
            if !items.isEmpty {
                groups.append(ExtensionGroup(key: g.key, items: items))
            }
        }
        return groups
    }

    /// Локальные снимки Time Machine (только чтение списка).
    static func tmSnapshots() async -> (count: Int, last: String?) {
        guard let out = await runProc("/usr/bin/tmutil", ["listlocalsnapshotdates", "/"]) else {
            return (0, nil)
        }
        let lines = out.split(separator: "\n").map { String($0) }
            .filter { $0.range(of: #"^\d{4}-\d{2}-\d{2}-\d{6}$"#, options: .regularExpression) != nil }
        return (lines.count, lines.last)
    }

    static func scanOldDownloads() async -> [CleanItem] {
        let dir = home + "/Downloads"
        guard FileManager.default.fileExists(atPath: dir),
              let out = await runProc("/usr/bin/find", [dir, "-type", "f", "-mtime", "+30"])
        else { return [] }
        let files = out.split(separator: "\n").map { String($0) }
        let items = await mapLimit(files, 10) { p -> CleanItem? in
            guard let attrs = try? FileManager.default.attributesOfItem(atPath: p),
                  let size = (attrs[.size] as? NSNumber)?.uint64Value,
                  size >= 1024 * 1024
            else { return nil }
            return CleanItem(path: p,
                             name: p.replacingOccurrences(of: dir + "/", with: ""),
                             size: size,
                             mtime: attrs[.modificationDate] as? Date,
                             isDir: false, note: nil)
        }
        return Array(items.sorted { $0.size > $1.size }.prefix(300))
    }

    static func scanTrash() async -> ScanResult {
        guard (try? FileManager.default.contentsOfDirectory(atPath: trashDir)) != nil else {
            return ScanResult(items: [], denied: true)
        }
        return ScanResult(items: await scanChildren(of: trashDir, note: nil), denied: false)
    }

    static func emptyTrashViaFinder() async -> Bool {
        await Task.detached {
            let script = NSAppleScript(source: "tell application \"Finder\" to empty trash")
            var error: NSDictionary?
            script?.executeAndReturnError(&error)
            return error == nil
        }.value
    }

    // MARK: - Объём диска

    static func volumeCapacities() -> (total: UInt64, free: UInt64) {
        let url = URL(fileURLWithPath: "/")
        guard let vals = try? url.resourceValues(forKeys: [.volumeTotalCapacityKey, .volumeAvailableCapacityForImportantUsageKey])
        else { return (0, 0) }
        let total = UInt64(vals.volumeTotalCapacity ?? 0)
        let free = UInt64(vals.volumeAvailableCapacityForImportantUsage ?? 0)
        return (total, free)
    }

    // MARK: - Глубокое сканирование (обзор + большие файлы + кандидаты на дубликаты)

    /// Кэш «расширение → категория». UTType(filenameExtension:) + conforms(to:)
    /// на каждый файл — самая горячая CPU-часть глубокого сканирования,
    /// а уникальных расширений в тысячи раз меньше, чем файлов.
    /// Потокобезопасно: classify зовётся из параллельных обходов.
    private final class ClassifyCache: @unchecked Sendable {
        private let lock = NSLock()
        private var map: [String: FileCategory] = [:]
        func category(for ext: String) -> FileCategory? {
            lock.lock(); defer { lock.unlock() }
            return map[ext]
        }
        func store(_ ext: String, _ cat: FileCategory) {
            lock.lock(); map[ext] = cat; lock.unlock()
        }
    }
    private static let classifyCache = ClassifyCache()

    static func classify(path: String, ext: String) -> FileCategory {
        let comps = path.lowercased()
        if comps.contains("/node_modules/") || comps.contains("/deriveddata/") ||
           comps.contains("/.build/") || comps.contains("/target/debug/") || comps.contains("/target/release/") {
            return .dev
        }
        if let cached = classifyCache.category(for: ext) { return cached }
        let cat = classifyByExtension(ext)
        classifyCache.store(ext, cat)
        return cat
    }

    /// Категория по расширению (результат кэшируется в classify)
    private static func classifyByExtension(_ ext: String) -> FileCategory {
        guard let type = UTType(filenameExtension: ext) else { return .other }
        if type.conforms(to: .movie) || type.conforms(to: .video) { return .video }
        if type.conforms(to: .image) { return .images }
        if ext == "dmg" || ext == "iso" || ext == "zip" || ext == "rar" || ext == "7z" ||
           ext == "tar" || ext == "gz" || ext == "tgz" || ext == "bz2" || ext == "xz" || ext == "pkg" {
            return .archives
        }
        if type.conforms(to: .pdf) || type.conforms(to: .text) || type.conforms(to: .presentation) ||
           type.conforms(to: .spreadsheet) || ext == "doc" || ext == "docx" || ext == "xls" ||
           ext == "xlsx" || ext == "ppt" || ext == "pptx" || ext == "pages" || ext == "numbers" || ext == "key" {
            return .docs
        }
        if type.conforms(to: .audio) { return .video }
        return .other
    }

    /// Глубокое сканирование домашней папки.
    /// cacheMeta — мета папок верхнего уровня от прошлого сканирования:
    /// папки с неизменным mtime не обходятся, их результаты берутся из кэша.
    static func deepScan(cacheMeta: [String: FolderMeta]? = nil,
                         progress: @Sendable @escaping (Int, String) -> Void,
                         cancel: CancelFlag? = nil) async throws -> DeepScanResult {
        try await Task.detached(priority: .userInitiated) {
            let fm = FileManager.default
            let keys: [URLResourceKey] = [.fileSizeKey, .totalFileAllocatedSizeKey,
                                          .contentAccessDateKey, .isDirectoryKey,
                                          .contentModificationDateKey]
            var byCategory: [FileCategory: UInt64] = [:]
            var large: [LargeFile] = []
            var dupeCandidates: [LargeFile] = []
            var topByCategory: [FileCategory: [LargeFile]] = [:]
            var folderSizes: [String: UInt64] = [:]
            var topLevelSizes: [String: UInt64] = [:]
            var newMeta: [String: FolderMeta] = [:]
            var scanned = 0

            /// Разбирает результаты одной папки верхнего уровня (свежие или из кэша)
            func merge(_ path: String, _ meta: FolderMeta) {
                topLevelSizes[path] = meta.size
                for (cat, v) in meta.byCategory { byCategory[cat, default: 0] &+= v }
                for (k, v) in meta.folderSizes { folderSizes[k, default: 0] &+= v }
                for f in meta.large {
                    // Папки (.app, node_modules) — только в детализацию категории,
                    // в дубликаты/большие файлы не идут (хэшировать папку нельзя)
                    topByCategory[f.category, default: []].append(f)
                    if !f.isDir && f.size >= 30 * 1024 * 1024 {
                        dupeCandidates.append(f)
                        if f.size >= 50 * 1024 * 1024 { large.append(f) }
                    }
                }
            }

            /// Полный обход одного поддерева. Та же логика, что была у общего обхода:
            /// .app, node_modules и DerivedData считаются целиком, внутрь не заходим.
            func scanSubtree(root: URL, rootPath: String, mtime: TimeInterval) throws -> FolderMeta {
                var meta = FolderMeta(mtime: mtime, size: 0, byCategory: [:],
                                      large: [], folderSizes: [:])

                /// Вклад файла в карту диска: папки-предки глубины 2–3 от домашней.
                /// Работает на Substring без аллокаций, ключ глубины 2 переиспользует
                /// для глубины 3 (раньше на каждый файл: String() + split + 2× joined).
                @inline(__always)
                func addFolderSizes(path: String, size: UInt64, into folderSizes: inout [String: UInt64]) {
                    let rel = path.dropFirst(home.count + 1)
                    guard let slash1 = rel.firstIndex(of: "/") else { return }
                    let comp0 = rel[..<slash1]
                    let rest1 = rel[rel.index(after: slash1)...]
                    if let slash2 = rest1.firstIndex(of: "/") {
                        let key2 = "\(home)/\(comp0)/\(rest1[..<slash2])"
                        folderSizes[key2, default: 0] &+= size
                        let rest2 = rest1[rest1.index(after: slash2)...]
                        let comp2 = rest2[..<(rest2.firstIndex(of: "/") ?? rest2.endIndex)]
                        folderSizes["\(key2)/\(comp2)", default: 0] &+= size
                    } else {
                        folderSizes["\(home)/\(comp0)/\(rest1)", default: 0] &+= size
                    }
                }

                guard let en = fm.enumerator(at: root, includingPropertiesForKeys: keys,
                                             options: [], errorHandler: { _, _ in true }) else {
                    return meta
                }
                for case let url as URL in en {
                    if Task.isCancelled || cancel?.cancelled == true { throw CancellationError() }
                    let path = url.path
                    let vals = try? url.resourceValues(forKeys: Set(keys))
                    if vals?.isDirectory == true {
                        let name = url.lastPathComponent
                        if name.hasSuffix(".app") || name == "node_modules" || name == "DerivedData" {
                            let cat: FileCategory = name.hasSuffix(".app") ? .apps : .dev
                            let size = duSizeSync(path, cancel: cancel)
                            meta.size &+= size
                            meta.byCategory[cat, default: 0] &+= size
                            meta.large.append(LargeFile(path: path, name: name, size: size,
                                                        access: nil, category: cat, isDir: true))
                            // Вклад папки в карту диска (глубины 2–3)
                            addFolderSizes(path: path, size: size, into: &meta.folderSizes)
                            en.skipDescendants()
                        }
                        continue
                    }
                    let size = UInt64(vals?.totalFileAllocatedSize ?? vals?.fileSize ?? 0)
                    let cat = classify(path: path, ext: url.pathExtension.lowercased())
                    meta.size &+= size
                    meta.byCategory[cat, default: 0] &+= size
                    scanned += 1
                    // Карта диска: предки глубины 2–3 от домашней
                    addFolderSizes(path: path, size: size, into: &meta.folderSizes)
                    if size >= 2 * 1024 * 1024 {
                        meta.large.append(LargeFile(path: path, name: url.lastPathComponent,
                                                    size: size, access: vals?.contentAccessDate,
                                                    category: cat))
                    }
                    if scanned % 3000 == 0 { progress(scanned, url.lastPathComponent) }
                }
                meta.large.sort { $0.size > $1.size }
                if meta.large.count > 300 { meta.large = Array(meta.large.prefix(300)) }
                return meta
            }

            // Верхний уровень домашней папки
            let homeURL = URL(fileURLWithPath: home)
            guard let topURLs = try? fm.contentsOfDirectory(at: homeURL,
                                                            includingPropertiesForKeys: keys) else {
                return DeepScanResult(byCategory: [:], large: [], dupeCandidates: [],
                                      topByCategory: [:], topFolders: [],
                                      topLevel: [:], folderSizes: [:])
            }

            for url in topURLs {
                if Task.isCancelled || cancel?.cancelled == true { throw CancellationError() }
                let path = url.path
                if path == trashDir || path.hasPrefix(trashDir + "/") { continue }
                let vals = try? url.resourceValues(forKeys: Set(keys))

                if vals?.isDirectory == true {
                    let mtime = (vals?.contentModificationDate ?? .distantPast).timeIntervalSince1970
                    // Инкремент: папка не менялась с прошлого сканирования → берём из кэша
                    if let cached = cacheMeta?[path], abs(cached.mtime - mtime) < 1.0 {
                        let stillThere = cached.large.filter { fm.fileExists(atPath: $0.path) }
                        var reused = cached
                        reused.large = stillThere
                        newMeta[path] = reused
                        merge(path, reused)
                        progress(scanned, url.lastPathComponent)
                        continue
                    }
                    let meta = try scanSubtree(root: url, rootPath: path, mtime: mtime)
                    newMeta[path] = meta
                    merge(path, meta)
                    progress(scanned, url.lastPathComponent)
                } else {
                    // Файл прямо в корне домашней папки
                    let size = UInt64(vals?.totalFileAllocatedSize ?? vals?.fileSize ?? 0)
                    let cat = classify(path: path, ext: url.pathExtension.lowercased())
                    byCategory[cat, default: 0] &+= size
                    topLevelSizes[path] = size
                    scanned += 1
                    if size >= 2 * 1024 * 1024 {
                        let lf = LargeFile(path: path, name: url.lastPathComponent, size: size,
                                           access: vals?.contentAccessDate, category: cat)
                        topByCategory[cat, default: []].append(lf)
                        if size >= 30 * 1024 * 1024 {
                            dupeCandidates.append(lf)
                            if size >= 50 * 1024 * 1024 { large.append(lf) }
                        }
                    }
                }
            }

            large.sort { $0.size > $1.size }
            if large.count > 500 { large = Array(large.prefix(500)) }
            for cat in topByCategory.keys {
                var arr = topByCategory[cat] ?? []
                arr.sort { $0.size > $1.size }
                if arr.count > 400 { arr = Array(arr.prefix(400)) }
                topByCategory[cat] = arr
            }
            // Топ тяжёлых папок: от 100 МБ, не более 40
            let topFolders: [LargeFile] = folderSizes
                .filter { $0.value >= 100 * 1024 * 1024 }
                .sorted { $0.value > $1.value }
                .prefix(40)
                .map { path, size in
                    LargeFile(path: path, name: (path as NSString).lastPathComponent,
                              size: size, access: nil, category: .other, isDir: true)
                }
            progress(scanned, "")
            return DeepScanResult(byCategory: byCategory, large: large,
                                  dupeCandidates: Array(dupeCandidates.prefix(8000)),
                                  topByCategory: topByCategory, topFolders: Array(topFolders),
                                  topLevel: topLevelSizes, folderSizes: folderSizes,
                                  folderMeta: newMeta)
        }.value
    }

    // MARK: - Дубликаты (по размеру → быстрый хэш → полный хэш)

    static func quickHash(_ path: String, size: UInt64) -> String? {
        guard let fh = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? fh.close() }
        var hasher = SHA256()
        let chunk = 1024 * 1024
        let head = fh.readData(ofLength: chunk)
        hasher.update(data: head)
        if size > UInt64(chunk) {
            let tailOffset = size > UInt64(chunk * 2) ? size - UInt64(chunk) : UInt64(chunk)
            try? fh.seek(toOffset: tailOffset)
            let tail = fh.readData(ofLength: chunk)
            hasher.update(data: tail)
        }
        var sizeBytes = size
        hasher.update(data: Data(bytes: &sizeBytes, count: MemoryLayout<UInt64>.size))
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    static func fullHash(_ path: String) -> String? {
        guard let stream = InputStream(fileAtPath: path) else { return nil }
        stream.open()
        defer { stream.close() }
        var hasher = SHA256()
        let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: 1024 * 512)
        defer { buffer.deallocate() }
        while stream.hasBytesAvailable {
            let read = stream.read(buffer, maxLength: 1024 * 512)
            if read <= 0 { break }
            hasher.update(bufferPointer: UnsafeRawBufferPointer(start: buffer, count: read))
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    /// Облачные файлы-заглушки: чтение их содержимого запускает скачивание из iCloud.
    /// Для хэширования их пропускаем.
    static func isCloudPath(_ p: String) -> Bool {
        p.hasPrefix(home + "/Library/CloudStorage/") || p.hasPrefix(home + "/Library/Mobile Documents/")
    }

    static func findDuplicates(in candidates: [LargeFile]) async -> [DupeGroup] {
        // 1. Группы по размеру (облачные заглушки не хэшируем)
        var bySize: [UInt64: [LargeFile]] = [:]
        for f in candidates where !isCloudPath(f.path) { bySize[f.size, default: []].append(f) }
        let sizeGroups = bySize.values.filter { $0.count > 1 }
        // 2. Быстрый хэш — параллельно: чтение 1–2 МБ с файла, SSD переваривает
        // несколько таких чтений одновременно. Хэширование уносим в detached,
        // чтобы не блокировать кооперативный пул потоков.
        let quickJobs = sizeGroups.flatMap { $0 }
        let quickResults = await mapLimit(quickJobs, 6) { f -> (LargeFile, String)? in
            if Task.isCancelled { return nil }
            let h = await Task.detached(priority: .userInitiated) {
                quickHash(f.path, size: f.size)
            }.value
            guard let h else { return nil }
            return (f, h)
        }
        if Task.isCancelled { return [] }
        var byQuick: [String: [LargeFile]] = [:]
        for (f, h) in quickResults { byQuick[h, default: []].append(f) }
        // 3. Полный хэш только у совпавших — тоже параллельно (4 потока:
        // файлы большие, сильнее грузить диск смысла нет)
        let fullJobs = byQuick.values.filter { $0.count > 1 }.flatMap { $0 }
        var sizeByPath: [String: UInt64] = [:]
        for f in fullJobs { sizeByPath[f.path] = f.size }
        let fullResults = await mapLimit(fullJobs, 4) { f -> (path: String, hash: String)? in
            if Task.isCancelled { return nil }
            let h = await Task.detached(priority: .userInitiated) {
                fullHash(f.path)
            }.value
            guard let h else { return nil }
            return (f.path, h)
        }
        if Task.isCancelled { return [] }
        var byFull: [String: [String]] = [:]
        for r in fullResults { byFull[r.hash, default: []].append(r.path) }
        var result: [DupeGroup] = []
        for (h, paths) in byFull where paths.count > 1 {
            result.append(DupeGroup(hash: h, size: sizeByPath[paths[0]] ?? 0, paths: paths.sorted()))
        }
        return result.sorted { $0.waste > $1.waste }
    }

    // MARK: - Приложения

    static func scanApps() async -> [AppEntry] {
        let dirs = ["/Applications", home + "/Applications"]
        var found: [URL] = []
        for dir in dirs {
            guard let urls = try? FileManager.default.contentsOfDirectory(
                at: URL(fileURLWithPath: dir), includingPropertiesForKeys: nil) else { continue }
            for url in urls where url.pathExtension == "app" {
                found.append(url)
            }
        }
        // Токены установленных Homebrew-cask'ов (читаем один раз на весь список)
        var tokens = Set<String>()
        for caskroom in ["/opt/homebrew/Caskroom", "/usr/local/Caskroom"] {
            if let names = try? FileManager.default.contentsOfDirectory(atPath: caskroom) {
                for n in names { tokens.insert(n.lowercased()) }
            }
        }
        // let-копия для захвата параллельным замыканием (Swift 6 sendable)
        let caskTokens = tokens
        let apps = await mapLimit(found, 6) { url -> AppEntry? in
            let bundle = Bundle(url: url)
            let name = (bundle?.infoDictionary?["CFBundleDisplayName"] as? String)
                ?? (bundle?.infoDictionary?["CFBundleName"] as? String)
                ?? url.deletingPathExtension().lastPathComponent
            let bundleID = bundle?.bundleIdentifier ?? ""
            // Системные приложения Apple не трогаем
            if bundleID.hasPrefix("com.apple.") && !bundleID.hasPrefix("com.apple.Safari.WebApp") { return nil }
            // Размер — через кэш: mtime бандла меняется только при обновлении,
            // поэтому повторное открытие раздела не обходит приложения заново
            let size = await duSizeCached(url.path)
            let icon = NSWorkspace.shared.icon(forFile: url.path)
            // Когда приложение запускали в последний раз (данные Spotlight)
            let lastUsed = (NSMetadataItem(url: url)?.value(forAttribute: "kMDItemLastUsedDate") as? Date)
                ?? (try? url.resourceValues(forKeys: [.contentAccessDateKey]))?.contentAccessDate
            // Тип приложения: iOS (внутри бандла папка Wrapper), веб-приложение Safari,
            // Homebrew cask (совпадение имени с токеном в Caskroom)
            var kind: AppKind = .regular
            if FileManager.default.fileExists(atPath: url.path + "/Wrapper") {
                kind = .ios
            } else if bundleID.hasPrefix("com.apple.Safari.WebApp") {
                kind = .web
            } else {
                let key = name.lowercased()
                let hyphen = key.replacingOccurrences(of: " ", with: "-")
                let collapsed = key.replacingOccurrences(of: " ", with: "")
                if caskTokens.contains(hyphen) || caskTokens.contains(collapsed) {
                    kind = .cask
                }
            }
            return AppEntry(url: url, name: name, bundleID: bundleID, size: size, icon: icon,
                            lastUsed: lastUsed, kind: kind)
        }
        return apps.sorted { $0.size > $1.size }
    }

    /// Библиотечные места, где живут файлы приложений.
    static let appDataDirs = [
        "Library/Application Support",
        "Library/Caches",
        "Library/Preferences",
        "Library/Logs",
        "Library/Saved Application State",
        "Library/HTTPStorages",
        "Library/WebKit",
        "Library/Containers",
    ]

    /// Остатки конкретного приложения (по bundle id и имени).
    static func findLeftovers(of app: AppEntry) async -> [CleanItem] {
        let tokens = leftoverTokens(name: app.name, bundleID: app.bundleID)
        // Сначала собираем кандидатов по именам (дёшево)…
        var candidates: [(path: String, name: String, isDir: Bool)] = []
        for rel in appDataDirs {
            let dir = home + "/" + rel
            guard let urls = try? FileManager.default.contentsOfDirectory(
                at: URL(fileURLWithPath: dir), includingPropertiesForKeys: [.isDirectoryKey])
            else { continue }
            for url in urls {
                let low = url.lastPathComponent.lowercased()
                if low.hasPrefix("com.apple.") { continue }
                if tokens.contains(where: { low.contains($0) }) {
                    let isDir = (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory ?? false
                    candidates.append((url.path,
                                       rel.replacingOccurrences(of: "Library/", with: "") + "/" + url.lastPathComponent,
                                       isDir))
                }
            }
        }
        // …потом считаем размеры параллельно — иначе сотни папок библиотеки
        // обходятся по одной и раздел открывается секундами
        let items = await mapLimit(candidates, 8) { cand -> CleanItem? in
            let size = await duSizeCached(cand.path)
            return CleanItem(path: cand.path, name: cand.name, size: size,
                             mtime: nil, isDir: cand.isDir, note: nil)
        }
        return items.sorted { $0.size > $1.size }
    }

    /// Слова, которые слишком общие для матчинга: «studio» ловит CherryStudio и т.п.
    static let genericTokens: Set<String> = [
        "studio", "app", "apps", "mac", "macos", "pro", "code", "editor", "viewer",
        "player", "manager", "helper", "desktop", "client", "cloud", "sync", "notes",
        "mail", "suite", "tool", "tools", "hub", "launcher", "agent", "service",
        "browser", "reader", "writer", "monitor", "cleaner", "utility", "utilities"
    ]

    static func leftoverTokens(name: String, bundleID: String) -> [String] {
        var tokens: Set<String> = []
        let clean = name.lowercased().replacingOccurrences(of: " ", with: "")
        if clean.count >= 5 && !genericTokens.contains(clean) { tokens.insert(clean) }
        let bid = bundleID.lowercased()
        if bid.count >= 6 { tokens.insert(bid) }
        // последняя часть bundle id: com.company.app → app
        if let last = bid.split(separator: ".").last {
            let s = String(last)
            if s.count >= 5 && !genericTokens.contains(s) { tokens.insert(s) }
        }
        return Array(tokens)
    }

    /// «Сироты»: библиотечные папки, для которых приложения больше нет.
    static func findOrphans(installedApps: [AppEntry]) async -> [CleanItem] {
        var installedTokens = Set<String>()
        for app in installedApps {
            let cleanName = app.name.lowercased().replacingOccurrences(of: " ", with: "")
            if cleanName.count >= 5 && !genericTokens.contains(cleanName) {
                installedTokens.insert(cleanName)
            }
            installedTokens.insert(app.bundleID.lowercased())
            if let last = app.bundleID.split(separator: ".").last {
                let s = String(last).lowercased()
                if s.count >= 5 && !genericTokens.contains(s) { installedTokens.insert(s) }
            }
        }
        // Папки, которые точно нельзя считать сиротами
        let allowlist: Set<String> = ["apple", "com.apple", "adobe", "microsoft", "google",
                                      "icloud", "icloudcontent", "mobilesync", "cloudkit",
                                      "knowledge", "callhistorydb", "addressbook", "safari"]

        // Кандидаты по именам (дёшево) — размеры потом, параллельно
        var candidates: [(path: String, name: String, isDir: Bool)] = []
        let dirs = ["Library/Application Support", "Library/Caches", "Library/Preferences",
                    "Library/Saved Application State", "Library/HTTPStorages", "Library/Logs",
                    "Library/Containers", "Library/Group Containers",
                    "Library/Application Scripts", "Library/LaunchAgents"]
        for rel in dirs {
            let dir = home + "/" + rel
            guard let urls = try? FileManager.default.contentsOfDirectory(
                at: URL(fileURLWithPath: dir), includingPropertiesForKeys: [.isDirectoryKey])
            else { continue }
            for url in urls {
                let low = url.lastPathComponent.lowercased()
                if low.hasPrefix("com.apple") || low.hasPrefix("apple") { continue }
                if allowlist.contains(where: { low.hasPrefix($0) }) { continue }
                let base = low
                    .replacingOccurrences(of: ".plist", with: "")
                    .replacingOccurrences(of: " ", with: "")
                // Если по имени находится живое приложение — не сирота.
                // Обратное сравнение только для длинных имён, чтобы короткая папка
                // вроде «mail» не маскировалась под любое приложение.
                let hasApp = installedTokens.contains(where: { token in
                    !token.isEmpty && (base.contains(token) || (base.count >= 5 && token.contains(base)))
                })
                if !hasApp {
                    let isDir = (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory ?? false
                    candidates.append((url.path,
                                       rel.replacingOccurrences(of: "Library/", with: "") + "/" + url.lastPathComponent,
                                       isDir))
                }
            }
        }
        // Размеры — параллельно: раньше каждая папка обходилась по одной,
        // на Application Support с сотнями подпапок это было главным тормозом
        let orphans = await mapLimit(candidates, 8) { cand -> CleanItem? in
            let size = await duSizeCached(cand.path)
            if size < 256 * 1024 { return nil }
            return CleanItem(path: cand.path, name: cand.name, size: size,
                             mtime: nil, isDir: cand.isDir, note: "приложение не найдено")
        }
        return orphans.sorted { $0.size > $1.size }
    }

    // MARK: - Автозагрузка (пользовательские Launch Agents)

    static func scanLaunchAgents() async -> [StartupItem] {
        var items: [StartupItem] = []
        let dirs = [home + "/Library/LaunchAgents"]
        for dir in dirs {
            guard let entries = try? FileManager.default.contentsOfDirectory(atPath: dir) else { continue }
            for entry in entries where entry.hasSuffix(".plist") {
                let p = dir + "/" + entry
                var label = entry.replacingOccurrences(of: ".plist", with: "")
                var program = ""
                if let data = try? Data(contentsOf: URL(fileURLWithPath: p)),
                   let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] {
                    label = plist["Label"] as? String ?? label
                    if let prog = plist["Program"] as? String {
                        program = prog
                    } else if let args = plist["ProgramArguments"] as? [String] {
                        program = args.first ?? ""
                    }
                }
                let size = await duSize(p)
                // Битый агент: программа, на которую он ссылается, уже удалена
                let missing = program.hasPrefix("/") && !FileManager.default.fileExists(atPath: program)
                items.append(StartupItem(path: p, label: label, program: program, size: size,
                                         programMissing: missing))
            }
        }
        return items.sorted { $0.label < $1.label }
    }

    // MARK: - Процессы и утилиты

    /// Физический размер файла/папки своим обходом — без запуска внешнего du.
    /// Симлинки не разыменовываются; считаем allocated size (реально занятое на диске).
    static func duSize(_ path: String) async -> UInt64 {
        await Task.detached(priority: .userInitiated) { Self.duSizeSync(path) }.value
    }

    /// Кэш размеров папок «мусорных» категорий: путь → (mtime, размер).
    /// Повторное сканирование не обходит папки, у которых дата изменения
    /// не сдвинулась (та же идея, что в инкрементальном deepScan).
    /// Персистентный: JSON в Application Support — первое сканирование после
    /// перезапуска приложения тоже быстрое. Протухшие размеры не залипают:
    /// после чистки mtime родителя меняется сама.
    private final class DirSizeCache: @unchecked Sendable {
        private struct Entry: Codable { var mtime: Double; var size: UInt64 }

        private let lock = NSLock()
        private var map: [String: (mtime: TimeInterval, size: UInt64)] = [:]
        private var loaded = false
        private var dirty = false
        private var saveScheduled = false

        private var cacheURL: URL {
            FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("MacCleaner", isDirectory: true)
                .appendingPathComponent("dirsize-cache.json")
        }

        func size(for path: String, mtime: TimeInterval) -> UInt64? {
            lock.lock(); defer { lock.unlock() }
            loadLocked()
            guard let e = map[path], abs(e.mtime - mtime) < 1.0 else { return nil }
            return e.size
        }

        func store(_ path: String, mtime: TimeInterval, size: UInt64) {
            lock.lock()
            loadLocked()
            map[path] = (mtime, size)
            dirty = true
            // Сохранение с debounce: во время сканирования store летят сотнями,
            // файл пишем один раз через 3 секунды после последнего изменения
            if !saveScheduled {
                saveScheduled = true
                DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 3) { [weak self] in
                    self?.saveIfNeeded()
                }
            }
            lock.unlock()
        }

        private func loadLocked() {
            guard !loaded else { return }
            loaded = true
            guard let data = try? Data(contentsOf: cacheURL),
                  let decoded = try? JSONDecoder().decode([String: Entry].self, from: data)
            else { return }
            map = decoded.mapValues { ($0.mtime, $0.size) }
        }

        private func saveIfNeeded() {
            lock.lock()
            guard dirty else { saveScheduled = false; lock.unlock(); return }
            let snapshot = map
            dirty = false
            saveScheduled = false
            lock.unlock()
            let encoded = snapshot.mapValues { Entry(mtime: $0.mtime, size: $0.size) }
            guard let data = try? JSONEncoder().encode(encoded) else { return }
            let url = cacheURL
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                     withIntermediateDirectories: true)
            try? data.write(to: url, options: .atomic)
        }
    }
    private static let dirSizeCache = DirSizeCache()

    /// Размер папки с кэшем по mtime. mtime можно передать, если уже прочитана
    /// вместе с листингом (иначе спросим у файла сами). Без mtime — не кэшируем.
    static func duSizeCached(_ path: String, mtime: Date? = nil) async -> UInt64 {
        let mt: TimeInterval
        if let mtime {
            mt = mtime.timeIntervalSince1970
        } else {
            let v = try? URL(fileURLWithPath: path).resourceValues(forKeys: [.contentModificationDateKey])
            mt = v?.contentModificationDate?.timeIntervalSince1970 ?? 0
        }
        guard mt > 0 else { return await duSize(path) }
        if let cached = dirSizeCache.size(for: path, mtime: mt) { return cached }
        let size = await duSize(path)
        dirSizeCache.store(path, mtime: mt, size: size)
        return size
    }

    /// Синхронная версия — звать из уже фонового контекста (deepScan и т.п.)
    static func duSizeSync(_ path: String, cancel: CancelFlag? = nil) -> UInt64 {
        let keys: [URLResourceKey] = [.totalFileAllocatedSizeKey, .fileSizeKey,
                                      .isDirectoryKey, .isSymbolicLinkKey]
        let url = URL(fileURLWithPath: path)
        guard let vals = try? url.resourceValues(forKeys: Set(keys)) else { return 0 }
        func sizeOf(_ v: URLResourceValues) -> UInt64 {
            UInt64(v.totalFileAllocatedSize ?? v.fileSize ?? 0)
        }
        // Файл или симлинк — размер самого элемента
        guard (vals.isDirectory ?? false) && !(vals.isSymbolicLink ?? false) else {
            return sizeOf(vals)
        }
        guard let en = FileManager.default.enumerator(at: url, includingPropertiesForKeys: keys,
                                                      options: [],
                                                      errorHandler: { _, _ in true }) else {
            return sizeOf(vals)
        }
        var total: UInt64 = sizeOf(vals)  // сама папка (du тоже её считает)
        var n = 0
        for case let u as URL in en {
            // Даём возможность отменить длинный обход
            n += 1
            if n % 256 == 0 && (Task.isCancelled || cancel?.cancelled == true) { break }
            guard let v = try? u.resourceValues(forKeys: Set(keys)) else { continue }
            if (v.isDirectory ?? false), (v.isSymbolicLink ?? false) { continue }
            total &+= sizeOf(v)
        }
        return total
    }

    static func runProc(_ path: String, _ args: [String]) async -> String? {
        await Task.detached(priority: .userInitiated) {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: path)
            p.arguments = args
            let pipe = Pipe()
            p.standardOutput = pipe
            p.standardError = FileHandle.nullDevice
            do { try p.run() } catch { return nil }
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            p.waitUntilExit()
            return String(data: data, encoding: .utf8)
        }.value
    }

    /// Параллельный map со скользящим окном: как только одна задача
    /// завершилась — сразу запускается следующая. Раньше работало чанками:
    /// вся пачка из `limit` задач ждала самую медленную, и одна тяжёлая
    /// папка тормозила чанк целиком.
    static func mapLimit<T, R>(_ items: [T], _ limit: Int,
                               _ fn: @Sendable @escaping (T) async -> R?) async -> [R] where T: Sendable, R: Sendable {
        guard !items.isEmpty else { return [] }
        return await withTaskGroup(of: R?.self) { group in
            var result: [R] = []
            result.reserveCapacity(items.count)
            var next = 0
            // Заполняем окно
            while next < min(limit, items.count) {
                let item = items[next]
                next += 1
                group.addTask { await fn(item) }
            }
            // Завершилась задача — забираем результат и подкидываем новую
            while let r = await group.next() {
                if let r { result.append(r) }
                if next < items.count {
                    let item = items[next]
                    next += 1
                    group.addTask { await fn(item) }
                }
            }
            return result
        }
    }
}

// MARK: - Аудит разрешений (TCC)

/// Одна выданная привилегия: приложение + тип доступа
struct AuditEntry: Identifiable, Hashable {
    var id: String { service + "|" + client }
    let service: String    // kTCCService…
    let client: String     // bundle id или путь
    let name: String
    var icon: NSImage? = nil

    func hash(into hasher: inout Hasher) { hasher.combine(id) }
    static func == (a: AuditEntry, b: AuditEntry) -> Bool { a.id == b.id }
}

/// Описание категории доступа (порядок массива = порядок в интерфейсе)
struct TCCServiceInfo: Identifiable {
    let id: String         // kTCCService…
    let titleKey: String
    let icon: String
    let pane: String       // панель «Конфиденциальность и безопасность»
}

extension Scanner {

    /// Категории, которые показываем в аудите
    static let privacyServices: [TCCServiceInfo] = [
        TCCServiceInfo(id: "kTCCServiceSystemPolicyAllFiles", titleKey: "pa.allfiles",
                       icon: "internaldrive", pane: "Privacy_AllFiles"),
        TCCServiceInfo(id: "kTCCServiceAccessibility", titleKey: "pa.accessibility",
                       icon: "accessibility", pane: "Privacy_Accessibility"),
        TCCServiceInfo(id: "kTCCServiceScreenCapture", titleKey: "pa.screen",
                       icon: "display", pane: "Privacy_ScreenCapture"),
        TCCServiceInfo(id: "kTCCServiceCamera", titleKey: "pa.camera",
                       icon: "camera", pane: "Privacy_Camera"),
        TCCServiceInfo(id: "kTCCServiceMicrophone", titleKey: "pa.microphone",
                       icon: "mic", pane: "Privacy_Microphone"),
        TCCServiceInfo(id: "kTCCServiceListenEvent", titleKey: "pa.input",
                       icon: "keyboard", pane: "Privacy_ListenEvent"),
        TCCServiceInfo(id: "kTCCServicePhotos", titleKey: "pa.photos",
                       icon: "photo", pane: "Privacy_Photos"),
        TCCServiceInfo(id: "kTCCServiceMediaLibrary", titleKey: "pa.media",
                       icon: "music.note", pane: "Privacy_MediaLibrary"),
        TCCServiceInfo(id: "kTCCServiceAddressBook", titleKey: "pa.contacts",
                       icon: "person.crop.rectangle", pane: "Privacy_Contacts"),
        TCCServiceInfo(id: "kTCCServiceCalendar", titleKey: "pa.calendars",
                       icon: "calendar", pane: "Privacy_Calendars"),
        TCCServiceInfo(id: "kTCCServiceReminders", titleKey: "pa.reminders",
                       icon: "checklist", pane: "Privacy_Reminders"),
        TCCServiceInfo(id: "kTCCServiceAppleEvents", titleKey: "pa.automation",
                       icon: "gearshape.arrow.triangle.2.circlepath", pane: "Privacy_Automation"),
    ]

    /// Читает системную и пользовательскую базы TCC и возвращает
    /// выданные (allowed) разрешения по известным категориям.
    /// denied = true, если обе базы не прочитались (нет полного доступа к диску).
    static func scanPrivacyAudit() async -> (entries: [AuditEntry], denied: Bool) {
        await Task.detached(priority: .userInitiated) {
            let wanted = Set(privacyServices.map { $0.id })
            let dbPaths = [
                home + "/Library/Application Support/com.apple.TCC/TCC.db",
                "/Library/Application Support/com.apple.TCC/TCC.db",
            ]
            var raw: [(service: String, client: String, type: Int32)] = []
            var seen = Set<String>()
            var anyRead = false

            for path in dbPaths {
                var db: OpaquePointer?
                guard sqlite3_open_v2(path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else { continue }
                anyRead = true
                var stmt: OpaquePointer?
                if sqlite3_prepare_v2(db, "SELECT service, client, client_type, auth_value FROM access",
                                      -1, &stmt, nil) == SQLITE_OK {
                    while sqlite3_step(stmt) == SQLITE_ROW {
                        guard let s = sqlite3_column_text(stmt, 0),
                              let c = sqlite3_column_text(stmt, 1) else { continue }
                        let service = String(cString: s)
                        let auth = sqlite3_column_int(stmt, 3)
                        // 2 — разрешено, 3 — разрешено ограниченно (например, выбранные фото)
                        guard wanted.contains(service), auth == 2 || auth == 3 else { continue }
                        let client = String(cString: c)
                        guard seen.insert(service + "|" + client).inserted else { continue }
                        raw.append((service, client, sqlite3_column_int(stmt, 2)))
                    }
                }
                sqlite3_finalize(stmt)
                sqlite3_close(db)
            }

            let entries: [AuditEntry] = raw.map { item in
                var name = item.client
                var icon: NSImage? = nil
                var appURL: URL? = nil
                if item.type == 0 {
                    // bundle id — ищем установленное приложение
                    appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: item.client)
                } else {
                    // путь к исполняемому файлу — берём его .app-родителя
                    var url = URL(fileURLWithPath: item.client)
                    while url.pathExtension != "app" && url.path != "/" {
                        url = url.deletingLastPathComponent()
                    }
                    if url.pathExtension == "app" { appURL = url }
                }
                if let appURL {
                    if let bundle = Bundle(url: appURL) {
                        name = (bundle.infoDictionary?["CFBundleDisplayName"] as? String)
                            ?? (bundle.infoDictionary?["CFBundleName"] as? String)
                            ?? appURL.deletingPathExtension().lastPathComponent
                    } else {
                        name = appURL.deletingPathExtension().lastPathComponent
                    }
                    icon = NSWorkspace.shared.icon(forFile: appURL.path)
                }
                return AuditEntry(service: item.service, client: item.client, name: name, icon: icon)
            }
            return (entries, !anyRead)
        }.value
    }
}
