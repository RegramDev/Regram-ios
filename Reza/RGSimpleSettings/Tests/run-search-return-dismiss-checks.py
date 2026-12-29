#!/usr/bin/env python3
"""Exercise production ChatList v2, legacy ChatList, and SearchDisplayController search auto-exit on disappear."""
import argparse
from pathlib import Path
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[3]


def read_source(relative: str, baseline: bool) -> str:
    if baseline:
        return subprocess.check_output(['git', 'show', 'HEAD:' + relative], cwd=ROOT, text=True)
    return (ROOT / relative).read_text()


def extract_block(text: str, marker: str) -> str:
    start = text.index(marker)
    opening = text.index('{', start)
    end, depth = opening + 1, 1
    while depth:
        depth += (text[end] == '{') - (text[end] == '}')
        end += 1
    return text[start:end]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--baseline', action='store_true')
    args = parser.parse_args()

    v2_screen = read_source('submodules/TelegramUI/Components/ChatList/ChatListV2Screen/Sources/ChatListV2Screen.swift', args.baseline)
    v2_search = read_source('submodules/TelegramUI/Components/ChatList/ChatListV2Screen/Sources/ChatListV2ScreenSearch.swift', args.baseline)
    legacy_controller = read_source('submodules/ChatListUI/Sources/ChatListController.swift', args.baseline)
    legacy_node = read_source('submodules/ChatListUI/Sources/ChatListControllerNode.swift', args.baseline)
    sdc_source = read_source('submodules/SearchUI/Sources/SearchDisplayController.swift', args.baseline)
    sbn_source = read_source('submodules/SearchBarNode/Sources/SearchBarNode.swift', args.baseline)

    v2_disappear = extract_block(v2_screen, '    override public func viewDidDisappear(_ animated: Bool)').replace('override public func', 'override func')
    v2_deactivate_start = v2_search.index('    public func deactivateSearch(animated: Bool)')
    v2_deactivate_end = v2_search.index('\n    /// The voice chat\'s overlay', v2_deactivate_start)
    v2_deactivate = v2_search[v2_deactivate_start:v2_deactivate_end].replace('public func', 'func')

    legacy_disappear = extract_block(legacy_controller, '    override public func viewDidDisappear(_ animated: Bool)').replace('override public func', 'override func')
    legacy_deactivate = extract_block(legacy_controller, '    public func deactivateSearch(animated: Bool)').replace('public func', 'func')
    legacy_node_deactivate = extract_block(legacy_node, '    func deactivateSearch(placeholderNode: SearchBarPlaceholderNode?, animated: Bool)')
    sdc_deactivate = extract_block(sdc_source, '    public func deactivate(placeholder: SearchBarPlaceholderNode?, animated: Bool = true, completion: (() -> Void)? = nil)').replace('public func', 'func')
    sbn_transition_out = extract_block(sbn_source, '    public func transitionOut(to node: SearchBarPlaceholderNode, transition: ContainedViewLayoutTransition, completion: @escaping () -> Void)')

    if not args.baseline:
        assert 'else { // MARK: Regram' in sbn_transition_out and 'completion()' in sbn_transition_out.split('else { // MARK: Regram', 1)[1], (
            'SearchBarNode.transitionOut must invoke completion() when takenSearchPlaceholderContentView is nil'
        )

    fixture = r'''
import Foundation

var mockMediaTime: Double = 100.0
func CACurrentMediaTime() -> Double { mockMediaTime }

enum Curve: Equatable { case spring }
enum ContainedViewLayoutTransition: Equatable {
    case immediate
    case animated(duration: Double, curve: Curve)
    var isAnimated: Bool {
        if case .animated = self { return true }
        return false
    }
}

struct ContainerViewLayout {}
struct CGRect: Equatable {
    var x: Double = 0, y: Double = 0, w: Double = 0, h: Double = 0
    func offsetBy(dx: Double, dy: Double) -> CGRect { CGRect(x: x + dx, y: y + dy, w: w, h: h) }
}

final class RGSimpleSettings {
    static let shared = RGSimpleSettings()
    var bottomBarSettings = RGBottomBarSettings()
}

final class Layer {
    var alphaAnimations = 0
    var completeAlphaFinished = false
    func animateAlpha(from: Double, to: Double, duration: Double, removeOnCompletion: Bool = true, completion: ((Bool) -> Void)? = nil) {
        alphaAnimations += 1
        completion?(completeAlphaFinished)
    }
}

class ASDisplayNode {
    let layer = Layer()
    var isUserInteractionEnabled = true
    var accessibilityElementsHidden = false
    var removedCount = 0
    func removeFromSupernode() { removedCount += 1 }
}

final class SearchBarPlaceholderNode: ASDisplayNode {
    var frame = CGRect(x: 0, y: 10, w: 320, h: 44)
    var putBackCount = 0
    func putBackContents() { putBackCount += 1 }
}

final class NavigationBarSearchContentNode {
    let placeholderNode = SearchBarPlaceholderNode()
}

final class ChatListNavigationBar {
    final class View {
        var searchContentNode: NavigationBarSearchContentNode? = NavigationBarSearchContentNode()
    }
}

final class SearchBarNode: ASDisplayNode {
    var deactivateCalls = 0
    var transitionOutCalls: [ContainedViewLayoutTransition] = []
    var closeIconCalls: [Bool] = []
    var hasTakenContent = true
    func deactivate(clear: Bool) { deactivateCalls += 1 }
    func animateCloseIcon(isVisible: Bool) { closeIconCalls.append(isVisible) }
    func transitionOut(to placeholder: SearchBarPlaceholderNode, transition: ContainedViewLayoutTransition, completion: @escaping () -> Void) {
        transitionOutCalls.append(transition)
        if hasTakenContent {
            placeholder.putBackContents()
            completion()
        } else {
            completion()
        }
    }
}

final class MockSearchDisplayController {
    var deactivateCalls: [(hasPlaceholder: Bool, animated: Bool)] = []
    var layoutTransitions: [ContainedViewLayoutTransition] = []
    func deactivate(placeholder: SearchBarPlaceholderNode?, animated: Bool, completion: (() -> Void)? = nil) {
        deactivateCalls.append((placeholder != nil, animated))
        completion?()
    }
    func containerLayoutUpdated(_ layout: ContainerViewLayout, navigationBarHeight: Double, transition: ContainedViewLayoutTransition) {
        layoutTransitions.append(transition)
    }
}

final class VoiceChatOverlayController {
    var visibilityUpdates = 0
    func updateVisibility() { visibilityUpdates += 1 }
}

final class NavigationController {
    var globalOverlayControllers: [AnyObject] = []
}

final class TabBarController {
    var hiddenUpdates: [(Bool, ContainedViewLayoutTransition)] = []
    func updateIsTabBarHidden(_ hidden: Bool, transition: ContainedViewLayoutTransition) {
        hiddenUpdates.append((hidden, transition))
    }
}

// MARK: - Production SearchDisplayController.deactivate harness
final class ProductionSearchDisplayController {
    var searchBar: SearchBarNode? = SearchBarNode()
    var searchBarIsExternal = false
    var closeReplacesScreenButton = false
    let backgroundNode = ASDisplayNode()
    let contentNode = ASDisplayNode()
SDC_DEACTIVATE
}

// MARK: - Production ChatListV2Screen harness
class BaseV2Controller {
    var parent: AnyObject?
    var navigationController: AnyObject?
    func viewDidDisappear(_ animated: Bool) {}
}

final class V2HeaderHost {
    var headerView: ChatListNavigationBar.View? = ChatListNavigationBar.View()
    var height: Double = 96.0
}

final class V2ComponentView {
    var isShown = true
    var pagesAccessibilityHidden = false
    var activeSearch: Int? = 1
    var headerHost: V2HeaderHost? = V2HeaderHost()
    func setIsShown(_ shown: Bool) { isShown = shown }
    func setPagesAccessibilityHidden(_ hidden: Bool) { pagesAccessibilityHidden = hidden }
}

final class V2ScreenHarness: BaseV2Controller {
    var v2SearchDisplayController: MockSearchDisplayController?
    var disappearingSearchController: MockSearchDisplayController?
    var previousSearchToggleTimestamp: Double?
    var isSearchActive: Bool = false
    var sideListSelectedTopicIconFileId: Int64?
    var currentContainerLayout: ContainerViewLayout? = ContainerViewLayout()
    var componentView: V2ComponentView? = V2ComponentView()
    var headerTransitions: [ContainedViewLayoutTransition] = []
    var voiceChatUpdates = 0

    func headerContentUpdated(transition: ContainedViewLayoutTransition) {
        headerTransitions.append(transition)
    }
    func updateVoiceChatOverlayVisibility() {
        voiceChatUpdates += 1
    }

V2_DISAPPEAR
V2_DEACTIVATE
}

// MARK: - Production Legacy ChatListController + ChatListControllerNode harness
enum Location { case chatList(ChatListGroup) }
enum ChatListGroup { case root, archive }

final class ViewController {
    struct TabBarSearchState: Equatable { let isActive: Bool }
}

final class DisposableStub {
    var nilCount = 0
    func set(_ value: Any?) { if value == nil { nilCount += 1 } }
}

final class LegacyNavBarHolder {
    var view: AnyObject? = ChatListNavigationBar.View()
}

final class LegacyDisplayNode {
    var searchDisplayController: MockSearchDisplayController?
    var disappearingSearchDisplayController: MockSearchDisplayController?
    var isSearchDisplayControllerActive: Int? = 1
    let mainContainerNode = ASDisplayNode()
    var inlineStackContainerNode: ASDisplayNode? = ASDisplayNode()
    var containerLayout: (ContainerViewLayout, Int, Int, Double, Int)? = (ContainerViewLayout(), 0, 0, 96.0, 0)
    var navigationBarView = LegacyNavBarHolder()
    var tempAllowAvatarExpansion = false
    var clearHighlightCalls = 0
    weak var controller: LegacyControllerHarness?

    func clearHighlightAnimated(_ animated: Bool) { clearHighlightCalls += 1 }
LEGACY_NODE_DEACTIVATE
}

class BaseLegacyController {
    var parent: AnyObject?
    var navigationController: AnyObject?
    var displayNavigationBar = false
    var tabBarSearchState: ViewController.TabBarSearchState?
    func viewDidDisappear(_ animated: Bool) {}
    func setDisplayNavigationBar(_ value: Bool, transition: ContainedViewLayoutTransition) {
        displayNavigationBar = value
    }
    func updateTabBarSearchState(_ state: ViewController.TabBarSearchState, transition: ContainedViewLayoutTransition) {
        tabBarSearchState = state
    }
}

final class LegacyStoryPeerListView { func cancelLoadingItem() {} }
final class LegacyHeaderView { func storyPeerListView() -> LegacyStoryPeerListView? { LegacyStoryPeerListView() } }

final class LegacyControllerHarness: BaseLegacyController {
    var location: Location = .chatList(.root)
    var dismissSearchOnDisappear = false
    var isSearchActive = false
    var previousSearchToggleTimestamp: Double?
    var sideListSelectedTopicIconFileId: Int64?
    let chatListDisplayNode = LegacyDisplayNode()
    let sharedOpenStoryProgressDisposable = DisposableStub()
    var layoutTransitions: [ContainedViewLayoutTransition] = []

    override init() {
        super.init()
        chatListDisplayNode.controller = self
    }

    func requestLayout(transition: ContainedViewLayoutTransition) {
        layoutTransitions.append(transition)
    }
    func chatListHeaderView() -> LegacyHeaderView? { LegacyHeaderView() }

LEGACY_DISAPPEAR
LEGACY_DEACTIVATE
}

@main enum Tests {
    static func main() {
        var checks = 0
        func check(_ value: Bool, _ message: String) {
            checks += 1
            if !value { print("FAIL:", message); exit(1) }
        }

        // 1. ChatList v2: active search -> viewDidDisappear exits cleanly (even within 0.6s debounce).
        do {
            mockMediaTime = 100.2
            let tabBar = TabBarController()
            let v2 = V2ScreenHarness()
            v2.parent = tabBar
            let sdc = MockSearchDisplayController()
            v2.v2SearchDisplayController = sdc
            v2.isSearchActive = true
            v2.previousSearchToggleTimestamp = 100.0 // < 0.6s ago
            v2.sideListSelectedTopicIconFileId = 42

            // Interactive animated deactivate still respects 0.6s debounce.
            v2.deactivateSearch(animated: true)
            check(v2.isSearchActive && v2.v2SearchDisplayController === sdc, "v2 animated deactivate must keep 0.6s debounce")

            // Non-disappearing interactions (modal/gallery/context menu/tabs) never call viewDidDisappear: search stays active.
            check(v2.componentView?.activeSearch != nil && tabBar.hiddenUpdates.isEmpty, "v2 search stays open before viewDidDisappear")

            // Pushed chat covers chat list -> viewDidDisappear fires -> immediate non-animated teardown bypassing debounce.
            v2.viewDidDisappear(true)
            check(!v2.isSearchActive, "v2 search must auto-exit on viewDidDisappear")
            check(v2.v2SearchDisplayController == nil && v2.disappearingSearchController == nil, "v2 search display controller must be cleared synchronously")
            check(v2.componentView?.activeSearch == nil, "v2 activeSearch must clear")
            check(v2.componentView?.pagesAccessibilityHidden == false, "v2 pages accessibility must restore")
            check(v2.sideListSelectedTopicIconFileId == nil, "v2 topic icon tag selection must clear")
            check(v2.headerTransitions == [.immediate], "v2 off-screen header update must be immediate")
            check(sdc.deactivateCalls.count == 1 && sdc.deactivateCalls[0].animated == false && sdc.deactivateCalls[0].hasPlaceholder, "v2 must deactivate non-animated with placeholder")
            check(sdc.layoutTransitions.isEmpty, "v2 non-animated teardown must not run animated search relayout")
            check(tabBar.hiddenUpdates.count == 1 && tabBar.hiddenUpdates[0].0 == false && tabBar.hiddenUpdates[0].1 == .immediate, "v2 must restore tab bar immediately")
            check(v2.previousSearchToggleTimestamp == nil, "v2 off-screen teardown must not block immediate re-open on return")
            check(v2.voiceChatUpdates == 1, "v2 must refresh voice chat overlay visibility")

            // Subsequent purposefulAction / second viewDidDisappear is a clean idempotent no-op.
            v2.deactivateSearch(animated: false)
            v2.viewDidDisappear(true)
            check(tabBar.hiddenUpdates.count == 1 && sdc.deactivateCalls.count == 1, "v2 repeated deactivation must be idempotent")
        }

        // 2. ChatList v2: viewDidDisappear when search is NOT active is a no-op.
        do {
            let tabBar = TabBarController()
            let v2 = V2ScreenHarness()
            v2.parent = tabBar
            v2.componentView?.activeSearch = nil
            v2.viewDidDisappear(true)
            check(tabBar.hiddenUpdates.isEmpty && v2.headerTransitions.isEmpty, "v2 viewDidDisappear without search must not touch header or tab bar")
        }

        // 3. ChatList v2: normal interactive animated close after >0.6s still animates cleanly.
        do {
            mockMediaTime = 200.0
            let tabBar = TabBarController()
            let v2 = V2ScreenHarness()
            v2.parent = tabBar
            let sdc = MockSearchDisplayController()
            v2.v2SearchDisplayController = sdc
            v2.isSearchActive = true
            v2.previousSearchToggleTimestamp = 199.0
            v2.deactivateSearch(animated: true)
            check(!v2.isSearchActive && v2.headerTransitions == [.animated(duration: 0.5, curve: .spring)], "v2 animated X close keeps spring header animation")
            check(sdc.layoutTransitions == [.animated(duration: 0.4, curve: .spring)], "v2 animated X close keeps search relayout")
            check(tabBar.hiddenUpdates.count == 1 && tabBar.hiddenUpdates[0].1 == .animated(duration: 0.4, curve: .spring), "v2 animated X close restores tab bar with spring")
            check(v2.previousSearchToggleTimestamp == 200.0, "v2 animated X close records debounce timestamp")
        }

        // 4. Legacy ChatListController: active search -> viewDidDisappear exits cleanly (even within 0.6s debounce).
        do {
            mockMediaTime = 300.2
            let tabBar = TabBarController()
            let nav = NavigationController()
            let voiceChat = VoiceChatOverlayController()
            nav.globalOverlayControllers = [voiceChat]
            let legacy = LegacyControllerHarness()
            legacy.parent = tabBar
            legacy.navigationController = nav
            let sdc = MockSearchDisplayController()
            legacy.chatListDisplayNode.searchDisplayController = sdc
            legacy.displayNavigationBar = false
            legacy.isSearchActive = true
            legacy.previousSearchToggleTimestamp = 300.0
            legacy.sideListSelectedTopicIconFileId = 7

            // Animated deactivate still respects 0.6s debounce.
            legacy.deactivateSearch(animated: true)
            check(legacy.isSearchActive && !legacy.displayNavigationBar, "legacy animated deactivate keeps 0.6s debounce")

            // viewDidDisappear bypasses debounce and tears down immediately.
            legacy.viewDidDisappear(true)
            check(!legacy.isSearchActive && legacy.displayNavigationBar, "legacy search must auto-exit on viewDidDisappear")
            check(legacy.chatListDisplayNode.searchDisplayController == nil && legacy.chatListDisplayNode.disappearingSearchDisplayController == nil, "legacy search controller must clear synchronously")
            check(legacy.chatListDisplayNode.isSearchDisplayControllerActive == nil, "legacy activeSearch flag must clear")
            check(legacy.tabBarSearchState == .init(isActive: false), "legacy tabBarSearchState must reset")
            check(legacy.sideListSelectedTopicIconFileId == nil, "legacy topic tag must clear")
            check(legacy.layoutTransitions == [.immediate, .immediate], "legacy off-screen relayouts must be immediate")
            check(sdc.deactivateCalls.count == 1 && sdc.deactivateCalls[0].animated == false, "legacy must deactivate non-animated")
            check(sdc.layoutTransitions.isEmpty, "legacy non-animated teardown must not run animated search relayout")
            check(tabBar.hiddenUpdates.count == 1 && tabBar.hiddenUpdates[0].0 == false && tabBar.hiddenUpdates[0].1 == .immediate, "legacy must restore tab bar immediately")
            check(legacy.previousSearchToggleTimestamp == nil, "legacy off-screen teardown must not block immediate re-open on return")
            check(voiceChat.visibilityUpdates == 1, "legacy must refresh voice chat overlay visibility")
        }

        // 5. Legacy ChatListController: viewDidDisappear without search is a no-op.
        do {
            let tabBar = TabBarController()
            let legacy = LegacyControllerHarness()
            legacy.parent = tabBar
            legacy.displayNavigationBar = true
            legacy.isSearchActive = false
            legacy.viewDidDisappear(true)
            check(tabBar.hiddenUpdates.isEmpty && legacy.layoutTransitions.isEmpty, "legacy viewDidDisappear without search must not touch layout or tab bar")
        }

        // 6. SearchDisplayController.deactivate(placeholder: nil, animated: false): detaches bar immediately without CAAnimation.
        do {
            let sdc = ProductionSearchDisplayController()
            var completed = false
            sdc.deactivate(placeholder: nil, animated: false, completion: { completed = true })
            check(completed, "SearchDisplayController non-animated deactivate must complete synchronously")
            check(sdc.searchBar!.deactivateCalls == 1, "SearchDisplayController must resign keyboard input")
            check(sdc.searchBar!.removedCount == 1 && sdc.searchBar!.layer.alphaAnimations == 0, "non-animated deactivate with nil placeholder must detach searchBar immediately without alpha animation")
            check(sdc.backgroundNode.removedCount == 1 && sdc.contentNode.removedCount == 1, "non-animated deactivate must remove background and content nodes")
        }

        // 7. SearchDisplayController.deactivate(placeholder: non-nil, animated: false): transitions immediately and puts back placeholder contents.
        do {
            let sdc = ProductionSearchDisplayController()
            let placeholder = SearchBarPlaceholderNode()
            var completed = false
            sdc.deactivate(placeholder: placeholder, animated: false, completion: { completed = true })
            check(completed, "SearchDisplayController non-animated deactivate with placeholder must complete synchronously")
            check(sdc.searchBar!.transitionOutCalls == [.immediate], "non-animated deactivate must transitionOut immediately")
            check(placeholder.putBackCount == 1 && sdc.searchBar!.removedCount == 1, "placeholder contents must be restored and searchBar detached")
        }

        print("ChatList search auto-exit on disappear:", checks, "checks passed (ChatList v2, legacy ChatList, debounce bypass, immediate off-screen teardown, SearchDisplayController).")
    }
}
'''
    fixture = (
        fixture
        .replace('SDC_DEACTIVATE', sdc_deactivate)
        .replace('V2_DISAPPEAR', v2_disappear)
        .replace('V2_DEACTIVATE', v2_deactivate)
        .replace('LEGACY_NODE_DEACTIVATE', legacy_node_deactivate)
        .replace('LEGACY_DISAPPEAR', legacy_disappear)
        .replace('LEGACY_DEACTIVATE', legacy_deactivate)
    )

    with tempfile.TemporaryDirectory(prefix='regram-search-return-dismiss-') as directory:
        folder = Path(directory)
        (folder / 'Tests.swift').write_text(fixture)
        binary = folder / 'tests'
        subprocess.run(
            [
                'xcrun', 'swiftc', '-swift-version', '5', '-parse-as-library', '-warnings-as-errors',
                str(ROOT / 'Reza/RGSimpleSettings/Sources/RGBottomBarSettings.swift'),
                str(folder / 'Tests.swift'),
                '-o', str(binary),
            ],
            check=True,
        )
        result = subprocess.run([str(binary)], capture_output=True, text=True, timeout=30)
        if args.baseline:
            if result.returncode == 0:
                raise SystemExit('Baseline unexpectedly passed! Output: ' + result.stdout)
            print('Confirmed baseline failure:', result.stdout.strip())
        else:
            print(result.stdout, end='')
            if result.returncode:
                raise SystemExit(result.stderr or result.returncode)


if __name__ == '__main__':
    main()
