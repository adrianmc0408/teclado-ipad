import AudioToolbox
import UIKit

final class KeyboardViewController: UIInputViewController, KeyboardViewDelegate {
    private let engine = TextEngine.shared
    private let touchModel = TouchModel()
    private var kb: KeyboardView!
    private let bar = SuggestionBar()
    private var heightConstraint: NSLayoutConstraint?
    private var barHeightConstraint: NSLayoutConstraint?
    /// La barra se quita en campos donde nunca hay sugerencias (direcciones, correos,
    /// contraseñas...) y el teclado queda más bajo.
    private var barVisible = true
    private var barH: CGFloat { barVisible ? KeyboardViewController.barHeight : 0 }
    private let defaults = Store.defaults
    private let haptic = UIImpactFeedbackGenerator(style: .light)

    /// Letras de la palabra actual con el punto donde se tocaron.
    private var wordTouches: [(char: String, point: CGPoint?, frame: CGRect?)] = []
    /// Última autocorrección, para deshacerla con borrar. `keep` es lo que va detrás de la
    /// palabra y se vuelve a poner al deshacer (« tal» si se corrigió «que» al escribir «tal»).
    private var lastCorrection: (original: String, corrected: String, suffix: String, keep: String)?
    /// Texto tras deshacer una tilde puesta en la palabra anterior: ahí no se vuelve a poner.
    private var noRetroAt: String?
    /// Corrección deshecha que todavía no cuenta. Si terminas la palabra tal cual (espacio,
    /// punto, intro) se respeta y se apunta como rechazo; si sigues borrando o la cambias,
    /// querías quitarla y no cuenta para nada (como Gboard).
    private var pendingReject: (original: String, corrected: String, at: String)?
    private var lastSpace: TimeInterval = 0
    /// El espacio de detrás lo puso el teclado al elegir una sugerencia: si lo siguiente es
    /// un signo, el espacio pasa detrás de él («hola ,» → «hola, »), como en el de Apple.
    private var autoSpace = false
    /// Panel de emojis (en el sitio de las teclas), creado la primera vez que se abre.
    private var emojiPanel: EmojiPanel?
    /// Para que un aviso de la barra no borre otro posterior al quitarse.
    private var barMessageToken = 0
    private var autocorrectOn: Bool { Ajustes.on(Ajustes.correccion) }

    static let barHeight: CGFloat = 44
    private var proxy: UITextDocumentProxy { textDocumentProxy }
    private var before: String { proxy.documentContextBeforeInput ?? "" }

    // MARK: ciclo de vida

