import Foundation
import UIKit
import TelegramCore
import AsyncDisplayKit
import Display
import TelegramPresentationData
import TelegramStringFormatting
import TelegramUIPreferences
import AccountContext
import ChatPresentationInterfaceState
import ChatControllerInteraction
import ChatInputContextPanelNode
// MARK: Regram — Liquid Glass presentation and bottomInset-aware layout.
import GlassBackgroundComponent
import ComponentFlow
import ComponentDisplayAdapters

final class DisabledContextResultsChatInputContextPanelNode: ChatInputContextPanelNode {
    // MARK: Regram — render as a floating Liquid Glass card positioned above `bottomInset` (matching other `.overPanels` context panels).
    private let backgroundContainerView: GlassBackgroundContainerView
    private let backgroundView: GlassBackgroundView
    private let textNode: ImmediateTextNode
    
    private var validLayout: (CGSize, CGFloat, CGFloat, CGFloat)?
    
    override init(context: AccountContext, theme: PresentationTheme, strings: PresentationStrings, fontSize: PresentationFontSize, chatPresentationContext: ChatPresentationContext) {
        self.backgroundContainerView = GlassBackgroundContainerView()
        self.backgroundView = GlassBackgroundView()
        self.backgroundContainerView.contentView.addSubview(self.backgroundView)

        self.textNode = ImmediateTextNode()
        self.textNode.maximumNumberOfLines = 0
        self.textNode.textAlignment = .center
        self.textNode.isUserInteractionEnabled = false

        super.init(context: context, theme: theme, strings: strings, fontSize: fontSize, chatPresentationContext: chatPresentationContext)

        self.isOpaque = false
        self.clipsToBounds = false
        self.layer.allowsGroupOpacity = true

        self.view.addSubview(self.backgroundContainerView)
        self.backgroundView.contentView.addSubview(self.textNode.view)
    }
    
    override func updateLayout(size: CGSize, leftInset: CGFloat, rightInset: CGFloat, bottomInset: CGFloat, transition: ContainedViewLayoutTransition, interfaceState: ChatPresentationInterfaceState) {
        let canBypass = canBypassRestrictions(chatPresentationInterfaceState: interfaceState)
        let banDescription: String
        if let channel = interfaceState.renderedPeer?.peer as? TelegramChannel, let (untilDate, personal) = channel.hasBannedPermission(.banSendInline, ignoreDefault: canBypass) {
            if untilDate != 0 && untilDate != Int32.max {
                banDescription = interfaceState.strings.Conversation_RestrictedInlineTimed(stringForFullDate(timestamp: untilDate, strings: interfaceState.strings, dateTimeFormat: interfaceState.dateTimeFormat)).string
            } else if personal {
                banDescription = interfaceState.strings.Conversation_RestrictedInline
            } else {
                banDescription = interfaceState.strings.Conversation_DefaultRestrictedInline
            }
        } else if let group = interfaceState.renderedPeer?.peer as? TelegramGroup, group.hasBannedPermission(.banSendInline) {
            banDescription = interfaceState.strings.Conversation_DefaultRestrictedInline
        } else {
            return
        }

        let firstLayout = self.validLayout == nil
        self.validLayout = (size, leftInset, rightInset, bottomInset)

        self.textNode.attributedText = NSAttributedString(string: banDescription, font: Font.regular(13.0), textColor: interfaceState.theme.chat.inputPanel.secondaryTextColor)

        let sideInset: CGFloat = 8.0
        let leftEdge = sideInset + leftInset
        let rightEdge = sideInset + rightInset
        let panelWidth = max(0.0, size.width - leftEdge - rightEdge)
        let horizontalInset: CGFloat = 14.0
        let verticalInset: CGFloat = 10.0
        let textSize = self.textNode.updateLayout(CGSize(width: max(0.0, panelWidth - horizontalInset * 2.0), height: CGFloat.greatestFiniteMagnitude))

        let panelHeight = max(36.0, textSize.height + verticalInset * 2.0)
        let cornerRadius: CGFloat = min(18.0, floor(panelHeight * 0.5))
        let panelFrame = CGRect(
            origin: CGPoint(x: leftEdge, y: size.height - bottomInset - 8.0 - panelHeight),
            size: CGSize(width: panelWidth, height: panelHeight)
        )

        let effectiveTransition: ContainedViewLayoutTransition = firstLayout ? .immediate : transition

        let backgroundContainerInset: CGFloat = 32.0
        let backgroundContainerFrame = panelFrame.insetBy(dx: -backgroundContainerInset, dy: -backgroundContainerInset)
        effectiveTransition.updateFrame(view: self.backgroundContainerView, frame: backgroundContainerFrame)
        self.backgroundContainerView.update(size: backgroundContainerFrame.size, isDark: interfaceState.theme.overallDarkAppearance, transition: ComponentTransition(effectiveTransition))

        effectiveTransition.updateFrame(view: self.backgroundView, frame: CGRect(origin: CGPoint(), size: panelFrame.size).offsetBy(dx: backgroundContainerInset, dy: backgroundContainerInset))
        self.backgroundView.update(size: panelFrame.size, cornerRadius: cornerRadius, isDark: interfaceState.theme.overallDarkAppearance, tintColor: .init(kind: .panel), transition: ComponentTransition(effectiveTransition))

        effectiveTransition.updateFrame(node: self.textNode, frame: CGRect(origin: CGPoint(x: floor((panelFrame.width - textSize.width) / 2.0), y: floor((panelFrame.height - textSize.height) / 2.0)), size: textSize))

        if firstLayout {
            self.animateIn()
        }
    }
    
    func animateIn() {
        self.backgroundContainerView.layer.animateAlpha(from: 0.0, to: 1.0, duration: 0.2)
    }
    
    override func animateOut(completion: @escaping () -> Void) {
        ComponentTransition.easeInOut(duration: 0.2).setAlpha(view: self.backgroundContainerView, alpha: 0.01, completion: { _ in
            completion()
        })
    }
    
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        if !self.backgroundView.bounds.contains(self.view.convert(point, to: self.backgroundView)) {
            return nil
        }
        return super.hitTest(point, with: event)
    }
}
