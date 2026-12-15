import Foundation
import AppKit
import UserNotifications

/// Системные уведомления: новая версия приложения и умное напоминание
/// «накопилось X ГБ мусора». Клик по уведомлению открывает главное окно.
@MainActor
@Observable
final class NotificationManager: NSObject, UNUserNotificationCenterDelegate {
    static let shared = NotificationManager()

    /// Порог мусора для напоминания — 2 ГБ
    static let cleanableThreshold: UInt64 = 2 * 1024 * 1024 * 1024
    /// Напоминание не чаще раза в сутки
    static let cleanableCooldown: TimeInterval = 24 * 3600

    /// Системное разрешение на уведомления отозвано (для предупреждения в Настройках)
    var systemNotificationsDenied = false

    private var timers: [Timer] = []

    func setup() {
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        Task {
            _ = try? await center.requestAuthorization(options: [.alert, .sound])
            await refreshAuthorization()
        }

        // Обновления: периодическая фоновая проверка раз в час
        // (проверка при запуске уже делает AppMain; лимит GitHub API — 60/час с IP)
        timers.append(Timer.scheduledTimer(withTimeInterval: 3600, repeats: true) { _ in
            Task { await UpdateChecker.shared.check(silent: true) }
        })

        // Напоминание о мусоре: первая проверка через 90 секунд после запуска,
        // далее раз в 3 часа (суточный лимит всё равно режет частоту)
        timers.append(Timer.scheduledTimer(withTimeInterval: 90, repeats: false) { [weak self] _ in
            Task { @MainActor in await self?.checkCleanable() }
        })
        timers.append(Timer.scheduledTimer(withTimeInterval: 3 * 3600, repeats: true) { [weak self] _ in
            Task { @MainActor in await self?.checkCleanable() }
        })
    }

    /// Новая версия найдена: бейдж на иконке в Dock + уведомление (один раз на версию)
    func notifyUpdate(version: String) {
        NSApp.dockTile.badgeLabel = "1"
        guard CleanerViewModel.shared?.notifyUpdates ?? true else { return }
        let lastNotified = UserDefaults.standard.string(forKey: "notifyUpdateLastVersion")
        guard lastNotified != version else { return }   // про эту версию уже сообщали
        let content = UNMutableNotificationContent()
        content.title = L10n.shared.f("ntf.update.title", version)
        content.body = L10n.shared.t("ntf.update.body")
        content.sound = .default
        let req = UNNotificationRequest(identifier: "update-\(version)", content: content, trigger: nil)
        Task {
            let center = UNUserNotificationCenter.current()
            let settings = await center.notificationSettings()
            // Нет разрешения — не помечаем как уведомлённую: вдруг включат позже
            guard settings.authorizationStatus == .authorized
                    || settings.authorizationStatus == .provisional else { return }
            do {
                try await center.add(req)
                // Помечаем только после успешной постановки в очередь —
                // иначе при сбое доставки ретрая бы не было
                UserDefaults.standard.set(version, forKey: "notifyUpdateLastVersion")
            } catch { /* не помечаем — попробуем при следующей проверке */ }
        }
    }

    /// Текущая версия — последняя: снимаем бейдж Dock
    func clearUpdateBadge() {
        NSApp.dockTile.badgeLabel = nil
    }

    /// Обновить статус системного разрешения (для предупреждения в Настройках)
    func refreshAuthorization() async {
        let s = await UNUserNotificationCenter.current().notificationSettings()
        systemNotificationsDenied = (s.authorizationStatus == .denied)
    }

    /// Периодическая проверка: сколько можно освободить прямо сейчас.
    /// Считаем только быстрые категории: Корзина, кэши, логи, старые загрузки.
    func checkCleanable() async {
        guard CleanerViewModel.shared?.notifyCleanable ?? true else { return }
        let last = UserDefaults.standard.double(forKey: "notifyCleanableLast")
        guard Date().timeIntervalSince1970 - last > Self.cleanableCooldown else { return }
        async let trash = Scanner.duSize(Scanner.trashDir)
        async let caches = Scanner.duSize(Scanner.home + "/Library/Caches")
        async let logs = Scanner.duSize(Scanner.home + "/Library/Logs")
        let old = await Scanner.scanOldDownloads().reduce(UInt64(0)) { $0 + $1.size }
        let total = await trash + caches + logs + old
        guard total >= Self.cleanableThreshold else { return }
        UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: "notifyCleanableLast")
        let content = UNMutableNotificationContent()
        content.title = L10n.shared.t("ntf.cleanable.title")
        content.body = L10n.shared.f("ntf.cleanable.body", Format.bytes(total))
        content.sound = .default
        let req = UNNotificationRequest(identifier: "cleanable", content: content, trigger: nil)
        try? await UNUserNotificationCenter.current().add(req)
    }

    /// Показывать баннеры даже когда приложение активно.
    /// Без этого macOS глушит уведомления от frontmost-приложения,
    /// а проверка обновлений как раз срабатывает при запуске.
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .sound, .list]
    }

    /// Клик по уведомлению: «sentinel-…» — лист очистки остатков,
    /// «cleanable» — раздел «Системный мусор», остальное — просто главное окно
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            didReceive response: UNNotificationResponse) async {        let id = response.notification.request.identifier
        await MainActor.run {
            if id.hasPrefix("sentinel-") {
                let bundleID = String(id.dropFirst("sentinel-".count))
                SentinelMonitor.shared.openCleanup(bundleID: bundleID)
            } else if id == "cleanable" {
                MenuBarController.shared.openApp()
                CleanerViewModel.shared?.section = .junk
            } else {
                MenuBarController.shared.openApp()
            }
        }
    }
}
