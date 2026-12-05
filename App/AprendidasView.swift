import SwiftUI

/// Lo que ha aprendido el teclado, como «Sustitución de texto» en Ajustes: lista con buscador,
/// deslizar para borrar y «Editar». Lo borrado lo olvida el teclado la próxima vez que aparece
/// (ver `Aprendidas`).
struct AprendidasView: View {
    @State private var palabras = Aprendidas.palabras
    @State private var noCorregir = Aprendidas.noCorregir
    @State private var buscar = ""

    private func filtra(_ l: [String]) -> [String] {
        let q = buscar.trimmingCharacters(in: .whitespaces)
        return q.isEmpty ? l : l.filter { $0.localizedStandardContains(q) }
    }

    var body: some View {
        let nuevas = filtra(palabras)
        let fijas = filtra(noCorregir)
        List {
            if !nuevas.isEmpty {
                Section {
                    ForEach(nuevas, id: \.self) { Text($0) }
                        .onDelete { borrar(nuevas, $0) }
                } header: {
                    Text("Palabras nuevas")
                } footer: {
                    Text("Palabras que no estaban en el vocabulario y has escrito varias veces. El teclado te las sugiere y no las corrige.")
                }
            }
            if !fijas.isEmpty {
                Section {
                    ForEach(fijas, id: \.self) { Text($0) }
                        .onDelete { borrar(fijas, $0) }
                } header: {
                    Text("No se corrigen")
                } footer: {
                    Text("Palabras que elegiste tal cual en la barra o cuya corrección deshiciste. Si las borras, se vuelven a corregir.")
                }
            }
        }
        .overlay {
            if palabras.isEmpty && noCorregir.isEmpty {
                ContentUnavailableView("Sin palabras aprendidas", systemImage: "character.book.closed",
                                       description: Text("Escribe con el teclado y vuelve: aquí saldrán las palabras que aprenda de ti."))
            } else if nuevas.isEmpty && fijas.isEmpty {
                ContentUnavailableView.search(text: buscar)
            }
        }
        .navigationTitle("Palabras aprendidas")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $buscar)
        .toolbar {
            if !(palabras.isEmpty && noCorregir.isEmpty) { EditButton() }
        }
        .onAppear {
            palabras = Aprendidas.palabras
            noCorregir = Aprendidas.noCorregir
        }
    }

    private func borrar(_ visibles: [String], _ filas: IndexSet) {
        for i in filas { Aprendidas.olvidar(visibles[i]) }
        withAnimation {
            palabras = Aprendidas.palabras
            noCorregir = Aprendidas.noCorregir
        }
    }
}
