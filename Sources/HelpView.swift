import SwiftUI

/// Справка: горячие клавиши, как работает приложение и история версий.
/// Открывается из Настроек кнопкой «Помощь».
struct HelpView: View {
    @Environment(\.dismiss) private var dismiss

    private var l: L10n { L10n.shared }

    var body: some View {
        VStack(spacing: 0) {
            // Шапка
            HStack(spacing: 12) {
                IconTile(symbol: "questionmark.circle", color: Theme.accent, size: 40)
                VStack(alignment: .leading, spacing: 2) {
                    Text(l.t("help.title")).font(.headline)
                    Text("MacCleaner \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "")")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button { dismiss() } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.title2).foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.cancelAction)
            }
            .padding(16)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    shortcutsBlock
                    howBlock
                    changelogBlock
                }
                .padding(20)
            }
        }
        .frame(width: 580, height: 660)
    }

    // MARK: - Горячие клавиши

    private var shortcutsBlock: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(l.t("help.shortcuts"), systemImage: "keyboard")
                .font(.callout.weight(.semibold))
            Card {
                VStack(spacing: 0) {
                    let sections = AppSection.sidebarGroups.flatMap(\.sections) + [.settings]
                    ForEach(Array(sections.enumerated()), id: \.element) { idx, section in
                        if let hint = section.shortcutHint {
                            if idx > 0 { Divider() }
                            shortcutRow(icon: section.icon, title: l.t(section.titleKey), key: hint)
                        }
                    }
                    Divider()
                    shortcutRow(icon: "magnifyingglass", title: l.t("help.search"), key: "⌘F")
                    Divider()
                    shortcutRow(icon: "trash", title: l.t("help.deleteSelected"), key: "⌘⌫")
                }
            }
        }
    }

    private func shortcutRow(icon: String, title: String, key: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.callout)
                .foregroundStyle(Theme.accent)
                .frame(width: 22)
            Text(title).font(.callout)
            Spacer()
            Text(key)
                .font(.callout.monospaced())
                .foregroundStyle(.secondary)
                .padding(.horizontal, 8).padding(.vertical, 3)
                .background(Theme.ghost, in: RoundedRectangle(cornerRadius: 6))
        }
        .padding(.horizontal, 14).padding(.vertical, 8)
    }

    // MARK: - Как это работает

    private var howBlock: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(l.t("help.how"), systemImage: "gearshape.2")
                .font(.callout.weight(.semibold))
            Card {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(0..<5, id: \.self) { i in
                        HStack(alignment: .top, spacing: 10) {
                            Image(systemName: "checkmark.circle.fill")
                                .foregroundStyle(Theme.accent)
                                .font(.callout)
                            Text(l.t("help.how.\(i)"))
                                .font(.callout).foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                .padding(14)
            }
        }
    }

    // MARK: - История версий

    private struct ReleaseNotes {
        let version: String
        let ru: [String]
        let en: [String]
    }

    /// Статический журнал версий (новые сверху); офлайн-доступен
    private static let releases: [ReleaseNotes] = [
        .init(version: "1.13.4",
              ru: ["Исправлено падение после сна: macOS сбрасывает сетевые счётчики, из-за чего скорость сети считалась гигантской и роняла приложение",
                   "Защита от переполнений в форматтере размеров и карте диска"],
              en: ["Fixed a crash after sleep: macOS resets network counters, producing a bogus giant speed value that crashed the app",
                   "Overflow hardening in the size formatter and disk map"]),
        .init(version: "1.13.3",
              ru: ["Системное имя приложения теперь «Mac Cleaner» (было «Чистка Mac») — в Dock, Finder и диалогах macOS"],
              en: ["The app's system name is now \"Mac Cleaner\" (was \"Чистка Mac\") — in the Dock, Finder and macOS dialogs"]),
        .init(version: "1.13.2",
              ru: ["Исправлены уведомления о новых версиях: баннеры теперь показываются, даже когда приложение открыто",
                   "Проверка обновлений — каждый час вместо шести; предупреждение в Настройках, если уведомления запрещены в системе",
                   "Горячие клавиши ⌘1…⌘0 приведены в порядок сайдбара; добавлена эта справка"],
              en: ["Fixed new-version notifications: banners now show even while the app is open",
                   "Update checks run hourly instead of every 6 hours; Settings warn if notifications are disabled system-wide",
                   "Shortcuts ⌘1…⌘0 realigned with the sidebar order; added this help screen"]),
        .init(version: "1.13.1",
              ru: ["Две новые анимированные иконки меню-бара: «Пчёлка» и «Пчёлка в полёте»"],
              en: ["Two new animated menu bar icons: Bee and Bee in flight"]),
        .init(version: "1.13",
              ru: ["Сайдбар сгруппирован: Анализ, Очистка, Приложения, Система"],
              en: ["Sidebar grouped: Analysis, Cleaning, Apps, System"]),
        .init(version: "1.12.3",
              ru: ["Кэш размеров папок сохраняется между запусками — первое сканирование после перезапуска тоже быстрое",
                   "Более равномерное параллельное сканирование"],
              en: ["Folder size cache persists across launches — first scan after restart is fast too",
                   "Smoother parallel scanning"]),
        .init(version: "1.12.2",
              ru: ["Кэш размеров Корзины и приложений — меньше фоновой нагрузки"],
              en: ["Trash and app size caching — less background load"]),
        .init(version: "1.12.1",
              ru: ["Клик по секции в меню-баре открывает нужную вкладку приложения"],
              en: ["Clicking a menu bar section opens the matching app tab"]),
        .init(version: "1.12",
              ru: ["Релиз скорости: кэш классификации файлов, параллельные «Остатки» и дубликаты, быстрая карта диска"],
              en: ["Speed release: file-type cache, parallel leftovers and duplicates, faster disk map"]),
        .init(version: "1.11",
              ru: ["10 новых анимированных иконок меню-бара"],
              en: ["10 new animated menu bar icons"]),
        .init(version: "1.10.1",
              ru: ["Починено определение Bluetooth-устройств; их заряд появился в меню-баре"],
              en: ["Fixed Bluetooth device detection; their charge now shows in the menu bar"]),
        .init(version: "1.10",
              ru: ["Аудит разрешений: какие приложения имеют доступ к камере, микрофону, диску и т.д."],
              en: ["Permission audit: which apps can access camera, microphone, disk, etc."]),
        .init(version: "1.9.2",
              ru: ["Автозапуск при входе в систему"],
              en: ["Launch at login"]),
        .init(version: "1.9.1",
              ru: ["Sentinel: следит за Корзиной и предлагает дочистить остатки удаляемых приложений"],
              en: ["Sentinel: watches the Trash and offers to clean leftovers of trashed apps"]),
        .init(version: "1.9",
              ru: ["Steam-игры в «Системном мусоре», здоровье батареи, заряд Bluetooth-устройств",
                   "Метки типов приложений (iOS / веб / Homebrew)",
                   "Уведомления о новых версиях и умное напоминание о накопившемся мусоре"],
              en: ["Steam games in System Junk, battery health, Bluetooth device charge",
                   "App type badges (iOS / web / Homebrew)",
                   "New-version notifications and smart junk reminders"]),
        .init(version: "1.8.1",
              ru: ["Сканирование библиотеки Steam: размеры игр и остатки"],
              en: ["Steam library scanning: game sizes and leftovers"]),
        .init(version: "1.8",
              ru: ["Статистика «Освобождено за всё время» с графиком, умные советы в Обзоре",
                   "Инкрементальное сканирование, кэши разработчика, остатки удалённых приложений"],
              en: ["All-time freed stats with chart, smart tips in Overview",
                   "Incremental scanning, developer caches, leftovers of removed apps"]),
        .init(version: "1.0–1.7",
              ru: ["Базовый функционал: сканирование и очистка, карта диска, дубликаты, приложения, меню-бар"],
              en: ["Core features: scanning and cleaning, disk map, duplicates, apps, menu bar"]),
    ]

    private var changelogBlock: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(l.t("help.changelog"), systemImage: "clock.arrow.circlepath")
                .font(.callout.weight(.semibold))
            Card {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(Self.releases.enumerated()), id: \.element.version) { idx, rel in
                        if idx > 0 { Divider().padding(.vertical, 4) }
                        HStack(alignment: .top, spacing: 12) {
                            Text(rel.version)
                                .font(.caption.monospaced().weight(.semibold))
                                .foregroundStyle(Theme.accent)
                                .frame(width: 56, alignment: .leading)
                            VStack(alignment: .leading, spacing: 4) {
                                ForEach(l.lang == "ru" ? rel.ru : rel.en, id: \.self) { line in
                                    Text("• " + line)
                                        .font(.caption).foregroundStyle(.secondary)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                        }
                        .padding(.vertical, 6)
                    }
                }
                .padding(14)
            }
        }
    }
}
