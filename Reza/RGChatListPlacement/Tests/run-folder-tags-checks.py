#!/usr/bin/env python3
"""Exercise production folder persistence, All Chats ordering, live pushes, and remote merges without an account."""
from pathlib import Path
import argparse
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[3]
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('--baseline', action='store_true')
args = parser.parse_args()
path = 'submodules/TelegramCore/Sources/TelegramEngine/Peers/ChatListFiltering.swift'
source = subprocess.check_output(['git', 'show', '85edf2a613:'+path], cwd=ROOT, text=True) if args.baseline else (ROOT/path).read_text()
start = source.index('struct ChatListFiltersState:')
end = source.index('\nfunc _internal_generateNewChatListFilterId', start)
production = source[start:end]

if not args.baseline:
    order_helper = (ROOT / 'Reza/RGChatListPlacement/Sources/RGChatListFilterOrder.swift').read_text()
    order_helper = '\n'.join(line for line in order_helper.splitlines() if not line.startswith('import '))
    production += '\n' + order_helper + '\n'

sync_start = source.index('func synchronizeChatListFilters')
merge_start = source.index('                        let currentFilters = state.filters', sync_start)
merge_end = source.index('                        return state', merge_start)
# The unchanged-locally branch of the sync merges the server's folders onto what is stored now.
production += (
    '\nfunc applyRemote(_ state: inout ChatListFiltersState, _ remoteFilters: [ChatListFilter], _ remoteTagsEnabled: Bool, isKnownRealPremium: Bool = false) {\n'
    ' let settings = state\n'
    ' let localFilters = state.filters\n'
    + source[merge_start:merge_end]
    + ' state.normalize()\n}\n'
)

