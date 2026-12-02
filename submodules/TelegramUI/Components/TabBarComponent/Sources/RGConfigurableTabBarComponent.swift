// MARK: Regram — arrange the upstream bar; keep its native glass, selection and gestures intact.
import RGSimpleSettings
import UIKit
import AsyncDisplayKit
import ComponentFlow
import Display
import TelegramPresentationData

public final class RGConfigurableTabBarComponent: Component {
    public let theme: PresentationTheme
    public let strings: PresentationStrings
    public let items: [TabBarComponent.Item]
    public let externalItem: TabBarComponent.Item?
    public let selectedId: AnyHashable?
    public let outerInsets: UIEdgeInsets
    public let showItemTitles: Bool
    public let height: RGBottomBarHeight
    public let rgWidthPercent: Int32?
    public let usesSystemLayout: Bool

    public init(
        theme: PresentationTheme,
        strings: PresentationStrings,
        items: [TabBarComponent.Item],
        externalItem: TabBarComponent.Item?,
        selectedId: AnyHashable?,
        outerInsets: UIEdgeInsets,
        showItemTitles: Bool,
        height: RGBottomBarHeight,
        rgWidthPercent: Int32?,
        usesSystemLayout: Bool = false
    ) {
        self.theme = theme
        self.strings = strings
        self.items = items
        self.externalItem = externalItem
        self.selectedId = selectedId
        self.outerInsets = outerInsets
        self.showItemTitles = showItemTitles
        self.height = height
        self.rgWidthPercent = rgWidthPercent
        self.usesSystemLayout = usesSystemLayout
    }

    public static func ==(lhs: RGConfigurableTabBarComponent, rhs: RGConfigurableTabBarComponent) -> Bool {
        return lhs.theme === rhs.theme
            && lhs.strings === rhs.strings
            && lhs.items == rhs.items
            && lhs.externalItem == rhs.externalItem
            && lhs.selectedId == rhs.selectedId
            && lhs.outerInsets == rhs.outerInsets
            && lhs.showItemTitles == rhs.showItemTitles
            && lhs.height == rhs.height
            && lhs.rgWidthPercent == rhs.rgWidthPercent
            && lhs.usesSystemLayout == rhs.usesSystemLayout
    }

    public final class View: UIView {
        private let bar = ComponentView<Empty>()
        private var itemIds: [AnyHashable] = []

        public var currentSearchNode: ASDisplayNode? { nil }

        public func frameForItem(id: AnyHashable) -> CGRect? {
            guard let index = self.itemIds.firstIndex(of: id), let view = self.bar.view as? TabBarComponent.View, let frame = view.frameForItem(at: index) else {
                return nil
            }
            return self.convert(frame, from: view)
        }

        private static func itemId(for item: TabBarComponent.Item) -> AnyHashable {
            switch item.content {
            case let .tabBarItem(value):
                return AnyHashable(ObjectIdentifier(value))
            case let .customItem(value):
                return value.id
            }
        }

        fileprivate func update(component: RGConfigurableTabBarComponent, availableSize: CGSize, transition: ComponentTransition) -> CGSize {
            // MARK: Regram — render upstream TabBarComponent with native automatic sizing or an explicit manual width percentage.
            self.itemIds = component.items.map(Self.itemId(for:))
            guard !component.items.isEmpty else {
                self.bar.view?.removeFromSuperview()
                return .zero
            }
            let manualPercent = RGTabBarLayoutPolicy.normalizedPercent(component.rgWidthPercent ?? 0)
            let targetContainerSize: CGSize
            let usesSystemLayout: Bool
            if manualPercent > 0 {
                let width = CGFloat(RGTabBarLayoutPolicy.width(containerWidth: Double(availableSize.width), itemCount: component.items.count, percent: manualPercent))
                targetContainerSize = CGSize(width: width, height: availableSize.height)
                usesSystemLayout = false
            } else {
                targetContainerSize = availableSize
                usesSystemLayout = component.usesSystemLayout
            }
            let size = self.bar.update(
                transition: transition,
                component: AnyComponent(TabBarComponent(
                    theme: component.theme,
                    strings: component.strings,
                    items: component.items,
                    search: nil,
                    selectedId: component.selectedId,
                    outerInsets: component.outerInsets,
                    showItemTitles: true,
                    usesSystemLayout: usesSystemLayout,
                    rgBarHeight: .regular
                )),
                environment: {},
                containerSize: targetContainerSize
            )
            if let view = self.bar.view {
                if view.superview == nil {
                    self.addSubview(view)
                }
                transition.setFrame(view: view, frame: CGRect(origin: .zero, size: size))
            }
            return size
        }
    }

    public func makeView() -> View {
        return View(frame: .zero)
    }

    public func update(view: View, availableSize: CGSize, state: EmptyComponentState, environment: Environment<Empty>, transition: ComponentTransition) -> CGSize {
        return view.update(component: self, availableSize: availableSize, transition: transition)
    }
}
