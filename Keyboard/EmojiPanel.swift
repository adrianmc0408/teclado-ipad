import UIKit

/// Panel de emojis: ocupa el sitio de las teclas. Recientes y por categorías, con
/// desplazamiento horizontal como el de Apple; abajo, «ABC», las categorías y borrar.
/// Mantener pulsado un emoji con tonos de piel los muestra encima: se desliza hasta uno y
/// se suelta; el elegido se recuerda para ese emoji.
final class EmojiPanel: UIView, UICollectionViewDataSource, UICollectionViewDelegateFlowLayout {
    var onInsert: ((String) -> Void)?
    var onDelete: (() -> Void)?
    var onClose: (() -> Void)?
    /// La lupa: buscar un emoji escribiendo con las letras.
    var onSearch: (() -> Void)?

    /// Cada sección: su pestaña, sus emojis y cómo se ve cada uno (con el tono elegido).
    private var sections: [(icono: String, items: [Emojis.Item], vista: [String])] = []
    private let collection: UICollectionView
    private let abc = UIButton(type: .system)
    private let search = UIButton(type: .system)
    private let del = UIButton(type: .system)
    private var catButtons: [UIButton] = []
    private var deleteTimer: Timer?
    private var current = 0
    private let theme = Theme(dark: false)
    private static let stripH: CGFloat = 48

    // ventana de tonos
    private let tonePopup = UIView()
    private var toneLabels: [UILabel] = []
    private var toneOptions: [String] = []
    private var toneItem: Emojis.Item?
    private var toneSelected = 0

