import SwiftUI

/// Mobile workspace for checking an agent's project. Compact devices get a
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

    init(model: ChatModel) {
        _workspace = State(initialValue: AgentWorkspaceModel(chat: model))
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
        .miniAppPreview(isPresented: previewBinding, page: workspace.previewPage)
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
            header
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
        Picker(
            "",
            selection: Binding(
                get: { workspace.section },
                set: { section in
                    workspace.section = section
                    compactPath = nil
                })
        ) {
            Text(String(localized: "Файлы")).tag(AgentWorkspaceModel.Section.files)
            Text(String(localized: "Изменения")).tag(AgentWorkspaceModel.Section.changes)
            Text(String(localized: "Выполнение")).tag(AgentWorkspaceModel.Section.run)
        }
        .pickerStyle(.segmented)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(LAMColor.surface)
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
                })
        case .changes:
            AgentChangesView(
                changes: workspace.changes,
                notice: workspace.notice,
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
            header
            LAMDivider()

            NavigationSplitView {
                AgentFileTreeView(
                    files: workspace.files,
                    selectedPath: workspace.selectedPath,
                    dirtyPath: workspace.isDirty ? workspace.selectedPath : nil,
                    onOpen: workspace.requestOpen)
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
            Picker(
                "",
                selection: Binding(
                    get: { detailSection },
                    set: { detailSection = $0 })
            ) {
                Text(String(localized: "Изменения"))
                    .tag(AgentWorkspaceModel.Section.changes)
                Text(String(localized: "Выполнение"))
                    .tag(AgentWorkspaceModel.Section.run)
            }
            .pickerStyle(.segmented)
            .padding(10)
            .background(LAMColor.surface)

            LAMDivider()

            switch detailSection {
            case .changes:
                AgentChangesView(
                    changes: workspace.changes,
                    notice: workspace.notice,
                    onOpen: workspace.requestOpen)
            case .run, .files:
                AgentRunLogView(
                    activities: workspace.activities,
                    isRunning: workspace.isGenerating)
            }
        }
        .background(LAMColor.background)
    }

    // MARK: - Header

    private var header: some View {
        HStack(spacing: 9) {
            ZStack {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(LAMColor.signal.opacity(0.14))

                Image(systemName: "sparkles")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(LAMColor.signal)
            }
            .frame(width: 30, height: 30)

            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 5) {
                    Text(String(localized: "Мини-приложение"))
                        .font(LAMFont.label(12))
                        .foregroundStyle(LAMColor.textPrimary)
                        .lineLimit(1)

                    Text(String(localized: "Агент"))
                        .font(LAMFont.micro(8))
                        .tracking(0.35)
                        .foregroundStyle(LAMColor.accent)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(Capsule().fill(LAMColor.accent.opacity(0.12)))
                }

                Text(verbatim: workspace.project?.summary ?? "")
                    .font(LAMFont.mono(8.5))
                    .foregroundStyle(LAMColor.textTertiary)
                    .lineLimit(1)
            }

            Spacer(minLength: 6)

            if workspace.canUndoAgentChanges {
                Button {
                    workspace.undoAgentChanges()
                    openChanges()
                } label: {
                    Image(systemName: "arrow.uturn.backward")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(LAMColor.textSecondary)
                        .frame(width: 30, height: 30)
                        .background(
                            Capsule().fill(LAMColor.surfaceMuted.opacity(0.7)))
                        .overlay(
                            Capsule().strokeBorder(
                                LAMColor.border, lineWidth: 0.75))
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .disabled(workspace.isDirty)
                .opacity(workspace.isDirty ? 0.4 : 1)
                .accessibilityLabel(
                    String(localized: "Отменить правки агента"))
            }

            if workspace.hasChangesToShow {
                Button {
                    openChanges()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "plus.forwardslash.minus")
                            .font(.system(size: 10, weight: .medium))

                        if !workspace.changes.isEmpty {
                            Text(verbatim: "\(workspace.changes.count)")
                                .font(LAMFont.micro(9))
                                .monospacedDigit()
                        }
                    }
                    .foregroundStyle(LAMColor.textSecondary)
                    .frame(height: 30)
                    .padding(.horizontal, 8)
                    .background(
                        Capsule().fill(LAMColor.surfaceMuted.opacity(0.7)))
                    .overlay(
                        Capsule().strokeBorder(LAMColor.border, lineWidth: 0.75))
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(String(localized: "Изменения"))
            }

            Button {
                workspace.showPreview()
            } label: {
                Image(systemName: "play.fill")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(LAMColor.onSignal)
                    .frame(width: 30, height: 30)
                    .background(Circle().fill(LAMColor.signal))
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .disabled(workspace.project?.isRunnable != true)
            .opacity(workspace.project?.isRunnable == true ? 1 : 0.4)
            .accessibilityLabel(String(localized: "Запустить мини-приложение"))

            Button(String(localized: "Готово")) {
                if workspace.isDirty {
                    pendingDismiss = true
                } else {
                    dismiss()
                }
            }
            .font(LAMFont.label(11))
            .foregroundStyle(LAMColor.textSecondary)
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(LAMColor.surface)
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
