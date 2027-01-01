//
//  PlayerMarks.swift
//  boringNotch
//
//  Marks: moments of a track to come back to, each with a few words. The list takes the library's place beside what is
//  playing; over a video they are a menu.
//

import SwiftUI

struct PlayerMark: Codable, Identifiable, Equatable {
    var id = UUID()
    var time: TimeInterval
    var note = ""

    /// A mark is made after hearing what it is for, so it lands a little before the moment it was asked for.
    static let leadIn: TimeInterval = 3
}

extension PlayerEngine {
    /// Marks where the current track is. False when nothing is loaded.
    @discardableResult
    func markHere() -> Bool {
        guard let id = current?.id, state == .playing || state == .paused else { return false }
        PlayerLibrary.shared.addMark(to: id, at: max(0, time - PlayerMark.leadIn))
        return true
    }
}

/// The current track's marks, in the order they fall in it.
struct MarkList: View {
    @ObservedObject private var engine = PlayerEngine.shared
    @ObservedObject private var library = PlayerLibrary.shared
    @ObservedObject private var ui = PlayerUI.shared

    var body: some View {
        let item = engine.current.flatMap { library.item($0.id) }
        let marks = item?.marks ?? []
        VStack(spacing: 4) {
            HStack {
                Text("Marks").font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary).textCase(.uppercase)
                Text("\(marks.count)").font(.system(size: 10)).foregroundStyle(.tertiary)
                Spacer()
                Button { engine.markHere() } label: {
                    Text("Mark this moment").font(.system(size: 10, weight: .semibold)).padding(.horizontal, 9).frame(height: 18)
                        .background(Capsule().fill(Color.white.opacity(0.92))).foregroundStyle(Color.black)
                }
                .buttonStyle(.plain)
                .disabled(item == nil)
                Button("Library") { ui.showMarks = false }
                    .buttonStyle(.plain).font(.system(size: 10, weight: .semibold)).foregroundStyle(Color.white.opacity(0.85))
                    .padding(.leading, 8)
            }
            if let item, !marks.isEmpty {
                ScrollView {
                    LazyVStack(spacing: 1) {
                        ForEach(marks) { mark in row(mark, of: item.id) }
                    }
                }
                .scrollIndicators(.hidden)
            } else {
                VStack(spacing: 4) {
                    Image(systemName: "bookmark").font(.system(size: 18)).foregroundStyle(.secondary)
                    Text("No marks yet").font(.system(size: 11)).foregroundStyle(.secondary)
                    Text("Press B while listening").font(.system(size: 9)).foregroundStyle(.tertiary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    private func row(_ mark: PlayerMark, of item: UUID) -> some View {
        HStack(spacing: 8) {
            Button { engine.seek(to: mark.time) } label: {
                Text(PlayerFormat.clock(mark.time))
                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                    .foregroundStyle(Color.coveGold)
                    .frame(width: 48, height: 24, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            NotchTextField(text: Binding(get: { mark.note }, set: { library.setNote($0, ofMark: mark.id, in: item) }),
                           placeholder: "A few words", symbol: nil)
            PlayerIconButton(symbol: "xmark", size: 9, help: "Delete mark") { library.removeMark(mark.id, from: item) }
        }
        .padding(.horizontal, 6).frame(height: 30)
    }
}

/// The same over a video: mark this moment, or go to a mark.
struct MarkMenu: View {
    @ObservedObject var engine: PlayerEngine
    @ObservedObject private var library = PlayerLibrary.shared

    var body: some View {
        let marks = engine.current.flatMap { library.item($0.id)?.marks } ?? []
        Menu {
            Button { engine.markHere() } label: { Label("Mark this moment", systemImage: "plus") }
            if !marks.isEmpty { Divider() }
            ForEach(marks) { mark in
                Button(mark.note.isEmpty ? PlayerFormat.clock(mark.time) : "\(PlayerFormat.clock(mark.time))  \(mark.note)") {
                    engine.seek(to: mark.time)
                }
            }
        } label: {
            Image(systemName: marks.isEmpty ? "bookmark" : "bookmark.fill")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Color.white.opacity(0.85))
                .frame(width: 22, height: 22)
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
        .help(Text("Marks"))
    }
}
