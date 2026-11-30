import SwiftUI
import BuboDomain
import BuboOptimizer

/// Native grouped Form — same Settings.app vocabulary as `GeneralTabView`.
/// The per-account calendar list renders as native sections (one per
/// account) instead of a hand-built Grid with separator rows.
struct CalendarsTabView: View {
    @Environment(ReminderSettings.self) var settings
    @Environment(SettingsViewModel.self) var viewModel
    @Environment(ReminderService.self) var reminderService
    @Environment(CalDAVVerificationService.self) var calDAVVerifier
    @State private var signInAccount = ""
    @State private var signInEmail = ""
    @State private var signInPassword = ""
    /// Accounts Bubo can sign in to — read once per appearance (the
    /// lookup opens an EventKit connection; not something to repeat on
    /// every keystroke in the fields below).
    @State private var serverAccountList: [String] = []
    @Environment(\.activeSkin) private var skin

    var body: some View {
        @Bindable var settings = settings

        Form {
            accessSection

            if settings.isCalendarSyncEnabled && viewModel.appleCalendarAccessGranted {
                calendarSelectionSection
                serverCheckSection
            }
        }
        .formStyle(.grouped)
        .onAppear {
            // Pull fresh status from the system — the ViewModel's cached value
            // can be stale if the user changed permission in System Settings
            // while the app was running.
            viewModel.refreshCalendarAuthStatus()
            if viewModel.appleCalendarAccessGranted && viewModel.availableAppleCalendars.isEmpty {
                viewModel.loadAppleCalendars()
            }
            if viewModel.appleCalendarAccessGranted {
                serverAccountList = AppleCalendarService.shared.serverAccountNames()
                prefillSignIn(serverAccountList)
            }
        }
        // Auto-sync calendar events once access is granted — without this, the
        // popover stays empty until the next 5-minute sync-timer tick even
        // though the user just clicked Connect. Mirrors the Reminders tab.
        .onChange(of: viewModel.calendarAuthStatus) { _, newStatus in
            guard newStatus == .fullAccess else { return }
            if viewModel.availableAppleCalendars.isEmpty {
                viewModel.loadAppleCalendars()
            }
            // Rebuild the shared EKEventStore so the fresh TCC grant is
            // picked up before we read events. `requestAccess` already does
            // this once, but onChange can fire for System-Settings grants
            // that never routed through the in-app Connect button.
            AppleCalendarService.shared.rebuildStore()
            reminderService.syncNow()
        }
    }

    // MARK: - Instant updates (direct sign-in)

