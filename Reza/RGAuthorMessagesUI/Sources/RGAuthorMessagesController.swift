// MARK: Regram
import Foundation
import UIKit
import AsyncDisplayKit
import Display
import SwiftSignalKit
import Postbox
import TelegramCore
import TelegramPresentationData
import AccountContext
import LocalizedPeerData
import RGStrings
import SearchBarNode

/// A separate, paginated page of one sender's messages in the originating chat/topic.
final class RGAuthorMessagesController: ViewController {
    private let context: AccountContext
    private let author: EnginePeer
    private let location: SearchMessagesLocation
    private let replyThread: ChatReplyThreadMessage?
    private var presentationData: PresentationData
    private let requestDisposable = MetaDisposable()
    private var presentationDisposable: Disposable?
    private var resultsNode: ChatSearchResultsControllerNode?
    private var currentResult: SearchMessagesResult?
    private var validLayout: (ContainerViewLayout, CGFloat)?
    private let emptyNode = ImmediateTextNode()
    private var emptyTextKey: String?
    private let activityIndicator = UIActivityIndicatorView(style: .medium)
    private let retryButton = UIButton(type: .system)
    private let loadMoreErrorView = UIView()
    private let loadMoreErrorSeparator = UIView()
    private let loadMoreErrorLabel = UILabel()
    private let loadMoreRetryButton = UIButton(type: .system)
    private let searchBar: SearchBarNode
    private var query = ""
    private var requestGeneration = 0

