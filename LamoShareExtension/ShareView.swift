import SwiftUI

struct ShareView: View {
    @Bindable var model: ShareModel

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Блокнот", selection: $model.selection) {
                        Label("Новый блокнот", systemImage: "plus").tag(UUID?.none)
                        ForEach(model.notebooks) { notebook in
                            Text(notebook.title).tag(UUID?.some(notebook.id))
                        }
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                } header: {
                    Text("Куда добавить")
                } footer: {
                    switch model.phase {
                    case .choosing:
                        Text("Источник обработается, когда вы откроете lam. Он останется на этом устройстве.")
                    case .copying:
                        ProgressView().frame(maxWidth: .infinity)
                    case .failed(let message):
                        Text(message).foregroundStyle(.red)
                    }
                }
            }
            .formStyle(.grouped)
            .navigationTitle("Добавить в lam")
            #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Отмена", action: model.cancel)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Добавить", action: model.add)
                        .disabled(model.phase == .copying)
                }
            }
        }
    }
}