    override init(frame: CGRect) {
        let layout = UICollectionViewFlowLayout()
        layout.scrollDirection = .horizontal
        layout.minimumLineSpacing = 0
        layout.minimumInteritemSpacing = 0
        layout.sectionInset = UIEdgeInsets(top: 0, left: 6, bottom: 0, right: 18)
        collection = UICollectionView(frame: .zero, collectionViewLayout: layout)
        super.init(frame: frame)
        // casi transparente y no .clear: si no, iOS no entrega los toques (ver KeyboardView)
        backgroundColor = KeyboardView.touchableClear
        clipsToBounds = false   // la ventana de tonos de la primera fila sube sobre la barra
        collection.backgroundColor = KeyboardView.touchableClear
        collection.showsHorizontalScrollIndicator = false
        collection.dataSource = self
        collection.delegate = self
        collection.delaysContentTouches = false
        collection.register(EmojiCell.self, forCellWithReuseIdentifier: "e")
        addSubview(collection)
        let lp = UILongPressGestureRecognizer(target: self, action: #selector(longPress(_:)))
        lp.minimumPressDuration = 0.35
        collection.addGestureRecognizer(lp)

        abc.setTitle("ABC", for: .normal)
        abc.titleLabel?.font = .systemFont(ofSize: 17, weight: .medium)
        abc.addTarget(self, action: #selector(closeTapped), for: .touchUpInside)
        addSubview(abc)

        let cfg = UIImage.SymbolConfiguration(pointSize: 20, weight: .regular)
        search.setImage(UIImage(systemName: "magnifyingglass", withConfiguration: cfg), for: .normal)
        search.addTarget(self, action: #selector(searchTapped), for: .touchUpInside)
        addSubview(search)
        del.setImage(UIImage(systemName: "delete.left", withConfiguration: cfg), for: .normal)
        del.addTarget(self, action: #selector(deleteDown), for: .touchDown)
        del.addTarget(self, action: #selector(deleteUp), for: [.touchUpInside, .touchUpOutside, .touchCancel])
        addSubview(del)

        tonePopup.isHidden = true
        tonePopup.isUserInteractionEnabled = false
        tonePopup.layer.cornerRadius = 12
        tonePopup.layer.cornerCurve = .continuous
        tonePopup.layer.shadowColor = UIColor.black.cgColor
        tonePopup.layer.shadowOpacity = 0.25
        tonePopup.layer.shadowRadius = 6
        tonePopup.layer.shadowOffset = CGSize(width: 0, height: 2)
        addSubview(tonePopup)
        applyColors()
    }

    required init?(coder: NSCoder) { fatalError() }

    /// Se llama al abrirlo: pone los recientes al día y vuelve al principio.
    func reload() {
        let r = Emojis.recientes
        var all: [(icono: String, items: [Emojis.Item], vista: [String])] = []
        if !r.isEmpty {
            all.append((icono: "clock", items: r.map { Emojis.item($0) ?? Emojis.Item(base: $0, tonos: []) }, vista: r))
        }
        for c in Emojis.categorias {
            all.append((icono: c.icono, items: c.items, vista: c.items.map { Emojis.conTono($0) }))
        }
        sections = all
        catButtons.forEach { $0.removeFromSuperview() }
        let cfg = UIImage.SymbolConfiguration(pointSize: 17, weight: .regular)
        catButtons = sections.enumerated().map { i, s -> UIButton in
            let b = UIButton(type: .system)
            b.tag = i
            b.setImage(UIImage(systemName: s.icono, withConfiguration: cfg), for: .normal)
            b.addTarget(self, action: #selector(catTapped(_:)), for: .touchUpInside)
            addSubview(b)
            return b
        }
        collection.reloadData()
        collection.setContentOffset(.zero, animated: false)
        current = 0
        applyColors()
        setNeedsLayout()
    }

    private func applyColors() {
        abc.tintColor = theme.text
        search.tintColor = theme.text
        del.tintColor = theme.text
        tonePopup.backgroundColor = theme.popupBg
        for (i, b) in catButtons.enumerated() { b.tintColor = i == current ? theme.text : theme.secondaryText }
    }

    private var rows: Int { collection.bounds.height >= 230 ? 5 : 4 }

    override func layoutSubviews() {
        super.layoutSubviews()
        let b = bounds
        let gridH = b.height - EmojiPanel.stripH
        let old = collection.bounds.size
        collection.frame = CGRect(x: 0, y: 4, width: b.width, height: gridH - 4)
        if old != collection.bounds.size { collection.collectionViewLayout.invalidateLayout() }
        let y = b.height - EmojiPanel.stripH
        abc.frame = CGRect(x: 8, y: y, width: 64, height: EmojiPanel.stripH)
        search.frame = CGRect(x: 76, y: y, width: 52, height: EmojiPanel.stripH)
        del.frame = CGRect(x: b.width - 72, y: y, width: 64, height: EmojiPanel.stripH)
        let n = CGFloat(max(1, catButtons.count))
        let w = min(56, (b.width - 280) / n)
        let x0 = (b.width - w * n) / 2
        for (i, c) in catButtons.enumerated() {
            c.frame = CGRect(x: x0 + CGFloat(i) * w, y: y, width: w, height: EmojiPanel.stripH)
        }
    }

    // MARK: cuadrícula

    func numberOfSections(in collectionView: UICollectionView) -> Int { sections.count }

    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        sections[section].vista.count
    }

    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        let c = collectionView.dequeueReusableCell(withReuseIdentifier: "e", for: indexPath) as! EmojiCell
        c.label.text = sections[indexPath.section].vista[indexPath.item]
        c.label.font = .systemFont(ofSize: cellSide * 0.62)
        return c
    }

    private var cellSide: CGFloat { max(30, floor(collection.bounds.height / CGFloat(rows))) }

    func collectionView(_ collectionView: UICollectionView, layout: UICollectionViewLayout,
                        sizeForItemAt indexPath: IndexPath) -> CGSize {
        let s = cellSide
        return CGSize(width: s * 1.08, height: s)
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: false)
        onInsert?(sections[indexPath.section].vista[indexPath.item])
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        // la categoría que se ve a la izquierda queda marcada abajo
        let x = scrollView.contentOffset.x + 24
        var cur = 0
        for i in sections.indices {
            guard let a = collection.layoutAttributesForItem(at: IndexPath(item: 0, section: i)) else { continue }
            if a.frame.minX <= x { cur = i }
        }
        if cur != current { current = cur; applyColors() }
    }

    @objc private func searchTapped() { onSearch?() }

    @objc private func catTapped(_ b: UIButton) {
        guard b.tag < sections.count,
              let a = collection.layoutAttributesForItem(at: IndexPath(item: 0, section: b.tag)) else { return }
        let maxX = max(0, collection.contentSize.width - collection.bounds.width)
        collection.setContentOffset(CGPoint(x: min(maxX, max(0, a.frame.minX - 6)), y: 0), animated: false)
        current = b.tag
        applyColors()
    }

    // MARK: tonos de piel

    @objc private func longPress(_ g: UILongPressGestureRecognizer) {
        let p = g.location(in: self)
        switch g.state {
        case .began:
            guard let ip = collection.indexPathForItem(at: g.location(in: collection)),
                  let cell = collection.cellForItem(at: ip) else { return }
            let it = sections[ip.section].items[ip.item]
            guard !it.tonos.isEmpty else { return }
            showTones(it, shown: sections[ip.section].vista[ip.item], over: cell.convert(cell.bounds, to: self))
        case .changed:
            guard !tonePopup.isHidden else { return }
            selectTone(at: p)
        case .ended:
            guard !tonePopup.isHidden, let it = toneItem else { return }
            selectTone(at: p)
            let e = toneOptions[toneSelected]
            Emojis.elegirTono(it, e)
            hideTones()
            refreshShownTones()
            onInsert?(e)
        default:
            hideTones()
        }
    }

    private func showTones(_ it: Emojis.Item, shown: String, over cell: CGRect) {
        toneItem = it
        toneOptions = [it.base] + it.tonos
        toneSelected = toneOptions.firstIndex(of: shown) ?? 0
        toneLabels.forEach { $0.removeFromSuperview() }
        let side = max(44, cell.height)
        toneLabels = toneOptions.map { e -> UILabel in
            let l = UILabel()
            l.text = e
            l.textAlignment = .center
            l.font = .systemFont(ofSize: side * 0.6)
            l.layer.cornerRadius = 8
            l.layer.cornerCurve = .continuous
            l.clipsToBounds = true
            tonePopup.addSubview(l)
            return l
        }
        let pad: CGFloat = 5
        let w = side * CGFloat(toneOptions.count) + pad * 2
        var x = cell.midX - w / 2
        x = min(max(4, x), bounds.width - w - 4)
        tonePopup.frame = CGRect(x: x, y: cell.minY - side - pad * 2 - 4, width: w, height: side + pad * 2)
        for (i, l) in toneLabels.enumerated() {
            l.frame = CGRect(x: pad + CGFloat(i) * side, y: pad, width: side, height: side)
        }
        applyColors()
        markTone()
        tonePopup.isHidden = false
        bringSubviewToFront(tonePopup)
        collection.isScrollEnabled = false
    }

    /// El tono bajo el dedo (por la posición horizontal, aunque el dedo esté más abajo).
    private func selectTone(at p: CGPoint) {
        let side = tonePopup.bounds.height - 10
        guard side > 0 else { return }
        let i = Int(floor((p.x - tonePopup.frame.minX - 5) / side))
        let n = max(0, min(toneOptions.count - 1, i))
        if n != toneSelected { toneSelected = n; markTone() }
    }

    private func markTone() {
        for (i, l) in toneLabels.enumerated() {
            l.backgroundColor = i == toneSelected ? theme.accent.withAlphaComponent(0.35) : .clear
        }
    }

    private func hideTones() {
        tonePopup.isHidden = true
        toneItem = nil
        collection.isScrollEnabled = true
    }

    /// Tras elegir un tono, las categorías lo enseñan ya con él.
    private func refreshShownTones() {
        for i in sections.indices where sections[i].icono != "clock" {
            sections[i].vista = sections[i].items.map { Emojis.conTono($0) }
        }
        collection.reloadData()
    }

    // MARK: botones

    @objc private func closeTapped() { onClose?() }

    @objc private func deleteDown() {
        onDelete?()
        deleteTimer?.invalidate()
        deleteTimer = Timer.scheduledTimer(withTimeInterval: 0.45, repeats: false) { [weak self] _ in
            self?.deleteTimer = Timer.scheduledTimer(withTimeInterval: 0.09, repeats: true) { _ in self?.onDelete?() }
        }
    }

    @objc private func deleteUp() {
        deleteTimer?.invalidate()
        deleteTimer = nil
    }
}

private final class EmojiCell: UICollectionViewCell {
    let label = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        label.textAlignment = .center
        contentView.addSubview(label)
        contentView.layer.cornerRadius = 8
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        label.frame = contentView.bounds
    }

    override var isHighlighted: Bool {
        didSet { contentView.backgroundColor = isHighlighted ? UIColor.gray.withAlphaComponent(0.3) : .clear }
    }
}
