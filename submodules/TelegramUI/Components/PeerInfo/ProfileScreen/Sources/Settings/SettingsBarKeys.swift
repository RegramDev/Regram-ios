import Foundation
import UIKit
import Display
import ContextUI
import TelegramPresentationData
import PeerInfoPaneNode
import ProfileModel
import RGSimpleSettings // MARK: Regram
import RGSettingsUI // MARK: Regram

/// The Settings bar's keys (today's `peerInfoNavigationButtonSets` with `isSettings`): QR on the left, Search and Edit on
/// the right; Cancel and Done while editing. Search is drawn by the one icon slot, as on profile v2 (`ProfileBarKeys`).
final class SettingsBarKeys {
    private weak var controller: ViewController?
    private let iconButton = ProfileNavigationIconButton()
    private lazy var items = PeerInfoNavigationItems(slotNode: self.iconButton)
    private var didApply = false
    private var appliedIsEditing: Bool?
    private var appliedHideTabBar: Bool? // MARK: Regram
    private var appliedTheme: PresentationTheme?
    private var appliedStrings: PresentationStrings?
    private var iconColor: UIColor?
    private var rgLeadingButtons: (node: RGSettingsLeadingButtonsNode, item: UIBarButtonItem)? // MARK: Regram
    private var cachedResources: (theme: PresentationTheme, strings: PresentationStrings, resources: PeerInfoNavigationItemResources)?

    var perform: ((PeerInfoHeaderNavigationButtonKey, UIView?) -> Void)?

    /// The slot is the row's rightmost key: a search's glass close comes in at its place.
    var slotIsRightmost: Bool {
        return self.items.appliedSlotIsRightmost
    }

    /// The slot's icon gives way to the search's close and comes back after it.
    func setSlotIconHiddenBySearch(_ hidden: Bool) {
        self.iconButton.setIconHiddenBySearch(hidden, animated: true)
    }

    /// The collapsed title's room between the bar's keys: QR on the left, the text Edit key (wider than an icon key) and
    /// Search on the right. On iPhone Duo the bar's column takes QR and Search; `trailingInset` keeps the right keys
    /// clear of a status island beside the bar (`navigationBarTrailingButtonsInset`). The bar's own metrics: its text
    /// key's 17 pt medium text (`NavigationButtonComponent`).
    static func titleRoomInsets(strings: PresentationStrings, iconsInSideColumn: Bool, trailingInset: CGFloat) -> ProfileTitleRoomInsets {
        let editText = NSAttributedString(string: strings.Common_Edit, font: Font.medium(17.0), textColor: .black)
        let textWidth = ceil(editText.boundingRect(with: CGSize(width: 1000.0, height: 100.0), options: .usesLineFragmentOrigin, context: nil).width)
        // MARK: Regram — account for the 2-button Back + QR cluster when the bottom tab bar is hidden.
        let left = profileBarKeysExtent(widths: profileBarRowKeyWidths(!RGSimpleSettings.shared.bottomBarSettings.isBottomBarVisible ? [.icon, .icon] : [.icon], iconsInSideColumn: iconsInSideColumn))
        let right = profileBarKeysExtent(widths: profileBarRowKeyWidths([.text(textWidth: textWidth), .icon], iconsInSideColumn: iconsInSideColumn), trailingInset: trailingInset)
        return profileTitleRoomInsets(leftKeysExtent: left, rightKeysExtent: right)
    }

    init(controller: ViewController) {
        self.controller = controller
        self.items.performAction = { [weak self] key in
            self?.perform?(key, self?.view(for: key))
        }
        self.iconButton.action = { [weak self] source, _ in
            guard let self, let key = self.items.appliedSlotKey else {
                return
            }
            self.perform?(key, source.view)
        }
    }

