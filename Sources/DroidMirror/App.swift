import AppKit
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    var model: AppModel?

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationWillTerminate(_ notification: Notification) {
        MainActor.assumeIsolated { model?.session?.stop() }
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        MainActor.assumeIsolated { model?.syncClipboardToPhone(paste: false) }
    }
}

@main
struct DroidMirrorApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var model = AppModel()

    var body: some Scene {
        Window("DroidMirror", id: "main") {
            RootView(model: model)
                .onAppear {
                    delegate.model = model
                    DebugHooks.install(model: model)
                }
        }
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentSize)
        .commands { MirrorCommands(model: model) }

        MenuBarExtra {
            MenuBarContent(model: model)
        } label: {
            Image(systemName: model.phase == .mirroring ? "smartphone" : "smartphone")
                .symbolVariant(model.phase == .mirroring ? .fill : .none)
        }

        Settings { SettingsView() }
    }
}

struct MirrorCommands: Commands {
    @ObservedObject var model: AppModel

    var body: some Commands {
        CommandGroup(replacing: .newItem) {}
        CommandMenu("Phone") {
            Button("Home") { model.home() }.keyboardShortcut("1")
            Button("Recent Apps") { model.appSwitcher() }.keyboardShortcut("2")
            Button("Notifications") { model.notifications() }.keyboardShortcut("3")
            Button("Quick Settings") { model.quickSettings() }.keyboardShortcut("4")
            Button("Back") { model.back() }.keyboardShortcut("[")
            Toggle("Keep Phone Awake (Caffeine)", isOn: $model.caffeine)
                .keyboardShortcut("k", modifiers: [.command, .shift])
            Divider()
            Button("Take Screenshot") { model.screenshot() }
                .keyboardShortcut("s", modifiers: [.command, .shift])
                .disabled(model.phase != .mirroring)
            Divider()
            Button("Volume Up") { model.volume(up: true) }.keyboardShortcut(.upArrow, modifiers: [.command, .option])
            Button("Volume Down") { model.volume(up: false) }.keyboardShortcut(.downArrow, modifiers: [.command, .option])
            Divider()
            Button("Disconnect") { model.disconnect() }
                .keyboardShortcut("d", modifiers: [.command, .shift])
                .disabled(model.phase != .mirroring)
            Button("Pair New Phone…") { model.beginPairing() }
        }
        CommandGroup(after: .toolbar) {
            Button("Larger") { model.scale = min(model.scale + 0.1, 1.6) }.keyboardShortcut("+")
            Button("Smaller") { model.scale = max(model.scale - 0.1, 0.6) }.keyboardShortcut("-")
            Button("Actual Size") { model.scale = 1 }.keyboardShortcut("0")
        }
    }
}

struct MenuBarContent: View {
    @ObservedObject var model: AppModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        if model.phase == .mirroring {
            Text("Mirroring \(model.deviceName)")
            Button("Disconnect") { model.disconnect() }
        } else {
            ForEach(model.devices) { d in
                Button("Connect to \(d.displayName)") {
                    model.connect(d)
                    show()
                }
            }
            Button("Pair New Phone…") {
                model.beginPairing()
                show()
            }
        }
        Divider()
        Button("Show Window") { show() }
        SettingsLink { Text("Settings…") }
        Divider()
        Button("Quit DroidMirror") { NSApp.terminate(nil) }.keyboardShortcut("q")
    }

    private func show() {
        openWindow(id: "main")
        NSApp.activate(ignoringOtherApps: true)
    }
}
