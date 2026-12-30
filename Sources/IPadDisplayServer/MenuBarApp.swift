import AppKit
import CoreImage
import Foundation

/// Dock 非表示（`LSUIElement`）でメニューバーに常駐する UI デリゲート。
/// 稼働状態の監視、URL コピー、QR コード表示、権限確認、解像度プリセット切替を提供する。
final class MenuBarAppDelegate: NSObject, NSApplicationDelegate {
    private let controller: DisplayController
    private var statusItem: NSStatusItem!
    private var menu: NSMenu!
    private var statusMenuItem: NSMenuItem!
    private var accessibilityMenuItem: NSMenuItem!
    private var toggleMenuItem: NSMenuItem!
    private var urlMenuItem: NSMenuItem!
    private var qrWindow: NSWindow?
    private var qrImageView: NSImageView?
    private var qrURLLabel: NSTextField?
    private var refreshTimer: Timer?
    private var presetItems: [NSMenuItem] = []

    init(controller: DisplayController) {
        self.controller = controller
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // 常駐ツールとして Dock アイコンやアプリスイッチャーに出さないよう accessory ポリシーを指定する。
        NSApp.setActivationPolicy(.accessory)

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.isVisible = true
        if let button = statusItem.button {
            let symbolCandidates = ["ipad.landscape", "ipad", "display"]
            let icon = symbolCandidates.lazy.compactMap {
                NSImage(systemSymbolName: $0, accessibilityDescription: "AirPane")
            }.first
            if let icon {
                icon.isTemplate = true
                button.image = icon
                button.imagePosition = .imageOnly
            } else {
                button.title = "iPad"
            }
            button.toolTip = "AirPane"
        }

        buildMenu()
        statusItem.menu = menu

        controller.onStatusChange = { [weak self] status in
            self?.updateUI(status: status)
        }

        refreshTimer = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: true) { [weak self] _ in
            guard let self else { return }
            self.updateUI(status: self.controller.currentStatus)
        }

