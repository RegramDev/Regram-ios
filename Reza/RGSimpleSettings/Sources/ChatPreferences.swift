import Foundation

public struct RGChatPreferences: Codable, Equatable {
    public var formatting: String?
    public var panguSpacing: Bool?
    /// Nil inherits the account's automatic ad filter; false disables it for this channel only.
    public var adFiltering: Bool?
    /// Nil inherits automatic sample recording; false pauses sample recording in this chat while keeping filtering active.
    public var adRecording: Bool?
    public init(formatting: String? = nil, panguSpacing: Bool? = nil, adFiltering: Bool? = nil, adRecording: Bool? = nil) {
        self.formatting = formatting; self.panguSpacing = panguSpacing; self.adFiltering = adFiltering; self.adRecording = adRecording
    }
    public var isEmpty: Bool { self.formatting == nil && self.panguSpacing == nil && self.adFiltering == nil && self.adRecording == nil }
    public static func key(accountId: Int64, peerId: Int64) -> String { "\(accountId):\(peerId)" }
}
