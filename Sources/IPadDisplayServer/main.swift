import AppKit
import Foundation

// Ensure stdout flushes immediately when run via terminal or swift run.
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
