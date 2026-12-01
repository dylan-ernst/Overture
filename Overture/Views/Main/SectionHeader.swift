import SwiftUI

/// What every section header needs from the window: the sidebar toggle and refresh. Handed
/// down explicitly, so each screen's header is built from values it was given rather than
/// from something it reaches for.
struct SectionChrome {
    let isSidebarShown: Bool
    let isRefreshing: Bool
    let toggleSidebar: () -> Void
    let refresh: () -> Void
}

/// The top row of every screen: sidebar toggle, refresh, the section's icon, its title and
/// subtitle, then whatever controls the screen itself owns on the trailing side.
///
/// It replaces the old window-wide top bar. The window has no title bar of its own now, so
/// the top padding is what keeps this row clear of the window controls when the sidebar is
/// hidden and they sit over the detail pane instead.
struct SectionHeader<Trailing: View>: View {
    let section: MainSection
    let subtitle: String
    let chrome: SectionChrome
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(spacing: Theme.Spacing.small) {
            sidebarToggle
            refreshButton

            HStack(spacing: Theme.Spacing.medium) {
                SectionHeaderTile { Image(systemName: section.symbolName) }

                VStack(alignment: .leading, spacing: 1) {
                    Text(section.title)
                        .font(Theme.Typography.sectionHeaderTitle)
                        .lineLimit(1)
                        .fixedSize()
                    Text(subtitle)
                        .font(Theme.Typography.sectionHeaderSubtitle)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }
            .padding(.leading, Theme.Spacing.small)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)

            Spacer(minLength: Theme.Spacing.medium)

            trailing
        }
        .frame(minHeight: Theme.Size.sectionHeaderRowHeight)
        .padding(.horizontal, Theme.Overview.pagePadding)
        .padding(.top, Theme.Size.sectionHeaderTopInset)
        .padding(.bottom, Theme.Spacing.medium)
    }

    /// Moves the binding and nothing else. The slide itself belongs to the split view.
    private var sidebarToggle: some View {
        Button(action: chrome.toggleSidebar) {
            SectionHeaderTile { Image(systemName: "sidebar.leading") }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Toggle Sidebar")
        .help(chrome.isSidebarShown ? "Hide the sidebar" : "Show the sidebar")
        .keyboardShortcut("s", modifiers: [.control, .command])
    }

    private var refreshButton: some View {
        Button(action: chrome.refresh) {
            SectionHeaderTile { Image(systemName: "arrow.clockwise") }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Refresh")
        .help("Scan ports and processes again")
        .disabled(chrome.isRefreshing)
    }
}

extension SectionHeader where Trailing == EmptyView {
    init(section: MainSection, subtitle: String, chrome: SectionChrome) {
        self.init(section: section, subtitle: subtitle, chrome: chrome) { EmptyView() }
    }
}

/// The rounded square behind the header's glyphs, shared by the two buttons and the section
/// icon so all three read as one set.
struct SectionHeaderTile<Glyph: View>: View {
    @ViewBuilder var glyph: Glyph

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        glyph
            .font(.system(size: Theme.Size.sectionHeaderGlyph, weight: .regular))
            .foregroundStyle(.primary)
            .frame(width: Theme.Size.sectionHeaderTile, height: Theme.Size.sectionHeaderTile)
            .background {
                RoundedRectangle(cornerRadius: Theme.Radius.medium - 2, style: .continuous)
                    .fill(Theme.Surface.card(colorScheme))
            }
            .overlay {
                RoundedRectangle(cornerRadius: Theme.Radius.medium - 2, style: .continuous)
                    .strokeBorder(Theme.Surface.cardStroke(colorScheme))
            }
            .contentShape(RoundedRectangle(cornerRadius: Theme.Radius.medium - 2, style: .continuous))
    }
}
