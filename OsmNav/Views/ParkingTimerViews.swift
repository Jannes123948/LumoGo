import SwiftUI

/** Parkuhr im Blatt „Mein Auto“: Parkschein oder Parkscheibe stellen, danach läuft die Restzeit. */
struct ParkingTimerSection: View {
    let car: ParkedCar
    @EnvironmentObject private var model: AppModel
    @State private var usesDisc = false
    @State private var paidUntil = ParkingTimer.suggestion()
    @State private var maxMinutes = 120

    private var disc: Date { ParkingTimer.discTime(parkedAt: car.date) }
    private var discEnd: Date { disc.addingTimeInterval(Double(maxMinutes) * 60) }

    var body: some View {
        Section {
            if let expires = car.expires {
                TimelineView(.periodic(from: .now, by: 10)) { context in
                    ParkingTimerStatus(car: car, expires: expires, now: context.date)
                }
                if car.disc == nil {
                    Button("30 Minuten verlängern") {
                        model.setParkingTimer(expires: max(expires, Date()).addingTimeInterval(1800))
                    }
                }
                Button("Parkuhr ausschalten", role: .destructive) { model.setParkingTimer(expires: nil) }
            } else {
                Picker("Parkuhr", selection: $usesDisc) {
                    Text("Parkschein").tag(false)
                    Text("Parkscheibe").tag(true)
                }
                .pickerStyle(.segmented)
                if usesDisc {
                    Picker("Höchstparkdauer", selection: $maxMinutes) {
                        ForEach(ParkingTimer.durations, id: \.self) { Text(verbatim: FormatUtils.formatDuration(Double($0) * 60)).tag($0) }
                    }
                    LabeledContent("Parkscheibe stellen auf") {
                        Text(verbatim: Fmt.time(disc)).font(.headline.monospacedDigit()).foregroundStyle(.primary)
                    }
                    LabeledContent("Parken bis") { Text(verbatim: Fmt.smart(discEnd)).monospacedDigit() }
                } else {
                    DatePicker("Bezahlt bis", selection: $paidUntil, displayedComponents: .hourAndMinute)
                }
                Button {
                    if usesDisc {
                        model.setParkingTimer(expires: discEnd, disc: disc)
                    } else {
                        model.setParkingTimer(expires: ParkingTimer.next(paidUntil))
                    }
                } label: {
                    Label("Parkuhr starten", systemImage: "timer")
                }
                .disabled(usesDisc && discEnd <= Date())
            }
        } header: {
            Text("Parkuhr")
        } footer: {
            Text("LumoGo erinnert dich rechtzeitig zum Losgehen und noch einmal, wenn die Parkzeit abläuft. Der Fußweg zählt von dort, wo LumoGo zuletzt offen war. Die Parkscheibe wird nach deutscher Regel auf die nächste halbe Stunde gestellt.")
        }
    }
}

/** Restzeit groß, Fortschritt, Losgehzeit. */
private struct ParkingTimerStatus: View {
    let car: ParkedCar
    let expires: Date
    let now: Date

    private var color: Color { ParkingTimerChip.color(car, expires: expires, now: now) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(verbatim: ParkingTimer.remaining(until: expires, now: now))
                    .font(.title2.weight(.bold).monospacedDigit())
                    .foregroundStyle(color)
                    .minimumScaleFactor(0.7)
                Spacer(minLength: 8)
                Text(verbatim: L("bis %@", Fmt.smart(expires))).foregroundStyle(.secondary)
            }
            ProgressView(value: min(max(now.timeIntervalSince(car.date) / max(expires.timeIntervalSince(car.date), 1), 0), 1))
                .tint(color)
            if now < expires, let leave = car.reminder {
                Label {
                    Text(verbatim: now < leave ? L("Losgehen um %@", Fmt.time(leave)) : L("Jetzt zum Auto gehen"))
                } icon: {
                    Image(systemName: "figure.walk")
                }
                .font(.subheadline)
                .foregroundStyle(now < leave ? Color.secondary : color)
            }
            if let disc = car.disc {
                Text(verbatim: L("Parkscheibe auf %@", Fmt.time(disc))).font(.subheadline).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }
}

/** Restzeit der Parkuhr unter der Suchleiste; Tippen öffnet „Mein Auto“. */
struct ParkingTimerChip: View {
    let car: ParkedCar
    let expires: Date
    @EnvironmentObject private var model: AppModel

    static func color(_ car: ParkedCar, expires: Date, now: Date) -> Color {
        if now >= expires { return .red }
        return now >= (car.reminder ?? expires) ? .orange : .blue
    }

    var body: some View {
        Button { model.requestedSheet = .some(.parking) } label: {
            TimelineView(.periodic(from: .now, by: 10)) { context in
                HStack(spacing: 10) {
                    Image(systemName: "parkingsign.circle.fill")
                        .font(.title2)
                        .foregroundStyle(Self.color(car, expires: expires, now: context.date))
                    Text(verbatim: ParkingTimer.remaining(until: expires, now: context.date))
                        .font(.subheadline.weight(.semibold).monospacedDigit())
                    Spacer(minLength: 4)
                    Text(verbatim: L("bis %@", Fmt.smart(expires))).font(.caption).foregroundStyle(.secondary)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .contentShape(Rectangle())
            }
        }
        .buttonStyle(.plain)
        .card()
    }
}
