import Foundation

/// A device preference, separate from subscriptions. Never opt into bypassing
/// proxy rules on upgrade, or when the defaults suite is unavailable.
enum LocalIPv6Mode: String, CaseIterable, Sendable {
    case follow = "inherit"
    case direct = "system"
    case tunnel = "clash"

    static let key = "clashloop.local.ipv6Mode.v1"

    static func selected(in defaults: UserDefaults?) -> Self {
        defaults?.string(forKey: key).flatMap(Self.init(rawValue:)) ?? .follow
    }

    // prefer-ipv6 enables AAAA in IPv4-only subscriptions without suppressing A.
    var query: String { self == .follow ? "config" : "prefer-ipv6" }
    var tun: String {
        switch self {
        case .follow: "config"
        case .direct: "disabled"
        case .tunnel: "enabled"
        }
    }

    // Native clients must never receive synthetic IPv6 destinations without a
    // route to the core. Preserve the user's original preference for switching back.
    static func dnsMode(_ saved: LocalDNSMode, direct: Bool) -> LocalDNSMode {
        direct ? .redirHost : saved
    }
}
