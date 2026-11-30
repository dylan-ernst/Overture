import SwiftUI

/// The small pieces of the popover's header and footer, all drawn on the same card surface
/// so the popover reads as one set of controls.

/// The app's glyph in a tile, at the start of the header.
struct PopoverAppTile: View {
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        RoundedRectangle(cornerRadius: Theme.Radius.medium, style: .continuous)
            .fill(Theme.Surface.card(colorScheme))
            .overlay {
                RoundedRectangle(cornerRadius: Theme.Radius.medium, style: .continuous)
                    .strokeBorder(Theme.Surface.cardStroke(colorScheme), lineWidth: 1)
            }
            .overlay {
                Image("MenuBarIcon")
                    .renderingMode(.template)
                    .resizable()
                    .scaledToFit()
                    .padding(9)
                    .foregroundStyle(.primary)
            }
            .frame(width: 40, height: 40)
            .accessibilityHidden(true)
    }
}

/// A square header control. Shared by the plain buttons and the options menu's label, so
/// all three look the same.
struct PopoverHeaderGlyph: View {
    let symbolName: String

    @Environment(\.colorScheme) private var colorScheme
    @State private var isHovering = false

    var body: some View {
        Image(systemName: symbolName)
            .font(.system(size: 14, weight: .medium))
            .foregroundStyle(.primary)
            .frame(width: Theme.Size.popoverHeaderButton, height: Theme.Size.popoverHeaderButton)
            .background {
                RoundedRectangle(cornerRadius: Theme.Radius.medium - 1, style: .continuous)
                    .fill(Theme.Surface.card(colorScheme))
                    .overlay {
                        RoundedRectangle(cornerRadius: Theme.Radius.medium - 1, style: .continuous)
                            .fill(Color.primary.opacity(isHovering ? 0.06 : 0))
                    }
            }
            .overlay {
                RoundedRectangle(cornerRadius: Theme.Radius.medium - 1, style: .continuous)
                    .strokeBorder(Theme.Surface.cardStroke(colorScheme), lineWidth: 1)
            }
            .contentShape(Rectangle())
            .onHover { isHovering = $0 }
            .animation(Theme.Motion.standard, value: isHovering)
    }
}

struct PopoverHeaderButton: View {
    let symbolName: String
    let help: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            PopoverHeaderGlyph(symbolName: symbolName)
        }
        .buttonStyle(.plain)
        .help(help)
        .accessibilityLabel(help)
    }
}

/// The popover's search, larger than the main window's so it matches the header controls.
struct PopoverSearchField: View {
    let placeholder: String
    @Binding var text: String

    @Environment(\.colorScheme) private var colorScheme
    @FocusState private var isFocused: Bool

    var body: some View {
        HStack(spacing: Theme.Spacing.small) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.secondary)

            TextField(placeholder, text: $text)
                .textFieldStyle(.plain)
                .font(.system(size: 12.5))
                .focused($isFocused)
                .onSubmit { isFocused = false }

            if !text.isEmpty {
                Button {
                    text = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(.tertiary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear search")
            }
        }
        .padding(.horizontal, Theme.Spacing.medium)
        .frame(height: Theme.Size.popoverHeaderButton)
        .background {
            RoundedRectangle(cornerRadius: Theme.Radius.medium - 1, style: .continuous)
                .fill(Theme.Surface.card(colorScheme))
        }
        .overlay {
            RoundedRectangle(cornerRadius: Theme.Radius.medium - 1, style: .continuous)
                .strokeBorder(
                    isFocused ? Color.accentColor.opacity(0.6) : Theme.Surface.cardStroke(colorScheme),
                    lineWidth: 1
                )
        }
        .animation(Theme.Motion.standard, value: text.isEmpty)
        .animation(Theme.Motion.standard, value: isFocused)
    }
}

/// All, Running, Stopped. Drawn rather than a system segmented picker so it sits on the
/// same surface as the search beside it.
struct PopoverSegmentedFilter: View {
    @Binding var selection: MenuBarViewModel.Filter

    @Environment(\.colorScheme) private var colorScheme
    @Namespace private var highlight

    var body: some View {
        HStack(spacing: 2) {
            ForEach(MenuBarViewModel.Filter.allCases) { filter in
                let isSelected = filter == selection
                Button {
                    withAnimation(Theme.Motion.standard) { selection = filter }
                } label: {
                    Text(filter.rawValue)
                        .font(Theme.Typography.popoverControl)
                        .foregroundStyle(isSelected ? Color.primary : Color.secondary)
                        .padding(.horizontal, Theme.Spacing.medium)
                        .frame(maxHeight: .infinity)
                        .background {
                            if isSelected {
                                RoundedRectangle(cornerRadius: Theme.Radius.small, style: .continuous)
                                    .fill(Color.primary.opacity(colorScheme == .dark ? 0.14 : 0.09))
                                    .matchedGeometryEffect(id: "selection", in: highlight)
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .padding(3)
        .frame(height: Theme.Size.popoverHeaderButton)
        .background {
            RoundedRectangle(cornerRadius: Theme.Radius.medium - 1, style: .continuous)
                .fill(Theme.Surface.card(colorScheme))
        }
        .overlay {
            RoundedRectangle(cornerRadius: Theme.Radius.medium - 1, style: .continuous)
                .strokeBorder(Theme.Surface.cardStroke(colorScheme), lineWidth: 1)
        }
        .fixedSize(horizontal: true, vertical: false)
    }
}

/// A footer action: a glyph and a word.
struct MenuBarActionButton: View {
    let title: String
    let symbolName: String
    var isBusy = false
    let action: () -> Void

    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: Theme.Spacing.small - 2) {
                // The glyph's slot is kept while busy, so the word does not shift.
                ZStack {
                    Image(systemName: symbolName)
                        .font(.system(size: 13, weight: .medium))
                        .opacity(isBusy ? 0 : 1)
                    if isBusy {
                        ProgressView()
                            .controlSize(.small)
                            .scaleEffect(0.7)
                    }
                }
                .frame(width: 16, height: 16)

                Text(title)
                    .font(Theme.Typography.popoverControl)
            }
            .padding(.horizontal, Theme.Spacing.small)
            .padding(.vertical, 5)
            .background {
                RoundedRectangle(cornerRadius: Theme.Radius.small, style: .continuous)
                    .fill(Color.primary.opacity(isHovering ? 0.08 : 0))
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .animation(Theme.Motion.standard, value: isHovering)
    }
}