    func update(isEditing: Bool, presentationData: PresentationData, buttonColor: UIColor?, animated: Bool) {
        guard let controller = self.controller else {
            return
        }
        let hideTabBar = !RGSimpleSettings.shared.bottomBarSettings.isBottomBarVisible // MARK: Regram
        // Applied again on a mode, tab-bar visibility, theme or language change (the keys' titles: Edit, Cancel, Done).
        if self.appliedIsEditing == isEditing && self.appliedHideTabBar == hideTabBar && self.appliedTheme === presentationData.theme && self.appliedStrings === presentationData.strings {
            if let buttonColor {
                self.updateIconColor(buttonColor)
            }
            return
        }
        self.appliedIsEditing = isEditing
        self.appliedHideTabBar = hideTabBar
        self.appliedTheme = presentationData.theme
        self.appliedStrings = presentationData.strings
        var flags = PeerInfoNavigationFlags()
        flags.isSettings = true
        flags.isEditing = isEditing
        let set = peerInfoNavigationButtonSets(flags).normal
        if let slotKey = set.slotKey {
            self.iconButton.update(key: slotKey, strings: presentationData.strings)
            if let buttonColor {
                self.updateIconColor(buttonColor)
            }
        }
        // MARK: Regram — expose Back + QR when the bottom tab bar is hidden.
        var leftItemOverride: UIBarButtonItem?
        if !isEditing && hideTabBar {
            let leading: (node: RGSettingsLeadingButtonsNode, item: UIBarButtonItem)
            if let current = self.rgLeadingButtons {
                leading = current
            } else {
                let node = RGSettingsLeadingButtonsNode()
                node.back = { [weak self] in self?.perform?(.back, nil) }
                node.openQR = { [weak self] in self?.perform?(.qrCode, nil) }
                if let item = UIBarButtonItem(customDisplayNode: node) {
                    leading = (node, item)
                    self.rgLeadingButtons = leading
                } else {
                    leading = (node, UIBarButtonItem())
                }
            }
            let theme = presentationData.theme
            leading.node.update(backImage: PresentationResourcesRootController.navigationBackIcon(theme), qrImage: PresentationResourcesRootController.navigationQrCodeIcon(theme), color: self.iconColor ?? buttonColor ?? theme.rootController.navigationBar.buttonColor, backTitle: presentationData.strings.Common_Back, qrTitle: presentationData.strings.PeerInfo_QRCode_Title)
            leftItemOverride = leading.item
        }
        self.items.apply(set, resources: self.resources(presentationData: presentationData), to: controller.navigationItem, animated: self.didApply && animated, leftItemOverride: leftItemOverride)
        self.didApply = true
    }

    func updateButtonColor(_ color: UIColor, transition: ContainedViewLayoutTransition = .immediate) {
        if self.items.appliedSlotKey != nil {
            self.updateIconColor(color, transition: transition)
        }
        // MARK: Regram — keep custom Back + QR colors aligned with the bar glass.
        if let leading = self.rgLeadingButtons, let theme = self.appliedTheme, let strings = self.appliedStrings {
            leading.node.update(backImage: PresentationResourcesRootController.navigationBackIcon(theme), qrImage: PresentationResourcesRootController.navigationQrCodeIcon(theme), color: color, backTitle: strings.Common_Back, qrTitle: strings.PeerInfo_QRCode_Title)
        }
    }

    private func updateIconColor(_ color: UIColor, transition: ContainedViewLayoutTransition = .immediate) {
        if self.iconColor != color {
            self.iconColor = color
            self.iconButton.updateContentsColor(color, transition: transition)
        }
    }

    /// A key's view, for a menu's or a search's source.
    func view(for key: PeerInfoHeaderNavigationButtonKey) -> UIView? {
        if peerInfoNavigationKeyUsesSlot(key) {
            return self.items.appliedSlotKey == key ? self.iconButton.view : nil
        }
        guard let item = self.items.existingItem(for: key) else {
            return nil
        }
        return self.controller?.navigationBar?.rightButtonView(for: item)
    }

    private func resources(presentationData: PresentationData) -> PeerInfoNavigationItemResources {
        let theme = presentationData.theme
        let strings = presentationData.strings
        if let cached = self.cachedResources, cached.theme === theme, cached.strings === strings {
            return cached.resources
        }
        let resources = PeerInfoNavigationItemResources(
            edit: strings.Common_Edit,
            cancel: strings.Common_Cancel,
            done: strings.Common_Done,
            qrCodeImage: PresentationResourcesRootController.navigationQrCodeIcon(theme),
            qrCodeLabel: strings.PeerInfo_QRCode_Title,
            postStoryImage: PresentationResourcesRootController.navigationPostStoryIcon(theme),
            postStoryLabel: strings.Story_Privacy_PostStory,
            standaloneSearchImage: PresentationResourcesRootController.navigationCompactSearchWhiteIcon(theme),
            searchWithTagsImage: PresentationResourcesRootController.navigationCompactTagsSearchWhiteIcon(theme),
            searchLabel: strings.Common_Search,
            moreLabel: strings.Common_More
        )
        self.cachedResources = (theme, strings, resources)
        return resources
    }
}
