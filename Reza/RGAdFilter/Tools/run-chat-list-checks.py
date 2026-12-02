#!/usr/bin/env python3
"""Exercise production preview + bridge using real SwiftSignalKit and isolated message storage.

No account files or model predictions are used as ground truth. The fixture ads use an
existing precise policy rule so these checks isolate integration, cancellation and albums.
Semantic availability is an explicit adapter; model correctness has its own native harness.
"""
from pathlib import Path
import runpy, subprocess, tempfile
root = Path(__file__).resolve().parents[3]
bridge = runpy.run_path(str(Path(__file__).with_name('run-bridge-checks.py')))
adapters = bridge['adapters'].replace('    let account: Account\n', '    let account: Account\n    let engine = Engine()\n')
# Include every production Item field, with opaque scalar metadata, so dropping any field fails.
item_source = (root/'submodules/TelegramCore/Sources/TelegramEngine/Messages/ChatList.swift').read_text()
fields = item_source.split('        public let id: Id\n', 1)[1].split('        public init(', 1)[0]
import re
metadata = re.findall(r'public let (\w+):', fields)
metadata = [x for x in metadata if x not in ('index', 'messages')]
fields = '\n'.join('let '+x+': Int' for x in metadata)
initializer = ', '.join(x+': Int' for x in metadata)
assign = '; '.join('self.'+x+' = '+x for x in metadata)
args = ', '.join(f'{x}: {i+100}' for i,x in enumerate(metadata))
extras = r'''
struct EnginePeer { typealias Id = PeerId }
struct EngineMessage: Equatable {
    typealias Id = MessageId
    let message: Message
    init(_ message: Message) { self.message = message }
    var id: Id { message.id }
    var text: String { message.text }
    var index: Int32 { id.id }
    var groupingKey: Int64? { message.groupingKey }
    func _asMessage() -> Message { message }
    static func == (a: Self, b: Self) -> Bool { a.id == b.id && a.message.stableVersion == b.message.stableVersion && a.message.text == b.message.text }
}
struct RGContentFilterState {
    static var keyword: String? = nil
    init(accountPeerId: PeerId) {}
    var isEmpty: Bool { Self.keyword == nil }
    func shouldHide(message: EngineMessage) -> Bool { Self.keyword.map { message.message.text.contains($0) } ?? false }
}
enum ViewUpdateType { case Initial, Generic, UpdateVisible }; typealias ChatListFilter = Int
struct ChatListNodeViewUpdate { let list: EngineChatList; let type: ViewUpdateType; let scrollPosition: Int? }
struct EngineChatList: Equatable {
    struct Item: Equatable {
        enum Id: Hashable { case chatList(PeerId), forum(Int64) }
        let id: Id; let index: Int; let messages: [EngineMessage]
        METADATA_FIELDS
        init(id: Id, index: Int, messages: [EngineMessage], METADATA_INIT) {
            self.id = id; self.index = index; self.messages = messages; METADATA_ASSIGN
        }
    }
    struct AdditionalItem: Equatable { let item: Item; let promoInfo: Int }
    struct GroupItem: Equatable { let id: Int; let topMessage: EngineMessage?; let items: [Int]; let unreadCount: Int }
    let items: [Item]; let groupItems: [GroupItem]; let additionalItems: [AdditionalItem]
    let hasEarlier: Bool; let hasLater: Bool; let isLoading: Bool
}
final class Engine {
    let messages = Storage()
    final class Storage {
        var history: [PeerId: [EngineMessage]] = [:]
        var queries: [[PeerId]] = []
        var delayed = false
        func locallyStoredRecentMessages(peerIds: [PeerId], limit: Int) -> Signal<[PeerId: [EngineMessage]], NoError> {
            precondition(peerIds.count <= 16 && limit <= 50)
            queries.append(peerIds)
            let result = Dictionary(uniqueKeysWithValues: peerIds.map { ($0, Array((history[$0] ?? []).prefix(limit))) })
            return Signal { subscriber in
                let emit = { subscriber.putNext(result); subscriber.putCompletion() }
                if self.delayed { DispatchQueue.main.asyncAfter(deadline: .now() + 0.1, execute: emit) } else { emit() }
                return EmptyDisposable
            }
        }
    }
}
'''.replace('METADATA_FIELDS',fields).replace('METADATA_INIT',initializer).replace('METADATA_ASSIGN',assign)
checks = r'''
@main enum Checks {
    static func spin(_ condition: () -> Bool) {
        let until = Date().addingTimeInterval(20)
        while !condition() && Date() < until { RunLoop.current.run(until: Date().addingTimeInterval(0.01)) }
        precondition(condition(), "asynchronous preview did not complete")
    }
    static func main() throws {
        let path = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: path) }
        let context = AccountContext(path.path), session = RGAdFilterSession.get(context), account = context.account.peerId
        let helper = RGChatListAdPreview(context: context, queue: .mainQueue())
        let ad = "0充值，免费体验，中奖可提现 → @promotion_user"
        func message(_ id: Int32, _ text: String, peer: Int64 = 99, image: Bool = false, album: Int64? = nil, version: UInt32 = 1) -> Message {
            var entities: [MessageTextEntity] = []
            let range = (text as NSString).range(of: "@promotion_user")
            if range.location != NSNotFound { entities.append(MessageTextEntity(range: range.location..<NSMaxRange(range), type: .Mention)) }
            let value = Message(id: id, text: text, attributes: [TextEntitiesMessageAttribute(entities: entities)], media: image ? [TelegramMediaImage()] : [], version: version, peerValue: peer)
            value.groupingKey = album
            return value
        }
        func item(_ messages: [Message], index: Int = 777) -> EngineChatList.Item {
            EngineChatList.Item(id: .chatList(messages.first!.id.peerId), index: index, messages: messages.map(EngineMessage.init), METADATA_ARGS)
        }
        func update(_ items: [EngineChatList.Item]) -> ChatListNodeViewUpdate {
            ChatListNodeViewUpdate(list: EngineChatList(items: items, groupItems: [], additionalItems: [], hasEarlier: true, hasLater: false, isLoading: false), type: .Initial, scrollPosition: 19)
        }
        func apply(_ update: ChatListNodeViewUpdate, using helper: RGChatListAdPreview? = nil) -> ChatListNodeViewUpdate {
            var last: ChatListNodeViewUpdate?, done = false
            let disposable = (helper ?? ChecksHelper.value!).apply(to: update).start(next: { last = $0 }, completed: { done = true })
            spin { done }; disposable.dispose(); return last!
        }
        ChecksHelper.value = helper
        // A visible pure-ad row must find its normal fallback while unrelated rows are
        // still being classified. The final result alone misses the whole-batch barrier.
        let firstAd = message(501, ad, peer: 9000)
        let firstNormal = message(500, "目标频道正常新闻", peer: 9000)
        context.engine.messages.history[firstAd.id.peerId] = [firstAd, firstNormal].map(EngineMessage.init)
        let trailing = (0..<24).map { item([message(Int32(600 + $0), "耗时对照消息\($0)", peer: Int64(9100 + $0))], index: 1000 - $0) }
        let counter = LatencyCounter()
        RGAdSemanticClassifier.shared.beforePrediction = { input in
            if input.text.hasPrefix("耗时对照消息") { counter.increment(); Thread.sleep(forTimeInterval: 0.03) }
        }
        var latencyDone = false, firstFallback: Double?, fallbackProcessed = 0
        let started = ProcessInfo.processInfo.systemUptime
        let latency = helper.apply(to: update([item([firstAd], index: 1001)] + trailing)).start(next: { value in
            if firstFallback == nil, value.list.items[0].messages.first?.id == firstNormal.id {
                firstFallback = ProcessInfo.processInfo.systemUptime - started
                fallbackProcessed = counter.count
            }
        }, completed: { latencyDone = true })
        spin { latencyDone }; latency.dispose()
        let totalLatency = ProcessInfo.processInfo.systemUptime - started
        RGAdSemanticClassifier.shared.beforePrediction = nil
        precondition(firstFallback != nil && counter.count == trailing.count, "preview skipped required classifications")
        print("Progressive fallback: \(Int(firstFallback! * 1000)) ms; full batch: \(Int(totalLatency * 1000)) ms; unrelated predictions before fallback: \(fallbackProcessed)/\(trailing.count)")
        if ProcessInfo.processInfo.environment["RG_AD_LATENCY_REPORT_ONLY"] != "1" {
            precondition(fallbackProcessed < trailing.count, "normal fallback waited for unrelated previews")
        }
        let mixed = message(9, "正常电影简介👋\n" + ad, image: true)
        let original = update([item([mixed])])
        var mixedEmissions: [ChatListNodeViewUpdate] = [], mixedDone = false
        let mixedDisposable = helper.apply(to: original).start(next: { mixedEmissions.append($0) }, completed: { mixedDone = true })
        spin { mixedDone }; mixedDisposable.dispose()
        precondition(mixedEmissions.count == 1, "partially filtered preview flashed raw or duplicated semantic completion (\(mixedEmissions.count) emissions)")
        let cleaned = mixedEmissions[0]
        let body = cleaned.list.items[0].messages[0].message
        precondition(body.text == "正常电影简介👋\n" && body.media.count == 1 && body.textEntitiesAttribute!.entities.isEmpty)
        precondition(rgAdOriginalMessage(body) === mixed)
        precondition(cleaned.type == .Initial && cleaned.scrollPosition == 19 && cleaned.list.hasEarlier)
        let expected = EngineChatList.Item(id: original.list.items[0].id, index: 777, messages: cleaned.list.items[0].messages, METADATA_ARGS)
        precondition(cleaned.list.items[0] == expected, "preview changed metadata or unread/draft state")
        // A second chat-list scope (e.g. another folder page) must reuse the exact same stableVersion.
        let otherFolder = RGChatListAdPreview(context: context, queue: .mainQueue())
        let otherCleaned = apply(original, using: otherFolder)
        precondition(otherCleaned.list.items[0].messages[0].message.stableVersion == body.stableVersion, "cross-scope partial filter churned stableVersion")
        // A delayed projection may change content, but must never replay initial loading/scroll.
        var updates: [ChatListNodeViewUpdate] = []
        let originalCopy = ChatListNodeViewUpdate(list: original.list, type: .Initial, scrollPosition: 19)
        let chain = (Signal<ChatListNodeViewUpdate, NoError>.single(original)
            |> then(.single(originalCopy)) |> then(.single(cleaned)) |> rgChatListPreviewUpdates()).start(next: { updates.append($0) })
        precondition(updates.count == 2 && updates[0].type == .Initial && updates[0].scrollPosition == 19)
        precondition(updates[1].type == .Generic && updates[1].scrollPosition == nil)
        chain.dispose()
        // Cross-update deduplication suppresses identical generic updates while preserving UpdateVisible.
        var deduped: [ChatListNodeViewUpdate] = []
        let genericCleaned = ChatListNodeViewUpdate(list: cleaned.list, type: .Generic, scrollPosition: nil)
        let visibleCleaned = ChatListNodeViewUpdate(list: cleaned.list, type: .UpdateVisible, scrollPosition: nil)
        let dedupChain = (Signal<ChatListNodeViewUpdate, NoError>.single(cleaned)
            |> then(.single(genericCleaned)) |> then(.single(visibleCleaned)) |> rgDeduplicateChatListUpdates()).start(next: { deduped.append($0) })
        precondition(deduped.count == 2 && deduped[0].type == .Initial && deduped[1].type == .UpdateVisible, "cross-update deduplication dropped UpdateVisible or failed to suppress generic duplicate")
        dedupChain.dispose()
        let loading = RGChatListLoadingState()
        func emptyView(loading: Bool) -> ChatListNodeViewUpdate {
            ChatListNodeViewUpdate(list: EngineChatList(items: [], groupItems: [], additionalItems: [], hasEarlier: false, hasLater: false, isLoading: loading), type: .Initial, scrollPosition: nil)
        }
        _ = loading.apply(to: original, filter: 1)
        let retained = loading.apply(to: emptyView(loading: true), filter: 1)
        precondition(retained.list.items == original.list.items && retained.type == .Generic && retained.scrollPosition == nil, "transient load blanked home rows")
        precondition(loading.apply(to: emptyView(loading: false), filter: 1).list.items.isEmpty, "genuinely empty list retained stale chats")
        _ = loading.apply(to: original, filter: 1)
        precondition(loading.apply(to: emptyView(loading: true), filter: 2).list.items.isEmpty, "another folder exposed previous chats")
        let pure = message(10, ad, image: true), normal = message(8, "正常消息", image: true)
        context.engine.messages.history[normal.id.peerId] = [EngineMessage(message(11, "未来消息")), EngineMessage(pure), EngineMessage(normal)]
        let fallback = apply(update([item([pure])]))
        precondition(fallback.list.items[0].messages.map(\.id) == [normal.id] && fallback.list.items[0].index == 777)
        let queries = context.engine.messages.queries.count
        _ = apply(update([item([pure])]))
        precondition(context.engine.messages.queries.count == queries, "stable list repeats history lookup")
        let edited = message(10, "编辑为正常内容", image: true, version: 2)
        precondition(apply(update([item([edited])])).list.items[0].messages[0].message.text == edited.text)
        let noHistory = message(12, ad, peer: 101, image: true)
        precondition(apply(update([item([noHistory])])).list.items[0].messages.isEmpty, "pure ad leaks image or notice")
        let topic = EngineChatList.Item(id: .forum(7), index: 901, messages: [EngineMessage(pure)], METADATA_ARGS)
        let surfaces = ChatListNodeViewUpdate(list: EngineChatList(items: [topic], groupItems: [EngineChatList.GroupItem(id: 1, topMessage: EngineMessage(pure), items: [8], unreadCount: 99)], additionalItems: [EngineChatList.AdditionalItem(item: item([pure]), promoInfo: 42)], hasEarlier: false, hasLater: true, isLoading: false), type: .UpdateVisible, scrollPosition: nil)
        let projectedSurfaces = apply(surfaces)
        precondition(projectedSurfaces.list.items[0].messages.isEmpty, "topic preview kept a pure ad")
        precondition(projectedSurfaces.list.items[0].index == 901 && projectedSurfaces.list.hasLater)
        precondition(projectedSurfaces.list.groupItems[0].topMessage == nil && projectedSurfaces.list.groupItems[0].unreadCount == 99)
        precondition(projectedSurfaces.list.additionalItems[0].promoInfo == 42 && projectedSurfaces.list.additionalItems[0].item.messages.map(\.id) == [normal.id])
        RGSimpleSettings.shared.adFiltering = false
        precondition(apply(update([item([pure])])).list.items[0].messages[0].message === pure)
        RGSimpleSettings.shared.adFiltering = nil
        let caption = message(30, ad, image: true, album: 55), photo = message(31, "", image: true, album: 55)
        let separate = message(29, "", image: true)
        context.engine.messages.history[photo.id.peerId] = [EngineMessage(photo), EngineMessage(caption), EngineMessage(separate)]
        precondition(apply(update([item([photo])])).list.items[0].messages.map(\.id) == [separate.id], "advertising album picture survived")
        let otherCaption = message(32, "正常相册说明", image: true, album: 55)
        var ready = false
        session.prepare([caption, photo, otherCaption], accountPeerId: account) { DispatchQueue.main.async { ready = true } }
        spin { ready }
        precondition(!session.hiddenMessageIds(in: [caption, photo, otherCaption], accountPeerId: account).contains(photo.id), "mixed album lost normal pictures")
        ready = false
        session.perform(changes: true, { store in
            var sample = try rgAdSampleDraft(photo, store: store); sample.mediaLabel = .normal; try store.save(sample)
        }) { _ in ready = true }; spin { ready }
        ready = false
        session.prepare([caption, photo], accountPeerId: account) { DispatchQueue.main.async { ready = true } }; spin { ready }
        precondition(!session.hiddenMessageIds(in: [caption, photo], accountPeerId: account).contains(photo.id), "reviewed normal media overridden")
        let otherPhoto = message(33, "", image: true, album: 55)
        ready = false
        session.prepare([caption, otherPhoto], accountPeerId: account) { DispatchQueue.main.async { ready = true } }; spin { ready }
        precondition(session.hiddenMessageIds(in: [caption, otherPhoto], accountPeerId: account).contains(otherPhoto.id), "another image inherited a normal media review")
        let markedPhoto = message(34, "", image: true), unrelatedPhoto = message(35, "", image: true)
        ready = false
        session.perform(changes: true, { store in
            var sample = try rgAdSampleDraft(markedPhoto, store: store); sample.mediaLabel = .ad; try store.save(sample)
        }) { _ in ready = true }; spin { ready }
        ready = false
        session.prepare([markedPhoto, unrelatedPhoto], accountPeerId: account) { DispatchQueue.main.async { ready = true } }; spin { ready }
        precondition(session.shouldHide(markedPhoto, accountPeerId: account))
        precondition(!session.shouldHide(unrelatedPhoto, accountPeerId: account), "media-only review hid an unrelated image")
        // Two list nodes must not cancel each other's worker batches.
        let second = RGChatListAdPreview(context: context, queue: .mainQueue())
        var firstDone = false, secondDone = false
        let a = helper.apply(to: update([item([mixed])])).start(completed: { firstDone = true })
        let b = second.apply(to: update([item([noHistory])])).start(completed: { secondDone = true })
        spin { firstDone && secondDone }; a.dispose(); b.dispose()
        // More than a transaction's 16 peers must complete without further notifications.
        let many = (200..<234).map { item([message(40, ad, peer: Int64($0), image: true)]) }
        precondition(apply(update(many)).list.items.allSatisfy { $0.messages.isEmpty })
        // Older fallback candidates are classified progressively, never exposed unprepared.
        let longAds = (90...110).reversed().map { message(Int32($0), ad, peer: 700, image: true) }
        let deepNormal = message(80, "更早的正常消息", peer: 700)
        context.engine.messages.history[deepNormal.id.peerId] = (longAds + [deepNormal]).map(EngineMessage.init)
        var deepDone = false, deepResult: ChatListNodeViewUpdate?
        let deep = helper.apply(to: update([item([longAds[0]])])).start(next: { value in
            for message in value.list.items[0].messages where message.id != longAds[0].id {
                precondition(message.id == deepNormal.id, "unprepared older advertisement flashed in preview")
            }
            deepResult = value
        }, completed: { deepDone = true })
        spin { deepDone }; deep.dispose()
        precondition(deepResult!.list.items[0].messages.map(\.id) == [deepNormal.id])
        // A temporarily unavailable model must not certify an older unknown preview as normal.
        let retryTop = message(120, ad, peer: 800), retryNormal = message(119, "模型恢复后展示的正常消息", peer: 800)
        context.engine.messages.history[retryNormal.id.peerId] = [retryTop, retryNormal].map(EngineMessage.init)
        RGAdSemanticClassifier.shared.available = false
        let waiting = apply(update([item([retryTop])]))
        precondition(waiting.list.items.count == 1 && waiting.list.items[0].messages.isEmpty)
        RGAdSemanticClassifier.shared.available = true
        precondition(apply(update([item([retryTop])])).list.items[0].messages.map(\.id) == [retryNormal.id], "incomplete model work was permanently cached")
        context.engine.messages.delayed = true
        var completedCancelled = false
        let cancelled = helper.apply(to: update([item([message(50, ad, peer: 500)])])).start(completed: { completedCancelled = true })
        cancelled.dispose()
        _ = apply(update([item([edited])]))
        RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        precondition(!completedCancelled, "disposed preview delivered a late completion")
        // A history lookup can finish after a row has received a new message. Its stale
        // callback must not replace that row's cache or cancel the replacement's inference.
        let staleAd = message(70, ad, peer: 750), staleNormal = message(69, "旧的正常消息", peer: 750)
        context.engine.messages.history[staleAd.id.peerId] = [staleAd, staleNormal].map(EngineMessage.init)
        ready = false
        session.prepare([staleAd], accountPeerId: account) { DispatchQueue.main.async { ready = true } }
        spin { ready }
        let oldQueries = context.engine.messages.queries.count
        var staleEmissions = 0
        let stale = helper.apply(to: update([item([staleAd])])).start(next: { _ in staleEmissions += 1 })
        spin { context.engine.messages.queries.count > oldQueries }
        stale.dispose()
        let emissionsAtCancellation = staleEmissions
        let replacementAd = message(72, ad, peer: 750), replacementNormal = message(71, "新的正常消息", peer: 750)
        context.engine.messages.history[staleAd.id.peerId] = [replacementAd, replacementNormal].map(EngineMessage.init)
        precondition(apply(update([item([replacementAd])])).list.items[0].messages.map(\.id) == [replacementNormal.id])
        RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        precondition(staleEmissions == emissionsAtCancellation, "cancelled history delivered a stale row")
        precondition(apply(update([item([replacementAd])])).list.items[0].messages.map(\.id) == [replacementNormal.id], "stale history replaced current fallback")
        // Ordinary cloud groups are eligible; private/outgoing messages remain unchanged.
        let group = message(60, ad, peer: 601); group.peers[group.id.peerId] = TelegramGroup()
        precondition(apply(update([item([group])])).list.items[0].messages.isEmpty)
        let direct = message(61, ad); direct.peers[direct.id.peerId] = Peer()
        precondition(apply(update([item([direct])])).list.items[0].messages[0].message === direct)
        let outgoing = message(62, ad); outgoing.incoming = false
        precondition(apply(update([item([outgoing])])).list.items[0].messages[0].message === outgoing)
        print("Chat list checks passed: original preservation, mixed captions/entities/media, pure-ad fallback, no-history blank, edits, settings, album inheritance and veto, two concurrent lists, progressive batches, cancellation, group eligibility and unchanged metadata.")
    }
}
enum ChecksHelper { static var value: RGChatListAdPreview? }
final class LatencyCounter {
    private let lock = NSLock(); private var value = 0
    var count: Int { lock.lock(); defer { lock.unlock() }; return value }
    func increment() { lock.lock(); value += 1; lock.unlock() }
}
'''.replace('METADATA_ARGS',args)
helper = (root/'submodules/ChatListUI/Sources/Node/RGChatListAdPreview.swift').read_text()
helper += '\n' + (root/'submodules/ChatListUI/Sources/Node/RGChatListPreviewUpdates.swift').read_text()
helper = '\n'.join(x for x in helper.splitlines() if not x.startswith('import '))
with tempfile.TemporaryDirectory(prefix='regram-chat-list-') as directory:
    path = Path(directory); swift = path/'Checks.swift'
    swift.write_text(adapters+'\n'+extras+'\n'+bridge['bridge']+'\n'+helper+'\n'+checks)
    model = path/'SemanticAvailability.swift'
    contract = (root/'Reza/RGAdFilter/Sources/AdSemanticClassifier.swift').read_text().split('/// A bundled, trained transformer.')[0]
    model.write_text(contract + '''
final class RGAdSemanticClassifier {
    static let shared = RGAdSemanticClassifier()
    private let lock = NSLock()
    private var ready = true
    private var callback: ((RGAdInput) -> Void)?
    var beforePrediction: ((RGAdInput) -> Void)? {
        get { lock.lock(); defer { lock.unlock() }; return callback }
        set { lock.lock(); callback = newValue; lock.unlock() }
    }
    var available: Bool {
        get { lock.lock(); defer { lock.unlock() }; return ready }
        set { lock.lock(); ready = newValue; lock.unlock() }
    }
    func predict(_ input: RGAdInput) -> RGAdSemanticResult {
        beforePrediction?(input)
        return RGAdSemanticResult(completed: available)
    }
}
''')
    sources = [p for p in (root/'Reza/RGAdFilter/Sources').glob('*.swift') if p.name != 'AdSemanticClassifier.swift'] + [model] + list((root/'submodules/SSignalKit/SwiftSignalKit/Source').glob('*.swift'))
    subprocess.run(['xcrun','swiftc','-swift-version','5','-parse-as-library',*map(str,sources),str(swift),'-o',str(path/'checks')],check=True)
    subprocess.run([str(path/'checks')],check=True,timeout=60)