if not args.baseline:
    # Extract the exact three-way merge + server order calculation from synchronizeChatListFilters.
    three_way_start = source.index('            let effectiveLocalFilters =', sync_start)
    three_way_end = source.index('            let mergedFilterIds = mergedFilters.map { $0.id }', three_way_start)
    three_way_end = source.index('\n', three_way_end) + 1
    three_way_body = source[three_way_start:three_way_end]
    production += (
        '\nstruct SyncSimulationResult {\n'
        ' var foldersMatchBase: Bool\n'
        ' var uploadedOrder: [Int32]?\n'
        ' var mergedFilters: [ChatListFilter]\n'
        ' var reorderedLocally: Bool\n'
        '}\n'
        'func simulateSync(\n'
        ' _ state: inout ChatListFiltersState,\n'
        ' remoteFilters: [ChatListFilter],\n'
        ' remoteTagsEnabled: Bool,\n'
        ' isKnownNonPremium: Bool,\n'
        ' isKnownRealPremium: Bool,\n'
        ' isPull: Bool,\n'
        ' reorderSucceeds: Bool = true,\n'
        ' duringFlightEdit: ((inout ChatListFiltersState) -> Void)? = nil,\n'
        ' afterStoreAtAnswerEdit: ((inout ChatListFiltersState) -> Void)? = nil\n'
        ') -> SyncSimulationResult {\n'
        ' let settings = state\n'
        ' let ignoreLocalTagColorDiff = !settings.localTagColors.isEmpty && (isKnownNonPremium || isPull)\n'
        ' let ignoreLocalAllChatsOrder = settings.localAllChatsIndex != nil && (isKnownNonPremium || (!isKnownRealPremium && isPull))\n'
        ' let localOnlyDisplayTags = settings.localDisplayTags != nil && isKnownNonPremium\n'
        ' let needsBrokenTagColorRecovery = isPull && settings.rgFilterSyncVersion < 1 && (!settings.localTagColors.isEmpty || settings.localDisplayTags != nil)\n'
        ' let localFilters = settings.filters\n'
        ' let locallyKnownRemoteFilters = settings.remoteFilters ?? []\n'
        ' let localDisplayTags = settings.displayTags\n'
        ' let locallyKnownRemoteDisplayTags = settings.remoteDisplayTags ?? false\n'
        ' duringFlightEdit?(&state)\n'
        ' let foldersMatchBase = needsBrokenTagColorRecovery || settings.filtersMatchForSync(\n'
        '  localFilters, locallyKnownRemoteFilters,\n'
        '  ignoreLocalTagColor: ignoreLocalTagColorDiff,\n'
        '  ignoreLocalAllChatsOrder: ignoreLocalAllChatsOrder\n'
        ' )\n'
        ' let displayTagsMatchBase = needsBrokenTagColorRecovery || localOnlyDisplayTags || (localDisplayTags == locallyKnownRemoteDisplayTags)\n'
        ' if foldersMatchBase && displayTagsMatchBase {\n'
        '  let currentFilters = state.filters\n'
        '  let serverFilters = remoteFilters.map { remoteFilter in remoteFilter.withLocalOnlyPeers(from: currentFilters.first(where: { $0.id == remoteFilter.id })) }\n'
        '  let nextFilters = chatListFiltersMergedOntoCurrent(current: currentFilters, read: localFilters, merged: serverFilters)\n'
        '  if isKnownRealPremium && state.localAllChatsIndex == settings.localAllChatsIndex {\n'
        '   state.localAllChatsIndex = nil\n'
        '  } else {\n'
        '   state.adjustLocalAllChatsPosition(from: currentFilters, to: nextFilters)\n'
        '  }\n'
        '  state.filters = nextFilters\n'
        '  state.restoreLocalTagColors()\n'
        '  state.restoreLocalAllChatsPosition()\n'
        '  state.remoteFilters = serverFilters\n'
        '  state.displayTags = state.localDisplayTags ?? remoteTagsEnabled\n'
        '  state.remoteDisplayTags = remoteTagsEnabled\n'
        '  state.rgFilterSyncVersion = 1\n'
        '  state.normalize()\n'
        '  return SyncSimulationResult(foldersMatchBase: true, uploadedOrder: nil, mergedFilters: serverFilters, reorderedLocally: false)\n'
        ' }\n'
        + three_way_body +
        ' let reorderNeeded = mergedFilterIds != remoteFilterIds\n'
        ' let reorderCompleted = !reorderNeeded || reorderSucceeds\n'
        ' var expectedLocalAllChatsIndex = settings.localAllChatsIndex\n'
        ' // storeAtAnswer\n'
        ' do {\n'
        '  let currentFilters = state.filters\n'
        '  let nextFilters = chatListFiltersMergedOntoCurrent(current: currentFilters, read: localFilters, merged: mergedFilters)\n'
        '  let unchangedLocalAllChats = state.localAllChatsIndex == settings.localAllChatsIndex\n'
        '  if isKnownRealPremium && (!reorderedLocally || !reorderNeeded) && unchangedLocalAllChats {\n'
        '   state.localAllChatsIndex = nil\n'
        '  } else {\n'
        '   state.adjustLocalAllChatsPosition(from: currentFilters, to: nextFilters)\n'
        '  }\n'
        '  state.filters = nextFilters\n'
        '  state.normalizeLocalAllChatsPosition()\n'
        '  if unchangedLocalAllChats {\n'
        '   expectedLocalAllChatsIndex = state.localAllChatsIndex\n'
        '  }\n'
        '  state.normalize()\n'
        ' }\n'
        ' afterStoreAtAnswerEdit?(&state)\n'
        ' // final transaction\n'
        ' do {\n'
        '  let currentFilters = state.filters\n'
        '  let nextFilters = chatListFiltersMergedOntoCurrent(current: currentFilters, read: localFilters, merged: mergedFilters)\n'
        '  if isKnownRealPremium && reorderCompleted && state.localAllChatsIndex == expectedLocalAllChatsIndex {\n'
        '   state.localAllChatsIndex = nil\n'
        '  } else {\n'
        '   state.adjustLocalAllChatsPosition(from: currentFilters, to: nextFilters)\n'
        '  }\n'
        '  state.filters = nextFilters\n'
        '  state.restoreLocalTagColors()\n'
        '  state.restoreLocalAllChatsPosition()\n'
        '  let mergedFiltersForRemoteBase = isKnownNonPremium ? mergedFilters.map { $0.rgWithoutColor() } : mergedFilters\n'
        '  state.remoteFilters = chatListFiltersKnownToServer(\n'
        '   remoteFilters: remoteFilters,\n'
        '   mergedFilters: mergedFiltersForRemoteBase,\n'
        '   deletedIds: Set(remoteFilters.map(\\.id)).subtracting(Set(mergedFilterIds)),\n'
        '   succeededDeletions: Set(remoteFilters.map(\\.id)).subtracting(Set(mergedFilterIds)),\n'
        '   updatedIds: Set(),\n'
        '   succeededUpdates: Set(),\n'
        '   reordered: reorderCompleted\n'
        '  )\n'
        '  state.rgFilterSyncVersion = 1\n'
        '  state.normalize()\n'
        ' }\n'
        ' return SyncSimulationResult(foldersMatchBase: false, uploadedOrder: reorderNeeded ? mergedFilterIds : nil, mergedFilters: mergedFilters, reorderedLocally: reorderedLocally)\n'
        '}\n'
    )

    # Extract live order push & deletion push logic from StateReplay+ChatList.swift.
    replay_source = (ROOT / 'submodules/TelegramCore/Sources/State/Sync/StateReplay+ChatList.swift').read_text()
    order_push_start = replay_source.index('                if Set(state.filters.map { $0.id }) == Set(order) {')
    order_push_end = replay_source.index('                return state', order_push_start)
    production += (
        '\nfunc applyPushedOrder(_ state: inout ChatListFiltersState, order: [Int32], isKnownNonPremium: Bool, isKnownRealPremium: Bool) -> Bool {\n'
        ' var syncChatListFilters = false\n'
        + replay_source[order_push_start:order_push_end]
        + ' state.normalize()\n'
        ' return syncChatListFilters\n'
        '}\n'
        'func applyPushedDeletion(_ state: inout ChatListFiltersState, id: Int32) {\n'
        ' if let index = state.filters.firstIndex(where: { $0.id == id }) {\n'
        '  let previousFilters = state.filters\n'
        '  state.filters.remove(at: index)\n'
        '  state.adjustLocalAllChatsPosition(from: previousFilters, to: state.filters)\n'
        '  if var base = state.remoteFilters, let baseIndex = base.firstIndex(where: { $0.id == id }) {\n'
        '   base.remove(at: baseIndex)\n'
        '   state.remoteFilters = base\n'
        '  }\n'
        '  state.normalize()\n'
        ' }\n'
        '}\n'
    )

    # Extract production selectTab resolution from both legacy ChatListController and ChatListV2ScreenFolders (Issue #74).
    legacy_controller_source = (ROOT / 'submodules/ChatListUI/Sources/ChatListController.swift').read_text()
    legacy_select_start = legacy_controller_source.index('    func selectTab(id: ChatListFilterTabEntryId, switchToChatsIfNeeded: Bool = true) {')
    legacy_body_start = legacy_controller_source.index('            // MARK: Regram — preserve explicit `.all` selection', legacy_select_start)
    legacy_body_end = legacy_controller_source.index('        })\n    }', legacy_body_start)
    legacy_select_body = legacy_controller_source[legacy_body_start:legacy_body_end]

    v2_folders_source = (ROOT / 'submodules/TelegramUI/Components/ChatList/ChatListV2Screen/Sources/ChatListV2ScreenFolders.swift').read_text()
    v2_select_start = v2_folders_source.index('    func selectTab(id: ChatListFilterTabEntryId, switchToChatsIfNeeded: Bool = true) {')
    v2_body_start = v2_folders_source.index('        // MARK: Regram — share tab-selection resolution', v2_select_start)
    v2_body_end = v2_folders_source.index('\n    }', v2_body_start)
    v2_select_body = v2_folders_source[v2_body_start:v2_body_end]

    production += (
        '\nenum ChatListFilterTabEntryId: Hashable {\n'
        ' case all\n'
        ' case filter(Int32)\n'
        '}\n'
        'enum ChatListContainerNodeFilter: Equatable {\n'
        ' case all\n'
        ' case filter(ChatListFilter)\n'
        ' var id: ChatListFilterTabEntryId { switch self { case .all: return .all; case let .filter(f): return .filter(f.id) } }\n'
        ' var filter: ChatListFilter? { switch self { case .all: return nil; case let .filter(f): return f } }\n'
        '}\n'
        'enum ChatListV2FolderId: Hashable {\n'
        ' case all\n'
        ' case filter(Int32)\n'
        ' init(_ id: ChatListFilterTabEntryId) { switch id { case .all: self = .all; case let .filter(v): self = .filter(v) } }\n'
        ' var filterId: Int32? { if case let .filter(v) = self { return v }; return nil }\n'
        '}\n'
        'final class LegacyMainContainerStub {\n'
        ' var rgVisibleFilters: [ChatListContainerNodeFilter]\n'
        ' var currentItemFilter: ChatListFilterTabEntryId\n'
        ' var switchedTo: [ChatListFilterTabEntryId] = []\n'
        ' init(visible: [ChatListContainerNodeFilter], current: ChatListFilterTabEntryId) {\n'
        '  self.rgVisibleFilters = visible\n'
        '  self.currentItemFilter = current\n'
        ' }\n'
        ' func switchToFilter(id: ChatListFilterTabEntryId) {\n'
        '  self.switchedTo.append(id)\n'
        '  self.currentItemFilter = id\n'
        ' }\n'
        '}\n'
        'final class LegacyDisplayNodeStub {\n'
        ' let mainContainerNode: LegacyMainContainerStub\n'
        ' var inlineStackContainerNode: Int?\n'
        ' init(mainContainerNode: LegacyMainContainerStub, hasInline: Bool) {\n'
        '  self.mainContainerNode = mainContainerNode\n'
        '  self.inlineStackContainerNode = hasInline ? 1 : nil\n'
        ' }\n'
        '}\n'
        'final class LegacySelectTabHost {\n'
        ' let chatListDisplayNode: LegacyDisplayNodeStub\n'
        ' var scrollToTopCount = 0\n'
        ' var inlineDismissCount = 0\n'
        ' var scrollToTop: (() -> Void)?\n'
        ' init(visible: [ChatListContainerNodeFilter], current: ChatListFilterTabEntryId, hasInline: Bool = false) {\n'
        '  self.chatListDisplayNode = LegacyDisplayNodeStub(mainContainerNode: LegacyMainContainerStub(visible: visible, current: current), hasInline: hasInline)\n'
        '  self.scrollToTop = { [weak self] in self?.scrollToTopCount += 1 }\n'
        ' }\n'
        ' func setInlineChatList(location: Int?) {\n'
        '  if location == nil {\n'
        '   self.chatListDisplayNode.inlineStackContainerNode = nil\n'
        '   self.inlineDismissCount += 1\n'
        '  }\n'
        ' }\n'
        ' func runSelectTab(id: ChatListFilterTabEntryId, filters: [ChatListFilter]) {\n'
        '  let strongSelf = self\n'
        + legacy_select_body +
        ' }\n'
        '}\n'
        'struct V2FoldersStub {\n'
        ' let order: [ChatListV2FolderId]\n'
        ' let filters: [Int32: ChatListFilter]\n'
        '}\n'
        'final class V2SharedStub {\n'
        ' var folders: V2FoldersStub?\n'
        ' var selectedFolder: ChatListV2FolderId\n'
        ' var switchedTo: [ChatListV2FolderId] = []\n'
        ' var scrollToTopCount = 0\n'
        ' var switchToFolder: ((ChatListV2FolderId, (() -> Void)?) -> Void)?\n'
        ' init(folders: V2FoldersStub?, selected: ChatListV2FolderId) {\n'
        '  self.folders = folders\n'
        '  self.selectedFolder = selected\n'
        '  self.switchToFolder = { [weak self] id, completion in\n'
        '   guard let self else { completion?(); return }\n'
        '   if id == self.selectedFolder {\n'
        '    self.scrollToTopCount += 1\n'
        '   } else {\n'
        '    self.switchedTo.append(id)\n'
        '    self.selectedFolder = id\n'
        '   }\n'
        '   completion?()\n'
        '  }\n'
        ' }\n'
        '}\n'
        'final class V2SelectTabHost {\n'
        ' let shared: V2SharedStub\n'
        ' init(folders: V2FoldersStub?, selected: ChatListV2FolderId) {\n'
        '  self.shared = V2SharedStub(folders: folders, selected: selected)\n'
        ' }\n'
        ' func runSelectTab(id: ChatListFilterTabEntryId) {\n'
        + v2_select_body +
        '\n }\n'
        '}\n'
    )