    init(context: AccountContext, chatPeerId: EnginePeer.Id, threadId: Int64?, replyThread: ChatReplyThreadMessage? = nil, author: EnginePeer) {
        self.context = context
        self.author = author
        self.replyThread = replyThread
        self.location = .peer(peerId: chatPeerId, fromId: author.id, tags: nil, reactions: nil, threadId: threadId, minDate: nil, maxDate: nil)
        self.presentationData = context.sharedContext.currentPresentationData.with { $0 }
        self.searchBar = SearchBarNode(theme: SearchBarNodeTheme(theme: self.presentationData.theme, hasSeparator: false), presentationTheme: self.presentationData.theme, strings: self.presentationData.strings, fieldStyle: .glass)
        super.init(navigationBarPresentationData: NavigationBarPresentationData(presentationTheme: self.presentationData.theme, presentationStrings: self.presentationData.strings, glassStyle: .default))
        self._hasGlassStyle = true
        self.title = "AuthorMessages.Title".i18n(self.presentationData.strings.rgLanguageCode, args: author.compactDisplayTitle)
        self.emptyNode.maximumNumberOfLines = 0
        self.emptyNode.textAlignment = .center
        self.emptyNode.displaysAsynchronously = false
        self.retryButton.addTarget(self, action: #selector(self.retryPressed), for: .touchUpInside)
        self.loadMoreErrorLabel.numberOfLines = 2
        self.loadMoreRetryButton.addTarget(self, action: #selector(self.retryPressed), for: .touchUpInside)
        self.loadMoreErrorView.addSubview(self.loadMoreErrorSeparator)
        self.loadMoreErrorView.addSubview(self.loadMoreErrorLabel)
        self.loadMoreErrorView.addSubview(self.loadMoreRetryButton)
        self.loadMoreErrorView.isHidden = true
        self.searchBar.hasCancelButton = false
        self.searchBar.autocapitalization = .none
        self.searchBar.textUpdated = { [weak self] text, _ in
            guard let self else { return }
            let query = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard query != self.query else { return }
            self.query = query
            self.loadMessages(debounce: !query.isEmpty)
        }
        // The glass search field's outside close button forwards to cancel, not textUpdated.
        self.searchBar.cancel = { [weak self] in
            self?.searchBar.text = ""
            self?.searchBar.deactivate(clear: false)
        }
        self.searchBar.textReturned = { [weak self] _ in self?.searchBar.deactivate(clear: false) }
        self.presentationDisposable = (context.sharedContext.presentationData |> deliverOnMainQueue).start(next: { [weak self] data in
            guard let self else { return }
            self.presentationData = data
            self.navigationBar?.updatePresentationData(NavigationBarPresentationData(presentationTheme: data.theme, presentationStrings: data.strings, glassStyle: .default), transition: .immediate)
            if self.isNodeLoaded { self.updateTheme() }
        })
    }

    required init(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    deinit {
        self.requestDisposable.dispose()
        self.presentationDisposable?.dispose()
    }

    override func loadDisplayNode() {
        self.displayNode = ASDisplayNode()
        self.displayNode.addSubnode(self.emptyNode)
        self.displayNode.addSubnode(self.searchBar)
        self.displayNode.view.addSubview(self.activityIndicator)
        self.displayNode.view.addSubview(self.retryButton)
        self.displayNode.view.addSubview(self.loadMoreErrorView)
        self.retryButton.isHidden = true
        self.displayNodeDidLoad()
        self.updateTheme()
        self.loadMessages()
    }

    private func updateTheme() {
        let lang = self.presentationData.strings.rgLanguageCode
        self.displayNode.backgroundColor = self.presentationData.theme.chatList.backgroundColor
        self.displayNode.view.overrideUserInterfaceStyle = self.presentationData.theme.overallDarkAppearance ? .dark : .light
        self.statusBar.statusBarStyle = self.presentationData.theme.rootController.statusBarStyle.style
        self.activityIndicator.color = self.presentationData.theme.list.itemAccentColor
        self.retryButton.tintColor = self.presentationData.theme.list.itemAccentColor
        self.retryButton.titleLabel?.font = Font.regular(self.presentationData.listsFontSize.baseDisplaySize)
        self.retryButton.setTitle("AuthorMessages.Retry".i18n(lang), for: .normal)
        self.loadMoreErrorView.backgroundColor = self.presentationData.theme.rootController.navigationBar.opaqueBackgroundColor
        self.loadMoreErrorSeparator.backgroundColor = self.presentationData.theme.rootController.navigationBar.separatorColor
        self.loadMoreErrorLabel.font = Font.regular(max(13.0, self.presentationData.listsFontSize.baseDisplaySize - 2.0))
        self.loadMoreErrorLabel.textColor = self.presentationData.theme.list.itemSecondaryTextColor
        self.loadMoreErrorLabel.text = "AuthorMessages.LoadFailed".i18n(lang)
        self.loadMoreRetryButton.tintColor = self.presentationData.theme.list.itemAccentColor
        self.loadMoreRetryButton.titleLabel?.font = Font.semibold(max(14.0, self.presentationData.listsFontSize.baseDisplaySize - 1.0))
        self.loadMoreRetryButton.setTitle("AuthorMessages.Retry".i18n(lang), for: .normal)
        self.searchBar.updateThemeAndStrings(theme: SearchBarNodeTheme(theme: self.presentationData.theme, hasSeparator: false), presentationTheme: self.presentationData.theme, strings: self.presentationData.strings)
        self.searchBar.placeholderString = NSAttributedString(string: "AuthorMessages.Search".i18n(lang), font: Font.regular(17.0), textColor: self.presentationData.theme.rootController.navigationSearchBar.inputPlaceholderTextColor)
        if let result = self.currentResult {
            self.updateTitle(result)
        } else {
            self.title = "AuthorMessages.Title".i18n(lang, args: self.author.compactDisplayTitle)
        }
        if let key = self.emptyTextKey { self.setEmptyText(key) }
    }

    @objc private func retryPressed() {
        self.emptyNode.isHidden = true
        self.retryButton.isHidden = true
        self.loadMoreErrorView.isHidden = true
        if let resultsNode = self.resultsNode, resultsNode.rgHasLoadFailure {
            self.activityIndicator.startAnimating()
            resultsNode.rgRetryLoadMore()
        } else { self.loadMessages() }
    }

    private func loadMessages(debounce: Bool = false) {
        self.requestGeneration += 1
        let generation = self.requestGeneration
        let query = self.query
        self.requestDisposable.set(nil)
        self.resultsNode?.removeFromSupernode()
        self.resultsNode = nil
        self.currentResult = nil
        self.title = "AuthorMessages.Title".i18n(self.presentationData.strings.rgLanguageCode, args: self.author.compactDisplayTitle)
        self.emptyTextKey = nil
        self.emptyNode.isHidden = true
        self.retryButton.isHidden = true
        self.loadMoreErrorView.isHidden = true
        self.activityIndicator.startAnimating()
        let signal = (Signal<String, NoError>.single(query) |> delay(debounce ? 0.3 : 0.0, queue: .mainQueue()))
        |> mapToSignal { [context = self.context, location = self.location] query in
            context.engine.messages.searchMessages(location: location, query: query, state: nil, limit: 50)
        }
        |> map { result, state -> (SearchMessagesResult, SearchMessagesState)? in (result, state) }
        |> timeout(25.0, queue: .mainQueue(), alternate: .single(nil))
        |> deliverOnMainQueue
        self.requestDisposable.set(signal.start(next: { [weak self] value in
            guard let self, self.requestGeneration == generation else { return }
            self.activityIndicator.stopAnimating()
            guard let (result, state) = value, !result.rgRequestFailed else {
                self.setEmptyText("AuthorMessages.LoadFailed")
                self.retryButton.isHidden = false
                return
            }
            self.currentResult = result
            self.updateTitle(result)
            guard !result.messages.isEmpty else { self.setEmptyText(query.isEmpty ? "AuthorMessages.Empty" : "AuthorMessages.NoResults"); return }
            let node = ChatSearchResultsControllerNode(context: self.context, location: self.location, searchQuery: query, searchResult: result, searchState: state, presentInGlobalOverlay: { [weak self] controller in
                self?.presentInGlobalOverlay(controller)
            })
            node.resultsUpdated = { [weak self] result, _ in
                guard self?.requestGeneration == generation else { return }
                self?.activityIndicator.stopAnimating()
                self?.loadMoreErrorView.isHidden = true
                self?.currentResult = result
                self?.updateTitle(result)
            }
            node.rgLoadFailed = { [weak self] in
                guard let self, self.requestGeneration == generation else { return }
                self.activityIndicator.stopAnimating()
                if self.currentResult?.messages.isEmpty == false {
                    self.loadMoreErrorView.isHidden = false
                    self.applyLayout()
                } else {
                    self.setEmptyText("AuthorMessages.LoadFailed")
                    self.retryButton.isHidden = false
                }
            }
            node.resultSelected = { [weak self] index in self?.openMessage(at: index) }
            self.resultsNode?.removeFromSupernode()
            self.resultsNode = node
            // Keep the opaque results background below the navigation bar added by displayNodeDidLoad().
            self.displayNode.insertSubnode(node, at: 0)
            self.applyLayout()
        }))
    }

    private func updateTitle(_ result: SearchMessagesResult) {
        self.title = "AuthorMessages.Count".i18n(self.presentationData.strings.rgLanguageCode, args: self.author.compactDisplayTitle, String(result.totalCount))
    }

    private func setEmptyText(_ key: String) {
        self.emptyTextKey = key
        self.emptyNode.isHidden = false
        self.emptyNode.attributedText = NSAttributedString(string: key.i18n(self.presentationData.strings.rgLanguageCode), font: Font.regular(self.presentationData.listsFontSize.baseDisplaySize), textColor: self.presentationData.theme.list.itemSecondaryTextColor)
        self.applyLayout()
    }

    private func openMessage(at selectedIndex: Int) {
        self.searchBar.deactivate(clear: false)
        guard let result = self.currentResult, let navigation = self.navigationController as? NavigationController else { return }
        let index: Int
        if case let .peer(peerId, _, _, _, _, _, _) = self.location, peerId.namespace == Namespaces.Peer.SecretChat {
            index = selectedIndex
        } else {
            index = result.messages.count - selectedIndex - 1
        }
        guard result.messages.indices.contains(index) else { return }
        let message = result.messages[index]
        guard let peer = message.peers[message.id.peerId].flatMap(EnginePeer.init) else { return }
        if case let .channel(channel) = peer, channel.isForumOrMonoForum, let threadId = message.threadId {
            let _ = self.context.sharedContext.navigateToForumThread(context: self.context, peerId: peer.id, threadId: threadId, messageId: message.id, navigationController: navigation, activateInput: nil, scrollToEndIfExists: false, keepStack: .always, animated: true).startStandalone()
        } else if let replyThread = self.replyThread {
            self.context.sharedContext.navigateToChatController(NavigateToChatControllerParams(navigationController: navigation, context: self.context, chatLocation: .replyThread(message: replyThread), subject: .message(id: .id(message.id), highlight: ChatControllerSubject.MessageHighlight(quote: nil), timecode: nil, setupReply: false), keepStack: .always, useExisting: false))
        } else {
            self.context.sharedContext.navigateToChatController(NavigateToChatControllerParams(navigationController: navigation, context: self.context, chatLocation: .peer(peer), subject: .message(id: .id(message.id), highlight: ChatControllerSubject.MessageHighlight(quote: nil), timecode: nil, setupReply: false), keepStack: .always, useExisting: false))
        }
    }

    override func containerLayoutUpdated(_ layout: ContainerViewLayout, transition: ContainedViewLayoutTransition) {
        super.containerLayoutUpdated(layout, transition: transition)
        self.validLayout = (layout, self.navigationLayout(layout: layout).navigationFrame.maxY)
        self.applyLayout()
    }

    private func applyLayout() {
        guard let (layout, navigationHeight) = self.validLayout else { return }
        let searchHeight: CGFloat = 54.0
        self.searchBar.frame = CGRect(x: 0, y: navigationHeight, width: layout.size.width, height: searchHeight)
        self.searchBar.updateLayout(boundingSize: self.searchBar.bounds.size, leftInset: layout.safeInsets.left + 8.0, rightInset: layout.safeInsets.right + 8.0, transition: .immediate)
        self.resultsNode?.frame = CGRect(origin: .zero, size: layout.size)
        self.resultsNode?.containerLayoutUpdated(layout, navigationBarHeight: navigationHeight + searchHeight, transition: .immediate)
        let centerY = navigationHeight + searchHeight + (layout.size.height - navigationHeight - searchHeight - layout.insets(options: [.input]).bottom) * 0.5
        let textSize = self.emptyNode.updateLayout(CGSize(width: max(1.0, layout.size.width - 48.0), height: .greatestFiniteMagnitude))
        self.emptyNode.frame = CGRect(x: (layout.size.width - textSize.width) * 0.5, y: centerY - textSize.height * 0.5, width: textSize.width, height: textSize.height)
        let indicatorSize = self.activityIndicator.intrinsicContentSize
        self.activityIndicator.frame = CGRect(x: (layout.size.width - indicatorSize.width) * 0.5, y: centerY - indicatorSize.height * 0.5, width: indicatorSize.width, height: indicatorSize.height)
        self.retryButton.frame = CGRect(x: 24.0, y: centerY + textSize.height * 0.5 + 12.0, width: max(0.0, layout.size.width - 48.0), height: 44.0)
        let bottomInset = layout.insets(options: [.input]).bottom
        let bannerContentHeight: CGFloat = 52.0
        let bannerHeight = bannerContentHeight + bottomInset
        self.loadMoreErrorView.frame = CGRect(x: 0.0, y: max(navigationHeight + searchHeight, layout.size.height - bannerHeight), width: layout.size.width, height: bannerHeight)
        let separatorHeight = UIScreenPixel
        self.loadMoreErrorSeparator.frame = CGRect(x: 0.0, y: 0.0, width: layout.size.width, height: separatorHeight)
        let sideInset = max(16.0, layout.safeInsets.left + 16.0)
        let rightInset = max(16.0, layout.safeInsets.right + 16.0)
        let buttonWidth = ceil(self.loadMoreRetryButton.sizeThatFits(CGSize(width: 140.0, height: bannerContentHeight)).width) + 16.0
        self.loadMoreRetryButton.frame = CGRect(x: layout.size.width - rightInset - buttonWidth, y: 0.0, width: buttonWidth, height: bannerContentHeight)
        self.loadMoreErrorLabel.frame = CGRect(x: sideInset, y: 0.0, width: max(0.0, self.loadMoreRetryButton.frame.minX - sideInset - 12.0), height: bannerContentHeight)
    }
}

// MARK: Regram — avatar context menus open the page without changing the chat search state.
extension ChatControllerImpl {
    func rgOpenAuthorMessages(_ author: EnginePeer) {
        guard let chatPeerId = self.chatLocation.peerId else { return }
        let threadId: Int64?
        let replyThread: ChatReplyThreadMessage?
        if case let .replyThread(thread) = self.chatLocation {
            threadId = thread.threadId
            replyThread = thread
        } else {
            threadId = nil
            replyThread = nil
        }
        self.chatDisplayNode.dismissInput()
        self.push(RGAuthorMessagesController(context: self.context, chatPeerId: chatPeerId, threadId: threadId, replyThread: replyThread, author: author))
    }
}
