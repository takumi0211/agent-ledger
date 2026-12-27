import AppKit
import SwiftUI
import UniformTypeIdentifiers
import LedgerCore

@MainActor final class LedgerDelegate: NSObject, NSApplicationDelegate {
    let model = LedgerModel()
    var item: NSStatusItem!
    let popover = NSPopover()
    var preview: NSWindow?
    var capturePath: String?
    func applicationDidFinishLaunching(_ notification: Notification) {
        let arguments = CommandLine.arguments
        NSApp.setActivationPolicy(.accessory)
        // A changing status-item width moves the popover anchor during period switches.
        item = NSStatusBar.system.statusItem(withLength: 44)
        item.button?.imagePosition = .noImage
        item.button?.alignment = .center
        // Match Room Climate's native status-button typography.
        item.button?.target = self; item.button?.action = #selector(toggle)
        item.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
        popover.behavior = .transient
        popover.contentViewController = NSHostingController(rootView: LedgerView(model: model))
        model.changed = { [weak self] in self?.update() }
        if let index = arguments.firstIndex(of: "--capture"), arguments.count > index + 1 { capturePath = arguments[index + 1] }
        if arguments.contains("--preview") {
            let window = NSWindow(contentViewController: NSHostingController(rootView: LedgerView(model: model)))
            window.title = "Token Ledger"; window.styleMask = [.titled, .closable]
            window.center(); window.makeKeyAndOrderFront(nil); preview = window
            NSApp.activate(ignoringOtherApps: true)
        } else { DispatchQueue.main.async { self.show() } }
        update(); model.start()
    }
    func update() {
        item?.button?.title = model.total.compactMoney
        item?.button?.toolTip = "\(model.period.rawValue) · \(model.total.money) · API equivalent (USD)"
        if model.snapshot != nil, !model.refreshing, let path = capturePath {
            capturePath = nil
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { self.capture(path) }
        }
    }
    func show() {
        guard !popover.isShown, let button = item.button else { return }
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        NSApp.activate(ignoringOtherApps: true)
    }
    @objc func openAgent() {
        let url = Bundle.main.bundleURL.deletingLastPathComponent().appendingPathComponent("Agent.app")
        guard Bundle(url: url)?.bundleIdentifier == "local.ledger.agent" else { NSSound.beep(); return }
        NSWorkspace.shared.open(url)
    }
    @objc func toggle() {
        if NSApp.currentEvent?.type == .rightMouseUp {
            let menu = NSMenu()
            for (title, action) in [("Open Agent", #selector(openAgent)), ("Import Usage JSON…", #selector(importUsage)), ("About CodexBar", #selector(attribution)), ("Quit Token Ledger", #selector(quit))] {
                let entry = NSMenuItem(title: title, action: action, keyEquivalent: ""); entry.target = self; menu.addItem(entry)
            }
            item.menu = menu; item.button?.performClick(nil); item.menu = nil; return
        }
        if popover.isShown { popover.performClose(nil) } else { show() }
    }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool { show(); return true }
    @objc func quit() { NSApp.terminate(nil) }
    @objc func importUsage() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json, .plainText]
        panel.allowsMultipleSelection = false
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try model.importUsage(url) } catch {
            let alert = NSAlert()
            alert.messageText = "Couldn't import usage"
            alert.informativeText = "Choose a Token Ledger usage JSON with the current time zone and machine source."
            alert.runModal()
        }
    }
    @objc func attribution() {
        NSWorkspace.shared.open(Bundle.main.bundleURL.appendingPathComponent("Contents/Resources/NOTICE.txt"))
    }
    func capture(_ path: String) {
        let host = NSHostingView(rootView: LedgerView(model: model))
        host.frame = NSRect(origin: .zero, size: host.fittingSize); host.layoutSubtreeIfNeeded()
        guard let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return }
        host.cacheDisplay(in: host.bounds, to: bitmap)
        try? bitmap.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
    }
}
@main struct TokenLedgerApplication {
    @MainActor static func main() {
        let app = NSApplication.shared
        if CommandLine.arguments.count == 3, CommandLine.arguments[1] == "--import-usage" {
            do { try LedgerModel().importUsage(URL(fileURLWithPath: CommandLine.arguments[2])) }
            catch {
                FileHandle.standardError.write(Data("Could not import usage JSON.\n".utf8))
                exit(1)
            }
            return
        }
        if let index = CommandLine.arguments.firstIndex(of: "--render"), CommandLine.arguments.count > index + 2 {
            // Offscreen native-view rendering for layout QA; no menu item, window or provider scan.
            app.setActivationPolicy(.prohibited)
            let model = LedgerModel()
            guard let data = try? Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[index + 1])),
                  let snapshot = try? JSONDecoder().decode(UsageSnapshot.self, from: data) else { exit(1) }
            model.snapshot = snapshot
            if let limits = CommandLine.arguments.firstIndex(of: "--limits"), CommandLine.arguments.count > limits + 1,
               let data = try? Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[limits + 1])),
               let readings = try? JSONDecoder().decode([QuotaReading].self, from: data) { model.quotaReadings = readings }
            if CommandLine.arguments.contains("--month") { model.period = .month }
            if CommandLine.arguments.contains("--all") { model.period = .all }
            let mode: Breakdown = CommandLine.arguments.contains("--projects") ? .project : CommandLine.arguments.contains("--tasks") ? .task : .model
            if CommandLine.arguments.contains("--example") {
                model.work = .example(snapshot.capturedAt, calendar: snapshot.calendar)
                model.quotaReadings = []
            } else if mode != .model {model.work = (try? WorkLedger().load()) ?? WorkHistory()}
            let selected = CommandLine.arguments.contains("--example") ? "Claude Code1" :
                (CommandLine.arguments.contains("--team") ? model.work.charges.filter{$0.day == ProviderReport.key(Date(),calendar:snapshot.calendar)}.max(by:{$0.amount<$1.amount}).map{model.work.root($0.id)} : nil)
            let host = NSHostingView(rootView: LedgerView(model: model,previewTask:selected,mode:mode)); host.appearance = NSAppearance(named: .darkAqua)
            host.frame = NSRect(origin: .zero, size: host.fittingSize); host.layoutSubtreeIfNeeded()
            guard let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { exit(1) }
            host.cacheDisplay(in: host.bounds, to: bitmap)
            guard let image = bitmap.representation(using: .png, properties: [:]) else { exit(1) }
            do { try image.write(to: URL(fileURLWithPath: CommandLine.arguments[index + 2])) } catch { exit(1) }
            return
        }
        let delegate = LedgerDelegate(); app.delegate = delegate; app.run()
    }
}
