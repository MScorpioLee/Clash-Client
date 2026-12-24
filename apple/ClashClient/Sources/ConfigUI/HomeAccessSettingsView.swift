#if os(iOS)
import AVKit
import Darwin
import UniformTypeIdentifiers
import NetworkExtension
import SwiftUI

/// Local permission for the iPhone only. Profiles supply candidate nodes, never the grant.
@MainActor
struct HomeAccessSettingsView: View {
    @ObservedObject var vpn: VPNController
    @State private var profileID = ""
    @State private var nodes: [HomeAccessNode] = []
    @State private var selected: HomeAccessNode?
    @State private var enabled = false
    @State private var sources = ""
    @State private var tcp = ""
    @State private var udp = ""
    @State private var discovery = false
    @State private var pairing: HomeBonjourPairing?
    @State private var localPairingData: Data?
    @State private var selectingFile = false
    @State private var pairingHint = ""
    @State private var snapshot: HomeBonjourSnapshot?
    @State private var refreshing = false
    @State private var saved: HomeAccessPolicy?
    @State private var loading = true
    @State private var saving = false
    @State private var feedback = ""
    @State private var status: Status?
    @Environment(\.scenePhase) private var scenePhase

    private struct Status: Decodable {
        let state: String
        let address: String?
    }

    var body: some View {
        Form {
            Section {
                HStack {
                    Text("当前状态")
                    Spacer()
                    Text(statusText).foregroundStyle(.secondary)
                }
                if let status, status.state == "connected", let ip = status.address, !ip.isEmpty {
                    HStack {
                        Text("本机 VPN 地址")
                        Spacer()
                        Text(ip).monospacedDigit().textSelection(.enabled)
                    }
                }
                Toggle("启用家庭访问", isOn: $enabled)
                    .disabled(loading || saving || nodes.isEmpty)
                    .onChange(of: enabled) { on in
                        if !on, saved != nil, !saving {
                            Task { await save(disable: true) }
                        }
                    }
            } footer: {
                Text("选择家庭节点后，可单独开启设备发现或指定本机服务端口。点「保存并应用」生效，关闭家庭访问即撤销授权。")
            }

            if loading {
                ProgressView("正在读取当前配置")
            } else if nodes.isEmpty {
                Text("当前配置里没有可选的 OpenVPN 节点。请先在配置中添加并应用家庭节点。")
                    .foregroundStyle(.secondary)
            } else if enabled {
                Section {
                    Picker("家庭节点", selection: $selected) {
                        Text("请选择").tag(nil as HomeAccessNode?)
                        ForEach(nodes, id: \.self) { node in
                            Text(node.name).tag(Optional(node))
                        }
                    }
                    .disabled(saving)
                    if let selected {
                        Text("\(selected.server) · \(selected.port)").foregroundStyle(.secondary)
                    }
                } footer: {
                    Text("授权仅保存在本机。切换配置或节点地址变更后，新配置和新地址需要重新授权。")
                }

                discoverySection

                Section {
                    field("来源 IPv4 或网段", example: "192.168.1.7", text: $sources)
                } header: {
                    Text("允许的家庭设备")
                } footer: {
                    Text("建议只填 Mac 或 NAS 的内网地址。也可填家庭网段，例如 192.168.1.0/24。多个地址用逗号分隔。")
                }

                Section {
                    field("TCP 端口", example: "8080, 9091", text: $tcp)
                    field("UDP 端口", example: "5004", text: $udp)
                } header: {
                    Text("本机服务端口")
                } footer: {
                    Text("只发现设备时，两项均留空。若要接收家里发起的连接，请用逗号分隔服务端口，确保家庭网络有到本机 VPN 地址的路由。应用进入后台后服务可能暂停。")
                }
            }

            if !loading && (enabled || saved != nil || saving || !feedback.isEmpty) {
                Section {
                    if enabled && !nodes.isEmpty {
                        Button("保存并应用") { Task { await save(disable: removingLastService) } }
                            .disabled(selected == nil || saving)
                    }
                    if saved != nil {
                        Button("关闭并清除授权", role: .destructive) { Task { await save(disable: true) } }
                            .disabled(saving)
                    }
                    if saving { ProgressView("正在应用") }
                    if !feedback.isEmpty { Text(feedback) }
                } footer: {
                    if let saved, saved.profileID != profileID || !nodes.contains(saved.selected) {
                        Text("已有其他配置或旧节点的授权。保存将替换它，也可直接清除。")
                    }
                }
            }
        }
        .fileImporter(isPresented: $selectingFile, allowedContentTypes: [.json]) { result in
            do {
                let url = try result.get()
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                importPairing(url, local: url.standardizedFileURL == localFile?.standardizedFileURL)
            } catch {
                pairingHint = "未读取配对文件，请重新选择。"
            }
        }
        .navigationTitle("家庭访问")
        .navigationBarTitleDisplayMode(.inline)
        .task { if loading { await load() } }
        .task(id: scenePhase) {
            guard scenePhase == .active else { return }
            while !Task.isCancelled {
                await readStatus()
                do { try await Task.sleep(nanoseconds: 4_000_000_000) }
                catch { return }
            }
        }
    }

