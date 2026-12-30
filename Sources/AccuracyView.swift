import SwiftUI

struct AccuracyView: View {
    @ObservedObject var model: AppModel
    @State private var showSent = false
    @State private var position = 0.0
    private typealias Options = ListeningOptions

    var body: some View {
        Text("Tell OpenAI what to expect and it will mishear you less. Changes apply to your next dictation. The price per minute stays the same.")
            .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        speed
        topics
        language
        HStack {
            Label(wordSummary, systemImage: "book")
            Spacer()
            Button("Open Dictionary") { model.section = .dictionary }
        }.surface(14)
        DisclosureGroup("See what Adthena Whispr sends with your audio", isExpanded: $showSent) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Context: " + (model.listening.prompt.isEmpty ? "none" : model.listening.prompt))
                Text("Words: " + (model.listening.keywords.isEmpty ? "none" : model.listening.keywords.joined(separator: ", ")))
            }.font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading).padding(.top, 8)
        }.surface()
    }

    private var wordSummary: String {
        let count = model.listening.ownWords.count
        return count == 0 ? "Add names and jargon to listen for" : "Listening for \(count) of your words"
    }

    private var speed: some View {
        let speeds = Options.Speed.allCases
        let current = model.listening.speed
        return VStack(alignment: .leading, spacing: 12) {
            Text("Speed or accuracy").font(.headline)
            VStack(spacing: 4) {
                // Inset by half a column so each stop sits above its name.
                GeometryReader { area in
                    Slider(value: $position, in: 0...Double(speeds.count - 1), step: 1) { Text("Speed or accuracy") }
                        .labelsHidden().accessibilityValue(current.title)
                        .padding(.horizontal, max(0, area.size.width / CGFloat(speeds.count) / 2 - 10))
                }.frame(height: 24)
                HStack(spacing: 0) {
                    ForEach(speeds, id: \.self) { speed in
                        Button { model.listening.speed = speed } label: {
                            Text(speed.title).font(.callout.weight(speed == current ? .semibold : .regular))
                                .foregroundStyle(speed == current ? Color.white : .secondary)
                                .padding(.horizontal, 11).padding(.vertical, 4)
                                .background(speed == current ? adthenaBlue : .clear, in: Capsule())
                                .frame(maxWidth: .infinity).contentShape(Rectangle())
                        }.buttonStyle(.plain)
                    }
                }
            }
            .onAppear { position = Double(speeds.firstIndex(of: current) ?? 0) }
            .onChange(of: position) { _, value in
                let speed = speeds[min(speeds.count - 1, max(0, Int(value.rounded())))]
                if speed != model.listening.speed { model.listening.speed = speed }
            }
            .onChange(of: current) { _, speed in
                let value = Double(speeds.firstIndex(of: speed) ?? 0)
                if position != value { position = value }
            }
            Text("\(Text(current.title).bold()): live words start about \(current.firstWords) after you begin speaking.")
            Text("Slower settings let OpenAI hear more before it picks a word, so it can get more right. The wait after you release the key is usually under a second at every setting.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }.surface()
    }

    private var topics: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("What do you mostly dictate?").font(.headline)
            Text("Choose all that apply.").font(.callout).foregroundStyle(.secondary)
            HStack(spacing: 8) {
                ForEach(Options.Topic.allCases, id: \.self) { topic in
                    Toggle(topic.title, isOn: Binding(
                        get: { model.listening.topics.contains(topic) },
                        set: { on in
                            if on { model.listening.topics.insert(topic) } else { model.listening.topics.remove(topic) }
                        }))
                }
            }.toggleStyle(TickBox())
            Text("Anything else? For example, your job or the subjects you talk about.")
                .font(.callout).foregroundStyle(.secondary).padding(.top, 4)
            WordEditor(text: Binding(get: { model.listening.context },
                           set: { model.listening.context = String($0.prefix(Options.contextLimit)) }),
                   label: "More context", height: 64)
            Text("\(model.listening.context.count) of \(Options.contextLimit) characters")
                .font(.caption).foregroundStyle(.secondary)
        }.surface()
    }

    private var language: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Language").font(.headline)
            MenuRow("I speak", selection: $model.listening.language) {
                Text("Detect automatically").tag("")
                Divider()
                ForEach(Options.languages, id: \.code) { Text($0.name).tag($0.code) }
            }
            if model.listening.language == "en" {
                MenuRow("Accent", selection: $model.listening.accent) {
                    ForEach(Options.Accent.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                Text("Your accent also sets the spelling, such as “colour” or “color”. OpenAI follows it most of the time, but not always.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            } else {
                Text("Choose English to set an accent and UK or US spelling.").font(.callout).foregroundStyle(.secondary)
            }
        }.surface()
    }

}

