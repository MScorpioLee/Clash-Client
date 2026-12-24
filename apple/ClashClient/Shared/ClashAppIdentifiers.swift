import Foundation









enum ClashAppIdentifiers {

    static let base = "org.example.clashloop"


    // SideStore can append a team suffix before the extension name.
    // All targets must agree on the host bundle and the shared group.
    static func hostID(_ identifier: String?, isExtension: Bool) -> String {
        guard let identifier, !identifier.isEmpty else { return base }
        guard isExtension else { return identifier }
        for suffix in [".extension", ".controls", ".share"] where identifier.hasSuffix(suffix) {
            return String(identifier.dropLast(suffix.count))
        }
        return base
    }

    #if os(iOS)
    static let appBundleID = hostID(Bundle.main.bundleIdentifier,
                                    isExtension: Bundle.main.bundleURL.pathExtension == "appex")
    #else
    static let appBundleID = base
    #endif


    static let macAppBundleID = "org.example.clashloop"


    static let tvAppBundleID = "org.example.clashloop"


    static let packetTunnelExtensionBundleID = appBundleID + ".extension"


    static let macPacketTunnelExtensionBundleID = "org.example.clashloop.packet-tunnel"


    static let controlsExtensionBundleID = appBundleID + ".controls"


    static let shareExtensionBundleID = appBundleID + ".share"


    static let tvPacketTunnelExtensionBundleID = "org.example.clashloop.tvextension"









    static let appGroup: String = {
        #if os(iOS)
        if appBundleID != base {
            let candidate = "group." + appBundleID
            if FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: candidate) != nil {
                return candidate
            }
        }
        #endif
        return "group." + base
    }()














    static var defaultsSuite: String {


        return appGroup
    }




    static let iCloudContainer = "iCloud.org.example.clashloop"


    static let backgroundRefreshTask = "org.example.clashloop.refresh"


    static let keychainService = "org.example.clashloop.credentials"
}
