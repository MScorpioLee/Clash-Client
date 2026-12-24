#if os(iOS)
import SwiftUI

struct LocalDNSModeSection: View {
    @Environment(\.locale) private var locale
    @AppStorage(LocalDNSMode.key, store: UserDefaults(suiteName: ClashAppIdentifiers.defaultsSuite))
    private var mode: LocalDNSMode = .follow

    @Binding var ipv6: LocalIPv6Mode
    let includeAllNetworks: Bool

    private var chinese: Bool { locale.identifier.hasPrefix("zh") }

    var body: some View {
        Section {
            Picker(selection: ipv6 == .direct ? Binding.constant(LocalDNSMode.redirHost) : $mode) {
                Text(verbatim: chinese ? "跟随配置" : "Follow profile").tag(LocalDNSMode.follow)
                Text(verbatim: "Fake-IP").tag(LocalDNSMode.fakeIP)
                Text(verbatim: "Redir-Host").tag(LocalDNSMode.redirHost)
            } label: {
                Text(verbatim: chinese ? "DNS 模式" : "DNS mode")
            }
            .pickerStyle(.inline)
            .labelsHidden()
            .disabled(ipv6 == .direct)
            .accessibilityIdentifier("tunnel.localDNSMode")
        } header: {
            Text(verbatim: chinese ? "DNS 模式" : "DNS mode")
        } footer: {
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: description)
                Text(verbatim: chinese
                     ? "适用于此设备上的所有配置。更改后请重新连接 VPN，订阅更新不会覆盖此选择。"
                     : "Applies to all profiles on this device. Reconnect the VPN to apply. Subscription updates keep this choice.")
            }
        }
        Section {
            Picker(selection: $ipv6) {
                Text(verbatim: chinese ? "跟随配置" : "Follow profile")
                    .tag(LocalIPv6Mode.follow)
                Text(verbatim: chinese ? "系统直连" : "Direct via iOS")
                    .tag(LocalIPv6Mode.direct)
                    .disabled(includeAllNetworks)
                Text(verbatim: chinese ? "Clash 接管" : "Route through Clash")
                    .tag(LocalIPv6Mode.tunnel)
            } label: {
                Text(verbatim: chinese ? "IPv6 代理" : "IPv6 routing")
            }
            .pickerStyle(.inline)
            .labelsHidden()
            .accessibilityIdentifier("tunnel.localIPv6Mode")
        } header: {
            Text(verbatim: chinese ? "IPv6 代理" : "IPv6 routing")
        } footer: {
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: ipv6Description)
                if includeAllNetworks {
                    Text(verbatim: chinese
                         ? "先关闭「包括所有网络」才能使用系统直连。"
                         : "Turn off Include All Networks to use direct IPv6.")
                }
                Text(verbatim: chinese
                     ? "适用于本机所有配置。更改后请断开并重新连接 VPN。"
                     : "Applies to all profiles on this device. Disconnect and reconnect the VPN after changing this setting.")
            }
        }
    }

    private var ipv6Description: String {
        switch ipv6 {
        case .follow:
            return chinese ? "沿用当前配置的 IPv6 和 DNS 设置，保留上方 DNS 模式选择。"
                           : "Use the profile’s IPv6 settings with your DNS choice above."
        case .direct:
            return chinese
                ? "IPv6 流量由系统直连，不经过 Clash 分流。网站可能看到你的真实 IPv6 地址。IPv4 仍按原规则处理。"
                : "Native IPv6 bypasses Clash rules and can expose your IPv6 address to sites. IPv4 still follows your rules."
        case .tunnel:
            return chinese
                ? "IPv6 和 IPv4 都交给 Clash 按规则分流。匹配直连规则的请求仍会直连。"
                : "Clash applies your rules to IPv6 and IPv4. Direct rules still use a direct connection."
        }
    }

    private var description: String {
        if ipv6 == .direct {
            return chinese ? "系统直连需要真实地址，暂用 Redir-Host。切回其他 IPv6 模式时恢复原选择。"
                           : "Native IPv6 needs real addresses. Redir-Host is active until you switch IPv6 modes."
        }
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
