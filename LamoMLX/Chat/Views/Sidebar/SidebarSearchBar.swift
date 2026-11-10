import SwiftUI

/// Collapsible search control pinned to the bottom of the sidebar.
struct SidebarSearchBar: View {
    @Binding var query: String
    @Binding var isSearching: Bool
    @FocusState.Binding var isSearchFocused: Bool

    var body: some View {
        GlassGroup(spacing: 8) {
            Group {
                if isSearching {
                    searchField
                        .transition(.opacity)
                } else {
                    Button {
                        withAnimation(.snappy(duration: 0.28)) { isSearching = true }
                    } label: {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 17, weight: .regular))
                            .foregroundStyle(LAMColor.textPrimary)
                            .frame(width: 50, height: 50)
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .transition(.opacity)
                    .accessibilityLabel(String(localized: "Поиск по чатам"))
                }
            }
            .frame(height: 50)
            .frame(maxWidth: isSearching ? .infinity : 50)
            .floatingGlass(in: Capsule(), interactive: !isSearching)
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
        .padding(.horizontal, 16)
        .padding(.top, 6)
        .padding(.bottom, 10)
        .animation(.snappy(duration: 0.28), value: isSearching)
        .onChange(of: isSearching) { _, searching in
            if searching { isSearchFocused = true }
        }
        .onChange(of: isSearchFocused) { _, focused in
            // Фокус ушёл, а запроса нет: сворачиваем обратно в кнопку.
            if !focused, query.isEmpty, isSearching {
                withAnimation(.snappy(duration: 0.28)) { isSearching = false }
            }
        }
    }

    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(isSearchFocused ? LAMColor.accent : LAMColor.textTertiary)

            TextField(
                "Поиск по чатам",
                text: $query,
                prompt: Text("Поиск по чатам").foregroundStyle(LAMColor.textTertiary)
            )
            .textFieldStyle(.plain)
            .font(LAMFont.body(15))
            .foregroundStyle(LAMColor.textPrimary)
            .tint(LAMColor.accent)
            .focused($isSearchFocused)
            .autocorrectionDisabled()
            .submitLabel(.search)
            .onSubmit { isSearchFocused = false }

            Button {
                query = ""
                isSearchFocused = false
                withAnimation(.snappy(duration: 0.28)) { isSearching = false }
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 17, weight: .regular))
                    .foregroundStyle(LAMColor.textTertiary)
                    .frame(width: 30, height: 30)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(String(localized: "Закрыть поиск"))
        }
        .padding(.leading, 16)
        .padding(.trailing, 10)
    }
}
