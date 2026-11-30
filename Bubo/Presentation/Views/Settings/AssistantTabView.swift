import SwiftUI
import BuboDomain

// MARK: - Assistant Settings Tab (AI)
//
// Schedule-side settings (working hours, peak energy, lunch, learning)
// moved to Settings → Optimizer. What remains here is purely about the
// AI assistant: mode, key, usage, privacy — plus a one-off Backlog
// Cleanup nudge when stale tasks pile up.

struct AssistantTabView: View {
    @Environment(ReminderSettings.self) var settings
    @Environment(OptimizerService.self) var optimizerService
    @Environment(\.activeSkin) private var skin
    var agentService: AgentService

    @State private var apiKeyInput: String = ""
    @State private var isKeyVisible: Bool = false
    @State private var showSaved: Bool = false
    /// Dropping stale tasks deletes them with no undo surface in the
    /// Settings window — confirmed first.
    @State private var confirmingStaleDrop = false
    @State private var confirmingKeyRemoval = false

    // Native grouped Form — same Settings.app vocabulary as
    // `GeneralTabView`; the mode descriptions live in section footers.
    var body: some View {
        Form {
            if let backlogService = optimizerService.backlogService, !backlogService.staleTasks.isEmpty {
                Section {
                    Button("Delete Stale Tasks\u{2026}") {
                        confirmingStaleDrop = true
                    }
                    .buttonStyle(.action(role: .destructive, size: .compact))
                    .confirmationDialog(
                        backlogService.staleTasks.count == 1
                            ? "Delete 1 stale task?"
                            : "Delete \(backlogService.staleTasks.count) stale tasks?",
                        isPresented: $confirmingStaleDrop,
                        titleVisibility: .visible
                    ) {
                        Button("Delete", role: .destructive) {
                            withAnimation(DS.Animation.quick) {
                                backlogService.dropStaleTasks()
                            }
                        }
                        Button("Cancel", role: .cancel) {}
                    } message: {
                        Text("Tasks pending for over 14\u{00A0}days are deleted. This can\u{2019}t be undone.")
                    }
                } header: {
                    Text("Task Cleanup")
                } footer: {
                    Text(backlogService.staleTasks.count == 1
                        ? "1\u{00A0}task has been pending for over 14\u{00A0}days."
                        : "\(backlogService.staleTasks.count)\u{00A0}tasks have been pending for over 14\u{00A0}days.")
                }
            }

            // Working Hours, Your Day and Learning now live in
            // Settings → Optimizer — this tab is purely about the AI
            // assistant (mode, key, usage, privacy).

            Section {
                Picker("Mode", selection: Binding(
                    get: { agentService.mode },
                    set: { agentService.mode = $0 }
                )) {
                    Text("Built-in (free, limited)").tag(AgentService.Mode.builtIn)
                    Text("Own API key (unlimited)").tag(AgentService.Mode.ownKey)
                }
                .pickerStyle(.radioGroup)
                .labelsHidden()
            } header: {
                Text("Mode")
            } footer: {
                switch agentService.mode {
                case .builtIn:
                    builtInDescription
                case .ownKey:
                    ownKeyDescription
                }
            }

            if agentService.mode == .ownKey {
                Section {
                    apiKeySection
                } header: {
                    Text("API Key")
                }
            }

            if agentService.mode == .builtIn {
                Section {
                    usageSection
                } header: {
                    Text("Usage")
                }
            }

            Section {
                privacySection
            } header: {
                Text("Privacy")
            }
        }
        .formStyle(.grouped)
        .onAppear {
            if agentService.mode == .ownKey {
                apiKeyInput = agentService.ownAPIKey
            }
        }
    }

    // MARK: - Mode Descriptions

    private var builtInDescription: some View {
        VStack(alignment: .leading, spacing: DS.Spacing.xs) {
            Label("No setup required", systemImage: "checkmark.circle.fill")
                .font(.footnote.weight(.regular))
                .foregroundStyle(skin.resolvedSuccessColor)

            Text("AI requests go through the Bubo proxy with a daily limit per device. No API key needed.")
                .font(.footnote)
                .foregroundStyle(skin.resolvedTextSecondary)
        }
    }

    private var ownKeyDescription: some View {
        VStack(alignment: .leading, spacing: DS.Spacing.xs) {
            Text("Requests go directly to the DeepSeek API using your key. No limits from Bubo \u{2014} you pay DeepSeek for what you use.")
                .font(.footnote)
                .foregroundStyle(skin.resolvedTextSecondary)
        }
    }

    // MARK: - API Key Section

