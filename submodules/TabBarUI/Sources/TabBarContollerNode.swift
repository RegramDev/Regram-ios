import RGSimpleSettings
import Foundation
import UIKit
import AsyncDisplayKit
import Display
import TelegramPresentationData
import ComponentFlow
import ComponentDisplayAdapters
import TabBarComponent
import TabBarLayout
import GlassControls

final class TabBarControllerNode: ASDisplayNode {
    private struct Params: Equatable {
        let layout: ContainerViewLayout
        let toolbar: Toolbar?
        let isTabBarHidden: Bool
        let currentControllerSearchState: ViewController.TabBarSearchState?
        // MARK: Regram — sizing preferences must invalidate cached content insets too.
        let rgBottomBarSettings: RGBottomBarSettings
        /// The side placement depends on it, and with it the bottom inset the tab gets.
        let itemCount: Int
        
        init(
            layout: ContainerViewLayout,
            toolbar: Toolbar?,
            isTabBarHidden: Bool,
            currentControllerSearchState: ViewController.TabBarSearchState?,
            itemCount: Int
        ) {
            self.layout = layout
            self.toolbar = toolbar
            self.isTabBarHidden = isTabBarHidden
            self.currentControllerSearchState = currentControllerSearchState
            self.rgBottomBarSettings = RGSimpleSettings.shared.bottomBarSettings
            self.itemCount = itemCount
        }
    }
    
    private struct LayoutResult {
        let params: Params
        let bottomInset: CGFloat?
        
        init(params: Params, bottomInset: CGFloat?) {
            self.params = params
            self.bottomInset = bottomInset
        }
    }
    
    private final class View: UIView {
        var onLayout: (() -> Void)?
        
        override func layoutSubviews() {
            super.layoutSubviews()
            
            self.onLayout?()
        }
    }
    
    private var theme: PresentationTheme
    private var strings: PresentationStrings
    private let itemSelected: (Int, Bool, [ASDisplayNode]) -> Void
    private let itemHasDoubleTapAction: (Int) -> Bool
    private let itemDoubleTapped: (Int) -> Void
    private let contextAction: (Int, ContextExtractedContentContainingView, ContextGesture) -> Void
    
    private var tabBarView = ComponentView<Empty>()
    // MARK: Regram — track temporary search/toolbar hides as well as empty content.
    private var tabBarContentState: RGTabBarPresentationState?
    private var needsTabBarRecreation = false
    
    private let disabledOverlayNode: ASDisplayNode
    private var toolbar: ComponentView<Empty>?
    private let toolbarActionSelected: (ToolbarActionOption) -> Void
    private let disabledPressed: () -> Void
    private let activateSearch: () -> Void
    private let deactivateSearch: () -> Void
    
    private(set) var tabBarItems: [TabBarNodeItem] = []
    private(set) var selectedIndex: Int = 0

    private weak var currentController: ViewController?
    
    private var layoutResult: LayoutResult?
    /// What the last layout pass applied to the bar; its placement is nil while the bar is horizontal.
    private var appliedPlacement: TabBarAppliedPlacement?
    private var isUpdateRequested: Bool = false
    private var isChangingSelectedIndex: Bool = false
    // MARK: Regram — width/name changes are live layout updates, not restart-only settings.
    private var rgAppearanceObserver: NSObjectProtocol?
    var rgAppearanceChanged: (() -> Void)?
    
    /// `isInPlace`: the controller's node is already in the hierarchy beside the previous one's (`insertNeighbourController`,
    /// after a swipe between tabs) and stays there: inserting it again would take its view out and put it back.
    func setCurrentController(_ controller: ViewController?, isInPlace: Bool = false) -> () -> Void {
        guard controller !== self.currentController else {
            return {}
        }
        
        let previousNode = self.currentController?.displayNode
        self.currentController = controller
        if let currentControllerNode = self.currentController?.displayNode {
            if !(isInPlace && currentControllerNode.supernode === self) {
                if let previousNode {
                    self.insertSubnode(currentControllerNode, aboveSubnode: previousNode)
                } else {
                    self.insertSubnode(currentControllerNode, at: 0)
                }
            }
            if let tabBarView = self.tabBarView.view {
                self.view.bringSubviewToFront(tabBarView)
            }
        }
        
        return { [weak self, weak previousNode] in
            if previousNode !== self?.currentController?.displayNode {
                previousNode?.removeFromSupernode()
            }
        }
    }
    
