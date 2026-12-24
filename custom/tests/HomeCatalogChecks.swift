import Foundation

@main struct HomeCatalogChecks {
    static func main() throws {
        // Two VPNs on separate pages. Keep the same server and distinguish their ports.
        let a = HomeAccessNode(name: "A", server: "gateway.invalid", port: 11194)
        let b = HomeAccessNode(name: "B", server: "gateway.invalid", port: 1194)
        var requested = [String]()
        let found = try HomeAccessNode.catalogCandidates(page: { after in
            switch after {
            case "": return #"{"proxies":{"A":{"type":"OpenVPN"},"group":{"type":"Selector"}},"next":"cursor"}"#
            case "cursor": return #"{"proxies":{"B":{"type":"openvpn"},"direct":{"type":"Direct"}}}"#
            default: fatalError("bad cursor")
            }
        }, details: { name in
            requested.append(name)
            switch name {
            case "A": return #"{"found":true,"provider":"","config":{"type":"openvpn","name":"A","server":"gateway.invalid","port":11194,"key":"not-exported"}}"#
            case "B": return #"{"found":true,"provider":"","config":{"type":"openvpn","name":"B","server":"gateway.invalid","port":"1194"}}"#
            default: fatalError("unexpected lookup")
            }
        })
        precondition(found == [a, b] && requested == ["A","B"])
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        for node in [a, b, a] {
            let value = try HomeAccessPolicy(profileID: "test", node: node, sources: "10.0.0.1", tcp: "8080", udp: "")
            try HomeAccessPolicy.save(value, in: dir)
            let grant = HomeAccessPolicy.json(in: dir, for: "test")
            let spec = try JSONSerialization.jsonObject(with: Data(grant.utf8)) as! [String: Any]
            precondition(spec["node"] as? String == node.name && spec["port"] as? Int == node.port)
            precondition(!grant.contains("not-exported"))
            precondition(HomeAccessPolicy.load(in: dir)?.selected == node)
            precondition(HomeAccessPolicy.json(in: dir, for: "other").isEmpty)
        }
        let one = #"{"proxies":{"A":{"type":"openvpn"}}}"#
        let denied = [
            #"{"found":true,"provider":"remote","config":{"name":"A","server":"x","port":1194,"type":"openvpn"}}"#,
            #"{"found":true,"provider":"","config":{"name":"B","server":"x","port":1194,"type":"openvpn"}}"#,
            #"{"found":true,"provider":"","config":{"name":"A","server":"x","port":1194,"type":"ss"}}"#,
            #"{"found":true,"provider":"","config":{"name":"A","server":"x","port":0,"type":"openvpn"}}"#,
            #"{"found":false}"#
        ]
        for value in denied {
            let result = try? HomeAccessNode.catalogCandidates(page: { _ in one }, details: { _ in value })
            precondition(result?.isEmpty != false)
        }
        for broken in [#"{"error":"unavailable"}"#, #"{"proxies":{},"next":"cycle"}"#] {
            let result = try? HomeAccessNode.catalogCandidates(page: { _ in broken }, details: { _ in fatalError() })
            precondition(result == nil)
        }
        print("Paged OpenVPN catalog, selective reads, A/B/A grants, endpoint mismatches, providers and bad pages passed.")
    }
}
