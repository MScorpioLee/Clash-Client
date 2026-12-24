import Foundation

@main
enum LocalDNSModeChecks {
    static func main() throws {
        let name = "TestClashLoopDNS." + UUID().uuidString
        let app = UserDefaults(suiteName: name)!
        defer { app.removePersistentDomain(forName: name) }
        let tunnel = UserDefaults(suiteName: name)!
        precondition(LocalDNSMode.selected(in: nil) == .follow)
        precondition(LocalDNSMode.selected(in: tunnel) == .follow)
        for mode in [LocalDNSMode.redirHost, .fakeIP, .follow] {
            app.set(mode.rawValue, forKey: LocalDNSMode.key)
            precondition(LocalDNSMode.selected(in: tunnel) == mode)
            app.set(Data("test".utf8), forKey: "config.runtime.flclash.v1")
            precondition(LocalDNSMode.selected(in: UserDefaults(suiteName: name)) == mode)
        }
        app.set("unknown", forKey: LocalDNSMode.key)
        precondition(LocalDNSMode.selected(in: tunnel) == .follow)
        print("Local DNS preference defaults, readback, runtime-layer replacement and invalid input passed.")
    }
}
