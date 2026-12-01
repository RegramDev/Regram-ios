import Foundation
import UIKit
import Display
import AsyncDisplayKit
import SwiftSignalKit
import TelegramCore
import TelegramPresentationData
import ItemListUI
import PresentationDataUtils
import AppBundle
import RGStrings // MARK: Regram
import RGSimpleSettings // MARK: Regram

private func generateBorderImage(theme: PresentationTheme, bordered: Bool, selected: Bool) -> UIImage? {
    return generateImage(CGSize(width: 30.0, height: 30.0), rotatedContext: { size, context in
        let bounds = CGRect(origin: CGPoint(), size: size)
        context.clear(bounds)
        
        let lineWidth: CGFloat
        if selected {
            var accentColor = theme.list.itemAccentColor
            if accentColor.rgb == 0xffffff {
                accentColor = UIColor(rgb: 0x999999)
            }
            context.setStrokeColor(accentColor.cgColor)
            lineWidth = 2.0 - UIScreenPixel
        } else {
            context.setStrokeColor(theme.list.disclosureArrowColor.withAlphaComponent(0.4).cgColor)
            lineWidth = 1.0 - UIScreenPixel
        }
        
        if bordered || selected {
            context.setLineWidth(lineWidth)
            context.strokeEllipse(in: bounds.insetBy(dx: lineWidth / 2.0, dy: lineWidth / 2.0))
        }
    })?.stretchableImage(withLeftCapWidth: 15, topCapHeight: 15)
}

class ThemeSettingsAppIconItem: ListViewItem, ItemListItem {
    var sectionId: ItemListSectionId
    
    let theme: PresentationTheme
    let strings: PresentationStrings
    let systemStyle: ItemListSystemStyle
    let icons: [PresentationAppIcon]
    let isPremium: Bool
    let currentIconName: String?
    let updated: (PresentationAppIcon) -> Void
    let tag: ItemListItemTag?
    
    init(theme: PresentationTheme, strings: PresentationStrings, systemStyle: ItemListSystemStyle, sectionId: ItemListSectionId, icons: [PresentationAppIcon], isPremium: Bool, currentIconName: String?, updated: @escaping (PresentationAppIcon) -> Void, tag: ItemListItemTag? = nil) {
        self.theme = theme
        self.strings = strings
        self.systemStyle = systemStyle
        self.icons = icons
        self.isPremium = isPremium
        self.currentIconName = currentIconName
        self.updated = updated
        self.tag = tag
        self.sectionId = sectionId
    }
    
    func nodeConfiguredForParams(async: @escaping (@escaping () -> Void) -> Void, params: ListViewItemLayoutParams, synchronousLoads: Bool, neighbors: ListViewItemNeighbors, completion: @escaping (ListViewItemNode, @escaping () -> (Signal<Void, NoError>?, (ListViewItemApply) -> Void)) -> Void) {
        async {
            let node = ThemeSettingsAppIconItemNode()
            let (layout, apply) = node.asyncLayout()(self, params, itemListNeighbors(item: self, topFacet: neighbors.previous?.base(ItemListNeighborFacet.self), bottomFacet: neighbors.next?.base(ItemListNeighborFacet.self)))
            
            node.contentSize = layout.contentSize
            node.insets = layout.insets
            
            Queue.mainQueue().async {
                completion(node, {
                    return (nil, { _ in apply() })
                })
            }
        }
    }
    
    func updateNode(async: @escaping (@escaping () -> Void) -> Void, node: @escaping () -> ListViewItemNode, params: ListViewItemLayoutParams, neighbors: ListViewItemNeighbors, animation: ListViewItemUpdateAnimation, completion: @escaping (ListViewItemNodeLayout, @escaping (ListViewItemApply) -> Void) -> Void) {
        Queue.mainQueue().async {
            if let nodeValue = node() as? ThemeSettingsAppIconItemNode {
                let makeLayout = nodeValue.asyncLayout()
                
                async {
                    let (layout, apply) = makeLayout(self, params, itemListNeighbors(item: self, topFacet: neighbors.previous?.base(ItemListNeighborFacet.self), bottomFacet: neighbors.next?.base(ItemListNeighborFacet.self)))
                    Queue.mainQueue().async {
                        completion(layout, { _ in
                            apply()
                        })
                    }
                }
            }
        }
    }
}

