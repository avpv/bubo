import SwiftUI

/// A simplified Telegram-style emoji picker that appears as a popover.
struct EmojiPickerView: View {
    var onSelect: (String) -> Void

    @State private var searchText = ""
    @State private var selectedCategory = 0
    @Environment(\.activeSkin) private var skin
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let categories: [(icon: String, title: String, emojis: [String])] = [
        ("star", "Popular", ["👍", "❤️", "😂", "🔥", "✅", "👀", "🎉", "💯"]),
        ("face.smiling", "Smileys", [
            "😀", "😃", "😄", "😁", "😆", "😅", "🤣", "😂",
            "🙂", "😊", "😇", "🥰", "😍", "🤩", "😘", "😗",
            "😋", "😛", "😜", "🤪", "😝", "🤑", "🤗", "🤭",
            "🤫", "🤔", "🫡", "🤐", "🤨", "😐", "😑", "😶",
            "😏", "😒", "🙄", "😬", "🤥", "😌", "😔", "😪",
            "🤤", "😴", "😷", "🤒", "🤕", "🤢", "🤮", "🥵",
            "🥶", "😱", "😨", "😰", "😥", "😢", "😭", "😤",
            "😡", "🤬", "😈", "👿", "💀", "☠️", "💩", "🤡",
        ]),
        ("hand.raised", "Gestures", [
            "👋", "🤚", "🖐️", "✋", "🖖", "👌", "🤌", "🤏",
            "✌️", "🤞", "🫰", "🤟", "🤘", "🤙", "👈", "👉",
            "👆", "🖕", "👇", "☝️", "🫵", "👍", "👎", "✊",
            "👊", "🤛", "🤜", "👏", "🙌", "🫶", "👐", "🤲",
            "🙏", "💪", "🦾", "🫂", "❤️", "🧡", "💛", "💚",
        ]),
        ("leaf", "Nature", [
            "🐶", "🐱", "🐭", "🐹", "🐰", "🦊", "🐻", "🐼",
            "🐨", "🐯", "🦁", "🐮", "🐷", "🐸", "🐵", "🐔",
            "🌸", "🌺", "🌻", "🌹", "🌷", "🌱", "🌲", "🌳",
            "☀️", "🌙", "⭐", "🌈", "☁️", "⚡", "❄️", "🔥",
        ]),
        ("fork.knife", "Food", [
            "🍎", "🍊", "🍋", "🍌", "🍉", "🍇", "🍓", "🫐",
            "🍑", "🥑", "🍕", "🍔", "🍟", "🌮", "🍣", "🍜",
            "☕", "🍵", "🧃", "🍺", "🍷", "🥤", "🧁", "🍰",
        ]),
        ("sportscourt", "Activity", [
            "⚽", "🏀", "🏈", "⚾", "🎾", "🏐", "🎮", "🎯",
            "🏆", "🥇", "🎪", "🎭", "🎨", "🎬", "🎤", "🎧",
            "🎵", "🎶", "💃", "🕺", "🏃", "🚴", "🏊", "⛷️",
        ]),
        ("briefcase", "Objects", [
            "📱", "💻", "⌨️", "🖥️", "📷", "📸", "💡", "🔧",
            "📌", "📎", "✏️", "📝", "📅", "📊", "📈", "💰",
            "✈️", "🚀", "🏠", "🏢", "⏰", "🔔", "📣", "💬",
        ]),
        ("flag", "Symbols", [
            "✅", "❌", "⭕", "❗", "❓", "💯", "🔴", "🟢",
            "🔵", "⚪", "⚫", "🟡", "♻️", "⚠️", "🚫", "💤",
            "⬆️", "⬇️", "➡️", "⬅️", "↩️", "🔄", "🆕", "🆗",
        ]),
    ]

    private var filteredEmojis: [String] {
        let query = searchText.trimmingCharacters(in: .whitespaces).lowercased()
        guard !query.isEmpty else {
            return Self.categories[selectedCategory].emojis
        }
        // Search by Unicode name («fire», «heart», «check») or by
        // category title. The field used to ignore what was typed and
        // dump every emoji; duplicates across categories are dropped so
        // the grid's ids stay unique.
        var seen = Set<String>()
        var result: [String] = []
        for category in Self.categories {
            let categoryMatches = category.title.lowercased().contains(query)
            for emoji in category.emojis where !seen.contains(emoji) {
                let nameMatches = emoji.unicodeScalars.contains { scalar in
                    (scalar.properties.name ?? "").lowercased().contains(query)
                }
                if categoryMatches || nameMatches {
                    seen.insert(emoji)
                    result.append(emoji)
                }
            }
        }
        return result
    }

