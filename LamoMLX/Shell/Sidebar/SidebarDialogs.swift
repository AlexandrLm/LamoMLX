import SwiftUI

/// Renaming and deleting one object of the sidebar. The text being typed lives
/// here, so a keystroke does not rebuild the list behind the dialog.
struct SidebarDialogs<Item: Identifiable>: ViewModifier {
    struct Texts {
        let rename: String
        let delete: String
        let deleteMessage: (String) -> String
    }

    @Binding var renaming: Item?
    @Binding var deleting: Item?
    let texts: Texts
    let title: (Item) -> String
    let onRename: (Item.ID, String) -> Void
    let onDelete: (Item.ID) -> Void

    @State private var name = ""

    func body(content: Content) -> some View {
        content
            .confirmationDialog(
                texts.delete,
                isPresented: isPresent($deleting),
                titleVisibility: .visible,
                presenting: deleting
            ) { item in
                Button(String(localized: "Удалить"), role: .destructive) { onDelete(item.id) }
                Button(String(localized: "Отмена"), role: .cancel) {}
            } message: { item in
                Text(texts.deleteMessage(title(item)))
            }
            .alert(texts.rename, isPresented: isPresent($renaming), presenting: renaming) { item in
                TextField(String(localized: "Название"), text: $name)
                Button(String(localized: "Сохранить")) { onRename(item.id, name) }
                Button(String(localized: "Отмена"), role: .cancel) {}
            }
            .onChange(of: renaming?.id) {
                if let renaming { name = title(renaming) }
            }
    }

    private func isPresent(_ item: Binding<Item?>) -> Binding<Bool> {
        Binding(
            get: { item.wrappedValue != nil },
            set: { if !$0 { item.wrappedValue = nil } })
    }
}
