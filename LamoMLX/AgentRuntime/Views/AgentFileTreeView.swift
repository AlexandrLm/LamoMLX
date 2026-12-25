import SwiftUI

/// A compact project tree built from file paths. Entry HTML sorts first at
/// every level, folders come before files, and the current draft is marked
/// with a dot.
struct AgentFileTreeView: View {
    let files: [MiniAppFile]
    let selectedPath: String?
    let dirtyPath: String?
    let onOpen: (String) -> Void
    var canDelete: (String) -> Bool = { _ in false }
    var onDelete: (String) -> Void = { _ in }

    @State private var pendingDeletion: String?
    @State private var collapsed: Set<String> = []

    private var roots: [AgentTreeNode] {
        AgentTreeNode.build(from: files)
    }

    var body: some View {
        VStack(spacing: 0) {
            AgentSectionHeader(
                title: String(localized: "Файлы"),
                count: files.isEmpty ? nil : files.count)
                .padding(.horizontal, 12)
                .padding(.top, 10)
                .padding(.bottom, 6)

            if files.isEmpty {
                EmptyStateCard(
                    icon: "folder",
                    title: String(localized: "Проект пуст"),
                    message: String(localized: "Попросите агента создать мини-приложение."),
                    size: .compact)
                    .frame(maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        ForEach(roots) { node in
                            AgentTreeRow(
                                node: node,
                                depth: 0,
                                selectedPath: selectedPath,
                                dirtyPath: dirtyPath,
                                collapsed: $collapsed,
                                onOpen: onOpen,
                                canDelete: canDelete,
                                onDelete: { pendingDeletion = $0 })
                        }
                    }
                    .padding(.horizontal, 8)
                    .padding(.bottom, 12)
                }
            }
        }
        .background(LAMColor.background)
        .confirmationDialog(
            String(localized: "Удалить файл «\(pendingDeletion ?? "")»?"),
            isPresented: Binding(
                get: { pendingDeletion != nil }, set: { if !$0 { pendingDeletion = nil } }),
            titleVisibility: .visible
        ) {
            Button(String(localized: "Удалить"), role: .destructive) {
                pendingDeletion.map(onDelete)
            }
            Button(String(localized: "Отмена"), role: .cancel) {}
        }
    }
}

// MARK: - Tree

private struct AgentTreeNode: Identifiable {
    let id: String
    let name: String
    let path: String?
    let kind: MiniAppFile.Kind?
    let isEntry: Bool
    let children: [AgentTreeNode]

    var isDirectory: Bool { path == nil }

    static func build(from files: [MiniAppFile]) -> [AgentTreeNode] {
        let entryPath =
            files.first(where: { $0.path.lowercased() == "index.html" })?.path
            ?? files.first(where: { $0.path.lowercased().hasSuffix("/index.html") })?.path
            ?? files.first(where: { $0.kind == .html })?.path

        var roots: [String: MutableNode] = [:]
        for file in files {
            let components = file.path.split(separator: "/").map(String.init)
            insert(
                components[...],
                prefix: "",
                into: &roots,
                path: file.path,
                kind: file.kind,
                isEntry: file.path == entryPath)
        }
        return convert(roots)
    }

    private static func insert(
        _ components: ArraySlice<String>,
        prefix: String,
        into nodes: inout [String: MutableNode],
        path: String,
        kind: MiniAppFile.Kind,
        isEntry: Bool
    ) {
        guard let name = components.first else { return }
        let fullPath = prefix.isEmpty ? name : "\(prefix)/\(name)"
        var node =
            nodes[name]
            ?? MutableNode(id: "dir:\(fullPath)", name: name)
        let rest = components.dropFirst()

        if rest.isEmpty {
            node.path = path
            node.kind = kind
            node.isEntry = isEntry
        } else {
            insert(
                rest,
                prefix: fullPath,
                into: &node.children,
                path: path,
                kind: kind,
                isEntry: isEntry)
        }
        nodes[name] = node
    }

    private static func convert(_ nodes: [String: MutableNode]) -> [AgentTreeNode] {
        nodes.values
            .map { node in
                AgentTreeNode(
                    id: node.path ?? node.id,
                    name: node.name,
                    path: node.path,
                    kind: node.kind,
                    isEntry: node.isEntry,
                    children: convert(node.children))
            }
            .sorted { lhs, rhs in
                if lhs.isEntry != rhs.isEntry { return lhs.isEntry }
                if lhs.isDirectory != rhs.isDirectory { return lhs.isDirectory }
                return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
            }
    }
}

