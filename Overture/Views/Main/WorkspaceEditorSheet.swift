import SwiftUI

/// Create or edit one workspace: its folder, name, icon and color.
struct WorkspaceEditorSheet: View {
    let target: WorkspaceEditorTarget
    let store: WorkspaceStore

    @Environment(\.dismiss) private var dismiss

    @State private var draft: WorkspaceDraft
    @State private var otherFolders: [String: String] = [:]
    @State private var isChoosingFolder = false
    @State private var saveError: String?
    /// The chosen folder's favicon, looked up again whenever the folder changes.
    @State private var favicon: URL?

    init(target: WorkspaceEditorTarget, store: WorkspaceStore) {
        self.target = target
        self.store = store
        switch target {
        case .new(let draft): _draft = State(initialValue: draft)
        case .edit(let workspace): _draft = State(initialValue: WorkspaceDraft(editing: workspace))
        }
    }

    private var isNew: Bool {
        if case .new = target { return true }
        return false
    }

    private var problems: [WorkspaceDraft.Problem] {
        draft.problems(otherFolders: otherFolders)
    }

    var body: some View {
        VStack(spacing: 0) {
            preview
                .padding(.top, Theme.Spacing.section)
                .padding(.bottom, Theme.Spacing.small)

            Form {
                folderSection
                nameSection
                iconSection
                colorSection
            }
            .formStyle(.grouped)
            .scrollContentBackground(.hidden)

            footer
        }
        .frame(width: 480)
        .fixedSize(horizontal: false, vertical: true)
        .onAppear {
            loadOtherFolders()
            lookUpFavicon()
        }
        .onChange(of: draft.directoryPath) { lookUpFavicon() }
        .fileImporter(isPresented: $isChoosingFolder, allowedContentTypes: [.folder]) { result in
            switch result {
            case .success(let url): draft.chooseFolder(url.path)
            case .failure(let error): saveError = "The folder could not be chosen: \(error.localizedDescription)"
            }
        }
    }

    // MARK: Sections

