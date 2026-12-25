import Foundation
import Observation

/// UI state for the agent workspace. File contents still belong to
/// `ChatModel`; this model only tracks what the workspace is looking at and
/// keeps one unsaved draft at a time.
@MainActor
@Observable
final class AgentWorkspaceModel {
    enum Section: String, CaseIterable, Identifiable, Hashable, Sendable {
        case files
        case changes
        case run

        var id: String { rawValue }
    }

    enum PendingAction: Equatable {
        case open(String)
        case close(String)
    }

    let chat: ChatModel

    var selectedPath: String?
    var draft = ""
    var openPaths: [String] = []
    var section: Section = .files
    var isPreviewPresented = false
    var previewPage = ""
    var pendingAction: PendingAction?
    var showsDiscardConfirmation = false
    /// The changed file whose lines are open.
    var expandedChange: String?

    /// The content the current draft started from. It lets the workspace tell
    /// a user edit apart from a file the agent changed underneath it.
    private var loadedContent = ""

    /// - Parameter change: file to open in the list of changes at once.
    init(chat: ChatModel, change: String? = nil) {
        self.chat = chat
        if let change {
            section = .changes
            expandedChange = change
        }
        if let entry = chat.miniAppProject?.entryHTML {
            selectedPath = entry.path
            openPaths = [entry.path]
            draft = entry.content
            loadedContent = entry.content
        }
    }

    var project: MiniAppProject? { chat.miniAppProject }
    var files: [MiniAppFile] { project?.files ?? [] }
    var changes: [AgentFileChange] { chat.agentLastChanges }
    var notice: ChatModel.AgentRunNotice? { chat.agentRunNotice }
    var isGenerating: Bool { chat.isGenerating }
    var entryPath: String? { project?.entryHTML?.path }

    var activities: [ToolActivity] {
        chat.messages.last(where: { $0.role == .assistant })?.toolActivities ?? []
    }

    var selectedFile: MiniAppFile? {
        guard let selectedPath, let project else { return nil }
        return project.file(named: selectedPath)
    }

    var isDirty: Bool {
        selectedFile != nil && draft != loadedContent
    }

    var canSave: Bool { isDirty }

    var hasChangesToShow: Bool {
        !changes.isEmpty || notice != nil
    }

    var canUndoAgentChanges: Bool {
        chat.agentUndo != nil && !hasPendingEdits && !isGenerating && !chat.isBusy
    }

    var hasPendingEdits: Bool { chat.agentPending != nil }
    var canDecide: Bool { chat.canDecideOnAgentEdits && !isDirty }

    // MARK: - Changes

    func toggleChange(_ path: String) {
        expandedChange = expandedChange == path ? nil : path
    }

    /// Empty for a turn that can no longer be taken back: only its counts are
    /// saved with the chat.
    func diff(of path: String) -> [AgentLineDiff.Line] {
        guard let result = chat.agentPending?.result ?? chat.agentUndo?.result,
            result.changedPaths.contains(path)
        else { return [] }
        return AgentLineDiff.lines(
            from: result.baseline[path] ?? "", to: result.changed[path] ?? "")
    }

    /// An unsaved draft must not be replaced behind the editor's back; the
    /// buttons are disabled for the same reason.
    func applyPending() {
        guard canDecide else { return }
        chat.applyPendingEdits()
    }

    func discardPending() {
        guard canDecide else { return }
        chat.discardPendingEdits()
    }

    func canDelete(_ path: String) -> Bool {
        chat.canDeleteMiniAppFile(path)
    }

    func delete(_ path: String) {
        chat.deleteMiniAppFile(path)
        syncProject()
    }

    // MARK: - Files

    /// Switching files with unsaved text asks first. The caller resolves the
    /// pending action through the save/discard methods below.
    func requestOpen(_ path: String) {
        guard path != selectedPath else { return }
        if isDirty {
            pendingAction = .open(path)
            showsDiscardConfirmation = true
        } else {
            open(path)
        }
    }

    func open(_ path: String) {
        guard let file = project?.file(named: path) else { return }
        selectedPath = path
        if !openPaths.contains(path) {
            openPaths.append(path)
        }
        draft = file.content
        loadedContent = file.content
    }

    func requestClose(_ path: String) {
        if path == selectedPath, isDirty {
            pendingAction = .close(path)
            showsDiscardConfirmation = true
        } else {
            closeNow(path)
        }
    }

    func closeNow(_ path: String) {
        let wasSelected = selectedPath == path
        openPaths.removeAll { $0 == path }

        guard wasSelected else { return }
        if let next = openPaths.last, project?.file(named: next) != nil {
            open(next)
        } else {
            selectedPath = nil
            draft = ""
            loadedContent = ""
        }
    }

    // MARK: - Draft

    func save() {
        guard let path = selectedPath, isDirty else { return }
        chat.updateMiniAppFile(path: path, content: draft)
        loadedContent = project?.file(named: path)?.content ?? draft
        draft = loadedContent
    }

    func revert() {
        guard let file = selectedFile else { return }
        draft = file.content
        loadedContent = file.content
    }

    // MARK: - Pending discard

    func saveAndResolvePending() {
        save()
        resolvePending()
    }

    func discardAndResolvePending() {
        revert()
        resolvePending()
    }

    func cancelPendingAction() {
        pendingAction = nil
        showsDiscardConfirmation = false
    }

    private func resolvePending() {
        let action = pendingAction
        pendingAction = nil
        showsDiscardConfirmation = false

        switch action {
        case .open(let path):
            open(path)
        case .close(let path):
            closeNow(path)
        case nil:
            break
        }
    }

    // MARK: - Project changes

    /// Keeps the open tabs and the editor draft consistent after an agent
    /// commit. An unsaved draft is never overwritten; a clean draft follows
    /// the new content.
    func syncProject() {
        guard project != nil else {
            selectedPath = nil
            openPaths = []
            draft = ""
            loadedContent = ""
            return
        }

        openPaths.removeAll { project?.file(named: $0) == nil }

        if let selectedPath, project?.file(named: selectedPath) == nil {
            self.selectedPath = nil
            draft = ""
            loadedContent = ""
        }

        if selectedPath == nil, let entry = project?.entryHTML {
            open(entry.path)
            return
        }

        if !isDirty, let file = selectedFile, file.content != loadedContent {
            draft = file.content
            loadedContent = file.content
        }
    }

    /// Restores the project from before the latest agent commit. A dirty
    /// editor blocks undo so the user's unsaved text cannot be overwritten
    /// silently; the header disables the button for the same reason.
    func undoAgentChanges() {
        guard !isDirty else { return }
        chat.undoAgentChanges()
    }

    // MARK: - Preview

    func showPreview() {
        guard project?.isRunnable == true else { return }
        previewPage = project?.page() ?? ""
        isPreviewPresented = true
    }
}
