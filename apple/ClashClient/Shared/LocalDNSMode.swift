import Foundation

/// This preference belongs to the device, independently of profile publications.
enum LocalDNSMode: String, CaseIterable {
    case follow = "inherit"
    case fakeIP = "fake-ip"
    case redirHost = "redir-host"

    static let key = "clashloop.local.dnsMode.v1"

    static func selected(in defaults: UserDefaults?) -> LocalDNSMode {
        defaults?.string(forKey: key).flatMap(Self.init(rawValue:)) ?? .follow
    }
}
