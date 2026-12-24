#if os(iOS)
import SwiftUI
import UIKit

private enum BonjourLabels {
    static let names: [String: String] = [
        "airplay": "隔空播放", "raop": "隔空播放音频", "smb": "SMB 文件共享",
        "adisk": "网络磁盘", "device-info": "设备信息", "ipp": "IPP 打印",
        "ipps": "安全 IPP 打印", "printer": "网络打印机", "pdl-datastream": "打印数据流",
        "scanner": "扫描仪", "uscan": "网络扫描", "uscans": "安全网络扫描",
        "http": "HTTP 网页", "https": "HTTPS 网页", "webdav": "WebDAV", "webdavs": "安全 WebDAV",
        "ssh": "SSH", "sftp-ssh": "SFTP", "afpovertcp": "Apple 文件共享", "rfb": "屏幕共享",
        "googlecast": "Google Cast", "spotify-connect": "Spotify Connect",
        "androidtvremote2": "Android TV 遥控器", "sonysmarthome": "索尼智能家居",
        "miot-central": "米家中枢", "trim": "飞牛 NAS", "trim_music": "飞牛音乐",
        "trim_media": "飞牛影视", "nut": "网络 UPS", "hap": "HomeKit 配件",
        "companion-link": "Apple 设备互联", "mediaremotetv": "电视遥控器", "homekit": "HomeKit",
        "mqtt": "MQTT", "secure-mqtt": "安全 MQTT", "daap": "音乐共享",
        "touch-able": "媒体遥控", "dacp": "媒体控制", "matter": "Matter",
        "matterc": "Matter 配网", "matterd": "Matter 控制器", "meshcop": "Thread 边界路由器",
        "coap": "CoAP", "coaps": "安全 CoAP"
    ]

    static func title(_ type: String) -> String {
        let key = String(type.dropFirst().dropLast(5))
        return names[key] ?? key
    }

    static func ordered(_ types: Set<String>) -> [String] {
        types.sorted {
            let a = title($0), b = title($1)
            return a == b ? $0 < $1 : a.localizedStandardCompare(b) == .orderedAscending
        }
    }
}

struct HomeBonjourSharingView: View {
    @Binding var selection: Set<String>
    @State private var search = ""

    private var filtered: [String] {
        BonjourLabels.ordered(HomeBonjourTypes.supported).filter {
            search.isEmpty || $0.localizedCaseInsensitiveContains(search)
                || BonjourLabels.title($0).localizedCaseInsensitiveContains(search)
        }
    }

    var body: some View {
        List {
            Section {
                preset("仅在 Clash 中查看", types: [])
                preset("仅隔空播放与音频", types: HomeBonjourTypes.airPlay)
                preset("所有兼容类型", types: HomeBonjourTypes.supported)
            } footer: {
                Text("选择其他 App 可以在本机发现的服务类型。仅对可信家庭网络开放所需类型。返回家庭访问页后点「保存并应用」。")
            }
            Section {
                ForEach(filtered, id: \.self) { type in
                    Toggle(isOn: Binding(
                        get: { selection.contains(type) },
                        set: { on in
                            if on { selection.insert(type) } else { selection.remove(type) }
                        })) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(verbatim: BonjourLabels.title(type))
                            Text(verbatim: type).font(.caption.monospaced()).foregroundStyle(.secondary)
                        }
                    }
                }
            } header: {
                Text("自选类型 · 已选 \(selection.count) 项")
            }
        }
        .navigationTitle("向本机 App 发布")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $search, prompt: "搜索服务类型")
    }

    private func preset(_ title: String, types: Set<String>) -> some View {
        Button { selection = types } label: {
            HStack {
                Text(verbatim: title)
                Spacer()
                if selection == types { Image(systemName: "checkmark") }
            }.contentShape(Rectangle())
        }
        .accessibilityAddTraits(selection == types ? .isSelected : [])
    }
}

struct HomeBonjourCatalogView: View {
    @Environment(\.dismiss) private var dismiss
    @Binding var snapshot: HomeBonjourSnapshot?
    let allowed: Set<String>
    let refresh: () async -> Void
    @State private var search = ""
    @State private var type = ""
    @State private var sending = false

    private var services: [HomeBonjourService] { snapshot?.services ?? [] }
    private var addresses: Set<String> { Set(services.map(\.address)) }
    private var types: [String] { BonjourLabels.ordered(Set(services.map(\.type))) }
    private var busy: Bool { sending || snapshot?.refreshing == true }

