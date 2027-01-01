import SwiftUI
import UIKit

enum HomeTab: Int { case energy, heating, air, blinds }

/// Pages that slide with the finger, above the system's tab bar. SwiftUI has only one of the two at a time.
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
    private let bar = UITabBar()
    private var hosts: [(tab: HomeTab, controller: UIHostingController<AnyView>)] = []
    private lazy var blocker = SwipeBlocker()

    private var current: HomeTab? {
        guard let shown = pager.viewControllers?.first else { return nil }
        return hosts.first { $0.controller === shown }?.tab
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemGroupedBackground
        pager.dataSource = self
        pager.delegate = self
        bar.delegate = self
        addChild(pager)
        for part in [pager.view!, bar] {
            part.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(part)
            NSLayoutConstraint.activate([
                part.leadingAnchor.constraint(equalTo: view.leadingAnchor), part.trailingAnchor.constraint(equalTo: view.trailingAnchor),
                part.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            ])
        }
        pager.view.topAnchor.constraint(equalTo: view.topAnchor).isActive = true
        pager.didMove(toParent: self)
        blocker.attach(to: pager)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        // Content scrolls beneath the bar, but its end stays reachable.
        let covered = max(0, bar.frame.height - view.safeAreaInsets.bottom)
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
            bar.items = pages.map { UITabBarItem(title: $0.title, image: UIImage(systemName: $0.icon), tag: $0.tab.rawValue) }
            // Forgets which neighbors it has asked for.
            pager.dataSource = nil
            pager.dataSource = self
        }
        let isListed = hosts.contains { $0.tab == selection }
        turn(to: isListed ? selection : .energy)
        if !isListed { DispatchQueue.main.async { self.selected(.energy) } }
    }

    private func turn(to tab: HomeTab) {
        bar.selectedItem = bar.items?.first { $0.tag == tab.rawValue }
        guard tab != current, let host = hosts.first(where: { $0.tab == tab }) else { return }
        pager.setViewControllers([host.controller], direction: .forward, animated: false)
    }

    private func neighbor(of controller: UIViewController, _ step: Int) -> UIViewController? {
        guard let index = hosts.firstIndex(where: { $0.controller === controller }), hosts.indices.contains(index + step) else { return nil }
        return hosts[index + step].controller
    }
}

extension PagedTabsController: UIPageViewControllerDataSource, UIPageViewControllerDelegate, UITabBarDelegate {
    func pageViewController(_ pager: UIPageViewController, viewControllerBefore controller: UIViewController) -> UIViewController? { neighbor(of: controller, -1) }
    func pageViewController(_ pager: UIPageViewController, viewControllerAfter controller: UIViewController) -> UIViewController? { neighbor(of: controller, 1) }

    func pageViewController(
        _ pager: UIPageViewController, didFinishAnimating finished: Bool, previousViewControllers: [UIViewController], transitionCompleted completed: Bool
    ) {
        guard completed, let current else { return }
        bar.selectedItem = bar.items?.first { $0.tag == current.rawValue }
        selected(current)
    }

    func tabBar(_ bar: UITabBar, didSelect item: UITabBarItem) {
        guard let tab = HomeTab(rawValue: item.tag) else { return }
        turn(to: tab)
        selected(tab)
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
