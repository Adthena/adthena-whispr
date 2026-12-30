import SwiftUI

struct CostView: View {
    @ObservedObject var model: AppModel
    let now: Date
    @State private var range = 7

    var body: some View {
        let days = model.spending.days(range, through: now)
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Transcription costs").font(.title3.bold())
                Spacer()
                Picker("Date range", selection: $range) {
                    Text("7 days").tag(7)
                    Text("30 days").tag(30)
                }.labelsHidden().pickerStyle(.segmented).frame(width: 136).controlSize(.small)
            }
            SpendChart(days: days).id(range)
            HStack(alignment: .top, spacing: 8) {
                total("Today", days.last?.total ?? AudioSpend())
                total("This month", model.spending.month(through: now))
                total("All time", model.spending.lifetime)
            }
            Divider()
            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    Text("GPT Live Transcribe").font(.headline)
                    Spacer()
                    Button { model.refreshRate(force: true) } label: {
                        Image(systemName: "arrow.clockwise").frame(width: 20, height: 18)
                    }.buttonStyle(.plain).disabled(model.checkingRate)
                        .help("Check the latest OpenAI rate")
                }
                Text("\(LiveRate.usd(model.rate.perMinute)) / minute   ·   \(LiveRate.usd(model.rate.perMinute * 60)) / hour")
                    .font(.callout.weight(.medium)).monospacedDigit()
                HStack {
                    if model.checkingRate { Text("Checking price…") }
                    else {
                        Text("Last checked \(model.rate.checked.formatted(date: .abbreviated, time: .omitted))")
                    }
                    Spacer()
                    Link("OpenAI pricing ↗", destination: LiveRate.page)
                }.foregroundStyle(.secondary).font(.caption)
                if model.rateFailed {
                    Text("Price check failed. Estimates use the last verified rate.")
                        .foregroundStyle(.orange).font(.caption).fixedSize(horizontal: false, vertical: true)
                }
            }
            CostCalculator(rate: model.rate)
            VStack(alignment: .leading, spacing: 5) {
                Text("USD estimates for this Mac include audio sent before cancellation. OpenAI’s final charges may differ.")
                if model.spending.undated.seconds > 0 {
                    Text("All time includes \(LiveRate.usd(model.spending.undated.usd)) from earlier dictations without daily audio totals.")
                }
                Link("View OpenAI usage ↗", destination: URL(string: "https://platform.openai.com/usage")!)
            }.font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func total(_ title: String, _ spend: AudioSpend) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(LiveRate.usd(spend.usd)).font(.system(.headline, design: .rounded)).monospacedDigit()
                .lineLimit(1).minimumScaleFactor(0.65)
            Text(spend.duration).font(.caption).foregroundStyle(.secondary)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct SpendChart: View {
    let days: [Spending.Day]
    @State private var hovered: Spending.Day?

    var body: some View {
        let sum = days.reduce(into: AudioSpend()) { $0.add($1.total) }
        let peak = days.map(\.total.usd).max() ?? 0
        let shown = hovered?.total ?? sum
        let short = days.count == 7
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(LiveRate.usd(shown.usd))
                    .font(.system(size: 25, weight: .bold, design: .rounded)).monospacedDigit()
                    .minimumScaleFactor(0.7).lineLimit(1)
                Spacer()
                VStack(alignment: .trailing, spacing: 2) {
                    Text(hovered?.id.formatted(date: .abbreviated, time: .omitted) ?? "Last \(days.count) days")
                        .font(.callout.weight(.medium))
                    Text("\(shown.duration) of audio").font(.caption).foregroundStyle(.secondary)
                }
            }
            HStack(alignment: .bottom, spacing: 0) {
                ForEach(days) { day in
                    let selected = (hovered?.id ?? days.last?.id) == day.id
                    let height = peak > 0 ? 55 * day.total.usd / peak : 0
                    VStack(spacing: 5) {
                        RoundedRectangle(cornerRadius: short ? 5 : 2)
                            .fill(day.total.usd == 0 ? Color.secondary.opacity(0.22) : adthenaBlue.opacity(selected ? 1 : 0.48))
                            .frame(height: max(day.total.usd == 0 ? 2 : 4, height))
                            .padding(.horizontal, short ? 7 : 1.4)
                        if short {
                            Text(day.id, format: .dateTime.weekday(.abbreviated))
                                .font(.caption2).foregroundStyle(selected ? adthenaBlue : .secondary)
                        }
                    }.frame(maxWidth: .infinity, minHeight: short ? 74 : 55, alignment: .bottom)
                        .contentShape(Rectangle())
                        .onHover { inside in
                            if inside { hovered = day }
                            else if hovered?.id == day.id { hovered = nil }
                        }
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("\(day.id.formatted(date: .abbreviated, time: .omitted)), \(LiveRate.usd(day.total.usd)), \(day.total.duration)")
                }
            }
            if !short, let first = days.first, let last = days.last {
                HStack {
                    Text(first.id, format: .dateTime.month(.abbreviated).day())
                    Spacer()
                    Text(last.id, format: .dateTime.month(.abbreviated).day())
                }.font(.caption).foregroundStyle(.secondary)
            }
        }.padding(12).background(adthenaBlue.opacity(0.08), in: RoundedRectangle(cornerRadius: 14))
    }
}

private struct CostCalculator: View {
    let rate: LiveRate
    @State private var words = "30000"
    @State private var speed = "150"

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text("Cost calculator").font(.headline)
                Spacer()
                if let words = Int(words.replacingOccurrences(of: ",", with: "")),
                   let wpm = Int(speed), let estimate = rate.estimate(words: words, wpm: wpm) {
                    Text(estimate.duration).foregroundStyle(.secondary).font(.caption)
                    Text(LiveRate.usd(estimate.usd)).bold().monospacedDigit()
                } else {
                    Text("Enter valid numbers").font(.caption).foregroundStyle(.secondary)
                }
            }
            HStack(spacing: 7) {
                TextField("Words", text: $words).frame(maxWidth: 96).accessibilityLabel("Word count")
                Text("words at")
                TextField("Speed", text: $speed).frame(maxWidth: 64).accessibilityLabel("Words per minute")
                Text("WPM")
            }.textFieldStyle(.roundedBorder).multilineTextAlignment(.trailing).font(.callout)
        }.padding(11).background(adthenaBlue.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
    }
}