    /// Puts the content of a tab next to the current one into the hierarchy for a swipe between tabs: right above the
    /// current tab's content (the two are side by side), so under the bar.
    func insertNeighbourController(_ controller: ViewController) {
        let neighbourNode = controller.displayNode
        if let currentNode = self.currentController?.displayNode, currentNode !== neighbourNode, currentNode.supernode === self {
            self.insertSubnode(neighbourNode, aboveSubnode: currentNode)
        } else {
            self.insertSubnode(neighbourNode, at: 0)
        }
    }
    
    /// The bottom inset the last layout pass gave the current tab; nil before one, and when the tab keeps its own.
    var currentBottomInset: CGFloat? {
        return self.layoutResult?.bottomInset
    }

    var currentSearchNode: ASDisplayNode? {
        if let tabBarComponentView = self.tabBarView.view as? RGConfigurableTabBarComponent.View {
            return tabBarComponentView.currentSearchNode
        }
        return nil
    }
    
    init(theme: PresentationTheme, strings: PresentationStrings, itemSelected: @escaping (Int, Bool, [ASDisplayNode]) -> Void, itemHasDoubleTapAction: @escaping (Int) -> Bool, itemDoubleTapped: @escaping (Int) -> Void, contextAction: @escaping (Int, ContextExtractedContentContainingView, ContextGesture) -> Void, swipeAction: @escaping (Int, TabBarItemSwipeDirection) -> Void, toolbarActionSelected: @escaping (ToolbarActionOption) -> Void, disabledPressed: @escaping () -> Void, activateSearch: @escaping () -> Void, deactivateSearch: @escaping () -> Void) {
        self.theme = theme
        self.strings = strings
        self.itemSelected = itemSelected
        self.itemHasDoubleTapAction = itemHasDoubleTapAction
        self.itemDoubleTapped = itemDoubleTapped
        self.contextAction = contextAction
        self.disabledOverlayNode = ASDisplayNode()
        self.disabledOverlayNode.backgroundColor = theme.rootController.tabBar.backgroundColor.withAlphaComponent(0.5)
        self.disabledOverlayNode.alpha = 0.0
        self.toolbarActionSelected = toolbarActionSelected
        self.disabledPressed = disabledPressed
        self.activateSearch = activateSearch
        self.deactivateSearch = deactivateSearch

        super.init()
        
        self.setViewBlock({
            return View(frame: CGRect())
        })
        
        (self.view as? View)?.onLayout = { [weak self] in
            guard let self else {
                return
            }
            if self.isUpdateRequested {
                self.isUpdateRequested = false
                if let layoutResult = self.layoutResult {
                    let _ = self.updateImpl(params: layoutResult.params, transition: .immediate)
                }
            }
        }
        
        self.backgroundColor = theme.list.plainBackgroundColor
        self.rgAppearanceObserver = NotificationCenter.default.addObserver(forName: RGTabBarLayoutPolicy.settingsChanged, object: nil, queue: .main) { [weak self] _ in
            guard let self else { return }
            if let update = self.rgAppearanceChanged { update() }
            else { self.requestUpdate() }
        }
        
        //self.addSubnode(self.tabBarNode)
        //self.addSubnode(self.disabledOverlayNode)
    }

    deinit {
        if let observer = self.rgAppearanceObserver { NotificationCenter.default.removeObserver(observer) }
    }
    
