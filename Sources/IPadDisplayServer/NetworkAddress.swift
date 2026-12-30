import Darwin
import Foundation

enum NetworkAddress {
    /// QR コードや接続案内でユーザーに提示するため、利用可能なローカル IPv4 アドレスを一覧取得する。
    /// 通常の Mac 環境で Wi-Fi に割り当てられる `en0` を最優先で並べる。
    static func localIPv4Addresses() -> [String] {
        var addresses: [(name: String, ip: String)] = []
        var ifaddr: UnsafeMutablePointer<ifaddrs>?

        guard getifaddrs(&ifaddr) == 0, let firstAddr = ifaddr else {
            return []
        }
        defer { freeifaddrs(ifaddr) }

        var ptr: UnsafeMutablePointer<ifaddrs>? = firstAddr
        while let current = ptr {
            let interface = current.pointee
            let flags = Int32(interface.ifa_flags)
            let isUp = (flags & IFF_UP) != 0
            let isLoopback = (flags & IFF_LOOPBACK) != 0

            if isUp, !isLoopback, let addr = interface.ifa_addr, addr.pointee.sa_family == UInt8(AF_INET) {
                var hostname = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                let result = getnameinfo(
                    addr,
                    socklen_t(addr.pointee.sa_len),
                    &hostname,
                    socklen_t(hostname.count),
                    nil,
                    0,
                    NI_NUMERICHOST
                )
                if result == 0 {
                    let ip = String(cString: hostname)
                    let name = String(cString: interface.ifa_name)
                    // DHCP 失敗時などに割り当てられるリンクローカルアドレス（169.254.x.x）は接続先として無効なため除外する。
                    if !ip.hasPrefix("169.254.") {
                        addresses.append((name: name, ip: ip))
                    }
                }
            }
            ptr = interface.ifa_next
        }

        // en0（通常は Wi-Fi）を先頭にし、複数 NIC 環境でも iPad から到達しやすい IP を既定 URL にする。
        return addresses
            .sorted { lhs, rhs in
                if lhs.name == "en0" && rhs.name != "en0" { return true }
                if rhs.name == "en0" && lhs.name != "en0" { return false }
                return lhs.name < rhs.name
            }
            .map(\.ip)
    }
}
