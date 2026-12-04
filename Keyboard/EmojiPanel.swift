import UIKit

/// Panel de emojis: ocupa el sitio de las teclas. Recientes y por categorías, con
/// desplazamiento horizontal como el de Apple; abajo, «ABC», las categorías y borrar.
final class EmojiPanel: UIView, UICollectionViewDataSource, UICollectionViewDelegateFlowLayout {
    var onInsert: ((String) -> Void)?
    var onDelete: (() -> Void)?
    var onClose: (() -> Void)?

    private var sections: [(icono: String, emojis: [String])] = []
    private let collection: UICollectionView
    private let abc = UIButton(type: .system)
    private let del = UIButton(type: .system)
    private var catButtons: [UIButton] = []
    private var deleteTimer: Timer?
    private var current = 0
    private let theme = Theme(dark: false)
    private static let stripH: CGFloat = 48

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
        collection.backgroundColor = KeyboardView.touchableClear
        collection.showsHorizontalScrollIndicator = false
        collection.dataSource = self
        collection.delegate = self
        collection.delaysContentTouches = false
        collection.register(EmojiCell.self, forCellWithReuseIdentifier: "e")
        addSubview(collection)

        abc.setTitle("ABC", for: .normal)
        abc.titleLabel?.font = .systemFont(ofSize: 17, weight: .medium)
        abc.addTarget(self, action: #selector(closeTapped), for: .touchUpInside)
        addSubview(abc)

        let cfg = UIImage.SymbolConfiguration(pointSize: 20, weight: .regular)
        del.setImage(UIImage(systemName: "delete.left", withConfiguration: cfg), for: .normal)
        del.addTarget(self, action: #selector(deleteDown), for: .touchDown)
        del.addTarget(self, action: #selector(deleteUp), for: [.touchUpInside, .touchUpOutside, .touchCancel])
        addSubview(del)
        applyColors()
    }

    required init?(coder: NSCoder) { fatalError() }

    /// Se llama al abrirlo: pone los recientes al día y vuelve al principio.
    func reload() {
        let r = Emojis.recientes
        var all: [(icono: String, emojis: [String])] = []
        if !r.isEmpty { all.append((icono: "clock", emojis: r)) }
        sections = all + Emojis.categorias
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
        del.tintColor = theme.text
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
        del.frame = CGRect(x: b.width - 72, y: y, width: 64, height: EmojiPanel.stripH)
        let n = CGFloat(max(1, catButtons.count))
        let w = min(56, (b.width - 160) / n)
        let x0 = (b.width - w * n) / 2
        for (i, c) in catButtons.enumerated() {
            c.frame = CGRect(x: x0 + CGFloat(i) * w, y: y, width: w, height: EmojiPanel.stripH)
        }
    }

    // MARK: cuadrícula

    func numberOfSections(in collectionView: UICollectionView) -> Int { sections.count }

    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        sections[section].emojis.count
    }

    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        let c = collectionView.dequeueReusableCell(withReuseIdentifier: "e", for: indexPath) as! EmojiCell
        c.label.text = sections[indexPath.section].emojis[indexPath.item]
        let side = cellSide
        c.label.font = .systemFont(ofSize: side * 0.62)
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
        onInsert?(sections[indexPath.section].emojis[indexPath.item])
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

    @objc private func catTapped(_ b: UIButton) {
        guard b.tag < sections.count,
              let a = collection.layoutAttributesForItem(at: IndexPath(item: 0, section: b.tag)) else { return }
        let maxX = max(0, collection.contentSize.width - collection.bounds.width)
        collection.setContentOffset(CGPoint(x: min(maxX, max(0, a.frame.minX - 6)), y: 0), animated: false)
        current = b.tag
        applyColors()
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
