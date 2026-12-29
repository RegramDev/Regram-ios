import Foundation

// MARK: Regram — preserve non-real-Premium (e.g. local Premium) "All Chats" tab placement across restarts and server syncs.

extension Array where Element == ChatListFilter {
    /// Returns the filter list with `.allChats` moved to index 0, matching the server-enforced order
    /// for non-real-Premium accounts without altering the relative order of custom folders.
    func rgWithAllChatsFirst() -> [ChatListFilter] {
        guard let index = self.firstIndex(of: .allChats), index > 0 else {
            return self
        }
        var result = self
        let allChats = result.remove(at: index)
        result.insert(allChats, at: 0)
        return result
    }
}

extension Array where Element == Int32 {
    /// Returns the filter id list with `0` (`.allChats`) moved to index 0.
    func rgWithAllChatsIdFirst() -> [Int32] {
        guard let index = self.firstIndex(of: 0), index > 0 else {
            return self
        }
        var result = self
        result.remove(at: index)
        result.insert(0, at: 0)
        return result
    }
}

/// Reorders `stateFilters` according to user-visible `reorderedIds`.
/// - When `.allChats` (`0`) is absent from `reorderedIds` (for example while "Hide All Chats" is enabled),
///   its previous position in `stateFilters` is preserved instead of appending it to the end.
/// - When `allowMovingAllChats` is false, `.allChats` stays at index 0.
public func rgReorderedChatListFilters(
    _ stateFilters: [ChatListFilter],
    reorderedIds: [Int32],
    allowMovingAllChats: Bool = true
) -> [ChatListFilter] {
    let previousAllChatsIndex = stateFilters.firstIndex(of: .allChats)
    let includesAllChatsInReorder = reorderedIds.contains(0)
    var updatedFilters: [ChatListFilter] = []
    for id in reorderedIds {
        if let index = stateFilters.firstIndex(where: { $0.id == id }) {
            updatedFilters.append(stateFilters[index])
        }
    }
    for filter in stateFilters {
        if !updatedFilters.contains(where: { $0.id == filter.id }) {
            if case .allChats = filter, !includesAllChatsInReorder, let previousAllChatsIndex {
                updatedFilters.insert(filter, at: min(previousAllChatsIndex, updatedFilters.count))
            } else {
                updatedFilters.append(filter)
            }
        }
    }
    if !allowMovingAllChats {
        return updatedFilters.rgWithAllChatsFirst()
    }
    return updatedFilters
}

/// Returns `filters` in display order for folder lists and settings: preserves custom `.allChats` placement
/// when `allowMovingAllChats` is true, and clamps `.allChats` to index 0 otherwise.
public func rgDisplayChatListFilters(
    _ filters: [ChatListFilter],
    allowMovingAllChats: Bool
) -> [ChatListFilter] {
    return allowMovingAllChats ? filters : filters.rgWithAllChatsFirst()
}

/// Resolves which folder tab (`nil` for All Chats, or a custom folder `id`) should become active when
/// a tab is selected.
/// - Preserves an explicit All Chats (`nil`) selection whenever All Chats is present in `visibleFilterIds`,
///   regardless of its reordered index.
/// - Falls back to the first visible tab (`visibleFilterIds.first ?? nil`) only when All Chats is hidden
///   from `visibleFilterIds` or when a requested custom folder id is absent from `availableFilterIds`.
public func rgResolvedSelectedChatListFilterId(
    requestedFilterId: Int32?,
    availableFilterIds: [Int32],
    visibleFilterIds: [Int32?]
) -> Int32? {
    let fallbackId: Int32? = visibleFilterIds.first ?? nil
    if let requestedFilterId {
        return availableFilterIds.contains(requestedFilterId) ? requestedFilterId : fallbackId
    }
    if visibleFilterIds.isEmpty || visibleFilterIds.contains(nil) {
        return nil
    }
    return fallbackId
}