if 'func chatListFiltersMergedOntoCurrent' in source:
    helper_start = source.index('func chatListFiltersMergedOntoCurrent')
    production += '\n' + source[helper_start:source.index('\n}\n', helper_start)+3]
if not args.baseline and 'func chatListFiltersKnownToServer' in source:
    helper_start = source.index('func chatListFiltersKnownToServer')
    production += '\n' + source[helper_start:]
if args.baseline:
    production += '\nextension ChatListFiltersState { mutating func recordLocalTagColors(in filters: [ChatListFilter]) {} }\n'

fixture = r'''
import Foundation
typealias PeerId = Int64
extension PeerNameColor: Codable {
 public init(from decoder: Decoder) throws { self.init(rawValue: try decoder.singleValueContainer().decode(Int32.self)) }
 public func encode(to encoder: Encoder) throws { var values=encoder.singleValueContainer(); try values.encode(self.rawValue) }
}
public struct FilterData: Codable, Equatable { var color: PeerNameColor?; var includePeers: [PeerId] = [] }
public enum ChatListFilter: Codable, Equatable {
 case allChats
 case filter(id: Int32, title: String, emoticon: String?, data: FilterData)
 var id: Int32 { if case let .filter(id,_,_,_) = self { return id }; return 0 }
 var data: FilterData? { if case let .filter(_,_,_,data) = self { return data }; return nil }
 func withLocalOnlyPeers(from filter: ChatListFilter?) -> ChatListFilter { self }
 func rgWithoutColor() -> ChatListFilter {
  guard case let .filter(id, title, emoticon, data) = self else { return self }
  var updated = data
  updated.color = nil
  return .filter(id: id, title: title, emoticon: emoticon, data: updated)
 }
}
struct StringCodingKey: CodingKey, ExpressibleByStringLiteral {
 let stringValue: String; var intValue: Int? { Int(stringValue) }
 init(stringLiteral value: String) { stringValue=value }
 init?(stringValue: String) { self.stringValue=stringValue }
 init?(intValue: Int) { stringValue=String(intValue) }
}
func folder(_ id: Int32, _ color: PeerNameColor?, title: String="folder", peers: [PeerId]=[]) -> ChatListFilter { .filter(id:id,title:title,emoticon:nil,data:FilterData(color:color, includePeers: peers)) }
'''
tests = r'''
@main struct Tests {
 static func main() throws {
  var count=0
  func check(_ value: Bool, _ text: String) { count += 1; precondition(value,text) }
  func reopen(_ state: ChatListFiltersState) throws -> ChatListFiltersState { try JSONDecoder().decode(ChatListFiltersState.self,from:JSONEncoder().encode(state)) }
  func edit(_ state: inout ChatListFiltersState, _ filters: [ChatListFilter], allChatsHidden: Bool = false) {
   state.recordLocalTagColors(in: filters)
   RECORD_ALL_CHATS
   state.filters=filters; state.normalize()
  }
  var state=ChatListFiltersState.default
  check(state.localDisplayTags==nil && !state.displayTags,"new account default")
  state.displayTags=true; state.localDisplayTags=true
  edit(&state,[.allChats,folder(2,.red),folder(3,.green)])
  state=try reopen(state)
  check(state.filters[1].data?.color == .red,"custom color survives coding")
  applyRemote(&state,[.allChats,folder(2,nil),folder(3,nil)],false)
  check(state.filters[1].data?.color == .red,"remote missing color cannot erase chosen red")
  check(state.filters[2].data?.color == .green,"colors are stored per folder")
  check(state.displayTags,"remote non-Premium false cannot disable local tags")
  state=try reopen(state)
  applyRemote(&state,[.allChats,folder(3,.blue),folder(2,.blue,title:"renamed"),folder(4,.pink)],false)
  check(state.filters.map(\.id) == [0,3,2,4],"remote reordering and added folders are retained")
  check(state.filters[1].data?.color == .green && state.filters[2].data?.color == .red,"server defaults cannot replace local colors")
  check(state.filters[2] == folder(2,.red,title:"renamed"),"remote title changes still apply")
  check(state.filters[3].data?.color == .pink,"untouched remote folder colors still apply")
  edit(&state,[.allChats,folder(3,.green),folder(2,nil),folder(4,.pink)])
  state=try reopen(state)
  applyRemote(&state,[.allChats,folder(3,nil),folder(2,.red),folder(4,.pink)],true)
  check(state.filters[2].data?.color == nil,"explicit no-tag survives restart and server color")
  state.localDisplayTags=false; state.displayTags=false
  state=try reopen(state); applyRemote(&state,state.filters,true)
  check(!state.displayTags,"explicit off survives remote true")
  check(state.filters[1].data?.color == .green,"hiding tags does not lose color")
  // The update helper also normalizes live push updates from StateReplay.
  state.filters=[.allChats,folder(3,.blue),folder(2,.blue),folder(4,.pink)]; state.normalize()
  check(state.filters[1].data?.color == .green && state.filters[2].data?.color == nil,"live server pushes preserve local choices")
  edit(&state,[.allChats,folder(4,.pink)])
  applyRemote(&state,[.allChats,folder(3,.cyan),folder(4,.pink)],true)
  check(state.filters[1].data?.color == .cyan,"deleted folder id can be reused without stale color")
  let encoder=JSONEncoder(), decoder=JSONDecoder()
  var legacyObject:[String:Any]=["filters":try JSONSerialization.jsonObject(with:encoder.encode([folder(2,.orange)])),"displayTags":true]
  var legacy=try decoder.decode(ChatListFiltersState.self,from:JSONSerialization.data(withJSONObject:legacyObject))
  applyRemote(&legacy,[folder(2,nil)],false)
  check(legacy.filters[0].data?.color == .orange,"existing pre-fix colored folders migrate on first load")
  legacyObject["filters"]=try JSONSerialization.jsonObject(with:encoder.encode([folder(2,nil)]))
  legacy=try decoder.decode(ChatListFiltersState.self,from:JSONSerialization.data(withJSONObject:legacyObject))
  applyRemote(&legacy,[folder(2,.violet)],true)
  check(legacy.filters[0].data?.color == .violet,"old unset folders retain server colors")
  var other=ChatListFiltersState.default
  applyRemote(&other,[folder(2,.blue)],false)
  check(other.filters[0].data?.color == .blue && other.localDisplayTags==nil,"same folder id is isolated by account state")
  // Issue #46: local tag color overlay must not make an unchanged folder look locally modified vs remoteFilters.
  var synced = ChatListFiltersState.default
  synced.displayTags = true; synced.localDisplayTags = true
  edit(&synced, [.allChats, folder(2, .red, peers: [10, 20])])
  applyRemote(&synced, [.allChats, folder(2, nil, peers: [10, 20])], false)
  check(synced.remoteFilters?[1].data?.color == nil, "remote base stores server color")
  check(synced.filters[1].data?.color == .red, "local filter overlays chosen color")
  check(synced.matchesIgnoringLocalTagColor(synced.filters[1], synced.remoteFilters![1]), "unchanged colored folder matches server base during 13.5 sync and live push")
  // Real local peer addition must still register as a real structural diff vs base.
  edit(&synced, [.allChats, folder(2, .red, peers: [10, 20, 30])])
  check(!synced.matchesIgnoringLocalTagColor(synced.filters[1], synced.remoteFilters![1]), "structural chat addition is still detected despite local color")
  // Pre-fix broken 13.5 state (missing regramFilterSyncVersion) decodes with version 0 for safe one-time pull recovery.
  let brokenObject: [String: Any] = [
   "filters": try JSONSerialization.jsonObject(with: encoder.encode([folder(2, .red, peers: [10, 20])])),
   "remoteFilters": try JSONSerialization.jsonObject(with: encoder.encode([folder(2, nil, peers: [10, 20, 30, 40])])),
   "displayTags": true,
   "remoteDisplayTags": false,
   "regramDisplayTags": true,
   "regramTagColors": try JSONSerialization.jsonObject(with: encoder.encode([Int32(2): PeerNameColor.red.rawValue])),
  ]
  var broken = try decoder.decode(ChatListFiltersState.self, from: JSONSerialization.data(withJSONObject: brokenObject))
  check(broken.rgFilterSyncVersion == 0, "pre-fix persisted state decodes as sync version 0")
  applyRemote(&broken, [folder(2, nil, peers: [10, 20, 30, 40])], false)
  check(broken.rgFilterSyncVersion == 1, "recovery pull advances sync version to 1")
  check(broken.filters[0].data?.includePeers == [10, 20, 30, 40], "recovery pull restores all server folder chats")
  check(broken.filters[0].data?.color == .red, "recovery pull preserves local folder tag color")
  EXTRA_ORDER_TESTS
  print("Folder tags & order: \(count) persistence and sync checks passed")
 }
}
'''

