import SwiftUI
import AppKit
import Darwin

final class PomoAppDelegate: NSObject, NSApplicationDelegate {
    private var lockFD: Int32 = -1

    func applicationWillFinishLaunching(_ notification: Notification) {
        let base = FileManager.default.urls(
            for: .applicationSupportDirectory, in: .userDomainMask
        ).first ?? FileManager.default.temporaryDirectory
        let dir = base.appendingPathComponent("pomo", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let lockURL = dir.appendingPathComponent("app.lock")
        lockFD = Darwin.open(lockURL.path, O_CREAT | O_RDWR, 0o600)
        guard lockFD >= 0 else { return }
        if Darwin.lockf(lockFD, F_TLOCK, 0) != 0 {
            let bundleID = Bundle.main.bundleIdentifier ?? ""
            let pid = ProcessInfo.processInfo.processIdentifier
            if let existing = NSRunningApplication
                .runningApplications(withBundleIdentifier: bundleID)
                .first(where: { $0.processIdentifier != pid }) {
                existing.activate(options: [.activateAllWindows])
            }
            Darwin.close(lockFD)
            lockFD = -1
            exit(0)
        }
    }

    deinit {
        if lockFD >= 0 {
            Darwin.close(lockFD)
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }
}

@main
struct PomoMacApp: App {
    @NSApplicationDelegateAdaptor(PomoAppDelegate.self) private var appDelegate
    @StateObject private var viewModel = PomoViewModel()

    var body: some Scene {
        Window("Pomo", id: "main") {
            PomoRootView(vm: viewModel)
                .frame(minWidth: 320, minHeight: 400)
        }
        .defaultSize(width: 620, height: 780)
        .commands {
            CommandGroup(replacing: .newItem) {}
        }

        MenuBarExtra {
            PomoMenuBarView(vm: viewModel)
        } label: {
            PomoMenuBarLabel(vm: viewModel)
        }
        .menuBarExtraStyle(.window)
    }
}
