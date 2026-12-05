import SwiftUI
import UniformTypeIdentifiers

@main
struct TecladoApp: App {
    var body: some Scene {
        WindowGroup { ContentView() }
    }
}

struct ContentView: View {
    @Environment(\.scenePhase) private var phase
    @State private var prueba = ""
    @State private var campoCopia = ""
    @State private var copia: CopiaDoc?
    @State private var exportando = false
    @State private var importando = false
    @State private var importarCarpeta = false
    @State private var aviso = ""
    @State private var refresco = 0
    @AppStorage(Ajustes.sonido, store: Store.defaults) private var sonido = true
    @AppStorage(Ajustes.vibracion, store: Store.defaults) private var vibracion = true
    @AppStorage(Ajustes.correccion, store: Store.defaults) private var correccion = true
    @AppStorage(Ajustes.puntoDoble, store: Store.defaults) private var puntoDoble = true
    @AppStorage(Ajustes.mayusculas, store: Store.defaults) private var mayusculas = true
    @AppStorage(Ajustes.emojis, store: Store.defaults) private var emojis = true
    @State private var camposOlvidados = false

    /// El teclado usa el mismo almacén que la app (lo apunta al aparecer).
    private var compartido: Bool {
        _ = refresco
        return Store.isShared && Store.defaults.string(forKey: "grupoTeclado") != nil
    }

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
                Section {
                    if compartido {
                        NavigationLink("Palabras aprendidas") { AprendidasView() }
                    }
                    Toggle("Autocorrección", isOn: $correccion)
                    Toggle("Mayúscula al empezar frase", isOn: $mayusculas)
                    Toggle("Punto con doble espacio", isOn: $puntoDoble)
                    Toggle("Sugerir emojis", isOn: $emojis)
                    if emojis && compartido {
                        Button(camposOlvidados ? "Olvidado ✓" : "Olvidar dónde uso emojis") {
                            Store.defaults.removeObject(forKey: Ajustes.camposEmoji)
                            camposOlvidados = true
                        }
                        .disabled(camposOlvidados)
                    }
                    Toggle("Sonido al pulsar", isOn: $sonido)
                    Toggle("Vibración al pulsar", isOn: $vibracion)
                } header: {
                    Text("Ajustes del teclado")
                } footer: {
                    if compartido {
                        Text("Sin autocorrección la corrección sigue saliendo en la barra, pero el espacio no la pone. "
                             + "Los emojis por palabras («cerveza» → 🍺) salen donde los usas, como en el iPhone: "
                             + "en los chats tras poner un par, en el correo no. "
                             + "El sonido y la vibración necesitan «Permitir acceso total».")
                    } else {
                        Text("El teclado todavía no comparte datos con la app: escribe algo con él y vuelve. "
                             + "Hasta entonces usa los ajustes de siempre (todo activado).")
                    }
                }
                Section("Gestos") {
                    Label("Separa dos dedos sobre el teclado para dividirlo; júntalos para unirlo", systemImage: "arrow.left.and.right")
                    Label("Desliza hacia abajo en una tecla para escribir el carácter gris", systemImage: "arrow.down")
                    Label("Mantén pulsada la barra espaciadora (o usa dos dedos) para mover el cursor (despacio, letra a letra; rápido, más lejos)", systemImage: "cursorarrow.motionlines")
                    Label("Mantén pulsada una letra para ver los acentos", systemImage: "character")
                    Label("Borra justo después de una autocorrección para deshacerla", systemImage: "delete.left")
                    Label("Mantén pulsada una sugerencia para olvidar una palabra que aprendió de ti (o bórrala en «Palabras aprendidas»)", systemImage: "hand.tap")
                    Label("Toca 🙂 a la izquierda de la barra para los emojis; «ABC» vuelve a las letras y «Buscar emoji», arriba, los busca", systemImage: "face.smiling")
                }
                Section("Prueba") {
                    TextEditor(text: $prueba)
                        .frame(minHeight: 160)
                }
                if compartido { copiaAutomatica } else { copiaPorTeclado }
            }
            .navigationTitle("Teclado Dividido")
            .fileExporter(isPresented: $exportando, document: copia, contentType: .json,
                          defaultFilename: "teclado-copia") { r in
                if case .success = r { marcarCopia(); aviso = "✓ Copia guardada en Archivos" }
            }
            .fileImporter(isPresented: $importando,
                          allowedContentTypes: importarCarpeta ? [.folder] : [.json]) { r in
                guard case .success(let url) = r else { return }
                if importarCarpeta { elegirCarpeta(url) } else { restaurar(url) }
            }
            .onChange(of: phase) { _, p in
                if p == .active { refresco += 1; copiaDiaria() }
            }
            .onAppear { copiaDiaria() }
        }
    }

    // MARK: copia con datos compartidos: la hace la app sola

    private var copiaAutomatica: some View {
        Section {
            Text("Carpeta: " + (carpetaGuardada()?.lastPathComponent ?? "sin elegir"))
            Button("Elegir carpeta para las copias…") { importarCarpeta = true; importando = true }
            Button("Hacer copia ahora") { hacerCopia(avisar: true) }
            Button("Restaurar desde Archivos…") { importarCarpeta = false; importando = true }
            if let d = ultimaCopia() {
                Text("Última copia: " + d.formatted(date: .abbreviated, time: .shortened)).foregroundStyle(.secondary)
            }
            if !aviso.isEmpty { Text(aviso).foregroundStyle(.secondary) }
        } header: {
            Text("Copia de seguridad")
        } footer: {
            Text("Guarda lo que ha aprendido el teclado (tus palabras, tus frases, tus toques) por si borras la app. "
                 + "Con una carpeta elegida (mejor en iCloud Drive), la copia se hace sola cada día que abres la app.")
        }
    }

    private func hacerCopia(avisar: Bool) {
        guard let json = Backup.export() else { aviso = "No se ha podido preparar la copia"; return }
        if let dir = carpetaGuardada() {
            let ok = dir.startAccessingSecurityScopedResource()
            defer { if ok { dir.stopAccessingSecurityScopedResource() } }
            do {
                try Data(json.utf8).write(to: dir.appendingPathComponent("teclado-copia.json"), options: .atomic)
                marcarCopia()
                if avisar { aviso = "✓ Copia guardada en «\(dir.lastPathComponent)»" }
                return
            } catch {
                aviso = "No se ha podido escribir en la carpeta: elígela otra vez"
            }
        }
        if avisar {
            copia = CopiaDoc(text: json)
            exportando = true
        }
    }

    /// Una copia al día, sola, si hay carpeta elegida.
    private func copiaDiaria() {
        guard compartido, carpetaGuardada() != nil else { return }
        if let d = ultimaCopia(), Date().timeIntervalSince(d) < 24 * 3600 { return }
        hacerCopia(avisar: false)
    }

    private func elegirCarpeta(_ url: URL) {
        let ok = url.startAccessingSecurityScopedResource()
        defer { if ok { url.stopAccessingSecurityScopedResource() } }
        guard let b = try? url.bookmarkData() else { aviso = "No se puede usar esa carpeta"; return }
        UserDefaults.standard.set(b, forKey: "carpetaCopias")
        refresco += 1
        hacerCopia(avisar: true)
    }

    private func carpetaGuardada() -> URL? {
        _ = refresco
        guard let b = UserDefaults.standard.data(forKey: "carpetaCopias") else { return nil }
        var stale = false
        guard let url = try? URL(resolvingBookmarkData: b, bookmarkDataIsStale: &stale) else { return nil }
        if stale, let nb = try? url.bookmarkData() { UserDefaults.standard.set(nb, forKey: "carpetaCopias") }
        return url
    }

    private func marcarCopia() {
        UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: "ultimaCopia")
        refresco += 1
    }

    private func ultimaCopia() -> Date? {
        _ = refresco
        let t = UserDefaults.standard.double(forKey: "ultimaCopia")
        return t > 0 ? Date(timeIntervalSince1970: t) : nil
    }

    private func restaurar(_ url: URL) {
        let ok = url.startAccessingSecurityScopedResource()
        defer { if ok { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url), let t = String(data: data, encoding: .utf8),
              t.contains(Backup.marker) else {
            aviso = "Ese fichero no es una copia del teclado"
            return
        }
        if compartido {
            // directo al almacén compartido; el teclado lo vuelve a leer la próxima vez que aparece
            guard let n = Backup.restore(t) else { aviso = "Ese fichero no es una copia del teclado"; return }
            aviso = "✓ Restaurado: \(n) palabras tuyas. El teclado lo cargará la próxima vez que aparezca"
        } else {
            UIPasteboard.general.string = t
            campoCopia = Backup.importPrompt
            aviso = "Ahora toca el campo de arriba y pulsa «Restaurar lo aprendido» en la barra del teclado"
        }
    }

    // MARK: copia sin datos compartidos: por el teclado y el portapapeles

    private var copiaPorTeclado: some View {
        Section {
            TextField("", text: $campoCopia)
            Button("1. Preparar copia") { campoCopia = Backup.exportPrompt; aviso = "" }
            PasteButton(payloadType: String.self) { textos in
                guard let t = textos.first, t.contains(Backup.marker) else {
                    aviso = "El portapapeles no tiene una copia: antes pulsa «Copiar lo aprendido» en la barra del teclado"
                    return
                }
                copia = CopiaDoc(text: t)
                exportando = true
            }
            Button("Restaurar desde Archivos…") { importarCarpeta = false; importando = true }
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
