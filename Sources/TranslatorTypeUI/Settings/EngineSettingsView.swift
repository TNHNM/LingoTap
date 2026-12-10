import SwiftUI
import TranslatorTypeContracts

/// Translation Engine (OpenAI-compatible) settings tab.
struct EngineSettingsView: View {
    let store: TranslatorAppStore

    private enum Field: Hashable { case baseURL, model, apiKey }

    @State private var baseURLDraft = ""
    @State private var modelDraft = ""
    @State private var apiKeyDraft = ""
    @State private var apiKeyError: String?
    @State private var testState: ConnectionTestState = .idle
    @State private var testTask: Task<Void, Never>?
    @State private var fetchedModels: [String] = []
    @State private var fetchState: ModelFetchState = .idle
    @State private var fetchTask: Task<Void, Never>?
    /// Canonical endpoint key (see `ProviderModelMemory.key(for:)`) the current `fetchedModels` belong to.
    @State private var fetchedEndpoint: String?
    @FocusState private var focusedField: Field?

    var body: some View {
        Form {
            endpointSection
            apiKeySection
            connectionSection
        }
        .formStyle(.grouped)
        .onAppear(perform: loadDrafts)
        .onChange(of: store.settings.openAIConfig) { _, newValue in
            if focusedField != .baseURL { baseURLDraft = newValue.baseURL }
            if focusedField != .model { modelDraft = newValue.model }
            syncFetchedModels(to: newValue.baseURL)
        }
        .onChange(of: focusedField) { oldValue, _ in
            if oldValue == .baseURL || oldValue == .model { commitDrafts() }
        }
        .onDisappear {
            commitDrafts()
            testTask?.cancel()
            testTask = nil
            if testState == .testing { testState = .idle }
            fetchTask?.cancel()
            fetchTask = nil
            if fetchState == .loading { fetchState = .idle }
        }
    }

    // MARK: Endpoint

