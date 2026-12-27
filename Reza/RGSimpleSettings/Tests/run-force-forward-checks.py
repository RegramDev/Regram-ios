#!/usr/bin/env python3
"""Exercise production force-forward detection, filtering, album grouping, and multi-select panel routing."""
from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parents[3]

rg_force_forward = (root / 'submodules/TelegramUI/Sources/RGForceForward.swift').read_text()
# Extract production RGForceForwardMediaKind, RGForceForwardItem, rgMessageRequiresForceForward,
# rgFilterForceForwardableMessages, and rgBuildForceForwardEnqueueMessages directly from source.
media_kind_start = rg_force_forward.index('private enum RGForceForwardMediaKind {')
ensure_start = rg_force_forward.index('private func rgEnsureResourceCompleted(')
ff_filter_and_detect = rg_force_forward[media_kind_start:ensure_start]
# Drop private enum RGSelectedForwardRoute only if duplicated; keep as-is and test directly.

build_start = rg_force_forward.index('private func rgBuildForceForwardEnqueueMessages(')
ext_start = rg_force_forward.index('extension ChatControllerImpl {')
ff_build = rg_force_forward[build_start:ext_start]

panel_src = (root / 'submodules/TelegramUI/Components/Chat/ChatMessageSelectionInputPanelNode/Sources/ChatMessageSelectionInputPanelNode.swift').read_text()
panel_handlers_start = panel_src.index('    @objc private func forwardButtonPressed() {')
panel_handlers_end = panel_src.index('\n    @objc private func tagButtonPressed() {', panel_handlers_start)
panel_handlers = panel_src[panel_handlers_start:panel_handlers_end]

panel_layout_start = panel_src.index('        // MARK: Regram\n        let rgRawPeerCopyProtected: Bool = {')
panel_layout_end = panel_src.index('\n        let buttonSize = CGSize(', panel_layout_start)
panel_layout = panel_src[panel_layout_start:panel_layout_end]

menus_src = (root / 'submodules/TelegramUI/Sources/ChatInterfaceStateContextMenus.swift').read_text()
peer_cp_start = menus_src.index('        func isPeerCopyProtected(_ peerId: EnginePeer.Id) -> Bool? {')
peer_cp_end = menus_src.index('\n        for id in messageIds {', peer_cp_start)
peer_cp_block = menus_src[peer_cp_start:peer_cp_end]

msg_cp_start = menus_src.index('                // MARK: Regram — keep raw message-level copy protection')
msg_cp_end = menus_src.index('\n                for media in message.media {', msg_cp_start)
msg_cp_block = menus_src[msg_cp_start:msg_cp_end]

user_forward_start = menus_src.index('                    } else if let user = peer as? TelegramUser {')
user_forward_end = menus_src.index('\n                        optionsMap[id]!.insert(.deleteLocally)', user_forward_start)
user_forward_block = menus_src[user_forward_start:user_forward_end]