    private var discoverySection: some View {
        Section {
            Toggle("家庭设备发现", isOn: $discovery)
                .onChange(of: discovery) { on in
                    if !on { clearPairing() }
                    if !on && saved?.pairing != nil && enabled {
                        pairingHint = "请保存并应用以清除配对。两项端口均留空时，保存也会关闭家庭访问。"
                    }
                }
            if discovery {
                if let pairing {
                    HStack {
                        Text("家庭中继")
                        Spacer()
                        Text("\(pairing.address):\(pairing.port)").monospacedDigit()
                    }
                }
                Button("使用本机配对文件") { importPairing(localFile, local: true) }
                Button("选择配对文件…") { selectingFile = true }
                if paired {
                    HStack {
                        Text(discoveryStatus).foregroundStyle(.secondary)
                        Spacer()
                        Button("刷新") { Task { await readBonjour(refresh: true) } }
                            .disabled(refreshing)
                    }
                    if let error = snapshot?.error, !error.isEmpty {
                        Text(error).font(.footnote).foregroundStyle(.secondary)
                    }
                    if snapshot?.state == "ready", snapshot?.services.isEmpty == true {
                        Text("中继已连接，未发现设备。请确认家里的电视或音箱已唤醒并开启隔空播放。")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    ForEach(snapshot?.services ?? [], id: \.self) { service in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(service.name)
                            Text("\(service.type == "_raop._tcp" ? "RAOP" : "AirPlay") · \(service.address):\(service.port)")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    HStack {
                        Text("系统 AirPlay 选择器")
                        Spacer()
                        HomeAirPlayPicker().frame(width: 44, height: 44)
                    }
                }
            }
            if !pairingHint.isEmpty { Text(pairingHint).font(.footnote).foregroundStyle(.secondary) }
        } footer: {
            if discovery {
                Text("请使用可信家庭中继生成的 JSON，核对地址后保存并应用。保存成功后会删除本机文稿中本次使用的 Clash-Home.json。列表显示中继发现的服务，能否在系统选择器中显示和播放由 iOS 和接收设备决定。")
            }
        }
        .disabled(saving)
    }

    private var removingLastService: Bool {
        !discovery && saved?.pairing != nil && profileID == saved?.profileID &&
            selected == saved?.selected && tcp.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
            udp.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var paired: Bool {
        discovery && pairing != nil && pairing == saved?.pairing &&
            selected == saved?.selected && profileID == saved?.profileID
    }

    private var discoveryStatus: String {
        switch snapshot?.state {
        case "waiting": return "等待家庭节点连接"
        case "fetching": return "正在查找家庭设备"
        case "ready": return "已发现 \(snapshot?.services.count ?? 0) 项，已发布 \(snapshot?.published ?? 0) 项"
        case "off": return "发现已关闭"
        case "error": return "发现服务失败"
        default: return "请确认 VPN 已连接"
        }
    }

    private var localFile: URL? {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first?
            .appendingPathComponent("Clash-Home.json")
    }

    private func pairingData(_ url: URL) -> Data? {
        let fd = open(url.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { return nil }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? handle.close() }
        var info = stat()
        guard fstat(fd, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG,
              (1...1024).contains(info.st_size), let bytes = try? handle.read(upToCount: 1025),
              bytes.count == info.st_size else { return nil }
        return bytes
    }

    private func importPairing(_ url: URL?, local: Bool) {
        guard discovery, enabled, !saving else { return }
        guard let url, let data = pairingData(url),
              let candidate = try? JSONDecoder().decode(HomeBonjourPairing.self, from: data),
              candidate.valid else {
            pairingHint = "无法读取有效配对，请选择不超过 1 KB 的中继 JSON 文件。"
            return
        }
        pairing = candidate
        localPairingData = local ? data : nil
        if sources.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { sources = candidate.address }
        feedback = ""
        pairingHint = "请核对中继地址和允许的家庭设备，再点「保存并应用」。"
    }

    private func clearPairing() {
        pairing = nil
        localPairingData = nil
        pairingHint = ""
        snapshot = nil
    }

    private func readBonjour(refresh: Bool) async {
        guard paired, let session = vpn.session else { snapshot = nil; return }
        if refresh { refreshing = true }
        defer { if refresh { refreshing = false } }
        let previous = pairing
        let reply = await ClashClient(session: session).send(
            ["cmd": refresh ? "refreshHomeBonjour" : "homeBonjourStatus"], timeoutNanoseconds: 2_000_000_000)
        guard paired, pairing == previous else { return }
        snapshot = reply.flatMap { try? JSONDecoder().decode(HomeBonjourSnapshot.self, from: $0) }
    }

    private func field(_ title: String, example: String, text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.subheadline)
            TextField(example, text: text)
                .keyboardType(.numbersAndPunctuation)
                .disableAutocorrection(true)
                .accessibilityLabel(title)
        }
        .disabled(saving)
    }

    private var statusText: String {
        switch status?.state {
        case "connected": return "已连接"
        case "waiting": return "等待家庭节点连接"
        case "off": return "已关闭"
        case "error": return "连接失败，请检查节点和授权"
        default: return "未连接或暂时不可用"
        }
    }

    private func currentNodes() async -> (profileID: String, nodes: [HomeAccessNode]) {
        let group = ClashAppIdentifiers.appGroupContainer
        return await Task.detached(priority: .userInitiated) { () -> (String, [HomeAccessNode]) in
            guard let group, let stored = try? ConfigResourceStore(containerURL: group).loadCurrent(),
                  let text = stored.text, let root = ConfigTransforms.parsedRoot(forYAML: text)?.root
            else { return ("", []) }
            return (stored.profileID, HomeAccessNode.candidates(in: root))
        }.value
    }

    private func load() async {
        let current = await currentNodes()
        guard !Task.isCancelled else { return }
        (profileID, nodes) = current
        saved = HomeAccessPolicy.load(in: ClashAppIdentifiers.appGroupContainer)
        if let saved, saved.profileID == profileID, nodes.contains(saved.selected) {
            enabled = true
            selected = saved.selected
            sources = saved.sources
            tcp = saved.tcp
            udp = saved.udp
            pairing = saved.pairing
            discovery = pairing != nil
        }
        loading = false
    }

    private func readStatus() async {
        guard let session = vpn.session,
              let data = await ClashClient(session: session).send(["cmd": "homeAccessStatus"], timeoutNanoseconds: 2_000_000_000)
        else { status = nil; snapshot = nil; return }
        status = try? JSONDecoder().decode(Status.self, from: data)
        if !refreshing { await readBonjour(refresh: false) }
    }

    private func save(disable: Bool) async {
        guard !saving else { return }
        saving = true
        defer { saving = false }
        do {
            let grant: HomeAccessPolicy?
            if disable {
                grant = nil
            } else {
                guard let selected, nodes.contains(selected) else { throw HomeAccessPolicy.Problem.node }
                if discovery && pairing == nil {
                    feedback = "请先导入配对文件，或关闭家庭设备发现。"
                    return
                }
                grant = try HomeAccessPolicy(profileID: profileID, node: selected, sources: sources, tcp: tcp, udp: udp, pairing: discovery ? pairing : nil)
                let current = await currentNodes()
                guard current.profileID == profileID, current.nodes.contains(selected) else {
                    feedback = "当前配置或家庭节点已变更，未保存。请返回并重新打开家庭访问。"
                    return
                }
            }
            try HomeAccessPolicy.save(grant, in: ClashAppIdentifiers.appGroupContainer)
            saved = grant
            enabled = !disable
            pairingHint = ""
            if grant?.pairing == nil {
                discovery = false
                clearPairing()
            } else if let localPairingData {
                if let url = localFile, pairingData(url) == localPairingData {
                    if unlink(url.path) != 0 { pairingHint = "已保存，请手动删除本机配对文件。" }
                } else {
                    pairingHint = "已保存。本机配对文件已更改或移走，未执行删除。"
                }
                self.localPairingData = nil
            }
        } catch let issue as HomeAccessPolicy.Problem {
            if disable, saved != nil { enabled = true }
            feedback = issue.localizedDescription
            return
        } catch {
            if disable, saved != nil { enabled = true }
            feedback = "无法修改本机授权，请检查应用组权限。"
            return
        }
        // Cover the short gap between the core settling and NetworkExtension accepting messages.
        for _ in 0..<25 where vpn.session?.status == .connecting {
            do { try await Task.sleep(nanoseconds: 200_000_000) } catch { break }
        }
        if vpn.session?.status == .connecting {
            feedback = "本机授权已修改。VPN 仍在连接，请连接后确认上方状态。"
            return
        }
        guard let session = vpn.session, ClashClient(session: session).isVPNActive else {
            feedback = disable ? "已清除本机授权。" : "已保存，下次连接时生效。"
            return
        }
        let reply = await ClashClient(session: session).send(["cmd": "refreshHomeAccess"])
        if let reply, let result = try? JSONDecoder().decode([String: Bool].self, from: reply), result["ok"] == true {
            feedback = disable ? "已关闭家庭访问。" : "已保存。请查看上方连接状态。"
        } else {
            feedback = "本机授权已修改，当前隧道尚未确认。请断开并重新连接 VPN。"
        }
        await readStatus()
    }
}

private struct HomeAirPlayPicker: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView { AVRoutePickerView() }
    func updateUIView(_ uiView: AVRoutePickerView, context: Context) {}
}
#endif