    private var endpointSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 8) {
                TextField("Base URL", text: $baseURLDraft, prompt: Text(OpenAIConfig.defaultBaseURL))
                    .textContentType(.URL)
                    .autocorrectionDisabled()
                    .focused($focusedField, equals: .baseURL)
                    .onSubmit(commitDrafts)

                HStack(spacing: 6) {
                    ForEach(ProviderPreset.all) { preset in
                        PresetPill(
                            title: preset.name,
                            isSelected: preset.matches(baseURL: baseURLDraft),
                            action: { apply(preset) }
                        )
                    }
                    Spacer(minLength: 0)
                }
            }

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    TextField("Model", text: $modelDraft, prompt: Text(activePreset?.suggestedModel ?? OpenAIConfig.defaultModel))
                        .autocorrectionDisabled()
                        .focused($focusedField, equals: .model)
                        .onSubmit(commitDrafts)

                    modelMenu
                    fetchButton
                }

                fetchStatusLine
            }

            LabeledContent("Timeout") {
                Stepper(
                    value: Binding(
                        get: { store.settings.openAIConfig.timeoutSeconds },
                        set: { newValue in
                            var config = currentConfigWithDrafts()
                            config.timeoutSeconds = min(max(newValue.rounded(), 3), 60)
                            store.updateOpenAIConfig(config)
                        }
                    ),
                    in: 3...60,
                    step: 1
                ) {
                    Text("\(Int(store.settings.openAIConfig.timeoutSeconds)) s")
                        .monospacedDigit()
                }
            }
        } header: {
            Text("OpenAI-Compatible Endpoint")
        } footer: {
            Text("Requests are sent to {Base URL}/chat/completions. Any OpenAI-compatible service works.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    // MARK: Model Picker

    private var modelMenu: some View {
        Menu {
            if !fetchedModels.isEmpty {
                Section("Fetched Models") {
                    ForEach(fetchedModels, id: \.self) { model in
                        modelMenuItem(model)
                    }
                }
            }

            let suggested = suggestedModels
            if !suggested.isEmpty {
                Section(activePreset.map { "\($0.name) Presets" } ?? "Suggested") {
                    ForEach(suggested, id: \.self) { model in
                        modelMenuItem(model)
                    }
                }
            }

            if fetchedModels.isEmpty {
                Divider()
                Button("Fetch Available Models", systemImage: "arrow.clockwise", action: fetchModels)
                    .disabled(fetchState == .loading)
            }
        } label: {
            Image(systemName: "list.bullet")
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.visible)
        .fixedSize()
        .help("Choose a model")
    }

    private func modelMenuItem(_ model: String) -> some View {
        Button {
            selectModel(model)
        } label: {
            if model == modelDraft.trimmingCharacters(in: .whitespacesAndNewlines) {
                Label(model, systemImage: "checkmark")
            } else {
                Text(model)
            }
        }
    }

    private var fetchButton: some View {
        Button(action: fetchModels) {
            ZStack {
                ProgressView()
                    .controlSize(.small)
                    .opacity(fetchState == .loading ? 1 : 0)
                Image(systemName: "arrow.clockwise")
                    .opacity(fetchState == .loading ? 0 : 1)
            }
            .frame(width: 16, height: 16)
        }
        .buttonStyle(.borderless)
        .disabled(fetchState == .loading)
        .help("Fetch available models from endpoint")
    }

    @ViewBuilder
    private var fetchStatusLine: some View {
        switch fetchState {
        case .success(let count, let host):
            Label(
                "Loaded \(count) model\(count == 1 ? "" : "s") from \(host) — open menu to choose.",
                systemImage: "checkmark.circle.fill"
            )
            .font(.caption)
            .foregroundStyle(.secondary)
            .symbolRenderingMode(.multicolor)
            .lineLimit(1)
            .truncationMode(.middle)
        case .failure(let message):
            Label(message, systemImage: "exclamationmark.triangle.fill")
                .font(.caption)
                .foregroundStyle(.red)
                .lineLimit(2)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        case .idle, .loading:
            EmptyView()
        }
    }

    // MARK: API Key

    private var apiKeySection: some View {
        Section {
            LabeledContent("Status") {
                if store.hasStoredAPIKey {
                    StatusBadge(text: "Saved in Keychain", systemImage: "lock.fill", tint: .green)
                } else {
                    StatusBadge(text: "Not Set", systemImage: "key", tint: .orange)
                }
            }

            SecureField(
                store.hasStoredAPIKey ? "Replace key" : "API key",
                text: $apiKeyDraft,
                prompt: Text(store.hasStoredAPIKey ? "Enter a new key to replace" : "sk-…")
            )
            .focused($focusedField, equals: .apiKey)
            .onSubmit(saveKey)

            HStack {
                if let apiKeyError {
                    Label(apiKeyError, systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(.red)
                        .lineLimit(2)
                }
                Spacer()
                Button("Clear Key", role: .destructive, action: clearKey)
                    .disabled(!store.hasStoredAPIKey)
                Button("Save Key", action: saveKey)
                    .keyboardShortcut(.defaultAction)
                    .disabled(apiKeyDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        } header: {
            Text("API Key")
        } footer: {
            Text("Your key is stored securely in the macOS Keychain and never written to disk in plain text.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    // MARK: Test Connection

    private var connectionSection: some View {
        Section {
            HStack(spacing: 10) {
                Button(action: runTest) {
                    Label("Test Connection", systemImage: "bolt.horizontal.circle")
                }
                .disabled(testState == .testing)

                if testState == .testing {
                    ProgressView()
                        .controlSize(.small)
                    Text("Contacting \(hostDescription)…")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer()
            }

            switch testState {
            case .success(let sample):
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Connected").font(.callout.weight(.medium))
                        Text("“\(sample)”")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                            .lineLimit(3)
                    }
                }
            case .failure(let message):
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Image(systemName: "xmark.octagon.fill").foregroundStyle(.red)
                    Text(message)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
            case .idle, .testing:
                EmptyView()
            }
        } footer: {
            Text("Sends a short sample to translate into \(store.settings.targetLanguage.englishName).")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    // MARK: Helpers

    private var hostDescription: String {
        URL(string: store.settings.openAIConfig.baseURL)?.host() ?? "server"
    }

    private var activePreset: ProviderPreset? {
        ProviderPreset.all.first { $0.matches(baseURL: baseURLDraft) }
    }

    /// Curated models for the active preset, minus any already listed as fetched.
    private var suggestedModels: [String] {
        guard let preset = activePreset else { return [] }
        let fetched = Set(fetchedModels)
        return preset.models.filter { !fetched.contains($0) }
    }

    /// Locks in a model chosen from the menu: remembered for this provider and saved immediately.
    private func selectModel(_ model: String) {
        focusedField = nil
        modelDraft = model
        ProviderModelMemory.setSelectedModel(model, for: baseURLDraft)
        commitDrafts()
    }

    /// Shows the cached fetched-model list for `baseURL`'s endpoint when the endpoint changes.
    private func syncFetchedModels(to baseURL: String) {
        let key = ProviderModelMemory.key(for: baseURL)
        guard fetchedEndpoint != key else { return }
        fetchedModels = ProviderModelMemory.fetchedModels(for: key)
        fetchedEndpoint = key
        fetchState = .idle
    }

    private func fetchModels() {
        commitDrafts()
        fetchTask?.cancel()
        let endpoint = ProviderModelMemory.key(for: store.settings.openAIConfig.baseURL)
        let host = hostDescription
        fetchState = .loading
        fetchTask = Task {
            let result = await store.fetchAvailableModels()
            guard !Task.isCancelled else { return }
            fetchTask = nil
            if case .success(let models) = result {
                ProviderModelMemory.setFetchedModels(models, for: endpoint)
            }
            // The user may have switched providers while the request was in flight.
            guard ProviderModelMemory.key(for: store.settings.openAIConfig.baseURL) == endpoint else { return }
            switch result {
            case .success(let models):
                fetchedModels = models
                fetchedEndpoint = endpoint
                fetchState = .success(count: models.count, host: host)
            case .failure(let error):
                fetchState = .failure(error.localizedDescription)
            }
        }
    }

    private func loadDrafts() {
        let config = store.settings.openAIConfig
        baseURLDraft = config.baseURL
        modelDraft = config.model
        if ProviderModelMemory.selectedModel(for: config.baseURL) == nil {
            ProviderModelMemory.setSelectedModel(config.model, for: config.baseURL)
        }
        syncFetchedModels(to: config.baseURL)
    }

    private func currentConfigWithDrafts() -> OpenAIConfig {
        var config = store.settings.openAIConfig
        let url = baseURLDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        let model = modelDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        config.baseURL = url.isEmpty ? OpenAIConfig.defaultBaseURL : url
        config.model = model.isEmpty ? OpenAIConfig.defaultModel : model
        return config
    }

    private func commitDrafts() {
        let config = currentConfigWithDrafts()
        if !modelDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            ProviderModelMemory.setSelectedModel(config.model, for: config.baseURL)
        }
        if config != store.settings.openAIConfig {
            syncFetchedModels(to: config.baseURL)
            store.updateOpenAIConfig(config)
            testState = .idle
        }
    }

    private func apply(_ preset: ProviderPreset) {
        focusedField = nil
        // Remember the model chosen for the endpoint we're leaving so it's restored on return.
        let currentModel = modelDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        if !currentModel.isEmpty {
            ProviderModelMemory.setSelectedModel(currentModel, for: baseURLDraft)
        }
        baseURLDraft = preset.baseURL
        modelDraft = ProviderModelMemory.selectedModel(for: preset.baseURL) ?? preset.suggestedModel
        syncFetchedModels(to: preset.baseURL)
        commitDrafts()
    }

    private func saveKey() {
        let key = apiKeyDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { return }
        do {
            try store.saveAPIKey(key)
            apiKeyDraft = ""
            apiKeyError = nil
            testState = .idle
        } catch {
            apiKeyError = error.localizedDescription
        }
    }

    private func clearKey() {
        do {
            try store.clearAPIKey()
            apiKeyError = nil
            testState = .idle
        } catch {
            apiKeyError = error.localizedDescription
        }
    }

    private func runTest() {
        commitDrafts()
        testTask?.cancel()
        testState = .testing
        testTask = Task {
            let result = await store.testConnection()
            guard !Task.isCancelled else { return }
            switch result {
            case .success(let sample):
                testState = .success(sample)
            case .failure(let error):
                testState = .failure(error.localizedDescription)
            }
            testTask = nil
        }
    }
}

// MARK: - Supporting Types

private enum ConnectionTestState: Equatable {
    case idle
    case testing
    case success(String)
    case failure(String)
}

private enum ModelFetchState: Equatable {
    case idle
    case loading
    case success(count: Int, host: String)
    case failure(String)
}

private struct ProviderPreset: Identifiable {
    let name: String
    let baseURL: String
    /// Additional Base URLs that should also be recognized as this provider.
    var aliases: [String] = []
    let suggestedModel: String
    let models: [String]

    var id: String { name }

    func matches(baseURL candidate: String) -> Bool {
        let value = Self.normalize(candidate)
        return ([baseURL] + aliases).contains { Self.normalize($0) == value }
    }

    static func normalize(_ url: String) -> String {
        var value = url.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        while value.hasSuffix("/") { value.removeLast() }
        return value
    }

    static let all: [ProviderPreset] = [
        ProviderPreset(
            name: "OpenAI",
            baseURL: "https://api.openai.com/v1",
            suggestedModel: "gpt-4o-mini",
            models: ["gpt-4o-mini", "gpt-4.1-mini", "gpt-4.1", "gpt-5-mini", "gpt-5"]
        ),
        ProviderPreset(
            name: "Gemini",
            baseURL: "https://generativelanguage.googleapis.com/v1beta/openai",
            suggestedModel: "gemini-2.5-flash",
            models: ["gemini-2.5-flash", "gemini-2.5-pro", "gemini-2.0-flash"]
        ),
        ProviderPreset(
            name: "DeepSeek",
            baseURL: "https://api.deepseek.com",
            aliases: ["https://api.deepseek.com/v1"],
            suggestedModel: "deepseek-chat",
            models: ["deepseek-chat", "deepseek-reasoner"]
        ),
        ProviderPreset(
            name: "Ollama",
            baseURL: "http://localhost:11434/v1",
            suggestedModel: "qwen2.5",
            models: ["qwen2.5", "llama3.2", "deepseek-r1"]
        ),
    ]
}

/// Remembers, per canonical endpoint, the model the user chose (persisted in `UserDefaults`)
/// and the most recently fetched model list (in memory, for the app session).
@MainActor
private enum ProviderModelMemory {
    static let defaultsKey = "com.translatortype.selectedModelsByEndpoint"

    private static var fetchedByEndpoint: [String: [String]] = [:]

    /// Lowercased, trimmed, trailing-slash-free Base URL; preset aliases collapse onto the preset's
    /// primary Base URL so they share one remembered model and fetched list.
    static func key(for baseURL: String) -> String {
        let trimmed = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let url = trimmed.isEmpty ? OpenAIConfig.defaultBaseURL : trimmed
        if let preset = ProviderPreset.all.first(where: { $0.matches(baseURL: url) }) {
            return ProviderPreset.normalize(preset.baseURL)
        }
        return ProviderPreset.normalize(url)
    }

    private static var selections: [String: String] {
        UserDefaults.standard.dictionary(forKey: defaultsKey) as? [String: String] ?? [:]
    }

    static func selectedModel(for baseURL: String) -> String? {
        guard let model = selections[key(for: baseURL)], !model.isEmpty else { return nil }
        return model
    }

    static func setSelectedModel(_ model: String, for baseURL: String) {
        let model = model.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !model.isEmpty else { return }
        var all = selections
        let key = key(for: baseURL)
        guard all[key] != model else { return }
        all[key] = model
        UserDefaults.standard.set(all, forKey: defaultsKey)
    }

    static func fetchedModels(for baseURL: String) -> [String] {
        fetchedByEndpoint[key(for: baseURL)] ?? []
    }

    static func setFetchedModels(_ models: [String], for baseURL: String) {
        fetchedByEndpoint[key(for: baseURL)] = models
    }
}

private struct PresetPill: View {
    let title: String
    let isSelected: Bool
    let action: () -> Void

    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 11, weight: isSelected ? .semibold : .regular))
                .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
                .padding(.horizontal, 9)
                .padding(.vertical, 3)
                .background(
                    Capsule().fill(isSelected ? Color.accentColor.opacity(0.14) : Color.primary.opacity(isHovering ? 0.09 : 0.05))
                )
                .overlay(
                    Capsule().strokeBorder(isSelected ? Color.accentColor.opacity(0.4) : Color.clear, lineWidth: 0.5)
                )
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .help("Use \(title) preset")
    }
}

#Preview("Engine") {
    EngineSettingsView(store: .preview(hasStoredAPIKey: false))
        .frame(width: 500, height: 600)
}

#Preview("Engine – DeepSeek") {
    EngineSettingsView(
        store: .preview(
            settings: AppSettings(
                openAIConfig: OpenAIConfig(baseURL: "https://api.deepseek.com", model: "deepseek-chat")
            )
        )
    )
    .frame(width: 500, height: 600)
}
