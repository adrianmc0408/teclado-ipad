import UIKit

/// Barra de predicción de arriba: tres huecos, el botón de emojis y el de pegar. Si hay
/// emojis sugeridos (van al final de la lista), comparten el último hueco, como en el iPhone.
final class SuggestionBar: UIView {
    var onPick: ((Suggestion) -> Void)?
    var onPaste: (() -> Void)?
    var onEmoji: (() -> Void)?
    /// Mantener pulsado el botón de emojis (de momento, ver qué sabe el teclado del campo).
    var onEmojiLongPress: (() -> Void)?
    /// Mantener pulsada una sugerencia (para olvidar una palabra aprendida).
    var onLongPress: ((Suggestion) -> Void)?

    private var buttons: [UIButton] = []
    private var separators: [UIView] = []
    private let pasteButton = UIButton(type: .system)
    private let emojiButton = UIButton(type: .system)
    private var items: [Suggestion] = []

    // búsqueda de emojis: la barra enseña lo buscado y los resultados
    var onSearchPick: ((String) -> Void)?
    var onSearchClose: (() -> Void)?
    private(set) var searching = false
    private let searchField = UILabel()
    private let searchClose = UIButton(type: .system)
    private let searchScroll = UIScrollView()
    private let searchEmpty = UILabel()
    private var searchButtons: [UIButton] = []
    var theme = Theme(dark: false) { didSet { apply() } }
    var showsPaste = false { didSet { if oldValue != showsPaste { setNeedsLayout() } } }
    var showsEmoji = true { didSet { if oldValue != showsEmoji { setNeedsLayout() } } }