private struct MutableNode {
    let id: String
    let name: String
    var path: String?
    var kind: MiniAppFile.Kind?
    var isEntry = false
    var children: [String: MutableNode] = [:]
}

// MARK: - Row

private struct AgentTreeRow: View {
    let node: AgentTreeNode
    let depth: Int
    let selectedPath: String?
    let dirtyPath: String?
    @Binding var collapsed: Set<String>
    let onOpen: (String) -> Void
    let canDelete: (String) -> Bool
    let onDelete: (String) -> Void

    private static var verticalPadding: CGFloat {
        #if os(iOS)
            13
        #else
            6
        #endif
    }

    private var isSelected: Bool {
        node.path != nil && node.path == selectedPath
    }

    private var isDirty: Bool {
        node.path != nil && node.path == dirtyPath
    }

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: LAMRadius.chip, style: .continuous)
    }

    var body: some View {
        if node.isDirectory {
            Button {
                if collapsed.contains(node.id) {
                    collapsed.remove(node.id)
                } else {
                    collapsed.insert(node.id)
                }
            } label: {
                row
            }
            .buttonStyle(.plain)

            if !collapsed.contains(node.id) {
                ForEach(node.children) { child in
                    AgentTreeRow(
                        node: child,
                        depth: depth + 1,
                        selectedPath: selectedPath,
                        dirtyPath: dirtyPath,
                        collapsed: $collapsed,
                        onOpen: onOpen,
                        canDelete: canDelete,
                        onDelete: onDelete)
                }
            }
        } else if let path = node.path {
            Button {
                onOpen(path)
            } label: {
                row
            }
            .buttonStyle(.plain)
            .contextMenu {
                Button(
                    String(localized: "Удалить файл"), systemImage: "trash", role: .destructive
                ) {
                    onDelete(path)
                }
                .disabled(!canDelete(path))
            }
        }
    }

    private var row: some View {
        HStack(spacing: 6) {
            if node.isDirectory {
                LAMDisclosureIndicator(isExpanded: !collapsed.contains(node.id))
                    .frame(width: 8)

                Image(systemName: collapsed.contains(node.id) ? "folder" : "folder.fill")
                    .font(LAMFont.icon(.small))
                    .foregroundStyle(LAMColor.textSecondary)
                    .frame(width: 10)
            } else {
                Image(systemName: fileSymbol)
                    .font(LAMFont.icon(.small))
                    .foregroundStyle(
                        isSelected ? LAMColor.accent : LAMColor.textSecondary)
                    .frame(width: 10)
            }

            Text(node.name)
                .font(LAMFont.caption)
                .foregroundStyle(
                    isSelected ? LAMColor.textPrimary : LAMColor.textSecondary)
                .lineLimit(1)
                .truncationMode(.middle)

            if node.isEntry {
                entryBadge
            }

            Spacer(minLength: 4)

            if isDirty {
                Circle()
                    .fill(LAMColor.accent)
                    .frame(width: 5, height: 5)
                    .accessibilityLabel(String(localized: "Несохранённые изменения"))
            }
        }
        .padding(.leading, CGFloat(depth) * 14 + 7)
        .padding(.trailing, 8)
        .padding(.vertical, Self.verticalPadding)
        .background(
            shape
                .fill(isSelected ? LAMColor.surface : Color.clear)
                .overlay(
                    shape.strokeBorder(
                        isSelected ? LAMColor.borderStrong : Color.clear,
                        lineWidth: LAMStroke.hairline)
                )
        )
        .contentShape(shape)
    }

    /// The entry document is the one thing that can be launched, so it gets
    /// the signal dot instead of a folder-style glyph.
    private var entryBadge: some View {
        Image(systemName: "play.fill")
            .font(LAMFont.icon(.tiny, .bold))
            .foregroundStyle(LAMColor.onSignal)
            .frame(width: 13, height: 13)
            .background(Circle().fill(LAMColor.signal))
            .accessibilityHidden(true)
    }

    private var fileSymbol: String {
        switch node.kind {
        case .html: return "doc.text"
        case .css: return "paintbrush"
        case .script: return "curlybraces"
        case .other, nil: return "doc"
        }
    }
}
