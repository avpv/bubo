import ServiceManagement
import SwiftUI
import UniformTypeIdentifiers
import BuboDomain

struct ThemeColorPreview: View {
    let colors: [Color]
    var size: CGFloat = 12

    var body: some View {
        if colors.count == 1 {
            Circle()
                .fill(colors[0])
                .frame(width: size, height: size)
        } else {
            Circle()
                .fill(
                    LinearGradient(
                        colors: colors,
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .frame(width: size, height: size)
        }
    }
}

// MARK: - Skin Preview Card

struct SkinPreviewCard: View {
    let skin: SkinDefinition
    let isSelected: Bool
    @Environment(\.activeSkin) private var activeSkin

    var body: some View {
        VStack(spacing: 4) {
            // Mini preview showing skin's visual identity
            ZStack {
                // Background
                RoundedRectangle(cornerRadius: DS.Size.previewCardRadius)
                    .fill(skin.prefersDarkTint
                        ? DS.Colors.overlayBackground.opacity(0.88)
                        : DS.Colors.onOverlay.opacity(0.95)
                    )

                // Skin gradient
                RoundedRectangle(cornerRadius: DS.Size.previewCardRadius)
                    .fill(skin.previewGradient)
                    .opacity(DS.Opacity.overlayDark)

                // Mini UI mockup
                VStack(spacing: DS.Spacing.xxs) {
                    // Header bar
                    RoundedRectangle(cornerRadius: DS.Size.previewSmallRadius)
                        .fill(skin.accentColor.opacity(DS.Opacity.overlayLight))
                        .frame(height: DS.Size.accentBarWidth)
                        .padding(.horizontal, DS.Spacing.pillVertical)

                    // Event rows
                    ForEach(0..<3, id: \.self) { i in
                        HStack(spacing: 3) {
                            RoundedRectangle(cornerRadius: DS.Size.previewMicroRadius)
                                .fill(skin.accentColor)
                                .frame(width: DS.Spacing.xxs, height: 5)
                            RoundedRectangle(cornerRadius: DS.Size.previewMicroRadius)
                                .fill(DS.Colors.textPrimary.opacity(DS.Opacity.strongFill - Double(i) * 0.05))
                                .frame(height: 5)
                        }
                        .padding(.horizontal, DS.Spacing.pillVertical)
                    }
                }
                .padding(.vertical, DS.Spacing.xs)
            }
            .frame(height: DS.Size.previewCardHeight)
            .overlay(
                RoundedRectangle(cornerRadius: DS.Size.previewCardRadius)
                    .strokeBorder(
                        isSelected ? skin.accentColor : DS.Colors.textPrimary.opacity(DS.Opacity.lightFill),
                        lineWidth: isSelected ? DS.Border.selection : DS.Border.thin
                    )
            )
            .shadow(
                color: isSelected ? skin.accentColor.opacity(DS.Opacity.softAccent) : .clear,
                radius: isSelected ? skin.shadowRadius * 0.5 : 0
            )

            VStack(spacing: 0) {
                Text(skin.displayName)
                    .font(.footnote)
                    .fontWeight(isSelected ? .semibold : .regular)
                    .foregroundStyle(isSelected ? activeSkin.resolvedTextPrimary : activeSkin.resolvedTextSecondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                if skin.author != "Bubo" {
                    Text("by \(skin.author)")
                        .font(.footnote)
                        .foregroundStyle(activeSkin.resolvedTextTertiary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }
        }
    }
}

// MARK: - Custom Skins Section

struct CustomSkinsSection: View {
    @Bindable var settings: ReminderSettings
    @Environment(\.activeSkin) private var skin
    @State private var customSkinLoader = CustomSkinLoader.shared
    @State private var importError: String?
    /// Skin queued for removal — set by the context-menu verb, consumed
    /// by the confirmation dialog. Removal deletes the file on disk with
    /// no undo, so it gets a confirmation (HIG: confirm irreversible
    /// destructive actions).
    @State private var skinPendingRemoval: SkinDefinition?

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Spacing.sm) {
            SkinSeparator()

            HStack {
                Text("Community skins")
                    .font(.subheadline)
                    .foregroundStyle(skin.resolvedTextSecondary)
                Spacer()
                Button {
                    customSkinLoader.revealInFinder()
                } label: {
                    Label("Open Folder", systemImage: "folder")
                        .font(.footnote)
                }
                .buttonStyle(.plain)
                .foregroundStyle(skin.resolvedTextSecondary)
                .help("Show the skins folder in Finder")
            }

            if !customSkinLoader.customSkins.isEmpty {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: DS.Grid.skinCardMinWidth), spacing: DS.Grid.skinCardSpacing)], spacing: 8) {
                    ForEach(customSkinLoader.customSkins) { skin in
                        let isSelected = settings.selectedSkinID == skin.id
                        Button {
                            withAnimation(DS.Animation.smoothSpring) {
                                settings.selectedSkinID = skin.id
                            }
                        } label: {
                            SkinPreviewCard(skin: skin, isSelected: isSelected)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Skin: \(skin.displayName) by \(skin.author)")
                        .accessibilityAddTraits(isSelected ? .isSelected : [])
                        // Removal lives only in the context menu — the
                        // tooltip is its one discoverable hint.
                        .help("Control-click to remove this skin")
                        .contextMenu {
                            Button(role: .destructive) {
                                skinPendingRemoval = skin
                            } label: {
                                Label("Remove Skin\u{2026}", systemImage: "trash")
                            }
                            .labelStyle(.titleAndIcon)
                        }
                    }
                }
            }

            Button {
                importSkin()
            } label: {
                Label("Import Skin\u{2026}", systemImage: "plus.circle")
                    .font(.subheadline)
            }
            .buttonStyle(.plain)
            .foregroundStyle(skin.resolvedTextSecondary)
            .help("Import one or more skin .json files")
        }
        .alert("Some skins weren\u{2019}t imported", isPresented: .init(
            get: { importError != nil },
            set: { if !$0 { importError = nil } }
        )) {
            Button("OK") { importError = nil }
        } message: {
            Text(importError ?? "")
        }
        .confirmationDialog(
            "Remove \u{201C}\(skinPendingRemoval?.displayName ?? "")\u{201D}?",
            isPresented: .init(
                get: { skinPendingRemoval != nil },
                set: { if !$0 { skinPendingRemoval = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("Remove Skin", role: .destructive) {
                guard let doomed = skinPendingRemoval else { return }
                if settings.selectedSkinID == doomed.id {
                    settings.selectedSkinID = "classic"
                }
                customSkinLoader.removeSkin(id: doomed.id)
                skinPendingRemoval = nil
            }
            Button("Cancel", role: .cancel) { skinPendingRemoval = nil }
        } message: {
            Text("The skin file is deleted from disk. This can't be undone.")
        }
    }

    private func importSkin() {
        let panel = NSOpenPanel()
        panel.title = "Import Bubo Skin"
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false

        guard panel.runModal() == .OK else { return }

        var importedCount = 0
        for url in panel.urls {
            if customSkinLoader.importSkin(from: url) != nil {
                importedCount += 1
            }
        }

        let failedCount = panel.urls.count - importedCount
        if importedCount == 0 {
            importError = panel.urls.count == 1
                ? "That file isn\u{2019}t a valid skin .json file."
                : "None of the \(panel.urls.count) files is a valid skin .json file."
        } else if failedCount > 0 {
            // Partial failures used to pass silently.
            importError = "Imported \(importedCount) of \(panel.urls.count) skins. \(failedCount) \(failedCount == 1 ? "file isn\u{2019}t" : "files aren\u{2019}t") a valid skin .json file."
        }
    }
}



// MARK: - Background Photo Section

struct BackgroundPhotoSection: View {
    @Bindable var settings: ReminderSettings
    @Environment(\.activeSkin) private var skin
    /// Copy failure surfaced to the user — the picker used to fail
    /// silently, leaving «I chose a photo and nothing happened».
    @State private var photoError: String?

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Spacing.sm) {
            // The title lives in the section header («Background Photo»)
            // — one home per fact (PRINCIPLES §3).
            Text("Replaces the skin background and the wallpaper everywhere in the app.")
                .font(.footnote)
                .foregroundStyle(skin.resolvedTextSecondary)

            if !settings.customBackgroundPhotoPath.isEmpty,
               let nsImage = NSImage(contentsOfFile: settings.customBackgroundPhotoPath) {
                // Preview
                ZStack(alignment: .topTrailing) {
                    Image(nsImage: nsImage)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                        .frame(height: 240)
                        .opacity(settings.customBackgroundPhotoOpacity)
                        .blur(radius: settings.customBackgroundPhotoBlur)
                        .clipped()
                        .clipShape(RoundedRectangle(cornerRadius: DS.Spacing.sm))
                        .overlay(
                            RoundedRectangle(cornerRadius: DS.Spacing.sm)
                                .strokeBorder(DS.Colors.textPrimary.opacity(DS.Opacity.faintBorder), lineWidth: DS.Border.thin)
                        )

                    Button {
                        withAnimation(DS.Animation.smoothSpring) {
                            settings.customBackgroundPhotoPath = ""
                        }
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(DS.Typography.body(skin: skin))
                            .foregroundStyle(skin.resolvedTextSecondary)
                            // Padding inside the label so the whole
                            // corner is the hit target, not the glyph.
                            .padding(DS.Spacing.pillVertical)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("Remove photo")
                    .accessibilityLabel("Remove background photo")
                }

                // Controls
                VStack(spacing: 4) {
                    HStack {
                        Text("Opacity")
                            .font(.footnote)
                            .foregroundStyle(skin.resolvedTextSecondary)
                            .frame(width: 50, alignment: .leading)
                        Slider(value: $settings.customBackgroundPhotoOpacity, in: 0.05...1.0, step: 0.05)
                            .accessibilityLabel("Photo opacity")
                        // Small numeric facts never truncate (§10) —
                        // «100%» did not fit the old 30 pt slot.
                        Text("\(Int((settings.customBackgroundPhotoOpacity * 100).rounded()))%")
                            .font(.footnote)
                            .monospacedDigit()
                            .foregroundStyle(skin.resolvedTextSecondary)
                            .fixedSize()
                            .frame(minWidth: 36, alignment: .trailing)
                    }
                    HStack {
                        Text("Blur")
                            .font(.footnote)
                            .foregroundStyle(skin.resolvedTextSecondary)
                            .frame(width: 50, alignment: .leading)
                        Slider(value: $settings.customBackgroundPhotoBlur, in: 0...10, step: 0.5)
                            .accessibilityLabel("Photo blur")
                        Text(String(format: "%.1f", settings.customBackgroundPhotoBlur))
                            .font(.footnote)
                            .monospacedDigit()
                            .foregroundStyle(skin.resolvedTextSecondary)
                            .fixedSize()
                            .frame(minWidth: 36, alignment: .trailing)
                    }
                }
            }

            Button {
                choosePhoto()
            } label: {
                Label(
                    settings.customBackgroundPhotoPath.isEmpty
                        ? "Choose Photo\u{2026}"
                        : "Change Photo\u{2026}",
                    systemImage: "photo"
                )
                .font(.footnote)
            }
            .buttonStyle(.plain)
            .foregroundStyle(skin.resolvedTextSecondary)

            Text("Recommended size: 720\u{00D7}1200\u{00A0}px (3:5)")
                .font(.footnote)
                .foregroundStyle(skin.resolvedTextTertiary)
        }
        .alert("Couldn\u{2019}t use that photo", isPresented: .init(
            get: { photoError != nil },
            set: { if !$0 { photoError = nil } }
        )) {
            Button("OK") { photoError = nil }
        } message: {
            Text(photoError ?? "")
        }
    }

    private func choosePhoto() {
        let panel = NSOpenPanel()
        panel.title = "Choose Background Photo"
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false

        guard panel.runModal() == .OK, let url = panel.url else { return }

        // Copy to App Support so it persists
        let fileManager = FileManager.default
        let photosDir = URL.applicationSupportDirectory.appendingPathComponent("Bubo/Photos", isDirectory: true)
        try? fileManager.createDirectory(at: photosDir, withIntermediateDirectories: true)

        let destination = photosDir.appendingPathComponent("background.\(url.pathExtension)")
        try? fileManager.removeItem(at: destination)

        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }

        do {
            try fileManager.copyItem(at: url, to: destination)
            withAnimation(DS.Animation.smoothSpring) {
                settings.customBackgroundPhotoPath = destination.path
                // Photo and wallpaper are mutually exclusive
                settings.selectedWallpaperID = "none"
            }
        } catch {
            photoError = error.localizedDescription
        }
    }
}

// MARK: - Wallpaper Section

struct WallpaperSectionView: View {
    @Environment(ReminderSettings.self) var settings
    @Environment(\.activeSkin) private var skin
    @State private var selectedCategory: WallpaperCategory = .solidColor

