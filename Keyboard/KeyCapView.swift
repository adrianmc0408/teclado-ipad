import UIKit

/// Colores medidos en capturas del teclado de iPadOS 26/27.
/// Son colores dinámicos: cambian solos cuando cambia el modo claro/oscuro, igual que
/// el fondo del teclado del sistema, sin esperar a que nadie avise.
struct Theme {
    let dark: Bool   // se mantiene por compatibilidad; los colores ya no dependen de él

    static func dyn(_ light: UIColor, _ dark: UIColor) -> UIColor {
        UIColor { $0.userInterfaceStyle == .dark ? dark : light }
    }

    // en iPadOS 26 todas las teclas tienen el mismo color, también las especiales
    // En oscuro las teclas son blanco translúcido sobre el fondo del sistema, como las de
    // Apple: sobre fondo neutro (33) dan el mismo gris (~69), y donde la app de detrás
    // tiñe el fondo, la tecla coge el tinte (medido en capturas: alfa ≈ 0,165).
    var keyBg: UIColor { Theme.dyn(.white, UIColor(white: 1, alpha: 0.165)) }
    var keyBgPressed: UIColor { Theme.dyn(UIColor(red: 0.70, green: 0.72, blue: 0.76, alpha: 1), UIColor(white: 1, alpha: 0.33)) }
    /// Con el trackpad, las teclas sin letras y casi transparentes, como en el de Apple
    /// (medido: claro 241 sobre fondo 226, oscuro 54 sobre 32).
    var keyBgTrackpad: UIColor { Theme.dyn(UIColor(white: 1, alpha: 0.52), UIColor(white: 1, alpha: 0.10)) }
    var specialBg: UIColor { keyBg }
    var specialBgPressed: UIColor { keyBgPressed }
    var text: UIColor { Theme.dyn(UIColor(white: 5 / 255, alpha: 1), UIColor(white: 250 / 255, alpha: 1)) }
    var secondaryText: UIColor { Theme.dyn(UIColor(red: 148 / 255, green: 149 / 255, blue: 151 / 255, alpha: 1), UIColor(white: 123 / 255, alpha: 1)) }
    var accent: UIColor { UIColor.systemBlue }
    var barText: UIColor { text }
    var barSeparator: UIColor { Theme.dyn(UIColor(white: 0, alpha: 0.14), UIColor(white: 1, alpha: 0.16)) }
    var barHighlight: UIColor { Theme.dyn(UIColor(white: 1, alpha: 0.75), UIColor(white: 1, alpha: 0.16)) }
    var popupBg: UIColor { Theme.dyn(.white, UIColor(white: 0.30, alpha: 1)) }
}

/// Dónde va la etiqueta de una tecla especial (como en el teclado de Apple).
enum LabelAlign { case center, bottomLeft, bottomRight }

