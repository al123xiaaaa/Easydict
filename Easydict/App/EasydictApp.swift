//
//  EasydictApp.swift
//  Easydict
//
//  Created by Kyle on 2023/12/28.
//  Copyright © 2023 izual. All rights reserved.
//

import Combine
import Darwin
import Defaults
import Sparkle
import SwiftUI

// MARK: - EasydictEntry

@main
enum EasydictEntry {
    @MainActor
    static func main() {
        LocalizedBundle.install()
        AppPathMigration.prepareForLaunch()
        LaunchArguments.handleLaunch()

        // Ignore SIGPIPE before starting crash services so broken pipes/sockets return EPIPE
        // instead of terminating the process, and Sentry preserves SIG_IGN.
        signal(SIGPIPE, SIG_IGN)
        AnalyticsService.setupCrashService()
        AnalyticsService.logAppInfo()

        // Workaround for macOS 26 Tahoe WindowServer high GPU load: NSWindow subclasses
        // that directly override `_cornerMask` defeat AppKit's mask cache and force the
        // compositor to re-render every frame. Must run before any window is created.
        // See https://github.com/electron/electron/issues/48311
        if #available(macOS 26, *) {
            WindowServerPatch.restoreCornerMask()
        }

        // Workaround for macOS 26 Tahoe: AppKit's AutoFill heuristics launch
        // a per-app "AutoFill" helper process (SafariPlatformSupport.Helper)
        // on text input. Easydict needs no system AutoFill suggestions, so
        // disable the heuristics to keep that helper from spawning.
        if #available(macOS 26, *) {
            UserDefaults.standard.register(
                defaults: ["NSAutoFillHeuristicsEnabled": false]
            )
        }

        // app launch
        if #available(macOS 14.0, *) {
            EasydictApp.main()
        } else {
            LegacyEasydictApp.main()
        }
    }
}

// MARK: - SettingsWindowOpener

@MainActor
private enum SettingsWindowOpener {
    // MARK: Internal

    static func register(_ action: @escaping @MainActor () -> ()) {
        openAction = action
    }

    static func open() {
        logInfo("Open App Settings")
        NSApp.activateApp()

        if let openAction {
            openAction()
        } else if #available(macOS 14.0, *) {
            EnvironmentValues().openSettings()
        } else {
            NSApp.sendAction(Selector(("showSettingsWindow:")), to: nil, from: nil)
        }

        DispatchQueue.main.async {
            bringSettingsWindowToFront()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
            bringSettingsWindowToFront()
        }
    }

    // MARK: Private

    private static var openAction: (@MainActor () -> ())?

    private static func bringSettingsWindowToFront() {
        NSApp.activateApp()
        guard let window = NSApp.windows.first(where: {
            $0.identifier?.rawValue == "com_apple_SwiftUI_Settings_window"
        }) else {
            return
        }
        window.makeKeyAndOrderFront(nil)
        window.orderFrontRegardless()
    }
}

// MARK: - EasydictAppLifecycle

private enum EasydictAppLifecycle {
    // MARK: Internal