    var body: some View {
        @Bindable var settings = settings

        VStack(alignment: .leading, spacing: DS.Spacing.sm) {
            // Category picker — the section header («Wallpaper») already
            // names the task; a «Choose a background wallpaper» line
            // under it said the same thing twice (§3).
            Picker("Category", selection: $selectedCategory) {
                ForEach(WallpaperCategory.allCases) { category in
                    Label(category.displayName, systemImage: category.systemImage)
                        .tag(category)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            // Wallpaper grid for selected category
            let wallpapers = WallpaperCatalog.wallpapers(in: selectedCategory)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: DS.Grid.skinCardMinWidth), spacing: DS.Grid.skinCardSpacing)], spacing: 8) {
                ForEach(wallpapers) { wallpaper in
                    let isSelected = settings.selectedWallpaperID == wallpaper.id
                    Button {
                        withAnimation(DS.Animation.smoothSpring) {
                            settings.selectedWallpaperID = wallpaper.id
                            // Wallpaper and photo are mutually exclusive
                            if wallpaper.id != "none" {
                                settings.customBackgroundPhotoPath = ""
                            }
                        }
                    } label: {
                        WallpaperPreviewCard(wallpaper: wallpaper, isSelected: isSelected)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Wallpaper: \(wallpaper.displayName)")
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                }
            }

            if selectedCategory == .live {
                Label("Live wallpapers animate and may use more energy.", systemImage: "bolt.fill")
                    .font(.footnote)
                    .foregroundStyle(skin.resolvedTextTertiary)
            }
        }
    }
}

