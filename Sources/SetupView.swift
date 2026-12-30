import SwiftUI

struct SetupView: View {
    @ObservedObject var model: AppModel
    @State private var draft = ""
    @State private var confirmRemoval = false
    @State private var editing = false
    @FocusState private var focused: Bool

    private var disabled: Bool { model.busy || model.keyOperation || model.restarting }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 13) {
                HStack {
                    Label("OpenAI API key", systemImage: "key.fill").font(.title3.bold())
                    Spacer()
                    switch model.keySource {
                    case .loading: ProgressView().controlSize(.small)
                    case .missing: Text("Key needed").foregroundStyle(.secondary)
                    case .keychain: Label("Saved in Keychain", systemImage: "lock.fill").foregroundStyle(.secondary)
                    case .environment: Label("Using environment key", systemImage: "terminal").foregroundStyle(.secondary)
                    case .unavailable: Label("Keychain unavailable", systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                    }
                }
                Text("Adthena Whispr streams your voice to OpenAI for live transcription. API usage is billed separately from ChatGPT.")
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                if model.keySource != .loading {
                    if !model.hasKey || editing {
                        HStack(spacing: 10) {
                            SecureField("Paste your OpenAI API key", text: $draft)
                                .textFieldStyle(.roundedBorder).controlSize(.large)
                                .focused($focused).onSubmit(save)
                                .accessibilityLabel("OpenAI API key")
                            Button("Test & Save", action: save).buttonStyle(.borderedProminent)
                                .controlSize(.large).disabled(draft.isEmpty)
                            if model.hasKey {
                                Button("Cancel") { clearDraft() }
                            }
                        }.disabled(disabled)
                        Text("The test sends no audio. After it succeeds, your key is stored in this Mac’s login keychain.")
                            .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    } else {
                        HStack(spacing: 10) {
                            Text("••••••••••••").tracking(1.8).foregroundStyle(.secondary).accessibilityLabel("Key hidden")
                            Spacer()
                            Button("Test connection") { model.testConnection() }
                            Button(model.keySource == .keychain ? "Replace key" : "Add personal key") {
                                editing = true
                                DispatchQueue.main.async { focused = true }
                            }
                            if model.keySource == .keychain {
                                Button("Remove…", role: .destructive) { confirmRemoval = true }
                            }
                        }.disabled(disabled)
                    }
                    if model.keySource == .unavailable {
                        Button("Retry Keychain access") { Task { await model.loadCredential() } }.disabled(disabled)
                    }
                }
                if model.testing {
                    HStack {
                        ProgressView().controlSize(.small)
                        Text("Updating connection…").foregroundStyle(.secondary)
                    }
                } else if let message = model.testMessage {
                    Label(message, systemImage: model.connectionOK ? "checkmark.circle.fill" : "info.circle")
                        .foregroundStyle(model.connectionOK ? Color.green : Color.primary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }.surface()
            VStack(alignment: .leading, spacing: 11) {
                HStack {
                    Text("Create an API key").font(.title3.bold())
                    Spacer()
                    Link("Open API Keys ↗", destination: URL(string: "https://platform.openai.com/api-keys")!)
                }
                instruction(1, "Sign in to the OpenAI Platform and select your project.")
                instruction(2, "Choose “Create new secret key”. Name it Adthena Whispr and create the key.")
                instruction(3, "Copy the full key while it’s visible. Paste it above and choose Test & Save.")
                Divider()
                HStack {
                    Text("Check that your API project has credits and access to GPT Live Transcribe.")
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Link("API billing ↗", destination: URL(string: "https://platform.openai.com/settings/organization/billing/overview")!)
                }
            }.surface()
        }
        .alert("Remove the saved API key?", isPresented: $confirmRemoval) {
            Button("Remove", role: .destructive) { model.removeKey() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This deletes the Keychain entry on this Mac. The key remains valid at OpenAI. An existing environment key will become active again.")
        }
        .onChange(of: model.testing) { _, testing in
            if !testing && model.connectionOK { clearDraft() }
        }
        .onDisappear { clearDraft() }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.willCloseNotification)) { notification in
            if let window = notification.object as? NSWindow, window.title == "Adthena Whispr" { clearDraft() }
        }
    }

    private func save() {
        guard !disabled, !draft.isEmpty else { return }
        focused = false
        model.testConnection(replacement: draft)
    }

    private func clearDraft() {
        focused = false
        draft = ""
        editing = false
    }

    private func instruction(_ index: Int, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(String(index)).font(.callout.bold()).foregroundStyle(adthenaBlue)
                .frame(width: 21, height: 21).background(adthenaBlue.opacity(0.12), in: Circle())
            Text(text).fixedSize(horizontal: false, vertical: true)
        }
    }
}

struct PreferenceSwitch: ToggleStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: ToggleStyleConfiguration) -> some View {
        Button {
            configuration.isOn.toggle()
        } label: {
            HStack(spacing: 9) {
                configuration.label
                Spacer()
                Text(configuration.isOn ? "On" : "Off")
                    .font(.callout.weight(.medium))
                    .foregroundStyle(configuration.isOn ? Color.blue : Color.secondary)
                Capsule()
                    .fill(configuration.isOn ? Color.blue : Color.gray.opacity(0.67))
                    .frame(width: 38, height: 22)
                    .overlay(alignment: configuration.isOn ? .trailing : .leading) {
                        Circle().fill(.white).shadow(color: .black.opacity(0.2), radius: 1, y: 1)
                            .frame(width: 18, height: 18).padding(2)
                    }
                    .animation(reduceMotion ? nil : .easeInOut(duration: 0.15), value: configuration.isOn)
            }.contentShape(Rectangle())
        }.buttonStyle(.plain)
            .accessibilityRepresentation {
                Toggle(isOn: configuration.$isOn) { configuration.label }.toggleStyle(.switch)
            }
    }
}