    override func didLoad() {
        super.didLoad()
        
        self.disabledOverlayNode.view.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(self.disabledTapGesture(_:))))
    }
    
    @objc private func disabledTapGesture(_ recognizer: UITapGestureRecognizer) {
        if case .ended = recognizer.state {
            self.disabledPressed()
        }
    }
    
    func updateTheme(_ theme: PresentationTheme) {
        self.theme = theme
        self.backgroundColor = theme.list.plainBackgroundColor
        
        self.disabledOverlayNode.backgroundColor = theme.rootController.tabBar.backgroundColor.withAlphaComponent(0.5)
        self.requestUpdate()
    }
    
    func updateIsTabBarEnabled(_ value: Bool, transition: ContainedViewLayoutTransition) {
        transition.updateAlpha(node: self.disabledOverlayNode, alpha: value ? 0.0 : 1.0)
    }
    
    // MARK: Regram — only transient hides belong here; user visibility is read afresh in layout.
    var tabBarHidden = false {
        didSet {
            if self.tabBarHidden != oldValue {
                self.requestUpdate()
            }
        }
    }
    
    /// Where the bar goes in `layout` when it is vertical, nil for the horizontal bar. Every path that lays
    /// out a tab asks this, so they agree on whether the bar's inset applies.
    func sidePlacement(for layout: ContainerViewLayout) -> TabBarSidePlacement? {
        return nil // MARK: Regram — retain our horizontal configurable bottom bar.
    }
    
    /// The bottom inset the current tab gets, or nil to leave the tab's own.
    func containerLayoutUpdated(_ layout: ContainerViewLayout, toolbar: Toolbar?, transition: ContainedViewLayoutTransition) -> CGFloat? {
        let params = Params(layout: layout, toolbar: toolbar, isTabBarHidden: RGHiddenTabBarPolicy.isHidden(transientlyHidden: self.tabBarHidden, isTabBarVisible: RGSimpleSettings.shared.bottomBarSettings.isBottomBarVisible), currentControllerSearchState: self.currentController?.tabBarSearchState, itemCount: self.tabBarItems.count)
        if let layoutResult = self.layoutResult, layoutResult.params == params {
            return layoutResult.bottomInset
        } else {
            if case .tablet = params.layout.deviceMetrics.type, self.layoutResult?.params.layout.inputHeight != params.layout.inputHeight {
                keyboardFrameLog("TabBar inputHeight=\(String(describing: params.layout.inputHeight)) width=\(params.layout.size.width)")
            }
            let bottomInset = self.updateImpl(params: params, transition: transition)
            self.layoutResult = LayoutResult(params: params, bottomInset: bottomInset)
            return bottomInset
        }
    }
    
    private func requestUpdate() {
        self.isUpdateRequested = true
        self.view.setNeedsLayout()
    }
    
    // MARK: Regram — map native controllers to stable configurable tab identities.
    private func rgItemId(for item: UITabBarItem) -> RGBottomBarItemId? {
        // MARK: Regram — animation names are absent under Reduce Motion.
        switch item.tag {
        case 0x524701: return .contacts
        case 0x524702: return .calls
        case 0x524703: return .chats
        case 0x524704: return .settings
        default: break
        }
        switch item.animationName {
        case "TabContacts":
            return .contacts
        case "TabCalls":
            return .calls
        case "TabChats":
            return .chats
        case "TabSettings":
            return .settings
        default:
            if item.ringSelection {
                return .settings
            }
            return nil
        }
    }

    // MARK: Regram — expose the visual left-to-right controller order for tab swiping and preloading.
    var rgOrderedVisibleControllerIndices: [Int] {
        let bottomBarSettings = RGSimpleSettings.shared.bottomBarSettings
        guard bottomBarSettings.isBottomBarVisible else {
            return []
        }
        let indicesById: [RGBottomBarItemId: Int] = Dictionary(uniqueKeysWithValues: self.tabBarItems.enumerated().compactMap { index, item -> (RGBottomBarItemId, Int)? in
            guard let id = self.rgItemId(for: item.item) else {
                return nil
            }
            return (id, index)
        })
        var ordered = bottomBarSettings.visibleBottomItems.compactMap { indicesById[$0] }
        let upstreamIndices = self.tabBarItems.enumerated().compactMap { index, item -> Int? in
            return self.rgItemId(for: item.item) == nil ? index : nil
        }
        if !upstreamIndices.isEmpty {
            let insertionIndex = [RGBottomBarItemId.chats, .settings].compactMap { indicesById[$0] }.compactMap { anchorIndex in
                ordered.firstIndex(of: anchorIndex)
            }.first ?? ordered.count
            ordered.insert(contentsOf: upstreamIndices, at: insertionIndex)
        }
        return ordered
    }

    private func updateImpl(params: Params, transition: ContainedViewLayoutTransition) -> CGFloat? {
        var panelsBottomInset: CGFloat = params.layout.insets(options: []).bottom
        if params.layout.metrics.widthClass == .regular, let inputHeight = params.layout.inputHeight, inputHeight != 0.0 {
            panelsBottomInset = inputHeight + 8.0
        }
        panelsBottomInset = tabBarFloatingBottomInset(bottomInset: panelsBottomInset)

        let sidePlacement = self.sidePlacement(for: params.layout)
        let isCompact = tabBarIsCompact(layout: params.layout, sidePlacement: sidePlacement)
        // Where iOS 27 would switch its tab bar to the wide variant (a vertically compact phone, the bar at least
        // 568pt wide), the bar keeps its own horizontal layout; elsewhere a horizontal bar takes iOS 27's portrait one.
        let isWide = params.layout.size.width > params.layout.size.height && params.layout.size.width >= 568.0
        let isSystemLayout = sidePlacement == nil && !isCompact && !isWide

        var keyboardBottomInset: CGFloat = 0.0
        if let currentController = self.currentController {
            if let tabBarSearchState = currentController.tabBarSearchState, tabBarSearchState.isActive, let inputHeight = params.layout.inputHeight, inputHeight != 0.0 {
                keyboardBottomInset = inputHeight + 8.0
            }
        }

        var sideInset: CGFloat = 12.0
        if max(panelsBottomInset, keyboardBottomInset) <= 28.0 {
            sideInset = 20.0
        }
        
        // MARK: Regram — shared ordered layout, external slot and search presentation.
        let bottomBarSettings = params.rgBottomBarSettings
        let tabBarItemsById: [RGBottomBarItemId: (index: Int, item: TabBarNodeItem)] = Dictionary(uniqueKeysWithValues: self.tabBarItems.enumerated().compactMap { index, item -> (RGBottomBarItemId, (Int, TabBarNodeItem))? in
            guard let id = self.rgItemId(for: item.item) else {
                return nil
            }
            return (id, (index, item))
        })
        let makeNativeComponentItem: (Int, TabBarNodeItem) -> TabBarComponent.Item? = { [weak self] index, item in
            guard let self else {
                return nil
            }
            // MARK: Regram — retained components and gesture timers outlive changes to the tab order.
            let currentIndex: () -> Int? = { [weak self] in
                return self?.tabBarItems.firstIndex(where: { $0.item === item.item })
            }
            return TabBarComponent.Item(
                content: .tabBarItem(item.item),
                action: { [weak self] isLongTap in
                    guard let self, let index = currentIndex() else { return }
                    self.itemSelected(index, isLongTap, [])
                },
                doubleTapAction: self.itemHasDoubleTapAction(index) ? { [weak self] in
                    guard let self, let index = currentIndex() else { return }
                    self.itemDoubleTapped(index)
                } : nil,
                contextAction: { [weak self] gesture, sourceView in
                    guard let self, let index = currentIndex() else { return }
                    self.contextAction(index, sourceView, gesture)
                }
            )
        }

        let makeComponentItem: (RGBottomBarItemId) -> TabBarComponent.Item? = { id in
            guard let item = tabBarItemsById[id] else { return nil }
            return makeNativeComponentItem(item.index, item.item)
        }
        var visibleComponentItems: [TabBarComponent.Item] = bottomBarSettings.visibleBottomItems.compactMap { makeComponentItem($0) }
        // MARK: Regram — retain new upstream tabs (13.2 News) when their native feature is enabled.
        if bottomBarSettings.isBottomBarVisible {
            let upstreamItems = self.tabBarItems.enumerated().compactMap { index, item -> TabBarComponent.Item? in
                guard self.rgItemId(for: item.item) == nil else { return nil }
                return makeNativeComponentItem(index, item)
            }
            let insertionIndex = [RGBottomBarItemId.chats, .settings].compactMap { tabBarItemsById[$0] }.compactMap { anchor in
                visibleComponentItems.firstIndex(where: { item in
                    if case let .tabBarItem(nativeItem) = item.content { return nativeItem === anchor.item.item }
                    return false
                })
            }.first ?? visibleComponentItems.count
            visibleComponentItems.insert(contentsOf: upstreamItems, at: insertionIndex)
        }
        let externalComponentItem: TabBarComponent.Item? = nil // MARK: Regram — visibility-only bottom bar uses pure upstream tabs.


        let tabBarBottomInset: CGFloat
        let tabBarSideInset: CGFloat
        if isSystemLayout {
            // iOS 27 floats the bar at least 21pt above the bottom edge and from the sides (`minimumPlatterInsets`),
            // and higher by as much as the safe area reaches past the home affordance's 21pt allowance in a 34pt
            // portrait inset.
            tabBarBottomInset = max(max(21.0, params.layout.insets(options: []).bottom - 13.0), keyboardBottomInset)
            tabBarSideInset = 21.0
        } else {
            tabBarBottomInset = max(panelsBottomInset, keyboardBottomInset)
            tabBarSideInset = sideInset
        }

        let previousAppliedPlacement = self.tabBarView.view == nil ? nil : self.appliedPlacement
        let appliedPlacement = TabBarAppliedPlacement(placement: sidePlacement, containerSize: params.layout.size, isHidden: params.isTabBarHidden)
        self.appliedPlacement = appliedPlacement
        // Folding or unfolding switches the axis without animation. A rotation that moves the vertical bar
        // fades it from its old place to its new one instead of moving it across the screen.
        var transition = transition
        var tabBarFrameTransition = transition
        var crossfadeDuration: Double?
        switch tabBarPlacementChange(from: previousAppliedPlacement, to: appliedPlacement) {
        case .animate:
            break
        case .immediate:
            transition = .immediate
            tabBarFrameTransition = .immediate
        case .crossfade:
            tabBarFrameTransition = .immediate
            if case let .animated(duration, _) = transition {
                crossfadeDuration = duration
            }
        }
        
        var selectedId: AnyHashable?
        if self.selectedIndex < self.tabBarItems.count {
            let selectedItem = self.tabBarItems[self.selectedIndex].item
            let isBottomSelected = visibleComponentItems.contains(where: { item in
                if case let .tabBarItem(tabBarItem) = item.content {
                    return tabBarItem === selectedItem
                } else {
                    return false
                }
            })
            let isExternalSelected: Bool
            if let externalComponentItem, case let .tabBarItem(tabBarItem) = externalComponentItem.content {
                isExternalSelected = tabBarItem === selectedItem
            } else {
                isExternalSelected = false
            }
            if isBottomSelected || isExternalSelected {
                selectedId = ObjectIdentifier(selectedItem)
            }
        }
        // MARK: Regram — hidden toolbar glass must not be reused when the bar returns.
        let hasTabBarItems = !visibleComponentItems.isEmpty
        let hasVisibleTabBarContent = hasTabBarItems || externalComponentItem != nil
        let presentationState = RGTabBarPresentationState(hasItems: hasTabBarItems, hasContent: hasVisibleTabBarContent, isHidden: params.isTabBarHidden, hasToolbar: params.toolbar != nil)
        if presentationState.requiresFreshGlass(after: self.tabBarContentState) {
            self.needsTabBarRecreation = true
        }
        self.tabBarContentState = presentationState
        if self.needsTabBarRecreation && presentationState.isVisible {
            self.needsTabBarRecreation = false
            let previousTabBarView = self.tabBarView
            self.tabBarView = ComponentView<Empty>()
            previousTabBarView.view?.removeFromSuperview()
        }

        var tabBarTransition = ComponentTransition(transition)
        if self.isChangingSelectedIndex {
            self.isChangingSelectedIndex = false
            tabBarTransition = .spring(duration: 0.4)
        }
        if self.tabBarView.view == nil {
            tabBarTransition = .immediate
        }
        let tabBarSize = self.tabBarView.update(
            transition: tabBarTransition,
            component: AnyComponent(RGConfigurableTabBarComponent(
                theme: self.theme,
                strings: self.strings,
                items: visibleComponentItems,
                externalItem: externalComponentItem,
                selectedId: selectedId,
                outerInsets: UIEdgeInsets(top: 0.0, left: tabBarSideInset, bottom: tabBarBottomInset, right: tabBarSideInset),
                showItemTitles: true,
                height: .regular, // MARK: Regram — keep native height and labels; honor automatic or manual bar width.
                rgWidthPercent: bottomBarSettings.automaticWidth ? 0 : RGTabBarLayoutPolicy.normalizedPercent(bottomBarSettings.buttonWidthFillRatio),
                usesSystemLayout: isSystemLayout
            )),
            environment: {},
            containerSize: sidePlacement?.frame.size ?? CGSize(width: params.layout.size.width - tabBarSideInset * 2.0, height: 100.0)
        )
        let tabBarFrame: CGRect
        if let sidePlacement {
            tabBarFrame = params.isTabBarHidden ? sidePlacement.hiddenFrame(containerWidth: params.layout.size.width) : sidePlacement.frame
        } else {
            let centeredX: CGFloat
            if isSystemLayout {
                // UIKit rounds the centered bar to pixels half away from zero.
                centeredX = floor((params.layout.size.width - tabBarSize.width) * 0.5 * UIScreenScale + 0.5) / UIScreenScale
            } else {
                centeredX = floor((params.layout.size.width - tabBarSize.width) * 0.5)
            }
            tabBarFrame = CGRect(origin: CGPoint(x: centeredX, y: params.layout.size.height - (params.isTabBarHidden ? 0.0 : (tabBarSize.height + tabBarBottomInset))), size: tabBarSize)
        }
        
        if let tabBarComponentView = self.tabBarView.view {
            // MARK: Regram — attach restored glass at its final size and opacity without jumping from zero.
            let wasNotInHierarchy = tabBarComponentView.superview == nil
            let viewTransition: ContainedViewLayoutTransition
            if wasNotInHierarchy {
                viewTransition = .immediate
                tabBarComponentView.frame = tabBarFrame
                self.view.addSubview(tabBarComponentView)
            } else {
                viewTransition = transition
            }
            let tabBarAlpha: CGFloat = !params.isTabBarHidden && params.toolbar == nil && hasVisibleTabBarContent ? 1.0 : 0.0 // MARK: Regram
            if let crossfadeDuration, let previousAppliedPlacement, let previousPlacement = previousAppliedPlacement.placement {
                if !previousAppliedPlacement.isHidden && tabBarComponentView.alpha > 0.0, let snapshotView = tabBarComponentView.snapshotView(afterScreenUpdates: false) {
                    snapshotView.frame = previousPlacement.movedFrame(from: previousAppliedPlacement.containerSize, to: params.layout.size)
                    self.view.insertSubview(snapshotView, aboveSubview: tabBarComponentView)
                    snapshotView.layer.animateAlpha(from: 1.0, to: 0.0, duration: crossfadeDuration * 0.5, removeOnCompletion: false, completion: { [weak snapshotView] _ in
                        snapshotView?.removeFromSuperview()
                    })
                }
                if !params.isTabBarHidden && tabBarAlpha > 0.0 {
                    tabBarComponentView.layer.animateAlpha(from: 0.0, to: tabBarAlpha, duration: crossfadeDuration * 0.5, delay: crossfadeDuration * 0.5)
                }
            }
            (wasNotInHierarchy ? viewTransition : tabBarFrameTransition).updateFrame(view: tabBarComponentView, frame: tabBarFrame)
            viewTransition.updateAlpha(layer: tabBarComponentView.layer, alpha: tabBarAlpha)
            tabBarComponentView.isUserInteractionEnabled = tabBarAlpha > 0.0 // MARK: Regram
            tabBarComponentView.accessibilityElementsHidden = tabBarAlpha == 0.0 // MARK: Regram
        }
        
        tabBarFrameTransition.updateFrame(node: self.disabledOverlayNode, frame: tabBarFrame)
        
        let toolbarHeight = 44.0
        let toolbarFrame: CGRect
        if sidePlacement != nil {
            toolbarFrame = tabBarSideToolbarFrame(layout: params.layout, sideMargin: sideInset, bottomInset: panelsBottomInset, height: toolbarHeight)
        } else {
            toolbarFrame = CGRect(origin: CGPoint(x: sideInset, y: params.layout.size.height - panelsBottomInset - toolbarHeight), size: CGSize(width: params.layout.size.width - sideInset * 2.0, height: toolbarHeight))
        }
        
        if let toolbarData = params.toolbar {
            let toolbar: ComponentView<Empty>
            var toolbarTransition = ComponentTransition(transition)
            if let current = self.toolbar {
                toolbar = current
            } else {
                toolbar = ComponentView()
                self.toolbar = toolbar
                toolbarTransition = .immediate
            }
            
            let _ = toolbar.update(
                transition: toolbarTransition,
                component: AnyComponent(GlassControlPanelComponent(
                    theme: self.theme,
                    leftItem: toolbarData.leftAction.flatMap { value in
                        return GlassControlPanelComponent.Item(
                            items: [GlassControlGroupComponent.Item(
                                id: "left_" + value.title,
                                content: .text(value.title),
                                foregroundColor: value.customTitleColor,
                                action: value.isEnabled ? { [weak self] in
                                    guard let self else {
                                        return
                                    }
                                    self.toolbarActionSelected(.left)
                                } : nil
                            )],
                            background: .panel
                        )
                    },
                    centralItem: toolbarData.middleAction.flatMap { value in
                        return GlassControlPanelComponent.Item(
                            items: [GlassControlGroupComponent.Item(
                                id: "right_" + value.title,
                                content: .text(value.title),
                                foregroundColor: value.customTitleColor,
                                action: value.isEnabled ? { [weak self] in
                                    guard let self else {
                                        return
                                    }
                                    self.toolbarActionSelected(.middle)
                                } : nil
                            )],
                            background: .panel
                        )
                    },
                    rightItem: toolbarData.rightAction.flatMap { value in
                        return GlassControlPanelComponent.Item(
                            items: [GlassControlGroupComponent.Item(
                                id: "right_" + value.title,
                                content: .text(value.title),
                                foregroundColor: value.customTitleColor,
                                action: value.isEnabled ? { [weak self] in
                                    guard let self else {
                                        return
                                    }
                                    self.toolbarActionSelected(.right)
                                } : nil
                            )],
                            background: .panel
                        )
                    },
                    centerAlignmentIfPossible: true
                )),
                environment: {},
                containerSize: toolbarFrame.size
            )
            
            if let toolbarView = toolbar.view {
                if toolbarView.superview == nil {
                    self.view.addSubview(toolbarView)
                    toolbarView.alpha = 0.0
                }
                toolbarTransition.setFrame(view: toolbarView, frame: toolbarFrame)
                ComponentTransition(transition).setAlpha(view: toolbarView, alpha: 1.0)
            }
        } else if let toolbar = self.toolbar {
            self.toolbar = nil
            if let toolbarView = toolbar.view {
                ComponentTransition(transition).setAlpha(view: toolbarView, alpha: 0.0, completion: { [weak toolbarView] _ in
                    toolbarView?.removeFromSuperview()
                })
            }
        }
        
        if sidePlacement != nil {
            // The content already keeps clear of the strip through the side safe inset; only the edit
            // toolbar at the bottom needs an inset.
            return params.toolbar != nil ? panelsBottomInset + toolbarHeight : nil
        }
        // MARK: Regram — preserve bottom inset for edit toolbar even when the tab bar itself is hidden.
        let tabBarInset = params.layout.size.height - tabBarFrame.minY
        if params.toolbar != nil {
            return max(tabBarInset, panelsBottomInset + toolbarHeight)
        }
        return tabBarInset
    }
    
    func frameForControllerTab(at index: Int) -> CGRect? {
        guard let tabBarView = self.tabBarView.view as? RGConfigurableTabBarComponent.View else {
            return nil
        }
        guard self.tabBarItems.indices.contains(index), let itemFrame = tabBarView.frameForItem(id: AnyHashable(ObjectIdentifier(self.tabBarItems[index].item))) else {
            return nil
        }
        return self.view.convert(itemFrame, from: tabBarView)
    }
    
    func isPointInsideContentArea(point: CGPoint) -> Bool {
        guard let tabBarView = self.tabBarView.view else {
            return false
        }
        if let sidePlacement = self.appliedPlacement?.placement {
            switch sidePlacement.edge {
            case .left:
                return point.x > tabBarView.frame.maxX
            case .right:
                return point.x < tabBarView.frame.minX
            }
        }
        if point.y < tabBarView.frame.minY {
            return true
        }
        return false
    }
    
    func updateTabBarItems(items: [TabBarNodeItem]) {
        self.tabBarItems = items
        self.requestUpdate()
    }
    
    func updateSelectedIndex(index: Int) {
        self.selectedIndex = index
        self.isChangingSelectedIndex = true
        self.requestUpdate()
    }
}
