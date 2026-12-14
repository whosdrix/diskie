import SwiftUI
import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        // Needed when launched as a bare executable (swift run) rather than a bundle.
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        !UserDefaults.standard.bool(forKey: "showMenuBarItem")
    }
}

@main
struct DiskieApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var model = AppModel()
    @AppStorage("showMenuBarItem") private var showMenuBar = true

    var body: some Scene {
        Window("Diskie", id: "main") {
            RootView()
                .environmentObject(model)
                .environmentObject(model.monitor)
                .frame(minWidth: 980, minHeight: 620)
        }
        .defaultSize(width: 1280, height: 800)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Scan Folder…") { model.chooseFolder() }.keyboardShortcut("o")
                if let v = model.monitor.startup {
                    Button("Scan Startup Disk") { model.scan(volume: v) }.keyboardShortcut("o", modifiers: [.command, .shift])
                }
            }
            CommandMenu("Go") {
                ForEach(AppSection.allCases) { sec in
                    Button(sec.title) { model.section = sec }
                        .keyboardShortcut(KeyEquivalent(Character("\(sec.index + 1)")))
                        .disabled(model.session?.phase != .ready)
                }
            }
        }

        Settings {
            SettingsView()
        }

        MenuBarExtra(isInserted: $showMenuBar) {
            MenuBarView().environmentObject(model.monitor)
        } label: {
            MenuBarLabel(monitor: model.monitor)
        }
        .menuBarExtraStyle(.window)
    }
}

struct MenuBarLabel: View {
    @ObservedObject var monitor: VolumeMonitor
    var body: some View {
        HStack(spacing: 4) {
            Image(nsImage: DiskieMarkGeometry.templateImage(size: 15))
            if let v = monitor.startup {
                Text(Fmt.size(v.available)).monospacedDigit()
            }
        }
        .accessibilityLabel(monitor.startup.map { "Diskie, \(Fmt.size($0.available)) free" } ?? "Diskie")
    }
}

extension AppSection {
    var index: Int { AppSection.allCases.firstIndex(of: self) ?? 0 }
}
