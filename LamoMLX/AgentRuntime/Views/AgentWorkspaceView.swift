import SwiftUI

/// Workspace sheet for checking an agent's project. Compact devices get a
/// tree plus editor and two inspector tabs; regular widths get a three-column
/// split view. The live project still belongs to `ChatModel`.
struct AgentWorkspaceView: View {
    @Environment(\.dismiss) private var dismiss
    #if os(iOS)
        @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    #endif

    @State private var workspace: AgentWorkspaceModel
    @State private var compactPath: String?
    @State private var detailSection: AgentWorkspaceModel.Section = .changes
    /// The Done button can ask to keep a draft even though the sheet's own
    /// swipe dismissal is already blocked.
    @State private var pendingDismiss = false

    /// - Parameter change: file whose changed lines are open from the start.
    init(model: ChatModel, change: String? = nil) {
        _workspace = State(initialValue: AgentWorkspaceModel(chat: model, change: change))
    }

    private var isRegular: Bool {
        #if os(macOS)
            true
        #else
            horizontalSizeClass == .regular
        #endif
    }

    var body: some View {
        Group {
            if isRegular {
                regularLayout
            } else {
                compactLayout
            }
        }
        .background(LAMColor.background)
        .miniAppPreview(
            isPresented: previewBinding, page: workspace.previewPage,
            onFix: workspace.chat.canAskToFix && !workspace.isDirty
                ? { error in
                    workspace.chat.askToFix(error)
                    dismiss()
                } : nil)
        .interactiveDismissDisabled(workspace.isDirty)
        .alert(
            String(localized: "Несохранённые изменения"),
            isPresented: discardBinding
        ) {
            Button(String(localized: "Сохранить")) {
                if pendingDismiss {
                    workspace.save()
                    pendingDismiss = false
                    dismiss()
                } else {
                    workspace.saveAndResolvePending()
                }
            }

            Button(String(localized: "Не сохранять"), role: .destructive) {
                if pendingDismiss {
                    workspace.revert()
                    pendingDismiss = false
                    dismiss()
                } else {
                    workspace.discardAndResolvePending()
                }
            }

            Button(String(localized: "Отмена"), role: .cancel) {
                if pendingDismiss {
                    pendingDismiss = false
                } else {
                    workspace.cancelPendingAction()
                }
            }
        } message: {
            Text(String(localized: "Сохранить изменения перед продолжением?"))
        }
        .onChange(of: workspace.project) { _, _ in
            workspace.syncProject()
        }
        .onChange(of: workspace.selectedPath) { _, path in
            if compactPath != nil {
                compactPath = path
            }
        }
        #if os(macOS)
            .frame(minWidth: 900, minHeight: 600)
        #endif
    }

    // MARK: - Compact

    private var compactLayout: some View {
        VStack(spacing: 0) {
            // Over an open file the tabs are gone, and the button is the way back.
            header(showsChangesButton: compactPath != nil)
            LAMDivider()

            if compactPath != nil, workspace.selectedFile != nil {
                AgentCodeEditorView(
                    workspace: workspace,
                    showsBackButton: true,
                    onBack: { compactPath = nil },
                    onPreview: { workspace.showPreview() },
                    onClose: closeTab)
            } else {
                sectionPicker
                LAMDivider()
                compactContent
            }
        }
    }

