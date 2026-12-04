import UIKit

/// Barra de predicción de arriba: tres sugerencias y el botón de pegar.
final class SuggestionBar: UIView {
    var onPick: ((Suggestion) -> Void)?
    var onPaste: (() -> Void)?

    private var buttons: [UIButton] = []
    private var separators: [UIView] = []
    private let pasteButton = UIButton(type: .system)
    private var items: [Suggestion] = []
    var theme = Theme(dark: false) { didSet { apply() } }
    var showsPaste = false { didSet { if oldValue != showsPaste { setNeedsLayout() } } }

    override init(frame: CGRect) {
        super.init(frame: frame)
        // casi transparente y no .clear: iOS no entrega los toques en zonas transparentes de
        // un teclado de terceros (la franja de abajo de la barra es del teclado, ver KeyboardView)
        backgroundColor = KeyboardView.touchableClear
        for i in 0..<3 {
            let b = UIButton(type: .custom)
            b.tag = i
            b.titleLabel?.lineBreakMode = .byTruncatingTail
            b.titleLabel?.adjustsFontSizeToFitWidth = true
            b.titleLabel?.minimumScaleFactor = 0.7
            b.addTarget(self, action: #selector(tap(_:)), for: .touchUpInside)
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
                b.titleLabel?.font = .systemFont(ofSize: 18, weight: it.highlighted ? .semibold : .regular)
                b.setTitleColor(theme.barText, for: .normal)
                b.backgroundColor = it.highlighted ? theme.barHighlight : .clear
            } else {
                b.isHidden = true
            }
        }
        for v in separators { v.backgroundColor = theme.barSeparator }
        pasteButton.tintColor = theme.barText
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let b = bounds
        let side: CGFloat = showsPaste ? 56 : 0
        pasteButton.isHidden = !showsPaste
        pasteButton.frame = CGRect(x: 4, y: 0, width: side, height: b.height)
        // en iPad las sugerencias van centradas y no ocupan todo el ancho
        let total = min(b.width - 2 * side - 16, 720)
        let x0 = (b.width - total) / 2
        let w = total / 3
        for (i, btn) in buttons.enumerated() {
            btn.frame = CGRect(x: x0 + CGFloat(i) * w + 3, y: 5, width: w - 6, height: b.height - 10)
        }
        for (i, v) in separators.enumerated() {
            let visible = i + 1 < items.count && !items[i].highlighted && !items[i + 1].highlighted
            v.isHidden = !visible
            v.frame = CGRect(x: x0 + CGFloat(i + 1) * w - 0.5, y: b.height * 0.28, width: 1, height: b.height * 0.44)
        }
    }

    /// Diagnóstico de toques: avisa de cada toque nuevo que recibe la barra.
    var onDiagTouch: ((CGPoint) -> Void)?
    private var lastDiagEvent: TimeInterval = -1

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        let v = super.hitTest(point, with: event)
        if v != nil, let e = event, e.type == .touches, e.timestamp != lastDiagEvent {
            lastDiagEvent = e.timestamp     // UIKit puede preguntar varias veces por el mismo toque
            onDiagTouch?(point)
        }
        return v
    }

    @objc private func tap(_ b: UIButton) {
        guard b.tag < items.count else { return }
        onPick?(items[b.tag])
    }

    @objc private func pasteTapped() { onPaste?() }
}
