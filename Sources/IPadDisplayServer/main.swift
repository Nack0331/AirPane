import AppKit
import Foundation

// ターミナルや `swift run` 実行時にログをバッファリングせず即時出力するため。
setbuf(stdout, nil)

let rawArgs = Array(CommandLine.arguments.dropFirst())
let config: AppConfig
do {
    guard let parsed = try AppConfig.parse(arguments: rawArgs) else {
        print(AppConfig.usageText)
        exit(0)
    }
    config = parsed
} catch {
    fputs("Error: \(error.localizedDescription)\n\n\(AppConfig.usageText)\n", stderr)
    exit(1)
}

// `.app` バンドルを引数なしで起動した場合（Finder/Spotlight 起動）は自動でメニューバー常駐モードにし、前回プリセットを復元する。
let isAppBundle = Bundle.main.bundlePath.hasSuffix(".app")
let useMenuBar = config.menubar || (isAppBundle && rawArgs.isEmpty)
let controller = DisplayController(config: config, restoreSavedPreset: useMenuBar && rawArgs.isEmpty)

if useMenuBar {
    let app = NSApplication.shared
    let delegate = MenuBarAppDelegate(controller: controller)
    app.delegate = delegate
    app.run()
} else {
    var signalSources: [DispatchSourceSignal] = []
    var isShuttingDown = false

    // Ctrl+C や kill 終了時に仮想ディスプレイを確実に破棄できるよう、SIGINT/SIGTERM を捕捉してクリーンアップする。
    func installSignalHandler(for sig: Int32) {
        signal(sig, SIG_IGN)
        let source = DispatchSource.makeSignalSource(signal: sig, queue: .main)
        source.setEventHandler {
            guard !isShuttingDown else { return }
            isShuttingDown = true
            print("\nShutting down...")
            Task {
                await controller.stop()
                exit(0)
            }
        }
        source.resume()
        signalSources.append(source)
    }

    installSignalHandler(for: SIGINT)
    installSignalHandler(for: SIGTERM)

    Task {
        do {
            try await controller.start()
            print("[ready] Press Ctrl+C to stop.")
        } catch {
            fputs("Fatal error: \(error.localizedDescription)\n", stderr)
            await controller.stop()
            exit(1)
        }
    }

    RunLoop.main.run()
}
