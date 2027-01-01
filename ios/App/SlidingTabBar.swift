import UIKit

/// A tab bar whose mark follows the finger while the pages slide. The system's own can only jump from one tab to the next.
final class SlidingTabBar: UIView {
    struct Item: Equatable {
        let title: String
        let icon: String
        let tag: Int
    }

    static let height: CGFloat = 62
    private static let inset: CGFloat = 4

    var picked: (Int) -> Void = { _ in }
    var items: [Item] = [] { didSet { if items != oldValue { rebuild() } } }
    /// Between two tabs while the page is between them.
    private(set) var position: CGFloat = 0

    private let glass = UIVisualEffectView()
    private let mark = UIView()
    private var buttons: [TabButton] = []

    override init(frame: CGRect) {
        super.init(frame: frame)
        #if compiler(>=6.2)
        if #available(iOS 26, *) { glass.effect = UIGlassEffect() } else { glass.effect = UIBlurEffect(style: .systemChromeMaterial) }
        #else
        glass.effect = UIBlurEffect(style: .systemChromeMaterial)
        #endif
        glass.clipsToBounds = true
        glass.layer.cornerRadius = Self.height / 2
        mark.backgroundColor = .tertiarySystemFill
        mark.isUserInteractionEnabled = false
        addSubview(glass)
        glass.contentView.addSubview(mark)
        accessibilityTraits = .tabBar
    }

    required init?(coder: NSCoder) { fatalError("Not used") }

    func move(to position: CGFloat, animated: Bool = false) {
        guard position != self.position else { return }
        self.position = position
        guard animated else { return place() }
        UIView.animate(withDuration: 0.35, delay: 0, usingSpringWithDamping: 0.85, initialSpringVelocity: 0, options: .allowUserInteraction) { self.place() }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        glass.frame = bounds
        for (index, button) in buttons.enumerated() { button.frame = slot(CGFloat(index)) }
        place()
    }

    private func slot(_ position: CGFloat) -> CGRect {
        let inside = bounds.insetBy(dx: Self.inset, dy: Self.inset), width = inside.width / CGFloat(max(1, items.count))
        return CGRect(x: inside.minX + width * position, y: inside.minY, width: width, height: inside.height)
    }

    private func place() {
        mark.frame = slot(position)
        mark.layer.cornerRadius = mark.frame.height / 2
        for (index, button) in buttons.enumerated() {
            button.show(selection: max(0, 1 - abs(position - CGFloat(index))), isSelected: Int(position.rounded()) == index)
        }
    }

    private func rebuild() {
        buttons.forEach { $0.removeFromSuperview() }
        buttons = items.map { item in
            let button = TabButton(item)
            button.addAction(UIAction { [weak self] _ in self?.picked(item.tag) }, for: .touchUpInside)
            glass.contentView.addSubview(button)
            return button
        }
        mark.isHidden = items.isEmpty
        setNeedsLayout()
    }
}

private final class TabButton: UIControl {
    /// One over the other, so that the color can fade from one to the other.
    private let plain: UIStackView, tinted: UIStackView

    init(_ item: SlidingTabBar.Item) {
        func face(_ color: UIColor) -> UIStackView {
            let icon = UIImageView(image: UIImage(systemName: item.icon, withConfiguration: UIImage.SymbolConfiguration(pointSize: 18, weight: .medium)))
            icon.contentMode = .center
            let title = UILabel()
            title.text = item.title
            title.font = .systemFont(ofSize: 10, weight: .semibold)
            title.textColor = color
            icon.tintColor = color
            let stack = UIStackView(arrangedSubviews: [icon, title])
            stack.axis = .vertical
            stack.alignment = .center
            stack.spacing = 3
            stack.isUserInteractionEnabled = false
            return stack
        }
        plain = face(.label)
        tinted = face(.tintColor)
        super.init(frame: .zero)
        for face in [plain, tinted] {
            face.translatesAutoresizingMaskIntoConstraints = false
            addSubview(face)
            NSLayoutConstraint.activate([face.centerXAnchor.constraint(equalTo: centerXAnchor), face.centerYAnchor.constraint(equalTo: centerYAnchor)])
        }
        isAccessibilityElement = true
        accessibilityLabel = item.title
        // The names are too small for some eyes, and the bar doesn't grow with the text size.
        showsLargeContentViewer = true
        largeContentTitle = item.title
        largeContentImage = UIImage(systemName: item.icon)
        addInteraction(UILargeContentViewerInteraction())
    }

    required init?(coder: NSCoder) { fatalError("Not used") }

    func show(selection: CGFloat, isSelected: Bool) {
        plain.alpha = 1 - selection
        tinted.alpha = selection
        accessibilityTraits = isSelected ? [.button, .selected] : .button
    }
}