struct TickBox: ToggleStyle {
    func makeBody(configuration: ToggleStyleConfiguration) -> some View {
        let on = configuration.isOn
        Button { configuration.isOn.toggle() } label: {
            HStack(spacing: 8) {
                Image(systemName: on ? "checkmark.square.fill" : "square").font(.system(size: 16))
                    .foregroundStyle(on ? adthenaBlue : .secondary)
                configuration.label.lineLimit(1)
                Spacer(minLength: 0)
            }.padding(.horizontal, 10).frame(maxWidth: .infinity).frame(height: 38).contentShape(Rectangle())
                .background(on ? adthenaBlue.opacity(0.16) : Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 9))
                .overlay(RoundedRectangle(cornerRadius: 9).stroke(on ? adthenaBlue.opacity(0.7) : .primary.opacity(0.18)))
        }.buttonStyle(.plain).accessibilityRepresentation {
            Toggle(isOn: configuration.$isOn) { configuration.label }
        }
    }
}

struct WordEditor: View {
    @Binding var text: String
    let label: String
    let height: CGFloat
    var body: some View {
        TextEditor(text: $text).font(.body).scrollContentBackground(.hidden).padding(9).frame(height: height)
            .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 10))
            .accessibilityLabel(label)
    }
}

struct UpdateView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var updater: Updater

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Updates").font(.headline)
                    Text("Adthena Whispr \(updater.version)").font(.callout).foregroundStyle(.secondary)
                }
                Spacer()
                if updater.working { ProgressView().controlSize(.small) }
                if updater.available {
                    if updater.checkout != nil {
                        Button("Update and reopen") { updater.install() }.buttonStyle(.borderedProminent)
                            .disabled(model.busy || model.keyOperation)
                    } else {
                        Button("Download") { NSWorkspace.shared.open(PublishedRelease.page) }.buttonStyle(.borderedProminent)
                    }
                } else {
                    Button("Check for updates") { updater.check() }.disabled(updater.working)
                }
            }
            switch updater.state {
            case .idle: EmptyView()
            case .checking: Text("Checking GitHub…").foregroundStyle(.secondary)
            case .current: Label("You have the latest version.", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
            case .installing:
                Text("Downloading and building the latest code. You can keep dictating.").foregroundStyle(.secondary)
            case .restarting: Text("Built. Reopening Adthena Whispr…").foregroundStyle(.secondary)
            case .failed(let reason): Text(reason).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
            case .available(let update):
                VStack(alignment: .leading, spacing: 5) {
                    Text("An update is ready:").fontWeight(.medium)
                    ForEach(Array(update.changes.prefix(5).enumerated()), id: \.offset) { Text("• " + $0.element) }
                    if update.changes.count > 5 { Text("and \(update.changes.count - 5) more") }
                }.font(.callout).fixedSize(horizontal: false, vertical: true)
            }
            Divider()
            Toggle("Check GitHub for updates once a day", isOn: $updater.automatic).toggleStyle(PreferenceSwitch())
        }.surface()
    }
}

struct UpdateBadge: View {
    @ObservedObject var updater: Updater
    let open: () -> Void
    var body: some View {
        if updater.available {
            Button(action: open) {
                Label("Update available", systemImage: "arrow.down.circle.fill")
                    .frame(maxWidth: .infinity, alignment: .leading).padding(10).contentShape(Rectangle())
            }.buttonStyle(.plain).foregroundStyle(adthenaBlue)
        }
    }
}
