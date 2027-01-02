import SwiftUI
import UIKit

enum HomeTab: Int { case energy, heating, air, blinds, network }

/// Pages that slide with the finger, and a tab bar that moves along.
struct PagedTabs: UIViewControllerRepresentable {
    struct Page {
        let tab: HomeTab
        let title: String
        let icon: String
        let content: AnyView

        init(_ tab: HomeTab, _ title: String, _ icon: String, _ content: some View) {
            self.tab = tab
            self.title = title
            self.icon = icon
            self.content = AnyView(content)
        }
    }

    let pages: [Page]
    @Binding var selection: HomeTab
    @Environment(\.scenePhase) private var scenePhase

    func makeUIViewController(context: Context) -> PagedTabsController { PagedTabsController() }

    func updateUIViewController(_ controller: PagedTabsController, context: Context) {
        let selection = $selection
        controller.selected = { selection.wrappedValue = $0 }
        // The pages live in their own hierarchies, which don't hear about the app going to the background.
        controller.show(pages, phase: scenePhase, selection: selection.wrappedValue)
    }
}

final class PagedTabsController: UIViewController {
    var selected: (HomeTab) -> Void = { _ in }

    private let pager = UIPageViewController(transitionStyle: .scroll, navigationOrientation: .horizontal)
    private let bar = SlidingTabBar()
    private var barBottom: NSLayoutConstraint?
    private var sliding: NSKeyValueObservation?
    private var hosts: [(tab: HomeTab, controller: UIHostingController<AnyView>)] = []
    private lazy var blocker = SwipeBlocker()
    private lazy var tapWatcher = TapWatcher()

    private var current: HomeTab? {
        guard let shown = pager.viewControllers?.first else { return nil }
        return hosts.first { $0.controller === shown }?.tab
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemGroupedBackground
        pager.dataSource = self
        pager.delegate = self
        bar.picked = { [weak self] tag in
            guard let self, let tab = HomeTab(rawValue: tag) else { return }
            turn(to: tab, animated: true)
            selected(tab)
        }
        addChild(pager)
        for part in [pager.view!, bar] {
            part.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(part)
        }
        let pages = pager.view!, wide = bar.widthAnchor.constraint(equalTo: view.widthAnchor, constant: -42)
        wide.priority = .defaultHigh
        let bottom = bar.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        barBottom = bottom
        NSLayoutConstraint.activate([
            pages.leadingAnchor.constraint(equalTo: view.leadingAnchor), pages.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            pages.topAnchor.constraint(equalTo: view.topAnchor), pages.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            bar.centerXAnchor.constraint(equalTo: view.centerXAnchor), bar.heightAnchor.constraint(equalToConstant: SlidingTabBar.height),
            wide, bar.widthAnchor.constraint(lessThanOrEqualToConstant: 480), bottom,
        ])
        pager.didMove(toParent: self)
        blocker.attach(to: pager)
        tapWatcher.attach(to: pager.view)
        let scroll = pager.view.subviews.lazy.compactMap { $0 as? UIScrollView }.first
        sliding = scroll?.observe(\.contentOffset) { [weak self] scroll, _ in
            MainActor.assumeIsolated {
                if scroll.isTracking || scroll.isDragging || scroll.isDecelerating { self?.followPages() }
            }
        }
    }