    private var filtered: [String: [Int]] {
        let items = services
        let indices = items.indices.filter { i in
            let item = items[i]
            guard type.isEmpty || type == item.type else { return false }
            let terms = [item.name, item.type, item.address, String(item.port), BonjourLabels.title(item.type)]
            return search.isEmpty || terms.contains { $0.localizedCaseInsensitiveContains(search) }
        }
        return Dictionary(grouping: indices) { items[$0].address }
    }

    private var emptyMessage: String {
        switch snapshot?.state {
        case "error": return "中继查询失败，请检查家庭节点和配对。"
        case "waiting", "off", nil: return "请确认家庭节点已连接并启用设备发现。"
        case "fetching": return "正在查找家庭网络中的服务…"
        default: return services.isEmpty ? "暂未发现服务，请检查设备是否在线并开启局域网发现。" : "没有符合条件的服务。"
        }
    }

    var body: some View {
        NavigationView {
            List {
                Section {
                    Text("\(addresses.count) 个地址 · \(services.count) 项服务 · 已发布 \(snapshot?.published ?? 0) 项")
                        .font(.subheadline).monospacedDigit()
                    Picker("服务类型", selection: $type) {
                        Text("全部类型").tag("")
                        ForEach(types, id: \.self) { key in
                            Text(verbatim: "\(BonjourLabels.title(key)) · \(key)").tag(key)
                        }
                    }
                    .pickerStyle(.menu)
                    if snapshot?.limited == true {
                        Text("已达到记录数或大小上限，部分服务可能未显示或未发布。可缩小发布范围。")
                    }
                    if snapshot?.legacy == true { Text("旧版中继仅提供隔空播放服务。") }
                    if let issue = snapshot?.error { Text(verbatim: issue) }
                } footer: {
                    Text("按家庭内网地址分组。同一台设备可提供多项服务。已发布表示本机 Bonjour 注册成功，实际连接仍需相应 App 支持和家庭路由。")
                }
                let grouped = filtered
                if grouped.isEmpty { Text(emptyMessage).foregroundStyle(.secondary) }
                ForEach(grouped.keys.sorted { $0.localizedStandardCompare($1) == .orderedAscending }, id: \.self) { address in
                    Section {
                        ForEach(grouped[address] ?? [], id: \.self) { i in
                            if services.indices.contains(i) {
                                row(services[i], published: snapshot?.publishedIndices?.contains(i) == true)
                            }
                        }
                    } header: {
                        Text(verbatim: address).font(.subheadline.monospacedDigit()).textSelection(.enabled)
                    }
                }
            }
            .navigationTitle("Bonjour 服务")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $search, prompt: "名称、服务类型、地址或端口")
            .onChange(of: types) { updated in
                if !type.isEmpty && !updated.contains(type) { type = "" }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("完成") { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    if busy { ProgressView().accessibilityLabel("正在刷新") }
                    else {
                        Button {
                            sending = true
                            Task { await refresh(); sending = false }
                        } label: { Image(systemName: "arrow.clockwise") }
                        .accessibilityLabel("刷新服务")
                    }
                }
            }
        }
        .navigationViewStyle(.stack)
    }

    private func row(_ item: HomeBonjourService, published: Bool) -> some View {
        let status = published ? "已发布" : !item.canPublish ? "仅可查看" :
            allowed.contains(item.type) ? "尚未发布" : "仅在 Clash 中"
        return VStack(alignment: .leading, spacing: 6) {
            Text(verbatim: item.name).font(.headline).textSelection(.enabled)
            Text(verbatim: "\(BonjourLabels.title(item.type)) · \(item.type)")
                .font(.subheadline).foregroundStyle(.secondary)
            if item.port > 0 {
                Text(verbatim: "\(item.address):\(item.port)").font(.callout.monospacedDigit()).textSelection(.enabled)
            }
            Label(status, systemImage: published ? "checkmark.circle" : "list.bullet")
                .font(.caption).foregroundStyle(published ? Color.green : Color.secondary)
        }
        .padding(.vertical, 3)
        .contextMenu {
            Button("复制地址") { UIPasteboard.general.string = item.address }
            if item.port > 0 {
                Button("复制地址和端口") { UIPasteboard.general.string = "\(item.address):\(item.port)" }
            }
            Button("复制服务类型") { UIPasteboard.general.string = item.type }
        }
    }
}
#endif
