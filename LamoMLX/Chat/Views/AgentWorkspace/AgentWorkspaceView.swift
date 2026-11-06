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
        HStack(spacing: 8) {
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
            .labelsHidden()

            if workspace.isGenerating {
                LAMActivityDots(dotCount: 3, diameter: 2.5, spacing: 2.5)
                    .transition(.opacity)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(LAMColor.surface)
        .animation(.easeInOut(duration: 0.2), value: workspace.isGenerating)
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
            HStack(spacing: 8) {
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
                .labelsHidden()

                if workspace.isGenerating {
                    LAMActivityDots(dotCount: 3, diameter: 2.5, spacing: 2.5)
                        .transition(.opacity)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 9)
            .background(LAMColor.surface)
            .animation(.easeInOut(duration: 0.2), value: workspace.isGenerating)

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
            headerMark

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(String(localized: "Мини-приложение"))
                        .font(LAMFont.label(12.5))
                        .foregroundStyle(LAMColor.textPrimary)
                        .lineLimit(1)

                    LAMTag(text: String(localized: "Агент"))
                }

                LAMStatusCaption(
                    text: statusText,
                    isActive: workspace.isGenerating)
            }

            Spacer(minLength: 8)

            if workspace.canUndoAgentChanges {
                undoButton
            }

            if workspace.hasChangesToShow {
                changesButton
            }

            previewControl
            doneButton
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(LAMColor.surface)
    }

    private var headerMark: some View {
        ZStack {
            RoundedRectangle(cornerRadius: LAMRadius.chip, style: .continuous)
                .fill(LAMColor.signal.opacity(0.16))

            RoundedRectangle(cornerRadius: LAMRadius.chip, style: .continuous)
                .strokeBorder(LAMColor.accent.opacity(0.28), lineWidth: 0.75)

            Image(systemName: "sparkles")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(LAMColor.accent)
        }
        .frame(width: 30, height: 30)
    }

    private var statusText: String {
        if workspace.isGenerating {
            return String(localized: "выполняется")
        }
        if let summary = workspace.project?.summary, !summary.isEmpty {
            return summary
        }
        return String(localized: "Проект пуст")
    }

    private var showsConflicts: Bool {
        if let notice = workspace.notice, case .conflicts(let paths) = notice {
            return !paths.isEmpty
        }
        return false
    }

    private var undoButton: some View {
        Button {
            workspace.undoAgentChanges()
            openChanges()
        } label: {
            Image(systemName: "arrow.uturn.backward")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(LAMColor.textSecondary)
                .frame(width: 30, height: 30)
                .background(Capsule().fill(LAMColor.surfaceMuted.opacity(0.7)))
                .overlay(Capsule().strokeBorder(LAMColor.border, lineWidth: 0.75))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(workspace.isDirty)
        .opacity(workspace.isDirty ? 0.4 : 1)
        .help(String(localized: "Отменить правки агента"))
        .accessibilityLabel(String(localized: "Отменить правки агента"))
    }

    private var changesButton: some View {
        Button {
            openChanges()
        } label: {
            HStack(spacing: 4) {
                Image(systemName: showsConflicts ? "exclamationmark.triangle" : "plus.forwardslash.minus")
                    .font(.system(size: 10, weight: .medium))

                if !workspace.changes.isEmpty {
                    Text(verbatim: "\(workspace.changes.count)")
                        .font(LAMFont.micro(9))
                        .monospacedDigit()
                }
            }
            .foregroundStyle(showsConflicts ? LAMColor.warning : LAMColor.textSecondary)
            .frame(height: 30)
            .padding(.horizontal, 8)
            .background(Capsule().fill(LAMColor.surfaceMuted.opacity(0.7)))
            .overlay(Capsule().strokeBorder(LAMColor.border, lineWidth: 0.75))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help(String(localized: "Изменения"))
        .accessibilityLabel(String(localized: "Изменения"))
    }

    private var previewControl: some View {
        ViewThatFits(in: .horizontal) {
            Button {
                workspace.showPreview()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "play.fill")
                        .font(.system(size: 8, weight: .bold))

                    Text(String(localized: "Запустить"))
                        .font(LAMFont.micro(9.5))
                }
                .foregroundStyle(LAMColor.onSignal)
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(Capsule().fill(LAMColor.signal))
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(String(localized: "Запустить мини-приложение"))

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
            .accessibilityLabel(String(localized: "Запустить мини-приложение"))
        }
        .disabled(workspace.project?.isRunnable != true)
        .opacity(workspace.project?.isRunnable == true ? 1 : 0.4)
    }

    private var doneButton: some View {
        Button(String(localized: "Готово")) {
            if workspace.isDirty {
                pendingDismiss = true
            } else {
                dismiss()
            }
        }
        .buttonStyle(LAMSecondaryButtonStyle(compact: true))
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