    private var apiKeySection: some View {
        VStack(alignment: .leading, spacing: DS.Spacing.md) {
            Text("Enter your DeepSeek API key. Stored securely in your macOS Keychain.")
                .font(.footnote)
                .foregroundStyle(skin.resolvedTextSecondary)

            HStack(spacing: DS.Spacing.sm) {
                Group {
                    if isKeyVisible {
                        TextField("sk-\u{2026}", text: $apiKeyInput)
                    } else {
                        SecureField("sk-\u{2026}", text: $apiKeyInput)
                    }
                }
                .textFieldStyle(.plain)
                // Return saves — the field used to swallow it.
                .onSubmit(saveAPIKey)
                .font(.system(.body, design: .monospaced))
                .padding(DS.Spacing.sm)
                .background(skin.resolvedPlatterMaterial.opacity(DS.Opacity.half))
                .clipShape(RoundedRectangle(cornerRadius: DS.Size.previewSmallRadius))

                Button {
                    isKeyVisible.toggle()
                } label: {
                    Image(systemName: isKeyVisible ? "eye.slash" : "eye")
                        .font(.footnote)
                }
                .buttonStyle(.plain)
                .foregroundStyle(skin.resolvedTextSecondary)
                .accessibilityLabel(isKeyVisible ? "Hide API key" : "Show API key")
                .help(isKeyVisible ? "Hide API key" : "Show API key")
            }

            HStack(spacing: DS.Spacing.sm) {
                Button("Save", action: saveAPIKey)
                .buttonStyle(.action(role: .primary, size: .compact))
                .disabled(apiKeyInput.trimmingCharacters(in: .whitespaces).isEmpty)

                if agentService.hasOwnAPIKey {
                    Button("Remove Key\u{2026}") {
                        confirmingKeyRemoval = true
                    }
                    .buttonStyle(.action(role: .destructive, size: .compact))
                    .confirmationDialog(
                        "Remove the API key?",
                        isPresented: $confirmingKeyRemoval,
                        titleVisibility: .visible
                    ) {
                        Button("Remove Key", role: .destructive) {
                            apiKeyInput = ""
                            agentService.ownAPIKey = ""
                            Haptics.tap()
                        }
                        Button("Cancel", role: .cancel) {}
                    } message: {
                        Text("The key is deleted from your Keychain. The assistant stops working in this mode until you add a key again.")
                    }
                }

                if showSaved {
                    Label("Saved", systemImage: "checkmark.circle.fill")
                        .font(.footnote)
                        .foregroundStyle(skin.resolvedSuccessColor)
                        .transition(.opacity)
                }
            }

            HStack(spacing: DS.Spacing.xs) {
                Circle()
                    .fill(agentService.hasOwnAPIKey ? skin.resolvedSuccessColor : skin.resolvedWarningColor)
                    .frame(width: 8, height: 8)
                Text(agentService.hasOwnAPIKey ? "API key configured" : "No API key")
                    .font(.footnote.weight(.regular))
                    .foregroundStyle(skin.resolvedTextPrimary)
            }
        }
    }

    private func saveAPIKey() {
        let trimmed = apiKeyInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        apiKeyInput = trimmed
        agentService.ownAPIKey = trimmed
        showSaved = true
        Haptics.tap()
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
            showSaved = false
        }
    }

    // MARK: - Usage Section

    private var usageSection: some View {
        VStack(alignment: .leading, spacing: DS.Spacing.sm) {
            if let status = agentService.rateLimitStatus {
                HStack(spacing: DS.Spacing.xs) {
                    Image(systemName: "chart.bar")
                        .font(.footnote)
                        .foregroundStyle(skin.accentColor)
                    Text(status)
                        .font(.footnote.weight(.regular))
                        .foregroundStyle(skin.resolvedTextPrimary)
                }

                if let resetsAt = agentService.limitResetsAt {
                    Text("Resets in \(resetsAt, style: .relative)")
                        .font(.footnote)
                        .foregroundStyle(skin.resolvedTextSecondary)
                }
            } else {
                Text("Usage info will appear after your first request.")
                    .font(.footnote)
                    .foregroundStyle(skin.resolvedTextSecondary)
            }

            Text("Switch to \u{201C}Own API key\u{201D} mode for unlimited usage.")
                .font(.footnote)
                .foregroundStyle(skin.resolvedTextTertiary)
        }
    }

    // MARK: - Privacy Section

    private var privacySection: some View {
        VStack(alignment: .leading, spacing: DS.Spacing.sm) {
            Text("The AI assistant converts your text descriptions into schedule recipes. Here's what is and isn't sent:")
                .font(.footnote)
                .foregroundStyle(skin.resolvedTextSecondary)

            VStack(alignment: .leading, spacing: DS.Spacing.xs) {
                Label("Your text prompt", systemImage: "arrow.up.circle")
                    .font(.footnote)
                    .foregroundStyle(skin.resolvedTextSecondary)
                    .accessibilityLabel("Sent: your text prompt")
                Label("Recipe schema (how recipes work)", systemImage: "arrow.up.circle")
                    .font(.footnote)
                    .foregroundStyle(skin.resolvedTextSecondary)
                    .accessibilityLabel("Sent: recipe schema, how recipes work")
                Label {
                    Text("Your calendar events").strikethrough()
                } icon: {
                    Image(systemName: "xmark.circle")
                }
                .font(.footnote)
                .foregroundStyle(skin.resolvedTextTertiary)
                // The strike + glyph carry «not sent» visually only.
                .accessibilityLabel("Not sent: your calendar events")
                Label {
                    Text("Your personal data").strikethrough()
                } icon: {
                    Image(systemName: "xmark.circle")
                }
                .font(.footnote)
                .foregroundStyle(skin.resolvedTextTertiary)
                .accessibilityLabel("Not sent: your personal data")
            }

            if agentService.mode == .builtIn {
                Text("In built-in mode, an anonymous device ID is sent for rate limiting. It is not linked to your identity.")
                    .font(.footnote)
                    .foregroundStyle(skin.resolvedTextTertiary)
            }
        }
    }
}
