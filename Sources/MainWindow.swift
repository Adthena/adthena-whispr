import SwiftUI

enum SectionPage: String, CaseIterable {
    case home = "Overview"
    case history = "Transcripts"
    case costs = "Costs"
    case dictionary = "Dictionary"
    case setup = "Setup"
    case settings = "Settings"

    var icon: String {
        switch self {
        case .home: "square.grid.2x2"
        case .history: "text.alignleft"
        case .costs: "chart.bar"
        case .dictionary: "book"
        case .setup: "key"
        case .settings: "gearshape"
        }
    }
}

extension View {
    func surface(_ padding: CGFloat = 18) -> some View {
        self.padding(padding).frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 15))
            .overlay(RoundedRectangle(cornerRadius: 15).stroke(.primary.opacity(0.07)))
    }
}

struct WorkspaceView: View {
    @ObservedObject var model: AppModel
    @State private var reset = false
    @State private var repairing: AppPermission?
    @State private var confirmClear = false
    @State private var copied: UUID?
    @State private var example = ""

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    HStack {
                        Text(model.section.rawValue).font(.system(size: 27, weight: .bold, design: .rounded))
                        Spacer()
                        if model.busy { Button("Cancel dictation", action: model.cancel) }
                    }
                    if let issue = model.issue {
                        HStack {
                            Image(systemName: "exclamationmark.circle.fill").foregroundStyle(.orange)
                            Text(issue).fixedSize(horizontal: false, vertical: true)
                            Spacer()
                            Button { model.issue = nil } label: { Image(systemName: "xmark") }.buttonStyle(.plain)
                        }.surface(12)
                    }
                    switch model.section {
                    case .home: overview
                    case .history: history
                    case .costs:
                        TimelineView(.periodic(from: .now, by: 60)) { context in
                            CostView(model: model, now: context.date).surface()
                        }
                    case .dictionary: dictionary
                    case .setup:
                        SetupView(model: model)
                        permissions
                        if model.ready {
                            Button("Go to overview") { model.section = .home }.buttonStyle(.borderedProminent)
                        }
                    case .settings: settings
                    }
                }.frame(maxWidth: 870, alignment: .leading).padding(30).frame(maxWidth: .infinity)
            }.id(model.section).scrollBounceBehavior(.basedOnSize)
                .background(Color(nsColor: .windowBackgroundColor))
        }
        .frame(minWidth: 830, minHeight: 590)
        .tint(iris)
        .alert(item: $repairing) { permission in
            Alert(title: Text("Reset WhisprKai’s " + permission.rawValue + " access?"),
                  message: Text("This removes the previous approval for WhisprKai only. Allow access again in macOS, then choose Quit & Reopen."),
                  primaryButton: .default(Text("Reset and request access")) { model.repair(permission) },
                  secondaryButton: .cancel())
        }
        .alert("Clear recent and saved transcripts?", isPresented: $confirmClear) {
            Button("Clear", role: .destructive) { model.clearRecent() }
            Button("Cancel", role: .cancel) {}
        }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                Brand()
                Text("WhisprKai").font(.system(size: 19, weight: .bold, design: .rounded))
            }.padding(.leading, 7).padding(.bottom, 24)
            ForEach(SectionPage.allCases, id: \.self) { page in
                let selected = model.section == page
                Button { model.section = page } label: {
                    HStack(spacing: 11) {
                        Image(systemName: page.icon).frame(width: 18).foregroundStyle(selected ? iris : .secondary)
                        Text(page.rawValue).font(.system(size: 14, weight: selected ? .semibold : .regular))
                        Spacer()
                    }.padding(.horizontal, 12).frame(height: 38).contentShape(Rectangle())
                        .background(selected ? iris.opacity(0.14) : .clear, in: RoundedRectangle(cornerRadius: 9))
                }.buttonStyle(.plain)
            }
            Spacer()
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 7) {
                    Circle().fill(model.ready ? Color.green : .orange).frame(width: 8, height: 8)
                    Text(model.busy ? "Dictating" : model.ready ? "Ready to dictate" : "Setup needed").font(.headline)
                }
                Text("Hold \(model.shortcut.label) to talk\n⌃⌥V to paste last")
                    .lineSpacing(4).foregroundStyle(.secondary).font(.callout)
            }.padding(.horizontal, 10).padding(.bottom, 12)
            Divider()
            Button(action: model.restart) {
                Label("Quit & Reopen", systemImage: "arrow.clockwise")
                    .frame(maxWidth: .infinity, alignment: .leading).padding(10).contentShape(Rectangle())
            }.buttonStyle(.plain).disabled(model.busy || model.restarting || model.keyOperation)
        }.padding(.horizontal, 14).padding(.top, 26).padding(.bottom, 14)
            .frame(width: 201).background(iris.opacity(0.045))
    }

    private var overview: some View {
        Group {
            HStack(spacing: 16) {
                VStack(alignment: .leading, spacing: 9) {
                    Text("Hold \(model.shortcut.label) to dictate").font(.system(size: 23, weight: .bold, design: .rounded))
                    Text("Click a text field and speak. Release to paste.\nPress Esc to cancel.")
                        .lineSpacing(3).foregroundStyle(.white.opacity(0.88)).fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                AudioMark().frame(width: 170, height: 78).accessibilityHidden(true)
            }.foregroundStyle(.white).padding(.horizontal, 24).padding(.vertical, 19)
                .background(LinearGradient(colors: [Color(red: 0.25, green: 0.18, blue: 0.61), iris],
                                           startPoint: .leading, endPoint: .trailing), in: RoundedRectangle(cornerRadius: 18))
            if !model.ready {
                HStack {
                    Label("Finish setup to start dictating", systemImage: "key")
                    Spacer()
                    Button("Open Setup") { model.section = .setup }.buttonStyle(.borderedProminent)
                }.surface()
            }
            TimelineView(.periodic(from: .now, by: 60)) { context in
                UsageSummary(model: model, now: context.date)
            }
            HStack {
                Text("Last transcript").font(.title3.bold())
                Spacer()
                Button("View recent") { model.section = .history }.buttonStyle(.link)
            }
            if let last = model.recent.first { entry(last, preview: true) }
            else { empty }
        }
    }

    private var history: some View {
        Group {
            HStack {
                Text(model.rememberLast ? "The latest transcript stays on this Mac. The other four clear on quit." :
                     "Up to five transcripts stay in memory until you quit.")
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Spacer()
                Button("Clear…") { confirmClear = true }.disabled(model.recent.isEmpty)
            }
            if model.recent.isEmpty { empty }
            ForEach(model.recent) { transcript in entry(transcript, preview: false) }
        }
    }

    private var empty: some View {
        VStack(alignment: .leading, spacing: 7) {
            Label("No dictations yet", systemImage: "text.bubble").font(.headline)
            Text("Your next transcript will appear here. Use ⌃⌥V to paste it again in another app.")
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }.surface()
    }

    private func entry(_ item: Transcript, preview: Bool) -> some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack {
                Text(item.date.formatted(date: .abbreviated, time: .shortened))
                Text("·  \(item.spend.duration)  ·  ≈\(LiveRate.usd(item.spend.usd))")
                Spacer()
                Button {
                    Clipboard.copy(item.text)
                    copied = item.id
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                        if copied == item.id { copied = nil }
                    }
                } label: {
                    Label(copied == item.id ? "Copied" : "Copy", systemImage: copied == item.id ? "checkmark" : "doc.on.doc")
                }.buttonStyle(.bordered)
            }.font(.callout).foregroundStyle(.secondary)
            Text(item.text).font(.system(size: 15)).lineSpacing(4).textSelection(.enabled)
                .lineLimit(preview ? 4 : nil).fixedSize(horizontal: false, vertical: true)
            if item.id == model.recent.first?.id {
                Divider()
                Label("Press Control + Option + V in any text field to paste again.", systemImage: "keyboard")
                    .font(.callout).foregroundStyle(.secondary)
            }
        }.surface()
    }

    private var dictionary: some View {
        Group {
            Text("Give names, acronyms and phrases a consistent spelling. Each line replaces what you say with the text after the equals sign.")
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("Replacements").font(.headline)
                    Spacer()
                    Text("Saved automatically").font(.caption).foregroundStyle(.secondary)
                }
                TextEditor(text: $model.phrases).font(.system(.body, design: .monospaced))
                    .scrollContentBackground(.hidden).padding(9).frame(minHeight: 205)
                    .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 10))
                Text("Example    whisper kai = WhisprKai").font(.callout).foregroundStyle(.secondary)
            }.surface()
            VStack(alignment: .leading, spacing: 10) {
                Text("Try a phrase").font(.headline)
                TextField("Type a sentence to preview your replacements", text: $example).textFieldStyle(.roundedBorder)
                if !example.isEmpty { Text(Phrases.apply(model.phrases, to: example)).textSelection(.enabled) }
            }.surface()
        }
    }

    private var permissions: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Permissions").font(.title3.bold())
            permission("mic", "Microphone", "Record while the dictation key is down.", model.hasMic, model.allowMic)
            permission("keyboard", "Accessibility", "Listen for shortcuts and paste into other apps.", model.trusted, model.allowAccess)
            if !model.trusted || !model.hasMic || !model.listeningForKey {
                Text("Already enabled in System Settings? Choose Repair for the affected permission, allow this copy of WhisprKai, then click Quit & Reopen.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                HStack {
                    Button("Show app in Finder") {
                        NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
                    }
                    Button("Check again") { model.refresh() }
                    Button("Quit & Reopen", action: model.restart).disabled(model.busy || model.restarting || model.keyOperation)
                }
            }
        }.surface()
    }

    private func permission(_ symbol: String, _ title: String, _ reason: String,
                            _ granted: Bool, _ action: @escaping () -> Void) -> some View {
        HStack(spacing: 12) {
            Image(systemName: symbol).frame(width: 22).foregroundStyle(iris).font(.title3)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).fontWeight(.semibold)
                Text(reason).font(.callout).foregroundStyle(.secondary)
            }
            Spacer()
            if granted { Label("Allowed", systemImage: "checkmark.circle.fill").foregroundStyle(.green) }
            else {
                Button("Repair…") { repairing = symbol == "mic" ? .microphone : .accessibility }
                    .disabled(model.repairing || model.busy)
                Button("Allow", action: action).buttonStyle(.borderedProminent).disabled(model.repairing)
            }
        }
    }

    private var settings: some View {
        Group {
            HStack {
                Label("OpenAI key and Mac permissions", systemImage: "key")
                Spacer()
                Button("Open Setup") { model.section = .setup }
            }.surface(14)
            VStack(alignment: .leading, spacing: 14) {
                Picker("Hold to talk", selection: $model.shortcut) {
                    ForEach(Shortcut.allCases, id: \.self) { key in Text(key.rawValue).tag(key) }
                }.frame(maxWidth: 310).disabled(model.busy)
                if model.shortcut == .fn {
                    HStack {
                        Text("If Fn opens emoji, set “Press 🌐 key to” to “Do Nothing”.").foregroundStyle(.secondary)
                        Spacer()
                        Button("Keyboard settings") {
                            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Keyboard-Settings.extension")!)
                        }
                    }
                }
                Divider()
                Toggle("Show live text while speaking", isOn: $model.preview)
                Toggle("Launch at login", isOn: Binding(get: { model.login }, set: { model.setLogin($0) }))
                Toggle("Save the last transcript on this Mac", isOn: Binding(get: { model.rememberLast }, set: { model.setRememberLast($0) }))
                Text("Turning this off removes the saved copy. Audio is never saved by WhisprKai.")
                    .font(.callout).foregroundStyle(.secondary)
            }.toggleStyle(PreferenceSwitch()).surface()
            Button("Reset statistics…") { reset = true }.buttonStyle(.link)
                .alert("Reset word counts and cost history?", isPresented: $reset) {
                    Button("Reset", role: .destructive) { model.resetStatistics() }
                    Button("Cancel", role: .cancel) {}
                }
        }
    }
}