// MARK: - General Tab

// MARK: - iCloud Sync Section

/// Surfaces iCloud status through the `CloudServicesCoordinator` facade.
/// All decision logic lives in `CloudSyncStatusSectionViewModel` — this
/// view is a pure layout shell.
///
/// Apple-philosophy macOS Settings.app pattern: returns a `Section`
/// directly so it composes inside a parent `Form { ... }` with the
/// other settings groups, instead of being a stand-alone bordered
/// platter card.
struct CloudSyncStatusSection: View {
    @Environment(\.activeSkin) private var skin
    @Environment(CloudServicesCoordinator.self) private var cloud
    @Environment(ReminderService.self) private var reminderService
    @AppStorage(BuboApp.cloudSyncPreferenceKey) private var cloudSyncEnabled: Bool = false

    /// Snapshot the flag at view init. If the user toggles during this
    /// session, `isRestartPending` on the VM flips and the restart hint
    /// appears; `launchTimeCloudSyncEnabled` itself doesn't change.
    @State private var launchTimeCloudSyncEnabled: Bool =
        CloudSyncStatusSectionViewModel.launchTimeCloudSyncEnabled()

    private var viewModel: CloudSyncStatusSectionViewModel {
        CloudSyncStatusSectionViewModel(
            cloudSyncEnabled: cloudSyncEnabled,
            launchTimeCloudSyncEnabled: launchTimeCloudSyncEnabled,
            cloud: cloud,
            persistenceError: reminderService.lastPersistenceError
        )
    }

