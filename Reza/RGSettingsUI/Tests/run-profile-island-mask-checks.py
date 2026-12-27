#!/usr/bin/env python3
"""Check Profile v2 PeerInfoIslandPane mask color propagation across pin/unpin and swipe reveals."""
from pathlib import Path
import argparse
import subprocess
import tempfile

root = Path(__file__).resolve().parents[3]
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('--baseline', action='store_true', help='Run checks against HEAD instead of the working tree')
args = parser.parse_args()


def read_source(rel_path: str) -> str:
    if args.baseline:
        return subprocess.check_output(['git', 'show', 'HEAD:' + rel_path], cwd=root, text=True)
    return (root / rel_path).read_text()


def extract_block(source: str, start_marker: str, end_marker: str) -> str:
    start = source.index(start_marker)
    end = source.index(end_marker, start)
    return source[start:end]


container_src = read_source('submodules/TelegramUI/Components/PeerInfo/PeerInfoPanes/Sources/PeerInfoPaneContainerNode.swift')
members_src = read_source('submodules/TelegramUI/Components/PeerInfo/PeerInfoPanes/Sources/Panes/PeerInfoMembersPane.swift')
groups_src = read_source('submodules/TelegramUI/Components/PeerInfo/PeerInfoPanes/Sources/Panes/PeerInfoGroupsInCommonPaneNode.swift')
visual_src = read_source('submodules/TelegramUI/Components/PeerInfo/PeerInfoVisualMediaPaneNode/Sources/PeerInfoVisualMediaPaneNode.swift')
gifts_src = read_source('submodules/TelegramUI/Components/PeerInfo/PeerInfoVisualMediaPaneNode/Sources/PeerInfoGiftsPaneNode.swift')

wrapper_class = extract_block(
    container_src,
    'public final class PeerInfoPaneWrapper {',
    '\nprivate final class GiftsTabItemComponent:',
)
container_update_mask = extract_block(
    container_src,
    '    public func updateIslandMaskColor(_ color: UIColor?, transition: ContainedViewLayoutTransition) {',
    '\n    public func updateIslandBackgroundSource(',
)
members_update_mask = extract_block(
    members_src,
    '    public func updateIslandMaskColor(_ color: UIColor?, transition: ContainedViewLayoutTransition) {',
    '\n    private func updateListBackground(',
)
groups_update_mask = extract_block(
    groups_src,
    '    public func updateIslandMaskColor(_ color: UIColor?, transition: ContainedViewLayoutTransition) {',
    '\n    /// The list background, island and masks',
)
visual_update_mask = extract_block(
    visual_src,
    '    public func updateIslandMaskColor(_ color: UIColor?, transition: ContainedViewLayoutTransition) {',
    '\n    private func updateListBackground(',
)
gifts_update_mask = extract_block(
    gifts_src,
    '    public func updateIslandMaskColor(_ color: UIColor?, transition: ContainedViewLayoutTransition) {',
    '\n    /// v2\'s look switch',
)

