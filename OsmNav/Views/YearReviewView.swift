import Charts
import SwiftUI

/** Jahresrückblick aus dem Fahrtenbuch mit teilbarem Bild. */
struct YearReviewView: View {
    let trips: [Trip]
    @State private var year: Int
    @Environment(\.displayScale) private var displayScale

    init(trips: [Trip]) {
        self.trips = trips
        _year = State(initialValue: YearReview.years(trips).first ?? Calendar.current.component(.year, from: Date()))
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                if YearReview.years(trips).count > 1 {
                    Picker("Jahr", selection: $year) {
                        ForEach(YearReview.years(trips), id: \.self) { Text(verbatim: String($0)).tag($0) }
                    }
                    .pickerStyle(.segmented)
                }
                if let review = YearReview(trips, year: year) {
                    YearReviewCard(review: review)
                    Button { share(review) } label: {
                        Label("Als Bild teilen", systemImage: "square.and.arrow.up").font(.headline).frame(maxWidth: .infinity)
                    }
                    .adaptiveButtonStyle(prominent: true)
                    Text("Grundlage ist dein Fahrtenbuch auf diesem iPhone. Auf dem Bild stehen die Namen deines häufigsten Ziels und der längsten Fahrt.")
                        .font(.footnote).foregroundStyle(.secondary)
                } else {
                    Text("Für dieses Jahr gibt es keine Fahrten.").foregroundStyle(.secondary)
                }
            }
            .padding()
        }
        .navigationTitle("Jahresrückblick")
        .navigationBarTitleDisplayMode(.inline)
    }

    @MainActor
    private func share(_ review: YearReview) {
        let renderer = ImageRenderer(content: YearReviewCard(review: review).frame(width: 360))
        renderer.scale = max(displayScale, 3)
        guard let image = renderer.uiImage else { return }
        ShareSheet.present(items: [image]) { _ in }
    }
}

private struct YearReviewCard: View {
    let review: YearReview

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Mein Jahr mit LumoGo").font(.headline).opacity(0.85)
                Text(verbatim: String(review.year)).font(.system(size: 54, weight: .heavy, design: .rounded))
            }
            VStack(alignment: .leading, spacing: 0) {
                Text(verbatim: "\(Int((review.meters / 1000).rounded()).formatted()) km").font(.system(size: 40, weight: .bold, design: .rounded))
                Text(verbatim: L("%lld Fahrten · %@ unterwegs", review.trips, FormatUtils.formatDuration(review.seconds))).font(.subheadline).opacity(0.85)
            }
            line("road.lanes", L("Längste Fahrt"), "\(YearReview.short(review.longest.destinationName)) · \(FormatUtils.formatDistance(YearReview.length(review.longest)))")
            if let favorite = review.favorite { line("heart.fill", L("Lieblingsziel"), "\(favorite.name) · \(favorite.count)×") }
            line("calendar", L("Meiste Kilometer im"), review.busiestMonth)
        }
        .foregroundStyle(.white)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(24)
        .background(LinearGradient(colors: [Color(hex: 0x0B2A6B), Color(hex: 0x6A35C9)], startPoint: .topLeading, endPoint: .bottomTrailing),
                    in: RoundedRectangle(cornerRadius: 24, style: .continuous))
    }

    private func line(_ symbol: String, _ title: String, _ value: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: symbol).font(.title3).frame(width: 30)
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: title).font(.caption).opacity(0.8)
                Text(verbatim: value).font(.headline).lineLimit(2)
            }
        }
    }
}

/** Tempo über die Strecke; zu schnelle Abschnitte rot, Tempolimit gestrichelt. */
struct SpeedProfileChart: View {
    let profile: SpeedProfile

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Chart {
                ForEach(profile.samples) { sample in
                    LineMark(x: .value("km", sample.km), y: .value("km/h", sample.kmh), series: .value("Abschnitt", "v\(sample.run)"))
                        .foregroundStyle(sample.speeding ? Color.red : Color.blue)
                        .lineStyle(StrokeStyle(lineWidth: 2))
                }
                ForEach(profile.samples.filter { $0.limit != nil }) { sample in
                    PointMark(x: .value("km", sample.km), y: .value("km/h", sample.limit ?? 0))
                        .symbolSize(4)
                        .foregroundStyle(Color.secondary.opacity(0.7))
                }
            }
            .chartXAxisLabel("km")
            .chartYAxisLabel("km/h")
            .chartLegend(.hidden)
            .frame(height: 190)
            HStack(spacing: 14) {
                Label("Tempo", systemImage: "circle.fill").foregroundStyle(.blue)
                if profile.hasLimits {
                    Label("Zu schnell", systemImage: "circle.fill").foregroundStyle(.red)
                    Label("Tempolimit", systemImage: "circle.fill").foregroundStyle(.secondary)
                }
            }
            .font(.caption)
        }
        .padding(.vertical, 6)
    }
}