struct AudioMark: View {
    var body: some View {
        Canvas { context, size in
            for index in 0..<36 {
                let x = Double(index) / 35
                let amplitude = pow(sin(.pi * x), 1.4) * (0.49 + 0.36 * sin(x * 17) + 0.15 * cos(x * 31))
                let height = 5 + abs(amplitude) * (size.height - 5)
                let rect = CGRect(x: x * (size.width - 3), y: (size.height - height) / 2, width: 3.3, height: height)
                context.fill(Path(roundedRect: rect, cornerRadius: 2), with: .color(.white.opacity(0.46 + 0.5 * sin(.pi * x))))
            }
        }
    }
}

struct UsageSummary: View {
    @ObservedObject var model: AppModel
    let now: Date
    var body: some View {
        let days = model.activity.week(ending: now)
        let peak = max(1, days.map { $0.1 }.max() ?? 1)
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    VStack(alignment: .leading, spacing: 5) {
                        Text("Words today").foregroundStyle(.secondary)
                        Text((days.last?.1 ?? 0).formatted()).font(.system(size: 32, weight: .bold, design: .rounded))
                            .lineLimit(1).minimumScaleFactor(0.6)
                    }
                    Spacer()
                    HStack(alignment: .bottom, spacing: 7) {
                        ForEach(days.indices, id: \.self) { i in
                            let (day, count) = days[i]
                            VStack(spacing: 5) {
                                Capsule().fill(i == 6 ? iris : iris.opacity(0.32))
                                    .frame(width: 12, height: 4 + 38 * CGFloat(count) / CGFloat(peak))
                                Text(day, format: .dateTime.weekday(.narrow)).font(.caption2).foregroundStyle(.secondary)
                            }.help("\(day.formatted(date: .abbreviated, time: .omitted)) · \(count) words")
                        }
                    }
                }
                Divider()
                HStack {
                    stat("Total words", model.activity.words)
                    Spacer()
                    stat("Dictations", model.activity.sessions)
                    Spacer()
                    stat("Avg. WPM", model.activity.wpm)
                }
            }.surface()
            Button { model.section = .costs } label: {
                VStack(alignment: .leading, spacing: 9) {
                    HStack {
                        Text("Est. cost today").foregroundStyle(.secondary)
                        Spacer()
                        Image(systemName: "arrow.up.right").foregroundStyle(iris)
                    }
                    Text(LiveRate.usd(model.spending.days(1, through: now).last?.total.usd ?? 0))
                        .font(.system(size: 26, weight: .bold, design: .rounded)).lineLimit(1).minimumScaleFactor(0.6)
                    Divider()
                    Text("\(LiveRate.usd(model.rate.perMinute)) / min · USD").font(.callout).foregroundStyle(.secondary)
                    Text("View costs").font(.callout.weight(.medium)).foregroundStyle(iris)
                }.surface()
            }.buttonStyle(.plain).frame(width: 193)
        }
    }

    private func stat(_ label: String, _ value: Int) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value.formatted()).font(.system(.title3, design: .rounded).bold())
            Text(label).font(.caption).foregroundStyle(.secondary)
        }
    }
}
