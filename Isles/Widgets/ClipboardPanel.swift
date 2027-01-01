import SwiftUI

/// Portapapeles y notas rápidas, en dos pestañas. Recuerda la última que se usó.
struct ClipboardPanel: View {
    enum Tab: String { case clipboard, notes }

    @ObservedObject var clipboard: ServicioPortapapeles
    let notes: QuickNotes
    @AppStorage("pestanaPortapapeles") private var tab = Tab.clipboard
    @State private var search = ""

    var body: some View {
        VStack(spacing: 10) {
            Picker("Mostrar", selection: $tab) {
                Text("Portapapeles").tag(Tab.clipboard)
                Text("Notas rápidas").tag(Tab.notes)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            switch tab {
            case .clipboard:
                if clipboard.elementos.count > 8 { TextField("Buscar", text: $search).textFieldStyle(.roundedBorder) }
                VistaPortapapeles(portapapeles: clipboard, busqueda: search).frame(maxHeight: .infinity)
                HStack {
                    Label(clipboard.conserva ? "Se conserva al cerrar" : "Se borra al cerrar", systemImage: clipboard.conserva ? "internaldrive" : "clock.arrow.circlepath")
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Vaciar") { clipboard.vaciar() }.disabled(clipboard.elementos.isEmpty)
                }
                .font(.callout)
            case .notes:
                NotesPanel(notes: notes)
            }
        }
    }
}

/// La lista de notas o, al pulsar una, su texto.
struct NotesPanel: View {
    let notes: QuickNotes
    @State private var editing: UUID?
    @State private var copied: UUID?
    @FocusState private var isWriting: Bool

    var body: some View {
        if let editing { editor(editing) } else { list }
    }

    private var list: some View {
        VStack(spacing: 10) {
            if notes.notes.isEmpty {
                VistaVacia(icono: "note.text", texto: "Aún no hay notas", detalle: "Se guardan solas mientras escribes")
            } else {
                ScrollView {
                    VStack(spacing: 4) { ForEach(notes.notes, content: row) }
                }
                .scrollIndicators(.never)
            }
            HStack {
                Spacer()
                Button("Nueva nota", systemImage: "square.and.pencil") { editing = notes.add() }
            }
            .font(.callout)
        }
        .frame(maxHeight: .infinity)
    }

    private func row(_ note: QuickNotes.Note) -> some View {
        HStack {
            Text(note.title).lineLimit(1).font(.system(size: 12))
            Spacer()
            Button("Copiar", systemImage: copied == note.id ? "checkmark" : "doc.on.doc") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(note.text, forType: .string)
                copied = note.id
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.plain)
            .foregroundStyle(copied == note.id ? AnyShapeStyle(.green) : AnyShapeStyle(.secondary))
        }
        .padding(.horizontal, 10).padding(.vertical, 6)
        .background(.primary.opacity(0.06), in: .rect(cornerRadius: 8))
        .contentShape(.rect)
        .onTapGesture { editing = note.id }
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { editing = note.id }
        .contextMenu { Button("Eliminar", role: .destructive) { notes.remove(note.id) } }
    }

    private func editor(_ id: UUID) -> some View {
        VStack(spacing: 8) {
            HStack {
                Button("Notas", systemImage: "chevron.left") { editing = nil }
                Spacer()
                Button("Eliminar la nota", systemImage: "trash") {
                    notes.remove(id)
                    editing = nil
                }
                .labelStyle(.iconOnly)
            }
            .buttonStyle(.borderless)
            TextEditor(text: Binding { notes.text(of: id) } set: { notes.write($0, in: id) })
                .font(.body)
                .scrollContentBackground(.hidden)
                .focused($isWriting)
                .padding(8)
                .background(.quaternary.opacity(0.6), in: .rect(cornerRadius: 14, style: .continuous))
        }
        .onAppear {
            // Ni la barra ni el notch toman el teclado solos: aquí sí, para poder escribir sin otro clic.
            NSApp.windows.first { ($0 is BarPanel || $0 is PanelNotch) && !$0.ignoresMouseEvents && $0.frame.contains(NSEvent.mouseLocation) }?.makeKey()
            isWriting = true
        }
        .onDisappear { notes.removeIfEmpty(id) }
    }
}
