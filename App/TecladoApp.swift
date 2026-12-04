import SwiftUI
import UniformTypeIdentifiers

@main
struct TecladoApp: App {
    var body: some Scene {
        WindowGroup { ContentView() }
    }
}

struct ContentView: View {
    @State private var prueba = ""
    @State private var campoCopia = ""
    @State private var copia: CopiaDoc?
    @State private var exportando = false
    @State private var importando = false
    @State private var aviso = ""

    var body: some View {
        NavigationStack {
            Form {
                Section("Activar el teclado") {
                    Label("Abre Ajustes › General › Teclado › Teclados", systemImage: "1.circle")
                    Label("Pulsa «Añadir teclado…» y elige «Teclado Dividido»", systemImage: "2.circle")
                    Label("Entra en él y activa «Permitir acceso total» (para pegar, sonido y vibración)", systemImage: "3.circle")
                    Label("Cambia de teclado con la tecla 🌐", systemImage: "4.circle")
                    Button("Abrir Ajustes") {
                        if let url = URL(string: UIApplication.openSettingsURLString) {
                            UIApplication.shared.open(url)
                        }
                    }
                }
                Section("Gestos") {
                    Label("Separa dos dedos sobre el teclado para dividirlo; júntalos para unirlo", systemImage: "arrow.left.and.right")
                    Label("Desliza hacia abajo en una tecla para escribir el carácter gris", systemImage: "arrow.down")
                    Label("Mantén pulsada la barra espaciadora (o usa dos dedos) para mover el cursor", systemImage: "cursorarrow.motionlines")
                    Label("Mantén pulsada una letra para ver los acentos", systemImage: "character")
                    Label("Borra justo después de una autocorrección para deshacerla", systemImage: "delete.left")
                }
                Section("Prueba") {
                    TextEditor(text: $prueba)
                        .frame(minHeight: 160)
                }
                Section {
                    TextField("", text: $campoCopia)
                    Button("1. Preparar copia") { campoCopia = Copia.exportPrompt; aviso = "" }
                    PasteButton(payloadType: String.self) { textos in
                        guard let t = textos.first, t.contains(Copia.marker) else {
                            aviso = "El portapapeles no tiene una copia: antes pulsa «Copiar lo aprendido» en la barra del teclado"
                            return
                        }
                        copia = CopiaDoc(text: t)
                        exportando = true
                    }
                    Button("Restaurar desde Archivos…") { importando = true }
                    if !aviso.isEmpty { Text(aviso).foregroundStyle(.secondary) }
                } header: {
                    Text("Copia de seguridad")
                } footer: {
                    Text("Guarda lo que ha aprendido el teclado (tus palabras, tus frases, tus toques) por si borras la app. "
                         + "Para guardar: pulsa «Preparar copia», toca el campo con el Teclado Dividido, pulsa «Copiar lo aprendido» "
                         + "en su barra y luego «Pegar» aquí para guardarlo en Archivos. Para restaurar: elige el fichero, toca el "
                         + "campo y pulsa «Restaurar lo aprendido» en la barra. Necesita «Permitir acceso total».")
                }
            }
            .navigationTitle("Teclado Dividido")
            .fileExporter(isPresented: $exportando, document: copia, contentType: .json,
                          defaultFilename: "teclado-copia") { r in
                if case .success = r { aviso = "✓ Copia guardada en Archivos" }
            }
            .fileImporter(isPresented: $importando, allowedContentTypes: [.json]) { r in
                guard case .success(let url) = r else { return }
                let ok = url.startAccessingSecurityScopedResource()
                defer { if ok { url.stopAccessingSecurityScopedResource() } }
                guard let data = try? Data(contentsOf: url), let t = String(data: data, encoding: .utf8),
                      t.contains(Copia.marker) else {
                    aviso = "Ese fichero no es una copia del teclado"
                    return
                }
                UIPasteboard.general.string = t
                campoCopia = Copia.importPrompt
                aviso = "Ahora toca el campo de arriba y pulsa «Restaurar lo aprendido» en la barra del teclado"
            }
        }
    }
}

/// Los mismos textos que Keyboard/Backup.swift (la app no compila los ficheros del teclado).
enum Copia {
    static let exportPrompt = "⌨︎ Copia del teclado"
    static let importPrompt = "⌨︎ Restaurar copia"
    static let marker = "tecladoDividido.copia"
}

struct CopiaDoc: FileDocument {
    static var readableContentTypes: [UTType] { [.json] }
    var text: String
    init(text: String) { self.text = text }
    init(configuration: ReadConfiguration) throws {
        text = String(data: configuration.file.regularFileContents ?? Data(), encoding: .utf8) ?? ""
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: Data(text.utf8))
    }
}
