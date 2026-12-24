import Foundation
import Dispatch
import dnssd

// Feed the system Bonjour daemon local-only questions. Real remote receivers
// are never contacted. Use a unique service name for each test run.
private final class Browser {
    private let service: HomeBonjourService
    private var ref: DNSServiceRef?
    private(set) var visible = false
    private(set) var host = ""
    private(set) var resolved = false
    private(set) var answer: Data?

    init(_ service: HomeBonjourService) {
        self.service = service
    }

    deinit { if let ref { DNSServiceRefDeallocate(ref) } }

    func start() {
        let code = DNSServiceBrowse(&ref, 0, kDNSServiceInterfaceIndexLocalOnly, service.type, "local.",
                                    { _, flags, iface, err, name, _, _, ctx in
            precondition(err == 0)
            let browser = Unmanaged<Browser>.fromOpaque(ctx!).takeUnretainedValue()
            if String(cString: name!) == browser.service.name {
                precondition(iface == kDNSServiceInterfaceIndexLocalOnly)
                browser.visible = flags & kDNSServiceFlagsAdd != 0
            }
        }, Unmanaged.passUnretained(self).toOpaque())
        precondition(code == 0)
    }

    func expect(_ wanted: Bool) {
        wait(ref!) { self.visible == wanted }
    }

    func resolve() {
        var query: DNSServiceRef?
        let code = DNSServiceResolve(&query, 0, kDNSServiceInterfaceIndexLocalOnly, service.name, service.type, "local.",
                                     { _, _, iface, err, _, target, port, n, txt, ctx in
            precondition(err == 0 && iface == kDNSServiceInterfaceIndexLocalOnly)
            let browser = Unmanaged<Browser>.fromOpaque(ctx!).takeUnretainedValue()
            precondition(UInt16(bigEndian: port) == browser.service.port)
            precondition(Data(bytes: txt!, count: Int(n)).base64EncodedString() == browser.service.txt)
            browser.host = String(cString: target!)
            precondition(browser.host.hasPrefix("clash-home-") && browser.host.hasSuffix(".local."))
            browser.resolved = true
        }, Unmanaged.passUnretained(self).toOpaque())
        precondition(code == 0)
        defer { DNSServiceRefDeallocate(query) }
        wait(query!) { self.resolved }
    }

    func checkAddress() {
        var query: DNSServiceRef?
        let code = DNSServiceQueryRecord(&query, 0, kDNSServiceInterfaceIndexLocalOnly,
                                         host, UInt16(kDNSServiceType_A), UInt16(kDNSServiceClass_IN),
                                         { _, flags, iface, err, _, type, _, size, bytes, _, ctx in
            precondition(err == 0 && iface == kDNSServiceInterfaceIndexLocalOnly)
            precondition(type == kDNSServiceType_A && flags & kDNSServiceFlagsAdd != 0)
            let browser = Unmanaged<Browser>.fromOpaque(ctx!).takeUnretainedValue()
            browser.answer = Data(bytes: bytes!, count: Int(size))
        }, Unmanaged.passUnretained(self).toOpaque())
        precondition(code == 0)
        defer { DNSServiceRefDeallocate(query) }
        wait(query!) { self.answer != nil }
        precondition(answer == Data(service.address.split(separator: ".").map { UInt8($0)! }))
    }

    private func wait(_ dns: DNSServiceRef, condition: () -> Bool) {
        let end = Date().addingTimeInterval(6)
        var descriptor = pollfd(fd: DNSServiceRefSockFD(dns), events: Int16(POLLIN), revents: 0)
        while Date() < end {
            if condition() { return }
            if poll(&descriptor, 1, 100) > 0 {
                precondition(DNSServiceProcessResult(dns) == 0)
            }
        }
        fatalError("Timeout processing local-only Bonjour event for \(service.type)")
    }
}

@main struct Check {
    private static func wait(_ condition: () -> Bool) {
        let end = Date().addingTimeInterval(5)
        while Date() < end {
            if condition() { return }
            Thread.sleep(forTimeInterval: 0.05)
        }
        fatalError("Timeout waiting for publisher")
    }

