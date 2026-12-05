import UIKit

/// Barra de predicción de arriba: tres huecos, el botón de emojis y el de pegar. Si hay
/// emojis sugeridos (van al final de la lista), comparten el último hueco, como en el iPhone.
final class SuggestionBar: UIView {
    var onPick: ((Suggestion) -> Void)?
    var onPaste: (() -> Void)?
    var onEmoji: (() -> Void)?
    /// Mantener pulsada una sugerencia (para olvidar una palabra aprendida), con su sitio en la barra.
    var onLongPress: ((Suggestion, CGRect) -> Void)?
    /// La sugerencia con el menú abierto: resaltada y las demás apagadas (nil: todas normales).
    var focusedIndex: Int? { didSet { if oldValue != focusedIndex { UIView.animate(withDuration: 0.2) { self.apply() } } } }

    // aviso que se va solo («más» olvidada): una cápsula con icono en el centro de la barra
    private let toast = UIView()
    private let toastIcon = UIImageView()
    private let toastLabel = UILabel()
    private var toastToken = 0
    private var toastShown = false

    private var buttons: [UIButton] = []
    private var separators: [UIView] = []
    private let pasteButton = UIButton(type: .system)
    private let emojiButton = UIButton(type: .system)
    private var items: [Suggestion] = []

