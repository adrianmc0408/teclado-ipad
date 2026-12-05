import Foundation

/// Lo que ha aprendido el teclado, para verlo y borrarlo desde la app (como «Sustitución de
/// texto» en Ajustes). La app no tiene el vocabulario ni el motor, así que:
///  - el teclado deja al guardar la lista de palabras nuevas (las que no están en su
///    vocabulario y has escrito 2 veces o más) y la de las que no corrige;
///  - lo que borras en la app se apunta en `olvidarKey` y el teclado lo olvida del todo
///    (usos, parejas, «no corregir», emojis) la próxima vez que aparece.
enum Aprendidas {
    static let palabrasKey = "listaPalabrasNuevas"
    static let noCorregirKey = "listaNoCorregir"
    static let olvidarKey = "olvidarPendientes"

    static var palabras: [String] { Store.defaults.stringArray(forKey: palabrasKey) ?? [] }
    static var noCorregir: [String] { Store.defaults.stringArray(forKey: noCorregirKey) ?? [] }

    /// Desde la app: la quita de las listas y la deja apuntada para el teclado.
    static func olvidar(_ palabra: String) {
        let low = palabra.lowercased()
        var p = Store.defaults.stringArray(forKey: olvidarKey) ?? []
        if !p.contains(low) { p.append(low) }
        Store.defaults.set(p, forKey: olvidarKey)
        Store.defaults.set(palabras.filter { $0.lowercased() != low }, forKey: palabrasKey)
        Store.defaults.set(noCorregir.filter { $0.lowercased() != low }, forKey: noCorregirKey)
    }

    /// Desde el teclado: las que hay que olvidar (y se vacía la lista).
    static func pendientes() -> [String] {
        let p = Store.defaults.stringArray(forKey: olvidarKey) ?? []
        if !p.isEmpty { Store.defaults.removeObject(forKey: olvidarKey) }
        return p
    }
}