    override func viewDidLoad() {
        super.viewDidLoad()
        kb = KeyboardView(touchModel: touchModel)
        kb.delegate = self
        kb.split = defaults.bool(forKey: "dividido")
        kb.globeButton.addTarget(self, action: #selector(handleInputModeList(from:with:)), for: .allTouchEvents)

        bar.translatesAutoresizingMaskIntoConstraints = false
        kb.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(bar)
        view.addSubview(kb)
        let bh = bar.heightAnchor.constraint(equalToConstant: KeyboardViewController.barHeight)
        barHeightConstraint = bh
        NSLayoutConstraint.activate([
            bh,
            bar.topAnchor.constraint(equalTo: view.topAnchor),
            bar.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            bar.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            kb.topAnchor.constraint(equalTo: bar.bottomAnchor),
            kb.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            kb.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            kb.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        let h = view.heightAnchor.constraint(equalToConstant: 370)
        h.priority = UILayoutPriority(999)
        h.isActive = true
        heightConstraint = h

        bar.onPick = { [weak self] s in self?.pick(s) }
        bar.onPaste = { [weak self] in self?.paste() }
        bar.onEmoji = { [weak self] in self?.toggleEmojiPanel() }
        bar.onEmojiLongPress = { [weak self] in self?.showFieldInfo() }
        bar.onSearchPick = { [weak self] e in self?.insertEmoji(e) }
        bar.onSearchStart = { [weak self] in self?.startEmojiSearch() }
        bar.onSearchClear = { [weak self] in
            guard let self = self, self.emojiQuery != nil else { return }
            self.emojiQuery = ""
            self.showEmojiSearch()
        }
        bar.onLongPress = { [weak self] s in self?.offerForget(s) }
        // la lista de emojis (y qué sabe dibujar el iPad) se lee ya, fuera del hilo principal
        DispatchQueue.global(qos: .utility).async { _ = Emojis.item("😀"); Emojis.prepararBusqueda() }
        engine.onUpdate = { [weak self] in self?.refreshSuggestions() }
        // nombres de tus contactos y tus sustituciones de texto (lo único del iPad que
        // iPadOS deja leer a un teclado; lo que aprendió el de Apple es privado)
        requestSupplementaryLexicon { [weak self] lex in
            self?.engine.setSupplementary(lex.entries.map { (input: $0.userInput, text: $0.documentText) })
        }
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        // datos compartidos con la app: se apunta para que la app lo vea, y si la app ha
        // restaurado una copia, se vuelve a leer todo antes de escribir nada
        if let g = Store.groupID { defaults.set(g, forKey: "grupoTeclado") }
        if engine.reloadIfRestored() {
            touchModel.load()
            kb.split = defaults.bool(forKey: "dividido")
        }
        lastKeyboardType = nil
        emojiQuery = nil
        hideEmojiPanel()
        updateAppearance()
        updateShift()
        refreshSuggestions()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        relaxGestureRecognizers()
    }

    /// iPadOS pone reconocedores de gestos por encima del teclado (en la ventana y en las
    /// vistas que lo contienen). Los que tienen delaysTouchesBegan se quedan el toque hasta
    /// decidir si es un gesto suyo, y si deciden que sí, el teclado nunca lo recibe: son
    /// pulsaciones que se pierden sin dejar rastro. Aquí se quita ese retraso a todos.
    /// (Las pulsaciones perdidas resultaron ser por el fondo transparente, ver KeyboardView,
    /// pero esto no molesta y evita retrasos en la fila de abajo.)
    private func relaxGestureRecognizers() {
        var v: UIView? = view
        while let cur = v {
            cur.gestureRecognizers?.forEach { $0.delaysTouchesBegan = false }
            v = cur.superview
        }
        view.window?.gestureRecognizers?.forEach { $0.delaysTouchesBegan = false }
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        engine.save()
        touchModel.save()
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        updateAppearance()
    }

    override func viewWillLayoutSubviews() {
        super.viewWillLayoutSubviews()
        updateHeight()
    }

    override func textDidChange(_ textInput: UITextInput?) {
        super.textDidChange(textInput)
        updateAppearance()
        if !kbTrackpadActive {
            updateShift()
            refreshSuggestions()
        }
    }

    override func selectionDidChange(_ textInput: UITextInput?) {
        super.selectionDidChange(textInput)
        if !kbTrackpadActive { wordTouches = []; refreshSuggestions() }
    }

    private func updateHeight() {
        // mientras se divide o se junta manda kbMorphHeight; si no, cada pasada de
        // colocación devolvía el alto al del modo de partida y el teclado no crecía
        // hasta el final de la animación
        if kb?.isMorphing == true { return }
        let w = view.bounds.width > 0 ? view.bounds.width : UIScreen.main.bounds.width
        let split = kb?.split ?? false
        let target = (barH + KeyboardView.keysHeight(width: w, split: split)).rounded()
        if heightConstraint?.constant != target { heightConstraint?.constant = target }
    }

    private func updateAppearance() {
        // claro/oscuro: se hereda del propio teclado del sistema (el mismo que pinta el
        // fondo), así cambia a la vez que él. No se fuerza nada desde keyboardAppearance,
        // porque ese valor se queda anticuado si cambias el modo con el teclado abierto.
        if kb.overrideUserInterfaceStyle != .unspecified {
            kb.overrideUserInterfaceStyle = .unspecified
            bar.overrideUserInterfaceStyle = .unspecified
        }
        kb.showsGlobe = needsInputModeSwitchKey
        adaptToField()
        let (label, blue): (String, Bool) = {
            switch self.proxy.returnKeyType ?? .default {
            case .go: return ("ir", true)
            case .google, .search, .yahoo: return ("buscar", true)
            case .join: return ("unirse", true)
            case .next: return ("siguiente", false)
            case .route: return ("ruta", true)
            case .send: return ("enviar", true)
            case .done: return ("OK", true)
            case .emergencyCall: return ("SOS", true)
            case .continue: return ("continuar", true)
            default: return ("", false)
            }
        }()
        kb.enterLabel = label
        kb.enterBlue = blue
    }

    /// Adapta el teclado al campo, como el de Apple: números de entrada en campos numéricos
    /// y teclas propias en direcciones, correos y redes. La capa solo se cambia cuando
    /// cambia el tipo de campo (pasar a otro campo sin cerrar el teclado también cuenta),
    /// para no deshacer un cambio a números que hayas hecho tú mientras escribes.
    private var lastKeyboardType: UIKeyboardType?
    private func adaptToField() {
        let type = proxy.keyboardType ?? .default
        if type != lastKeyboardType {
            lastKeyboardType = type
            switch type {
            case .numberPad, .decimalPad, .numbersAndPunctuation, .phonePad, .asciiCapableNumberPad:
                kb.layer_ = .numbers
            default:
                kb.layer_ = .letters
            }
        }
        kb.field = fieldKind
        // solo por el tipo de campo, no por lo que escribes («www.» en un mensaje no la
        // quita): si apareciera y desapareciera mientras escribes, el teclado daría saltos
        let show = !plainField
        if show != barVisible {
            barVisible = show
            bar.isHidden = !show
            barHeightConstraint?.constant = barH
            kb.spaceAbove = barH
            updateHeight()
        }
    }

    private var fieldKind: FieldKind {
        switch proxy.keyboardType ?? .default {
        case .URL, .webSearch: return .url
        case .emailAddress: return .email
        case .twitter: return .social
        default: break
        }
        if let t = proxy.textContentType ?? nil {
            if t == .URL { return .url }
            if t == .emailAddress { return .email }
        }
        return .normal
    }

    // MARK: texto

    private func currentWord() -> String {
        var chars: [Character] = []
        for ch in before.reversed() {
            if ch.isLetter || ch == "'" { chars.append(ch) } else { break }
        }
        return String(chars.reversed())
    }

    private func shouldAutoCap() -> Bool {
        let type = proxy.autocapitalizationType ?? .sentences
        if type != .allCharacters && !Ajustes.on(Ajustes.mayusculas) { return false }
        switch type {
        case .none: return false
        case .allCharacters: return true
        case .words:
            guard let last = before.last else { return true }
            return last.isWhitespace || "¿¡".contains(last)
        default:
            if before.isEmpty { return true }
            if before.hasSuffix("\n") { return true }
            // «¿» o «¡» que abren frase: «¿Qué tal?»; tras una coma no: «Hola, ¿qué tal?»
            if let last = before.last, "¿¡".contains(last) {
                let rest = before.dropLast()
                if rest.hasSuffix("\n") { return true }
                guard let prev = rest.trimmingCharacters(in: .whitespaces).last else { return true }
                return ".!?¿¡".contains(prev)
            }
            guard before.last?.isWhitespace == true else { return false }
            let t = before.trimmingCharacters(in: .whitespaces)
            guard let last = t.last else { return true }
            return ".!?¿¡\n".contains(last)
        }
    }

    /// Campos donde no se corrige, no se sugiere ni se aprende nada: direcciones web,
    /// correos, usuarios, contraseñas, códigos, o cuando la propia app pide que no se
    /// corrija (como hace el teclado de Apple). Las zonas dinámicas siguen igual.
    private var plainField: Bool {
        if proxy.isSecureTextEntry == true { return true }
        if proxy.autocorrectionType == .no { return true }
        switch proxy.keyboardType ?? .default {
        case .URL, .emailAddress: return true
        default: break
        }
        if let t = proxy.textContentType ?? nil,
           [.URL, .emailAddress, .username, .password, .newPassword, .oneTimeCode].contains(t) { return true }
        return false
    }

    /// Lo que se está escribiendo parece una dirección aunque el campo sea normal
    /// («mira www.google.com», «escribe a ana@gmail.com»): esa palabra no se corrige.
    private func typingAddress() -> Bool {
        let run = before.reversed().prefix { !$0.isWhitespace }
        guard run.count > 1 else { return false }
        let s = String(run.reversed()).lowercased()
        if s.contains("://") || s.contains("@") || s.hasPrefix("www.") { return true }
        // un punto con letras pegadas a los dos lados: «google.com», «archivo.pdf»
        let c = Array(s)
        for i in 1..<max(1, c.count - 1) where c[i] == "." && c[i - 1].isLetter && c[i + 1].isLetter {
            return true
        }
        return false
    }

    /// Ni corrección, ni sugerencias, ni tildes, ni aprendizaje en este momento.
    private var noCorrections: Bool { plainField || typingAddress() }

    private func updateShift() {
        guard kb.shift != .locked, kb.layer_ == .letters else { return }
        kb.shift = shouldAutoCap() ? .on : .off
    }

    /// Pide recalcular las sugerencias. Se hace una sola vez por vuelta del bucle principal:
    /// al escribir rápido llegan varias pulsaciones seguidas y recalcular tras cada una
    /// (autocorrección, corrector del sistema...) retrasaba el tratamiento de los toques.
    private var refreshPending = false
    private func refreshSuggestions() {
        guard !refreshPending else { return }
        refreshPending = true
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            self.refreshPending = false
            self.refreshSuggestionsNow()
        }
    }

    private func refreshSuggestionsNow() {
        if emojiQuery != nil { showEmojiSearch(); return }
        // con el panel de emojis abierto, la barra solo enseña el campo «Buscar emoji»
        if let p = emojiPanel, !p.isHidden { bar.setSearch(nil, results: []); return }
        let word = currentWord()
        // el contexto se pone siempre: de él salen las zonas dinámicas
        engine.setContext(String(before.dropLast(word.count)))
        bar.showsPaste = false
        // en el campo de copia de seguridad de la app, la barra ofrece copiar o restaurar
        if let a = Backup.action(for: before) {
            let t = a == .export ? "Copiar lo aprendido" : "Restaurar lo aprendido"
            bar.set([Suggestion(title: t, text: "", highlighted: true, action: a)])
            return
        }
        if noCorrections { bar.set([]); return }
        var corr: String?
        if !word.isEmpty {
            corr = engine.correction(for: word, touches: touchPoints(for: word),
                                     centers: { [weak self] l in self?.kb.centers(for: l) ?? [] },
                                     keySize: kb.keySize)
        }
        var sugs = engine.suggestions(prefix: word, correction: corr)
        // sin autocorrección la corrección se ofrece, pero el espacio no la pone
        if !autocorrectOn { for i in sugs.indices { sugs[i].highlighted = false } }
        if Ajustes.on(Ajustes.emojis) {
            placeEmojis(emojiSuggestions(word: word), in: &sugs)
        }
        bar.set(sugs)
        // (el botón de pegar ya lo pone iPadOS en su barra: deshacer, rehacer, pegar)
    }

    private func touchPoints(for word: String) -> [CGPoint?] {
        guard wordTouches.count == word.count else { return [] }
        return wordTouches.map { $0.point }
    }

    /// Corrige la palabra recién terminada. Devuelve la palabra final.
    @discardableResult
    private func applyAutocorrect(suffix: String) -> String? {
        let word = currentWord()
        if let p = pendingReject {
            pendingReject = nil
            if before == p.at {
                // acabas de deshacer la corrección y sigues con tu palabra: se respeta
                engine.learnRejected(p.original, corrected: p.corrected, deliberate: false)
                lastCorrection = nil
                return word.isEmpty ? nil : word
            }
        }
        guard !word.isEmpty else { return nil }
        let prevWord = wordBefore(dropping: word.count)
        if noCorrections {
            // dirección, correo, contraseña...: se deja tal cual y no se aprende como palabra;
            // los toques sí enseñan al modelo de toque (salvo en contraseñas)
            if proxy.isSecureTextEntry != true, wordTouches.count == word.count {
                for t in wordTouches {
                    if let p = t.point, let f = t.frame { touchModel.learn(letter: Fold.string(t.char), point: p, frame: f) }
                }
            }
            lastCorrection = nil
            return nil
        }
        if autocorrectOn, let c = engine.correction(for: word, touches: touchPoints(for: word),
                                     centers: { [weak self] l in self?.kb.centers(for: l) ?? [] },
                                     keySize: kb.keySize) {
            for _ in 0..<word.count { proxy.deleteBackward() }
            proxy.insertText(c)
            lastCorrection = (word, c, suffix, "")
            engine.learn(c)
            if let p = prevWord { engine.learnPair(p, c) }
            return c
        }
        // palabra aceptada tal cual: sus pulsaciones enseñan al modelo de toque
        if wordTouches.count == word.count {
            for t in wordTouches {
                if let p = t.point, let f = t.frame { touchModel.learn(letter: Fold.string(t.char), point: p, frame: f) }
            }
        }
        engine.learn(word)
        if let p = prevWord { engine.learnPair(p, word) }
        lastCorrection = nil
        return word
    }

    /// La palabra justo antes de la actual (separadas por un espacio), para aprender qué
    /// sueles escribir detrás de cada una. `dropping`: letras de la palabra actual.
    private func wordBefore(dropping n: Int) -> String? {
        let b = before.dropLast(n)
        guard b.hasSuffix(" "), !b.hasSuffix("  ") else { return nil }
        let w = String(b.dropLast().reversed().prefix { $0.isLetter || $0 == "'" }.reversed())
        return w.isEmpty ? nil : w
    }

    /// Con la palabra recién terminada se mira si a la anterior le faltaba la tilde («que
    /// tal» → «qué tal»). Se calcula aparte y solo se cambia si mientras tanto no has
    /// escrito nada más; borrar justo después lo deshace como cualquier corrección.
    private func checkPreviousWord(suffix: String) {
        guard autocorrectOn else { return }
        // si la palabra recién terminada también se corrigió, deshacer devuelve las dos
        let curOriginal = lastCorrection?.original
        let snap = before
        guard snap.hasSuffix(suffix) else { return }
        let body = String(snap.dropLast(suffix.count))
        guard body != noRetroAt else { return }
        noRetroAt = nil
        func trailingWord(_ s: String) -> String {
            String(s.reversed().prefix { $0.isLetter || $0 == "'" }.reversed())
        }
        let cur = trailingWord(body)
        guard !cur.isEmpty else { return }
        let mid = body.dropLast(cur.count)
        guard mid.hasSuffix(" "), !mid.hasSuffix("  ") else { return }
        let prev = trailingWord(String(mid.dropLast()))
        guard !prev.isEmpty else { return }
        let head = String(mid.dropLast(1 + prev.count))
        engine.previousAccentFix(head: head, prev: prev, cur: cur) { [weak self] fixed in
            guard let self = self, self.before == snap else { return }
            let tail = " " + cur + suffix
            for _ in 0..<(prev.count + tail.count) { self.proxy.deleteBackward() }
            self.proxy.insertText(fixed + tail)
            self.engine.learn(fixed)
            self.lastCorrection = (prev, fixed, tail, " " + (curOriginal ?? cur))
            self.refreshSuggestions()
        }
    }

    /// Al cerrar una pregunta con «?» pone la tilde a la palabra que la abre («que haces?» →
    /// «qué haces?»). Se llama con el «?» ya escrito. Dice si ha cambiado algo.
    private func checkQuestion() -> Bool {
        let b = before
        guard b.hasSuffix("?"), !noCorrections, autocorrectOn else { return false }
        let body = b.dropLast()
        var start = body.startIndex
        if let i = body.lastIndex(where: { ".!?¿\n".contains($0) }) { start = body.index(after: i) }
        let sentence = String(body[start...])
        guard sentence.count <= 120, let q = engine.questionFix(sentence) else { return false }
        let tail = q.after + "?"
        for _ in 0..<(q.word.count + tail.count) { proxy.deleteBackward() }
        proxy.insertText(q.fixed + tail)
        engine.learn(q.fixed)
        lastCorrection = (q.word, q.fixed, tail, q.after)
        return true
    }

    // MARK: KeyboardViewDelegate

    func kbInsert(_ text: String, at point: CGPoint?, key: PlacedKey?) {
        if emojiQuery != nil { emojiQuery! += text.lowercased(); showEmojiSearch(); return }
        lastSpace = 0
        let movedSpace = autoSpace && [".", ",", "?", "!", ";", ":", ")"].contains(text) && before.hasSuffix(" ")
        autoSpace = false
        if movedSpace { proxy.deleteBackward() }
        if text.count == 1, let ch = text.first, ch.isLetter || ch == "'" {
            proxy.insertText(text)
            wordTouches.append((text, point, key?.frame))
            lastCorrection = nil
        } else {
            var ended = false
            if movedSpace {
                // la palabra de delante la elegiste en la barra: ni se corrige ni se cuenta otra vez
                lastCorrection = nil
            } else if [".", ",", "?", "!", ";", ":"].contains(text) {
                ended = applyAutocorrect(suffix: text) != nil
                if lastCorrection != nil { lastCorrection?.suffix = text }
            } else {
                lastCorrection = nil
            }
            proxy.insertText(text)
            let asked = text == "?" && checkQuestion()
            if ended && !asked { checkPreviousWord(suffix: text) }
            if movedSpace {
                proxy.insertText(" ")
            }
            wordTouches = []
            updateShift()
        }
        refreshSuggestions()
    }

    func kbSpace() {
        if let q = emojiQuery {
            if !q.isEmpty && !q.hasSuffix(" ") { emojiQuery = q + " " }
            showEmojiSearch()
            return
        }
        autoSpace = false
        let now = CACurrentMediaTime()
        let b = before
        // doble espacio = punto, pero no en direcciones ni correos
        if now - lastSpace < 0.5, !plainField, Ajustes.on(Ajustes.puntoDoble), b.hasSuffix(" "), let prev = b.dropLast().last, prev.isLetter || prev.isNumber {
            proxy.deleteBackward()
            proxy.insertText(". ")
            lastSpace = 0
            lastCorrection = nil
        } else {
            let ended = applyAutocorrect(suffix: " ") != nil
            proxy.insertText(" ")
            lastSpace = now
            if ended { checkPreviousWord(suffix: " ") }
        }
        wordTouches = []
        updateShift()
        refreshSuggestions()
    }

    func kbEnter() {
        if emojiQuery != nil { endEmojiSearch(backToPanel: false); return }
        autoSpace = false
        applyAutocorrect(suffix: "\n")
        proxy.insertText("\n")
        lastSpace = 0
        wordTouches = []
        updateShift()
        refreshSuggestions()
    }

    func kbDelete(repeatCount: Int) {
        if var q = emojiQuery {
            if q.isEmpty {
                if repeatCount == 0 { endEmojiSearch(backToPanel: true) }
            } else {
                if repeatCount > 14 { q = "" } else { q.removeLast() }
                emojiQuery = q
                showEmojiSearch()
            }
            return
        }
        autoSpace = false
        lastSpace = 0
        if repeatCount == 0, let lc = lastCorrection, before.hasSuffix(lc.corrected + lc.suffix) {
            // borrar justo después de una autocorrección la deshace
            for _ in 0..<(lc.corrected.count + lc.suffix.count) { proxy.deleteBackward() }
            proxy.insertText(lc.original + lc.keep)
            pendingReject = (lc.original, lc.corrected, before)
            if !lc.keep.isEmpty { noRetroAt = before }
            lastCorrection = nil
            wordTouches = []
            refreshSuggestions()
            return
        }
        lastCorrection = nil
        if repeatCount > 14 {
            // tras un rato manteniendo, borra palabras enteras
            var n = 0
            let b = before
            for ch in b.reversed() {
                if ch.isWhitespace && n == 0 { n += 1; continue }
                if !ch.isLetter && !ch.isNumber && n > 0 { break }
                if ch.isWhitespace { break }
                n += 1
            }
            for _ in 0..<max(n, 1) { proxy.deleteBackward() }
            wordTouches = []
        } else {
            proxy.deleteBackward()
            if !wordTouches.isEmpty { wordTouches.removeLast() }
        }
        updateShift()
        refreshSuggestions()
    }

    func kbDismiss() { dismissKeyboard() }

    func kbMoveCursor(_ offset: Int) {
        trackpadColumn = nil
        proxy.adjustTextPosition(byCharacterOffset: offset)
    }

    /// Columna a la que se quiere volver al subir o bajar (como en cualquier editor: al pasar
    /// por una línea corta no se pierde).
    private var trackpadColumn: Int?

    /// Sube o baja el cursor `n` líneas. El teclado no ve el campo, solo el texto de alrededor
    /// del cursor: las líneas son los saltos de línea y, dentro de un párrafo largo, trozos de
    /// un ancho estimado (los caracteres que caben en una línea de un campo de este ancho).
    func kbMoveCursorLines(_ n: Int) {
        let b = Array(proxy.documentContextBeforeInput ?? ""), a = Array(proxy.documentContextAfterInput ?? "")
        let text = b + a, cur = b.count
        let w = max(30, Int(view.bounds.width * 0.6 / 8))
        var lines: [(start: Int, end: Int)] = []
        var s = 0
        for i in 0...text.count where i == text.count || text[i].isNewline {
            var p = s
            repeat { lines.append((p, min(p + w, i))); p += w } while p < i
            s = i + 1
        }
        guard let l = lines.lastIndex(where: { $0.start <= cur }) else { return }
        let t = max(0, min(lines.count - 1, l + n))
        guard t != l else { return }
        let col = trackpadColumn ?? (cur - lines[l].start)
        let target = min(lines[t].start + col, lines[t].end)
        let off = target < cur ? -String(text[target..<cur]).utf16.count : String(text[cur..<target]).utf16.count
        if off != 0 { proxy.adjustTextPosition(byCharacterOffset: off) }
        trackpadColumn = col
    }

    private var kbTrackpadActive = false
    func kbTrackpad(active: Bool) {
        kbTrackpadActive = active
        trackpadColumn = nil
        UIView.animate(withDuration: 0.15) { self.bar.alpha = active ? 0.3 : 1 }
        if !active {
            wordTouches = []
            updateShift()
            refreshSuggestions()
        }
    }

    func kbModeChanged(split: Bool) {
        defaults.set(split, forKey: "dividido")
        updateHeight()
    }

    /// Alto mientras se divide o se junta: el mayor de los dos modos, fijo durante todo el
    /// gesto (las teclas van pegadas abajo, así nada se corta). Cambiar el alto en cada
    /// fotograma obliga a iPadOS a redimensionar la ventana del teclado y la app de detrás,
    /// y la animación iba a trompicones. Al terminar, updateHeight() pone el del modo final.
    func kbMorphHeight(_ progress: CGFloat) {
        let w = view.bounds.width > 0 ? view.bounds.width : UIScreen.main.bounds.width
        let hf = barH + KeyboardView.keysHeight(width: w, split: false)
        let hs = barH + KeyboardView.keysHeight(width: w, split: true)
        let target = max(hf, hs).rounded()
        if heightConstraint?.constant != target { heightConstraint?.constant = target }
    }

    func kbLayerChanged() {
        if kb.layer_ == .letters { updateShift() }
    }

    func kbLetterProbabilities() -> [String: Float] {
        guard kb.layer_ == .letters, emojiQuery == nil else { return [:] }
        return engine.letterProbabilities(prefix: currentWord())
    }

    func kbFeedback(_ kind: Int) {
        guard hasFullAccess else { return }
        if Ajustes.on(Ajustes.sonido) { AudioServicesPlaySystemSound(kind == 1 ? 1155 : (kind == 2 ? 1156 : 1104)) }
        if Ajustes.on(Ajustes.vibracion) { haptic.impactOccurred(intensity: 0.6) }
    }

    // MARK: barra de sugerencias

    private func pick(_ s: Suggestion) {
        if let a = s.action { backup(a); return }
        if let f = s.forget {
            engine.forget(f)
            showBarMessage("✓ «\(f)» olvidada")
            return
        }
        if s.dismiss { barMessageToken += 1; refreshSuggestions(); return }
        if s.emoji { pickEmoji(s.text); return }
        let word = currentWord()
        let prevWord = wordBefore(dropping: word.count)
        for _ in 0..<word.count { proxy.deleteBackward() }
        proxy.insertText(s.text + " ")
        autoSpace = true
        if let p = prevWord { engine.learnPair(p, s.text) }
        if s.quoted {
            engine.learnRejected(s.text, corrected: nil, deliberate: true)
        } else {
            engine.learn(s.text)
        }
        lastCorrection = nil
        wordTouches = []
        lastSpace = 0
        updateShift()
        refreshSuggestions()
    }

    /// Los emojis para la barra (hasta 3). Escribiendo una palabra: los que van con ella. Tras
    /// un espacio: los que sueles poner tú tras la palabra anterior, luego los que predice el
    /// modelo por la frase entera («qué ganas de verte» → 😍) y luego los que van con la
    /// palabra anterior.
    ///
    /// Los de las palabras clave y los tuyos solo donde usas emojis (`emojisHere`), como Apple:
    /// en Mail no, en WhatsApp sí. Los del modelo siempre: en texto serio casi nunca pasan del
    /// umbral.
    private func emojiSuggestions(word: String) -> [String] {
        let here = emojisHere
        let en = engine.englishActive
        if !word.isEmpty { return here ? Emojis.para(word, ingles: en) : [] }
        guard here else { return Emojis.juntar([engine.nextEmojis()]) }
        let prev = wordBefore(dropping: 0)
        return Emojis.juntar([prev.map { Emojis.tuyosPara($0) } ?? [], engine.nextEmojis(),
                              prev.map { Emojis.para($0, ingles: en) } ?? []])
    }

    /// La «huella» del campo: cómo lo ha configurado la app. Distingue p. ej. Mail, Mensajes y
    /// WhatsApp (ver `Emojis.puesto(en:)`).
    private var fieldKey: String {
        let p = proxy
        var parts: [Int] = [(p.keyboardType ?? .default).rawValue, (p.returnKeyType ?? .default).rawValue]
        parts.append((p.autocapitalizationType ?? .sentences).rawValue)
        parts.append((p.autocorrectionType ?? .default).rawValue)
        parts.append((p.spellCheckingType ?? .default).rawValue)
        parts.append((p.smartQuotesType ?? .default).rawValue)
        parts.append((p.enablesReturnKeyAutomatically ?? false) ? 1 : 0)
        let content: String = (p.textContentType ?? nil)?.rawValue ?? ""
        return parts.map { String($0) }.joined(separator: ".") + "." + content
    }

    /// ¿Se sugieren emojis aquí? Si has puesto emojis en campos como este, si la tecla de intro
    /// es «Enviar» (un chat) o si ya hay un emoji en lo que llevas escrito.
    private var emojisHere: Bool {
        if Emojis.usasEn(fieldKey) || proxy.returnKeyType == .send { return true }
        return before.suffix(200).unicodeScalars.contains { $0.properties.isEmojiPresentation }
    }

    /// Los emojis van juntos en el último hueco de la barra, como en el iPhone: se quita la
    /// sugerencia menos probable (nunca la corrección marcada ni lo que has escrito tal cual).
    private func placeEmojis(_ es: [String], in s: inout [Suggestion]) {
        guard !es.isEmpty else { return }
        if s.count >= 3 {
            guard let i = s.lastIndex(where: { !$0.highlighted && !$0.quoted }) else { return }
            s.remove(at: i)
        }
        s += es.map { Suggestion(title: $0, text: $0, emoji: true) }
    }

    /// Emoji de la barra: va detrás de la palabra («gracias 🙏 »), que se queda como está.
    private func pickEmoji(_ e: String) {
        let word = currentWord()
        if !word.isEmpty {
            if let p = wordBefore(dropping: word.count) { engine.learnPair(p, word) }
            engine.learn(word)
            proxy.insertText(" ")
            Emojis.aprender(e, tras: word)
        } else if let p = wordBefore(dropping: 0) {
            Emojis.aprender(e, tras: p)
        }
        proxy.insertText(e + " ")
        Emojis.usado(e)
        Emojis.puesto(en: fieldKey)
        autoSpace = true
        lastCorrection = nil
        wordTouches = []
        lastSpace = 0
        updateShift()
        refreshSuggestions()
    }

    /// Mantener pulsada una sugerencia: si es una palabra aprendida, ofrece olvidarla.
    private func offerForget(_ s: Suggestion) {
        guard s.action == nil, s.forget == nil, !s.dismiss, !s.emoji, !s.text.isEmpty else { return }
        if hasFullAccess && Ajustes.on(Ajustes.vibracion) { haptic.impactOccurred(intensity: 0.9) }
        guard engine.canForget(s.text) else {
            showBarMessage("«\(s.text)» no la ha aprendido de ti")
            return
        }
        barMessageToken += 1
        bar.set([Suggestion(title: "Olvidar «\(s.text)»", text: "", highlighted: true, forget: s.text),
                 Suggestion(title: "Cancelar", text: "", dismiss: true)])
    }

    /// Un aviso en la barra que se quita solo.
    private func showBarMessage(_ t: String) {
        bar.set([Suggestion(title: t, text: "", dismiss: true)])
        barMessageToken += 1
        let tok = barMessageToken
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) { [weak self] in
            guard let self = self, self.barMessageToken == tok else { return }
            self.refreshSuggestions()
        }
    }

    // MARK: qué sabe el teclado del campo (prueba)

    /// La conversación en la que escribes, si la app la da (iPadOS 18.4+: Mail y Mensajes la
    /// dan al teclado de Apple para las respuestas inteligentes; no está claro si llega a
    /// teclados de terceros): «correo 5 msj hilo ab12cd», «chat ...» o «nada».
    private func conversationInfo() -> String {
        #if compiler(>=6.1)
        if #available(iOS 18.4, *) {
            guard let c = proxy.conversationContext ?? nil else { return "nada" }
            let cls = String(describing: type(of: c))
            let kind = cls.contains("Mail") ? "correo" : cls.contains("Message") ? "chat" : cls
            return "\(kind) \(c.entries.count) msj hilo \(c.threadIdentifier.prefix(6))"
        }
        return "nada (iPadOS < 18.4)"
        #else
        return "? (compilado sin SDK 18.4)"
        #endif
    }