private let badgeSize = CGSize(width: 24.0, height: 24.0)
private let badgeStrokeSize: CGFloat = 2.0

private final class ThemeSettingsAppIconNode : ASDisplayNode {
    private let iconNode: ASImageNode
    private let overlayNode: ASImageNode
    fileprivate let lockNode: ASImageNode
    private let textNode: ImmediateTextNode
    private var action: (() -> Void)?
    
    private let activateAreaNode: AccessibilityAreaNode
    
    private var locked = false
    
    override init() {
        self.iconNode = ASImageNode()
        self.iconNode.clipsToBounds = true
        self.iconNode.frame = CGRect(origin: CGPoint(), size: CGSize(width: 63.0, height: 63.0))
        self.iconNode.isLayerBacked = true
        self.iconNode.cornerRadius = 15.0
        
        self.overlayNode = ASImageNode()
        self.overlayNode.frame = CGRect(origin: CGPoint(), size: CGSize(width: 63.0, height: 63.0))
        self.overlayNode.isLayerBacked = true
        
        self.lockNode = ASImageNode()
        self.lockNode.contentMode = .scaleAspectFit
        self.lockNode.displaysAsynchronously = false
        self.lockNode.isUserInteractionEnabled = false
        
        self.textNode = ImmediateTextNode()
        self.textNode.isUserInteractionEnabled = false
        self.textNode.displaysAsynchronously = false
        // MARK: Regram — allow two-line titles so descriptive cat icon names never clip on one line.
        self.textNode.maximumNumberOfLines = 2
        self.textNode.truncationType = .end
        self.textNode.textAlignment = .center
        
        self.activateAreaNode = AccessibilityAreaNode()
        self.activateAreaNode.accessibilityTraits = [.button]
        
        super.init()
        
        self.addSubnode(self.iconNode)
        self.addSubnode(self.overlayNode)
        self.addSubnode(self.textNode)
        self.addSubnode(self.lockNode)
        self.addSubnode(self.activateAreaNode)
    }
    
    func setup(theme: PresentationTheme, icon: UIImage, title: NSAttributedString, locked: Bool, color: UIColor, bordered: Bool, selected: Bool, borderImage: UIImage? = nil, action: @escaping () -> Void) {
        self.locked = locked
        self.iconNode.image = icon
        self.textNode.attributedText = title
        self.overlayNode.image = borderImage ?? generateBorderImage(theme: theme, bordered: bordered, selected: selected)
        self.lockNode.isHidden = !locked
        self.action = {
            action()
        }
        
        self.activateAreaNode.accessibilityLabel = title.string
        var accessibilityTraits: UIAccessibilityTraits = [.button]
        if locked {
            accessibilityTraits.insert(.notEnabled)
        }
        if selected {
            // The current icon (the accent border and title on screen).
            accessibilityTraits.insert(.selected)
        }
        self.activateAreaNode.accessibilityTraits = accessibilityTraits
        
        self.setNeedsLayout()
    }
    
    override func didLoad() {
        super.didLoad()
        
        self.view.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(self.tapGesture(_:))))
    }
    
    @objc func tapGesture(_ recognizer: UITapGestureRecognizer) {
        if case .ended = recognizer.state {
            self.action?()
        }
    }
    
    override func layout() {
        super.layout()
        
        let bounds = self.bounds
        let iconSize = CGSize(width: 63.0, height: 63.0)
        
        self.iconNode.frame = CGRect(origin: CGPoint(x: floorToScreenPixels((bounds.width - iconSize.width) / 2.0), y: 13.0), size: iconSize)
        self.overlayNode.frame = self.iconNode.frame
        
        let textSize = self.textNode.updateLayout(CGSize(width: bounds.size.width + 6.0, height: max(0.0, bounds.size.height - 82.0)))
        let textFrame = CGRect(origin: CGPoint(x: floorToScreenPixels((bounds.width - textSize.width) / 2.0), y: 81.0), size: textSize)
        self.textNode.frame = textFrame
        
        let badgeFinalSize = CGSize(width: badgeSize.width + badgeStrokeSize * 2.0, height: badgeSize.height + badgeStrokeSize * 2.0)
        self.lockNode.frame = CGRect(x: bounds.width - 24.0, y: 4.0, width: badgeFinalSize.width, height: badgeFinalSize.height)
        
        self.activateAreaNode.frame = bounds
    }
}