    override init(frame: CGRect) {
        super.init(frame: frame)
        // casi transparente y no .clear: iOS no entrega los toques en zonas transparentes de
        // un teclado de terceros (la franja de abajo de la barra es del teclado, ver KeyboardView)
        backgroundColor = KeyboardView.touchableClear
        for i in 0..<5 {      // hasta 3 palabras, o 2 palabras y 3 emojis
            let b = UIButton(type: .custom)
            b.tag = i
            b.titleLabel?.lineBreakMode = .byTruncatingTail
            b.titleLabel?.adjustsFontSizeToFitWidth = true
            b.titleLabel?.minimumScaleFactor = 0.7
            b.addTarget(self, action: #selector(tap(_:)), for: .touchUpInside)
            let lp = UILongPressGestureRecognizer(target: self, action: #selector(longPress(_:)))
            lp.minimumPressDuration = 0.5
            b.addGestureRecognizer(lp)
            b.layer.cornerRadius = 8
            b.layer.cornerCurve = .continuous
            addSubview(b)
            buttons.append(b)
        }
        for _ in 0..<2 {
            let v = UIView()
            addSubview(v)
            separators.append(v)
        }
        let cfg = UIImage.SymbolConfiguration(pointSize: 19, weight: .regular)
        pasteButton.setImage(UIImage(systemName: "doc.on.clipboard", withConfiguration: cfg), for: .normal)
        pasteButton.addTarget(self, action: #selector(pasteTapped), for: .touchUpInside)
        addSubview(pasteButton)
        emojiButton.setImage(UIImage(systemName: "face.smiling", withConfiguration: cfg), for: .normal)
        emojiButton.addTarget(self, action: #selector(emojiTapped), for: .touchUpInside)
        let elp = UILongPressGestureRecognizer(target: self, action: #selector(emojiLongPress(_:)))
        elp.minimumPressDuration = 0.6
        emojiButton.addGestureRecognizer(elp)
        addSubview(emojiButton)
        searchField.layer.cornerRadius = 9
        searchField.layer.cornerCurve = .continuous
        searchField.clipsToBounds = true
        searchField.font = .systemFont(ofSize: 17)
        addSubview(searchField)
        searchClose.setImage(UIImage(systemName: "xmark.circle.fill", withConfiguration: cfg), for: .normal)
        searchClose.addTarget(self, action: #selector(searchCloseTapped), for: .touchUpInside)
        addSubview(searchClose)
        searchScroll.showsHorizontalScrollIndicator = false
        searchScroll.delaysContentTouches = false
        addSubview(searchScroll)
        searchEmpty.font = .systemFont(ofSize: 15)
        searchScroll.addSubview(searchEmpty)
        apply()
    }

    /// Modo búsqueda de emojis: lo que se busca a la izquierda y los resultados al lado (se
    /// desplazan). `set(_:)` vuelve a las sugerencias.
    func setSearch(_ query: String, results: [String]) {
        searching = true
        let t = NSMutableAttributedString()
        let lupa = NSTextAttachment()
        lupa.image = UIImage(systemName: "magnifyingglass")?.withTintColor(theme.secondaryText, renderingMode: .alwaysOriginal)
        t.append(NSAttributedString(string: "  "))
        t.append(NSAttributedString(attachment: lupa))
        t.append(NSAttributedString(string: " "))
        if query.isEmpty {
            t.append(NSAttributedString(string: "Buscar emoji", attributes: [.foregroundColor: theme.secondaryText]))
        } else {
            t.append(NSAttributedString(string: query, attributes: [.foregroundColor: theme.barText]))
        }
        t.append(NSAttributedString(string: "|", attributes: [.foregroundColor: theme.accent]))
        searchField.attributedText = t
        searchField.lineBreakMode = .byTruncatingHead
        updateSearchResults(Array(results.prefix(60)))
        searchEmpty.text = results.isEmpty && !query.trimmingCharacters(in: .whitespaces).isEmpty ? "Sin resultados" : nil
        apply()
    }

    private static let searchCell: CGFloat = 46

    /// Dónde va el resultado `i` (centro y tamaño, para poder animarlo con escala).
    private func searchSlot(_ i: Int) -> (center: CGPoint, size: CGSize) {
        let w = SuggestionBar.searchCell, h = max(10, bounds.height - 4)
        return (CGPoint(x: CGFloat(i) * w + w / 2, y: 2 + h / 2), CGSize(width: w, height: h))
    }

    /// Cambia los resultados con animación, como en el teclado de Apple: los que siguen se
    /// deslizan a su sitio, los nuevos aparecen creciendo uno tras otro y los que sobran se
    /// encogen y se van.
    private func updateSearchResults(_ results: [String]) {
        var old: [String: UIButton] = [:]
        for b in searchButtons { if let t = b.title(for: .normal) { old[t] = b } }
        var next: [UIButton] = []
        var appeared: [UIButton] = []
        for e in results {
            if let b = old.removeValue(forKey: e) {
                next.append(b)
            } else {
                let b = UIButton(type: .custom)
                b.setTitle(e, for: .normal)
                b.titleLabel?.font = .systemFont(ofSize: 27)
                b.addTarget(self, action: #selector(searchPicked(_:)), for: .touchUpInside)
                let s = searchSlot(next.count)
                b.bounds = CGRect(origin: .zero, size: s.size)
                b.center = s.center
                b.alpha = 0
                b.transform = CGAffineTransform(scaleX: 0.3, y: 0.3)
                searchScroll.addSubview(b)
                next.append(b)
                appeared.append(b)
            }
        }
        let gone = Array(old.values)
        searchButtons = next
        searchScroll.contentSize = CGSize(width: CGFloat(next.count) * SuggestionBar.searchCell, height: bounds.height)
        if !gone.isEmpty || !appeared.isEmpty { searchScroll.setContentOffset(.zero, animated: true) }
        UIView.animate(withDuration: 0.18, delay: 0, options: [.beginFromCurrentState, .allowUserInteraction], animations: {
            for b in gone { b.alpha = 0; b.transform = CGAffineTransform(scaleX: 0.3, y: 0.3) }
        }, completion: { _ in gone.forEach { $0.removeFromSuperview() } })
        for (i, b) in next.enumerated() {
            let s = searchSlot(i)
            if let k = appeared.firstIndex(of: b) {
                UIView.animate(withDuration: 0.35, delay: 0.05 + Double(min(k, 12)) * 0.025,
                               usingSpringWithDamping: 0.62, initialSpringVelocity: 0.4,
                               options: [.beginFromCurrentState, .allowUserInteraction], animations: {
                    b.alpha = 1
                    b.transform = .identity
                })
            } else {
                UIView.animate(withDuration: 0.3, delay: 0, usingSpringWithDamping: 0.85, initialSpringVelocity: 0,
                               options: [.beginFromCurrentState, .allowUserInteraction], animations: {
                    b.center = s.center
                    b.bounds = CGRect(origin: .zero, size: s.size)
                    b.alpha = 1
                    b.transform = .identity
                })
            }
        }
    }

    required init?(coder: NSCoder) { fatalError() }

    func set(_ s: [Suggestion]) {
        items = s
        searching = false
        apply()
    }

    private func apply() {
        for v in [searchField, searchClose, searchScroll] as [UIView] { v.isHidden = !searching }
        searchField.backgroundColor = theme.barHighlight
        searchClose.tintColor = theme.secondaryText
        searchEmpty.textColor = theme.secondaryText
        if searching {
            ((buttons as [UIView]) + separators + [pasteButton, emojiButton]).forEach { $0.isHidden = true }
            setNeedsLayout()
            return
        }
        for (i, b) in buttons.enumerated() {
            if i < items.count {
                let it = items[i]
                b.isHidden = false
                b.setTitle(it.title, for: .normal)
                b.titleLabel?.font = it.emoji ? .systemFont(ofSize: 25)
                    : .systemFont(ofSize: 18, weight: it.highlighted ? .semibold : .regular)
                b.setTitleColor(theme.barText, for: .normal)
                b.backgroundColor = it.highlighted ? theme.barHighlight : .clear
            } else {
                b.isHidden = true
            }
        }
        for v in separators { v.backgroundColor = theme.barSeparator }
        pasteButton.tintColor = theme.barText
        emojiButton.tintColor = theme.barText
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let b = bounds
        if searching {
            let fw = min(260, b.width * 0.3)
            searchField.frame = CGRect(x: 10, y: 6, width: fw, height: b.height - 12)
            searchClose.frame = CGRect(x: b.width - 52, y: 0, width: 48, height: b.height)
            searchScroll.frame = CGRect(x: fw + 18, y: 0, width: b.width - fw - 18 - 56, height: b.height)
            // los resultados los coloca updateSearchResults (animados); aquí solo si cambia el alto
            if let f = searchButtons.first, f.bounds.height != searchSlot(0).size.height {
                for (i, btn) in searchButtons.enumerated() {
                    let s = searchSlot(i)
                    btn.bounds = CGRect(origin: .zero, size: s.size)
                    btn.center = s.center
                }
            }
            searchEmpty.frame = CGRect(x: 8, y: 0, width: 200, height: b.height)
            searchScroll.contentSize = CGSize(width: CGFloat(searchButtons.count) * SuggestionBar.searchCell, height: b.height)
            return
        }
        let side: CGFloat = showsPaste || showsEmoji ? 56 : 0
        pasteButton.isHidden = !showsPaste
        pasteButton.frame = CGRect(x: 4, y: 0, width: side, height: b.height)
        emojiButton.isHidden = showsPaste || !showsEmoji
        emojiButton.frame = CGRect(x: 4, y: 0, width: side, height: b.height)
        // en iPad las sugerencias van centradas y no ocupan todo el ancho
        let total = min(b.width - 2 * side - 16, 720)
        let x0 = (b.width - total) / 2
        let w = total / 3
        let words = min(3, items.prefix { !$0.emoji }.count)
        let emojis = words < 3 ? min(3, items.count - words) : 0
        for (i, btn) in buttons.enumerated() {
            if i < words {
                btn.frame = CGRect(x: x0 + CGFloat(i) * w + 3, y: 5, width: w - 6, height: b.height - 10)
            } else if i < words + emojis {
                // los emojis, repartidos en el último hueco
                let ew = w / CGFloat(emojis)
                btn.frame = CGRect(x: x0 + 2 * w + CGFloat(i - words) * ew + 2, y: 5, width: ew - 4, height: b.height - 10)
            } else {
                btn.isHidden = true
            }
        }
        func occupied(_ s: Int) -> Bool { s < words || (s == 2 && emojis > 0) }
        func lit(_ s: Int) -> Bool { s < words && items[s].highlighted }
        for (i, v) in separators.enumerated() {
            let visible = occupied(i) && occupied(i + 1) && !lit(i) && !lit(i + 1)
            v.isHidden = !visible
            v.frame = CGRect(x: x0 + CGFloat(i + 1) * w - 0.5, y: b.height * 0.28, width: 1, height: b.height * 0.44)
        }
    }

    @objc private func tap(_ b: UIButton) {
        guard b.tag < items.count else { return }
        onPick?(items[b.tag])
    }

    @objc private func pasteTapped() { onPaste?() }

    @objc private func searchPicked(_ b: UIButton) {
        if let e = b.title(for: .normal) { onSearchPick?(e) }
    }

    @objc private func searchCloseTapped() { onSearchClose?() }

    @objc private func emojiTapped() { onEmoji?() }

    @objc private func emojiLongPress(_ g: UILongPressGestureRecognizer) {
        if g.state == .began { onEmojiLongPress?() }
    }

    @objc private func longPress(_ g: UILongPressGestureRecognizer) {
        guard g.state == .began, let b = g.view, b.tag < items.count else { return }
        onLongPress?(items[b.tag])
    }
}
