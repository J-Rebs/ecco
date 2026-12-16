import AppKit
import EccoCore
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    weak var viewModel: AppViewModel?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }

    func applicationWillTerminate(_ notification: Notification) {
        viewModel?.shutdownRuntime()
    }
}

@main
struct EccoApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var viewModel = AppViewModel()

    var body: some Scene {
        WindowGroup {
            EccoThemeRoot(appearance: viewModel.preferences.appearance) {
                MainWindowView(viewModel: viewModel)
            }
            .frame(minWidth: 780, minHeight: 580)
            .onAppear {
                appDelegate.viewModel = viewModel
            }
        }
        .defaultSize(width: 1040, height: 720)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("New Chat") {
                    viewModel.startNewChat()
                }
                .keyboardShortcut("n", modifiers: .command)

                Button("Talk to Ecco") {
                    viewModel.toggleVoiceInput()
                }
                .keyboardShortcut("v", modifiers: [.command, .shift])
            }
        }

        Settings {
            EccoThemeRoot(appearance: viewModel.preferences.appearance) {
                SettingsView(viewModel: viewModel)
            }
        }
    }
}