    private var sectionPicker: some View {
        HStack(spacing: 8) {
            LAMSegments(
                items: [
                    .init(value: .files, title: String(localized: "Файлы")),
                    .init(value: .changes, title: String(localized: "Изменения")),
                    .init(value: .run, title: String(localized: "Выполнение")),
                ],
                selection: workspace.section
            ) { section in
                workspace.section = section
                compactPath = nil
            }

            if workspace.isGenerating {
                LAMActivityDots(dotCount: 3, diameter: 2.5, spacing: 2.5)
                    .transition(.opacity)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(LAMColor.background)
        .lamAnimation(LAMMotion.fade, value: workspace.isGenerating)
    }

    @ViewBuilder
    private var compactContent: some View {
        switch workspace.section {
        case .files:
            AgentFileTreeView(
                files: workspace.files,
                selectedPath: workspace.selectedPath,
                dirtyPath: workspace.isDirty ? workspace.selectedPath : nil,
                onOpen: { path in
                    workspace.requestOpen(path)
                    if !workspace.showsDiscardConfirmation {
                        compactPath = path
                    }
                },
                canDelete: workspace.canDelete,
                onDelete: workspace.delete)
        case .changes:
            AgentChangesView(
                workspace: workspace,
                onOpen: { path in
                    workspace.requestOpen(path)
                    if !workspace.showsDiscardConfirmation {
                        compactPath = path
                    }
                })
        case .run:
            AgentRunLogView(
                activities: workspace.activities,
                isRunning: workspace.isGenerating)
        }
    }

    // MARK: - Regular

    private var regularLayout: some View {
        VStack(spacing: 0) {
            header(showsChangesButton: true)
            LAMDivider()

            NavigationSplitView {
                AgentFileTreeView(
                    files: workspace.files,
                    selectedPath: workspace.selectedPath,
                    dirtyPath: workspace.isDirty ? workspace.selectedPath : nil,
                    onOpen: workspace.requestOpen,
                    canDelete: workspace.canDelete,
                    onDelete: workspace.delete)
                    .navigationSplitViewColumnWidth(
                        min: 190, ideal: 230, max: 320)
            } content: {
                AgentCodeEditorView(
                    workspace: workspace,
                    onPreview: { workspace.showPreview() },
                    onClose: closeTab)
                    .navigationSplitViewColumnWidth(
                        min: 380, ideal: 560)
            } detail: {
                inspector
                    .navigationSplitViewColumnWidth(
                        min: 260, ideal: 300, max: 380)
            }
            .navigationSplitViewStyle(.balanced)
        }
    }

    private var inspector: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                LAMSegments(
                    items: [
                        .init(value: .changes, title: String(localized: "Изменения")),
                        .init(value: .run, title: String(localized: "Выполнение")),
                    ],
                    selection: detailSection
                ) { detailSection = $0 }

                if workspace.isGenerating {
                    LAMActivityDots(dotCount: 3, diameter: 2.5, spacing: 2.5)
                        .transition(.opacity)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 10)
            .background(LAMColor.background)
            .lamAnimation(LAMMotion.fade, value: workspace.isGenerating)

            LAMDivider()

            switch detailSection {
            case .changes:
                AgentChangesView(workspace: workspace, onOpen: workspace.requestOpen)
            case .run, .files:
                AgentRunLogView(
                    activities: workspace.activities,
                    isRunning: workspace.isGenerating)
            }
        }
        .background(LAMColor.background)
    }

    // MARK: - Header

    private func header(showsChangesButton: Bool) -> some View {
        AgentWorkspaceHeader(
            workspace: workspace,
            showsChangesButton: showsChangesButton,
            onOpenChanges: openChanges,
            onDone: handleDone)
    }

    private func handleDone() {
        if workspace.isDirty {
            pendingDismiss = true
        } else {
            dismiss()
        }
    }


    // MARK: - Actions

    private func openChanges() {
        workspace.section = .changes
        detailSection = .changes
        compactPath = nil
    }

    private func closeTab(_ path: String) {
        workspace.requestClose(path)
        if !workspace.showsDiscardConfirmation {
            compactPath = workspace.selectedPath
        }
    }

    // MARK: - Bindings

    private var previewBinding: Binding<Bool> {
        Binding(
            get: { workspace.isPreviewPresented },
            set: { workspace.isPreviewPresented = $0 })
    }

    private var discardBinding: Binding<Bool> {
        Binding(
            get: { pendingDismiss || workspace.showsDiscardConfirmation },
            set: { isPresented in
                guard !isPresented else { return }
                if pendingDismiss {
                    pendingDismiss = false
                } else {
                    workspace.cancelPendingAction()
                }
            })
    }
}
