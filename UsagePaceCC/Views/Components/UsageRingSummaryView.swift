//
//  UsageRingSummaryView.swift
//  UsagePaceCC
//
//  Grand double anneau à la manière de Usage4Claude : anneau intérieur épais pour la
//  fenêtre 5 h, anneau extérieur fin pour la fenêtre 7 j, pourcentage 5 h au centre.
//

import SwiftUI

struct UsageRingSummaryView: View {
    /// Pourcentage de la fenêtre 5 h (0...100+), nil si absente ou masquée.
    let fiveHourPercentage: Double?
    /// Pourcentage de la fenêtre 7 j (0...100+), nil si absente ou masquée.
    let sevenDayPercentage: Double?
    var diameter: CGFloat = 112

    private let outerWidth: CGFloat = 4
    private let innerWidth: CGFloat = 11
    private let gap: CGFloat = 3

    /// Le centre affiche la fenêtre 5 h, comme Usage4Claude ; à défaut, la 7 j.
    private var centerPercentage: Double {
        fiveHourPercentage ?? sevenDayPercentage ?? 0
    }

    var body: some View {
        ZStack {
            // Anneau extérieur fin : 7 j
            ring(
                percentage: sevenDayPercentage,
                color: UsageColorScheme.sevenDayColorSwiftUI(sevenDayPercentage ?? 0, opacity: 1),
                lineWidth: outerWidth,
                inset: outerWidth / 2
            )
            // Anneau intérieur épais : 5 h
            ring(
                percentage: fiveHourPercentage,
                color: UsageColorScheme.fiveHourColorSwiftUI(fiveHourPercentage ?? 0, opacity: 1),
                lineWidth: innerWidth,
                inset: outerWidth + gap + innerWidth / 2
            )

            VStack(spacing: 2) {
                Text("\(Int(centerPercentage.isFinite ? centerPercentage : 0))%")
                    .font(.system(size: 28, weight: .bold, design: .rounded))
                    .monospacedDigit()
                Text(L.Usage.used)
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
            }
        }
        .frame(width: diameter, height: diameter)
    }

    @ViewBuilder
    private func ring(percentage: Double?, color: Color, lineWidth: CGFloat, inset: CGFloat) -> some View {
        let progress = min(max((percentage ?? 0) / 100, 0), 1)
        ZStack {
            Circle()
                .stroke(Color.secondary.opacity(0.18), lineWidth: lineWidth)
            if percentage != nil {
                Circle()
                    .trim(from: 0, to: progress)
                    .stroke(color, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
        }
        .padding(inset)
    }
}
