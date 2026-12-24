#if os(iOS)
import SwiftUI

struct LocalDNSModeSection: View {
    @Environment(\.locale) private var locale
    @AppStorage(LocalDNSMode.key, store: UserDefaults(suiteName: ClashAppIdentifiers.defaultsSuite))
    private var mode: LocalDNSMode = .follow

    private var chinese: Bool { locale.identifier.hasPrefix("zh") }

    var body: some View {
        Section {
            Picker(selection: $mode) {
                Text(verbatim: chinese ? "跟随配置" : "Follow profile").tag(LocalDNSMode.follow)
                Text(verbatim: "Fake-IP").tag(LocalDNSMode.fakeIP)
                Text(verbatim: "Redir-Host").tag(LocalDNSMode.redirHost)
            } label: {
                Text(verbatim: chinese ? "DNS 模式" : "DNS mode")
            }
            .pickerStyle(.menu)
            .accessibilityIdentifier("tunnel.localDNSMode")
        } footer: {
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: description)
                Text(verbatim: chinese
                     ? "适用于此设备上的所有配置。更改后请重新连接 VPN，订阅更新不会覆盖此选择。"
                     : "Applies to all profiles on this device. Reconnect the VPN to apply. Subscription updates keep this choice.")
            }
        }
    }

    private var description: String {
        switch mode {
        case .follow:
            return chinese ? "使用当前配置的 DNS 设置。" : "Use the DNS mode in the current profile."
        case .fakeIP:
            return chinese ? "用虚拟 IP 识别域名。部分网络电话可能无法注册。" : "Use virtual IPs for domain matching. Some VoIP apps may fail to register."
        case .redirHost:
            return chinese ? "返回真实 IP。网络电话注册失败时可以试用此模式。" : "Return real IP addresses. Try this if a VoIP app cannot register."
        }
    }
}
#endif
