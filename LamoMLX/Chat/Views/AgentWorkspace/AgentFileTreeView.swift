import SwiftUI

/// A compact project tree built from file paths. Entry HTML sorts first at
/// every level, folders come before files, and the current draft is marked
/// with a dot.
struct AgentFileTreeView: View {
    let files: [MiniAppFile]
    let selectedPath: String?
    let dirtyPath: String?
    let onOpen: (String) -> Void

    @State private var collapsed: Set<String> = []

    private var roots: [AgentTreeNode] {
        AgentTreeNode.build(from: files)
    }

    var body: some View {
        Group {
            if files.isEmpty {
                emptyState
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
                                onOpen: onOpen)
                        }
                    }
                    .padding(10)
                }
            }
        }
        .background(LAMColor.background)
    }

    private var emptyState: some View {
        VStack(spacing: 10) {
            Image(systemName: "folder")
                .font(.system(size: 28, weight: .light))
                .foregroundStyle(LAMColor.textTertiary)

            Text(String(localized: "Проект пуст"))
                .font(LAMFont.label(12))
                .foregroundStyle(LAMColor.textSecondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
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

    private var isSelected: Bool {
        node.path != nil && node.path == selectedPath
    }

    private var isDirty: Bool {
        node.path != nil && node.path == dirtyPath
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
                        onOpen: onOpen)
                }
            }
        } else if let path = node.path {
            Button {
                onOpen(path)
            } label: {
                row
            }
            .buttonStyle(.plain)
        }
    }

    private var row: some View {
        HStack(spacing: 6) {
            if node.isDirectory {
                Image(systemName: "chevron.right")
                    .font(.system(size: 8, weight: .bold))
                    .foregroundStyle(LAMColor.textTertiary)
                    .rotationEffect(
                        .degrees(collapsed.contains(node.id) ? 0 : 90))
                    .frame(width: 9)

                Image(systemName: "folder")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(LAMColor.textSecondary)
            } else {
                Image(systemName: fileSymbol)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(
                        isSelected ? LAMColor.accent : LAMColor.textSecondary)
                    .frame(width: 9)
            }

            Text(node.name)
                .font(LAMFont.mono(10.5))
                .foregroundStyle(
                    isSelected ? LAMColor.textPrimary : LAMColor.textSecondary)
                .lineLimit(1)
                .truncationMode(.middle)

            if node.isEntry {
                Image(systemName: "play.circle.fill")
                    .font(.system(size: 9))
                    .foregroundStyle(LAMColor.accent)
            }

            Spacer(minLength: 4)

            if isDirty {
                Circle()
                    .fill(LAMColor.accent)
                    .frame(width: 5, height: 5)
                    .accessibilityLabel(String(localized: "Несохранённые изменения"))
            }
        }
        .padding(.leading, CGFloat(depth) * 12 + 6)
        .padding(.trailing, 7)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(isSelected ? LAMColor.surfaceMuted : Color.clear)
        )
        .contentShape(Rectangle())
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
