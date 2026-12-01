#!/usr/bin/env python3
"""Exercise production filtered-mention selection/navigation with account-free Postbox adapters."""
from pathlib import Path
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[3]
tests = Path(__file__).with_name('FilteredMentionTests.swift')
lookup_path = ROOT / 'submodules/TelegramCore/Sources/TelegramEngine/Messages/NextUnseenMessage.swift'
engine_path = ROOT / 'submodules/TelegramCore/Sources/TelegramEngine/Messages/TelegramEngineMessages.swift'
lookup = lookup_path.read_text()
lookup = lookup[lookup.index('public enum EarliestUnseenPersonalMentionMessageResult'):lookup.index('/// The chat screen\'s button counts:')]
engine = engine_path.read_text()
engine = engine[engine.index('        public func earliestUnseenPersonalMentionMessage('):engine.index('        public func earliestUnseenPersonalReactionMessage(')]
policy = (ROOT / 'Reza/RGChatHistoryProcessing/Sources/RGFilteredMentions.swift').read_text()
for module in ['Postbox', 'SwiftSignalKit', 'TelegramCore']:
    policy = policy.replace('import ' + module + '\n', '')

adapters = r'''
import Foundation

public enum NoError: Error {}
public struct Signal<Value, Failure: Error> {
    let values: () -> [Value]
    public static func single(_ value: Value) -> Self { Self(values: { [value] }) }
    public static func complete() -> Self { Self(values: { [] }) }
    @discardableResult func start() -> Int { _ = values(); return 0 }
}
infix operator |> : AdditionPrecedence
func |> <A, B>(value: A, transform: (A) -> B) -> B { transform(value) }
func map<A, B, E>(_ transform: @escaping (A) -> B) -> (Signal<A, E>) -> Signal<B, E> {
    { input in Signal(values: { input.values().map(transform) }) }
}
func mapToSignal<A, B, E>(_ transform: @escaping (A) -> Signal<B, E>) -> (Signal<A, E>) -> Signal<B, E> {
    { input in Signal(values: { input.values().flatMap { transform($0).values() } }) }
}
func then<A, E>(_ next: Signal<A, E>) -> (Signal<A, E>) -> Signal<A, E> {
    { input in Signal(values: { input.values() + next.values() }) }
}
func take<A, E>(_ count: Int) -> (Signal<A, E>) -> Signal<A, E> {
    { input in Signal(values: { Array(input.values().prefix(count)) }) }
}
func ignoreValues<A, E>(_ input: Signal<A, E>) -> Signal<Never, E> {
    Signal(values: { _ = input.values(); return [] })
}
func distinctUntilChanged<A: Equatable, E>(_ input: Signal<A, E>) -> Signal<A, E> {
    Signal(values: {
        var result: [A] = []
        for value in input.values() where result.last != value { result.append(value) }
        return result
    })
}

public struct PeerId: Hashable { public let namespace: Int32; public let value: Int64 }
public struct MessageId: Hashable {
    public typealias Id = Int32
    public let peerId: PeerId; public let namespace: Int32; public let id: Int32
}
public struct MessageIndex: Comparable {
    public let id: MessageId; public let timestamp: Int32
    public static func < (lhs: Self, rhs: Self) -> Bool {
        lhs.timestamp == rhs.timestamp ? lhs.id.id < rhs.id.id : lhs.timestamp < rhs.timestamp
    }
}
public struct MessageFlags: OptionSet {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }
    public static let IsIncomingMask = Self(rawValue: 1)
}
public struct MessageTags: OptionSet {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }
    public static let unseenPersonalMessage = Self(rawValue: 1)
}
public struct ConsumablePersonalMentionMessageAttribute { let consumed: Bool; let pending: Bool }
public struct Message {
    public let id: MessageId; public let threadId: Int64?; public let timestamp: Int32
    public let flags: MessageFlags; public let tags: MessageTags; public var attributes: [Any]
    public let text: String
    public var index: MessageIndex { MessageIndex(id: id, timestamp: timestamp) }
}
public enum Namespaces {
    public enum Message { public static let Cloud: Int32 = 0; public static let Local: Int32 = 1 }
    public enum Peer { public static let CloudChannel: Int32 = 2; public static let CloudGroup: Int32 = 1 }
}

public enum MessageCounterKind: Hashable { case mention, reaction, pollVote }
public struct MessageCounterKey: Hashable, CustomStringConvertible {
    public let peerId: PeerId; public let threadId: Int64?; public let kind: MessageCounterKind
    public var description: String { "\(peerId):\(threadId ?? 0):\(kind)" }
}
public struct MessageCounterStats { public let count: Int32; public let lowest: MessageId.Id? }

final class Network {}
final class AccountStateManager {
    var usesLeanSyncCore = false
    func fillMessageCounter(key: MessageCounterKey, range: ClosedRange<MessageId.Id>) -> Signal<Void, NoError> { .complete() }
}
enum Logger {
    struct Shared { func log(_ tag: String, _ message: String) {} }
    static let shared = Shared()
}

final class Transaction {
    var messages: [MessageId: Message] = [:]
    var holesByKey: [MessageCounterKey: [ClosedRange<MessageId.Id>]] = [:]
    var versionByKey: [MessageCounterKey: Int32] = [:]
    var fillClearsHoles = true
    var fillCount = 0
    var ignoredLookups: [[MessageId.Id]] = []

    func getMessage(_ id: MessageId) -> Message? { messages[id] }
    func getMessageCounterStats(_ key: MessageCounterKey) -> MessageCounterStats? {
        let ids = members(for: key)
        let holes = holesByKey[key] ?? []
        if ids.isEmpty && holes.isEmpty { return nil }
        return MessageCounterStats(count: Int32(ids.count + holes.count), lowest: ids.first)
    }
    func getMessageCounterHoles(_ key: MessageCounterKey) -> [ClosedRange<MessageId.Id>] {
        holesByKey[key] ?? []
    }
    func getMessageCounterVersion(_ key: MessageCounterKey) -> Int32? {
        versionByKey[key]
    }
    func getMessageCounterMembers(_ key: MessageCounterKey, from: MessageId.Id, limit: Int) -> [MessageId.Id] {
        let ids = members(for: key).filter { $0 >= from }
        let slice = limit > 0 ? Array(ids.prefix(limit)) : ids
        ignoredLookups.append(slice)
        return slice
    }
    private func members(for key: MessageCounterKey) -> [MessageId.Id] {
        messages.values.filter {
            $0.id.peerId == key.peerId && $0.id.namespace == Namespaces.Message.Cloud && (key.threadId == nil || $0.threadId == key.threadId) && $0.tags.contains(.unseenPersonalMessage)
        }.map(\.id.id).sorted()
    }
}

func serverMessageCounterKinds(transaction: Transaction, peerId: PeerId, threadId: Int64?) -> [MessageCounterKind] {
    [.mention, .reaction, .pollVote]
}

func fillMessageCounterHole(postbox: Postbox, network: Network, accountPeerId: PeerId, key: MessageCounterKey) -> Signal<Never, NoError> {
    Signal(values: {
        postbox.storage.fillCount += 1
        if postbox.storage.fillClearsHoles {
            postbox.storage.holesByKey[key] = []
            postbox.storage.versionByKey[key] = (postbox.storage.versionByKey[key] ?? 0) + 1
        }
        return []
    })
}
func clearPeerUnseenPersonalMessagesInteractively(account: Account, peerId: PeerId, threadId: Int64?) -> Signal<Never, NoError> {
    Signal(values: { [] })
}

public final class Postbox {
    let storage = Transaction()
    func transaction<T>(_ action: @escaping (Transaction) -> T) -> Signal<T, NoError> {
        Signal(values: { [action(self.storage)] })
    }
}
public final class Account {
    public let peerId = PeerId(namespace: 0, value: 1)
    public let postbox = Postbox()
    let network = Network()
    let stateManager = AccountStateManager()
    public lazy var viewTracker = AccountViewTracker(account: self)
}
public final class AccountViewTracker {
    unowned let account: Account
    var acknowledged = Set<MessageId>()
    init(account: Account) { self.account = account }
    public func updateMarkMentionsSeenForMessageIds(messageIds: Set<MessageId>) {
        for id in messageIds {
            guard var message = account.postbox.storage.messages[id] else { continue }
            acknowledged.insert(id)
            message.attributes = message.attributes.map { attribute in
                if let mention = attribute as? ConsumablePersonalMentionMessageAttribute {
                    return ConsumablePersonalMentionMessageAttribute(consumed: mention.consumed, pending: true)
                }
                return attribute
            }
            // Keep the unread tag, as production does while its RPC is still pending/offline.
            account.postbox.storage.messages[id] = message
        }
    }
}
public final class TelegramEngine {
    public final class Messages {
        let account: Account
        init(account: Account) { self.account = account }
        ENGINE_METHOD
    }
    public let messages: Messages
    public init(account: Account) { self.messages = Messages(account: account) }
}
'''.replace('ENGINE_METHOD', engine)

with tempfile.TemporaryDirectory(prefix='regram-filtered-mentions-') as directory:
    work = Path(directory)
    source = work / 'ProductionFilteredMentions.swift'
    source.write_text(adapters + '\n' + lookup + '\n' + policy)
    binary = work / 'checks'
    subprocess.run(['xcrun', 'swiftc', '-swift-version', '5', '-warnings-as-errors', str(source), str(tests), '-o', str(binary)], cwd=ROOT, check=True)
    subprocess.run([str(binary)], cwd=ROOT, check=True, timeout=30)
