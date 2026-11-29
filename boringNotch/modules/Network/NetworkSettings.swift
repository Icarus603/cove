//
//  NetworkSettings.swift
//  boringNotch
//
//  Settings → Network: when the checks run, whether the full address is shown, and which outside services they ask.
//

import SwiftUI

struct NetworkSettings: View {
    @AppStorage(NetworkStore.autoCheckKey) private var autoCheck = true
    @AppStorage(NetworkStore.revealAddressKey) private var revealAddress = false

    var body: some View {
        Form {
            Section {
                Toggle("Check when the tab opens", isOn: $autoCheck)
                Toggle("Show the full address", isOn: $revealAddress)
            } footer: {
                Text("A result younger than five minutes is kept. Cove also checks again a moment after your network changes while the tab is open. Nothing runs in the background and nothing is stored.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section {
                LabeledContent("Reachability") { Text(verbatim: "claude.ai, api.anthropic.com, platform.claude.com").foregroundStyle(.secondary) }
                LabeledContent("Address") { Text(verbatim: "Cloudflare, ip-api.com, ipapi.is, ipwho.is").foregroundStyle(.secondary) }
                LabeledContent("Reputation") { Text(verbatim: "Google DNS, Cloudflare DNS, Tor Project").foregroundStyle(.secondary) }
                LabeledContent("Leaks") { Text(verbatim: "Google DNS, Cloudflare STUN, ipify").foregroundStyle(.secondary) }
                LabeledContent("Status") { Text(verbatim: "status.claude.com").foregroundStyle(.secondary) }
            } header: {
                Text("Services asked")
            } footer: {
                Text("These services see your public address, as every site you visit does. Cove sends them nothing else. ip-api.com is reached over plain http, so that one request is not encrypted.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section {
                Link("Where Claude is available", destination: URL(string: "https://www.anthropic.com/supported-countries")!)
            } header: {
                Text("Supported countries")
            } footer: {
                Text("Cove carries a copy of the list, taken on 29 November 2026. Anthropic changes it now and then, so an API that answers from your region counts for more than the list.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}