    /// Goes by where the pages are on the screen, because the scroll view starts over in its middle after every turn.
    private func followPages() {
        let width = pager.view.bounds.width
        guard width > 0 else { return }
        for (index, host) in hosts.enumerated() {
            guard let page = host.controller.viewIfLoaded, page.window != nil else { continue }
            let x = page.convert(page.bounds, to: pager.view).minX
            guard abs(x) < width else { continue }
            bar.move(to: min(CGFloat(hosts.count - 1), max(0, CGFloat(index) - x / width)))
            return
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        // Content scrolls beneath the bar, but its end stays reachable.
        let gap = -max(8, view.safeAreaInsets.bottom - 13)
        if barBottom?.constant != gap { barBottom?.constant = gap }
        let covered = max(0, SlidingTabBar.height - gap - view.safeAreaInsets.bottom)
        if abs(pager.additionalSafeAreaInsets.bottom - covered) > 0.5 { pager.additionalSafeAreaInsets.bottom = covered }
    }

    func show(_ pages: [PagedTabs.Page], phase: ScenePhase, selection: HomeTab) {
        loadViewIfNeeded()
        let known = hosts
        hosts = pages.map { page in
            let root = AnyView(page.content.environment(\.scenePhase, phase))
            guard let host = known.first(where: { $0.tab == page.tab }) else { return (page.tab, UIHostingController(rootView: root)) }
            host.controller.rootView = root
            return host
        }
        if known.map(\.tab) != hosts.map(\.tab) {
            bar.items = pages.map { SlidingTabBar.Item(title: $0.title, icon: $0.icon, tag: $0.tab.rawValue) }
            // Forgets which neighbors it has asked for.
            pager.dataSource = nil
            pager.dataSource = self
        }
        let isListed = hosts.contains { $0.tab == selection }
        turn(to: isListed ? selection : .energy)
        if !isListed { DispatchQueue.main.async { self.selected(.energy) } }
    }

    private func turn(to tab: HomeTab, animated: Bool = false) {
        // An update in the middle of a swipe mustn't take the mark away from the finger.
        guard tab != current, let host = hosts.first(where: { $0.tab == tab }) else { return }
        pager.setViewControllers([host.controller], direction: .forward, animated: false)
        markCurrent(animated: animated)
    }

    private func markCurrent(animated: Bool) {
        guard let index = hosts.firstIndex(where: { $0.tab == current }) else { return }
        bar.move(to: CGFloat(index), animated: animated)
    }

    private func neighbor(of controller: UIViewController, _ step: Int) -> UIViewController? {
        guard let index = hosts.firstIndex(where: { $0.controller === controller }), hosts.indices.contains(index + step) else { return nil }
        return hosts[index + step].controller
    }
}

extension PagedTabsController: UIPageViewControllerDataSource, UIPageViewControllerDelegate {
    func pageViewController(_ pager: UIPageViewController, viewControllerBefore controller: UIViewController) -> UIViewController? { neighbor(of: controller, -1) }
    func pageViewController(_ pager: UIPageViewController, viewControllerAfter controller: UIViewController) -> UIViewController? { neighbor(of: controller, 1) }

    func pageViewController(
        _ pager: UIPageViewController, didFinishAnimating finished: Bool, previousViewControllers: [UIViewController], transitionCompleted completed: Bool
    ) {
        markCurrent(animated: false)
        if completed, let current { selected(current) }
    }
}

/// Wins every drag that starts where a finger already does something else sideways, so that the page stays.
@MainActor
private final class SwipeBlocker: NSObject, UIGestureRecognizerDelegate {
    private let pan = UIPanGestureRecognizer()

    func attach(to pager: UIPageViewController) {
        // It only watches. The slider or the switch beneath still gets the finger.
        pan.cancelsTouchesInView = false
        pan.delaysTouchesEnded = false
        pan.delegate = self
        pager.view.addGestureRecognizer(pan)
        for case let scroll as UIScrollView in pager.view.subviews { scroll.panGestureRecognizer.require(toFail: pan) }
    }

    func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        for responder in sequence(first: touch.view as UIResponder?, next: { $0?.next }) {
            if responder is TimelineGestures.TouchView || responder is UIControl { return true }
            // There, swiping goes back.
            if let navigation = responder as? UINavigationController, navigation.viewControllers.count > 1 { return true }
        }
        guard let window = touch.window else { return false }
        return SwipeShield.covers(touch.location(in: window), in: window)
    }

    func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
}

/// Lets go of a timeline's selection when someone taps beside it.
@MainActor
private final class TapWatcher: NSObject, UIGestureRecognizerDelegate {
    private let tap = UITapGestureRecognizer()

    func attach(to view: UIView) {
        // It only watches. What is beneath still gets the tap.
        tap.cancelsTouchesInView = false
        tap.delaysTouchesEnded = false
        tap.delegate = self
        tap.addTarget(self, action: #selector(tapped))
        view.addGestureRecognizer(tap)
    }

    @objc private func tapped() { TimelineModel.tappedElsewhere() }

    /// A timeline handles its own taps. The picker above it goes to the selected day, so it still needs the selection.
    func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        !sequence(first: touch.view as UIResponder?, next: { $0?.next }).contains { $0 is TimelineGestures.TouchView || $0 is UIControl }
    }

    /// A short scroll isn't a tap.
    func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { !(other is UIPanGestureRecognizer) }
}

/// Marks where a swipe must not turn the page.
private struct SwipeShield: UIViewRepresentable {
    @MainActor private static let views = NSHashTable<UIView>.weakObjects()

    @MainActor static func covers(_ point: CGPoint, in window: UIWindow) -> Bool {
        views.allObjects.contains { $0.window === window && $0.convert($0.bounds, to: window).contains(point) }
    }

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.isUserInteractionEnabled = false
        Self.views.add(view)
        return view
    }

    func updateUIView(_ view: UIView, context: Context) {}
}

extension View {
    func keepsSwipes() -> some View { background(SwipeShield()) }
}