/// Dibujo de una tecla con el aspecto del teclado de iPad (iPadOS 26).
final class KeyCapView: UIView {
    let main = UILabel()
    let secondary = UILabel()
    let icon = UIImageView()
    private(set) var pressed = false
    private var theme = Theme(dark: false)
    private var align: LabelAlign = .center
    private var isBlue = false
    private var bigSecondary = false   // teclas , y . : el signo de arriba va grande
    private var flickPreview = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        layer.cornerCurve = .continuous
        main.textAlignment = .center
        main.adjustsFontSizeToFitWidth = true
        main.minimumScaleFactor = 0.5
        main.baselineAdjustment = .alignCenters
        secondary.textAlignment = .center
        icon.contentMode = .center
        addSubview(secondary)
        addSubview(main)
        addSubview(icon)
    }

    required init?(coder: NSCoder) { fatalError() }

    /// Teclado dividido: Apple no tiene en este iPad, así que ahí se quedan las letras de antes.
    private var split = false

    func configure(text: String, flick: String?, symbol: String?, align: LabelAlign,
                   isLetterLike: Bool, blue: Bool, theme: Theme, split: Bool = false) {
        self.theme = theme
        self.align = align
        self.isBlue = blue
        self.split = split
        let h = max(bounds.height, 30)
        layer.cornerRadius = min(h * 0.18, 13)
        bigSecondary = flick != nil && (text == "," || text == ".")
        // tamaños medidos en capturas del teclado completo de iPadOS 26 (tecla de 73,5 pt): la
        // mayúscula mide 18 pt de alto (SF de 25,2 pt = 0,343 del alto) y «.?123», 14 pt (0,253)
        if isLetterLike {
            let r: CGFloat = split ? (flick != nil ? 0.40 : 0.42) : (flick != nil ? 0.343 : 0.36)
            main.font = .systemFont(ofSize: h * r, weight: .regular)
        } else {
            main.font = .systemFont(ofSize: h * (split ? 0.30 : 0.253), weight: .regular)
        }
        main.text = symbol == nil ? text : nil
        main.textAlignment = align == .bottomLeft ? .left : (align == .bottomRight ? .right : .center)
        secondary.text = flick
        secondary.font = .systemFont(ofSize: h * (bigSecondary ? 0.40 : 0.205), weight: .regular)
        secondary.isHidden = flick == nil
        if let s = symbol {
            let cfg = UIImage.SymbolConfiguration(pointSize: h * 0.31, weight: .regular)
            icon.image = UIImage(systemName: s, withConfiguration: cfg)?.withRenderingMode(.alwaysTemplate)
            icon.isHidden = false
            icon.contentMode = align == .bottomLeft ? .bottomLeft : (align == .bottomRight ? .bottomRight : .center)
        } else {
            icon.image = nil
            icon.isHidden = true
        }
        applyColors()
        setNeedsLayout()
    }

    /// Sin fondo propio: durante la animación de dividir/juntar el fondo lo pone KeyboardView en
    /// una capa común (ver `startMorph`) para que dos teclas translúcidas solapadas no se sumen.
    var ownBackground = true { didSet { applyColors() } }
    var isBlueKey: Bool { isBlue }

    /// Transparencia de las etiquetas (solo en las teclas de la animación).
    func setLabelAlpha(_ a: CGFloat) {
        main.alpha = a
        secondary.alpha = a
        icon.alpha = a
    }

    func setPressed(_ p: Bool) {
        pressed = p
        applyColors()
    }

    /// Al deslizar hacia abajo la tecla muestra el carácter secundario en grande.
    func setFlickPreview(_ on: Bool) {
        guard secondary.text != nil, on != flickPreview else { return }
        flickPreview = on
        UIView.animate(withDuration: 0.08) {
            self.main.alpha = on ? 0 : 1
            self.applyColors()
            self.setNeedsLayout()
            self.layoutIfNeeded()
        }
    }

    private var trackpad = false

    func setLabelsHidden(_ hidden: Bool) {
        trackpad = hidden
        UIView.animate(withDuration: 0.15) {
            self.main.alpha = hidden ? 0 : (self.flickPreview ? 0 : 1)
            self.secondary.alpha = hidden ? 0 : 1
            self.icon.alpha = hidden ? 0 : 1
            self.applyColors()
        }
    }

    private func applyColors() {
        layer.shadowOpacity = 0
        if trackpad {
            backgroundColor = theme.keyBgTrackpad   // ni azul ni pulsada: todas iguales
        } else if isBlue {
            backgroundColor = pressed ? theme.keyBgPressed : theme.accent
            main.textColor = .white
            icon.tintColor = .white
        } else {
            backgroundColor = !ownBackground ? .clear : (pressed ? theme.keyBgPressed : theme.keyBg)
            main.textColor = theme.text
            icon.tintColor = theme.text
        }
        secondary.textColor = (bigSecondary || flickPreview) ? theme.text : theme.secondaryText
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let b = bounds
        let h = b.height
        layer.cornerRadius = min(h * 0.18, 13)
        let padX = max(6, h * 0.12)
        let padBottom = max(5, h * 0.10)
        switch align {
        case .bottomLeft, .bottomRight:
            let labelH = h * 0.40
            main.frame = CGRect(x: padX, y: h - padBottom - labelH, width: b.width - 2 * padX, height: labelH)
            icon.frame = CGRect(x: padX, y: padBottom, width: b.width - 2 * padX, height: h - 2 * padBottom)
        case .center:
            icon.frame = b
            if flickPreview {
                secondary.font = .systemFont(ofSize: h * 0.42, weight: .regular)
                secondary.frame = b.insetBy(dx: 2, dy: 0)
            } else if !secondary.isHidden {
                // símbolo gris centrado al 26 % del alto y letra al 67,7 % (medido en iPadOS 26;
                // el centro de la mayúscula cae un 1 % por debajo del de la etiqueta)
                secondary.font = .systemFont(ofSize: h * (bigSecondary ? 0.40 : 0.205), weight: .regular)
                let sH = h * (bigSecondary ? 0.44 : 0.30)
                let sC = h * (bigSecondary ? 0.33 : 0.26)
                secondary.frame = CGRect(x: 0, y: sC - sH / 2, width: b.width, height: sH)
                let mH = h * 0.50
                let mC = h * (bigSecondary ? 0.74 : (split ? 0.69 : 0.667))
                main.frame = CGRect(x: 2, y: mC - mH / 2, width: b.width - 4, height: mH)
            } else {
                main.frame = b.insetBy(dx: 2, dy: 0)
            }
        }
    }
}