    /// One-step sign-in to a calendar account so Bubo hears about
    /// cancelled meetings straight from the account instead of waiting
    /// for macOS. Deliberately free of mechanism: no server address, no
    /// protocol names — the account, the email, the password. Hidden
    /// entirely when the Mac has no account Bubo could sign in to.
    @ViewBuilder
    private var serverCheckSection: some View {
        let accounts = serverAccountList
        if calDAVVerifier.isConnected {
            Section {
                LabeledContent("Account") {
                    Text(calDAVVerifier.accountName)
                        .foregroundStyle(skin.resolvedTextSecondary)
                }
                LabeledContent("Status") {
                    Text(instantUpdatesStatus)
                        .foregroundStyle(calDAVVerifier.lastError == nil
                            ? skin.resolvedTextSecondary
                            : skin.resolvedWarningColor)
                }
                Button("Sign Out") {
                    calDAVVerifier.disconnect()
                    signInPassword = ""
                }
            } header: {
                Text("Instant Updates")
            } footer: {
                Text("Bubo checks this account directly, so a cancelled meeting leaves your timeline within minutes and you get a notification.")
            }
        } else if !accounts.isEmpty {
            Section {
                if accounts.count > 1 {
                    Picker("Account", selection: $signInAccount) {
                        ForEach(accounts, id: \.self) { Text($0).tag($0) }
                    }
                }
                TextField("Email", text: $signInEmail, prompt: Text("name@example.com"))
                    .autocorrectionDisabled()
                    .textContentType(.username)
                SecureField("Password", text: $signInPassword)
                    .textContentType(.password)
                    .onSubmit(signIn)

                HStack {
                    Button(action: signIn) {
                        if calDAVVerifier.isConnecting {
                            ProgressView().controlSize(.small)
                            Text("Signing In\u{2026}")
                        } else {
                            Text("Sign In")
                        }
                    }
                    .disabled(calDAVVerifier.isConnecting
                        || signInEmail.trimmingCharacters(in: .whitespaces).isEmpty
                        || signInPassword.isEmpty)
                    Spacer()
                }

                if let problem = calDAVVerifier.connectionError {
                    Text(problem)
                        .font(.footnote)
                        .foregroundStyle(skin.resolvedWarningColor)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } header: {
                Text("Instant Updates")
            } footer: {
                Text("Optional. Sign in to your calendar account and Bubo will notice cancelled meetings within minutes, even when the Calendar app is closed. Your password is stored in the Keychain and is only used to read your calendar.")
            }
        }
    }

    private var instantUpdatesStatus: String {
        if calDAVVerifier.isVerifying { return "Checking\u{2026}" }
        if calDAVVerifier.lastError != nil {
            return "Couldn\u{2019}t check just now \u{2014} will try again"
        }
        guard let checked = calDAVVerifier.lastVerification else { return "Connected" }
        return "Up to date \u{00B7} checked \(checked.formatted(date: .omitted, time: .shortened))"
    }

    private func signIn() {
        let account = signInAccount.isEmpty ? (serverAccountList.first ?? "") : signInAccount
        let email = signInEmail
        let password = signInPassword
        Task {
            if await calDAVVerifier.connect(account: account, email: email, password: password) {
                signInPassword = ""
            }
        }
    }

    /// First account selected; the email pre-filled when the account's
    /// own name already is one (macOS often titles accounts that way).
    private func prefillSignIn(_ accounts: [String]) {
        if signInAccount.isEmpty || !accounts.contains(signInAccount) {
            signInAccount = accounts.first ?? ""
        }
        if signInEmail.isEmpty, signInAccount.contains("@") {
            signInEmail = signInAccount
        }
    }

    // MARK: - Access

    @ViewBuilder
    private var accessSection: some View {
        @Bindable var settings = settings
        Section {
            Toggle(isOn: $settings.isCalendarSyncEnabled) {
                Text("Sync Apple Calendar events")
                    .fontWeight(.regular)
            }
            .toggleStyle(.switch)

            if settings.isCalendarSyncEnabled {
                if viewModel.appleCalendarAccessGranted {
                    HStack {
                        Label("Access granted", systemImage: "checkmark.circle.fill")
                            .foregroundStyle(skin.resolvedSuccessColor)
                        Spacer()
                        Text(viewModel.availableAppleCalendars.count == 1 ? "1 calendar" : "\(viewModel.availableAppleCalendars.count) calendars")
                            .foregroundStyle(skin.resolvedTextSecondary)
                            .font(.footnote)
                    }
                } else {
                    let status = viewModel.calendarAuthStatus
                    if status == .denied || status == .restricted {
                        VStack(alignment: .leading, spacing: DS.Spacing.sm) {
                            Label("Calendar access denied", systemImage: "xmark.circle.fill")
                                .foregroundStyle(skin.resolvedDestructiveColor)
                            Text("Grant access in System Settings\u{00A0}\u{2192}\u{00A0}Privacy & Security\u{00A0}\u{2192}\u{00A0}Calendars")
                                .font(.footnote)
                                .foregroundStyle(skin.resolvedTextSecondary)
                            Button("Open System Settings") {
                                if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars") {
                                    NSWorkspace.shared.open(url)
                                }
                            }
                            .controlSize(.small)
                            .help("Opens System Settings to configure Calendar privacy")
                        }
                    } else {
                        Button {
                            viewModel.requestAppleCalendarAccess()
                        } label: {
                            if viewModel.isRequestingCalendarAccess {
                                ProgressView()
                                    .controlSize(.small)
                                Text("Requesting Access…")
                            } else {
                                Label("Connect", systemImage: "calendar")
                            }
                        }
                        .buttonStyle(.action(role: .primary, size: .compact))
                        .disabled(viewModel.isRequestingCalendarAccess)
                    }
                }
            }
        } header: {
            Text("Calendar Access")
        } footer: {
            if settings.isCalendarSyncEnabled {
                Text("Bubo reads events from all accounts configured in the Calendar app \u{2014} iCloud, Google, Exchange, CalDAV, and others.")
            }
        }
    }

    // MARK: - Calendar Selection

    @ViewBuilder
    private var calendarSelectionSection: some View {
        @Bindable var settings = settings
        let allCalendars = viewModel.availableAppleCalendars

        Section {
            Toggle("All calendars", isOn: Binding(
                get: { settings.selectedCalendarIds.isEmpty },
                set: { isAll in
                    settings.selectedCalendarIds = isAll ? [] : allCalendars.map { $0.id }
                }
            ))
            .fontWeight(.regular)
        } header: {
            Text("Calendars")
        } footer: {
            Text(settings.selectedCalendarIds.isEmpty
                ? "Showing events from every calendar, including ones you add later."
                : "Showing \(settings.selectedCalendarIds.count) of \(allCalendars.count) calendars. At least one stays selected.")
        }

        if !settings.selectedCalendarIds.isEmpty {
            ForEach(viewModel.appleCalendarsByAccount, id: \.account) { group in
                Section {
                    ForEach(group.calendars) { cal in
                        Toggle(isOn: Binding(
                            get: { settings.selectedCalendarIds.contains(cal.id) },
                            set: { isOn in
                                if isOn {
                                    if !settings.selectedCalendarIds.contains(cal.id) {
                                        settings.selectedCalendarIds.append(cal.id)
                                    }
                                } else {
                                    // An empty selection MEANS «all calendars»
                                    // — unchecking the last one would silently
                                    // re-enable every calendar. Keep the last
                                    // one checked; «All calendars» is the
                                    // explicit way back.
                                    guard settings.selectedCalendarIds.count > 1 else { return }
                                    settings.selectedCalendarIds.removeAll { $0 == cal.id }
                                }
                                if settings.selectedCalendarIds.count == allCalendars.count {
                                    settings.selectedCalendarIds = []
                                }
                            }
                        )) {
                            HStack(spacing: DS.Spacing.sm) {
                                Circle()
                                    .fill(cal.color.map { Color(cgColor: $0) } ?? skin.resolvedTextTertiary)
                                    .frame(width: DS.Size.iconSmall, height: DS.Size.iconSmall)
                                Text(cal.title)
                            }
                        }
                    }
                } header: {
                    Text(group.account)
                }
            }
        }
    }
}
