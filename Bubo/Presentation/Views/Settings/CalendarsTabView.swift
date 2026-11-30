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

    // MARK: - Server check

    /// Bubo's own read-only check against the account's CalDAV server.
    /// macOS fetches server calendars on its own schedule and can lag
    /// far behind (or wait until Calendar is opened); with this set up
    /// Bubo asks the server directly which events still exist, hides
    /// the ones deleted there and announces them — without waiting for
    /// macOS. Nothing is written to the server or to Apple Calendar.
    @ViewBuilder
    private var serverCheckSection: some View {
        @Bindable var calDAVVerifier = calDAVVerifier
        Section {
            Toggle(isOn: $calDAVVerifier.isEnabled) {
                Text("Check events with the calendar server")
                    .fontWeight(.regular)
            }
            .toggleStyle(.switch)

            if calDAVVerifier.isEnabled {
                TextField(
                    "Server URL",
                    text: $calDAVVerifier.serverURLString,
                    prompt: Text(CalDAVVerificationService.serverURLExample)
                )
                .autocorrectionDisabled()

                TextField(
                    "Username",
                    text: $calDAVVerifier.username,
                    prompt: Text("name@example.com")
                )
                .autocorrectionDisabled()

                SecureField("App password", text: $calDAVVerifier.appPassword)

                // One Calendar account, so same-named calendars in other
                // accounts are never touched.
                Picker("Calendar account", selection: $calDAVVerifier.accountName) {
                    Text("Select Account").tag("")
                    ForEach(viewModel.appleCalendarsByAccount, id: \.account) { group in
                        Text(group.account).tag(group.account)
                    }
                }

                HStack {
                    Button {
                        Task { await calDAVVerifier.verifyNow() }
                    } label: {
                        if calDAVVerifier.isVerifying {
                            ProgressView()
                                .controlSize(.small)
                            Text("Checking\u{2026}")
                        } else {
                            Label("Check Now", systemImage: "arrow.triangle.2.circlepath")
                        }
                    }
                    .controlSize(.small)
                    .disabled(calDAVVerifier.isVerifying)

                    Spacer()

                    if let error = calDAVVerifier.lastError {
                        Text(error)
                            .font(.footnote)
                            .foregroundStyle(skin.resolvedDestructiveColor)
                    } else if calDAVVerifier.lastVerification != nil {
                        Text(calDAVVerifier.ghostKeys.isEmpty
                            ? "All events confirmed on the server"
                            : (calDAVVerifier.ghostKeys.count == 1
                                ? "1 event deleted on the server \u{2014} hidden"
                                : "\(calDAVVerifier.ghostKeys.count) events deleted on the server \u{2014} hidden"))
                            .font(.footnote)
                            .foregroundStyle(skin.resolvedTextSecondary)
                    }
                }
            }
        } header: {
            Text("Server Check")
        } footer: {
            Text("Bubo asks the account\u{2019}s CalDAV server every 10 minutes which events still exist, hides the ones deleted there and notifies you \u{2014} without waiting for macOS to sync. Read-only: nothing is changed on the server or in Apple Calendar. Use an app password; it is stored in the Keychain.")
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
