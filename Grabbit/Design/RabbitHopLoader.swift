//
//  RabbitHopLoader.swift
//  Grabbit
//
//  Hop frames copied from the Mac app. Playback is crouch → launch → mid → descend → land.
//

import SwiftUI

struct RabbitHopLoader: View {
    enum Size {
        case button
        case compact

        var pointSize: CGSize {
            switch self {
            case .button:
                return CGSize(width: 28, height: 24)
            case .compact:
                return CGSize(width: 22, height: 19)
            }
        }
    }

    var size: Size = .compact
    var isAnimating: Bool = true

    private static let tick: TimeInterval = 0.10
    private static let frameNames = [
        "RabbitHop4",
        "RabbitHop3",
        "RabbitHop2",
        "RabbitHop1",
        "RabbitHop0",
    ]
    private static let frameWeights: [Double] = [1.2, 1.0, 1.4, 1.0, 1.2]

    var body: some View {
        let pointSize = size.pointSize
        TimelineView(.animation(minimumInterval: Self.tick, paused: !isAnimating)) { context in
            let name = isAnimating
                ? Self.frameNames[hopFrameIndex(at: context.date)]
                : "MenuBarIcon"
            Image(name)
                .renderingMode(.template)
                .interpolation(.none)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(width: pointSize.width, height: pointSize.height)
                .contentTransition(.identity)
        }
        .frame(width: pointSize.width, height: pointSize.height)
        .accessibilityLabel(isAnimating ? "Auto-organizing" : "Auto Organize")
    }

    private func hopFrameIndex(at date: Date) -> Int {
        let weights = Self.frameWeights
        let total = weights.reduce(0, +)
        let cycle = date.timeIntervalSinceReferenceDate / Self.tick
        var unit = cycle.truncatingRemainder(dividingBy: total)
        if unit < 0 { unit += total }
        var acc = 0.0
        for (index, weight) in weights.enumerated() {
            acc += weight
            if unit < acc { return index }
        }
        return 0
    }
}