fixture = r'''
import Foundation

public struct CGSize: Equatable {
    public var width: Double
    public var height: Double
    public init(width: Double = 0, height: Double = 0) { self.width = width; self.height = height }
}
public typealias CGFloat = Double
public struct UIColor: Equatable {
    public var name: String
    public var alpha: Double
    public init(_ name: String, alpha: Double = 1.0) { self.name = name; self.alpha = alpha }
    public var cgColor: UIColor { self }
    public static let groupedGray = UIColor("groupedGray")
    public static let plainWhite = UIColor("plainWhite")
    public static let clear = UIColor("clear", alpha: 0.0)
    public func withMultipliedAlpha(_ factor: Double) -> UIColor {
        UIColor(self.name, alpha: self.alpha * factor)
    }
}
public enum ContainedViewLayoutTransition: Equatable {
    case immediate
    case animated(duration: Double)
    public func updateTintColor(view: UIView, color: UIColor) {
        view.tintColor = color
        view.appliedTransitions.append((color, self))
    }
}
public final class CALayer {
    public var backgroundColor: UIColor?
    public var applied: [(UIColor, ContainedViewLayoutTransition)] = []
}
public class UIView {
    public var tintColor: UIColor?
    public var isHidden: Bool = false
    public var appliedTransitions: [(UIColor, ContainedViewLayoutTransition)] = []
}
public final class EdgeEffectView {
    public let colorLayer = CALayer()
    public func updateColor(color: UIColor, transition: ContainedViewLayoutTransition) {
        self.colorLayer.backgroundColor = color
    }
}
public final class BackgroundNode {
    public let layer = CALayer()
    public var backgroundColor: UIColor? {
        didSet { self.layer.backgroundColor = self.backgroundColor }
    }
}
public final class GiftsListView {
    public var pageColor: UIColor?
    public var updateCount = 0
}
public struct ListTheme {
    public var blocksBackgroundColor: UIColor
}
public final class PresentationTheme {
    public var list: ListTheme
    public init(blocksBackgroundColor: UIColor) { self.list = ListTheme(blocksBackgroundColor: blocksBackgroundColor) }
}
public final class PresentationData {
    public var theme: PresentationTheme
    public init(theme: PresentationTheme) { self.theme = theme }
}
public struct DeviceMetrics {}
public enum PeerInfoPaneKey: Hashable { case members, groupsInCommon, files, gifts }

public protocol PeerInfoPaneNode: AnyObject {
    var parentController: AnyObject? { get set }
    func removeFromSupernode()
    func update(size: CGSize, topInset: CGFloat, sideInset: CGFloat, bottomInset: CGFloat, deviceMetrics: DeviceMetrics, visibleHeight: CGFloat, isScrollingLockedAtTop: Bool, expandProgress: CGFloat, navigationHeight: CGFloat, presentationData: PresentationData, synchronous: Bool, transition: ContainedViewLayoutTransition)
}
public protocol PeerInfoIslandPane: AnyObject {
    func updateIslandMaskColor(_ color: UIColor?, transition: ContainedViewLayoutTransition)
}

public func peerInfoApplyPageTint(view: UIView, color: UIColor, transition: ContainedViewLayoutTransition) {
    if view.tintColor == color {
        return
    }
    view.tintColor = color
    view.appliedTransitions.append((color, transition))
}
public func peerInfoApplyPageColor(layer: CALayer, keyPath: String, previous: UIColor?, color: UIColor, transition: ContainedViewLayoutTransition, set: () -> Void) {
    if let previous, previous == color {
        return
    }
    set()
    layer.applied.append((color, transition))
}

WRAPPER_CLASS

final class PendingHolder {
    let pane: PeerInfoPaneWrapper
    init(_ pane: PeerInfoPaneWrapper) { self.pane = pane }
}

final class PaneContainer {
    var currentPanes: [PeerInfoPaneKey: PeerInfoPaneWrapper] = [:]
    var pendingPanes: [PeerInfoPaneKey: PendingHolder] = [:]
    var islandMaskColor: UIColor?

CONTAINER_UPDATE_MASK
}

final class MembersPane: PeerInfoPaneNode, PeerInfoIslandPane {
    var parentController: AnyObject?
    var islandMaskColor: UIColor?
    var appliedBlocksBackgroundColor: UIColor?
    var animatesThemeChanges = true
    let listMaskView = UIView()
    var currentParams: (size: CGSize, isScrollingLockedAtTop: Bool)?
    var updateCount = 0

    func removeFromSupernode() {}
    func update(size: CGSize, topInset: CGFloat, sideInset: CGFloat, bottomInset: CGFloat, deviceMetrics: DeviceMetrics, visibleHeight: CGFloat, isScrollingLockedAtTop: Bool, expandProgress: CGFloat, navigationHeight: CGFloat, presentationData: PresentationData, synchronous: Bool, transition: ContainedViewLayoutTransition) {
        self.updateCount += 1
        self.currentParams = (size, isScrollingLockedAtTop)
        let maskColor = self.islandMaskColor ?? presentationData.theme.list.blocksBackgroundColor
        if self.animatesThemeChanges {
            peerInfoApplyPageTint(view: self.listMaskView, color: maskColor, transition: transition)
        } else {
            self.listMaskView.tintColor = maskColor
        }
        self.appliedBlocksBackgroundColor = presentationData.theme.list.blocksBackgroundColor
    }

MEMBERS_UPDATE_MASK
}

final class GroupsPane: PeerInfoPaneNode, PeerInfoIslandPane {
    var parentController: AnyObject?
    var islandMaskColor: UIColor?
    var animatesThemeChanges = true
    let listMaskView = UIView()
    var currentParams: (size: CGSize, presentationData: PresentationData)?
    var updateCount = 0

    func removeFromSupernode() {}
    func update(size: CGSize, topInset: CGFloat, sideInset: CGFloat, bottomInset: CGFloat, deviceMetrics: DeviceMetrics, visibleHeight: CGFloat, isScrollingLockedAtTop: Bool, expandProgress: CGFloat, navigationHeight: CGFloat, presentationData: PresentationData, synchronous: Bool, transition: ContainedViewLayoutTransition) {
        self.updateCount += 1
        self.currentParams = (size, presentationData)
        let maskColor = self.islandMaskColor ?? presentationData.theme.list.blocksBackgroundColor
        if self.animatesThemeChanges {
            peerInfoApplyPageTint(view: self.listMaskView, color: maskColor, transition: transition)
        } else {
            self.listMaskView.tintColor = maskColor
        }
    }

GROUPS_UPDATE_MASK
}

final class VisualPane: PeerInfoPaneNode, PeerInfoIslandPane {
    var parentController: AnyObject?
    var islandMaskColor: UIColor?
    var followsLayoutPresentationData = true
    let listMaskView = UIView()
    var currentParams: (size: CGSize, presentationData: PresentationData)?
    var updateCount = 0

    func removeFromSupernode() {}
    func update(size: CGSize, topInset: CGFloat, sideInset: CGFloat, bottomInset: CGFloat, deviceMetrics: DeviceMetrics, visibleHeight: CGFloat, isScrollingLockedAtTop: Bool, expandProgress: CGFloat, navigationHeight: CGFloat, presentationData: PresentationData, synchronous: Bool, transition: ContainedViewLayoutTransition) {
        self.updateCount += 1
        self.currentParams = (size, presentationData)
        let maskColor = self.islandMaskColor ?? presentationData.theme.list.blocksBackgroundColor
        if self.followsLayoutPresentationData {
            peerInfoApplyPageTint(view: self.listMaskView, color: maskColor, transition: transition)
        } else {
            self.listMaskView.tintColor = maskColor
        }
    }

VISUAL_UPDATE_MASK
}

final class GiftsPane: PeerInfoPaneNode, PeerInfoIslandPane {
    var parentController: AnyObject?
    var receivesPageColor = false
    var pageColor: UIColor?
    let backgroundNode = BackgroundNode()
    var panelEdgeEffectView: EdgeEffectView? = EdgeEffectView()
    let giftsListView = GiftsListView()
    var currentParams: (size: CGSize, presentationData: PresentationData)?
    var updateCount = 0

    func removeFromSupernode() {}
    func update(size: CGSize, topInset: CGFloat, sideInset: CGFloat, bottomInset: CGFloat, deviceMetrics: DeviceMetrics, visibleHeight: CGFloat, isScrollingLockedAtTop: Bool, expandProgress: CGFloat, navigationHeight: CGFloat, presentationData: PresentationData, synchronous: Bool, transition: ContainedViewLayoutTransition) {
        self.updateCount += 1
        self.currentParams = (size, presentationData)
        let backgroundColor = self.pageColor ?? presentationData.theme.list.blocksBackgroundColor
        if self.receivesPageColor {
            peerInfoApplyPageColor(layer: self.backgroundNode.layer, keyPath: "backgroundColor", previous: self.backgroundNode.backgroundColor?.cgColor, color: backgroundColor, transition: transition, set: {
                self.backgroundNode.backgroundColor = backgroundColor
            })
        } else {
            self.backgroundNode.backgroundColor = backgroundColor
        }
        self.giftsListView.updateCount += 1
        if self.receivesPageColor, let panelEdgeEffectView = self.panelEdgeEffectView {
            let colorLayer = panelEdgeEffectView.colorLayer
            peerInfoApplyPageColor(layer: colorLayer, keyPath: "backgroundColor", previous: colorLayer.backgroundColor, color: backgroundColor, transition: transition, set: {
                panelEdgeEffectView.updateColor(color: backgroundColor, transition: .immediate)
            })
        }
    }

GIFTS_UPDATE_MASK
}

func require(_ condition: Bool, _ message: String) {
    if !condition {
        fputs("FAIL: \(message)\n", stderr)
        exit(1)
    }
}

@main enum Checks {
    static func main() {
        let standardData = PresentationData(theme: PresentationTheme(blocksBackgroundColor: .groupedGray))
        let coloredData = PresentationData(theme: PresentationTheme(blocksBackgroundColor: .clear))
        let size = CGSize(width: 440, height: 842)
        let metrics = DeviceMetrics()

        func layOut(_ wrapper: PeerInfoPaneWrapper, presentationData: PresentationData = standardData, transition: ContainedViewLayoutTransition = .immediate) {
            wrapper.update(
                size: size,
                topInset: 180,
                sideInset: 0,
                bottomInset: 34,
                deviceMetrics: metrics,
                visibleHeight: 842,
                isScrollingLockedAtTop: false,
                expandProgress: 1.0,
                navigationHeight: 114,
                presentationData: presentationData,
                synchronous: false,
                transition: transition
            )
        }

        let container = PaneContainer()
        let members = MembersPane()
        let groups = GroupsPane()
        let visual = VisualPane()
        let gifts = GiftsPane()
        let pendingMembers = MembersPane()

        let membersWrapper = PeerInfoPaneWrapper(key: .members, node: members)
        let groupsWrapper = PeerInfoPaneWrapper(key: .groupsInCommon, node: groups)
        let visualWrapper = PeerInfoPaneWrapper(key: .files, node: visual)
        let giftsWrapper = PeerInfoPaneWrapper(key: .gifts, node: gifts)
        let pendingWrapper = PeerInfoPaneWrapper(key: .members, node: pendingMembers)

        container.currentPanes[.members] = membersWrapper
        container.currentPanes[.groupsInCommon] = groupsWrapper
        container.currentPanes[.files] = visualWrapper
        container.currentPanes[.gifts] = giftsWrapper
        container.pendingPanes[.members] = PendingHolder(pendingWrapper)

        // 1. Initial pinned-arrival frame BEFORE dispatched look switch (islandMaskColor is still nil).
        for wrapper in [membersWrapper, groupsWrapper, visualWrapper, giftsWrapper, pendingWrapper] {
            layOut(wrapper)
        }
        require(members.listMaskView.tintColor == .groupedGray, "Members should start on groupedGray")
        require(groups.listMaskView.tintColor == .groupedGray, "Groups should start on groupedGray")
        require(visual.listMaskView.tintColor == .groupedGray, "Visual should start on groupedGray")
        require(gifts.backgroundNode.backgroundColor == .groupedGray, "Gifts should start on groupedGray")

        // Verify unchanged layout still coalesces when mask color does not change.
        let countBeforeCoalesce = members.updateCount
        layOut(membersWrapper)
        require(members.updateCount == countBeforeCoalesce, "PeerInfoPaneWrapper must coalesce identical params")

        // 2. Pin look switch on standard light profile (Issue #71 exact scenario):
        //    geometry & presentationData are IDENTICAL; only islandMaskColor changes nil -> plainWhite.
        let switchAnim = ContainedViewLayoutTransition.animated(duration: 0.3)
        container.updateIslandMaskColor(.plainWhite, transition: switchAnim)
        for wrapper in [membersWrapper, groupsWrapper, visualWrapper, giftsWrapper, pendingWrapper] {
            layOut(wrapper, transition: switchAnim)
        }
        require(members.listMaskView.tintColor == .plainWhite, "Members listMaskView stayed stuck on groupedGray after pinning (#71)")
        require(members.listMaskView.appliedTransitions.last.map { $0 == (.plainWhite, switchAnim) } == true, "Members mask did not animate with look switch")
        require(groups.listMaskView.tintColor == .plainWhite, "Groups listMaskView stayed stuck on groupedGray after pinning")
        require(visual.listMaskView.tintColor == .plainWhite, "Visual listMaskView stayed stuck on groupedGray after pinning")
        require(gifts.backgroundNode.backgroundColor == .plainWhite, "Gifts background stayed stuck on groupedGray after pinning")
        require(gifts.panelEdgeEffectView?.colorLayer.backgroundColor == .plainWhite, "Gifts edge effect stayed stuck on groupedGray")
        require(gifts.giftsListView.updateCount == 2, "Gifts list view did not re-layout for new pageColor")
        require(pendingMembers.listMaskView.tintColor == .plainWhite, "Pending pane missed islandMaskColor update")

        // 3. Horizontal swipe toward a chat tab (applyChatWallpaperReveal): NO subsequent paneContainer.update().
        let halfWhite = UIColor.plainWhite.withMultipliedAlpha(0.5)
        container.updateIslandMaskColor(halfWhite, transition: .immediate)
        require(members.listMaskView.tintColor == halfWhite, "Members mask did not track swipe reveal")
        require(groups.listMaskView.tintColor == halfWhite, "Groups mask did not track swipe reveal")
        require(visual.listMaskView.tintColor == halfWhite, "Visual mask did not track swipe reveal")
        require(gifts.backgroundNode.backgroundColor == halfWhite, "Gifts background did not track swipe reveal")

        // Swipe released back to island tab (still no subsequent paneContainer.update()).
        container.updateIslandMaskColor(.plainWhite, transition: switchAnim)
        require(members.listMaskView.tintColor == .plainWhite, "Members mask did not restore after swipe release")
        require(gifts.backgroundNode.backgroundColor == .plainWhite, "Gifts background did not restore after swipe release")

        // 4. Unpin back to groupedGray on standard light profile (same geometry & presentationData ===):
        //    updateIslandMaskColor(nil) must NOT resolve against old theme prematurely, and wrapper MUST call update().
        container.updateIslandMaskColor(nil, transition: switchAnim)
        require(members.listMaskView.tintColor == .plainWhite, "Unpinning must defer nil resolution until update() (3035f543cb I1)")
        for wrapper in [membersWrapper, groupsWrapper, visualWrapper, giftsWrapper] {
            layOut(wrapper, transition: switchAnim)
        }
        require(members.listMaskView.tintColor == .groupedGray, "Members listMaskView stayed white after unpinning")
        require(groups.listMaskView.tintColor == .groupedGray, "Groups listMaskView stayed white after unpinning")
        require(visual.listMaskView.tintColor == .groupedGray, "Visual listMaskView stayed white after unpinning")
        require(gifts.backgroundNode.backgroundColor == .groupedGray, "Gifts background stayed white after unpinning")

        // 5. Unpinning a whole-page colored profile (3035f543cb I1): nil resolves against incoming colored theme (.clear), never groupedGray.
        container.updateIslandMaskColor(.plainWhite, transition: .immediate)
        layOut(membersWrapper, presentationData: standardData, transition: .immediate)
        let transitionsBeforeColoredUnpin = members.listMaskView.appliedTransitions.count
        container.updateIslandMaskColor(nil, transition: switchAnim)
        require(members.listMaskView.appliedTransitions.count == transitionsBeforeColoredUnpin, "Nil mask must not flash groupedGray before colored theme arrives")
        layOut(membersWrapper, presentationData: coloredData, transition: switchAnim)
        require(members.listMaskView.tintColor == .clear, "Colored profile unpin should resolve nil against incoming .clear theme")

        print("Profile island mask checks passed: pin/unpin invalidation, all 4 island panes, pending panes, swipe reveals, coalescing, and colored unpin preservation")
    }
}
'''.replace('WRAPPER_CLASS', wrapper_class) \
   .replace('CONTAINER_UPDATE_MASK', container_update_mask) \
   .replace('MEMBERS_UPDATE_MASK', members_update_mask) \
   .replace('GROUPS_UPDATE_MASK', groups_update_mask) \
   .replace('VISUAL_UPDATE_MASK', visual_update_mask) \
   .replace('GIFTS_UPDATE_MASK', gifts_update_mask)

with tempfile.TemporaryDirectory(prefix='reza-island-mask-checks-') as directory:
    work = Path(directory)
    swift = work / 'Checks.swift'
    swift.write_text(fixture)
    binary = work / 'checks'
    subprocess.run(
        ['xcrun', 'swiftc', '-swift-version', '5', '-parse-as-library', '-warnings-as-errors', str(swift), '-o', str(binary)],
        check=True,
    )
    subprocess.run([str(binary)], check=True)
