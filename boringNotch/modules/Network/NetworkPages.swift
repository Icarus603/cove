//
//  NetworkPages.swift
//  boringNotch
//
//  The pages of the Network details window: the overview with the verdict and every check at a glance, and one page per group of
//  checks with a card for each check.
//

import NotchKit
import SwiftUI

// MARK: - Pieces shared by the pages

/// The surface cards sit on in the window.
struct NetworkCardBackground: ViewModifier {
    func body(content: Content) -> some View {
        content
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.04)))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5))
    }
}

extension View {
    func networkCard() -> some View { modifier(NetworkCardBackground()) }
}

/// A pill with the status in words, tinted with its colour.
struct NetworkStatusBadge: View {
    let status: CheckStatus

    var body: some View {
        Text(NetworkText.status(status))
            .font(.system(size: 10, weight: .semibold))
            .padding(.horizontal, 7).padding(.vertical, 2)
            .background(Capsule().fill(NetworkText.color(status).opacity(0.18)))
            .foregroundStyle(NetworkText.color(status))
    }
}

// MARK: - Overview

struct NetworkOverviewPage: View {
    let snapshot: NetSnapshot
    let report: NetReport
    let reveal: Bool
    let open: (CheckCategory) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            hero
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 290), spacing: 12, alignment: .top)], alignment: .leading, spacing: 12) {
                let cards = NetworkSummary.cards(snapshot, report)
                let tallest = cards.map(\.rows.count).max() ?? 3
                ForEach(cards) { card in
                    Button { open(card.category) } label: {
                        SummaryCardView(card: card, style: .window, reservedRows: tallest)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .networkCard()
                }
            }
        }
    }

    private var hero: some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: NetworkText.symbol(report.verdict))
                .font(.system(size: 34))
                .foregroundStyle(NetworkText.color(report.verdict))
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 8) {
                    Text("Claude").font(.system(size: 20, weight: .bold))
                    Text(NetworkText.verdict(report.verdict))
                        .font(.system(size: 12, weight: .semibold))
                        .padding(.horizontal, 9).padding(.vertical, 3)
                        .background(Capsule().fill(NetworkText.color(report.verdict).opacity(0.2)))
                        .foregroundStyle(NetworkText.color(report.verdict))
                }
                Text(NetworkText.verdictSentence(report.verdict)).font(.system(size: 13))
                if let ip = snapshot.ip {
                    Text(exitLine(ip)).font(.system(size: 11)).foregroundStyle(.secondary)
                }
                HStack(spacing: 12) {
                    count(.pass)
                    count(.info)
                    count(.warning)
                    count(.failure)
                    count(.unavailable)
                }
                .padding(.top, 2)
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .networkCard()
    }

    private func exitLine(_ ip: String) -> String {
        let address = reveal ? ip : NetCheckFormat.maskedAddress(ip)
        let place = snapshot.geo.first(where: { $0.countryCode != nil })?.placeName
        let network = [snapshot.profile?.asn, snapshot.profile?.organization].compactMap { $0 }.joined(separator: " · ")
        return [address, place, network].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: "  ·  ")
    }

    private func count(_ status: CheckStatus) -> some View {
        let number = report.count(status)
        return HStack(spacing: 4) {
            Circle().fill(NetworkText.color(status)).frame(width: 7, height: 7)
            Text("\(number)").font(.system(size: 12, weight: .semibold)).monospacedDigit()
            Text(NetworkText.status(status)).font(.system(size: 11)).foregroundStyle(.secondary)
        }
        .opacity(number == 0 ? 0.45 : 1)
    }
}

// MARK: - A group of checks

struct NetworkCategoryPage: View {
    let category: CheckCategory
    let snapshot: NetSnapshot
    let report: NetReport
    let reveal: Bool

    var body: some View {
        ForEach(report.results(in: category), id: \.id) { result in
            NetworkCheckCard(result: result, snapshot: snapshot, reveal: reveal)
        }
    }
}

/// One check: its result on top, and under it what it does, why it matters, the evidence and what to do.
struct NetworkCheckCard: View {
    let result: CheckResult
    let snapshot: NetSnapshot
    let reveal: Bool
    @State private var expanded = true

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button { withAnimation(.smooth(duration: 0.2)) { expanded.toggle() } } label: {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: NetworkText.symbol(result.status))
                        .font(.system(size: 17))
                        .foregroundStyle(NetworkText.color(result.status))
                        .frame(width: 22)
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 8) {
                            Text(NetworkText.title(result.id)).font(.system(size: 14, weight: .semibold))
                            NetworkStatusBadge(status: result.status)
                        }
                        Text(NetworkText.result(result.kind)).font(.system(size: 12)).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.down").font(.system(size: 10, weight: .semibold)).foregroundStyle(.tertiary)
                        .rotationEffect(.degrees(expanded ? 0 : -90))
                }
                .padding(12)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if expanded {
                Divider()
                VStack(alignment: .leading, spacing: 12) {
                    section("What it checks", NetworkText.what(result.id))
                    section("Why it matters", NetworkText.why(result.id))
                    NetworkEvidenceView(id: result.id, snapshot: snapshot, reveal: reveal)
                    if result.status == .warning || result.status == .failure, let advice = NetworkText.advice(result.id) {
                        HStack(alignment: .top, spacing: 8) {
                            Image(systemName: "lightbulb").foregroundStyle(Color.coveWarning).frame(width: 16)
                            Text(advice).font(.system(size: 12)).fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.coveWarning.opacity(0.12)))
                    }
                }
                .padding(12)
            }
        }
        .networkCard()
    }

    private func section(_ title: LocalizedStringKey, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary).textCase(.uppercase)
            Text(text).font(.system(size: 12)).fixedSize(horizontal: false, vertical: true)
        }
    }
}