    /// Register once per process, independently of view visibility or App reconstruction.
    /// AppKit posts these notifications on the main thread; keep termination delivery synchronous.
    static let subscriptions: [AnyCancellable] = [
        NotificationCenter.default.publisher(for: NSApplication.didFinishLaunchingNotification)
            .first()
            .sink { _ in
                MainActor.assumeIsolated {
                    performPostLaunchTasks()
                }
            },
        NotificationCenter.default.publisher(for: .serviceHasUpdated)
            .receive(on: DispatchQueue.main)
            .sink { _ in
                MainActor.assumeIsolated { CLIService.updateRuntimes() }
            },
        NotificationCenter.default.publisher(for: .openSettings)
            .receive(on: DispatchQueue.main)
            .sink { _ in
                MainActor.assumeIsolated {
                    // Wait one runloop turn so NSMenu teardown completes before activating Settings.
                    DispatchQueue.main.async {
                        SettingsWindowOpener.open()
                    }
                }
            },
        NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)
            .first()
            .sink { _ in
                MainActor.assumeIsolated {
                    performTerminationTasks()
                }
            },
    ]

    static func initialize() {
        QueryRecordManager.migrateQueryRecordsPreferenceIfNeeded()
        _ = subscriptions
    }

    // MARK: Private

    @MainActor
    private static func performPostLaunchTasks() {
        ClaudeCodeService.catalogStore.startAutomaticRefresh()
        GitHubCopilotService.catalogStore.startAutomaticRefresh()
        CodexService.catalogStore.startAutomaticRefresh()
        CLIService.updateRuntimes()
        AntigravityCLIService.catalogStore.startAutomaticRefresh()
        Task.detached(priority: .utility) {
            CrashReportArchiver.shared.archiveSystemCrashReports()
            try? await Task.sleep(for: .seconds(20))
            CrashReportArchiver.shared.archiveSystemCrashReports()
        }
    }

    /// Persist queued writes synchronously; an asynchronous task may not run before exit.
    @MainActor
    private static func performTerminationTasks() {
        ClaudeCodeService.catalogStore.stopAutomaticRefresh()
        GitHubCopilotService.catalogStore.stopAutomaticRefresh()
        CodexService.catalogStore.stopAutomaticRefresh()
        AntigravityCLIService.catalogStore.stopAutomaticRefresh()
        ClaudeCodeRunner.configure(enabled: false)
        CodexAppServer.shared.shutdownSync()
        GitHubCopilotACPClient.shared.shutdownSync()
        AntigravityCLI.shutdownSync()
        VocabularyNotebookService.shared.flush()
    }
}

// MARK: - EasydictScenes

private struct EasydictScenes: Scene {
    // MARK: Internal

    var body: some Scene {
        MenuBarExtra(isInserted: $hideMenuBar.toggledValue) {
            MenuItemView()
                .appLanguage()
        } label: {
            Label {
                Text("Easydict")
            } icon: {
                Image(menuBarIcon.rawValue)
                    .resizable()
                    .renderingMode(BuildConfig.isDebug ? .original : .template)
                    .scaledToFit()
            }
            .help("Easydict 🍃")
        }
        .menuBarExtraStyle(.menu)

        Settings {
            SettingView()
                .appLanguage()
        }
        .commands {
            EasydictMainMenu() // main menu
        }
    }

    // MARK: Private

    // Use `@Default` will cause a purple warning and continuously call `set` of it.
    // I'm not sure why. Just leave `AppStorage` here.
    @AppStorage(Defaults.Key<Bool>.hideMenuBarIcon.name)
    private var hideMenuBar = Defaults.Key<Bool>.hideMenuBarIcon.defaultValue

    @Default(.selectedMenuBarIcon) private var menuBarIcon
}

// MARK: - EasydictApp

@available(macOS 14.0, *)
struct EasydictApp: App {
    // MARK: Lifecycle

    init() {
        EasydictAppLifecycle.initialize()
    }

    // MARK: Internal

    var body: some Scene {
        let action = openSettings
        SettingsWindowOpener.register { action() }
        return EasydictScenes()
    }

    // MARK: Private

    @Environment(\.openSettings) private var openSettings
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate
}

// MARK: - LegacyEasydictApp

struct LegacyEasydictApp: App {
    // MARK: Lifecycle

    init() {
        EasydictAppLifecycle.initialize()
    }

    // MARK: Internal

    var body: some Scene {
        EasydictScenes()
    }

    // MARK: Private

    @NSApplicationDelegateAdaptor private var delegate: AppDelegate
}

extension Bool {
    var toggledValue: Bool {
        get { !self }
        mutating set { self = newValue.toggledValue }
    }
}

// MARK: - MenuBarIconType

enum MenuBarIconType: String, CaseIterable, Defaults.Serializable, Identifiable {
    case square = "square_menu_bar_icon"
    case rounded = "rounded_menu_bar_icon"

    // MARK: Internal

    var id: Self { self }
}