    var body: some View {
        Section {
            Toggle(isOn: $cloudSyncEnabled) {
                Label("Sync tasks & settings via iCloud", systemImage: "icloud")
            }

            LabeledContent {
                HStack(spacing: DS.Spacing.xxs) {
                    if viewModel.isSyncInProgress {
                        ProgressView().controlSize(.small)
                            .accessibilityLabel("Syncing")
                    }
                    Text(viewModel.statusText)
                        .foregroundStyle(
                            viewModel.statusIsWarning
                                ? skin.resolvedWarningColor
                                : skin.resolvedTextSecondary
                        )
                }
            } label: {
                // The glyph flips with the state so warning isn't carried
                // by text tint alone (HIG color: provide the same
                // information in ways that don't depend on color).
                Label(
                    "Status",
                    systemImage: viewModel.statusIsWarning
                        ? "exclamationmark.icloud"
                        : "dot.radiowaves.left.and.right"
                )
            }

            if viewModel.isRestartPending {
                Label("Quit and reopen Bubo to apply this change.", systemImage: "arrow.triangle.2.circlepath")
                    .foregroundStyle(skin.resolvedWarningColor)
            }

            if let persistenceError = viewModel.persistenceError {
                Label(persistenceError, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(skin.resolvedWarningColor)
            }
        } header: {
            Text("iCloud Sync")
        }
    }
}

/// macOS Settings.app vocabulary: native `Form` with grouped sections,
/// each setting expressed as a `Toggle` / `Picker` / `LabeledContent`
/// with a leading SF Symbol-labelled row. Replaces the previous custom
/// `SettingsPlatter` stack of bordered cards in a `ScrollView { VStack }`.
///
/// Apple's `Form { Section { ... } } .formStyle(.grouped)` gives:
///   • Native grouped surfaces (one fill, hairline divider, no stroke)
///   • Correct row heights (~28pt) and inset spacing
///   • Section headers in the platform's caps-tracked label style
///   • Built-in scroll handling, no manual padding
///   • Accessibility traits set automatically
///
/// Every row uses `Label(text, systemImage:)` so the user reads a glyph
/// + label pair — same pattern Apple uses in Settings.app and Mail
/// Preferences. The version + GitHub link live in the trailing section
/// footer instead of two centred `Spacer()`-padded rows.
struct GeneralTabView: View {
    @Environment(ReminderSettings.self) var settings
    @Environment(ReminderService.self) var reminderService
    @Environment(\.activeSkin) private var skin
    @State private var loginItemError: String?