    // búsqueda de emojis, como en el teclado de Apple: el campo «Buscar emoji» a la derecha y
    // los resultados a la izquierda
    var onSearchPick: ((String) -> Void)?
    var onSearchStart: (() -> Void)?
    var onSearchClear: (() -> Void)?
    /// La ✕ de fuera del campo: deja los emojis y vuelve al teclado.
    var onSearchClose: (() -> Void)?
    private(set) var searching = false
    /// Escribiendo en la búsqueda. Si no (panel de emojis abierto), solo se ve el campo.
    private var searchActive = false
    private var searchQuery = ""
    private let searchField = UIView()
    private let searchIcon = UIImageView()
    private let searchText = UILabel()
    private let searchCaret = UIView()
    private let searchClear = UIButton(type: .system)
    /// el botón de cerrar de iOS (la ✕ en un círculo gris de las hojas del sistema)
    private let searchClose = UIButton(type: .close)
    private let searchScroll = ScrollConBotones()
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
        addSubview(emojiButton)
        searchField.layer.cornerRadius = 10
        searchField.layer.cornerCurve = .continuous
        searchIcon.image = UIImage(systemName: "magnifyingglass", withConfiguration: UIImage.SymbolConfiguration(pointSize: 16))
        searchIcon.contentMode = .center
        searchField.addSubview(searchIcon)
        searchText.font = .systemFont(ofSize: 17)
        searchText.lineBreakMode = .byTruncatingHead
        searchField.addSubview(searchText)
        searchCaret.layer.cornerRadius = 1
        searchField.addSubview(searchCaret)
        searchClear.setImage(UIImage(systemName: "xmark.circle.fill", withConfiguration: UIImage.SymbolConfiguration(pointSize: 15)), for: .normal)
        searchClear.addTarget(self, action: #selector(searchClearTapped), for: .touchUpInside)
        searchField.addSubview(searchClear)
        searchField.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(searchFieldTapped)))
        addSubview(searchField)
        searchClose.addTarget(self, action: #selector(searchCloseTapped), for: .touchUpInside)
        addSubview(searchClose)
        searchScroll.showsHorizontalScrollIndicator = false
        searchScroll.delaysContentTouches = false
        searchScroll.canCancelContentTouches = true
        searchScroll.alwaysBounceHorizontal = true
        addSubview(searchScroll)
        searchEmpty.font = .systemFont(ofSize: 15)
        searchScroll.addSubview(searchEmpty)
        toast.layer.cornerCurve = .continuous
        toast.alpha = 0
        toast.isUserInteractionEnabled = false
        toastIcon.contentMode = .center
        toast.addSubview(toastIcon)
        toastLabel.font = .systemFont(ofSize: 16)
        toast.addSubview(toastLabel)
        addSubview(toast)
        apply()
    }

    /// Búsqueda de emojis, como en el teclado de Apple: el campo «Buscar emoji» a la derecha y
    /// los resultados a la izquierda (se desplazan). Con `query` nil (panel de emojis abierto)
    /// solo se ve el campo, y tocarlo empieza la búsqueda. Con `results` nil se quedan los que
    /// había (mientras llegan los nuevos). `set(_:)` vuelve a las sugerencias.
    func setSearch(_ query: String?, results: [String]?) {
        let wasSearching = searching
        searching = true
        searchActive = query != nil
        searchQuery = query ?? ""
        if searchQuery.isEmpty {
            searchText.text = "Buscar emoji"
            searchText.textColor = theme.secondaryText
        } else {
            searchText.text = searchQuery
            searchText.textColor = theme.barText
        }
        searchClear.isHidden = searchQuery.isEmpty
        searchCaret.isHidden = !searchActive
        if searchActive { blinkCaret() } else { searchCaret.layer.removeAllAnimations() }
        if !wasSearching { searchButtons.forEach { $0.removeFromSuperview() }; searchButtons = [] }
        if let results = results {
            updateSearchResults(Array(results.prefix(60)))
            searchEmpty.text = results.isEmpty && !searchQuery.trimmingCharacters(in: .whitespaces).isEmpty
                ? "Sin resultados" : nil
        }
        apply()
    }

    private func blinkCaret() {
        guard searchCaret.layer.animation(forKey: "parpadeo") == nil else { return }
        let a = CAKeyframeAnimation(keyPath: "opacity")
        a.values = [1, 1, 0, 0]
        a.keyTimes = [0, 0.5, 0.5, 1]
        a.duration = 1
        a.repeatCount = .infinity
        searchCaret.layer.add(a, forKey: "parpadeo")
    }

    private static let searchCell: CGFloat = 46

    /// Dónde va el resultado `i` (centro y tamaño, para poder animarlo con escala).
    private func searchSlot(_ i: Int) -> (center: CGPoint, size: CGSize) {
        let w = SuggestionBar.searchCell, h = max(10, bounds.height - 4)
        return (CGPoint(x: CGFloat(i) * w + w / 2, y: 2 + h / 2), CGSize(width: w, height: h))
    }

    /// Cambia los resultados con animación, como en el teclado de Apple: en cada hueco que
    /// cambia, el emoji de antes se encoge y se desvanece y el nuevo crece en su sitio, como
    /// una ola de izquierda a derecha. Los huecos que no cambian se quedan quietos.
    private func updateSearchResults(_ results: [String]) {
        var next: [UIButton] = []
        var changed = false
        for i in 0..<max(results.count, searchButtons.count) {
            let old = i < searchButtons.count ? searchButtons[i] : nil
            let new = i < results.count ? results[i] : nil
            if let o = old, let e = new, o.title(for: .normal) == e { next.append(o); continue }
            changed = true
            let delay = Double(min(i, 24)) * 0.008
            if let o = old {
                UIView.animate(withDuration: 0.14, delay: delay, options: [.beginFromCurrentState], animations: {
                    o.alpha = 0
                    o.transform = CGAffineTransform(scaleX: 0.2, y: 0.2)
                }, completion: { _ in o.removeFromSuperview() })
            }
            if let e = new {
                let b = UIButton(type: .custom)
                b.setTitle(e, for: .normal)
                b.titleLabel?.font = .systemFont(ofSize: 27)
                b.addTarget(self, action: #selector(searchPicked(_:)), for: .touchUpInside)
                let s = searchSlot(i)
                b.bounds = CGRect(origin: .zero, size: s.size)
                b.center = s.center
                b.alpha = 0
                b.transform = CGAffineTransform(scaleX: 0.2, y: 0.2)
                searchScroll.addSubview(b)
                UIView.animate(withDuration: 0.42, delay: delay + 0.07, usingSpringWithDamping: 0.6,
                               initialSpringVelocity: 0.6, options: [.allowUserInteraction], animations: {
                    b.alpha = 1
                    b.transform = .identity
                })
                next.append(b)
            }
        }
        searchButtons = next
        searchScroll.contentSize = CGSize(width: CGFloat(next.count) * SuggestionBar.searchCell, height: bounds.height)
        if changed { searchScroll.setContentOffset(.zero, animated: true) }
    }

    required init?(coder: NSCoder) { fatalError() }

    func set(_ s: [Suggestion]) {
        items = s
        searching = false
        apply()
    }

    private func apply() {
        for v in [searchField, searchScroll, searchClose] as [UIView] { v.isHidden = !searching }
        searchField.backgroundColor = theme.barHighlight
        searchIcon.tintColor = theme.secondaryText
        searchClear.tintColor = theme.secondaryText
        searchCaret.backgroundColor = theme.accent
        searchEmpty.textColor = theme.secondaryText
        if searching {
            ((buttons as [UIView]) + separators + [pasteButton, emojiButton]).forEach { $0.isHidden = true }
            setNeedsLayout()
            return
        }
        let content: CGFloat = toastShown ? 0 : 1
        for (i, b) in buttons.enumerated() {
            if i < items.count {
                let it = items[i]
                b.isHidden = false
                b.setTitle(it.title, for: .normal)
                let size: CGFloat = it.emoji ? 25 : (it.action != nil ? 16 : 18)
                let weight: UIFont.Weight = it.highlighted && it.action == nil && !it.emoji ? .semibold : .regular
                b.titleLabel?.font = UIFont.systemFont(ofSize: size, weight: weight)
                b.setTitleColor(theme.barText, for: .normal)
                b.backgroundColor = it.highlighted || focusedIndex == i ? theme.barHighlight : .clear
                // la copia de seguridad: cápsula con icono, como un botón de iOS
                if let a = it.action {
                    let sym = a == .export ? "doc.on.doc" : "arrow.down.doc"
                    b.setImage(UIImage(systemName: sym, withConfiguration: UIImage.SymbolConfiguration(pointSize: 15)), for: .normal)
                    b.tintColor = theme.barText
                    b.imageEdgeInsets = UIEdgeInsets(top: 0, left: -4, bottom: 0, right: 4)
                    b.titleEdgeInsets = UIEdgeInsets(top: 0, left: 4, bottom: 0, right: -4)
                } else {
                    b.setImage(nil, for: .normal)
                    b.imageEdgeInsets = .zero
                    b.titleEdgeInsets = .zero
                }
                b.alpha = content * (focusedIndex == nil || focusedIndex == i ? 1 : 0.3)
            } else {
                b.isHidden = true
            }
        }
        for v in separators {
            v.backgroundColor = theme.barSeparator
            v.alpha = content * (focusedIndex == nil ? 1 : 0)
        }
        pasteButton.alpha = content
        emojiButton.alpha = content
        toast.backgroundColor = theme.barHighlight
        toastLabel.textColor = theme.barText
        pasteButton.tintColor = theme.barText
        emojiButton.tintColor = theme.barText
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let b = bounds
        if searching {
            // el campo a la derecha (un tercio) con la ✕ de cerrar detrás, los resultados a su izquierda
            let fw = min(400, max(220, b.width * 0.34))
            let closeW: CGFloat = 40
            let f = CGRect(x: b.width - closeW - fw - 4, y: 6, width: fw, height: b.height - 12)
            searchField.frame = f
            searchClose.frame = CGRect(x: b.width - closeW + 2, y: (b.height - 30) / 2, width: 30, height: 30)
            searchIcon.frame = CGRect(x: 6, y: 0, width: 28, height: f.height)
            searchClear.frame = CGRect(x: fw - 34, y: 0, width: 32, height: f.height)
            let tx: CGFloat = 36, tw = fw - tx - 36
            let textW = searchQuery.isEmpty ? 0 : min(tw, searchText.sizeThatFits(CGSize(width: 1000, height: f.height)).width)
            // el cursor va delante del texto de ejemplo y detrás de lo escrito
            searchText.frame = CGRect(x: tx + (searchQuery.isEmpty && searchActive ? 3 : 0), y: 0, width: tw, height: f.height)
            searchCaret.frame = CGRect(x: tx + textW + 1, y: (f.height - 22) / 2, width: 2, height: 22)
            searchScroll.frame = CGRect(x: 4, y: 0, width: f.minX - 10, height: b.height)
            // los resultados los coloca updateSearchResults (animados); aquí solo si cambia el alto
            if let first = searchButtons.first, first.bounds.height != searchSlot(0).size.height {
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
            if i < words, i < items.count, items[i].action != nil {
                // botón de la copia de seguridad: cápsula a su medida, centrada
                let fit = min(total, btn.sizeThatFits(CGSize(width: total, height: b.height)).width + 44)
                btn.frame = CGRect(x: (b.width - fit) / 2, y: 6, width: fit, height: b.height - 12)
                btn.layer.cornerRadius = btn.frame.height / 2
            } else if i < words {
                btn.frame = CGRect(x: x0 + CGFloat(i) * w + 3, y: 5, width: w - 6, height: b.height - 10)
                btn.layer.cornerRadius = 8
            } else if i < words + emojis {
                // los emojis, repartidos en el último hueco
                let ew = w / CGFloat(emojis)
                btn.frame = CGRect(x: x0 + 2 * w + CGFloat(i - words) * ew + 2, y: 5, width: ew - 4, height: b.height - 10)
            } else {
                btn.isHidden = true
            }
        }
        layoutToast()
        func occupied(_ s: Int) -> Bool { s < words || (s == 2 && emojis > 0) }
        func lit(_ s: Int) -> Bool { s < words && items[s].highlighted }
        for (i, v) in separators.enumerated() {
            let visible = occupied(i) && occupied(i + 1) && !lit(i) && !lit(i + 1)
            v.isHidden = !visible
            v.frame = CGRect(x: x0 + CGFloat(i + 1) * w - 0.5, y: b.height * 0.28, width: 1, height: b.height * 0.44)
        }
    }

    /// La sugerencia que ocupa ese sitio de la barra (el de `onLongPress`).
    func index(at r: CGRect) -> Int? {
        buttons.firstIndex { !$0.isHidden && $0.frame == r }
    }

    private func layoutToast() {
        let tw = min(bounds.width - 100, toastLabel.sizeThatFits(CGSize(width: 1000, height: 30)).width)
        let h = max(10, bounds.height - 12), w = tw + 20 + 8 + 2 * 14
        toast.bounds = CGRect(x: 0, y: 0, width: w, height: h)
        toast.center = CGPoint(x: bounds.midX, y: bounds.midY)
        toast.layer.cornerRadius = h / 2
        toastIcon.frame = CGRect(x: 14, y: 0, width: 20, height: h)
        toastLabel.frame = CGRect(x: 14 + 20 + 8, y: 0, width: tw, height: h)
    }

    /// Aviso que se va solo: una cápsula con icono que entra con un muelle mientras las
    /// sugerencias se desvanecen, y al rato se va con un fundido.
    func showToast(_ text: String, symbol: String, tint: UIColor) {
        toastToken += 1
        let tok = toastToken
        toastLabel.text = text
        toastIcon.image = UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: 15, weight: .semibold))
        toastIcon.tintColor = tint
        layoutToast()
        if !toastShown { toast.transform = CGAffineTransform(scaleX: 0.85, y: 0.85) }
        toastShown = true
        UIView.animate(withDuration: 0.38, delay: 0, usingSpringWithDamping: 0.75, initialSpringVelocity: 0.3,
                       options: [.allowUserInteraction]) {
            self.toast.alpha = 1
            self.toast.transform = .identity
            self.apply()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) { [weak self] in
            guard let self = self, self.toastToken == tok else { return }
            self.toastShown = false
            UIView.animate(withDuration: 0.25) {
                self.toast.alpha = 0
                self.apply()
            }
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

    @objc private func searchClearTapped() { onSearchClear?() }

    @objc private func searchCloseTapped() { onSearchClose?() }

    @objc private func searchFieldTapped() {
        if !searchActive { onSearchStart?() }
    }

    @objc private func emojiTapped() { onEmoji?() }

    @objc private func longPress(_ g: UILongPressGestureRecognizer) {
        guard g.state == .began, let b = g.view, b.tag < items.count else { return }
        onLongPress?(items[b.tag], b.frame)
    }
}

/// Lista de resultados de la búsqueda de emojis. Por defecto UIScrollView no le quita el toque a un
/// botón (UIControl), y como casi toda la lista son botones no había forma de desplazarla: así, en
/// cuanto el dedo arrastra, la lista se desplaza y el emoji no se pone; un toque sin mover lo pone.
private final class ScrollConBotones: UIScrollView {
    override func touchesShouldCancel(in view: UIView) -> Bool { true }
}
