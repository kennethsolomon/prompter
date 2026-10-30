import SwiftUI
import UniformTypeIdentifiers

struct ScriptsView: View {
    @Bindable var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var isImporting = false
    @State private var editing: Script?

    var body: some View {
        NavigationStack {
            List {
                if model.scripts.isEmpty {
                    ContentUnavailableView("No scripts yet", systemImage: "text.alignleft", description: Text("Create one, paste from the clipboard, or import a .txt file."))
                }
                ForEach(model.scripts) { script in
                    row(for: script)
                }
                .onDelete { offsets in
                    let ids = offsets.map { model.scripts[$0].id }
                    for id in ids { model.deleteScript(id: id) }
                }
            }
            .navigationTitle("Scripts")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Done") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button("New script", systemImage: "square.and.pencil") { newScript(body: "") }
                        Button("New from clipboard", systemImage: "doc.on.clipboard") {
                            newScript(body: UIPasteboard.general.string ?? "")
                        }
                        Button("Import .txt file", systemImage: "square.and.arrow.down") { isImporting = true }
                    } label: {
                        Label("Add", systemImage: "plus")
                    }
                }
            }
            .fileImporter(isPresented: $isImporting, allowedContentTypes: [.plainText]) { result in
                switch result {
                case let .success(url): model.importText(from: url)
                case let .failure(error):
                    model.banner = Banner(kind: .error, message: "The file picker failed. (\(error.localizedDescription))")
                }
            }
            .navigationDestination(item: $editing) { script in
                ScriptEditorView(model: model, script: script)
            }
        }
    }

    private func row(for script: Script) -> some View {
        HStack {
            Button {
                model.selectScript(script.id)
                dismiss()
            } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text(script.displayTitle).font(.body.weight(.medium))
                    Text("\(script.body.split(whereSeparator: \.isWhitespace).count) words")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            .buttonStyle(.plain)
            Spacer()
            if model.selectedScript?.id == script.id {
                Image(systemName: "checkmark").foregroundStyle(.tint)
            }
            Button("Edit", systemImage: "pencil") { editing = script }
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
        }
    }

    private func newScript(body: String) {
        if let script = model.createScript(title: "", body: body) {
            model.selectScript(script.id)
            editing = script
        }
    }
}

struct ScriptEditorView: View {
    let model: AppModel
    let script: Script
    @State private var title: String
    @State private var bodyText: String

    init(model: AppModel, script: Script) {
        self.model = model
        self.script = script
        _title = State(initialValue: script.title)
        _bodyText = State(initialValue: script.body)
    }

    var body: some View {
        Form {
            Section("Title") {
                TextField("Optional, defaults to the first line", text: $title)
            }
            Section("Script") {
                TextEditor(text: $bodyText)
                    .frame(minHeight: 320)
            }
        }
        .navigationTitle(script.displayTitle)
        .navigationBarTitleDisplayMode(.inline)
        .onDisappear { model.updateScript(id: script.id, title: title, body: bodyText) }
    }
}
