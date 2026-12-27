import Foundation

@main enum ContainerOwnershipTests {
    static func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
        precondition(condition(), message)
    }

    static func main() {
        // 1. Data-container exclusivity (rgIsExclusiveDataContainer)
        expect(
            rgIsExclusiveDataContainer(
                isSandboxOnly: true,
                bundleIdentifier: nil,
                resolvedAppGroup: nil,
                ownAppGroup: "group.app.regram.ios"
            ),
            "Sandbox-only builds exclusively own their private data directory"
        )
        expect(
            rgIsExclusiveDataContainer(
                isSandboxOnly: true,
                bundleIdentifier: "com.enterprise.regram",
                resolvedAppGroup: "group.com.shared.pool",
                ownAppGroup: "group.com.enterprise.regram"
            ),
            "Sandbox-only builds ignore any borrowed App Group for data-container ownership"
        )
        expect(
            rgIsExclusiveDataContainer(
                isSandboxOnly: false,
                bundleIdentifier: "com.example.regram",
                resolvedAppGroup: "group.com.example.regram",
                ownAppGroup: "group.com.example.regram"
            ),
            "Matching group.<bundleId> is exclusively owned"
        )
        expect(
            rgIsExclusiveDataContainer(
                isSandboxOnly: false,
                bundleIdentifier: "com.example.regram.NotificationService",
                resolvedAppGroup: "group.com.example.regram",
                ownAppGroup: "group.com.example.regram"
            ),
            "Extension resolving its base app group exclusively owns the data container"
        )
        expect(
            !rgIsExclusiveDataContainer(
                isSandboxOnly: false,
                bundleIdentifier: "com.example.regram",
                resolvedAppGroup: "group.com.shared.enterprise",
                ownAppGroup: "group.com.example.regram"
            ),
            "Borrowed shared App Group must never be treated as exclusively owned"
        )
        expect(
            !rgIsExclusiveDataContainer(
                isSandboxOnly: false,
                bundleIdentifier: "com.example.regram",
                resolvedAppGroup: nil,
                ownAppGroup: "group.com.example.regram"
            ),
            "Unresolved App Group must fail safe to non-exclusive"
        )
        expect(
            !rgIsExclusiveDataContainer(
                isSandboxOnly: false,
                bundleIdentifier: nil,
                resolvedAppGroup: "group.app.regram.ios",
                ownAppGroup: "group.app.regram.ios"
            ),
            "Missing bundleIdentifier must not match fallback app group as exclusive"
        )
        expect(
            !rgIsExclusiveDataContainer(
                isSandboxOnly: false,
                bundleIdentifier: "",
                resolvedAppGroup: "group.app.regram.ios",
                ownAppGroup: "group.app.regram.ios"
            ),
            "Empty bundleIdentifier must not match fallback app group as exclusive"
        )

        // 2. Keychain exclusivity (rgIsExclusiveKeychain)
        expect(
            rgIsExclusiveKeychain(
                isSandboxOnly: false,
                applicationIdentifier: "TEAM123456.com.example.regram",
                keychainAccessGroups: ["TEAM123456.com.example.regram"],
                appGroups: ["group.com.example.regram"],
                ownAppGroup: "group.com.example.regram"
            ),
            "Dedicated app with exact appId, keychain group, and own app group owns its keychain exclusively"
        )
        expect(
            rgIsExclusiveKeychain(
                isSandboxOnly: false,
                applicationIdentifier: "TEAM123456.com.example.regram",
                keychainAccessGroups: [],
                appGroups: ["group.com.example.regram"],
                ownAppGroup: "group.com.example.regram"
            ),
            "Dedicated app with omitted keychain-access-groups defaults solely to application-identifier"
        )
        expect(
            rgIsExclusiveKeychain(
                isSandboxOnly: false,
                applicationIdentifier: "TEAM123456.com.example.regram",
                keychainAccessGroups: ["", "TEAM123456.com.example.regram"],
                appGroups: ["", "group.com.example.regram"],
                ownAppGroup: "group.com.example.regram"
            ),
            "Empty entitlement entries are ignored"
        )
        expect(
            !rgIsExclusiveKeychain(
                isSandboxOnly: true,
                applicationIdentifier: "TEAM123456.com.example.regram",
                keychainAccessGroups: ["TEAM123456.com.example.regram"],
                appGroups: [],
                ownAppGroup: "group.com.example.regram"
            ),
            "Sandbox-only host builds (LiveContainer/LCSign) must never perform unscoped keychain wipes"
        )
        expect(
            !rgIsExclusiveKeychain(
                isSandboxOnly: false,
                applicationIdentifier: nil,
                keychainAccessGroups: [],
                appGroups: ["group.com.example.regram"],
                ownAppGroup: "group.com.example.regram"
            ),
            "Missing application-identifier must fail safe to scoped keychain cleanup"
        )
        expect(
            !rgIsExclusiveKeychain(
                isSandboxOnly: false,
                applicationIdentifier: "TEAM123456.*",
                keychainAccessGroups: [],
                appGroups: ["group.com.example.regram"],
                ownAppGroup: "group.com.example.regram"
            ),
            "Wildcard application-identifier must fail safe to scoped keychain cleanup"
        )
        expect(
            !rgIsExclusiveKeychain(
                isSandboxOnly: false,
                applicationIdentifier: "TEAM123456.com.example.regram",
                keychainAccessGroups: ["TEAM123456.*"],
                appGroups: ["group.com.example.regram"],
                ownAppGroup: "group.com.example.regram"
            ),
            "Wildcard keychain-access-groups (TEAMID.*) can access sibling apps and must stay scoped"
        )
        expect(
            !rgIsExclusiveKeychain(
                isSandboxOnly: false,
                applicationIdentifier: "TEAM123456.com.example.regram",
                keychainAccessGroups: ["TEAM123456.com.example.regram", "TEAM123456.com.shared.suite"],
                appGroups: ["group.com.example.regram"],
                ownAppGroup: "group.com.example.regram"
            ),
            "Additional shared keychain-access-groups must stay scoped"
        )
        expect(
            !rgIsExclusiveKeychain(
                isSandboxOnly: false,
                applicationIdentifier: "TEAM123456.com.example.regram",
                keychainAccessGroups: ["TEAM123456.com.example.regram"],
                appGroups: ["group.com.shared.enterprise"],
                ownAppGroup: "group.com.example.regram"
            ),
            "Borrowed App Group is also a shared keychain access group and must stay scoped"
        )
        expect(
            !rgIsExclusiveKeychain(
                isSandboxOnly: false,
                applicationIdentifier: "TEAM123456.com.example.regram",
                keychainAccessGroups: ["TEAM123456.com.example.regram"],
                appGroups: ["group.com.example.regram", "group.com.shared.enterprise"],
                ownAppGroup: "group.com.example.regram"
            ),
            "Multi-App-Group entitlements expose sibling app keychain items even when own group resolves"
        )

        // 3. Synthetic shared UserDefaults scoped removal preserves sibling app keys
        let suite = "Regram.ContainerOwnership.Tests." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(true, forKey: "antiRevoke")
        defaults.set(true, forKey: "antiSelfDestruct")
        defaults.set("keep-me", forKey: "Surge.profileName")
        for key in ["antiRevoke", "antiSelfDestruct"] {
            defaults.removeObject(forKey: key)
        }
        expect(defaults.object(forKey: "antiRevoke") == nil, "Regram shared key should be cleared")
        expect(defaults.object(forKey: "antiSelfDestruct") == nil, "Newly covered Regram shared key should be cleared")
        expect(defaults.string(forKey: "Surge.profileName") == "keep-me", "Sibling app shared key must survive scoped wipe")

        print("Container ownership checks passed: data-container & keychain exclusivity rules verified.")
    }
}