    private var launchAtLoginBinding: Binding<Bool> {
        Binding(
            get: { settings.launchAtLogin },
            set: { newValue in
                do {
                    if newValue {
                        try SMAppService.mainApp.register()
                    } else {
                        try SMAppService.mainApp.unregister()
                    }
                    settings.launchAtLogin = newValue
                } catch {
                    loginItemError = error.localizedDescription
                }
            }
        )
    }

    private var appVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
    }

    var body: some View {
        @Bindable var settings = settings

        Form {
            Section {
                Picker(selection: $settings.syncIntervalMinutes) {
                    Text("1 minute").tag(1)
                    Text("3 minutes").tag(3)
                    Text("5 minutes").tag(5)
                    Text("10 minutes").tag(10)
                    Text("15 minutes").tag(15)
                    Text("30 minutes").tag(30)
                } label: {
                    Label("Refresh calendars every", systemImage: "arrow.clockwise")
                }

                if let lastSync = reminderService.lastSyncDate {
                    LabeledContent {
                        Text(lastSync.formatted(date: .abbreviated, time: .shortened))
                    } label: {
                        Label("Last refresh", systemImage: "clock.arrow.circlepath")
                    }
                }

                if reminderService.isUsingCache {
                    Label("Showing saved data \u{2014} the last refresh didn\u{2019}t finish.", systemImage: "internaldrive")
                        .foregroundStyle(skin.resolvedWarningColor)
                }

                if reminderService.isStale {
                    Label("Refresh has stalled \u{2014} events may be out of date.", systemImage: "exclamationmark.arrow.circlepath")
                        .foregroundStyle(skin.resolvedWarningColor)
                }

                // The fix sits next to the diagnosis (PRINCIPLES §5).
                Button("Refresh Now") {
                    reminderService.syncNow()
                }
            } header: {
                Text("Calendar Refresh")
            }

            Section {
                Toggle(isOn: launchAtLoginBinding) {
                    Label("Launch at login", systemImage: "power")
                }
            } header: {
                Text("Startup")
            }

            Section {
                Toggle(isOn: $settings.showBadgeCount) {
                    Label("Show event count in menu bar", systemImage: "circle.badge.exclamationmark")
                }

                if settings.showBadgeCount {
                    Picker(selection: $settings.badgeCountMode) {
                        ForEach(BadgeCountMode.allCases) { mode in
                            Text(mode.displayName).tag(mode)
                        }
                    } label: {
                        Label("Count events in", systemImage: "list.number")
                    }

                    if settings.badgeCountMode == .timeWindow {
                        Stepper(
                            value: $settings.badgeTimeWindowHours,
                            in: 1...ReminderService.fetchWindowDays * 24
                        ) {
                            Label("Next \(settings.badgeTimeWindowHours)\u{00A0}\(settings.badgeTimeWindowHours == 1 ? "hour" : "hours")", systemImage: "clock")
                        }
                    }
                }
            } header: {
                Text("Menu Bar Badge")
            } footer: {
                if settings.showBadgeCount {
                    Text(settings.badgeCountMode == .timeWindow
                        ? "The number next to the owl counts events that start within the time window."
                        : "The number next to the owl counts the events still ahead of you today.")
                }
            }

            CloudSyncStatusSection()

            Section {
                // Empty section body — `footer:` carries the chrome.
                EmptyView()
            } footer: {
                VStack(alignment: .center, spacing: DS.Spacing.xxs) {
                    Text("Bubo \(appVersion)")
                        .font(.footnote)
                        .foregroundStyle(skin.resolvedTextTertiary)
                    Link("GitHub Project", destination: URL(string: "https://github.com/avpv/bubo")!)
                        .font(.footnote)
                        .accessibilityHint("Opens in your web browser")
                }
                .frame(maxWidth: .infinity, alignment: .center)
            }
        }
        .formStyle(.grouped)
        .onAppear {
            settings.launchAtLogin = SMAppService.mainApp.status == .enabled
        }
        .alert("Couldn\u{2019}t change the login item", isPresented: .init(
            get: { loginItemError != nil },
            set: { if !$0 { loginItemError = nil } }
        )) {
            Button("OK") { loginItemError = nil }
        } message: {
            Text(loginItemError ?? "")
        }
    }
}