    var body: some View {
        VStack(spacing: 0) {
            // Search bar
            HStack(spacing: DS.Spacing.sm) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(skin.resolvedTextTertiary)
                    .font(.footnote)
                    .accessibilityHidden(true)
                TextField("Search emoji", text: $searchText)
                    .textFieldStyle(.plain)
                    .font(.footnote)
                    .accessibilityLabel("Search emojis")
                if !searchText.isEmpty {
                    Button {
                        searchText = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(skin.resolvedTextTertiary)
                            .font(.footnote)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Clear search")
                }
            }
            .padding(.horizontal, DS.Spacing.sm)
            .padding(.vertical, DS.Spacing.xs)
            .skinPlatter(skin)
            .clipShape(RoundedRectangle(cornerRadius: DS.Size.cornerRadius, style: .continuous))
            .padding(.horizontal, DS.Spacing.sm)
            .padding(.top, DS.Spacing.sm)
            .padding(.bottom, DS.Spacing.xs)

            // Category tabs
            if searchText.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: DS.Spacing.xxs) {
                        ForEach(Array(Self.categories.enumerated()), id: \.offset) { index, category in
                            let isSelected = selectedCategory == index
                            Button {
                                Haptics.tap()
                                selectedCategory = index
                            } label: {
                                Image(systemName: category.icon)
                                    .font(.system(size: DS.Size.iconMedium))
                                    .foregroundStyle(isSelected ? skin.accentColor : skin.resolvedTextTertiary)
                                    .fontWeight(isSelected ? .bold : .regular)
                                    .frame(width: DS.Size.controlHeight, height: DS.Size.controlHeight)
                                    .background(
                                        isSelected
                                            ? skin.accentColor.opacity(DS.Opacity.subtleBorder)
                                            : Color.clear
                                    )
                                    .clipShape(RoundedRectangle(cornerRadius: max(DS.Size.cornerRadius - 3, 3), style: .continuous))
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .help(category.title)
                            .accessibilityLabel(category.title)
                            .accessibilityAddTraits(isSelected ? .isSelected : [])
                        }
                    }
                    .padding(.horizontal, DS.Spacing.sm)
                }
                .padding(.vertical, DS.Spacing.xxs)

                // Category title — shared SectionLabel voice (mixed case),
                // same object as every other section rubric in the app.
                SectionLabel(text: Self.categories[selectedCategory].title)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, DS.Spacing.md)
                    .padding(.top, DS.Spacing.xs)
            }

            // Emoji grid
            if filteredEmojis.isEmpty {
                Text("No emoji found")
                    .font(.footnote)
                    .foregroundStyle(skin.resolvedTextSecondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
            ScrollView {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 2), count: 8), spacing: 2) {
                    ForEach(filteredEmojis, id: \.self) { emoji in
                        Button {
                            Haptics.tap()
                            onSelect(emoji)
                        } label: {
                            Text(emoji)
                                .font(.title2)
                                .frame(width: DS.Size.emojiCellSize, height: DS.Size.emojiCellSize)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(emoji)
                        .onHover { hovering in
                            if hovering {
                                NSCursor.pointingHand.push()
                            } else {
                                NSCursor.pop()
                            }
                        }
                    }
                }
                .padding(.horizontal, DS.Spacing.sm)
                .padding(.vertical, DS.Spacing.xs)
            }
            } // else: non-empty grid
        }
        .frame(width: DS.Size.emojiPickerWidth, height: DS.Size.emojiPickerHeight)
        .skinPlatter(skin)
    }
}

/// A button that shows the emoji picker popover and inserts selected emoji into a text binding.
struct EmojiPickerButton: View {
    @Binding var text: String
    /// Insertion point (UTF-16 offset) mirrored from the editor. nil =
    /// no editor caret available; the emoji is appended.
    var caret: Binding<Int>? = nil
    @State private var showPicker = false
    @Environment(\.activeSkin) private var skin

    var body: some View {
        Button {
            showPicker.toggle()
        } label: {
            Image(systemName: "face.smiling")
                .font(.system(size: DS.Size.iconLarge))
                .foregroundStyle(showPicker ? skin.accentColor : skin.resolvedTextTertiary)
        }
        .buttonStyle(.plain)
        .help("Insert emoji")
        .accessibilityLabel("Insert emoji")
        .popover(isPresented: $showPicker, arrowEdge: .bottom) {
            EmojiPickerView { emoji in
                // At the cursor, not at the end of the notes: an emoji
                // picked mid-sentence used to land after the last line.
                if let caret {
                    let current = text as NSString
                    let location = min(max(caret.wrappedValue, 0), current.length)
                    text = current.replacingCharacters(
                        in: NSRange(location: location, length: 0),
                        with: emoji
                    )
                    caret.wrappedValue = location + (emoji as NSString).length
                } else {
                    text.append(emoji)
                }
            }
        }
    }
}
