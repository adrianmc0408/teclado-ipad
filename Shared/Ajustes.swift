import Foundation

/// Ajustes del teclado que se cambian en la app. Van en el almacén compartido (`Store`):
/// sin datos compartidos la app no los ve y el teclado se queda con los de por defecto.
enum Ajustes {
    static let sonido = "ajusteSonido"
    static let vibracion = "ajusteVibracion"
    static let correccion = "ajusteCorreccion"
    static let puntoDoble = "ajustePuntoDoble"
    static let mayusculas = "ajusteMayusculas"
    static let emojis = "ajusteEmojis"

    static let todos = [sonido, vibracion, correccion, puntoDoble, mayusculas, emojis]

    /// En qué campos pones emojis (no es un ajuste: lo aprende el teclado; la app lo borra).
    static let camposEmoji = "camposEmoji"

    /// Todos vienen activados.
    static func on(_ k: String) -> Bool { Store.defaults.object(forKey: k) as? Bool ?? true }
}