    static func main() {
        let nonce = UUID().uuidString
        let wire = Data([3, 0x61, 0x3d, 0x62, 4, 0x79, 0x3d, 0xff, 0]).base64EncodedString()
        let video = HomeBonjourService(type: "_airplay._tcp", name: "家庭测试-" + nonce,
                                       address: "10.224.1.233", port: 7000, txt: wire)
        let audio = HomeBonjourService(type: "_raop._tcp", name: "0123456789AB@" + nonce,
                                       address: "192.168.249.123", port: 5000, txt: wire)
        let v = Browser(video)
        let a = Browser(audio)
        v.start()
        a.start()
        let publisher = HomeBonjourPublisher()
        publisher.update([video, audio, video])
        wait { publisher.status().count == 2 || publisher.status().error != nil }
        precondition(publisher.status().error == nil)
        for browser in [v, a] {
            browser.expect(true)
            browser.resolve()
            browser.checkAddress()
        }
        precondition(v.host != a.host)
        publisher.update([audio, video])
        precondition(publisher.status().count == 2)
        publisher.update([audio])
        v.expect(false)
        precondition(publisher.status().count == 1)
        publisher.stop()
        a.expect(false)
        precondition(publisher.status().count == 0)
        print("Local-only A, SRV, binary TXT, AirPlay, RAOP, deduplication, removal and stop passed")

        // Different services on one host may use the same display name.
        let files = HomeBonjourService(type: "_smb._tcp", name: nonce, address: video.address,
                                       port: 445, txt: "AA==")
        let udp = HomeBonjourService(type: "_hap._udp", name: nonce, address: video.address,
                                     port: 4567, txt: wire)
        let smbBrowser = Browser(files)
        let udpBrowser = Browser(udp)
        smbBrowser.start()
        udpBrowser.start()
        publisher.update([files, udp])
        wait { publisher.status().count == 2 || publisher.status().error != nil }
        precondition(publisher.status().error == nil && publisher.status().active == [files.identity, udp.identity])
        for browser in [smbBrowser, udpBrowser] {
            browser.expect(true)
            browser.resolve()
            browser.checkAddress()
        }
        publisher.update([udp])
        smbBrowser.expect(false)
        precondition(publisher.status().active == [udp.identity])
        publisher.stop()
        udpBrowser.expect(false)
        precondition(publisher.status().active.isEmpty)
        print("Local-only SMB and UDP discovery, empty TXT, active identities and selective withdrawal passed")

        let shortLease = HomeBonjourPublisher(lease: 1)
        shortLease.update([video])
        v.expect(true)
        Thread.sleep(forTimeInterval: 0.6)
        shortLease.update([video])
        Thread.sleep(forTimeInterval: 0.6)
        precondition(shortLease.status().count == 1)
        v.expect(false)
        precondition(shortLease.status().count == 0 && shortLease.status().error != nil)
        let invalid = [
            HomeBonjourService(type: "_unknown._tcp", name: nonce, address: video.address, port: 22, txt: wire),
            HomeBonjourService(type: files.type, name: nonce, address: video.address, port: 445,
                               txt: "AA==", txtOmitted: true),
            HomeBonjourService(type: video.type, name: nonce, address: "8.8.8.8", port: video.port, txt: wire),
            HomeBonjourService(type: video.type, name: nonce, address: video.address, port: 0, txt: wire),
            HomeBonjourService(type: video.type, name: nonce, address: video.address, port: video.port, txt: "Bg=="),
            HomeBonjourService(type: video.type, name: nonce, address: video.address, port: video.port, txt: "bad")
        ]
        for bad in invalid {
            publisher.update([bad])
            precondition(publisher.status().count == 0 && publisher.status().error != nil)
        }
        let oversized = (0...HomeBonjourTypes.publishLimit).map {
            HomeBonjourService(type: files.type, name: "\(nonce)-\($0)", address: files.address,
                               port: files.port, txt: files.txt)
        }
        publisher.update(oversized)
        precondition(publisher.status().active.isEmpty && publisher.status().error != nil)
        publisher.update([])
        precondition(publisher.status().count == 0 && publisher.status().error == nil)
        publisher.update([video])
        v.expect(true)
        publisher.update([video, invalid[0]])
        v.expect(false)
        precondition(publisher.status().count == 0 && publisher.status().error != nil)
        print("Stale lease, invalid data, public addresses, unsupported services and empty snapshots passed")
        DispatchQueue.concurrentPerform(iterations: 20) { i in
            switch i % 3 {
            case 0: publisher.update([video, audio])
            case 1: publisher.stop()
            default: precondition(publisher.status().count <= 2)
            }
        }
        publisher.stop()
        precondition(publisher.status().count == 0)
        print("Concurrent update, stop and status passed")
    }
}