    /// Mantener pulsado el botón de emojis: qué sabe el teclado del campo donde escribes
    /// (conversación, tipo de teclado, tecla de intro...). Para ver en qué se diferencian
    /// Mail y WhatsApp y decidir cuándo sugerir emojis. Con acceso completo se copia todo.
    private func showFieldInfo() {
        func name(_ names: [String], _ i: Int) -> String { i >= 0 && i < names.count ? names[i] : "\(i)" }
        let conv = conversationInfo()
        let kb = name(["normal", "ascii", "num+punt", "url", "numérico", "teléfono", "nombre+tel", "email",
                       "decimal", "twitter", "búsqueda", "ascii-num"], (proxy.keyboardType ?? .default).rawValue)
        let ret = name(["intro", "ir", "google", "unirse", "siguiente", "ruta", "buscar", "enviar", "yahoo",
                        "ok", "emergencia", "continuar"], (proxy.returnKeyType ?? .default).rawValue)
        let content = (proxy.textContentType ?? nil)?.rawValue ?? "-"
        let caps = name(["no", "palabras", "frases", "todo"], (proxy.autocapitalizationType ?? .sentences).rawValue)
        let corr = name(["auto", "no", "sí"], (proxy.autocorrectionType ?? .default).rawValue)
        let spell = name(["auto", "no", "sí"], (proxy.spellCheckingType ?? .default).rawValue)
        let quotes = name(["auto", "no", "sí"], (proxy.smartQuotesType ?? .default).rawValue)
        let autoRet = (proxy.enablesReturnKeyAutomatically ?? false) ? "sí" : "no"
        let before = proxy.documentContextBeforeInput ?? ""
        let doc = proxy.documentIdentifier.uuidString.prefix(4)
        let lines = [
            "Conversación: \(conv)",
            "Teclado: \(kb) · Intro: \(ret) · Contenido: \(content)",
            "Mayús: \(caps) · Corrección: \(corr) · Ortografía: \(spell) · Comillas: \(quotes)",
            "Intro solo con texto: \(autoRet) · Texto antes: \(before.count) letras, \(before.contains("\n") ? "varias líneas" : "una línea") · Doc: \(doc)",
            "Emojis aquí: \(emojisHere ? "sí" : "no") (\(Emojis.usosEn(fieldKey)) puestos) · Huella: \(fieldKey)",
            "iPadOS \(UIDevice.current.systemVersion)",
        ]
        if hasFullAccess { UIPasteboard.general.string = lines.joined(separator: "\n") }
        bar.set([
            Suggestion(title: "Conv: \(conv)", text: "", dismiss: true),
            Suggestion(title: "\(kb) · \(ret) · \(content)", text: "", dismiss: true),
            Suggestion(title: "Emojis aquí: \(emojisHere ? "sí" : "no") (\(Emojis.usosEn(fieldKey)))"
                       + (hasFullAccess ? " · copiado ✓" : ""), text: "", dismiss: true),
        ])
        barMessageToken += 1
        let tok = barMessageToken
        DispatchQueue.main.asyncAfter(deadline: .now() + 8) { [weak self] in
            guard let self = self, self.barMessageToken == tok else { return }
            self.refreshSuggestions()
        }
    }

