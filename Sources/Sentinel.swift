import Foundation
import AppKit
import UserNotifications

/// Sentinel: следит за Корзиной. Как только туда попадает .app —
/// ищем его остатки и предлагаем дочистить (уведомление + лист очистки).
///
/// Реализация: DispatchSource поверх дескриптора папки ~/.Trash —
/// дёшево (нет постоянного поллинга, ~0 МБ на холостом ходу).
/// Свои же удаления (через MacCleaner) пропускаем — о них и так известно.
@MainActor
final class SentinelMonitor {
    static let shared = SentinelMonitor()

    private var source: DispatchSourceFileSystemObject?
    private var debounce: Task<Void, Never>?
    /// Про какие bundle id уже сообщали недавно (bundleID → дата) —
    /// чтобы не спамить, если приложение восстановили и снова удалили
    private var notifiedAt: [String: Date] = [:]
    /// Приложения из Корзины, по которым уже отправили уведомление
    /// и ждём действия пользователя (bundleID → запись)
    private var pending: [String: AppEntry] = [:]

    private var enabled: Bool {
        CleanerViewModel.shared?.sentinelEnabled ?? true
    }

    func start() {
        guard source == nil else { return }
        let fd = open(Scanner.trashDir, O_EVTONLY)
        guard fd >= 0 else { return }   // нет доступа к Корзине — молча не работаем
        let src = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd,
                                                            eventMask: .write, queue: .main)
        src.setEventHandler { [weak self] in
            Task { @MainActor in self?.scheduleCheck() }
        }
        src.setCancelHandler { close(fd) }
        source = src
        src.resume()
    }

    func stop() {
        source?.cancel()
        source = nil
        debounce?.cancel()
        debounce = nil
    }

    /// События в Корзине идут пачками (перетащили несколько файлов) —
    /// ждём 3 секунды тишины и проверяем один раз
    private func scheduleCheck() {
        debounce?.cancel()
        debounce = Task { @MainActor in
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled else { return }
            await self.checkTrash()
        }
    }

    private func checkTrash() async {
        guard enabled else { return }
        let fm = FileManager.default
        guard let names = try? fm.contentsOfDirectory(atPath: Scanner.trashDir) else { return }
        let apps = names.filter { $0.hasSuffix(".app") }
        guard !apps.isEmpty else { return }

        let selfTrashed = CleanerViewModel.shared?.recentlyTrashedApps ?? []
        for name in apps {
            let path = Scanner.trashDir + "/" + name
            if selfTrashed.contains(name) { continue }   // удалили через нас — остатки уже предложены
            let url = URL(fileURLWithPath: path)
            let bundle = Bundle(url: url)
            let bundleID = bundle?.bundleIdentifier ?? name
            // Уже сообщали про этот bundle id в последний час
            if let when = notifiedAt[bundleID], Date().timeIntervalSince(when) < 3600 { continue }

            let appName = (bundle?.infoDictionary?["CFBundleDisplayName"] as? String)
                ?? (bundle?.infoDictionary?["CFBundleName"] as? String)
                ?? url.deletingPathExtension().lastPathComponent
            let entry = AppEntry(url: url, name: appName, bundleID: bundleID,
                                 size: await Scanner.duSize(path),
                                 icon: NSWorkspace.shared.icon(forFile: path))
            let leftovers = await Scanner.findLeftovers(of: entry)
            guard !leftovers.isEmpty else { continue }

            notifiedAt[bundleID] = Date()
            pending[bundleID] = entry
            notify(app: entry, leftovers: leftovers)
        }
    }

    private func notify(app: AppEntry, leftovers: [CleanItem]) {
        let total = leftovers.reduce(UInt64(0)) { $0 + $1.size }
        let content = UNMutableNotificationContent()
        content.title = L10n.shared.f("stn.title", app.name)
        content.body = L10n.shared.f("stn.body", leftovers.count, Format.bytes(total))
        content.sound = .default
        let req = UNNotificationRequest(identifier: "sentinel-\(app.bundleID)",
                                        content: content, trigger: nil)
        Task { try? await UNUserNotificationCenter.current().add(req) }
    }

    /// Клик по уведомлению: открываем раздел «Приложения» и показываем лист
    /// очистки остатков (само приложение уже в Корзине — удаляем только данные)
    func openCleanup(bundleID: String) {
        guard let app = pending[bundleID] ?? fallbackEntry(bundleID) else { return }
        MenuBarController.shared.openApp()
        guard let model = CleanerViewModel.shared else { return }
        model.section = .apps
        Task { @MainActor in
            // Даём разделу открыться и повесить sheet
            try? await Task.sleep(for: .milliseconds(400))
            await model.prepareLeftoversCleanup(app)
        }
    }

    /// Приложение могло уйти из pending (перезапуск и т.п.) — пробуем найти в Корзине
    private func fallbackEntry(_ bundleID: String) -> AppEntry? {
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: Scanner.trashDir)
        else { return nil }
        for name in names where name.hasSuffix(".app") {
            let url = URL(fileURLWithPath: Scanner.trashDir + "/" + name)
            if Bundle(url: url)?.bundleIdentifier == bundleID {
                return AppEntry(url: url,
                                name: url.deletingPathExtension().lastPathComponent,
                                bundleID: bundleID, size: 0,
                                icon: NSWorkspace.shared.icon(forFile: url.path))
            }
        }
        return nil
    }
}
