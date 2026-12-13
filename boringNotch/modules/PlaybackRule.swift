//
//  PlaybackRule.swift
//  boringNotch
//
//  One source plays at a time: the one that started last. Sources are named by bundle identifier; this file only decides which
//  one has to be paused.
//

import Foundation

struct PlaybackRule {
    private(set) var owner: String?
    private var paused: (source: String, at: Date)?

    /// Right after a pause is sent, a report from before it can still arrive saying the source plays.
    static let settleTime: TimeInterval = 1.5

    /// Takes one report and returns the source to pause, if any.
    mutating func report(_ source: String, isPlaying: Bool, at now: Date = Date()) -> String? {
        guard !source.isEmpty else { return nil }
        guard isPlaying else {
            if owner == source { owner = nil }
            if paused?.source == source { paused = nil }
            return nil
        }
        if let paused, paused.source == source, now.timeIntervalSince(paused.at) < Self.settleTime { return nil }
        guard source != owner else { return nil }
        let previous = owner
        owner = source
        paused = previous.map { ($0, now) }
        return previous
    }
}
