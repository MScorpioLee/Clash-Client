import Foundation

@main
struct LocalIPv6ModeChecks {
    static func main() throws {
        let suite = "test.clash.v6." + UUID().uuidString
        let store = UserDefaults(suiteName: suite)!
        defer { store.removePersistentDomain(forName: suite) }
        precondition(LocalIPv6Mode.selected(in: nil) == .follow)
        precondition(LocalIPv6Mode.selected(in: store) == .follow)
        store.set("unknown", forKey: LocalIPv6Mode.key)
        precondition(LocalIPv6Mode.selected(in: store) == .follow)
        let cases: [(LocalIPv6Mode, String, String)] = [
            (.follow, "config", "config"),
            (.direct, "prefer-ipv6", "disabled"),
            (.tunnel, "prefer-ipv6", "enabled")
        ]
        for dns in LocalDNSMode.allCases {
            store.set(dns.rawValue, forKey: LocalDNSMode.key)
            for (pick, query, tun) in cases {
                store.set(pick.rawValue, forKey: LocalIPv6Mode.key)
                let choice = LocalIPv6Mode.selected(in: store)
                precondition(choice == pick && choice.query == query && choice.tun == tun)
                let client = IPStackSettings(queryMode: IPQueryMode(rawValue: choice.query)!,
                                             tunIPv6Mode: TUNIPv6Mode(rawValue: choice.tun)!)
                let decoded = try IPStackSettings(dictionary: client.dictionary)
                precondition(decoded == client)
                let ext = PacketTunnelIPStackSettings(
                    queryMode: .init(rawValue: choice.query)!,
                    tunIPv6Mode: .init(rawValue: choice.tun)!)
                precondition(ext.queryMode.rawValue == client.queryMode.rawValue)
                precondition(ext.tunIPv6Mode.rawValue == client.tunIPv6Mode.rawValue)
                for offer in [false, true] {
                    for path in [false, true] {
                        for supports in [false, true] {
                            let declared = ext.tunIPv6Mode.declaresIPv6(
                                coreOffersIPv6: offer, pathReady: path, supportsIPv6: supports)
                            let expected = offer && (pick == .tunnel || (pick == .follow && path && supports))
                            precondition(declared == expected)
                        }
                    }
                }
                let effective = LocalIPv6Mode.dnsMode(LocalDNSMode.selected(in: store),
                                                       direct: ext.tunIPv6Mode == .disabled)
                precondition(effective == (pick == .direct ? .redirHost : dns))
                precondition(LocalDNSMode.selected(in: store) == dns)
            }
        }
        print("PASS: IPv6 mode, DNS selection and restoration, app/extension values and route declaration")
    }
}