    // MARK: panel de emojis

    private func toggleEmojiPanel() {
        if let p = emojiPanel, !p.isHidden { hideEmojiPanel() } else { showEmojiPanel() }
    }

    private func showEmojiPanel() {
        let p: EmojiPanel
        if let e = emojiPanel {
            p = e
        } else {
            p = EmojiPanel()
            p.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(p)
            NSLayoutConstraint.activate([
                p.topAnchor.constraint(equalTo: kb.topAnchor),
                p.bottomAnchor.constraint(equalTo: kb.bottomAnchor),
                p.leadingAnchor.constraint(equalTo: kb.leadingAnchor),
                p.trailingAnchor.constraint(equalTo: kb.trailingAnchor),
            ])
            p.onInsert = { [weak self] e in self?.insertEmoji(e) }
            p.onDelete = { [weak self] in self?.emojiDelete() }
            p.onClose = { [weak self] in self?.hideEmojiPanel() }
            emojiPanel = p
        }
        p.reload()
        p.isHidden = false
        kb.isHidden = true
        bar.setSearch(nil, results: [])
    }

    private func hideEmojiPanel() {
        guard let p = emojiPanel, !p.isHidden else { return }
        p.isHidden = true
        kb.isHidden = false
        updateShift()
        refreshSuggestions()
    }

