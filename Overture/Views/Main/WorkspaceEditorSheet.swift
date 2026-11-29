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
        .onAppear(perform: loadOtherFolders)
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
            ServiceIconTile(symbolName: draft.symbolName, tone: draft.tone, size: 44)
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
        Section("Icon") {
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(32), spacing: Theme.Spacing.small), count: 8), spacing: Theme.Spacing.small) {
                ForEach(WorkspaceAppearance.symbols, id: \.self) { symbol in
                    let isSelected = draft.symbolName == symbol
                    Button {
                        draft.symbolName = symbol
                    } label: {
                        Image(systemName: symbol)
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(isSelected ? Color(tone: draft.tone) : Color.secondary)
                            .frame(width: 32, height: 32)
                            .background {
                                RoundedRectangle(cornerRadius: Theme.Radius.small, style: .continuous)
                                    .fill(Color(tone: draft.tone).opacity(isSelected ? 0.18 : 0))
                            }
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(symbol)
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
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

    /// Cancel on Escape, save on Return. The save button says why it is unavailable rather
    /// than only greying out.
    private var footer: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.small) {
            if let saveError {
                Label(saveError, systemImage: "xmark.octagon")
                    .font(Theme.Typography.rowSubtitle)
                    .foregroundStyle(Color(tone: .red))
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack {
                if let blocker = problems.first, problems.allSatisfy(Self.isMissingField) {
                    note(blocker.message)
                }

                Spacer()

                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)

                Button(isNew ? "Create Workspace" : "Save") { save() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(!problems.isEmpty)
            }
        }
        .padding(.horizontal, Theme.Spacing.section)
        .padding(.bottom, Theme.Spacing.large)
    }

    // MARK: Pieces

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
