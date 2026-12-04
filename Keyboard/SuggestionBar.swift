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
        apply()
    }

    required init?(coder: NSCoder) { fatalError() }

    func set(_ s: [Suggestion]) {
        items = s
        apply()
    }

    private func apply() {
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

    @objc private func emojiTapped() { onEmoji?() }

    @objc private func emojiLongPress(_ g: UILongPressGestureRecognizer) {
        if g.state == .began { onEmojiLongPress?() }
    }

    @objc private func longPress(_ g: UILongPressGestureRecognizer) {
        guard g.state == .began, let b = g.view, b.tag < items.count else { return }
        onLongPress?(items[b.tag])
    }
}
