import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @StateObject private var viewModel = RehearsalViewModel()
    @State private var isImporterPresented = false

    var body: some View {
        NavigationStack {
            List {
                Section("Script") {
                    Button("Import Script (CSV or TXT)") {
                        isImporterPresented = true
                    }

                    Text(viewModel.statusMessage)
                        .font(.footnote)
                        .foregroundStyle(.secondary)

                    if let script = viewModel.script {
                        Text("Title: \(script.title)")
                        Text("Characters: \(script.characters.joined(separator: ", "))")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }

                if viewModel.script != nil {
                    Section("Roles") {
                        Picker("I am", selection: $viewModel.selectedActor) {
                            ForEach(viewModel.characters, id: \.self) { character in
                                Text(character).tag(character)
                            }
                        }

                        ForEach(viewModel.characters, id: \.self) { character in
                            Toggle(isOn: Binding(
                                get: { viewModel.appCharacters.contains(character) },
                                set: { enabled in
                                    viewModel.toggleAppCharacter(character, isEnabled: enabled)
                                }
                            )) {
                                if character == viewModel.selectedActor {
                                    Text("\(character) (You)")
                                } else {
                                    Text("App speaks \(character)")
                                }
                            }
                            .disabled(character == viewModel.selectedActor)
                        }
                    }

                    Section("Range") {
                        Stepper(value: Binding(
                            get: { viewModel.startLineNumber },
                            set: { viewModel.setStartLine($0) }
                        ), in: 1...max(1, viewModel.totalLines)) {
                            Text("Start line: \(viewModel.startLineNumber)")
                        }
                        .disabled(viewModel.isRunning)

                        Stepper(value: Binding(
                            get: { viewModel.endLineNumber },
                            set: { viewModel.setEndLine($0) }
                        ), in: 1...max(1, viewModel.totalLines)) {
                            Text("End line: \(viewModel.endLineNumber)")
                        }
                        .disabled(viewModel.isRunning)

                        Text(viewModel.rangeDescription)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }

                    Section("Voices") {
                        Picker("Voice Engine", selection: $viewModel.voiceEngine) {
                            ForEach(RehearsalViewModel.VoiceEngine.allCases) { engine in
                                Text(engine.rawValue).tag(engine)
                            }
                        }
                        .pickerStyle(.segmented)

                        if viewModel.voiceEngine == .deepgram {
                            SecureField("Deepgram API Key", text: $viewModel.deepgramApiKey)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled(true)

                            Picker("Deepgram Voice", selection: $viewModel.deepgramVoiceModel) {
                                ForEach(viewModel.availableDeepgramVoiceModels, id: \.self) { model in
                                    Text(model).tag(model)
                                }
                            }

                            VStack(alignment: .leading) {
                                Text("Deepgram Speed: \(String(format: "%.2f", viewModel.deepgramSpeed))")
                                Slider(value: $viewModel.deepgramSpeed, in: 0.7...1.5)
                            }

                            Text("Deepgram Aura voices are much more natural than on-device speech, but require internet and API key.")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        } else {
                            ForEach(Array(viewModel.appCharacters).sorted(), id: \.self) { character in
                                Picker(character, selection: Binding(
                                    get: { viewModel.selectedVoiceByCharacter[character] ?? "" },
                                    set: { viewModel.selectedVoiceByCharacter[character] = $0 }
                                )) {
                                    ForEach(viewModel.availableVoices) { voice in
                                        Text(voice.label).tag(voice.id)
                                    }
                                }
                            }

                            VStack(alignment: .leading) {
                                Text("Speech Rate")
                                Slider(value: Binding(
                                    get: { Double(viewModel.speechRate) },
                                    set: { viewModel.speechRate = Float($0) }
                                ), in: 0.35...0.55)
                            }

                            VStack(alignment: .leading) {
                                Text("Pitch")
                                Slider(value: Binding(
                                    get: { Double(viewModel.speechPitch) },
                                    set: { viewModel.speechPitch = Float($0) }
                                ), in: 0.9...1.2)
                            }

                            VStack(alignment: .leading) {
                                Text("Expressiveness")
                                Slider(value: Binding(
                                    get: { Double(viewModel.speechVariation) },
                                    set: { viewModel.speechVariation = Float($0) }
                                ), in: 0...1)
                            }

                            Toggle("Natural Pauses", isOn: $viewModel.naturalPausesEnabled)
                        }

                        VStack(alignment: .leading) {
                            Text("Match Threshold: \(String(format: "%.2f", viewModel.matchThreshold))")
                            Slider(value: $viewModel.matchThreshold, in: 0.55...0.95)
                        }
                    }

                    Section("Run") {
                        HStack {
                            Button("Start") {
                                viewModel.start()
                            }
                            .disabled(viewModel.isRunning)

                            Button("Stop") {
                                viewModel.stop()
                            }
                            .disabled(!viewModel.isRunning)

                            Button("Reset") {
                                viewModel.reset()
                            }
                        }

                        Button("Skip Current Line") {
                            viewModel.skipCurrentLine()
                        }
                        .disabled(!viewModel.isRunning)
                    }

                    Section("Live Match") {
                        Text("Transcript: \(viewModel.transcript)")
                            .font(.footnote)
                        Text("Score: \(String(format: "%.2f", viewModel.lastMatchScore))")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }

                    Section("Current Cue") {
                        if viewModel.currentIndex < viewModel.lines.count {
                            let line = viewModel.lines[viewModel.currentIndex]
                            Text("Line \(viewModel.currentIndex + 1): \(line.character)")
                                .font(.headline)
                            Text(line.text)
                                .font(.body)
                        } else {
                            Text("No active cue")
                                .foregroundStyle(.secondary)
                        }
                    }

                    Section("Selected Script Range") {
                        ForEach(Array(viewModel.activeRangeLines.enumerated()), id: \.element.id) { offset, line in
                            let lineNumber = viewModel.startLineNumber + offset
                            HStack(alignment: .top) {
                                Text("\(lineNumber)")
                                    .font(.footnote.monospacedDigit())
                                    .foregroundStyle(.secondary)
                                    .frame(width: 34, alignment: .leading)

                                VStack(alignment: .leading, spacing: 4) {
                                    Text(line.character)
                                        .font(.subheadline)
                                        .bold()
                                    Text(line.text)
                                        .font(.subheadline)
                                }

                                Spacer()

                                if viewModel.completedLineIDs.contains(line.id) {
                                    Image(systemName: "checkmark.circle.fill")
                                        .foregroundStyle(.green)
                                }
                            }
                            .padding(.vertical, 2)
                            .listRowBackground(line.character == viewModel.selectedActor ? Color.blue.opacity(0.08) : Color.clear)
                        }
                    }
                }
            }
            .navigationTitle("SelfAudition")
        }
        .fileImporter(
            isPresented: $isImporterPresented,
            allowedContentTypes: [.commaSeparatedText, .plainText, .utf8PlainText],
            allowsMultipleSelection: false
        ) { result in
            switch result {
            case .success(let urls):
                guard let url = urls.first else { return }
                let access = url.startAccessingSecurityScopedResource()
                defer {
                    if access {
                        url.stopAccessingSecurityScopedResource()
                    }
                }
                viewModel.importScript(from: url)
            case .failure:
                break
            }
        }
    }
}