class ThemeSettingsAppIconItemNode: ListViewItemNode, ItemListItemNode {
    private let backgroundNode: ASDisplayNode
    private let highlightNode: ASDisplayNode
    private let topStripeNode: ASDisplayNode
    private let bottomStripeNode: ASDisplayNode
    private let maskNode: ASImageNode
    
    private let containerNode: ASDisplayNode
    private var nodes: [ThemeSettingsAppIconNode] = []
        
    private var item: ThemeSettingsAppIconItem?
    private var layoutParams: ListViewItemLayoutParams?
    
    var tag: ItemListItemTag? {
        return self.item?.tag
    }
    
    private var lockImage: UIImage?
    private var selectedBorderImage: UIImage?
    private var unselectedBorderImage: UIImage?
    
    init() {
        self.backgroundNode = ASDisplayNode()
        self.backgroundNode.isLayerBacked = true
        
        self.highlightNode = ASDisplayNode()
        self.highlightNode.isLayerBacked = true
        
        self.topStripeNode = ASDisplayNode()
        self.topStripeNode.isLayerBacked = true
        
        self.bottomStripeNode = ASDisplayNode()
        self.bottomStripeNode.isLayerBacked = true
        
        self.maskNode = ASImageNode()
        
        self.containerNode = ASDisplayNode()
        
        super.init(layerBacked: false)
        
        self.addSubnode(self.containerNode)
    }
            