        startDisplay()
    }

    func applicationWillTerminate(_ notification: Notification) {
        refreshTimer?.invalidate()
        // アプリ終了時に仮想ディスプレイが WindowServer に残らないよう、停止処理の完了を最大 2 秒待機する。
        let semaphore = DispatchSemaphore(value: 0)
        Task {
            await controller.stop()
            semaphore.signal()
        }
        _ = semaphore.wait(timeout: .now() + 2.0)
    }

    private func buildMenu() {
        menu = NSMenu()

        statusMenuItem = NSMenuItem(title: "起動中...", action: nil, keyEquivalent: "")
        statusMenuItem.isEnabled = false
        menu.addItem(statusMenuItem)

        accessibilityMenuItem = NSMenuItem(title: "アクセシビリティ: 確認中...", action: #selector(requestAccessibility), keyEquivalent: "")
        accessibilityMenuItem.target = self
        menu.addItem(accessibilityMenuItem)

        urlMenuItem = NSMenuItem(title: controller.primaryURL, action: #selector(copyURL), keyEquivalent: "c")
        urlMenuItem.target = self
        menu.addItem(urlMenuItem)

        let qrItem = NSMenuItem(title: "QRコードを表示...", action: #selector(showQRWindow), keyEquivalent: "q")
        qrItem.target = self
        menu.addItem(qrItem)

        menu.addItem(.separator())

        toggleMenuItem = NSMenuItem(title: "停止", action: #selector(toggleServer), keyEquivalent: "s")
        toggleMenuItem.target = self
        menu.addItem(toggleMenuItem)

        let presetRoot = NSMenuItem(title: "解像度プリセット", action: nil, keyEquivalent: "")
        let presetMenu = NSMenu()
        presetItems.removeAll()
        for (index, preset) in DisplayPreset.all.enumerated() {
            let item = NSMenuItem(title: preset.title, action: #selector(selectPreset(_:)), keyEquivalent: "")
            item.target = self
            item.tag = index
            presetMenu.addItem(item)
            presetItems.append(item)
        }
        presetRoot.submenu = presetMenu
        menu.addItem(presetRoot)

        menu.addItem(.separator())

        let quitItem = NSMenuItem(title: "終了", action: #selector(quitApp), keyEquivalent: "q")
        quitItem.target = self
        quitItem.keyEquivalentModifierMask = [.command]
        menu.addItem(quitItem)
    }

    private func updateUI(status: DisplayController.Status) {
        if status.isRunning {
            let peers = status.webrtcPeers + status.mjpegClients
            statusMenuItem.title = "稼働中 · \(status.config.width)×\(status.config.height)@\(status.config.fps) · 接続: \(peers)"
            toggleMenuItem.title = "停止"
            statusItem.button?.appearsDisabled = false
        } else {
            statusMenuItem.title = "停止中"
            toggleMenuItem.title = "開始"
            statusItem.button?.appearsDisabled = true
        }

        urlMenuItem.title = "URLをコピー (\(status.url))"

        if AXIsProcessTrusted() {
            accessibilityMenuItem.title = "アクセシビリティ: 許可済み"
            accessibilityMenuItem.isEnabled = false
        } else {
            accessibilityMenuItem.title = "アクセシビリティ: 未許可（クリックして許可）"
            accessibilityMenuItem.isEnabled = true
        }

        for (index, item) in presetItems.enumerated() {
            let preset = DisplayPreset.all[index]
            let isSelected = preset.width == status.config.width && preset.height == status.config.height && preset.fps == status.config.fps
            item.state = isSelected ? .on : .off
        }
    }

    private func startDisplay() {
        Task {
            do {
                try await controller.start()
            } catch {
                await MainActor.run {
                    self.showError(message: error.localizedDescription)
                }
            }
        }
    }

    @objc private func toggleServer() {
        if controller.isRunning {
            Task { await controller.stop() }
        } else {
            startDisplay()
        }
    }

    @objc private func selectPreset(_ sender: NSMenuItem) {
        guard DisplayPreset.all.indices.contains(sender.tag) else { return }
        let preset = DisplayPreset.all[sender.tag]
        Task {
            do {
                try await controller.switchPreset(preset)
            } catch {
                await MainActor.run {
                    self.showError(message: error.localizedDescription)
                }
            }
        }
    }

    @objc private func copyURL() {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(controller.primaryURL, forType: .string)
    }

    @objc private func showQRWindow() {
        let urlString = controller.primaryURL
        let window = qrWindow ?? createQRWindow()
        qrWindow = window

        qrImageView?.image = makeQRCodeImage(from: urlString, size: 220)
        qrURLLabel?.stringValue = urlString

        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    private func createQRWindow() -> NSWindow {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 300, height: 330),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.title = "iPad Air 2 でスキャン"
        window.isReleasedWhenClosed = false
        window.center()

        let titleLabel = NSTextField(labelWithString: "カメラで読み取って Safari で開く")
        titleLabel.font = .systemFont(ofSize: 13, weight: .medium)
        titleLabel.alignment = .center

        let imageView = NSImageView()
        imageView.imageScaling = .scaleProportionallyUpOrDown
        imageView.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            imageView.widthAnchor.constraint(equalToConstant: 220),
            imageView.heightAnchor.constraint(equalToConstant: 220)
        ])
        qrImageView = imageView

        let urlLabel = NSTextField(labelWithString: controller.primaryURL)
        urlLabel.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        urlLabel.alignment = .center
        urlLabel.isSelectable = true
        qrURLLabel = urlLabel

        let stack = NSStackView(views: [titleLabel, imageView, urlLabel])
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 12
        stack.edgeInsets = NSEdgeInsets(top: 20, left: 20, bottom: 20, right: 20)
        stack.translatesAutoresizingMaskIntoConstraints = false

        let container = NSView(frame: window.contentRect(forFrameRect: window.frame))
        container.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: container.centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: container.centerYAnchor)
        ])
        window.contentView = container
        return window
    }

    /// `CoreImage` の `CIQRCodeGenerator` を用いて、接続 URL から QR コード画像を生成する。
    private func makeQRCodeImage(from text: String, size: CGFloat) -> NSImage? {
        guard let filter = CIFilter(name: "CIQRCodeGenerator") else { return nil }
        filter.setValue(Data(text.utf8), forKey: "inputMessage")
        filter.setValue("M", forKey: "inputCorrectionLevel")
        guard let output = filter.outputImage else { return nil }
        let scaleX = size / output.extent.size.width
        let scaleY = size / output.extent.size.height
        let scaled = output.transformed(by: CGAffineTransform(scaleX: scaleX, y: scaleY))
        let rep = NSCIImageRep(ciImage: scaled)
        let image = NSImage(size: rep.size)
        image.addRepresentation(rep)
        return image
    }

    private func showError(message: String) {
        let alert = NSAlert()
        alert.messageText = "起動エラー"
        alert.informativeText = message
        alert.alertStyle = .warning
        alert.runModal()
    }

    /// 権限リクエストダイアログの表示と同時に、システム設定の「アクセシビリティ」画面を直接開く。
    @objc private func requestAccessibility() {
        InputInjector.requestAccessibilityPermission()
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    @objc private func quitApp() {
        NSApp.terminate(nil)
    }
}
