import UIKit

struct Theme {
    let dark: Bool
    var keyBg: UIColor { dark ? UIColor(white: 0.42, alpha: 1) : .white }
    var keyBgPressed: UIColor { dark ? UIColor(white: 0.27, alpha: 1) : UIColor(red: 0.67, green: 0.69, blue: 0.73, alpha: 1) }
    var specialBg: UIColor { dark ? UIColor(white: 0.27, alpha: 1) : UIColor(red: 0.67, green: 0.69, blue: 0.73, alpha: 1) }
    var specialBgPressed: UIColor { dark ? UIColor(white: 0.42, alpha: 1) : .white }
    var text: UIColor { dark ? .white : .black }
    var secondaryText: UIColor { dark ? UIColor(white: 0.72, alpha: 1) : UIColor(white: 0.45, alpha: 1) }
    var shadow: UIColor { dark ? UIColor(white: 0, alpha: 1) : UIColor(red: 0.53, green: 0.54, blue: 0.56, alpha: 1) }
    var accent: UIColor { UIColor.systemBlue }
    var barText: UIColor { dark ? .white : .black }
    var barSeparator: UIColor { dark ? UIColor(white: 1, alpha: 0.18) : UIColor(white: 0, alpha: 0.15) }
}

/// Dibujo de una tecla con el aspecto del teclado de iPad.
final class KeyCapView: UIView {
    let main = UILabel()
    let secondary = UILabel()
    let icon = UIImageView()
    var isSpecial = false
    var isBlue = false
    private(set) var pressed = false
    private var theme = Theme(dark: false)

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        layer.cornerRadius = 8
        layer.cornerCurve = .continuous
        layer.shadowOffset = CGSize(width: 0, height: 1)
        layer.shadowRadius = 0
        layer.shadowOpacity = 0.35
        main.textAlignment = .center
        main.adjustsFontSizeToFitWidth = true
        main.minimumScaleFactor = 0.5
        secondary.textAlignment = .center
        icon.contentMode = .center
        addSubview(secondary)
        addSubview(main)
        addSubview(icon)
    }

    required init?(coder: NSCoder) { fatalError() }

    func configure(def: KeyDef, display: String, flick: String?, symbol: String?,
                   special: Bool, blue: Bool, theme: Theme, compact: Bool) {
        self.theme = theme
        isSpecial = special
        isBlue = blue
        let isLetterKey = def.isLetter
        let hasFlick = flick != nil
        let letterSize: CGFloat = hasFlick ? (compact ? 21 : 23) : (compact ? 22 : 25)
        let size: CGFloat = special ? (compact ? 15 : 17) : (isLetterKey ? letterSize : (compact ? 20 : 22))
        main.font = special ? .systemFont(ofSize: size, weight: .regular) : .systemFont(ofSize: size, weight: .light)
        main.text = symbol == nil ? display : nil
        secondary.text = flick
        secondary.font = .systemFont(ofSize: compact ? 11.5 : 13.5, weight: .regular)
        secondary.isHidden = flick == nil
        if let s = symbol {
            let cfg = UIImage.SymbolConfiguration(pointSize: compact ? 18 : 21, weight: .regular)
            icon.image = UIImage(systemName: s, withConfiguration: cfg)?.withRenderingMode(.alwaysTemplate)
            icon.isHidden = false
        } else {
            icon.image = nil
            icon.isHidden = true
        }
        applyColors()
        setNeedsLayout()
    }

    func setPressed(_ p: Bool) {
        pressed = p
        applyColors()
    }

    /// Al deslizar hacia abajo la tecla muestra el carácter secundario en grande.
    func setFlickPreview(_ on: Bool) {
        guard secondary.text != nil else { return }
        UIView.animate(withDuration: 0.08) {
            self.main.alpha = on ? 0 : 1
            self.secondary.transform = on ? CGAffineTransform(scaleX: 1.7, y: 1.7) : .identity
            self.secondary.textColor = on ? self.theme.text : self.theme.secondaryText
            self.setNeedsLayout()
            self.layoutIfNeeded()
        }
    }

    func setLabelsHidden(_ hidden: Bool) {
        main.alpha = hidden ? 0 : 1
        secondary.alpha = hidden ? 0 : 1
        icon.alpha = hidden ? 0 : 1
    }

    private func applyColors() {
        if isBlue {
            backgroundColor = pressed ? theme.specialBg : theme.accent
            main.textColor = .white
            icon.tintColor = .white
        } else if isSpecial {
            backgroundColor = pressed ? theme.specialBgPressed : theme.specialBg
            main.textColor = theme.text
            icon.tintColor = theme.text
        } else {
            backgroundColor = pressed ? theme.keyBgPressed : theme.keyBg
            main.textColor = theme.text
            icon.tintColor = theme.text
        }
        secondary.textColor = theme.secondaryText
        layer.shadowColor = theme.shadow.cgColor
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let b = bounds
        icon.frame = b
        if !secondary.isHidden && secondary.transform.isIdentity {
            // símbolo gris arriba y letra abajo, con aire para tildes como la de la Ñ
            secondary.frame = CGRect(x: 0, y: b.height * 0.03, width: b.width, height: b.height * 0.27)
            main.frame = CGRect(x: 2, y: b.height * 0.40, width: b.width - 4, height: b.height * 0.52)
        } else if !secondary.isHidden {
            secondary.bounds = CGRect(x: 0, y: 0, width: b.width / 1.7, height: b.height * 0.3)
            secondary.center = CGPoint(x: b.midX, y: b.midY)
            main.frame = b.insetBy(dx: 2, dy: 0)
        } else {
            main.frame = b.insetBy(dx: 2, dy: 0)
        }
    }
}

/// Ventana de acentos que aparece al mantener pulsada una tecla.
final class AccentPopup: UIView {
    private var labels: [UILabel] = []
    private(set) var options: [String] = []
    private var theme = Theme(dark: false)
    let cell: CGFloat

    init(options: [String], theme: Theme, cell: CGFloat) {
        self.cell = cell
        super.init(frame: .zero)
        self.options = options
        self.theme = theme
        backgroundColor = theme.keyBg
        layer.cornerRadius = 10
        layer.cornerCurve = .continuous
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOpacity = 0.25
        layer.shadowRadius = 6
        layer.shadowOffset = CGSize(width: 0, height: 2)
        isUserInteractionEnabled = false
        for (i, o) in options.enumerated() {
            let l = UILabel(frame: CGRect(x: 6 + CGFloat(i) * cell, y: 6, width: cell, height: cell * 1.1))
            l.text = o
            l.textAlignment = .center
            l.font = .systemFont(ofSize: 24, weight: .light)
            l.textColor = theme.text
            l.layer.cornerRadius = 7
            l.layer.masksToBounds = true
            addSubview(l)
            labels.append(l)
        }
        frame.size = CGSize(width: 12 + CGFloat(options.count) * cell, height: 12 + cell * 1.1)
        select(0)
    }

    required init?(coder: NSCoder) { fatalError() }

    func select(_ i: Int) {
        for (j, l) in labels.enumerated() {
            l.backgroundColor = j == i ? theme.accent : .clear
            l.textColor = j == i ? .white : theme.text
        }
    }

    func index(forX x: CGFloat) -> Int {
        let local = x - frame.minX - 6
        return max(0, min(options.count - 1, Int(floor(local / cell))))
    }
}
