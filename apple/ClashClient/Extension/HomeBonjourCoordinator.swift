#if os(iOS)
@preconcurrency import Clash
import Foundation

/// Owns a single polling lease. Neither an old fetch nor a profile change can
/// republish a device after a disconnect, a revocation, or a sleep transition.
final class HomeBonjourCoordinator: @unchecked Sendable {
    private struct Connection: Decodable { let state: String; let address: String }
    private let queue = DispatchQueue(label: "Clash.HomeBonjourCoordinator", qos: .utility)
    private let worker = DispatchQueue(label: "Clash.HomeBonjourFetch", qos: .utility)
    private let publisher = HomeBonjourPublisher()
    private var timer: DispatchSourceTimer?
    private var profile: String?
    private var grant: HomeAccessPolicy?
    private var generation: UInt64 = 0
    private var fetching = false
    private var address: String?
    private var next = DispatchTime.now()
    private var state = "off"
    private var issue: String?
    private var limited = false
    private var legacy = false
    private var records: [HomeBonjourService] = []

    func configure(_ profileID: String?) {
        queue.sync {
            reset()
            guard let profileID, let saved = HomeAccessPolicy.load(in: ClashAppIdentifiers.appGroupContainer),
                  saved.profileID == profileID, saved.pairing != nil else { return }
            profile = profileID
            grant = saved
            state = "waiting"
            let poll = DispatchSource.makeTimerSource(queue: queue)
            poll.schedule(deadline: .now(), repeating: .seconds(4), leeway: .seconds(1))
            poll.setEventHandler { [weak self] in self?.poll() }
            timer = poll
            poll.resume()
        }
    }

    func stop() { queue.sync { reset() } }

    private func clear(_ newState: String) {
        generation &+= 1
        fetching = false
        address = nil
        records = []
        limited = false
        legacy = false
        next = .now()
        state = newState
        issue = nil
        publisher.stop()
    }

    private func reset() {
        timer?.cancel()
        timer = nil
        profile = nil
        grant = nil
        clear("off")
    }

    private func connected() -> Bool {
        guard let grant, grant.profileID == profile,
              grant == HomeAccessPolicy.load(in: ClashAppIdentifiers.appGroupContainer) else {
            reset()
            return false
        }
        let data = Data(ClashHomeAccessStatusJSON().utf8)
        guard let link = try? JSONDecoder().decode(Connection.self, from: data),
              link.state == "connected", !link.address.isEmpty else {
            if state != "waiting" { clear("waiting") }
            return false
        }
        if address != link.address {
            clear("waiting")
            address = link.address
        }
        return true
    }

    private func poll(force: Bool = false) {
        guard let current = grant, let pairing = current.pairing, connected(), !fetching, force || DispatchTime.now() >= next else { return }
        fetching = true
        if records.isEmpty { state = "fetching" }
        issue = nil
        let ticket = generation
        worker.async { [weak self] in
            guard let self, queue.sync(execute: { self.generation == ticket }) else { return }
            let json = (try? JSONEncoder().encode(pairing)) ?? Data()
            var error: NSError?
            let raw = ClashFetchHomeBonjour(String(decoding: json, as: UTF8.self), &error)
            let response = error == nil ? HomeBonjourResponse.decode(raw, for: pairing) : nil
            let message = error?.localizedDescription
            queue.async { [weak self] in
                guard let self, generation == ticket, connected(), generation == ticket else { return }
                fetching = false
                next = .now() + .seconds(20)
                guard let response else {
                    limited = false
                    legacy = false
                    publisher.stop()
                    records = []
                    state = "error"
                    // Forward only the known, credential-free binding diagnostics.
                    let allowed = ["家庭设备发现配对信息无效", "请开启家庭设备发现，连接家庭 OpenVPN 节点，并将中继地址加入允许的家庭设备",
                                   "未能通过家庭 OpenVPN 连接设备发现中继，请检查网络和配对证书", "家庭设备发现中继拒绝访问，请重新配对",
                                   "家庭设备发现中继返回的数据无效或过大"]
                    issue = allowed.first { message?.contains($0) == true } ?? "无法读取家庭设备，请检查中继与配对文件。"
                    return
                }
                let eligible = response.toPublish(allowing: current.allowedTypes)
                let maximum = HomeBonjourTypes.publishLimit
                limited = response.truncated == true || eligible.count > maximum
                legacy = response.catalog == nil
                publisher.update(Array(eligible.prefix(maximum)))
                records = response.combined.map(\.summary)
                state = "ready"
            }
        }
    }

    func snapshot(refresh: Bool) -> Data {
        queue.sync {
            if refresh { poll(force: true) }
            let status = publisher.status()
            let published = records.indices.filter { status.active.contains(records[$0].identity) }
            let response = HomeBonjourSnapshot(
                state: state, published: published.count, error: issue ?? status.error,
                services: records, publishedIndices: published,
                limited: limited, legacy: legacy, refreshing: fetching)
            return (try? JSONEncoder().encode(response)) ?? Data()
        }
    }
}
#endif
