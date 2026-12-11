import SwiftUI
import AppKit
import Carbon

@MainActor final class AppDelegate: NSObject, NSApplicationDelegate {
    static weak var store: BriefingStore?
    static var pendingURL: URL?
    private var quickTaskWindow: NSPanel?
    private var suppressMain = false
    private let initialLaunch = ProcessInfo.processInfo.systemUptime

    func applicationWillFinishLaunching(_ notification: Notification) {
        NSAppleEventManager.shared().setEventHandler(self, andSelector: #selector(openInternetURL(_:reply:)),
                                                     forEventClass: AEEventClass(kInternetEventClass), andEventID: AEEventID(kAEGetURL))
        NotificationCenter.default.addObserver(self, selector: #selector(mainWindowOpened(_:)), name: NSWindow.didBecomeMainNotification, object: nil)
    }

    @objc private func openInternetURL(_ event: NSAppleEventDescriptor, reply: NSAppleEventDescriptor) {
        guard let value = event.paramDescriptor(forKeyword: AEKeyword(keyDirectObject))?.stringValue, let url = URL(string: value) else { return }
        application(NSApp, open: [url])
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls where url.scheme == "briefing" {
            if url.host == "new-task" {
                suppressMain = suppressMain || ProcessInfo.processInfo.systemUptime - initialLaunch < 3
                if suppressMain { application.windows.filter { $0.canBecomeMain && $0 !== quickTaskWindow }.forEach { $0.orderOut(nil) } }
                openQuickTask()
            } else {
                suppressMain = false
                Self.pendingURL = url
                NotificationCenter.default.post(name: .init("briefing.openSection"), object: url)
                showMain()
            }
        }
    }

    @objc private func mainWindowOpened(_ notification: Notification) {
        guard suppressMain, let window = notification.object as? NSWindow, window !== quickTaskWindow else { return }
        window.orderOut(nil)
    }

    private func openQuickTask() {
        if let window = quickTaskWindow, window.isVisible {
            NSApp.activate()
            window.makeKeyAndOrderFront(nil)
            return
        }
        guard let store = Self.store else { return }
        store.start()
        let window = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 540, height: 500), styleMask: [.titled, .closable, .utilityWindow], backing: .buffered, defer: false)
        window.title = "Новая задача"
        window.isReleasedWhenClosed = false
        window.hidesOnDeactivate = false
        let language = UserDefaults.standard.string(forKey: "appLanguage") == "en" ? "en_US" : "ru_RU"
        window.contentView = NSHostingView(rootView: EditorView(selection: .init(), closeWindow: { [weak self, weak window] in
            window?.close()
            self?.quickTaskWindow = nil
        }).environmentObject(store).environment(\.locale, Locale(identifier: language)))
        window.center()
        quickTaskWindow = window
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
        NSLog("Briefing: quick task editor shown (visible=%d, quick launch=%d)", window.isVisible ? 1 : 0, suppressMain ? 1 : 0)
    }

    private func showMain() {
        NSApp.windows.first(where: { $0.canBecomeMain && $0 !== quickTaskWindow })?.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
    func applicationDidFinishLaunching(_ notification: Notification) { NSApp.setActivationPolicy(.regular) }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        suppressMain = false
        showMain()
        return true
    }
}

@main struct BriefingApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate
    @StateObject private var store: BriefingStore
    @AppStorage("appLanguage") private var language = "ru"

    init() {
        let store = BriefingStore(loadSavedCredentials: !ProcessInfo.processInfo.arguments.contains("--demo"))
        _store = StateObject(wrappedValue: store)
        AppDelegate.store = store
    }

    var body: some Scene {
        Window("blant", id: "main") { RootView(auth: store.auth).environmentObject(store).environment(\.locale, Locale(identifier: language == "en" ? "en_US" : "ru_RU")).id(language) }
            .defaultSize(width: 1260, height: 860)
            .windowStyle(.hiddenTitleBar)
            .commands {
                CommandGroup(replacing: .appSettings) { Button("Настройки…") { NotificationCenter.default.post(name: .openBriefingSettings, object: nil) }.keyboardShortcut(",") }
                CommandGroup(after: .newItem) { Button("Обновить Google") { Task { await store.sync(force: true) } }.keyboardShortcut("r").disabled(!store.auth.connected || store.syncing) }
            }
    }
}