    // MARK: buscar emojis

    /// Lo que se busca (nil si no se busca). Mientras, las letras escriben aquí y no en el
    /// campo, y la barra enseña lo buscado y los resultados, como en el iPhone.
    private var emojiQuery: String?
    /// Lo que ha encontrado la IA para una búsqueda (llega un poco después).
    private var emojiAI: (query: String, found: [String], done: Bool) = ("", [], false)
    /// Si la IA tarda, los resultados por palabras salen solos pasado este rato.
    private var emojiAIWait: DispatchWorkItem?

    private func startEmojiSearch() {
        emojiQuery = ""
        emojiAI = ("", [], false)
        emojiPanel?.isHidden = true
        kb.isHidden = false
        if kb.shift == .on { kb.shift = .off }
        kb.enterLabel = "✓"     // como en Apple: acaba la búsqueda
        kb.enterBlue = true
        showEmojiSearch()
    }

    private func endEmojiSearch(backToPanel: Bool) {
        guard emojiQuery != nil else { return }
        emojiQuery = nil
        bar.set([])
        updateAppearance()      // la tecla intro vuelve a ser la del campo
        if backToPanel {
            showEmojiPanel()
        } else {
            updateShift()
            refreshSuggestions()
        }
    }

    /// Resultados: por palabras («pizz» → 🍕, en español, en inglés o el país de una bandera)
    /// y luego lo que encuentra la IA («finde» → 🤙 🍻). Sin nada escrito, los recientes.
    private func showEmojiSearch() {
        guard let q = emojiQuery else { return }
        let t = q.trimmingCharacters(in: .whitespaces)
        if t.isEmpty {
            bar.setSearch(q, results: Emojis.recientes)
            return
        }
        // los resultados cambian una sola vez por búsqueda: se espera a la IA (unas decenas de
        // milisegundos) para no enseñar primero los de palabras y luego añadir los suyos
        if emojiAI.query == t && emojiAI.done {
            bar.setSearch(q, results: Emojis.unir([Emojis.buscar(t), emojiAI.found]))
            return
        }
        bar.setSearch(q, results: nil)      // lo escrito ya, los resultados de antes un momento
        guard emojiAI.query != t else { return }
        emojiAI = (t, [], false)
        engine.searchEmojis(t) { [weak self] found in
            guard let self = self, self.emojiAI.query == t, !self.emojiAI.done else { return }
            self.emojiAI = (t, found, true)
            if self.emojiQuery?.trimmingCharacters(in: .whitespaces) == t { self.showEmojiSearch() }
        }
        emojiAIWait?.cancel()
        let w = DispatchWorkItem { [weak self] in
            guard let self = self, self.emojiAI.query == t, !self.emojiAI.done else { return }
            self.emojiAI.done = true          // sin la IA: solo por palabras
            if self.emojiQuery?.trimmingCharacters(in: .whitespaces) == t { self.showEmojiSearch() }
        }
        emojiAIWait = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: w)
    }

    private func insertEmoji(_ e: String) {
        // el emoji que pones tras una palabra («vamos 💪») se aprende para sugerirlo
        let b = before
        let trimmed = b.hasSuffix("  ") ? "" : (b.hasSuffix(" ") ? String(b.dropLast()) : b)
        let w = String(trimmed.reversed().prefix { $0.isLetter }.reversed())
        if !w.isEmpty { Emojis.aprender(e, tras: w) }
        proxy.insertText(e)
        Emojis.usado(e)
        Emojis.puesto(en: fieldKey)
        autoSpace = false
        lastCorrection = nil
        wordTouches = []
        lastSpace = 0
        kbFeedback(0)
        refreshSuggestions()
    }

    private func emojiDelete() {
        proxy.deleteBackward()
        autoSpace = false
        lastCorrection = nil
        wordTouches = []
        kbFeedback(1)
        refreshSuggestions()
    }

    /// Copiar o restaurar lo aprendido (ver Backup). Lo que pasa se escribe en el campo.
    private func backup(_ a: Backup.Action) {
        guard hasFullAccess else {
            proxy.insertText(" — activa «Permitir acceso total» en Ajustes para usar el portapapeles")
            return
        }
        switch a {
        case .export:
            engine.save()
            touchModel.save()
            guard let json = Backup.export() else { proxy.insertText(" — no se ha podido copiar"); return }
            UIPasteboard.general.string = json
            proxy.insertText(" ✓ copiado. Ahora pulsa «Guardar en Archivos»")
        case .restore:
            guard let s = UIPasteboard.general.string, let n = Backup.restore(s) else {
                proxy.insertText(" — el portapapeles no tiene una copia del teclado")
                return
            }
            engine.reloadLearned()
            touchModel.load()
            kb.split = defaults.bool(forKey: "dividido")
            proxy.insertText(" ✓ restaurado: \(n) palabras tuyas")
        }
        refreshSuggestions()
    }

    private func paste() {
        guard hasFullAccess, let s = UIPasteboard.general.string, !s.isEmpty else { return }
        proxy.insertText(s)
        wordTouches = []
        refreshSuggestions()
    }
}