    /// Shows the result as it will appear in the list, so icon and color are chosen by
    /// looking rather than by imagining.
    private var preview: some View {
        VStack(spacing: Theme.Spacing.small) {
            WorkspaceIconTile(symbolName: draft.symbolName, faviconURL: shownFavicon, tone: draft.tone, size: 44)
            Text(draft.trimmedName.isEmpty ? "New Workspace" : draft.trimmedName)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(draft.trimmedName.isEmpty ? .secondary : .primary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity)
    }

    private var folderSection: some View {
        Section {
            HStack(spacing: Theme.Spacing.small) {
                TextField("Project folder", text: Binding(
                    get: { (draft.directoryPath as NSString).abbreviatingWithTildeInPath },
                    set: { draft.chooseFolder($0) }
                ), prompt: Text("~/Developer/my-project"))
                .labelsHidden()
                .font(Theme.Typography.metric)

                Button("Choose…") { isChoosingFolder = true }
            }

            if let folderProblem {
                Label(folderProblem.message, systemImage: "exclamationmark.triangle.fill")
                    .font(Theme.Typography.rowSubtitle)
                    .foregroundStyle(Color(tone: .orange))
            }
        } header: {
            Text("Folder")
        } footer: {
            if isNew {
                note("The name below follows the folder until you type your own.")
            }
        }
    }

    private var nameSection: some View {
        Section("Name") {
            TextField("Name", text: $draft.name, prompt: Text("My Project"))
                .labelsHidden()
        }
    }

    private var iconSection: some View {
        Section {
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(32), spacing: Theme.Spacing.small), count: 8), spacing: Theme.Spacing.small) {
                if let favicon, let image = FaviconCache.shared.image(at: favicon) {
                    iconChoice(isSelected: shownFavicon != nil, label: "Project favicon", action: { draft.chooseFavicon() }) {
                        FaviconImage(image: image, size: 22)
                    }
                }
                ForEach(WorkspaceAppearance.symbols, id: \.self) { symbol in
                    let isSelected = shownFavicon == nil && draft.symbolName == symbol
                    iconChoice(isSelected: isSelected, label: symbol, action: { draft.chooseSymbol(symbol) }) {
                        Image(systemName: symbol)
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(isSelected ? Color(tone: draft.tone) : Color.secondary)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } header: {
            Text("Icon")
        } footer: {
            if !draft.directoryPath.isEmpty {
                note(faviconNote)
            }
        }
    }

    private func iconChoice<Content: View>(
        isSelected: Bool,
        label: String,
        action: @escaping () -> Void,
        @ViewBuilder content: () -> Content
    ) -> some View {
        Button(action: action) {
            content()
                .frame(width: 32, height: 32)
                .background {
                    RoundedRectangle(cornerRadius: Theme.Radius.small, style: .continuous)
                        .fill(Color(tone: draft.tone).opacity(isSelected ? 0.18 : 0))
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var colorSection: some View {
        Section("Color") {
            HStack(spacing: Theme.Spacing.small) {
                ForEach(WorkspaceAppearance.tones, id: \.self) { tone in
                    let isSelected = draft.tone == tone
                    Button {
                        draft.tone = tone
                    } label: {
                        Circle()
                            .fill(Color(tone: tone))
                            .frame(width: 18, height: 18)
                            .padding(3)
                            .overlay {
                                Circle().strokeBorder(Color(tone: tone), lineWidth: isSelected ? 2 : 0)
                            }
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(tone.rawValue.capitalized)
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                }
            }
        }
    }

    private var footer: some View {
        SheetFooter(
            errorMessage: saveError,
            quietNote: problems.first(where: Self.isMissingField)?.message,
            primaryTitle: isNew ? "Create Workspace" : "Save",
            isPrimaryEnabled: problems.isEmpty,
            onCancel: { dismiss() },
            onPrimary: save
        )
    }

    // MARK: Pieces

    /// The favicon the workspace will show, nil when it shows its symbol.
    private var shownFavicon: URL? {
        draft.prefersSymbol ? nil : favicon
    }

    /// Says where the favicon came from, or that there is none, so the grid starting on a
    /// symbol is never a mystery.
    private var faviconNote: String {
        guard let favicon else {
            return "No favicon found in this folder, so the workspace uses an icon."
        }
        let folder = WorkspaceDraft.normalize(draft.directoryPath)
        let relative = favicon.path.hasPrefix(folder + "/")
            ? String(favicon.path.dropFirst(folder.count + 1))
            : favicon.lastPathComponent
        return "The first choice is the project's favicon, \(relative)."
    }

    /// A folder that is wrong, as opposed to one not chosen yet, is called out in orange
    /// beside the field. A field that is still empty is not an error, so the footer
    /// describes it quietly instead.
    private var folderProblem: WorkspaceDraft.Problem? {
        problems.first { !Self.isMissingField($0) }
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .font(Theme.Typography.rowSubtitle)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private static func isMissingField(_ problem: WorkspaceDraft.Problem) -> Bool {
        problem == .missingName || problem == .missingFolder
    }

    // MARK: Actions

    private func lookUpFavicon() {
        let folder = WorkspaceDraft.normalize(draft.directoryPath)
        FaviconCache.shared.forget(folder)
        // Off the main thread: the folder may be one macOS asks permission for first.
        Task {
            let found = await FaviconCache.shared.lookUp(folder)
            // Only if the folder has not changed again while the lookup was out.
            if WorkspaceDraft.normalize(draft.directoryPath) == folder {
                favicon = found
                if let found { await FaviconCache.shared.loadImage(at: found) }
            }
        }
    }

    private func loadOtherFolders() {
        do {
            if case .edit(let workspace) = target {
                otherFolders = try store.otherFolders(excluding: workspace)
            } else {
                otherFolders = try store.otherFolders(excluding: nil)
            }
        } catch {
            saveError = "Existing workspaces could not be read, so a duplicate folder will not be caught: \(error.localizedDescription)"
        }
    }

    private func save() {
        do {
            switch target {
            case .new: try store.create(from: draft)
            case .edit(let workspace): try store.update(workspace, from: draft)
            }
            dismiss()
        } catch {
            saveError = error.localizedDescription
        }
    }
}
