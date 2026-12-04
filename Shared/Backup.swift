import Foundation

/// Copia de seguridad de lo aprendido: tus palabras y cómo las escribes, lo que sueles
/// escribir detrás de cada una, los desvíos de tus toques, las correcciones rechazadas y el
/// modo del teclado. Si se borra la app o falla una reinstalación, se recupera.
///
/// Con datos compartidos (App Group, ver Store) la app lee y escribe lo aprendido
/// directamente. Si la instalación no los da, va por el portapapeles: en la app, un campo
/// con el texto `exportPrompt` o `importPrompt` hace que la barra del teclado ofrezca copiar
/// o restaurar; la app guarda en Archivos o pone la copia en el portapapeles.
enum Backup {
    enum Action { case export, restore, diagnose }

    /// Lo mismo está escrito en App/TecladoApp.swift (son programas distintos).
    static let exportPrompt = "⌨︎ Copia del teclado"
    static let importPrompt = "⌨︎ Restaurar copia"
    static let diagnosePrompt = "⌨︎ Diagnóstico"
    static let marker = "tecladoDividido.copia"
    static let restoredKey = "copiaRestaurada"

    static let keys = [
        "palabrasUsuario", "formasUsuario", "parejasUsuario", "rechazadas", "deshechas2",
        "rechazadasLimpias1", "pesoIdiomas", "desviosTeclas", "dispersionToques", "dividido",
    ]

    /// Qué ofrecer en la barra según el texto del campo.
    static func action(for before: String) -> Action? {
        let t = before.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.hasSuffix(exportPrompt) { return .export }
        if t.hasSuffix(importPrompt) { return .restore }
        if t.hasSuffix(diagnosePrompt) { return .diagnose }
        return nil
    }

    /// La copia en JSON, con lo que haya guardado ahora mismo.
    static func export() -> String? {
        var d: [String: Any] = [marker: 1, "fecha": Date().timeIntervalSince1970]
        for k in keys {
            if let v = Store.defaults.object(forKey: k) { d[k] = v }
        }
        guard JSONSerialization.isValidJSONObject(d),
              let data = try? JSONSerialization.data(withJSONObject: d) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    /// Guarda la copia. Devuelve cuántas palabras tuyas trae, o nil si no es una copia.
    static func restore(_ s: String) -> Int? {
        guard let data = s.data(using: .utf8),
              let d = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              d[marker] != nil else { return nil }
        for k in keys {
            if let v = d[k], !(v is NSNull) { Store.defaults.set(v, forKey: k) }
        }
        // el teclado, al ver la marca cambiada, vuelve a leerlo todo
        Store.defaults.set(Date().timeIntervalSince1970, forKey: restoredKey)
        return (d["palabrasUsuario"] as? [String: Any])?.count ?? 0
    }
}