extra_order_tests = r'''
  // Issue #65: non-real-Premium (local Premium) moving All Chats ("对话", id 0) to 2nd-to-last must survive restart and server sync.
  let serverBaseline: [ChatListFilter] = [.allChats, folder(2, nil, title: "阅读播放"), folder(3, nil, title: "emby群组"), folder(4, nil, title: "杂七杂八"), folder(5, nil, title: "频道"), folder(6, nil, title: "机器人")]
  var localPrem = ChatListFiltersState.default
  applyRemote(&localPrem, serverBaseline, false)
  check(localPrem.filters.map(\.id) == [0, 2, 3, 4, 5, 6] && localPrem.localAllChatsIndex == nil, "initial synced order has All Chats first with no local override")

  // User moves All Chats (0) to index 4 (between 频道(5) and 机器人(6)).
  let moved = rgReorderedChatListFilters(localPrem.filters, reorderedIds: [2, 3, 4, 5, 0, 6], allowMovingAllChats: true)
  edit(&localPrem, moved)
  check(localPrem.filters.map(\.id) == [2, 3, 4, 5, 0, 6], "interactive reorder moves All Chats to index 4")
  check(localPrem.localAllChatsIndex == 4, "interactive reorder records localAllChatsIndex = 4")

  // Immediate edit sync runs on non-real-Premium: custom folder order did not change, so no failing updateDialogFiltersOrder is sent.
  let moveSync = simulateSync(&localPrem, remoteFilters: serverBaseline, remoteTagsEnabled: false, isKnownNonPremium: true, isKnownRealPremium: false, isPull: false)
  check(moveSync.foldersMatchBase && moveSync.uploadedOrder == nil, "moving only All Chats on non-real-Premium does not upload an ignored order")
  check(localPrem.filters.map(\.id) == [2, 3, 4, 5, 0, 6], "All Chats stays at index 4 after edit sync")
  check(localPrem.remoteFilters?.map(\.id) == [0, 2, 3, 4, 5, 6], "remoteFilters truthfully keeps server order")

  // App restarts: decode from storage + startup pull where Telegram server returns All Chats at index 0.
  localPrem = try reopen(localPrem)
  check(localPrem.filters.map(\.id) == [2, 3, 4, 5, 0, 6] && localPrem.localAllChatsIndex == 4, "All Chats index survives persistence encoding/decoding")
  let restartPull = simulateSync(&localPrem, remoteFilters: serverBaseline, remoteTagsEnabled: false, isKnownNonPremium: true, isKnownRealPremium: false, isPull: true)
  check(restartPull.foldersMatchBase && restartPull.uploadedOrder == nil, "restart pull recognizes server matches base ignoring local All Chats position")
  check(localPrem.filters.map(\.id) == [2, 3, 4, 5, 0, 6], "All Chats stays at index 4 after app restart pull")
  check(localPrem.remoteFilters?.map(\.id) == [0, 2, 3, 4, 5, 6], "remoteFilters remains server order after restart")

  // Moving All Chats to the very last position also survives restart.
  edit(&localPrem, rgReorderedChatListFilters(localPrem.filters, reorderedIds: [2, 3, 4, 5, 6, 0], allowMovingAllChats: true))
  localPrem = try reopen(localPrem)
  let _ = simulateSync(&localPrem, remoteFilters: serverBaseline, remoteTagsEnabled: false, isKnownNonPremium: true, isKnownRealPremium: false, isPull: true)
  check(localPrem.filters.map(\.id) == [2, 3, 4, 5, 6, 0] && localPrem.localAllChatsIndex == 5, "All Chats at last position survives restart")

  // Swapping custom folders while keeping All Chats at index 4 syncs server-valid [0, 3, 2, 4, 5, 6] while keeping local [3, 2, 4, 5, 0, 6].
  edit(&localPrem, rgReorderedChatListFilters(localPrem.filters, reorderedIds: [3, 2, 4, 5, 0, 6], allowMovingAllChats: true))
  let customReorderSync = simulateSync(&localPrem, remoteFilters: serverBaseline, remoteTagsEnabled: false, isKnownNonPremium: true, isKnownRealPremium: false, isPull: false)
  check(!customReorderSync.foldersMatchBase && customReorderSync.reorderedLocally, "custom folder swap is detected as a real reorder")
  check(customReorderSync.uploadedOrder == [0, 3, 2, 4, 5, 6], "non-real-Premium uploads server-valid order with 0 first")
  check(localPrem.remoteFilters?.map(\.id) == [0, 3, 2, 4, 5, 6], "remoteFilters records uploaded server order")
  check(localPrem.filters.map(\.id) == [3, 2, 4, 5, 0, 6], "local filters keep All Chats at index 4 after custom folder swap")

  // Another device reorders custom folders -> live updateDialogFilterOrder push applies custom order and keeps All Chats at index 4.
  let needsResync = applyPushedOrder(&localPrem, order: [0, 6, 5, 4, 3, 2], isKnownNonPremium: true, isKnownRealPremium: false)
  check(!needsResync, "live order push with matching id set does not force resync")
  check(localPrem.remoteFilters?.map(\.id) == [0, 6, 5, 4, 3, 2], "live order push updates remoteFilters")
  check(localPrem.filters.map(\.id) == [6, 5, 4, 3, 0, 2], "live order push updates custom folders while keeping All Chats at index 4")

  // Another device creates folder 7 and deletes folder 5 (which was before All Chats in [6, 5, 4, 3, 0, 2]).
  let serverAfterCreateDelete: [ChatListFilter] = [.allChats, folder(6, nil), folder(4, nil), folder(3, nil), folder(2, nil), folder(7, nil)]
  let _ = simulateSync(&localPrem, remoteFilters: serverAfterCreateDelete, remoteTagsEnabled: false, isKnownNonPremium: true, isKnownRealPremium: false, isPull: true)
  check(localPrem.localAllChatsIndex == 3, "deleting a folder before All Chats decrements localAllChatsIndex from 4 to 3")
  check(localPrem.filters.map(\.id) == [6, 4, 3, 0, 2, 7], "All Chats stays right before folder 2 and newly added folder 7 appends after")

  // Moving All Chats explicitly back to index 0 clears the local override and survives restart.
  edit(&localPrem, rgReorderedChatListFilters(localPrem.filters, reorderedIds: [0, 6, 4, 3, 2, 7], allowMovingAllChats: true))
  check(localPrem.localAllChatsIndex == nil, "moving All Chats back to index 0 clears localAllChatsIndex")
  localPrem = try reopen(localPrem)
  check(localPrem.localAllChatsIndex == nil && localPrem.filters.map(\.id) == [0, 6, 4, 3, 2, 7], "explicit index 0 stays nil across restart")

  // Deleting all custom folders clears localAllChatsIndex cleanly.
  edit(&localPrem, rgReorderedChatListFilters(localPrem.filters, reorderedIds: [6, 0, 4, 3, 2, 7], allowMovingAllChats: true))
  check(localPrem.localAllChatsIndex == 1, "localAllChatsIndex set to 1")
  let _ = simulateSync(&localPrem, remoteFilters: [.allChats], remoteTagsEnabled: false, isKnownNonPremium: true, isKnownRealPremium: false, isPull: true)
  check(localPrem.localAllChatsIndex == nil && localPrem.filters.map(\.id) == [0], "removing all custom folders clears localAllChatsIndex")

  // Pre-fix b34673 migration: missing regramAllChatsIndex with All Chats at index 4 in both filters and stale remoteFilters.
  let b34673Object: [String: Any] = [
   "filters": try JSONSerialization.jsonObject(with: encoder.encode([folder(2, nil), folder(3, nil), folder(4, nil), folder(5, nil), .allChats, folder(6, nil)])),
   "remoteFilters": try JSONSerialization.jsonObject(with: encoder.encode([folder(2, nil), folder(3, nil), folder(4, nil), folder(5, nil), .allChats, folder(6, nil)])),
   "displayTags": false,
   "remoteDisplayTags": false,
   "regramFilterSyncVersion": 1,
  ]
  var migratedLocal = try decoder.decode(ChatListFiltersState.self, from: JSONSerialization.data(withJSONObject: b34673Object))
  check(migratedLocal.localAllChatsIndex == 4, "pre-fix state migrates non-zero All Chats index")
  let migratedSync = simulateSync(&migratedLocal, remoteFilters: serverBaseline, remoteTagsEnabled: false, isKnownNonPremium: true, isKnownRealPremium: false, isPull: true)
  check(migratedSync.foldersMatchBase && migratedSync.uploadedOrder == nil, "pre-fix stale remoteFilters self-heals on pull")
  check(migratedLocal.filters.map(\.id) == [2, 3, 4, 5, 0, 6] && migratedLocal.remoteFilters?.map(\.id) == [0, 2, 3, 4, 5, 6], "migrated local Premium keeps All Chats at index 4 while healing remoteFilters")

  // Real Telegram Premium: multi-device sync must work in both directions without being pinned by localAllChatsIndex.
  var realPrem = try decoder.decode(ChatListFiltersState.self, from: JSONSerialization.data(withJSONObject: b34673Object))
  check(realPrem.localAllChatsIndex == 4, "pre-fix decode initializes index 4 before account peer is checked")
  // Desktop moved All Chats back to index 0 before this launch: real Premium pull clears localAllChatsIndex and adopts Desktop's order.
  let realPremPull = simulateSync(&realPrem, remoteFilters: serverBaseline, remoteTagsEnabled: false, isKnownNonPremium: false, isKnownRealPremium: true, isPull: true)
  check(realPremPull.foldersMatchBase, "real Premium pull matches base")
  check(realPrem.localAllChatsIndex == nil && realPrem.filters.map(\.id) == [0, 2, 3, 4, 5, 6], "real Premium adopts Desktop's All Chats position and clears local override")
  realPrem = try reopen(realPrem)
  check(realPrem.localAllChatsIndex == nil, "real Premium -1 sentinel prevents re-migrating on subsequent restarts")

  // Real Premium moves All Chats to index 4 on Reza -> uploads exact [2, 3, 4, 5, 0, 6] to server and clears localAllChatsIndex.
  edit(&realPrem, rgReorderedChatListFilters(realPrem.filters, reorderedIds: [2, 3, 4, 5, 0, 6], allowMovingAllChats: true))
  let realPremUpload = simulateSync(&realPrem, remoteFilters: serverBaseline, remoteTagsEnabled: false, isKnownNonPremium: false, isKnownRealPremium: true, isPull: false)
  check(!realPremUpload.foldersMatchBase && realPremUpload.uploadedOrder == [2, 3, 4, 5, 0, 6], "real Premium uploads exact non-zero All Chats order")
  check(realPrem.localAllChatsIndex == nil && realPrem.remoteFilters?.map(\.id) == [2, 3, 4, 5, 0, 6] && realPrem.filters.map(\.id) == [2, 3, 4, 5, 0, 6], "real Premium clears local override once server accepts order")

  // Real Premium editing a folder in place while All Chats is at index 4 must not create a stale localAllChatsIndex.
  edit(&realPrem, [folder(2, nil, title: "renamed"), folder(3, nil), folder(4, nil), folder(5, nil), .allChats, folder(6, nil)])
  check(realPrem.localAllChatsIndex == nil, "real Premium folder edit keeps localAllChatsIndex nil")

  // Real Premium receives live push from Desktop moving All Chats to index 1.
  let _ = simulateSync(&realPrem, remoteFilters: [folder(2, nil), folder(3, nil), folder(4, nil), folder(5, nil), .allChats, folder(6, nil)], remoteTagsEnabled: false, isKnownNonPremium: false, isKnownRealPremium: true, isPull: false)
  let _ = applyPushedOrder(&realPrem, order: [2, 0, 3, 4, 5, 6], isKnownNonPremium: false, isKnownRealPremium: true)
  check(realPrem.filters.map(\.id) == [2, 0, 3, 4, 5, 6] && realPrem.localAllChatsIndex == nil, "real Premium follows live Desktop order push")

  // Concurrent local reorder during an in-flight pull keeps the newer local edit.
  var concurrent = ChatListFiltersState.default
  applyRemote(&concurrent, serverBaseline, false)
  let _ = simulateSync(
   &concurrent,
   remoteFilters: serverBaseline,
   remoteTagsEnabled: false,
   isKnownNonPremium: true,
   isKnownRealPremium: false,
   isPull: true,
   duringFlightEdit: { state in
    edit(&state, rgReorderedChatListFilters(state.filters, reorderedIds: [2, 3, 0, 4, 5, 6], allowMovingAllChats: true))
   }
  )
  check(concurrent.filters.map(\.id) == [2, 3, 0, 4, 5, 6] && concurrent.localAllChatsIndex == 2, "in-flight local All Chats move is not overwritten by completing pull")

  // Hide All Chats: reordering visible custom folders preserves hidden All Chats position without dumping it at the end.
  var hiddenState = ChatListFiltersState.default
  applyRemote(&hiddenState, serverBaseline, false)
  edit(&hiddenState, rgReorderedChatListFilters(hiddenState.filters, reorderedIds: [3, 2, 4, 5, 6], allowMovingAllChats: true), allChatsHidden: true)
  check(hiddenState.filters.map(\.id) == [0, 3, 2, 4, 5, 6] && hiddenState.localAllChatsIndex == nil, "reordering while All Chats is hidden preserves index 0 without clobbering localAllChatsIndex")
  edit(&hiddenState, rgReorderedChatListFilters(hiddenState.filters, reorderedIds: [3, 2, 0, 4, 5, 6], allowMovingAllChats: true), allChatsHidden: false)
  check(hiddenState.localAllChatsIndex == 2, "moving All Chats to index 2 when visible")
  edit(&hiddenState, rgReorderedChatListFilters(hiddenState.filters, reorderedIds: [6, 5, 4, 3, 2], allowMovingAllChats: true), allChatsHidden: true)
  check(hiddenState.filters.map(\.id) == [6, 5, 0, 4, 3, 2] && hiddenState.localAllChatsIndex == 2, "reordering visible folders while hidden preserves saved non-zero All Chats slot")

  // allowMovingAllChats: false keeps All Chats at index 0 for non-Premium without local Premium.
  let clamped = rgReorderedChatListFilters(serverBaseline, reorderedIds: [2, 3, 0, 4, 5, 6], allowMovingAllChats: false)
  check(clamped.map(\.id) == [0, 2, 3, 4, 5, 6], "allowMovingAllChats == false keeps All Chats first")

  // Live deletion push from StateReplay+ChatList adjusts localAllChatsIndex when a folder before All Chats is deleted.
  var pushDel = ChatListFiltersState.default
  applyRemote(&pushDel, serverBaseline, false)
  edit(&pushDel, rgReorderedChatListFilters(pushDel.filters, reorderedIds: [2, 3, 4, 5, 0, 6], allowMovingAllChats: true))
  check(pushDel.localAllChatsIndex == 4, "setup localAllChatsIndex = 4 before live deletion push")
  applyPushedDeletion(&pushDel, id: 3)
  check(pushDel.localAllChatsIndex == 3 && pushDel.filters.map(\.id) == [2, 4, 5, 0, 6], "live deletion of folder before All Chats decrements localAllChatsIndex")
  applyPushedDeletion(&pushDel, id: 6)
  check(pushDel.localAllChatsIndex == 3 && pushDel.filters.map(\.id) == [2, 4, 5, 0], "live deletion of folder after All Chats keeps localAllChatsIndex unchanged")

  // Upgrading from non-real-Premium (local Premium) to real Telegram Premium seamlessly uploads the saved All Chats order and clears local override.
  var upgraded = ChatListFiltersState.default
  applyRemote(&upgraded, serverBaseline, false)
  edit(&upgraded, rgReorderedChatListFilters(upgraded.filters, reorderedIds: [2, 3, 4, 5, 0, 6], allowMovingAllChats: true))
  let _ = simulateSync(&upgraded, remoteFilters: serverBaseline, remoteTagsEnabled: false, isKnownNonPremium: true, isKnownRealPremium: false, isPull: false)
  check(upgraded.localAllChatsIndex == 4 && upgraded.remoteFilters?.map(\.id) == [0, 2, 3, 4, 5, 6], "while non-real-Premium, All Chats order is local-only")
  let upgradeSync = simulateSync(&upgraded, remoteFilters: serverBaseline, remoteTagsEnabled: false, isKnownNonPremium: false, isKnownRealPremium: true, isPull: true)
  check(!upgradeSync.foldersMatchBase && upgradeSync.uploadedOrder == [2, 3, 4, 5, 0, 6], "upgrading to real Premium uploads saved All Chats position to Telegram server")
  check(upgraded.localAllChatsIndex == nil && upgraded.remoteFilters?.map(\.id) == [2, 3, 4, 5, 0, 6], "upgrading to real Premium transitions cleanly to server-owned order")

  // Real Premium failed reorder keeps local order and retries on next sync without clearing localAllChatsIndex prematurely.
  var retryPrem = ChatListFiltersState.default
  applyRemote(&retryPrem, serverBaseline, false, isKnownRealPremium: true)
  edit(&retryPrem, rgReorderedChatListFilters(retryPrem.filters, reorderedIds: [2, 3, 4, 5, 0, 6], allowMovingAllChats: true))
  let failedSync = simulateSync(&retryPrem, remoteFilters: serverBaseline, remoteTagsEnabled: false, isKnownNonPremium: false, isKnownRealPremium: true, isPull: false, reorderSucceeds: false)
  check(failedSync.uploadedOrder == [2, 3, 4, 5, 0, 6] && retryPrem.remoteFilters?.map(\.id) == [0, 2, 3, 4, 5, 6], "failed real Premium reorder keeps old server base for retry")
  check(retryPrem.filters.map(\.id) == [2, 3, 4, 5, 0, 6] && retryPrem.localAllChatsIndex == 4, "failed real Premium reorder preserves user's local position")
  let retrySync = simulateSync(&retryPrem, remoteFilters: serverBaseline, remoteTagsEnabled: false, isKnownNonPremium: false, isKnownRealPremium: true, isPull: false, reorderSucceeds: true)
  check(retrySync.uploadedOrder == [2, 3, 4, 5, 0, 6] && retryPrem.localAllChatsIndex == nil && retryPrem.remoteFilters?.map(\.id) == [2, 3, 4, 5, 0, 6], "subsequent real Premium sync retries and succeeds")

  // Real Premium concurrent move during an in-flight pull is preserved and not cleared by the completing pull.
  var premConcurrent = ChatListFiltersState.default
  applyRemote(&premConcurrent, serverBaseline, false, isKnownRealPremium: true)
  let _ = simulateSync(
   &premConcurrent,
   remoteFilters: serverBaseline,
   remoteTagsEnabled: false,
   isKnownNonPremium: false,
   isKnownRealPremium: true,
   isPull: true,
   duringFlightEdit: { state in
    edit(&state, rgReorderedChatListFilters(state.filters, reorderedIds: [2, 3, 0, 4, 5, 6], allowMovingAllChats: true))
   }
  )
  check(premConcurrent.filters.map(\.id) == [2, 3, 0, 4, 5, 6] && premConcurrent.localAllChatsIndex == 2, "real Premium in-flight All Chats move survives completing pull")

  // Account isolation: separate ChatListFiltersState instances never share localAllChatsIndex.
  var accountB = ChatListFiltersState.default
  applyRemote(&accountB, serverBaseline, false)
  check(accountB.localAllChatsIndex == nil && accountB.filters.map(\.id) == [0, 2, 3, 4, 5, 6], "localAllChatsIndex is isolated per account")

  // Verifier Finding 1a: Real Premium moves All Chats while a folder before it was remotely deleted; localAllChatsIndex must still clear after reorder succeeds.
  var premRemoteDel = ChatListFiltersState.default
  applyRemote(&premRemoteDel, serverBaseline, false, isKnownRealPremium: true)
  edit(&premRemoteDel, rgReorderedChatListFilters(premRemoteDel.filters, reorderedIds: [2, 3, 4, 5, 0, 6], allowMovingAllChats: true))
  check(premRemoteDel.localAllChatsIndex == 4, "setup Real Premium move to index 4")
  let serverWithout3: [ChatListFilter] = [.allChats, folder(2, nil), folder(4, nil), folder(5, nil), folder(6, nil)]
  let premRemoteDelSync = simulateSync(&premRemoteDel, remoteFilters: serverWithout3, remoteTagsEnabled: false, isKnownNonPremium: false, isKnownRealPremium: true, isPull: false)
  check(premRemoteDelSync.uploadedOrder == [2, 4, 5, 0, 6], "Real Premium uploads adjusted order without deleted folder 3")
  check(premRemoteDel.filters.map(\.id) == [2, 4, 5, 0, 6] && premRemoteDel.remoteFilters?.map(\.id) == [2, 4, 5, 0, 6], "Real Premium keeps adjusted order in filters and remoteFilters")
  check(premRemoteDel.localAllChatsIndex == nil, "Real Premium clears localAllChatsIndex after storeAtAnswer adjustment + successful reorder")

  // Verifier Finding 1b: Real Premium migrated localAllChatsIndex + Desktop moves All Chats to 0 & adds f7 + local renames f2 -> must NOT clobber Desktop's order.
  var premDesktopMove = try decoder.decode(ChatListFiltersState.self, from: JSONSerialization.data(withJSONObject: b34673Object))
  check(premDesktopMove.localAllChatsIndex == 4, "setup migrated Real Premium localAllChatsIndex = 4")
  edit(&premDesktopMove, [folder(2, nil, title: "local-renamed"), folder(3, nil), folder(4, nil), folder(5, nil), .allChats, folder(6, nil)])
  let desktopMovedWith7: [ChatListFilter] = [.allChats, folder(2, nil), folder(3, nil), folder(4, nil), folder(5, nil), folder(6, nil), folder(7, nil)]
  let premDesktopSync = simulateSync(&premDesktopMove, remoteFilters: desktopMovedWith7, remoteTagsEnabled: false, isKnownNonPremium: false, isKnownRealPremium: true, isPull: false)
  check(!premDesktopSync.reorderedLocally && premDesktopSync.uploadedOrder == nil, "local rename without reorder accepts Desktop's order")
  check(premDesktopMove.localAllChatsIndex == nil, "storeAtAnswer clears migrated localAllChatsIndex when taking Desktop's order")
  check(premDesktopMove.filters.map(\.id) == [0, 2, 3, 4, 5, 6, 7] && premDesktopMove.remoteFilters?.map(\.id) == [0, 2, 3, 4, 5, 6, 7], "Desktop's All Chats at index 0 is preserved and not clobbered by normalize()")

  // Verifier Finding 1c: Real Premium migrated localAllChatsIndex + Desktop moves All Chats to 0 + local creates f8 (reorderNeeded == true, reorderedLocally == false).
  var premDesktopCreate = try decoder.decode(ChatListFiltersState.self, from: JSONSerialization.data(withJSONObject: b34673Object))
  edit(&premDesktopCreate, premDesktopCreate.filters + [folder(8, nil, title: "new")])
  let premCreateSync = simulateSync(&premDesktopCreate, remoteFilters: serverBaseline, remoteTagsEnabled: false, isKnownNonPremium: false, isKnownRealPremium: true, isPull: false)
  check(!premCreateSync.reorderedLocally && premCreateSync.uploadedOrder == [0, 2, 3, 4, 5, 6, 8], "creating folder without reordering preserves Desktop's All Chats at 0")
  check(premDesktopCreate.localAllChatsIndex == nil && premDesktopCreate.filters.map(\.id) == [0, 2, 3, 4, 5, 6, 8], "migrated localAllChatsIndex cleared cleanly even when reorderNeeded is true for new folder")

  // Verifier Finding 1d: Real Premium edits All Chats again AFTER storeAtAnswer and BEFORE final transaction -> newer local move is preserved.
  var premMidFlight = ChatListFiltersState.default
  applyRemote(&premMidFlight, serverBaseline, false, isKnownRealPremium: true)
  edit(&premMidFlight, rgReorderedChatListFilters(premMidFlight.filters, reorderedIds: [2, 3, 4, 5, 0, 6], allowMovingAllChats: true))
  let _ = simulateSync(
   &premMidFlight,
   remoteFilters: serverBaseline,
   remoteTagsEnabled: false,
   isKnownNonPremium: false,
   isKnownRealPremium: true,
   isPull: false,
   afterStoreAtAnswerEdit: { state in
    edit(&state, rgReorderedChatListFilters(state.filters, reorderedIds: [2, 3, 0, 4, 5, 6], allowMovingAllChats: true))
   }
  )
  check(premMidFlight.filters.map(\.id) == [2, 3, 0, 4, 5, 6] && premMidFlight.localAllChatsIndex == 2, "mid-flight Real Premium move after storeAtAnswer is not cleared by completing first reorder")

  // Verifier Finding 2: rgDisplayChatListFilters clamps All Chats to index 0 when Local Premium is turned off, matching ChatListV2/ChatListController and keeping Settings reorder working.
  let movedFilters: [ChatListFilter] = [folder(2, nil), folder(3, nil), folder(4, nil), folder(5, nil), .allChats, folder(6, nil)]
  check(rgDisplayChatListFilters(movedFilters, allowMovingAllChats: true).map(\.id) == [2, 3, 4, 5, 0, 6], "display helper keeps custom All Chats order when Premium/Local Premium is on")
  check(rgDisplayChatListFilters(movedFilters, allowMovingAllChats: false).map(\.id) == [0, 2, 3, 4, 5, 6], "display helper clamps All Chats to index 0 when Local Premium is turned off")
  let hiddenVisibleFilters: [ChatListFilter] = [folder(2, nil), folder(3, nil), folder(4, nil)]
  check(rgDisplayChatListFilters(hiddenVisibleFilters, allowMovingAllChats: false).map(\.id) == [2, 3, 4], "display helper preserves visible folders when All Chats is hidden")

  // Issue #74: tapping reordered All Chats must select .all instead of jumping to the frontmost folder.
  check(rgResolvedSelectedChatListFilterId(requestedFilterId: nil, availableFilterIds: [2, 3, 4, 5, 6], visibleFilterIds: [2, 3, 4, 5, 6, nil]) == nil, "tapping All Chats at the right end resolves to All Chats (nil), not frontmost folder 2")
  check(rgResolvedSelectedChatListFilterId(requestedFilterId: nil, availableFilterIds: [2, 3, 4], visibleFilterIds: [2, nil, 3, 4]) == nil, "tapping All Chats in the middle resolves to All Chats (nil)")
  check(rgResolvedSelectedChatListFilterId(requestedFilterId: nil, availableFilterIds: [2, 3], visibleFilterIds: [nil, 2, 3]) == nil, "tapping All Chats at index 0 resolves to All Chats (nil)")
  check(rgResolvedSelectedChatListFilterId(requestedFilterId: nil, availableFilterIds: [2, 3, 4], visibleFilterIds: [2, 3, 4]) == 2, "selecting All Chats while All Chats is hidden falls back to frontmost visible folder")
  check(rgResolvedSelectedChatListFilterId(requestedFilterId: nil, availableFilterIds: [], visibleFilterIds: [nil]) == nil, "selecting All Chats with no custom folders resolves to All Chats")
  check(rgResolvedSelectedChatListFilterId(requestedFilterId: nil, availableFilterIds: [], visibleFilterIds: []) == nil, "selecting All Chats before folders load resolves to All Chats")
  check(rgResolvedSelectedChatListFilterId(requestedFilterId: 5, availableFilterIds: [2, 3, 4, 5, 6], visibleFilterIds: [2, 3, 4, 5, 6, nil]) == 5, "tapping an existing custom folder resolves to that folder")
  check(rgResolvedSelectedChatListFilterId(requestedFilterId: 99, availableFilterIds: [2, 3, 4], visibleFilterIds: [2, 3, 4, nil]) == 2, "selecting a deleted folder when reordered falls back to frontmost visible folder")
  check(rgResolvedSelectedChatListFilterId(requestedFilterId: 99, availableFilterIds: [2, 3], visibleFilterIds: [nil, 2, 3]) == nil, "selecting a deleted folder in default order falls back to All Chats")

  // Exercise production ChatListController.selectTab body (Issue #74 exact scenario: All Chats at right end, currently on folder 5).
  let reorderedModel: [ChatListFilter] = [folder(2, nil), folder(3, nil), folder(4, nil), folder(5, nil), folder(6, nil), .allChats]
  let reorderedVisible: [ChatListContainerNodeFilter] = [.filter(folder(2, nil)), .filter(folder(3, nil)), .filter(folder(4, nil)), .filter(folder(5, nil)), .filter(folder(6, nil)), .all]
  let legacyFromMid = LegacySelectTabHost(visible: reorderedVisible, current: .filter(5), hasInline: true)
  legacyFromMid.runSelectTab(id: .all, filters: reorderedModel)
  check(legacyFromMid.chatListDisplayNode.mainContainerNode.switchedTo == [.all] && legacyFromMid.chatListDisplayNode.mainContainerNode.currentItemFilter == .all && legacyFromMid.scrollToTopCount == 0 && legacyFromMid.inlineDismissCount == 1, "legacy selectTab(.all) from folder 5 switches to .all instead of jumping to frontmost folder 2")

  // Tapping All Chats from the frontmost folder (2) must also switch to .all instead of no-oping on folder 2.
  let legacyFromFirst = LegacySelectTabHost(visible: reorderedVisible, current: .filter(2))
  legacyFromFirst.runSelectTab(id: .all, filters: reorderedModel)
  check(legacyFromFirst.chatListDisplayNode.mainContainerNode.switchedTo == [.all] && legacyFromFirst.chatListDisplayNode.mainContainerNode.currentItemFilter == .all && legacyFromFirst.scrollToTopCount == 0, "legacy selectTab(.all) from frontmost folder 2 switches to .all")

  // Re-tapping All Chats while already on All Chats (at right end) scrolls to top without switching.
  legacyFromFirst.runSelectTab(id: .all, filters: reorderedModel)
  check(legacyFromFirst.chatListDisplayNode.mainContainerNode.switchedTo == [.all] && legacyFromFirst.scrollToTopCount == 1, "legacy selectTab(.all) while already on reordered .all scrolls to top")

  // Tapping a custom folder while on reordered All Chats switches directly to that folder.
  legacyFromFirst.runSelectTab(id: .filter(4), filters: reorderedModel)
  check(legacyFromFirst.chatListDisplayNode.mainContainerNode.switchedTo == [.all, .filter(4)] && legacyFromFirst.chatListDisplayNode.mainContainerNode.currentItemFilter == .filter(4), "legacy selectTab(.filter(4)) from reordered .all switches to folder 4")

  // Hide All Chats: selecting .all falls back to frontmost visible folder 2, and scrolls to top if already on 2.
  let hiddenVisible: [ChatListContainerNodeFilter] = [.filter(folder(2, nil)), .filter(folder(3, nil)), .filter(folder(4, nil))]
  let legacyHidden = LegacySelectTabHost(visible: hiddenVisible, current: .filter(4))
  legacyHidden.runSelectTab(id: .all, filters: reorderedModel)
  check(legacyHidden.chatListDisplayNode.mainContainerNode.switchedTo == [.filter(2)] && legacyHidden.scrollToTopCount == 0, "legacy selectTab(.all) with All Chats hidden falls back to frontmost folder 2")
  legacyHidden.runSelectTab(id: .all, filters: reorderedModel)
  check(legacyHidden.chatListDisplayNode.mainContainerNode.switchedTo == [.filter(2)] && legacyHidden.scrollToTopCount == 1, "legacy selectTab(.all) with All Chats hidden while already on frontmost folder 2 scrolls to top")

  // Deleted folder in legacy selectTab falls back to frontmost visible folder 2.
  let legacyDeleted = LegacySelectTabHost(visible: reorderedVisible, current: .filter(5))
  legacyDeleted.runSelectTab(id: .filter(99), filters: reorderedModel)
  check(legacyDeleted.chatListDisplayNode.mainContainerNode.switchedTo == [.filter(2)] && legacyDeleted.scrollToTopCount == 0, "legacy selectTab for deleted folder falls back to frontmost visible folder 2")

  // Exercise production ChatListV2ScreenFolders.selectTab body across the same scenarios.
  let v2FiltersDict: [Int32: ChatListFilter] = [2: folder(2, nil), 3: folder(3, nil), 4: folder(4, nil), 5: folder(5, nil), 6: folder(6, nil)]
  let v2Reordered = V2SelectTabHost(folders: V2FoldersStub(order: [.filter(2), .filter(3), .filter(4), .filter(5), .filter(6), .all], filters: v2FiltersDict), selected: .filter(5))
  v2Reordered.runSelectTab(id: .all)
  check(v2Reordered.shared.switchedTo == [.all] && v2Reordered.shared.selectedFolder == .all && v2Reordered.shared.scrollToTopCount == 0, "v2 selectTab(.all) from folder 5 switches to .all when All Chats is at the right end")
  v2Reordered.runSelectTab(id: .all)
  check(v2Reordered.shared.switchedTo == [.all] && v2Reordered.shared.scrollToTopCount == 1, "v2 selectTab(.all) while already on reordered .all scrolls to top")
  v2Reordered.runSelectTab(id: .filter(2))
  check(v2Reordered.shared.switchedTo == [.all, .filter(2)] && v2Reordered.shared.selectedFolder == .filter(2), "v2 selectTab(.filter(2)) from reordered .all switches to folder 2")
  v2Reordered.runSelectTab(id: .all)
  check(v2Reordered.shared.switchedTo == [.all, .filter(2), .all] && v2Reordered.shared.selectedFolder == .all, "v2 selectTab(.all) from frontmost folder 2 switches back to .all")
  v2Reordered.runSelectTab(id: .filter(99))
  check(v2Reordered.shared.switchedTo == [.all, .filter(2), .all, .filter(2)], "v2 selectTab for deleted folder falls back to frontmost visible folder 2")

  let v2Hidden = V2SelectTabHost(folders: V2FoldersStub(order: [.filter(2), .filter(3), .filter(4)], filters: v2FiltersDict), selected: .filter(4))
  v2Hidden.runSelectTab(id: .all)
  check(v2Hidden.shared.switchedTo == [.filter(2)] && v2Hidden.shared.selectedFolder == .filter(2), "v2 selectTab(.all) with All Chats hidden falls back to frontmost folder 2")
  v2Hidden.runSelectTab(id: .all)
  check(v2Hidden.shared.switchedTo == [.filter(2)] && v2Hidden.shared.scrollToTopCount == 1, "v2 selectTab(.all) with All Chats hidden while already on frontmost folder 2 scrolls to top")

  let v2Uninitialized = V2SelectTabHost(folders: nil, selected: .filter(5))
  v2Uninitialized.runSelectTab(id: .all)
  check(v2Uninitialized.shared.switchedTo == [.all], "v2 selectTab(.all) before folders initialize still targets .all")
'''

tests = tests.replace(
    'RECORD_ALL_CHATS',
    '' if args.baseline else 'state.recordLocalAllChatsPosition(in: filters, allChatsHidden: allChatsHidden)'
).replace(
    'EXTRA_ORDER_TESTS',
    '' if args.baseline else extra_order_tests
)

with tempfile.TemporaryDirectory(prefix='regram-tags-') as temp:
    p=Path(temp)
    colors=(ROOT/'submodules/TelegramCore/Sources/SyncCore/SyncCore_CachedUserData.swift').read_text()
    color_start=colors.index('public enum PeerNameColor:')
    colors=colors[color_start:colors.index('    public init(flatBuffersObject:',color_start)]+'}\n'
    (p/'main.swift').write_text('import Foundation\n'+colors+fixture+production+tests)
    subprocess.run(['xcrun','swiftc','-parse-as-library','-warnings-as-errors',str(p/'main.swift'),'-o',str(p/'tests')],check=True)
    subprocess.run([str(p/'tests')],check=True)
