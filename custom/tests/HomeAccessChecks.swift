import Foundation

@main struct HomeAccessChecks {
    static func main() throws {
        let fm = FileManager.default
        let container = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: container, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: container) }
        let open: [String:Any] = ["type": "openvpn", "name": "家里", "server": "home.example", "port": 1194,
                                  "password": "secret", "key": "private_key", "ca": "certificate"]
        let node = HomeAccessNode(name: "家里", server: "home.example", port: 1194)
        let nodes = HomeAccessNode.candidates(in: ["proxies": [open, ["type": "ss", "name": "ignore"]]])
        precondition(nodes == [node])
        precondition(HomeAccessNode.candidates(in: ["proxies": [open, open]]).isEmpty)
        precondition(HomeAccessNode.candidates(in: ["home-access": open]).isEmpty)
        precondition(HomeAccessPolicy.json(in: container, for: "local").isEmpty)
        try HomeAccessPolicy.save(nil, in: container)
        func policy(_ sources: String, _ tcp: String = "8080", _ udp: String = "") throws -> HomeAccessPolicy {
            try HomeAccessPolicy(profileID: "local", node: node, sources: sources, tcp: tcp, udp: udp)
        }
        let valid = try policy("192.168.43.7，10.1.2.0/24, 172.16.0.0/12", "8081 8080，8080", "5004")
        precondition(valid.sources == "10.1.2.0/24, 172.16.0.0/12, 192.168.43.7/32")
        precondition(valid.tcp == "8080, 8081" && valid.udp == "5004")
        _ = try policy("10.0.0.0/8, 192.168.0.0/16, 172.31.255.253", "", "1024, 65535")
        let each = (1024...1087).map(String.init).joined(separator: ",")
        _ = try policy("10.0.0.1", each, each)
        for source in ["", "0.0.0.0/0", "8.8.8.8", "127.0.0.1", "172.32.1.1", "169.254.1.2", "172.16.0.0/11",
                       "10.0.0.0/7", "192.168.0.0/15", "192.168.43.7/24", "10.1.2.3/33", "10.0.0.01",
                       "10.0.0.264", "10.0.0", "10.0.1.1//32", "10.0.0.0/-1", "::1",
                       (1...17).map { "10.0.0.\($0)" }.joined(separator: ",")] {
            precondition((try? policy(source)) == nil, source)
        }
        for port in ["", "-1", "0", "80", "1023", "1900", "4500", "5000", "5353", "7000", "7100", "62078",
                     "65536", "8080-8100", "8080,xyz", each + ",1088"] {
            precondition((try? policy("10.1.2.3", port)) == nil, port)
            precondition((try? policy("10.1.2.3", "", port)) == nil, port)
        }
        try HomeAccessPolicy.save(valid, in: container)
        precondition(HomeAccessPolicy.load(in: container) == valid)
        precondition(HomeAccessPolicy.json(in: container, for: "other").isEmpty)
        precondition(HomeAccessPolicy.json(in: container, for: nil).isEmpty)
        let spec = HomeAccessPolicy.json(in: container, for: "local")
        precondition(HomeAccessPolicy.json(in: container, for: "local") == spec)
        try HomeAccessPolicy.save(nil, in: container)
        precondition(HomeAccessPolicy.json(in: container, for: "local") != spec)
        try HomeAccessPolicy.save(valid, in: container)
        precondition(HomeAccessPolicy.json(in: container, for: "local") == spec)
        let object = try JSONSerialization.jsonObject(with: Data(spec.utf8)) as! [String: Any]
        precondition(Set(object.keys) == ["node", "server", "port", "sources", "tcp", "udp"])
        precondition(object["node"] as? String == node.name && object["port"] as? Int == node.port)
        precondition(object["tcp"] as? [Int] == [8080, 8081])
        let folder = container.appendingPathComponent("Library/Application Support/HomeAccess")
        let excluded = try folder.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup
        precondition(excluded == true)
        let file = folder.appendingPathComponent("local.json")
        let raw = try String(contentsOf: file, encoding: .utf8)
        for secret in ["secret", "private_key", "certificate"] { precondition(!raw.contains(secret)) }
        try raw.replacingOccurrences(of: "8080", with: "80").write(to: file, atomically: true, encoding: .utf8)
        precondition(HomeAccessPolicy.json(in: container, for: "local").isEmpty)
        try HomeAccessPolicy.save(nil, in: container)
        precondition(!fm.fileExists(atPath: file.path))
        precondition(HomeAccessPolicy.load(in: container) == nil)
        print("Home access checks passed: default off, local-only grant, private sources, TCP/UDP, profile binding, malformed grants and revocation.")
    }
}
