import SwiftUI
import Charts

// Fahrstil-Auswertung (0.21.0): Abschnitt in der Fahrt und Wochenübersicht im Fahrtenbuch.

/** Note als Ring. */
private struct ScoreRing: View {
    let score: Int
    var size: CGFloat = 58

    var body: some View {
        ZStack {
            Circle().stroke(Color.secondary.opacity(0.2), lineWidth: size * 0.11)
            Circle().trim(from: 0, to: CGFloat(score) / 100)
                .stroke(Color(hex: DrivingStyle.colorHex(score)), style: StrokeStyle(lineWidth: size * 0.11, lineCap: .round))
                .rotationEffect(.degrees(-90))
            Text(verbatim: "\(score)").font(.system(size: size * 0.36, weight: .bold)).monospacedDigit()
        }
        .frame(width: size, height: size)
        .accessibilityElement()
        .accessibilityLabel(Text(verbatim: L("Fahrstil: %lld von 100", score)))
    }
}

struct DrivingStyleSection: View {
    let style: DrivingStyle

    var body: some View {
        Section {
            HStack(spacing: 14) {
                if let score = style.score {
                    ScoreRing(score: score)
                    Text(verbatim: DrivingStyle.label(score)).font(.title3.weight(.semibold))
                } else {
                    Text(verbatim: L("Für eine Note war die Fahrt zu kurz (ab 3 km).")).foregroundStyle(.secondary)
                }
            }
            .padding(.vertical, 2)
            ForEach(DriveEvent.Kind.allCases, id: \.self) { kind in
                HStack {
                    Image(systemName: kind.symbol).foregroundStyle(Color(hex: kind.colorHex)).frame(width: 26)
                    Text(verbatim: kind.label)
                    Spacer()
                    Text(verbatim: "\(style.count(kind))×").foregroundStyle(.secondary).monospacedDigit()
                }
            }
        } header: {
            Text(verbatim: L("Fahrstil"))
        } footer: {
            Text(verbatim: L("Aus dem GPS geschätzt: Bremsen ab 3, Beschleunigen ab 2,5 und Kurven ab 3,5 m/s². Bleibt auf dem iPhone."))
        }
    }
}

/** Die letzten acht Wochen. */
struct DrivingStyleWeeksView: View {
    let trips: [Trip]

    private var weeks: [DrivingStyle.Week] {
        DrivingStyle.weeks(trips.compactMap { trip in trip.style.map { (date: trip.timestamp, style: $0) } })
    }

    var body: some View {
        let weeks = self.weeks
        List {
            if weeks.isEmpty {
                Text(verbatim: L("Noch keine Auswertung. Sie entsteht bei neuen Fahrten mit Navigation und Profil Auto."))
                    .foregroundStyle(.secondary)
            } else {
                Section {
                    Chart(weeks) { week in
                        BarMark(x: .value("Woche", label(week)), y: .value("Note", week.score), width: .fixed(22))
                            .foregroundStyle(Color(hex: DrivingStyle.colorHex(week.score)))
                            .cornerRadius(5)
                            .annotation(position: .top) { Text(verbatim: "\(week.score)").font(.caption2.weight(.semibold)) }
                    }
                    .chartYScale(domain: 0...110)
                    .chartYAxis { AxisMarks(values: [0, 50, 100]) }
                    .frame(height: 190)
                    .padding(.vertical, 6)
                } footer: {
                    Text(verbatim: L("Note je Woche, 100 = ganz ruhig gefahren."))
                }
                Section {
                    ForEach(weeks.reversed()) { week in
                        HStack(spacing: 12) {
                            ScoreRing(score: week.score, size: 42)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(verbatim: L("Woche ab %@", label(week))).font(.subheadline.weight(.semibold))
                                Text(verbatim: L("%@ · %lld Ereignisse", FormatUtils.formatDistance(week.kilometers * 1000), week.events))
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Text(verbatim: DrivingStyle.label(week.score)).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
        .navigationTitle(Text(verbatim: L("Fahrstil")))
        .navigationBarTitleDisplayMode(.inline)
    }

    private func label(_ week: DrivingStyle.Week) -> String {
        week.start.formatted(.dateTime.day(.twoDigits).month(.twoDigits))
    }
}
