import Darwin
import Foundation
import dnssd

/// Publishes a snapshot only to Bonjour clients on this phone. No LAN socket,
/// public interface registration or arbitrary DNS record types are accepted.
final class HomeBonjourPublisher: @unchecked Sendable {
    // All DNSService callbacks, changes and deallocations share this serial queue.
    private let queue = DispatchQueue(label: "Clash.HomeBonjourPublisher")
    private let state = State()
    private let lease: TimeInterval

    init(lease: TimeInterval = 90) {
        self.lease = max(1, min(lease, 90))
    }

    func update(_ services: [HomeBonjourService]) {
        queue.sync {
            guard !services.isEmpty else { state.clear(); return }
            guard services.count <= 32 else { state.reject(); return }
            let incoming = Set(services)
            var names = Set<String>()
            for service in incoming {
                guard Entry.valid(service),
                      names.insert(service.type + "/" + service.name.lowercased()).inserted
                else { state.reject(); return }
            }
            state.issue = nil
            for (key, entry) in state.records where !incoming.contains(key) || entry.failure != nil {
                entry.close()
                state.records.removeValue(forKey: key)
            }
            for service in incoming where state.records[service] == nil {
                let entry = Entry(service, queue: queue)
                state.records[service] = entry
                entry.start()
            }
            state.renew(queue: queue, lease: lease)
        }
    }

    func stop() { queue.sync { state.clear() } }

    func status() -> (count: Int, error: String?) {
        queue.sync {
            let entries = state.records.values
            let count = entries.filter { $0.registered }.count
            if let code = entries.compactMap({ $0.failure }).first {
                return (count, "本机 Bonjour 注册失败（\(code)）。")
            }
            return (count, state.issue)
        }
    }

    deinit { stop() }

    private final class State {
        var records: [HomeBonjourService: Entry] = [:]
        var issue: String?
        private var timer: DispatchSourceTimer?
        private var revision: UInt64 = 0

        func clear() {
            revision &+= 1
            timer?.cancel()
            timer = nil
            records.values.forEach { $0.close() }
            records.removeAll()
            issue = nil
        }

        func reject() {
            clear()
            issue = "发现记录格式错误或数量超限。"
        }

        func renew(queue: DispatchQueue, lease: TimeInterval) {
            revision &+= 1
            let current = revision
            timer?.cancel()
            let expiry = DispatchSource.makeTimerSource(queue: queue)
            expiry.setEventHandler { [weak self] in
                guard let self, current == self.revision else { return }
                self.clear()
                self.issue = "家庭设备发现已超时。"
            }
            expiry.schedule(wallDeadline: .now() + lease)
            timer = expiry
            expiry.resume()
        }
    }

    // Keep the context alive until both references have been deallocated on queue.
    private final class Entry {
        private let service: HomeBonjourService
        private let queue: DispatchQueue
        private let host = "clash-home-" + UUID().uuidString.lowercased() + ".local."
        private var connection: DNSServiceRef?
        private var announcement: DNSServiceRef?
        var registered = false
        var failure: DNSServiceErrorType?

        init(_ service: HomeBonjourService, queue: DispatchQueue) {
            self.service = service
            self.queue = queue
        }

        static func valid(_ service: HomeBonjourService) -> Bool {
            guard service.type == "_airplay._tcp" || service.type == "_raop._tcp",
                  (1...63).contains(service.name.utf8.count),
                  service.name.rangeOfCharacter(from: .controlCharacters) == nil,
                  (1...65535).contains(service.port),
                  service.address.utf8.count <= 15, !service.address.utf8.contains(0),
                  let address = IPv4AddressBytes.parse(service.address),
                  address.isPrivate,
                  service.txt.utf8.count <= 5464, let data = Data(base64Encoded: service.txt),
                  data.count <= 4096 else { return false }
            var i = 0
            while i < data.count { i += Int(data[i]) + 1 }
            return i == data.count
        }

        func start() {
            guard let address = IPv4AddressBytes.parse(service.address) else { return }
            var bytes = address.raw
            var result = DNSServiceCreateConnection(&connection)
            guard result == 0, let connection else { fail(result); return }
            var record: DNSRecordRef?
            result = DNSServiceRegisterRecord(
                connection, &record, kDNSServiceFlagsUnique, kDNSServiceInterfaceIndexLocalOnly,
                host, UInt16(kDNSServiceType_A), UInt16(kDNSServiceClass_IN), 4, &bytes, 60,
                { _, _, _, error, context in
                    guard let context else { return }
                    let entry = Unmanaged<Entry>.fromOpaque(context).takeUnretainedValue()
                    if error == 0 { entry.announce() } else { entry.fail(error) }
                }, Unmanaged.passUnretained(self).toOpaque())
            if result == 0 { result = DNSServiceSetDispatchQueue(connection, queue) }
            if result != 0 { fail(result) }
        }

        private func announce() {
            guard announcement == nil, connection != nil,
                  let txt = Data(base64Encoded: service.txt) else { return }
            var result = txt.withUnsafeBytes { bytes in
                DNSServiceRegister(
                    &announcement, kDNSServiceFlagsNoAutoRename, kDNSServiceInterfaceIndexLocalOnly,
                    service.name, service.type, "local.", host, UInt16(service.port).bigEndian,
                    UInt16(bytes.count), bytes.baseAddress, { _, _, error, _, _, _, context in
                        guard let context else { return }
                        let entry = Unmanaged<Entry>.fromOpaque(context).takeUnretainedValue()
                        if error == 0 { entry.registered = true } else { entry.fail(error) }
                    }, Unmanaged.passUnretained(self).toOpaque())
            }
            if result == 0 { result = DNSServiceSetDispatchQueue(announcement, queue) }
            if result != 0 { fail(result) }
        }

        private func fail(_ code: DNSServiceErrorType) {
            failure = code
            close()
        }

        func close() {
            registered = false
            if let announcement { DNSServiceRefDeallocate(announcement); self.announcement = nil }
            if let connection { DNSServiceRefDeallocate(connection); self.connection = nil }
        }

        private struct IPv4AddressBytes {
            let raw: in_addr
            var isPrivate: Bool {
                let value = UInt32(bigEndian: raw.s_addr)
                return value >> 24 == 10 || value >> 20 == 0xac1 || value >> 16 == 0xc0a8
            }

            static func parse(_ address: String) -> Self? {
                var raw = in_addr()
                guard inet_pton(AF_INET, address, &raw) == 1 else { return nil }
                return Self(raw: raw)
            }
        }
    }
}
