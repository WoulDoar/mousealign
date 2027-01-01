import Foundation
import Cocoa
import CoreGraphics
import ApplicationServices
import os.log
import Darwin

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var statusItem: NSStatusItem!
    private var settings: SettingsWindowController?
    private let statusMenu = NSMenu()
    private var permissionItem: NSMenuItem!
    private var permissionTimer: Timer?

    func applicationDidFinishLaunching(_ notification: Notification) {
        deduplicateInstances()
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = statusItem.button {
            button.image = makeMenuBarIcon()
        }
        statusMenu.delegate = self
        statusMenu.autoenablesItems = false
        permissionItem = statusMenu.addItem(withTitle: "Запросить права…", action: #selector(requestPermission), keyEquivalent: "")
        permissionItem.target = self
        statusMenu.addItem(withTitle: "Настройки…", action: #selector(openSettings), keyEquivalent: ",").target = self
        statusMenu.addItem(withTitle: "Перезапуск", action: #selector(restart), keyEquivalent: "r").target = self
        statusMenu.addItem(withTitle: "Выход", action: #selector(quit), keyEquivalent: "q").target = self
        statusItem.menu = statusMenu
        refreshPermissionState()
        permissionTimer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in
            self?.refreshPermissionState()
        }
        startWhenTrusted()
        if CommandLine.arguments.contains("--settings") { openSettings() }
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        refreshPermissionState()
    }

    private func refreshPermissionState() {
        let present = statusMenu.index(of: permissionItem) != -1
        if AXIsProcessTrusted() {
            if present { statusMenu.removeItem(permissionItem) }
        } else {
            if !present { statusMenu.insertItem(permissionItem, at: 0) }
        }
    }

    @objc func requestPermission() {
        let modern = URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_Accessibility")
        let legacy = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")
        if let modern, NSWorkspace.shared.open(modern) { return }
        if let legacy { NSWorkspace.shared.open(legacy) }
    }

    @objc func openSettings() {
        DisplayManager.shared.reloadDisplays()
        settings = SettingsWindowController()
        NSApp.activate(ignoringOtherApps: true)
        settings?.showWindow(nil)
        settings?.window?.makeKeyAndOrderFront(nil)
    }

    @objc func quit() {
        let plistPath = NSHomeDirectory() + "/Library/LaunchAgents/ru.wouldoar.mousealign.plist"
        let uid = getuid()
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        process.arguments = ["bootout", "gui/\(uid)", plistPath]
        try? process.run()
        process.waitUntilExit()
        NSApp.terminate(nil)
    }

    @objc func restart() {
        let uid = getuid()
        let label = "ru.wouldoar.mousealign"
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        process.arguments = ["kickstart", "-k", "gui/\(uid)/\(label)"]
        try? process.run()
        process.waitUntilExit()
        NSApp.terminate(nil)
    }
}
