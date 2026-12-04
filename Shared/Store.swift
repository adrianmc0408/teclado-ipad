import Foundation

/// Dónde se guarda lo aprendido (palabras, parejas, toques, rechazos).
///
/// Si la instalación da un App Group, en él: así la app ve lo que aprende el teclado y puede
/// hacer la copia de seguridad sola. Si no lo da (Sideloadly con Apple ID gratuito puede no
/// darlo), en los ajustes propios del teclado, como siempre, y la copia va por el
/// portapapeles (ver Backup).
enum Store {
    /// El grupo que pide la firma (Firma/*.entitlements).
    static let baseGroup = "group.com.adrianmc0408.tecladodividido"

    /// Grupos a probar, por orden: el que anota el instalador en Info.plist (AltStore y
    /// algunas versiones de SideStore: ALTAppGroups), los del perfil con que se ha firmado
    /// (los instaladores lo renombran, p. ej. «grupo.EQUIPO», porque los nombres de grupo
    /// son únicos en todo Apple) y el original.
    static var candidates: [String] {
        var out: [String] = []
        if let alt = Bundle.main.object(forInfoDictionaryKey: "ALTAppGroups") as? [String] { out += alt }
        out += profileGroups()
        out.append(baseGroup)
        var seen = Set<String>()
        return out.filter { seen.insert($0).inserted }
    }

    /// Los grupos que de verdad funcionan en esta instalación.
    static let working: [String] = candidates.filter {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: $0) != nil
    }

    /// El grupo que se usa: el más corto de los nuestros. Sideloadly da a la app
    /// «…tecladodividido.EQUIPO» y al teclado ese mismo y otro propio,
    /// «…tecladodividido.EQUIPO.keyboard.EQUIPO»: el común es el más corto.
    static let groupID: String? = working.sorted { a, b in
        let ma = a.hasPrefix(baseGroup), mb = b.hasPrefix(baseGroup)
        if ma != mb { return ma }
        return a.count < b.count
    }.first

    static var isShared: Bool { groupID != nil }

    static let defaults: UserDefaults = {
        guard let g = groupID, let d = UserDefaults(suiteName: g) else { return .standard }
        migrate(into: d)
        return d
    }()

    /// La primera vez con este grupo, se pasa lo que había guardado en otro sitio: en otro
    /// grupo (la 1.0.38 y la 1.0.39 usaban en el teclado su grupo propio) o en los ajustes
    /// propios. Una vez por programa (app y teclado tienen cada uno lo suyo).
    private static func migrate(into d: UserDefaults) {
        let flag = "migradoAlGrupo." + (Bundle.main.bundleIdentifier ?? "")
        guard !d.bool(forKey: flag) else { return }
        let sources = working.filter { $0 != groupID }.compactMap { UserDefaults(suiteName: $0) } + [.standard]
        for k in Backup.keys where d.object(forKey: k) == nil {
            for src in sources {
                if let v = src.object(forKey: k) { d.set(v, forKey: k); break }
            }
        }
        d.set(true, forKey: flag)
    }

    /// Grupos del perfil de aprovisionamiento con que se instaló (embedded.mobileprovision
    /// es un plist dentro de una firma CMS: se saca el trozo de texto del plist).
    private static func profileGroups() -> [String] {
        guard let url = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision"),
              let data = try? Data(contentsOf: url),
              let start = data.range(of: Data("<?xml".utf8)),
              let end = data.range(of: Data("</plist>".utf8), in: start.lowerBound..<data.endIndex),
              let plist = try? PropertyListSerialization.propertyList(
                  from: data.subdata(in: start.lowerBound..<end.upperBound), format: nil) as? [String: Any],
              let ent = plist["Entitlements"] as? [String: Any] else { return [] }
        return ent["com.apple.security.application-groups"] as? [String] ?? []
    }

    /// Lo que se ve en la app para saber cómo ha ido la prueba.
    static var diagnosis: String {
        if let g = groupID { return "✓ Compartidos (\(g))" }
        let c = candidates
        return "✗ Sin datos compartidos (probados: \(c.joined(separator: ", ")))"
    }

    /// Con más detalle: si hay perfil de instalación y qué grupos trae.
    static var details: String {
        let profile = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision") != nil
        let alt = Bundle.main.object(forInfoDictionaryKey: "ALTAppGroups") as? [String] ?? []
        var out = diagnosis
        out += " · perfil: " + (profile ? "sí" : "no")
        out += " · grupos del perfil: " + (profileGroups().isEmpty ? "ninguno" : profileGroups().joined(separator: ", "))
        if !alt.isEmpty { out += " · ALTAppGroups: " + alt.joined(separator: ", ") }
        if groupID != nil {
            // prueba de escritura: lo escrito se lee de vuelta
            let k = "pruebaEscritura"
            let v = Date().timeIntervalSince1970
            defaults.set(v, forKey: k)
            out += defaults.double(forKey: k) == v ? " · escritura: bien" : " · escritura: falla"
        }
        return out
    }
}