    public func displayHighlight() {
        if self.backgroundNode.supernode != nil {
            self.insertSubnode(self.highlightNode, aboveSubnode: self.backgroundNode)
        } else {
            self.insertSubnode(self.highlightNode, at: 0)
        }
        
        Queue.mainQueue().after(1.2, {
            self.highlightNode.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.3, removeOnCompletion: false, completion: { _ in
                self.highlightNode.removeFromSupernode()
            })
        })
    }
    
    func asyncLayout() -> (_ item: ThemeSettingsAppIconItem, _ params: ListViewItemLayoutParams, _ neighbors: ItemListNeighbors) -> (ListViewItemNodeLayout, () -> Void) {
        return { [weak self] item, params, neighbors in
            let contentSize: CGSize
            let insets: UIEdgeInsets
            let separatorHeight = UIScreenPixel
            
            let nodeSize = CGSize(width: 74.0, height: 116.0)
            let sideInset: CGFloat = 8.0
            let availableWidth = max(nodeSize.width, params.width - sideInset * 2.0 - params.leftInset - params.rightInset)
            let minSpacing: CGFloat = 4.0
            // MARK: Regram — preserve 4-column picker on regular widths while dropping to 3 columns on narrow compact widths to avoid overlap.
            let columnCount = max(3, min(4, Int(floor((availableWidth + minSpacing) / (nodeSize.width + minSpacing)))))
            let height: CGFloat = nodeSize.height * ceil(CGFloat(item.icons.count) / CGFloat(columnCount)) + 12.0
            let textFont = Font.regular(12.0)
            let selectedTextFont = Font.medium(12.0)
            
            contentSize = CGSize(width: params.width, height: height)
            insets = itemListNeighborsGroupedInsets(neighbors, params)
            
            let layout = ListViewItemNodeLayout(contentSize: contentSize, insets: insets)
            let layoutSize = layout.size
            
            return (layout, { [weak self] in
                if let strongSelf = self {
                    let previousItem = strongSelf.item
                    strongSelf.item = item
                    strongSelf.layoutParams = params
                    
                    if previousItem?.theme !== item.theme {
                        strongSelf.selectedBorderImage = generateBorderImage(theme: item.theme, bordered: false, selected: true)
                        strongSelf.unselectedBorderImage = generateBorderImage(theme: item.theme, bordered: false, selected: false)
                        strongSelf.lockImage = generateImage(CGSize(width: badgeSize.width + badgeStrokeSize, height: badgeSize.height + badgeStrokeSize), contextGenerator: { size, context in
                            context.clear(CGRect(origin: .zero, size: size))
                            
                            context.setFillColor(item.theme.list.itemBlocksBackgroundColor.cgColor)
                            context.fillEllipse(in: CGRect(origin: .zero, size: size))
                            
                            context.addEllipse(in: CGRect(origin: .zero, size: size).insetBy(dx: badgeStrokeSize, dy: badgeStrokeSize))
                            context.clip()
                            
                            var locations: [CGFloat] = [0.0, 1.0]
                            let colors: [CGColor] = [UIColor(rgb: 0x9076FF).cgColor, UIColor(rgb: 0xB86DEA).cgColor]
                            let colorSpace = CGColorSpaceCreateDeviceRGB()
                            let gradient = CGGradient(colorsSpace: colorSpace, colors: colors as CFArray, locations: &locations)!
                            context.drawLinearGradient(gradient, start: CGPoint(x: 0.0, y: 0.0), end: CGPoint(x: size.width, y: 0.0), options: CGGradientDrawingOptions())
                            
                            if let icon = generateTintedImage(image: UIImage(bundleImageName: "Chat/Input/Accessory Panels/TextLockIcon"), color: .white) {
                                context.draw(icon.cgImage!, in: CGRect(origin: CGPoint(x: floorToScreenPixels((size.width - icon.size.width) / 2.0), y: floorToScreenPixels((size.height - icon.size.height) / 2.0)), size: icon.size), byTiling: false)
                            }
                        })
                    }
                    
                    strongSelf.backgroundNode.backgroundColor = item.theme.list.itemBlocksBackgroundColor
                    strongSelf.topStripeNode.backgroundColor = item.theme.list.itemBlocksSeparatorColor
                    strongSelf.bottomStripeNode.backgroundColor = item.theme.list.itemBlocksSeparatorColor
                    strongSelf.highlightNode.backgroundColor = item.theme.list.itemSearchHighlightColor
                    
                    if strongSelf.backgroundNode.supernode == nil {
                        strongSelf.insertSubnode(strongSelf.backgroundNode, at: 0)
                    }
                    if strongSelf.topStripeNode.supernode == nil {
                        strongSelf.insertSubnode(strongSelf.topStripeNode, at: 1)
                    }
                    if strongSelf.bottomStripeNode.supernode == nil {
                        strongSelf.insertSubnode(strongSelf.bottomStripeNode, at: 2)
                    }
                    if strongSelf.maskNode.supernode == nil {
                        strongSelf.insertSubnode(strongSelf.maskNode, at: 3)
                    }
                    
                    let hasCorners = itemListHasRoundedBlockLayout(params)
                    var hasTopCorners = false
                    var hasBottomCorners = false
                    switch neighbors.top {
                        case .sameSection(false):
                            strongSelf.topStripeNode.isHidden = true
                        default:
                            hasTopCorners = true
                            strongSelf.topStripeNode.isHidden = hasCorners
                    }
                    let bottomStripeInset: CGFloat
                    let bottomStripeOffset: CGFloat
                    switch neighbors.bottom {
                        case .sameSection(false):
                            bottomStripeInset = params.leftInset + 16.0
                            bottomStripeOffset = -separatorHeight
                            strongSelf.bottomStripeNode.isHidden = false
                        default:
                            bottomStripeInset = 0.0
                            bottomStripeOffset = 0.0
                            hasBottomCorners = true
                            strongSelf.bottomStripeNode.isHidden = hasCorners
                    }
                    
                    strongSelf.maskNode.image = hasCorners ? PresentationResourcesItemList.cornersImage(item.theme, top: hasTopCorners, bottom: hasBottomCorners, glass: item.systemStyle == .glass) : nil
                    
                    strongSelf.backgroundNode.frame = CGRect(origin: CGPoint(x: 0.0, y: -min(insets.top, separatorHeight)), size: CGSize(width: params.width, height: contentSize.height + min(insets.top, separatorHeight) + min(insets.bottom, separatorHeight)))
                    strongSelf.highlightNode.frame = CGRect(origin: CGPoint(x: 0.0, y: -min(insets.top, separatorHeight)), size: CGSize(width: params.width, height: contentSize.height + min(insets.top, separatorHeight) + min(insets.bottom, separatorHeight)))
                    strongSelf.maskNode.frame = strongSelf.backgroundNode.frame.inset(by: UIEdgeInsets(top: 0.0, left: params.leftInset, bottom: 0.0, right: params.rightInset))
                    strongSelf.topStripeNode.frame = CGRect(origin: CGPoint(x: 0.0, y: -min(insets.top, separatorHeight)), size: CGSize(width: layoutSize.width, height: separatorHeight))
                    strongSelf.bottomStripeNode.frame = CGRect(origin: CGPoint(x: bottomStripeInset, y: contentSize.height + bottomStripeOffset), size: CGSize(width: layoutSize.width - bottomStripeInset, height: separatorHeight))
                    
                    strongSelf.containerNode.frame = CGRect(origin: CGPoint(x: params.leftInset, y: 2.0), size: CGSize(width: layoutSize.width - params.leftInset - params.rightInset, height: layoutSize.height))
                    
                    // MARK: Regram — use the current presentation language for the icon titles.
                    let iconLanguage = RGLocalizationManager.shared.preferredLocale(primary: item.strings.primaryComponent.languageCode, secondary: item.strings.secondaryComponent?.languageCode)
                    let spacing: CGFloat = columnCount > 1 ? max(minSpacing, floorToScreenPixels((availableWidth - nodeSize.width * CGFloat(columnCount)) / CGFloat(columnCount - 1))) : 0.0
                    let verticalSpacing: CGFloat = 0.0
                    let selectedBorder = strongSelf.selectedBorderImage ?? generateBorderImage(theme: item.theme, bordered: false, selected: true)
                    let unselectedBorder = strongSelf.unselectedBorderImage ?? generateBorderImage(theme: item.theme, bordered: false, selected: false)
                    
                    // MARK: Regram — center each row, including a partially filled last row.
                    func rowInset(_ start: Int) -> CGFloat {
                        let count = min(columnCount, item.icons.count - start)
                        let usedWidth = nodeSize.width * CGFloat(count) + spacing * CGFloat(max(0, count - 1))
                        return max(sideInset, (layoutSize.width - params.leftInset - params.rightInset - usedWidth) / 2.0)
                    }
                    var x: CGFloat = rowInset(0)
                    var y: CGFloat = 0.0
                    
                    var i = 0
                    for icon in item.icons {
                        if i > 0 && i % columnCount == 0 {
                            x = rowInset(i)
                            y += nodeSize.height + verticalSpacing
                        }
                        let nodeFrame = CGRect(x: x, y: y, width: nodeSize.width, height: nodeSize.height)
                        x += nodeSize.width + spacing
                        
                        let imageNode: ThemeSettingsAppIconNode
                        if strongSelf.nodes.count > i {
                            imageNode = strongSelf.nodes[i]
                        } else {
                            imageNode = ThemeSettingsAppIconNode()
                            strongSelf.nodes.append(imageNode)
                            strongSelf.containerNode.addSubnode(imageNode)
                        }
                        imageNode.lockNode.image = strongSelf.lockImage
                        
                        if let image = UIImage(named: icon.imageName, in: getAppBundle(), compatibleWith: UITraitCollection(userInterfaceStyle: item.theme.overallDarkAppearance ? .dark : .light)) {
                            let selected = icon.name == item.currentIconName

                            // MARK: Regram — share stable palette names across the picker and badge list.
                            let name = RGAppIconNames.titleKey(icon.name).i18n(iconLanguage)
                            let bordered = false
                        
                            imageNode.setup(theme: item.theme, icon: image, title: NSAttributedString(string: name, font: selected ? selectedTextFont : textFont, textColor: selected  ? item.theme.list.itemAccentColor : item.theme.list.itemPrimaryTextColor, paragraphAlignment: .center), locked: !item.isPremium && icon.isPremium, color: item.theme.list.itemPrimaryTextColor, bordered: bordered, selected: selected, borderImage: selected ? selectedBorder : unselectedBorder, action: {
                                item.updated(icon)
                            })
                        }
                        
                        imageNode.frame = nodeFrame
                        
                        i += 1
                    }
                    if strongSelf.nodes.count > i {
                        for staleNode in strongSelf.nodes[i...] {
                            staleNode.removeFromSupernode()
                        }
                        strongSelf.nodes.removeSubrange(i...)
                    }
                }
            })
        }
    }
    
    override func animateInsertion(_ currentTimestamp: Double, duration: Double, options: ListViewItemAnimationOptions) {
        self.layer.animateAlpha(from: 0.0, to: 1.0, duration: 0.4)
    }
    
    override func animateRemoved(_ currentTimestamp: Double, duration: Double) {
        self.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.15, removeOnCompletion: false)
    }
}