swift_source = f'''
import Foundation

// MARK: - Minimal model adapters matching Postbox / TelegramCore / Display / RGSimpleSettings

struct PeerNamespace: Hashable {{ let rawValue: Int; static let CloudUser = PeerNamespace(rawValue: 0); static let CloudGroup = PeerNamespace(rawValue: 1); static let CloudChannel = PeerNamespace(rawValue: 2); static let SecretChat = PeerNamespace(rawValue: 3) }}
struct MessageNamespace: Hashable {{ let rawValue: Int; static let Cloud = MessageNamespace(rawValue: 0); static let ScheduledCloud = MessageNamespace(rawValue: 1) }}
enum Namespaces {{
    enum Peer {{ static let CloudUser = PeerNamespace.CloudUser; static let CloudGroup = PeerNamespace.CloudGroup; static let CloudChannel = PeerNamespace.CloudChannel; static let SecretChat = PeerNamespace.SecretChat }}
    enum Message {{ static let Cloud = MessageNamespace.Cloud; static let ScheduledCloud = MessageNamespace.ScheduledCloud }}
}}

struct PeerId: Hashable {{
    let namespace: PeerNamespace
    let id: Int64
    var isReplies: Bool {{ id == 708513 }}
}}
struct MessageId: Hashable, Comparable {{
    let peerId: PeerId
    let namespace: MessageNamespace
    let id: Int32
    static func < (lhs: MessageId, rhs: MessageId) -> Bool {{ lhs.id < rhs.id }}
}}
enum EnginePeer {{ typealias Id = PeerId }}
enum EngineMessage {{
    typealias Id = MessageId
    typealias Attribute = MessageAttribute
}}
enum EngineMedia {{ typealias Id = Int64 }}
typealias EngineRawMedia = Media

struct MessageFlags: OptionSet {{
    let rawValue: Int
    static let Incoming = MessageFlags(rawValue: 1 << 0)
    static let Failed = MessageFlags(rawValue: 1 << 1)
    static let CopyProtected = MessageFlags(rawValue: 1 << 2)
    static let Unsent = MessageFlags(rawValue: 1 << 3)
    var isSending: Bool {{ contains(.Unsent) }}
}}

protocol Peer {{ var id: PeerId {{ get }} }}
struct ChannelFlags: OptionSet {{ let rawValue: Int; static let copyProtectionEnabled = ChannelFlags(rawValue: 1 << 0) }}
struct GroupFlags: OptionSet {{ let rawValue: Int; static let copyProtectionEnabled = GroupFlags(rawValue: 1 << 0) }}
struct CachedUserFlags: OptionSet {{
    let rawValue: Int
    static let copyProtectionEnabled = CachedUserFlags(rawValue: 1 << 0)
    static let myCopyProtectionEnabled = CachedUserFlags(rawValue: 1 << 1)
}}
final class TelegramChannel: Peer {{ let id: PeerId; var flags: ChannelFlags; init(id: PeerId, flags: ChannelFlags = []) {{ self.id = id; self.flags = flags }} }}
final class TelegramGroup: Peer {{ let id: PeerId; var flags: GroupFlags; init(id: PeerId, flags: GroupFlags = []) {{ self.id = id; self.flags = flags }} }}
struct BotInfo {{}}
final class TelegramUser: Peer {{ let id: PeerId; let botInfo: BotInfo?; init(id: PeerId, botInfo: BotInfo? = nil) {{ self.id = id; self.botInfo = botInfo }} }}
final class TelegramSecretChat: Peer {{ let id: PeerId; init(id: PeerId) {{ self.id = id }} }}

protocol CachedPeerData {{}}
final class CachedUserData: CachedPeerData {{ var flags: CachedUserFlags; init(flags: CachedUserFlags = []) {{ self.flags = flags }} }}

protocol MessageAttribute {{}}
final class AutoremoveTimeoutMessageAttribute: MessageAttribute {{}}
final class AutoclearTimeoutMessageAttribute: MessageAttribute {{}}
final class TextEntitiesMessageAttribute: MessageAttribute {{ let entities: [String]; init(entities: [String]) {{ self.entities = entities }} }}
final class MediaSpoilerMessageAttribute: MessageAttribute {{}}
final class InvertMediaMessageAttribute: MessageAttribute {{}}

protocol Media {{}}
final class TelegramMediaWebpage: Media {{}}
final class TelegramMediaImage: Media {{}}
final class TelegramMediaFile: Media {{}}
final class TelegramMediaMap: Media {{}}
final class TelegramMediaContact: Media {{}}
final class TelegramMediaAction: Media {{}}
final class TelegramMediaExpiredContent: Media {{}}

enum AnyMediaReference {{ case standalone(media: Media) }}

enum EnqueueMessage {{
    case message(
        text: String,
        attributes: [MessageAttribute],
        inlineStickers: [Int64: Media],
        mediaReference: AnyMediaReference?,
        threadId: Int64?,
        replyToMessageId: MessageId?,
        replyToStoryId: Int64?,
        localGroupingKey: Int64?,
        correlationId: Int64?,
        bubbleUpEmojiOrStickersets: [Int64]
    )
}}

func convertMarkdownToAttributes(_ text: NSAttributedString) -> NSAttributedString {{ text }}
func trimChatInputText(_ text: NSAttributedString) -> NSAttributedString {{ text }}
func breakChatInputText(_ text: NSAttributedString) -> [NSAttributedString] {{ [text] }}
func generateChatInputTextEntities(_ text: NSAttributedString) -> [String] {{ [] }}
func generateTextEntities(_ text: String, enabledTypes: Int, currentEntities: [String]) -> [String] {{ [] }}
extension Int {{ static let all = 0 }}

final class RGSimpleSettings {{
    static let shared = RGSimpleSettings()
    var allowSavingProtectedContent = false
    var messageSummaryEnabled = true
}}

final class Message {{
    let id: MessageId
    let groupingKey: Int64?
    let flags: MessageFlags
    let text: String
    let attributes: [MessageAttribute]
    let media: [Media]
    let associatedMedia: [Int64: Media]
    let peers: [PeerId: Peer]
    let containsSecretMedia: Bool

    init(
        id: MessageId,
        groupingKey: Int64? = nil,
        flags: MessageFlags = [],
        text: String = "",
        attributes: [MessageAttribute] = [],
        media: [Media] = [],
        associatedMedia: [Int64: Media] = [:],
        peers: [PeerId: Peer] = [:],
        containsSecretMedia: Bool = false
    ) {{
        self.id = id
        self.groupingKey = groupingKey
        self.flags = flags
        self.text = text
        self.attributes = attributes
        self.media = media
        self.associatedMedia = associatedMedia
        self.peers = peers
        self.containsSecretMedia = containsSecretMedia
    }}

    // Production Message.isCopyProtected() behavior (submodules/TelegramCore/Sources/Utils/MessageUtils.swift)
    func isCopyProtected() -> Bool {{
        if RGSimpleSettings.shared.allowSavingProtectedContent {{
            return false
        }}
        if self.flags.contains(.CopyProtected) {{
            return true
        }} else if let group = self.peers[self.id.peerId] as? TelegramGroup, group.flags.contains(.copyProtectionEnabled) {{
            return true
        }} else if let channel = self.peers[self.id.peerId] as? TelegramChannel, channel.flags.contains(.copyProtectionEnabled) {{
            return true
        }} else {{
            return false
        }}
    }}
}}

// MARK: - Production code extracted from RGForceForward.swift
{ff_filter_and_detect}
{ff_build}

// MARK: - Production code extracted from ChatInterfaceStateContextMenus.swift (chatAvailableMessageActionsImpl)
struct ChatAvailableMessageActionOptions: OptionSet {{
    let rawValue: Int
    static let forward = ChatAvailableMessageActionOptions(rawValue: 1 << 0)
    static let externalShare = ChatAvailableMessageActionOptions(rawValue: 1 << 1)
    static let deleteLocally = ChatAvailableMessageActionOptions(rawValue: 1 << 2)
}}
struct ChatAvailableMessageActions {{
    var options: ChatAvailableMessageActionOptions
    var isCopyProtected: Bool
}}

func evaluateAvailableActions(
    messages: [Message],
    peers: [PeerId: Peer],
    copyProtectionMap: [PeerId: Bool] = [:],
    myCopyProtectionMap: [PeerId: Bool] = [:]
) -> ChatAvailableMessageActions {{
    var optionsMap: [MessageId: ChatAvailableMessageActionOptions] = [:]
    var isCopyProtected = false
    let isShareProtected = false
    let messageIds = messages.map(\\.id)
    let messageById = Dictionary(uniqueKeysWithValues: messages.map {{ ($0.id, $0) }})
    func getPeer(_ peerId: PeerId) -> Peer? {{ peers[peerId] }}
    func getMessage(_ id: MessageId) -> Message? {{ messageById[id] }}

{peer_cp_block}

    for id in messageIds {{
        let isScheduled = id.namespace == Namespaces.Message.ScheduledCloud
        optionsMap[id] = []
        if let message = getMessage(id) {{
{msg_cp_block}
            var isAction = false
            for media in message.media {{
                if media is TelegramMediaAction || media is TelegramMediaExpiredContent {{
                    isAction = true
                }}
            }}
            if let peer = getPeer(id.peerId) {{
                if peer is TelegramChannel {{
                    if !message.containsSecretMedia && !isAction && !isShareProtected {{
                        if message.id.peerId.namespace != Namespaces.Peer.SecretChat && !message.isCopyProtected() {{
                            if !(message.flags.isSending || message.flags.contains(.Failed)) {{
                                optionsMap[id]!.insert(.forward)
                            }}
                        }}
                    }}
                }} else if peer is TelegramGroup {{
                    if message.id.peerId.namespace != Namespaces.Peer.SecretChat && !message.containsSecretMedia {{
                        if !isAction && !message.isCopyProtected() && !isShareProtected {{
                            if !(message.flags.isSending || message.flags.contains(.Failed)) {{
                                optionsMap[id]!.insert(.forward)
                            }}
                        }}
                    }}
{user_forward_block}
                        _ = user
                }}
            }}
            optionsMap[id]!.insert(.externalShare)
        }}
    }}
    var reduced = optionsMap.values.first ?? []
    for value in optionsMap.values {{
        reduced.formIntersection(value)
    }}
    return ChatAvailableMessageActions(options: reduced, isCopyProtected: isCopyProtected)
}}

// MARK: - Production code extracted from ChatMessageSelectionInputPanelNode.swift
extension String {{
    func i18n(_ lang: String) -> String {{ "\\(self)[\\(lang)]" }}
}}
struct PresentationStrings {{
    let rgLanguageCode = "zh-hans"
    let VoiceOver_MessageContextForward = "Forward"
}}
struct RenderedPeer {{ let peer: Peer? }}
struct ChatPresentationInterfaceState {{
    let renderedPeer: RenderedPeer?
    let copyProtectionEnabled: Bool
    let strings = PresentationStrings()
}}
final class GlassButtonView {{
    var isEnabled = true
    var isImplicitlyDisabled = false
    var isHidden = false
    var accessibilityLabel: String?
}}
final class InteractionRecorder {{
    var forwardedModes: [String?] = []
    var sharedCount = 0
    var tips: [(String, Bool)] = []
    func forwardSelectedMessages(_ mode: String?) {{ forwardedModes.append(mode) }}
    func shareSelectedMessages() {{ sharedCount += 1 }}
    func displayCopyProtectionTip(_ view: GlassButtonView, _ save: Bool) {{
        tips.append((view.accessibilityLabel ?? "button", save))
    }}
}}
final class SelectionPanelHarness {{
    var presentationInterfaceState: ChatPresentationInterfaceState?
    var actions: ChatAvailableMessageActions?
    var interfaceInteraction: InteractionRecorder?
    var selectedMessages = Set<MessageId>()
    var peerMedia = false

    let forwardButton = GlassButtonView()
    let summaryButton = GlassButtonView()
    let cloudButton = GlassButtonView()
    let forwardHideNamesButton = GlassButtonView()
    let shareButton = GlassButtonView()

    func applyLayout(interfaceState: ChatPresentationInterfaceState) {{
        self.presentationInterfaceState = interfaceState
        if let actions = self.actions {{
            self.forwardButton.isImplicitlyDisabled = !actions.options.contains(.forward)
            self.cloudButton.isImplicitlyDisabled = self.forwardButton.isImplicitlyDisabled
            self.forwardHideNamesButton.isImplicitlyDisabled = self.forwardButton.isImplicitlyDisabled
            self.shareButton.isImplicitlyDisabled = actions.options.intersection(.forward).isEmpty || actions.options.intersection(.externalShare).isEmpty
        }} else {{
            self.forwardButton.isImplicitlyDisabled = true
            self.cloudButton.isImplicitlyDisabled = true
            self.forwardHideNamesButton.isImplicitlyDisabled = true
            self.shareButton.isImplicitlyDisabled = true
        }}
{panel_layout}
    }}

{panel_handlers}

    func tapForward() {{ self.forwardButtonPressed() }}
    func tapCloud() {{ self.cloudButtonPressed() }}
    func tapHideNames() {{ self.forwardHideNamesButtonPressed() }}
    func tapShare() {{ self.shareButtonPressed() }}
    func tapSummary() {{ self.summaryButtonPressed() }}
}}

@main enum ForceForwardTests {{
    static func main() {{
        var checks = 0
        func expect(_ condition: Bool, _ label: String = "") {{
            precondition(condition, "Failed check: \\(label)")
            checks += 1
        }}

        let botPeerId = PeerId(namespace: .CloudUser, id: 1001)
        let botPeer = TelegramUser(id: botPeerId, botInfo: BotInfo())
        let privatePeerId = PeerId(namespace: .CloudUser, id: 2002)
        let privatePeer = TelegramUser(id: privatePeerId, botInfo: nil)
        let channelPeerId = PeerId(namespace: .CloudChannel, id: 3003)
        let protectedChannel = TelegramChannel(id: channelPeerId, flags: [.copyProtectionEnabled])
        let openGroupPeerId = PeerId(namespace: .CloudGroup, id: 4004)
        let openGroup = TelegramGroup(id: openGroupPeerId, flags: [])
        let secretPeerId = PeerId(namespace: .SecretChat, id: 5005)
        let secretPeer = TelegramSecretChat(id: secretPeerId)

        // 1. Issue #66 core regression: non-forwardable bot message with allowSavingProtectedContent = true
        RGSimpleSettings.shared.allowSavingProtectedContent = true
        let protectedBotMsg = Message(
            id: MessageId(peerId: botPeerId, namespace: .Cloud, id: 10),
            flags: [.Incoming, .CopyProtected],
            text: "Protected bot caption",
            media: [TelegramMediaImage()],
            peers: [botPeerId: botPeer]
        )
        let botActions = evaluateAvailableActions(messages: [protectedBotMsg], peers: [botPeerId: botPeer])
        expect(botActions.isCopyProtected, "protected bot message must keep actions.isCopyProtected == true")
        expect(botActions.options.contains(.forward), "protected bot message must enable forward when allowSavingProtectedContent is on")

        let panel = SelectionPanelHarness()
        let recorder = InteractionRecorder()
        panel.interfaceInteraction = recorder
        panel.selectedMessages = [protectedBotMsg.id]
        panel.actions = botActions
        panel.applyLayout(interfaceState: ChatPresentationInterfaceState(renderedPeer: RenderedPeer(peer: botPeer), copyProtectionEnabled: false))

        expect(!panel.forwardButton.isImplicitlyDisabled, "bot multi-select forward enabled")
        expect(!panel.cloudButton.isImplicitlyDisabled, "bot multi-select cloud enabled")
        expect(!panel.forwardHideNamesButton.isImplicitlyDisabled, "bot multi-select hide-names enabled")
        expect(panel.summaryButton.isHidden, "summary hidden for protected bot messages")
        expect(panel.forwardButton.accessibilityLabel == "ContextMenu.ForceForward[zh-hans]", "accessibility label switches to Force Forward")

        panel.tapForward()
        panel.tapCloud()
        panel.tapHideNames()
        panel.tapShare()
        expect(recorder.forwardedModes == ["rgForceForward", "rgForceForwardToCloud", "rgForceForward"], "all 3 forward buttons route to force forward for bot protected messages")
        expect(recorder.sharedCount == 1, "local share allowed when allowSavingProtectedContent is enabled")
        expect(recorder.tips.isEmpty, "no copy protection tip when allowSavingProtectedContent is enabled")

        // 2. Mixed selection in bot chat: normal user message + protected bot message
        let normalUserMsg = Message(
            id: MessageId(peerId: botPeerId, namespace: .Cloud, id: 9),
            flags: [],
            text: "/start",
            peers: [botPeerId: botPeer]
        )
        let mixedBotActions = evaluateAvailableActions(messages: [normalUserMsg, protectedBotMsg], peers: [botPeerId: botPeer])
        expect(mixedBotActions.isCopyProtected, "mixed normal + protected bot selection marks isCopyProtected")
        expect(mixedBotActions.options.contains(.forward), "mixed normal + protected bot selection keeps .forward")

        // 3. All-normal bot selection uses regular forward (NOT force forward)
        let normalOnlyActions = evaluateAvailableActions(messages: [normalUserMsg], peers: [botPeerId: botPeer])
        expect(!normalOnlyActions.isCopyProtected, "normal-only bot selection is not copy protected")
        let normalRecorder = InteractionRecorder()
        panel.interfaceInteraction = normalRecorder
        panel.actions = normalOnlyActions
        panel.applyLayout(interfaceState: ChatPresentationInterfaceState(renderedPeer: RenderedPeer(peer: botPeer), copyProtectionEnabled: false))
        expect(!panel.summaryButton.isHidden, "summary visible for normal messages")
        expect(panel.forwardButton.accessibilityLabel == "Forward", "accessibility label restores to Forward")
        panel.tapForward()
        panel.tapCloud()
        panel.tapHideNames()
        expect(normalRecorder.forwardedModes == [nil, "toCloud", "hideNames"], "normal messages keep standard forward routes")

        // 4. allowSavingProtectedContent = false: bot protected message disables forwarding
        RGSimpleSettings.shared.allowSavingProtectedContent = false
        let disabledBotActions = evaluateAvailableActions(messages: [protectedBotMsg], peers: [botPeerId: botPeer])
        expect(disabledBotActions.isCopyProtected, "disabled setting keeps isCopyProtected")
        expect(!disabledBotActions.options.contains(.forward), "disabled setting removes .forward for bot protected message")

        // 5. Protected 1-on-1 private chat (peer-level myCopyProtectionEnabled) with allowSavingProtectedContent off vs on
        let privateMsg = Message(id: MessageId(peerId: privatePeerId, namespace: .Cloud, id: 20), text: "hello", peers: [privatePeerId: privatePeer])
        let privateOffActions = evaluateAvailableActions(messages: [privateMsg], peers: [privatePeerId: privatePeer], myCopyProtectionMap: [privatePeerId: true])
        expect(privateOffActions.isCopyProtected && privateOffActions.options.contains(.forward), "1-on-1 private chat keeps forward tappable for tooltip when setting off")
        let tipRecorder = InteractionRecorder()
        panel.interfaceInteraction = tipRecorder
        panel.actions = privateOffActions
        panel.applyLayout(interfaceState: ChatPresentationInterfaceState(renderedPeer: RenderedPeer(peer: privatePeer), copyProtectionEnabled: true))
        panel.tapForward()
        panel.tapShare()
        expect(tipRecorder.forwardedModes.isEmpty && tipRecorder.sharedCount == 0 && tipRecorder.tips.count == 2, "1-on-1 private chat shows tooltips when allowSavingProtectedContent is off")

        RGSimpleSettings.shared.allowSavingProtectedContent = true
        let privateOnRecorder = InteractionRecorder()
        panel.interfaceInteraction = privateOnRecorder
        panel.applyLayout(interfaceState: ChatPresentationInterfaceState(renderedPeer: RenderedPeer(peer: privatePeer), copyProtectionEnabled: false))
        panel.tapForward()
        panel.tapCloud()
        panel.tapShare()
        expect(privateOnRecorder.forwardedModes == ["rgForceForward", "rgForceForwardToCloud"] && privateOnRecorder.sharedCount == 1, "1-on-1 private chat routes to force forward and share when setting is on")

        // 6. Per-message CopyProtected inside an open (non-protected) group & in-memory protected channel fallback
        let botInGroupMsg = Message(id: MessageId(peerId: openGroupPeerId, namespace: .Cloud, id: 30), flags: [.Incoming, .CopyProtected], text: "bot msg in group", peers: [openGroupPeerId: openGroup])
        let groupActions = evaluateAvailableActions(messages: [botInGroupMsg], peers: [openGroupPeerId: openGroup])
        expect(groupActions.isCopyProtected && groupActions.options.contains(.forward), "protected bot message inside open group triggers force forward")

        let chanMsg = Message(id: MessageId(peerId: channelPeerId, namespace: .Cloud, id: 40), text: "chan post", peers: [channelPeerId: protectedChannel])
        let chanInMemActions = evaluateAvailableActions(messages: [chanMsg], peers: [channelPeerId: protectedChannel])
        expect(chanInMemActions.isCopyProtected && chanInMemActions.options.contains(.forward), "in-memory protected channel fallback sets isCopyProtected")

        // 7. Mixed protected bot message + secret media disables forward
        let secretMediaMsg = Message(id: MessageId(peerId: botPeerId, namespace: .Cloud, id: 11), media: [TelegramMediaImage()], peers: [botPeerId: botPeer], containsSecretMedia: true)
        let mixedSecretActions = evaluateAvailableActions(messages: [protectedBotMsg, secretMediaMsg], peers: [botPeerId: botPeer])
        expect(mixedSecretActions.isCopyProtected && !mixedSecretActions.options.contains(.forward), "selecting secret media disables forward")

        // 8. Mixed protected bot message + service action message disables forward
        let serviceMsg = Message(id: MessageId(peerId: botPeerId, namespace: .Cloud, id: 12), media: [TelegramMediaAction()], peers: [botPeerId: botPeer])
        let mixedServiceActions = evaluateAvailableActions(messages: [protectedBotMsg, serviceMsg], peers: [botPeerId: botPeer])
        expect(!mixedServiceActions.options.contains(.forward), "selecting service message disables forward")

        // 9. rgMessageRequiresForceForward & rgResolveSelectedForwardRoute checks across peer types
        expect(rgMessageRequiresForceForward(message: protectedBotMsg, peer: botPeer, cachedPeerData: nil), "bot CopyProtected requires force forward")
        expect(!rgMessageRequiresForceForward(message: normalUserMsg, peer: botPeer, cachedPeerData: nil), "normal bot message does not require force forward")
        expect(rgMessageRequiresForceForward(message: privateMsg, peer: privatePeer, cachedPeerData: CachedUserData(flags: [.copyProtectionEnabled])), "private copyProtectionEnabled requires force forward")
        expect(rgMessageRequiresForceForward(message: privateMsg, peer: privatePeer, cachedPeerData: CachedUserData(flags: [.myCopyProtectionEnabled])), "private myCopyProtectionEnabled requires force forward")
        expect(rgMessageRequiresForceForward(message: chanMsg, peer: protectedChannel, cachedPeerData: nil), "channel copyProtectionEnabled requires force forward")
        expect(!rgMessageRequiresForceForward(message: secretMediaMsg, peer: botPeer, cachedPeerData: nil), "secret media never requires force forward")
        let secretChatMsg = Message(id: MessageId(peerId: secretPeerId, namespace: .Cloud, id: 1), flags: [.CopyProtected], text: "secret", peers: [secretPeerId: secretPeer])
        expect(!rgMessageRequiresForceForward(message: secretChatMsg, peer: secretPeer, cachedPeerData: nil), "secret chat never requires force forward")

        expect(rgResolveSelectedForwardRoute(messages: [normalUserMsg, protectedBotMsg], peerForId: {{ _ in botPeer }}, cachedPeerDataForId: {{ _ in nil }}) == .forceForward, "mixed normal + protected bot routes to forceForward")
        expect(rgResolveSelectedForwardRoute(messages: [normalUserMsg], peerForId: {{ _ in botPeer }}, cachedPeerDataForId: {{ _ in nil }}) == .normal, "normal-only selection routes to normal")
        expect(rgResolveSelectedForwardRoute(messages: [protectedBotMsg, secretMediaMsg], peerForId: {{ _ in botPeer }}, cachedPeerDataForId: {{ _ in nil }}) == .blocked, "selection containing secret media routes to blocked")
        expect(rgResolveSelectedForwardRoute(messages: [secretChatMsg], peerForId: {{ _ in secretPeer }}, cachedPeerDataForId: {{ _ in nil }}) == .blocked, "secret chat selection routes to blocked")
        expect(rgResolveSelectedForwardRoute(messages: [privateMsg], peerForId: {{ _ in privatePeer }}, cachedPeerDataForId: {{ _ in CachedUserData(flags: [.myCopyProtectionEnabled]) }}) == .forceForward, "protected 1-on-1 private chat routes to forceForward")

        // 10. rgFilterForceForwardableMessages + album grouping preservation
        let album1 = Message(id: MessageId(peerId: botPeerId, namespace: .Cloud, id: 50), groupingKey: 777, flags: [.CopyProtected], text: "Album caption", media: [TelegramMediaImage()])
        let album2 = Message(id: MessageId(peerId: botPeerId, namespace: .Cloud, id: 51), groupingKey: 777, flags: [.CopyProtected], text: "", media: [TelegramMediaFile()])
        let autoremoveMsg = Message(id: MessageId(peerId: botPeerId, namespace: .Cloud, id: 52), flags: [.CopyProtected], text: "ttl", attributes: [AutoremoveTimeoutMessageAttribute()])
        let expiredMsg = Message(id: MessageId(peerId: botPeerId, namespace: .Cloud, id: 53), flags: [.CopyProtected], text: "expired", media: [TelegramMediaExpiredContent()])
        let sendingMsg = Message(id: MessageId(peerId: botPeerId, namespace: .Cloud, id: 54), flags: [.Unsent, .CopyProtected], text: "sending")
        let filtered = rgFilterForceForwardableMessages([album1, album2, secretMediaMsg, secretChatMsg, serviceMsg, autoremoveMsg, expiredMsg, sendingMsg, normalUserMsg])
        expect(filtered.count == 3, "filter keeps 2 album items + 1 normal text, excludes secret/service/expired/ttl/sending")

        let materialized: [(RGForceForwardItem, AnyMediaReference?)] = [
            (filtered[0], .standalone(media: TelegramMediaImage())),
            (filtered[1], .standalone(media: TelegramMediaFile())),
            (filtered[2], nil)
        ]
        let built = rgBuildForceForwardEnqueueMessages(materialized: materialized, commentText: NSAttributedString(), threadId: nil)
        expect(built.skippedMediaCount == 0 && built.messages.count == 3, "builds 3 messages with 0 skipped media")
        if case let .message(_, _, _, _, _, _, _, key0, _, _) = built.messages[0],
           case let .message(_, _, _, _, _, _, _, key1, _, _) = built.messages[1],
           case let .message(_, _, _, _, _, _, _, key2, _, _) = built.messages[2] {{
            expect(key0 != nil && key0 == key1 && key0 != 777, "album items share a fresh localGroupingKey")
            expect(key2 == nil, "non-album text message has nil localGroupingKey")
        }}

        // 11. peerMedia hides summaryButton
        panel.peerMedia = true
        panel.actions = normalOnlyActions
        panel.applyLayout(interfaceState: ChatPresentationInterfaceState(renderedPeer: RenderedPeer(peer: botPeer), copyProtectionEnabled: false))
        expect(panel.summaryButton.isHidden, "peerMedia hides summaryButton")

        print("Force-forward checks: \\(checks) checks passed (bot multi-select, mixed selections, private/channel/group protection, secret/service exclusions, albums).")
    }}
}}
'''

with tempfile.TemporaryDirectory(prefix='regram-force-forward-') as directory:
    work = Path(directory)
    path = work / 'force_forward_checks.swift'
    path.write_text(swift_source)
    subprocess.run(
        ['xcrun', 'swiftc', '-swift-version', '5', '-warnings-as-errors', '-parse-as-library', str(path), '-o', str(work / 'force_forward_checks')],
        check=True,
    )
    subprocess.run([str(work / 'force_forward_checks')], check=True)
