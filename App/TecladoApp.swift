import SwiftUI

@main
struct TecladoApp: App {
    var body: some Scene {
        WindowGroup { ContentView() }
    }
}

struct ContentView: View {
    @State private var prueba = ""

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
            }
            .navigationTitle("Teclado Dividido")
        }
    }
}
