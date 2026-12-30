import Foundation

/// 映像配信方式（低遅延な WebRTC H.264、または互換性重視の MJPEG フォールバック）。
public enum StreamMode: String, Equatable {
    case webrtc
    case mjpeg
}

/// メニューバーおよび永続化で利用する 4:3 解像度プリセット定義。
/// 解像度・FPS・ビットレートをセットで管理し、設定の不整合を防ぐ。
public struct DisplayPreset: Equatable {
    public let title: String
    public let width: Int
    public let height: Int
    public let fps: Int
    public let bitrateKbps: Int

    public static let all: [DisplayPreset] = [
        DisplayPreset(title: "1024 × 768 (Fast)", width: 1024, height: 768, fps: 60, bitrateKbps: 6000),
        DisplayPreset(title: "1280 × 960 (Smooth)", width: 1280, height: 960, fps: 60, bitrateKbps: 8000),
        DisplayPreset(title: "1536 × 1152 (Balanced)", width: 1536, height: 1152, fps: 30, bitrateKbps: 10000),
        DisplayPreset(title: "2048 × 1536 (Sharp)", width: 2048, height: 1536, fps: 30, bitrateKbps: 18000)
    ]
}

/// CLI 引数とメニューバー設定を統合して保持するアプリ実行設定。
public struct AppConfig: Equatable {
    public var width: Int = 1280
    public var height: Int = 960
    public var fps: Int = 60
    public var bitrateKbps: Int = 8000
    public var jpegQuality: Double = 0.65
    public var port: UInt16 = 8080
    public var hiDPI: Bool = false
    public var displayName: String = "iPad Air 2"
    public var mode: StreamMode = .webrtc
    public var inputEnabled: Bool = true
    public var menubar: Bool = false

    public init(
        width: Int = 1280,
        height: Int = 960,
        fps: Int = 60,
        bitrateKbps: Int = 8000,
        jpegQuality: Double = 0.65,
        port: UInt16 = 8080,
        hiDPI: Bool = false,
        displayName: String = "iPad Air 2",
        mode: StreamMode = .webrtc,
        inputEnabled: Bool = true,
        menubar: Bool = false
    ) {
        self.width = width
        self.height = height
        self.fps = fps
        self.bitrateKbps = bitrateKbps
        self.jpegQuality = jpegQuality
        self.port = port
        self.hiDPI = hiDPI
        self.displayName = displayName
        self.mode = mode
        self.inputEnabled = inputEnabled
        self.menubar = menubar
    }

    /// プリセットの解像度・FPS・ビットレートのみを上書きする（ポートや表示名などは維持）。
    public mutating func apply(preset: DisplayPreset) {
        width = preset.width
        height = preset.height
        fps = preset.fps
        bitrateKbps = preset.bitrateKbps
    }

    /// コマンドライン引数を解析して設定を生成する。
    /// `-h` / `--help` が指定された場合はヘルプ表示の合図として `nil` を返す。
    public static func parse(arguments: [String]) throws -> AppConfig? {
        var config = AppConfig()
        var index = 0

        while index < arguments.count {
            let arg = arguments[index]
            switch arg {
            case "-h", "--help":
                return nil
            case "--width":
                config.width = try requireInt(arguments, after: &index, name: arg)
            case "--height":
                config.height = try requireInt(arguments, after: &index, name: arg)
            case "--fps":
                config.fps = try requireInt(arguments, after: &index, name: arg)
            case "--bitrate":
                config.bitrateKbps = try requireInt(arguments, after: &index, name: arg)
            case "--quality":
                config.jpegQuality = try requireDouble(arguments, after: &index, name: arg)
            case "--port":
                let value = try requireInt(arguments, after: &index, name: arg)
                guard (1...65535).contains(value) else {
                    throw ConfigError.invalidValue("--port must be between 1 and 65535.")
                }
                config.port = UInt16(value)
            case "--name":
                config.displayName = try requireString(arguments, after: &index, name: arg)
            case "--mode":
                let raw = try requireString(arguments, after: &index, name: arg).lowercased()
                guard let mode = StreamMode(rawValue: raw) else {
                    throw ConfigError.invalidValue("--mode must be 'webrtc' or 'mjpeg', got '\(raw)'.")
                }
                config.mode = mode
            case "--hidpi":
                config.hiDPI = true
            case "--no-input":
                config.inputEnabled = false
            case "--menubar":
                config.menubar = true
            default:
                throw ConfigError.unknownArgument(arg)
            }
            index += 1
        }

        try config.validate()
        return config
    }