extension ChatListFiltersState {
    /// Records the user's explicit `.allChats` index after an interactive folder edit.
    /// - Moving `.allChats` to index 0 clears the local override (`nil`).
    /// - Moving `.allChats` to a non-zero index records that index.
    /// - Deleting or reordering folders around `.allChats` keeps `localAllChatsIndex` aligned with its new index.
    mutating func recordLocalAllChatsPosition(in updatedFilters: [ChatListFilter], allChatsHidden: Bool) {
        if allChatsHidden {
            self.adjustLocalAllChatsPosition(from: self.filters, to: updatedFilters)
            return
        }
        guard updatedFilters.count > 1, let newIndex = updatedFilters.firstIndex(of: .allChats) else {
            self.localAllChatsIndex = nil
            return
        }
        let previousIndex = self.filters.firstIndex(of: .allChats)
        if newIndex == 0 {
            if previousIndex != 0 || self.localAllChatsIndex != nil {
                self.localAllChatsIndex = nil
            }
        } else if previousIndex != newIndex || self.localAllChatsIndex != nil {
            self.localAllChatsIndex = newIndex
        }
    }

    /// Adjusts `localAllChatsIndex` when a sync or live push removes folders that preceded `.allChats`
    /// in `previousFilters`, so `.allChats` stays anchored next to the same remaining folders.
    mutating func adjustLocalAllChatsPosition(from previousFilters: [ChatListFilter], to nextFilters: [ChatListFilter]) {
        guard let targetIndex = self.localAllChatsIndex, targetIndex > 0 else {
            return
        }
        guard nextFilters.count > 1, nextFilters.contains(.allChats) else {
            self.localAllChatsIndex = nil
            return
        }
        guard let previousAllChatsIndex = previousFilters.firstIndex(of: .allChats), previousAllChatsIndex > 0 else {
            return
        }
        let nextIds = Set(nextFilters.map { $0.id })
        let removedBeforeCount = previousFilters.prefix(previousAllChatsIndex).reduce(into: 0) { count, filter in
            if !nextIds.contains(filter.id) {
                count += 1
            }
        }
        if removedBeforeCount > 0 {
            let adjusted = targetIndex - removedBeforeCount
            self.localAllChatsIndex = adjusted > 0 ? min(adjusted, nextFilters.count - 1) : nil
        }
    }

    /// Clamps or clears `localAllChatsIndex` against `self.filters` and re-applies it.
    mutating func normalizeLocalAllChatsPosition() {
        if self.filters.count <= 1 || !self.filters.contains(.allChats) {
            self.localAllChatsIndex = nil
        } else if let targetIndex = self.localAllChatsIndex {
            if targetIndex <= 0 {
                self.localAllChatsIndex = nil
            } else {
                self.localAllChatsIndex = min(targetIndex, self.filters.count - 1)
            }
        }
        self.restoreLocalAllChatsPosition()
    }

    /// Re-applies `localAllChatsIndex` onto `self.filters`.
    mutating func restoreLocalAllChatsPosition() {
        guard let targetIndex = self.localAllChatsIndex, targetIndex > 0,
              self.filters.count > 1,
              let currentIndex = self.filters.firstIndex(of: .allChats) else {
            return
        }
        let clampedIndex = min(targetIndex, self.filters.count - 1)
        if currentIndex != clampedIndex {
            let allChats = self.filters.remove(at: currentIndex)
            self.filters.insert(allChats, at: clampedIndex)
        }
    }

    /// Compares two filter arrays for server sync, optionally ignoring local tag color overlays
    /// and/or a local-only `.allChats` position.
    func filtersMatchForSync(
        _ lhs: [ChatListFilter],
        _ rhs: [ChatListFilter],
        ignoreLocalTagColor: Bool,
        ignoreLocalAllChatsOrder: Bool
    ) -> Bool {
        let effectiveLhs = ignoreLocalAllChatsOrder ? lhs.rgWithAllChatsFirst() : lhs
        let effectiveRhs = ignoreLocalAllChatsOrder ? rhs.rgWithAllChatsFirst() : rhs
        guard effectiveLhs.count == effectiveRhs.count else {
            return false
        }
        return zip(effectiveLhs, effectiveRhs).allSatisfy { left, right in
            ignoreLocalTagColor ? self.matchesIgnoringLocalTagColor(left, right) : (left == right)
        }
    }
}