/// Ventana de acentos que aparece al mantener pulsada una tecla.
final class AccentPopup: UIView {
    private var labels: [UILabel] = []
    private(set) var options: [String] = []
    private var theme = Theme(dark: false)
    let cell: CGFloat
    /// Junto al borde derecho las opciones van de derecha a izquierda (como en el teclado de
    /// Apple): la primera queda encima de la tecla y las demás se abren hacia la izquierda.
    let reversed: Bool

    static func width(count: Int, cell: CGFloat) -> CGFloat { 12 + CGFloat(count) * cell }

    init(options: [String], theme: Theme, cell: CGFloat, reversed: Bool = false) {
        self.cell = cell
        self.reversed = reversed
        super.init(frame: .zero)
        self.options = options
        self.theme = theme
        backgroundColor = theme.popupBg
        layer.cornerRadius = 14
        layer.cornerCurve = .continuous
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOpacity = 0.25
        layer.shadowRadius = 8
        layer.shadowOffset = CGSize(width: 0, height: 2)
        isUserInteractionEnabled = false
        for (i, o) in options.enumerated() {
            let slot = reversed ? options.count - 1 - i : i
            let l = UILabel(frame: CGRect(x: 6 + CGFloat(slot) * cell, y: 6, width: cell, height: cell * 1.1))
            l.text = o
            l.textAlignment = .center
            l.font = .systemFont(ofSize: cell * 0.45, weight: .regular)
            l.textColor = theme.text
            l.layer.cornerRadius = 9
            l.layer.cornerCurve = .continuous
            l.layer.masksToBounds = true
            addSubview(l)
            labels.append(l)
        }
        frame.size = CGSize(width: AccentPopup.width(count: options.count, cell: cell), height: 12 + cell * 1.1)
        select(0)
    }

    required init?(coder: NSCoder) { fatalError() }

    func select(_ i: Int) {
        for (j, l) in labels.enumerated() {
            l.backgroundColor = j == i ? theme.accent : .clear
            l.textColor = j == i ? .white : theme.text
        }
    }

    /// Opción que hay bajo el dedo: siempre la que se ve debajo, nada relativo.
    func index(forX x: CGFloat) -> Int {
        let slot = max(0, min(options.count - 1, Int(floor((x - frame.minX - 6) / cell))))
        return reversed ? options.count - 1 - slot : slot
    }
}
