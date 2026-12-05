import UIKit

/// Menú como los de iOS para una sugerencia (mantenerla pulsada): sale bajo la palabra, encima
/// de las teclas (por arriba está la app, donde un teclado no puede dibujar), crece desde ella
/// con un muelle y se cierra tocando fuera. Cada opción, título a la izquierda e icono a la
/// derecha; las que borran, en rojo.
final class BarMenu: UIView {
    struct Option {
        let title: String
        let symbol: String
        var destructive = false
        let run: () -> Void
    }

    /// Se ha cerrado (por una opción o tocando fuera).
    var onClose: (() -> Void)?

    private let menu = UIView()
    private let options: [Option]
    private static let rowH: CGFloat = 46

    /// `anchor`: la sugerencia, en coordenadas de `parent`. El menú ocupa todo `parent` para
    /// recoger el toque de fuera (que solo cierra, como en iOS).
    init(options: [Option], anchor: CGRect, in parent: UIView) {
        self.options = options
        super.init(frame: parent.bounds)
        autoresizingMask = [.flexibleWidth, .flexibleHeight]
        // casi transparente y no .clear: iOS no entrega los toques en zonas transparentes de un teclado
        backgroundColor = KeyboardView.touchableClear
        let tap = UITapGestureRecognizer(target: self, action: #selector(outside))
        tap.cancelsTouchesInView = false
        addGestureRecognizer(tap)

        menu.backgroundColor = Theme.dyn(.white, UIColor(white: 0.17, alpha: 1))
        menu.layer.cornerRadius = 13
        menu.layer.cornerCurve = .continuous
        menu.layer.shadowColor = UIColor.black.cgColor
        menu.layer.shadowOpacity = 0.22
        menu.layer.shadowRadius = 18
        menu.layer.shadowOffset = CGSize(width: 0, height: 6)
        addSubview(menu)

        let font = UIFont.systemFont(ofSize: 17)
        let textW = options.map { ($0.title as NSString).size(withAttributes: [.font: font]).width }.max() ?? 0
        let w = min(parent.bounds.width - 16, max(220, ceil(textW) + 16 + 44 + 12))
        let h = CGFloat(options.count) * BarMenu.rowH
        let x = min(max(8, anchor.midX - w / 2), parent.bounds.width - w - 8)
        menu.frame = CGRect(x: x, y: anchor.maxY + 4, width: w, height: h)
        menu.layer.shadowPath = UIBezierPath(roundedRect: menu.bounds, cornerRadius: 13).cgPath
        // las filas van dentro de una caja recortada (el menú no recorta, por la sombra)
        let content = UIView(frame: menu.bounds)
        content.layer.cornerRadius = 13
        content.layer.cornerCurve = .continuous
        content.clipsToBounds = true
        menu.addSubview(content)

        for (i, o) in options.enumerated() {
            let row = UIButton(type: .custom)
            row.tag = i
            row.frame = CGRect(x: 0, y: CGFloat(i) * BarMenu.rowH, width: w, height: BarMenu.rowH)
            let color: UIColor = o.destructive ? .systemRed : Theme.dyn(.black, .white)
            let label = UILabel(frame: CGRect(x: 16, y: 0, width: w - 16 - 44, height: BarMenu.rowH))
            label.text = o.title
            label.font = font
            label.textColor = color
            label.lineBreakMode = .byTruncatingMiddle
            row.addSubview(label)
            let icon = UIImageView(image: UIImage(systemName: o.symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: 17)))
            icon.tintColor = color
            icon.contentMode = .center
            icon.frame = CGRect(x: w - 44, y: 0, width: 32, height: BarMenu.rowH)
            row.addSubview(icon)
            row.addTarget(self, action: #selector(down(_:)), for: [.touchDown, .touchDragEnter])
            row.addTarget(self, action: #selector(up(_:)), for: [.touchUpOutside, .touchCancel, .touchDragExit])
            row.addTarget(self, action: #selector(chosen(_:)), for: .touchUpInside)
            content.addSubview(row)
            if i > 0 {
                let sep = UIView(frame: CGRect(x: 0, y: CGFloat(i) * BarMenu.rowH, width: w, height: 0.5))
                sep.backgroundColor = Theme.dyn(UIColor(white: 0, alpha: 0.15), UIColor(white: 1, alpha: 0.15))
                content.addSubview(sep)
            }
        }
        parent.addSubview(self)

        // crece desde la palabra: de su centro de arriba, pequeño y transparente
        let from = CGPoint(x: anchor.midX - menu.center.x, y: anchor.midY - menu.center.y)
        menu.alpha = 0
        menu.transform = CGAffineTransform(translationX: from.x * 0.6, y: from.y * 0.6).scaledBy(x: 0.4, y: 0.4)
        UIView.animate(withDuration: 0.42, delay: 0, usingSpringWithDamping: 0.78, initialSpringVelocity: 0.4,
                       options: [.allowUserInteraction]) {
            self.menu.alpha = 1
            self.menu.transform = .identity
        }
    }

    required init?(coder: NSCoder) { fatalError() }

    @objc private func down(_ b: UIButton) {
        b.backgroundColor = Theme.dyn(UIColor(white: 0, alpha: 0.08), UIColor(white: 1, alpha: 0.1))
    }

    @objc private func up(_ b: UIButton) { b.backgroundColor = .clear }

    @objc private func chosen(_ b: UIButton) {
        let o = options[b.tag]
        close()
        o.run()
    }

    @objc private func outside(_ g: UITapGestureRecognizer) {
        if !menu.frame.contains(g.location(in: self)) { close() }
    }

    /// Se va encogiendo y desvaneciéndose, como los de iOS.
    func close() {
        guard isUserInteractionEnabled else { return }
        isUserInteractionEnabled = false
        onClose?()
        UIView.animate(withDuration: 0.18, delay: 0, options: [.curveEaseIn]) {
            self.menu.alpha = 0
            self.menu.transform = CGAffineTransform(scaleX: 0.85, y: 0.85)
        } completion: { _ in
            self.removeFromSuperview()
        }
    }
}
