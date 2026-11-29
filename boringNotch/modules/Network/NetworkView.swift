//
//  NetworkView.swift
//  boringNotch
//
//  The Network tab: the short answer as six small cards. A pill on the header says what Claude can expect from this connection; each
//  card has three rows with a coloured pill for how it went. Everything behind them (reasons, evidence, advice) is in the details
//  window, one button away.
//

import NotchKit
import SwiftUI

struct NetworkView: View {
    @ObservedObject private var store = NetworkStore.shared
    @AppStorage(NetworkStore.revealAddressKey) private var revealAddress = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            header
            if let snapshot = store.snapshot, let report = store.report {
                cards(snapshot, report)
            } else {
                placeholder
            }
        }
        .padding(.horizontal, 4)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    // MARK: Header

    private func show(_ address: String) -> String {
        revealAddress ? address : NetCheckFormat.maskedAddress(address)
    }

    private var header: some View {
        HStack(spacing: 8) {
            if let report = store.report { verdictPill(report.verdict) }
            headerText
            Spacer()
            Button { revealAddress.toggle() } label: {
                Image(systemName: revealAddress ? "eye" : "eye.slash").font(.caption2).foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .help(Text("Show or hide the full address."))
            Button { store.refresh() } label: {
                if store.isRunning {
                    ProgressView().controlSize(.mini)
                } else {
                    Image(systemName: "arrow.clockwise").font(.caption2).foregroundStyle(.secondary)
                }
            }
            .buttonStyle(.plain)
            .disabled(store.isRunning)
            .frame(width: 14, height: 14)
            .help(Text("Check again"))
            Button { NetworkWindowController.shared.show() } label: {
                HStack(spacing: 4) {
                    Image(systemName: "arrow.up.forward.app").font(.system(size: 9, weight: .semibold))
                    Text("Details").font(.system(size: 10, weight: .semibold))
                }
                .padding(.horizontal, 8).padding(.vertical, 3)
                .background(Capsule().fill(Color.effectiveAccent.opacity(0.85)))
                .foregroundStyle(.white)
            }
            .buttonStyle(.plain)
            .help(Text("Open the detailed checks"))
        }
        .frame(height: 18)
    }

    /// "Claude: Suitable", in the colour of the verdict.
    private func verdictPill(_ verdict: Verdict) -> some View {
        HStack(spacing: 4) {
            Image(systemName: NetworkText.symbol(verdict)).font(.system(size: 10))
            Text("Claude").font(.system(size: 10, weight: .bold))
            Text(NetworkText.verdict(verdict)).font(.system(size: 10, weight: .semibold))
        }
        .padding(.horizontal, 8).padding(.vertical, 2)
        .background(Capsule().fill(NetworkText.color(verdict).opacity(0.2)))
        .foregroundStyle(NetworkText.color(verdict))
        .help(Text(NetworkText.verdictSentence(verdict)))
    }

    @ViewBuilder private var headerText: some View {
        if store.isRunning, store.snapshot == nil {
            Text("Checking…").font(.caption).foregroundStyle(.secondary)
        } else if let snapshot = store.snapshot {
            if let ip = snapshot.ip {
                let place = snapshot.geo.first(where: { $0.countryCode != nil })
                Text(show(ip)).font(.system(size: 11, weight: .semibold, design: .monospaced))
                if let country = snapshot.countryCode {
                    Text([NetCheckFormat.flag(country), place?.city, NetworkText.country(country)]
                        .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "))
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            } else {
                Text("No connection to the internet").font(.caption).foregroundStyle(.secondary)
            }
        } else {
            Text("Network").font(.caption).foregroundStyle(.secondary)
        }
    }

    private var placeholder: some View {
        VStack(spacing: 8) {
            if store.isRunning {
                ProgressView().controlSize(.small)
                Text("Checking your connection for Claude…").font(.callout).foregroundStyle(.secondary)
            } else {
                Text("Check whether this connection suits Claude.").font(.callout).foregroundStyle(.secondary)
                Button { store.refresh() } label: {
                    Text("Check now")
                        .font(.system(size: 11, weight: .semibold))
                        .padding(.horizontal, 10).padding(.vertical, 4)
                        .background(Capsule().fill(Color.effectiveAccent.opacity(0.85)))
                        .foregroundStyle(.white)
                }
                .buttonStyle(.plain)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: Cards

    private func cards(_ snapshot: NetSnapshot, _ report: NetReport) -> some View {
        let all = NetworkSummary.cards(snapshot, report)
        let columns = Array(repeating: GridItem(.flexible(), spacing: 8, alignment: .top), count: 3)
        return LazyVGrid(columns: columns, spacing: 8) {
            ForEach(all) { card in
                SummaryCardView(card: card, style: .notch)
                    .frame(height: NetworkStore.cardHeight)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.white.opacity(0.07)))
            }
        }
    }
}
