//
//  ShelfItemView.swift
//  boringNotch
//
//  Created by Alexander on 2025-09-24.
//

import SwiftUI
import AppKit

struct ShelfView: View {
    @EnvironmentObject var vm: BoringViewModel
    @StateObject var tvm = ShelfStateViewModel.shared
    @StateObject var selection = ShelfSelectionModel.shared
    @StateObject private var quickLookService = QuickLookService()
    @State private var itemFrames: [UUID: CGRect] = [:]
    @State private var marquee: CGRect?

    var body: some View {
        HStack(spacing: 12) {
            FileShareView()
                .aspectRatio(1, contentMode: .fit)
                .environmentObject(vm)
            panel
        }
        // Bind Quick Look to shelf selection
        .onChange(of: selection.selectedIDs) {
            updateQuickLookSelection()
        }
        .quickLookPresenter(using: quickLookService)
    }
    
    private func updateQuickLookSelection() {
        guard quickLookService.isQuickLookOpen && !selection.selectedIDs.isEmpty else { return }
        
        let selectedItems = selection.selectedItems(in: tvm.items)
        let urls: [URL] = selectedItems.compactMap { item in
            if let fileURL = item.fileURL {
                return fileURL
            }
            if case .link(let url) = item.kind {
                return url
            }
            return nil
        }
        
        if !urls.isEmpty {
            quickLookService.updateSelection(urls: urls)
        }
    }

    var panel: some View {
        RoundedRectangle(cornerRadius: 16)
            .stroke(
                vm.dragDetectorTargeting
                    ? Color.white.opacity(0.85)
                    : Color.white.opacity(0.1),
                style: StrokeStyle(lineWidth: 3, lineCap: .round, dash: [10])
            )
            .overlay {
                content
                    .padding(tvm.isEmpty ? 16 : 8)
            }
            .transaction { transaction in
                transaction.animation = vm.animation
            }
            .contentShape(Rectangle())
            .gesture(SpatialTapGesture().onEnded { tap in
                if !isOnItem(tap.location) { selection.clear() }
            })
            .coordinateSpace(name: Self.panelSpace)
            .onPreferenceChange(ItemFramePreferenceKey.self) { itemFrames = $0 }
            .gesture(marqueeGesture)
            .overlay {
                if let marquee {
                    RoundedRectangle(cornerRadius: 3)
                        .fill(Color.effectiveAccent.opacity(0.15))
                        .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(Color.effectiveAccent.opacity(0.8), lineWidth: 1))
                        .frame(width: marquee.width, height: marquee.height)
                        .position(x: marquee.midX, y: marquee.midY)
                        .allowsHitTesting(false)
                }
            }
    }

    private func isOnItem(_ point: CGPoint) -> Bool {
        itemFrames.values.contains { $0.contains(point) }
    }

    private static let panelSpace = "shelfPanel"

    /// Drag across empty space to select every item the rectangle touches, so a group can then be dragged out at once.
    private var marqueeGesture: some Gesture {
        DragGesture(minimumDistance: 4, coordinateSpace: .named(Self.panelSpace))
            .onChanged { value in
                // SwiftUI sees presses that land on an item too (the item's own view only handles them for AppKit). A
                // press that starts on an item is a file drag, never a marquee, which would also shrink the selection to it.
                guard !isOnItem(value.startLocation) else { return }
                let rect = CGRect(
                    x: min(value.startLocation.x, value.location.x),
                    y: min(value.startLocation.y, value.location.y),
                    width: abs(value.location.x - value.startLocation.x),
                    height: abs(value.location.y - value.startLocation.y)
                )
                marquee = rect
                let hit = Set(itemFrames.filter { $0.value.intersects(rect) }.keys)
                selection.select(ids: hit, in: tvm.items)
            }
            .onEnded { _ in marquee = nil }
    }

    var content: some View {
        Group {
            if tvm.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "tray.and.arrow.down")
                        .symbolVariant(.fill)
                        .symbolRenderingMode(.hierarchical)
                        .foregroundStyle(.white, .gray)
                        .imageScale(.large)
                    
                    Text("Drop files here")
                        .foregroundStyle(.gray)
                        .font(.system(.title3, design: .rounded))
                        .fontWeight(.medium)
                }
            } else {
                ScrollView(.vertical) {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        ForEach(Array(batches.enumerated()), id: \.element.id) { index, batch in
                            Text(heading(for: batch.addedAt))
                                .font(.system(size: 9, weight: .semibold))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 8)
                                .padding(.top, index == 0 ? 0 : 6)
                            ForEach(batch.items) { item in
                                ShelfItemView(item: item)
                                    .environmentObject(quickLookService)
                                    .background(GeometryReader { proxy in
                                        Color.clear.preference(
                                            key: ItemFramePreferenceKey.self,
                                            value: [item.id: proxy.frame(in: .named(Self.panelSpace))]
                                        )
                                    })
                            }
                        }
                    }
                }
                .scrollIndicators(.never)
                // The panel animates with the notch's bouncy spring; rows coming, going or changing should just change.
                .transaction { $0.animation = nil }
            }
        }
        .onAppear {
            ShelfStateViewModel.shared.cleanupInvalidItems()
        }
    }
}

/// Consecutive items of one batch; `items` is already in display order (newest batch first, each sorted by name).
private struct ShelfBatch: Identifiable {
    let id: String
    let addedAt: Date?
    var items: [ShelfItem]
}

private extension ShelfView {
    var batches: [ShelfBatch] {
        var result: [ShelfBatch] = []
        for item in tvm.items {
            let id = item.batch?.uuidString ?? "earlier"
            if result.last?.id == id { result[result.count - 1].items.append(item) }
            else { result.append(ShelfBatch(id: id, addedAt: item.addedAt, items: [item])) }
        }
        return result
    }

    /// The time for today's batches, the date and time for older ones; items shelved before batches existed are "Earlier".
    func heading(for date: Date?) -> String {
        guard let date else { return String(localized: "Earlier") }
        return Calendar.current.isDateInToday(date)
            ? date.formatted(date: .omitted, time: .shortened)
            : date.formatted(date: .abbreviated, time: .shortened)
    }
}

private struct ItemFramePreferenceKey: PreferenceKey {
    static var defaultValue: [UUID: CGRect] = [:]
    static func reduce(value: inout [UUID: CGRect], nextValue: () -> [UUID: CGRect]) {
        value.merge(nextValue()) { $1 }
    }
}