    /// 非現実的な解像度やビットレートによるエンコーダ/キャプチャの初期化失敗を事前に防ぐ。
    public func validate() throws {
        guard (320...4096).contains(width), (240...3072).contains(height) else {
            throw ConfigError.invalidValue("Resolution must be within 320x240 to 4096x3072.")
        }
        guard (1...60).contains(fps) else {
            throw ConfigError.invalidValue("--fps must be between 1 and 60.")
        }
        guard (500...40000).contains(bitrateKbps) else {
            throw ConfigError.invalidValue("--bitrate must be between 500 and 40000 kbps.")
        }
        guard (0.1...1.0).contains(jpegQuality) else {
            throw ConfigError.invalidValue("--quality must be between 0.1 and 1.0.")
        }
        guard !displayName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw ConfigError.invalidValue("--name must not be empty.")
        }
    }

    public static let usageText = """
    Usage: AirPane [options]

    Options:
      --menubar            Run as a macOS menu bar app (with QR code & presets)
      --mode <mode>        Default viewer mode: webrtc or mjpeg (default: webrtc)
      --width <px>         Virtual display width (default: 1280)
      --height <px>        Virtual display height (default: 960)
      --fps <1-60>         Target frame rate (default: 60)
      --bitrate <kbps>     WebRTC H.264 max bitrate in kbps (default: 8000)
      --quality <0.1-1>    MJPEG fallback compression quality (default: 0.65)
      --port <1-65535>     HTTP server port (default: 8080)
      --name <text>        Display name in System Settings (default: "iPad Air 2")
      --hidpi              Enable 2x HiDPI backing scale
      --no-input           Disable touch input injection from iPad
      -h, --help           Show this help message

    Presets for iPad Air 2 (4:3, WebRTC H.264):
      Smooth:   --width 1280 --height 960 --fps 60 --bitrate 8000
      Balanced: --width 1536 --height 1152 --fps 30 --bitrate 10000
      Sharp:    --width 2048 --height 1536 --fps 30 --bitrate 18000
    """

    private static func requireString(_ args: [String], after index: inout Int, name: String) throws -> String {
        index += 1
        guard index < args.count else {
            throw ConfigError.missingValue(name)
        }
        return args[index]
    }

    private static func requireInt(_ args: [String], after index: inout Int, name: String) throws -> Int {
        let raw = try requireString(args, after: &index, name: name)
        guard let value = Int(raw) else {
            throw ConfigError.invalidValue("\(name) expects an integer, got '\(raw)'.")
        }
        return value
    }

    private static func requireDouble(_ args: [String], after index: inout Int, name: String) throws -> Double {
        let raw = try requireString(args, after: &index, name: name)
        guard let value = Double(raw) else {
            throw ConfigError.invalidValue("\(name) expects a number, got '\(raw)'.")
        }
        return value
    }
}

public enum ConfigError: LocalizedError, Equatable {
    case unknownArgument(String)
    case missingValue(String)
    case invalidValue(String)

    public var errorDescription: String? {
        switch self {
        case .unknownArgument(let arg):
            return "Unknown argument: \(arg)"
        case .missingValue(let name):
            return "Missing value for \(name)"
        case .invalidValue(let message):
            return message
        }
    }
}
