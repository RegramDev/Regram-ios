import RGAppGroupIdentifier
import RGSimpleSettings // MARK: Regram
import RGNotificationRecovery // MARK: Regram
import Foundation
import PasscodeCore
import UserNotifications
import SwiftSignalKit
import Postbox
import TelegramCore
import BuildConfig
import OpenSSLEncryptionProvider
import TelegramUIPreferences
import WebPBinding
import LottieBinding
import GZip
import UIKit
import Intents
import PersistentStringHash
import CallKit
import AppLockState
import NotificationsPresentationData
import RangeSet
import ConvertOpusToAAC
import AvatarPlaceholderColors
import CoreServices
import ImageIO

private func rgCurrentGroupUserDefaults() -> UserDefaults? {
    return rgSharedUserDefaults()
}

// MARK: Regram
/// Whether a notification this extension wants to show *nothing* for has to be delivered as a
/// silenced notification instead of as empty content.
///
/// Telegram pushes far more than new messages: reading a chat on another device, editing, and
/// deleting all arrive here, and the extension answers them with an empty `NotificationContent`
/// meaning "display nothing". Dropping a notification that way requires
/// `com.apple.developer.usernotifications.filtering`; without it the system treats empty content as
/// nothing usable and falls back to **the original push payload**, whose alert is the server's
/// generic "You have a new message". That is why simply opening a group on desktop made this build
/// buzz on every read-receipt — including for messages the user had just sent themselves.
///
/// MARK: Regram — keep the existing path when the experiment is off.
private let RG_SILENCE_EMPTY_NOTIFICATIONS = !rgSignatureGrants(RGEntitlement.userNotificationsFiltering)
private let RG_RECOVERY_SILENCE_EMPTY_NOTIFICATIONS = !RGNotificationRecovery.filteringEligible(signatureDeclared: rgSignatureGrants(RGEntitlement.userNotificationsFiltering))
private var PINNED_MESSAGE_ACTION: String { rgCurrentGroupUserDefaults()?.string(forKey: "pinnedMessageNotifications") ?? "default" }
private var PINNED_MESSAGE_ACTION_EXCEPTIONS: [String: String] { (rgCurrentGroupUserDefaults()?.dictionary(forKey: "pinnedMessageNotificationsExceptions") as? [String: String]) ?? [:] }
private var MENTION_AND_REPLY_ACTION: String { rgCurrentGroupUserDefaults()?.string(forKey: "mentionsAndRepliesNotifications") ?? "default" }
private var MENTION_AND_REPLY_ACTION_EXCEPTIONS: [String: String] { (rgCurrentGroupUserDefaults()?.dictionary(forKey: "mentionsAndRepliesNotificationsExceptions") as? [String: String]) ?? [:] }

// MARK: Regram — notification settings must refresh when iOS reuses the extension process.
private struct RGNotificationPreferenceSnapshot {
    let pinnedAction: String
    let pinnedExceptions: [String: String]
    let mentionAction: String
    let mentionExceptions: [String: String]
    let filterEnabled: Bool
    let rules: [RGMessageFilterRule]
    let hiddenSenders: Set<Int64>
    let groupHiddenSenders: RGGroupMemberSelection // MARK: Regram
    let groupNotificationSenders: RGGroupMemberSelection // MARK: Regram
    let disabledChats: Set<Int64>

    init(defaults: UserDefaults?) {
        pinnedAction = defaults?.string(forKey: "pinnedMessageNotifications") ?? "default"
        pinnedExceptions = defaults?.dictionary(forKey: "pinnedMessageNotificationsExceptions") as? [String: String] ?? [:]
        mentionAction = defaults?.string(forKey: "mentionsAndRepliesNotifications") ?? "default"
        mentionExceptions = defaults?.dictionary(forKey: "mentionsAndRepliesNotificationsExceptions") as? [String: String] ?? [:]
        filterEnabled = defaults?.bool(forKey: "filterNotifications") ?? false
        rules = RGMessageFilter.decode(defaults?.string(forKey: "messageFilterRules") ?? "[]")
        hiddenSenders = Set((defaults?.stringArray(forKey: "blockedPeerIds") ?? []).compactMap(Int64.init))
        groupHiddenSenders = RGGroupMemberSelection(stored: defaults?.stringArray(forKey: "groupHiddenSenders") ?? []) // MARK: Regram
        groupNotificationSenders = RGGroupMemberSelection(stored: defaults?.stringArray(forKey: "groupNotificationSenders") ?? []) // MARK: Regram
        disabledChats = Set((defaults?.stringArray(forKey: "messageFilterDisabledPeerIds") ?? []).compactMap(Int64.init))
    }

    // MARK: Regram — use the same preference generation for hiding and member alerts.
    var memberPreferences: RGGroupMemberReminderPreferences {
        RGGroupMemberReminderPreferences(senders: groupNotificationSenders, groupHiddenSenders: groupHiddenSenders, hiddenSenders: hiddenSenders, rules: rules, disabledChats: disabledChats)
    }
}

private let queue = Queue()

private var installedSharedLogger = false

private func setupSharedLogger(rootPath: String, path: String) {
    if !installedSharedLogger {
        installedSharedLogger = true
        Logger.setSharedLogger(Logger(rootPath: rootPath, basePath: path))
    }
}

// MARK: Regram — bound every multipart buffer before upstream consumers allocate it.
private func rgBoundedNotificationFetch(_ source: Signal<MediaResourceDataFetchResult, MediaResourceDataFetchError>, budget: RGNotificationResourceBudget?, resource: TelegramMediaResource) -> Signal<MediaResourceDataFetchResult, MediaResourceDataFetchError> {
    guard let budget else { return source }
    return Signal { subscriber in
        guard budget.reserve(size: resource.size) else {
            subscriber.putError(.generic)
            return EmptyDisposable
        }
        let maximum = resource.size ?? RGNotificationResourceBudget.maximumResourceBytes
        let disposable = MetaDisposable()
        let received = Atomic<Int64>(value: 0)
        disposable.set(source.start(next: { value in
            var valid = true
            switch value {
            case let .dataPart(offset, data, range, _):
                valid = range.lowerBound >= 0 && range.upperBound <= Int64(data.count)
                if valid {
                    valid = RGNotificationResourceBudget.permitsChunk(offset: offset, count: data.count, lowerBound: Int(range.lowerBound), upperBound: Int(range.upperBound), maximumBytes: maximum)
                }
                if valid {
                    let chunkBytes = Int64(range.upperBound - range.lowerBound)
                    let total = received.modify { $0 + chunkBytes }
                    valid = total <= maximum
                }
            case .reset:
                let _ = received.swap(0)
            case let .resourceSizeUpdated(size):
                valid = size >= 0 && size <= maximum
            default:
                break
            }
            guard valid else { subscriber.putError(.generic); disposable.dispose(); return }
            subscriber.putNext(value)
        }, error: { subscriber.putError($0) }, completed: { subscriber.putCompletion() }))
        return disposable
    }
}

private func rgNotificationImageRepresentation(_ representations: [TelegramMediaImageRepresentation], recoveryEnabled: Bool) -> TelegramMediaImageRepresentation? {
    guard recoveryEnabled else { return largestImageRepresentation(representations) }
    let candidates = representations.filter {
        max($0.dimensions.width, $0.dimensions.height) <= 1280 && ($0.resource.size ?? 0) <= RGNotificationResourceBudget.maximumResourceBytes
    }.sorted { max($0.dimensions.width, $0.dimensions.height) < max($1.dimensions.width, $1.dimensions.height) }
    return candidates.first(where: { max($0.dimensions.width, $0.dimensions.height) >= 320 }) ?? candidates.last
}

private let accountAuxiliaryMethods = AccountAuxiliaryMethods(fetchResource: { account, resource, ranges, _ in
    return nil
}, fetchResourceMediaReferenceHash: { resource in
    return .single(nil)
}, prepareSecretThumbnailData: { _ in
    return nil
}, backgroundUpload: { _, _, _ in
    return .single(nil)
})

private func rootPathForBasePath(_ appGroupPath: String) -> String {
    return appGroupPath + "/telegram-data"
}

private let deviceColorSpace: CGColorSpace = {
    if #available(iOSApplicationExtension 9.3, iOS 9.3, *) {
        if let colorSpace = CGColorSpace(name: CGColorSpace.displayP3) {
            return colorSpace
        } else {
            return CGColorSpaceCreateDeviceRGB()
        }
    } else {
        return CGColorSpaceCreateDeviceRGB()
    }
}()

private func getSharedDevideGraphicsContextSettings() -> DeviceGraphicsContextSettings {
    struct OpaqueSettings {
        let rowAlignment: Int
        let bitsPerPixel: Int
        let bitsPerComponent: Int
        let opaqueBitmapInfo: CGBitmapInfo
        let colorSpace: CGColorSpace

        init(context: CGContext) {
            self.rowAlignment = context.bytesPerRow
            self.bitsPerPixel = context.bitsPerPixel
            self.bitsPerComponent = context.bitsPerComponent
            self.opaqueBitmapInfo = context.bitmapInfo
            if #available(iOS 10.0, *) {
                if UIScreen.main.traitCollection.displayGamut == .P3 {
                    self.colorSpace = CGColorSpace(name: CGColorSpace.displayP3) ?? context.colorSpace!
                } else {
                    self.colorSpace = context.colorSpace!
                }
            } else {
                self.colorSpace = context.colorSpace!
            }
            assert(self.rowAlignment == 32)
            assert(self.bitsPerPixel == 32)
            assert(self.bitsPerComponent == 8)
        }
    }

    struct TransparentSettings {
        let transparentBitmapInfo: CGBitmapInfo

        init(context: CGContext) {
            self.transparentBitmapInfo = context.bitmapInfo
        }
    }

    var opaqueSettings: OpaqueSettings?
    var transparentSettings: TransparentSettings?

    if #available(iOS 10.0, *) {
        let opaqueFormat = UIGraphicsImageRendererFormat()
        let transparentFormat = UIGraphicsImageRendererFormat()
        if #available(iOS 12.0, *) {
            opaqueFormat.preferredRange = .standard
            transparentFormat.preferredRange = .standard
        }
        opaqueFormat.opaque = true
        transparentFormat.opaque = false

        let opaqueRenderer = UIGraphicsImageRenderer(bounds: CGRect(origin: CGPoint(), size: CGSize(width: 1.0, height: 1.0)), format: opaqueFormat)
        let _ = opaqueRenderer.image(actions: { context in
            opaqueSettings = OpaqueSettings(context: context.cgContext)
        })

        let transparentRenderer = UIGraphicsImageRenderer(bounds: CGRect(origin: CGPoint(), size: CGSize(width: 1.0, height: 1.0)), format: transparentFormat)
        let _ = transparentRenderer.image(actions: { context in
            transparentSettings = TransparentSettings(context: context.cgContext)
        })
    } else {
        UIGraphicsBeginImageContextWithOptions(CGSize(width: 1.0, height: 1.0), true, 1.0)
        let refContext = UIGraphicsGetCurrentContext()!
        opaqueSettings = OpaqueSettings(context: refContext)
        UIGraphicsEndImageContext()

        UIGraphicsBeginImageContextWithOptions(CGSize(width: 1.0, height: 1.0), false, 1.0)
        let refCtxTransparent = UIGraphicsGetCurrentContext()!
        transparentSettings = TransparentSettings(context: refCtxTransparent)
        UIGraphicsEndImageContext()
    }

    return DeviceGraphicsContextSettings(
        rowAlignment: opaqueSettings!.rowAlignment,
        bitsPerPixel: opaqueSettings!.bitsPerPixel,
        bitsPerComponent: opaqueSettings!.bitsPerComponent,
        opaqueBitmapInfo: opaqueSettings!.opaqueBitmapInfo,
        transparentBitmapInfo: transparentSettings!.transparentBitmapInfo,
        colorSpace: opaqueSettings!.colorSpace
    )
}

public struct DeviceGraphicsContextSettings {
    public static let shared: DeviceGraphicsContextSettings = getSharedDevideGraphicsContextSettings()

    public let rowAlignment: Int
    public let bitsPerPixel: Int
    public let bitsPerComponent: Int
    public let opaqueBitmapInfo: CGBitmapInfo
    public let transparentBitmapInfo: CGBitmapInfo
    public let colorSpace: CGColorSpace

    public func bytesPerRow(forWidth width: Int) -> Int {
        let baseValue = self.bitsPerPixel * width / 8
        return (baseValue + 31) & ~0x1F
    }
}

private final class DrawingContext {
    let size: CGSize
    let scale: CGFloat
    let scaledSize: CGSize
    let bytesPerRow: Int
    private let bitmapInfo: CGBitmapInfo
    let length: Int
    let bytes: UnsafeMutableRawPointer
    private let data: Data
    private let context: CGContext

    private var hasGeneratedImage = false

    func withContext(_ f: (CGContext) -> ()) {
        let context = self.context

        context.translateBy(x: self.size.width / 2.0, y: self.size.height / 2.0)
        context.scaleBy(x: 1.0, y: -1.0)
        context.translateBy(x: -self.size.width / 2.0, y: -self.size.height / 2.0)

        f(context)

        context.translateBy(x: self.size.width / 2.0, y: self.size.height / 2.0)
        context.scaleBy(x: 1.0, y: -1.0)
        context.translateBy(x: -self.size.width / 2.0, y: -self.size.height / 2.0)
    }

    func withFlippedContext(_ f: (CGContext) -> ()) {
        f(self.context)
    }

    init(size: CGSize, scale: CGFloat = 1.0, opaque: Bool = false, clear: Bool = false) {
        assert(!size.width.isZero && !size.height.isZero)
        let size: CGSize = CGSize(width: max(1.0, size.width), height: max(1.0, size.height))

        let actualScale: CGFloat
        if scale.isZero {
            actualScale = 1.0
        } else {
            actualScale = scale
        }
        self.size = size
        self.scale = actualScale
        self.scaledSize = CGSize(width: size.width * actualScale, height: size.height * actualScale)

        self.bytesPerRow = DeviceGraphicsContextSettings.shared.bytesPerRow(forWidth: Int(self.scaledSize.width))

        self.length = self.bytesPerRow * Int(self.scaledSize.height)

        self.bytes = malloc(self.length)
        self.data = Data(bytesNoCopy: self.bytes, count: self.length, deallocator: .custom({ bytes, _ in
            free(bytes)
        }))

        if opaque {
            self.bitmapInfo = DeviceGraphicsContextSettings.shared.opaqueBitmapInfo
        } else {
            self.bitmapInfo = DeviceGraphicsContextSettings.shared.transparentBitmapInfo
        }

        self.context = CGContext(
            data: self.bytes,
            width: Int(self.scaledSize.width),
            height: Int(self.scaledSize.height),
            bitsPerComponent: 8,
            bytesPerRow: self.bytesPerRow,
            space: deviceColorSpace,
            bitmapInfo: self.bitmapInfo.rawValue,
            releaseCallback: nil,
            releaseInfo: nil
        )!
        self.context.scaleBy(x: self.scale, y: self.scale)

        if clear {
            memset(self.bytes, 0, self.length)
        }
    }

    func generateImage() -> UIImage? {
        if self.scaledSize.width.isZero || self.scaledSize.height.isZero {
            return nil
        }
        if self.hasGeneratedImage {
            preconditionFailure()
        }
        self.hasGeneratedImage = true

        guard let dataProvider = CGDataProvider(data: self.data as CFData) else {
            return nil
        }

        if let image = CGImage(
            width: Int(self.scaledSize.width),
            height: Int(self.scaledSize.height),
            bitsPerComponent: self.context.bitsPerComponent,
            bitsPerPixel: self.context.bitsPerPixel,
            bytesPerRow: self.context.bytesPerRow,
            space: DeviceGraphicsContextSettings.shared.colorSpace,
            bitmapInfo: self.context.bitmapInfo,
            provider: dataProvider,
            decode: nil,
            shouldInterpolate: true,
            intent: .defaultIntent
        ) {
            return UIImage(cgImage: image, scale: self.scale, orientation: .up)
        } else {
            return nil
        }
    }
}

private extension CGSize {
    func fitted(_ size: CGSize) -> CGSize {
        var fittedSize = self
        if fittedSize.width > size.width {
            fittedSize = CGSize(width: size.width, height: floor((fittedSize.height * size.width / max(fittedSize.width, 1.0))))
        }
        if fittedSize.height > size.height {
            fittedSize = CGSize(width: floor((fittedSize.width * size.height / max(fittedSize.height, 1.0))), height: size.height)
        }
        return fittedSize
    }
}

private func convertLottieImage(data: Data, size: CGSize, forceSquare: Bool) -> UIImage? {
    let decompressedData = TGGUnzipData(data, 512 * 1024) ?? data
    guard let animation = makeLottieInstance(data: decompressedData, fitzModifier: .none, colorReplacements: nil) else {
        return nil
    }
    let actualSize: CGSize
    if forceSquare {
        actualSize = animation.dimensions.fitted(size)
    } else {
        actualSize = size
    }
    let context = DrawingContext(size: actualSize, scale: 1.0, opaque: false, clear: true)
    animation.renderFrame(with: 0, into: context.bytes.assumingMemoryBound(to: UInt8.self), width: Int32(context.scaledSize.width), height: Int32(context.scaledSize.height), bytesPerRow: Int32(context.bytesPerRow))
    return context.generateImage()
}

private func testAvatarImage(size: CGSize) -> UIImage? {
    UIGraphicsBeginImageContextWithOptions(size, false, 2.0)
    let context = UIGraphicsGetCurrentContext()!

    context.beginPath()
    context.addEllipse(in: CGRect(x: 0.0, y: 0.0, width: size.width, height: size.height))
    context.clip()

    context.setFillColor(UIColor.red.cgColor)
    context.fill(CGRect(origin: CGPoint(), size: size))

    let image = UIGraphicsGetImageFromCurrentImageContext()
    UIGraphicsEndImageContext()
    return image
}

private func avatarRoundImage(size: CGSize, source: UIImage, isStory: Bool) -> UIImage? {
    UIGraphicsBeginImageContextWithOptions(size, false, 0.0)
    let context = UIGraphicsGetCurrentContext()

    if isStory {
        let lineWidth: CGFloat = 2.0
        context?.beginPath()
        context?.addEllipse(in: CGRect(origin: CGPoint(x: 0.0, y: 0.0), size: CGSize(width: size.width, height: size.height)).insetBy(dx: lineWidth * 0.5, dy: lineWidth * 0.5))
        context?.clip()
        
        let colors: [CGColor] = [
            UIColor(rgb: 0x34C76F).cgColor,
            UIColor(rgb: 0x3DA1FD).cgColor
        ]
        var locations: [CGFloat] = [0.0, 1.0]
        
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let gradient = CGGradient(colorsSpace: colorSpace, colors: colors as CFArray, locations: &locations)!
        
        context?.drawLinearGradient(gradient, start: CGPoint(x: 0.0, y: 0.0), end: CGPoint(x: 0.0, y: size.height), options: CGGradientDrawingOptions())
        
        context?.setBlendMode(.copy)
        context?.fillEllipse(in: CGRect(origin: CGPoint(), size: size).insetBy(dx: 2.0, dy: 2.0))
        
        context?.setBlendMode(.normal)
        context?.beginPath()
        context?.addEllipse(in: CGRect(x: 0.0, y: 0.0, width: size.width, height: size.height).insetBy(dx: 4.0, dy: 4.0))
        context?.clip()
        
        source.draw(in: CGRect(origin: CGPoint(), size: size).insetBy(dx: 4.0, dy: 4.0))
    } else {
        context?.beginPath()
        context?.addEllipse(in: CGRect(x: 0.0, y: 0.0, width: size.width, height: size.height))
        context?.clip()
        
        source.draw(in: CGRect(origin: CGPoint(), size: size))
    }

    let image = UIGraphicsGetImageFromCurrentImageContext()
    UIGraphicsEndImageContext()
    return image
}

private extension UIColor {
    convenience init(rgb: UInt32) {
        self.init(red: CGFloat((rgb >> 16) & 0xff) / 255.0, green: CGFloat((rgb >> 8) & 0xff) / 255.0, blue: CGFloat(rgb & 0xff) / 255.0, alpha: 1.0)
    }
}

/// The gradient of `peer`'s placeholder avatar, as the app's `AvatarNode` picks it (nil: none, drawn gray).
func notificationAvatarGradientIndex(peer: Peer, availableReplyColors: EngineAvailableColorOptions) -> Int? {
    return avatarPlaceholderGradientIndex(peer: EnginePeer(peer), availableReplyColors: availableReplyColors)
}

/// The cache key of a placeholder avatar: peers with the same letters can have different colours.
func notificationLettersAvatarCacheKey(letters: [String], gradientIndex: Int?, isStory: Bool) -> String {
    return "lettersAvatar3-\(avatarPlaceholderCacheKey(letters: letters, gradientIndex: gradientIndex))\(isStory ? "-story" : "")"
}

func avatarViewLettersImage(size: CGSize, peer: Peer, availableReplyColors: EngineAvailableColorOptions, letters: [String], isStory: Bool) -> UIImage? {
    UIGraphicsBeginImageContextWithOptions(size, false, 2.0)
    let context = UIGraphicsGetCurrentContext()

    context?.beginPath()
    if isStory {
        context?.addEllipse(in: CGRect(x: 0.0, y: 0.0, width: size.width, height: size.height).insetBy(dx: 4.0, dy: 4.0))
    } else {
        context?.addEllipse(in: CGRect(x: 0.0, y: 0.0, width: size.width, height: size.height))
    }
    context?.clip()

    let colorsArray = avatarPlaceholderColors(gradientIndex: notificationAvatarGradientIndex(peer: peer, availableReplyColors: availableReplyColors)).map(\.cgColor) as NSArray
    var locations: [CGFloat] = [1.0, 0.0]
    let gradient = CGGradient(colorsSpace: deviceColorSpace, colors: colorsArray, locations: &locations)!

    context?.drawLinearGradient(gradient, start: CGPoint(), end: CGPoint(x: 0.0, y: size.height), options: CGGradientDrawingOptions())

    context?.setBlendMode(.normal)

    let string = letters.count == 0 ? "" : (letters[0] + (letters.count == 1 ? "" : letters[1]))
    let attributedString = NSAttributedString(string: string, attributes: [NSAttributedString.Key.font: UIFont.systemFont(ofSize: 20.0), NSAttributedString.Key.foregroundColor: UIColor.white])

    let line = CTLineCreateWithAttributedString(attributedString)
    let lineBounds = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)

    let lineOffset = CGPoint(x: string == "B" ? 1.0 : 0.0, y: 0.0)
    let lineOrigin = CGPoint(x: floor(-lineBounds.origin.x + (size.width - lineBounds.size.width) / 2.0) + lineOffset.x, y: floor(-lineBounds.origin.y + (size.height - lineBounds.size.height) / 2.0))

    context?.translateBy(x: size.width / 2.0, y: size.height / 2.0)
    context?.scaleBy(x: 1.0, y: -1.0)
    context?.translateBy(x: -size.width / 2.0, y: -size.height / 2.0)

    context?.translateBy(x: lineOrigin.x, y: lineOrigin.y)
    if let context = context {
        CTLineDraw(line, context)
    }
    context?.translateBy(x: -lineOrigin.x, y: -lineOrigin.y)
    
    if isStory {
        context?.resetClip()
        
        let lineWidth: CGFloat = 2.0
        context?.setLineWidth(lineWidth)
        context?.addEllipse(in: CGRect(origin: CGPoint(x: size.width * 0.5, y: size.height * 0.5), size: CGSize(width: size.width, height: size.height)).insetBy(dx: lineWidth * 0.5, dy: lineWidth * 0.5))
        context?.replacePathWithStrokedPath()
        context?.clip()
        
        let colors: [CGColor] = [
            UIColor(rgb: 0x34C76F).cgColor,
            UIColor(rgb: 0x3DA1FD).cgColor
        ]
        var locations: [CGFloat] = [0.0, 1.0]
        
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let gradient = CGGradient(colorsSpace: colorSpace, colors: colors as CFArray, locations: &locations)!
        
        context?.drawLinearGradient(gradient, start: CGPoint(x: 0.0, y: 0.0), end: CGPoint(x: 0.0, y: size.height), options: CGGradientDrawingOptions())
    }

    let image = UIGraphicsGetImageFromCurrentImageContext()
    UIGraphicsEndImageContext()
    return image
}

private func avatarImage(path: String?, peer: Peer, availableReplyColors: EngineAvailableColorOptions, letters: [String], size: CGSize, isStory: Bool) -> UIImage {
    if let path = path, let image = UIImage(contentsOfFile: path), let roundImage = avatarRoundImage(size: size, source: image, isStory: isStory) {
        return roundImage
    } else {
        return avatarViewLettersImage(size: size, peer: peer, availableReplyColors: availableReplyColors, letters: letters, isStory: isStory)!
    }
}

private func storeTemporaryImage(path: String, fileExtension: String) -> String {
    let imagesPath = NSTemporaryDirectory() + "/aps-data"
    let _ = try? FileManager.default.createDirectory(at: URL(fileURLWithPath: imagesPath), withIntermediateDirectories: true, attributes: nil)

    let tempPath = imagesPath + "\(path.persistentHashValue).\(fileExtension)"
    if FileManager.default.fileExists(atPath: tempPath) {
        return tempPath
    }

    let _ = try? FileManager.default.copyItem(at: URL(fileURLWithPath: path), to: URL(fileURLWithPath: tempPath))

    return tempPath
}

@available(iOS 15.0, *)
private func peerAvatar(mediaBox: MediaBox, accountPeerId: PeerId, peer: Peer, availableReplyColors: EngineAvailableColorOptions, isStory: Bool) -> INImage? {
    if let resource = smallestImageRepresentation(peer.profileImageRepresentations)?.resource, let path = mediaBox.completedResourcePath(resource) {
        let cachedPath = mediaBox.cachedRepresentationPathForId(resource.id.stringRepresentation, representationId: "intents\(isStory ? "-story2" : "").png", keepDuration: .shortLived)
        if let _ = fileSize(cachedPath), !"".isEmpty {
            return INImage(url: URL(fileURLWithPath: storeTemporaryImage(path: cachedPath, fileExtension: "jpg")))
        } else {
            let image = avatarImage(path: path, peer: peer, availableReplyColors: availableReplyColors, letters: peer.displayLetters, size: CGSize(width: 50.0, height: 50.0), isStory: isStory)
            if let data = image.pngData() {
                let _ = try? FileManager.default.removeItem(atPath: cachedPath)
                let _ = try? data.write(to: URL(fileURLWithPath: cachedPath), options: .atomic)
            }

            return INImage(url: URL(fileURLWithPath: storeTemporaryImage(path: cachedPath, fileExtension: "jpg")))
        }
    }

    let cachedPath = mediaBox.cachedRepresentationPathForId(notificationLettersAvatarCacheKey(letters: peer.displayLetters, gradientIndex: notificationAvatarGradientIndex(peer: peer, availableReplyColors: availableReplyColors), isStory: isStory), representationId: "intents.png", keepDuration: .shortLived)
    if let _ = fileSize(cachedPath) {
        return INImage(url: URL(fileURLWithPath: storeTemporaryImage(path: cachedPath, fileExtension: "jpg")))
    } else {
        let image = avatarImage(path: nil, peer: peer, availableReplyColors: availableReplyColors, letters: peer.displayLetters, size: CGSize(width: 50.0, height: 50.0), isStory: isStory)
        if let data = image.pngData() {
            let _ = try? data.write(to: URL(fileURLWithPath: cachedPath), options: .atomic)
        }
        return INImage(url: URL(fileURLWithPath: storeTemporaryImage(path: cachedPath, fileExtension: "jpg")))
    }
}

@available(iOSApplicationExtension 10.0, iOS 10.0, *)
private struct NotificationContent: CustomStringConvertible {
    // MARK: Regram — immutable request policy is copied into each delivered model.
    var recoveryEnabled = false
    var recoveryPreferences: RGNotificationPreferenceSnapshot?
    var rgSilenceEmptyNotifications: Bool {
        recoveryEnabled ? RG_RECOVERY_SILENCE_EMPTY_NOTIFICATIONS : RG_SILENCE_EMPTY_NOTIFICATIONS
    }
    struct CustomEmoji {
        var range: Range<Int>
        var fileId: Int64
        
        init(range: Range<Int>, fileId: Int64) {
            self.range = range
            self.fileId = fileId
        }
    }
    
    var title: String?
    var subtitle: String?
    var body: String?
    var customEmoji: [CustomEmoji] = []
    var resolvedEmojiFiles: [Int64: String] = [:]
    var threadId: String?
    var sound: String?
    var badge: Int?
    var category: String?
    var userInfo: [AnyHashable: Any] = [:]
    var attachments: [UNNotificationAttachment] = []
    var silent = false
    // MARK: Regram
    var isEmpty: Bool
    // MARK: Regram — Nagram-style explicit control disposition survives polling.
    var dismissAfterDelivery = false
    // MARK: Regram — set only after a message has been resolved from the local postbox.
    var filteredByContentRule = false
    var isGroupMemberReminder = false // MARK: Regram
    var shouldSuppressAsEmptyControlNotification: Bool {
        return RGNotificationPolicy.shouldSuppress(markedControl: self.isEmpty || self.dismissAfterDelivery || self.forceIsEmpty, hasText: !(self.title ?? "").isEmpty || !(self.subtitle ?? "").isEmpty || !(self.body ?? "").isEmpty, hasAttachments: !self.attachments.isEmpty, hasSender: self.sender != nil)
    }
    var isMentionOrReply: Bool
    var isPinned: Bool = false
    // MARK: Regram
    /// Set when the push was encrypted for an auth key this install does not hold, i.e. it belongs to
    /// a *different session* of the same account — an earlier install that is still authorized.
    ///
    /// Telegram pushes once per registered session, and every session on a device shares one APNs
    /// token, so each stale session adds a duplicate of every message. Only the current session's key
    /// is in this postbox, so the duplicates cannot be decrypted and degrade to the server's generic
    /// "You have a new message" — the same alert, over and over, for messages the user can already
    /// read in the app.
    var isForeignSession: Bool = false
    var routingUnavailable = false // MARK: Regram — do not trust a badge from an unrecognized route.
    let chatId: Int64?
    /// The account this notification was delivered to, set only while more than one is signed
    /// in (see `notificationRecipientAccountName`).
    var recipientAccountName: String?

    struct Sender {
        var peerId: PeerId
        /// Without the recipient account or the muted marker, which `NotificationNames` adds.
        var name: String
        var contactIdentifier: String?
    }

    var sender: Sender?
    var senderImage: INImage?
    
    var isLockedMessage: String?
    
    // MARK: Regram — notification handling is independent of local feature subscriptions.
    init(isLockedMessage: String?, isEmpty: Bool = false, isMentionOrReply: Bool = false, chatId: Int64? = nil) {
        self.isLockedMessage = isLockedMessage
        self.isEmpty = isEmpty
        self.isMentionOrReply = isMentionOrReply
        self.chatId = chatId
    }

    var description: String {
        var string = "{"
        string += " title: \(String(describing: self.title))\n"
        string += " subtitle: \(String(describing: self.subtitle))\n"
        string += " body: \(String(describing: self.body)),\n"
        string += " threadId: \(String(describing: self.threadId)),\n"
        string += " sound: \(String(describing: self.sound)),\n"
        string += " badge: \(String(describing: self.badge)),\n"
        string += " category: \(String(describing: self.category)),\n"
        string += " userInfo: \(String(describing: self.userInfo)),\n"
        string += " senderImage: \(self.senderImage != nil ? "non-empty" : "empty"),\n"
        string += " isLockedMessage: \(String(describing: self.isLockedMessage)),\n"
        string += " attachments: \(self.attachments),\n"
        string += " resolvedEmojiFiles: \(self.resolvedEmojiFiles.count) files,\n"
        string += " isEmpty: \(self.isEmpty),\n"
        string += " chatId: \(String(describing: self.chatId)),\n"
        string += " isMentionOrReply: \(self.isMentionOrReply),\n"
        string += " isPinned: \(self.isPinned),\n"
        string += " forceIsEmpty: \(self.forceIsEmpty),\n"
        string += " isForeignSession: \(self.isForeignSession),\n"
        string += " forceIsSilent: \(self.forceIsSilent),\n"
        string += "}"
        return string
    }

    mutating func addSenderInfo(mediaBox: MediaBox, accountPeerId: PeerId, peer: Peer, availableReplyColors: EngineAvailableColorOptions, topicTitle: String?, contactIdentifier: String?, isStory: Bool) {
        if #available(iOS 15.0, *) {
            let image = peerAvatar(mediaBox: mediaBox, accountPeerId: accountPeerId, peer: peer, availableReplyColors: availableReplyColors, isStory: isStory)

            self.senderImage = image

            var name: String = peer.debugDisplayTitle
            if let topicTitle {
                name = "\(topicTitle) (\(name))"
            }
            self.sender = Sender(peerId: peer.id, name: name, contactIdentifier: contactIdentifier)
        }
    }

    @available(iOS 15.0, *)
    private func incomingMessageIntent(sender: Sender, senderName: String, groupName: String, body: String) -> INSendMessageIntent {
        var personNameComponents = PersonNameComponents()
        personNameComponents.nickname = senderName

        let senderPerson = INPerson(
            personHandle: INPersonHandle(value: "\(sender.peerId.toInt64())", type: .unknown),
            nameComponents: personNameComponents,
            displayName: senderName,
            image: self.senderImage,
            contactIdentifier: sender.contactIdentifier,
            customIdentifier: "\(sender.peerId.toInt64())",
            isMe: false,
            suggestionType: .none
        )
        let mePerson = INPerson(
            personHandle: INPersonHandle(value: "0", type: .unknown),
            nameComponents: nil,
            displayName: nil,
            image: nil,
            contactIdentifier: nil,
            customIdentifier: nil,
            isMe: true,
            suggestionType: .none
        )

        let intent = INSendMessageIntent(
            recipients: [mePerson],
            outgoingMessageType: .outgoingMessageText,
            content: body,
            speakableGroupName: INSpeakableString(spokenPhrase: groupName),
            conversationIdentifier: "\(sender.peerId.toInt64())",
            serviceName: nil,
            sender: senderPerson,
            attachments: nil
        )
        if let senderImage = self.senderImage {
            intent.setImage(senderImage, forParameterNamed: \.sender)
        }
        return intent
    }

    func generate() -> UNNotificationContent {
        var content = UNMutableNotificationContent()
        
        //Logger.shared.log("NotificationService", "Generating final content: \(self.description)")
        // MARK: Regram
        #if DEBUG
        print("body:\(content.body) silent:\(self.silent) isMentionOrReply:\(self.isMentionOrReply) MENTION_AND_REPLY_ACTION:\(MENTION_AND_REPLY_ACTION) isPinned:\(self.isPinned) PINNED_MESSAGE_ACTION:\(PINNED_MESSAGE_ACTION)" +  " forceIsEmpty:\(self.forceIsEmpty) forceIsSilent:\(self.forceIsSilent)")
        #endif
        // MARK: Regram — finish control/foreign pushes before expensive intent/media rendering.
        if self.recoveryEnabled, self.shouldSuppressAsEmptyControlNotification || self.isForeignSession {
            let filtered = self.rgSilenceEmptyNotifications ? RGNotificationRecovery.quietContent(badge: nil) : UNMutableNotificationContent()
            if !self.isForeignSession, let badge = self.badge { filtered.badge = badge as NSNumber }
            return filtered
        }
        if self.shouldSuppressAsEmptyControlNotification && !self.rgSilenceEmptyNotifications {
            // MARK: Regram — filtering forbids alert fields, but an unread count
            // computed by read/delete synchronization must still update the badge.
            let filtered = UNMutableNotificationContent()
            if let badge = self.badge { filtered.badge = badge as NSNumber }
            return filtered
        }
        // MARK: Regram
        if self.isForeignSession {
            if !self.rgSilenceEmptyNotifications {
                return UNNotificationContent()
            }
            // Empty content is still *delivered* without the entitlement — as a blank banner, which
            // is no quieter than the text it replaced. `.passive` is the one lever that works
            // unentitled: no banner, no sound, no vibration, filed straight into Notification Center.
            // The thread identifier is what `removeEmptyNotifications()` then finds it by, so the row
            // it leaves behind is cleaned up too and nothing is visible at all.
            content.title = " "
            content.threadIdentifier = "empty-notification"
            if #available(iOSApplicationExtension 15.0, iOS 15.0, *) {
                content.interruptionLevel = .passive
                content.relevanceScore = 0.0
            }
            content.sound = nil
            return content
        }

        let names = NotificationNames(title: self.title, senderName: self.sender?.name, silent: self.silent || self.forceIsSilent, /* MARK: Regram */ recipientAccountName: self.recipientAccountName)

        if let title = names.title {
            content.title = title
        }
        
        if let subtitle = self.subtitle {
            content.subtitle = subtitle
        }
        if let body = self.body {
            if #available(iOS 18.0, *) {
                // Not while locked: the locked message below replaces only `body`, and an `attributedBody` set
                // here would still show the message's text.
                if self.isLockedMessage == nil, !self.resolvedEmojiFiles.isEmpty {
                    let attributedString = NSMutableAttributedString(string: body)
                    
                    let sortedEmoji = self.customEmoji.sorted(by: { $0.range.lowerBound < $1.range.lowerBound })
                    
                    // An emoji repeated in the body is decoded once.
                    var images: [Int64: UIImage] = [:]
                    for emoji in sortedEmoji.reversed() {
                        if emoji.range.lowerBound < 0 || emoji.range.upperBound > attributedString.length {
                            continue
                        }
                        let image: UIImage
                        if let cachedImage = images[emoji.fileId] {
                            image = cachedImage
                        } else {
                            guard let filePath = self.resolvedEmojiFiles[emoji.fileId] else {
                                continue
                            }
                            guard let fileData = try? Data(contentsOf: URL(fileURLWithPath: filePath)) else {
                                continue
                            }
                            if let lottieImage = convertLottieImage(data: fileData, size: CGSize(width: 40.0, height: 40.0), forceSquare: false) {
                                image = lottieImage
                            } else if let webpImage = WebP.convert(fromWebP: fileData) {
                                image = webpImage
                            } else {
                                continue
                            }
                            images[emoji.fileId] = image
                        }
                        
                        let emojiRange = NSRange(location: emoji.range.lowerBound, length: emoji.range.upperBound - emoji.range.lowerBound)
                        let substring = attributedString.attributedSubstring(from: emojiRange)
                        
                        let glyph = try! Customoji.makeGlyph(from: image, description: substring.string, tileSizes: [40], cropToSquare: false)
                        let imageString = NSAttributedString(adaptiveImageGlyph: glyph, attributes: [:])
                        attributedString.replaceCharacters(in: emojiRange, with: "")
                        attributedString.insert(imageString, at: emojiRange.lowerBound)
                    }
                    content.setValue(attributedString, forKey: "attributedBody")
                } else {
                    content.body = body
                }
            } else {
                content.body = body
            }
        }
        
        if !content.title.isEmpty || !content.subtitle.isEmpty || !content.body.isEmpty {
            if let isLockedMessage = self.isLockedMessage {
                content.body = isLockedMessage
            }
        }
        
        if let threadId = self.threadId {
            content.threadIdentifier = threadId
        }
        if let sound = self.sound {
            content.sound = UNNotificationSound(named: UNNotificationSoundName(rawValue: sound))
        }
        // MARK: Regram — a selected member uses an ordinary audible notification, including in muted groups.
        if self.isGroupMemberReminder, #available(iOSApplicationExtension 15.0, *) {
            content.interruptionLevel = .active
            content.relevanceScore = 1.0
        }
        if let badge = self.badge {
            content.badge = badge as NSNumber
        }
        if let category = self.category {
            content.categoryIdentifier = category
        }
        if !self.userInfo.isEmpty {
            content.userInfo = self.userInfo
        }
        if self.isLockedMessage == nil {
            if !self.attachments.isEmpty {
                content.attachments = self.attachments
            }
        }

        if #available(iOS 15.0, *) {
            if self.isLockedMessage == nil, let sender = self.sender, let donatedSenderName = names.donatedSenderName, let displayedSenderName = names.displayedSenderName {
                let donatedIntent = self.incomingMessageIntent(sender: sender, senderName: donatedSenderName, groupName: donatedSenderName, body: content.body)

                // MARK: Regram — donate only when the running signature grants Siri.
                if rgSignatureGrants(RGEntitlement.siri) {
                    let interaction = INInteraction(intent: donatedIntent, response: nil)
                    interaction.direction = .incoming
                    interaction.donate(completion: nil)
                }

                // The system draws the notification from the intent it is updated from, not the
                // donated one, so only the drawn copy names the recipient account. The title is
                // drawn from the sender's name (measured on iOS 18.6 and 27); the group name carries
                // the account too, as the single intent's names always matched, for any presentation
                // that reads the group name instead.
                let displayedIntent: INSendMessageIntent
                if displayedSenderName == donatedSenderName {
                    displayedIntent = donatedIntent
                } else {
                    displayedIntent = self.incomingMessageIntent(sender: sender, senderName: displayedSenderName, groupName: displayedSenderName, body: content.body)
                }

                do {
                    content = try content.updating(from: displayedIntent) as! UNMutableNotificationContent
                } catch let e {
                    print("Exception: \(e)")
                }
            }
        }
        
        // MARK: Regram — content with nothing to show is silenced as well, whatever produced it: a call
        // already handed to CallKit, a payload that did not decrypt, an account that could not be
        // opened. Unentitled, blank content is not shown blank — the system falls back to the push's
        // own alert, the server's placeholder "You have a new message". `self.body` is checked too
        // because a body with inline emoji goes out as `attributedBody`, leaving `content.body` empty.
        let rgHasVisibleText = !content.title.isEmpty || !content.subtitle.isEmpty || !content.body.isEmpty || !(self.body ?? "").isEmpty
        if (self.shouldSuppressAsEmptyControlNotification || (!rgHasVisibleText && self.attachments.isEmpty && self.sender == nil)) && self.rgSilenceEmptyNotifications {
            // MARK: Regram — built from scratch rather than by blanking the title. A mention or
            // pinned-message notification the user disabled arrives here with its real text,
            // attachments and sender avatar already filled in, and the passive row stays in
            // Notification Center until the sweep removes it; if the extension is suspended first,
            // it stays there showing the message. Only the badge (read-state sync is the whole point
            // of these) and userInfo carry over.
            let silenced = self.recoveryEnabled ? RGNotificationRecovery.quietContent(badge: content.badge) : UNMutableNotificationContent()
            if !self.recoveryEnabled { silenced.title = " " }
            silenced.threadIdentifier = "empty-notification"
            if #available(iOSApplicationExtension 15.0, iOS 15.0, *) {
                silenced.interruptionLevel = .passive
                silenced.relevanceScore = 0.0
            }
            // `.passive` already suppresses sound, but it does not exist below iOS 15 and the push
            // may well carry one. A notification meant to be invisible must not chime.
            silenced.sound = nil
            // MARK: Regram — retain a badge computed from the current account
            // after read/delete updates. Never recover a control push's original badge.
            silenced.badge = content.badge
            if !self.recoveryEnabled && !self.isEmpty && !self.dismissAfterDelivery && !self.forceIsEmpty {
                silenced.userInfo = content.userInfo
            }
            content = silenced
        }
        
        if self.forceIsSilent {
            content.sound = nil
        }
        return content
    }
}

// MARK: Regram — cold account opens may temporarily fail while the app publishes
// its database. Retry the same account within the extension's bounded time budget.
private func rgStandaloneStateManagerWithRetry(queue: Queue, accountManager: AccountManager<TelegramAccountManagerTypes>, networkArguments: NetworkInitializationArguments, id: AccountRecordId, encryptionParameters: ValueBoxEncryptionParameters, rootPath: String, auxiliaryMethods: AccountAuxiliaryMethods, recoveryEnabled: Bool = false, attempt: Int = 1) -> Signal<AccountStateManager?, NoError> {
    return standaloneStateManager(accountManager: accountManager, networkArguments: networkArguments, id: id, encryptionParameters: encryptionParameters, rootPath: rootPath, auxiliaryMethods: auxiliaryMethods, notificationOpen: recoveryEnabled)
    |> mapToSignal { stateManager in
        guard stateManager == nil, attempt < RGNotificationPolicy.maximumStartupAttempts else { return .single(stateManager) }
        return Signal<AccountStateManager?, NoError>.complete()
        |> delay(RGNotificationPolicy.retryDelay(attempt: attempt), queue: queue)
        |> then(rgStandaloneStateManagerWithRetry(queue: queue, accountManager: accountManager, networkArguments: networkArguments, id: id, encryptionParameters: encryptionParameters, rootPath: rootPath, auxiliaryMethods: auxiliaryMethods, recoveryEnabled: recoveryEnabled, attempt: attempt + 1))
    }
}

// MARK: Regram — account records are an in-memory atomic-state snapshot.
// Reopen metadata after a routing miss to see writes made by the main app.
private typealias RGNotificationAccountSnapshot = (AccountManager<TelegramAccountManagerTypes>, AccountRecordsView<TelegramAccountManagerTypes>, AccountSharedDataView<TelegramAccountManagerTypes>)
private func rgNotificationAccountSnapshot(accountManager: AccountManager<TelegramAccountManagerTypes>, keyId: Data?, queue: Queue, recoveryEnabled: Bool = false, attempt: Int = 1) -> Signal<RGNotificationAccountSnapshot, NoError> {
    return combineLatest(queue: queue, accountManager.accountRecords(), accountManager.sharedData(keys: [ApplicationSpecificSharedDataKeys.inAppNotificationSettings, ApplicationSpecificSharedDataKeys.voiceCallSettings, ApplicationSpecificSharedDataKeys.automaticMediaDownloadSettings, SharedDataKeys.loggingSettings]))
    |> take(1)
    |> mapToSignal { records, sharedData in
        let matched = keyId != nil && records.records.contains { record in
            record.attributes.contains { attribute in
                if case let .backupData(backup) = attribute { return backup.data?.notificationEncryptionKeyId == keyId }
                return false
            }
        }
        guard keyId != nil, !matched, attempt < RGNotificationPolicy.maximumStartupAttempts else { return .single((accountManager, records, sharedData)) }
        return Signal<RGNotificationAccountSnapshot, NoError>.complete()
        |> delay(RGNotificationPolicy.retryDelay(attempt: attempt), queue: queue)
        |> then(deferred {
            // MARK: Regram — refresh protected metadata without a fatal initializer.
            if recoveryEnabled {
                return (openNotificationAccountManager(basePath: accountManager.basePath) as Signal<AccountManager<TelegramAccountManagerTypes>?, NoError>)
                |> mapToSignal { refreshed in
                    rgNotificationAccountSnapshot(accountManager: refreshed ?? accountManager, keyId: keyId, queue: queue, recoveryEnabled: true, attempt: attempt + 1)
                }
            }
            // MARK: Regram — reopening metadata must use the same passcode setup as initial startup.
            let refreshedManager: AccountManager<TelegramAccountManagerTypes> = setupAccountManager(basePath: accountManager.basePath, isTemporary: true, isReadOnly: false, useCaches: false, removeDatabaseOnError: false)
            return rgNotificationAccountSnapshot(accountManager: refreshedManager, keyId: keyId, queue: queue, recoveryEnabled: recoveryEnabled, attempt: attempt + 1)
        })
    }
}

private func getCurrentRenderedTotalUnreadCount(accountManager: AccountManager<TelegramAccountManagerTypes>, postbox: Postbox) -> Signal<(Int32, RenderedTotalUnreadCountType), NoError> {
    let counters = postbox.transaction { transaction -> ChatListTotalUnreadState in
        return transaction.getTotalUnreadState(groupId: .root)
    }
    return combineLatest(
        accountManager.sharedData(keys: [ApplicationSpecificSharedDataKeys.inAppNotificationSettings])
        |> take(1),
        counters
    )
    |> map { sharedData, totalReadCounters -> (Int32, RenderedTotalUnreadCountType) in
        let inAppSettings: InAppNotificationSettings
        if let value = sharedData.entries[ApplicationSpecificSharedDataKeys.inAppNotificationSettings]?.get(InAppNotificationSettings.self) {
            inAppSettings = value
        } else {
            inAppSettings = .defaultSettings
        }
        let type: RenderedTotalUnreadCountType
        switch inAppSettings.totalUnreadCountDisplayStyle {
            case .filtered:
                type = .filtered
        }
        return (totalReadCounters.count(for: inAppSettings.totalUnreadCountDisplayStyle.category, in: inAppSettings.totalUnreadCountDisplayCategory.statsType, with: inAppSettings.totalUnreadCountIncludeTags), type)
    }
}

@available(iOSApplicationExtension 10.0, iOS 10.0, *)
private final class NotificationServiceHandler {
    private let queue: Queue
    private var accountManager: AccountManager<TelegramAccountManagerTypes>
    private let encryptionParameters: ValueBoxEncryptionParameters
    private var stateManager: AccountStateManager?

    private let notificationKeyDisposable = MetaDisposable()
    private let pollDisposable = MetaDisposable()
    // Handler creation is, for practical purposes, when the system's ~30 s extension
    // budget started ticking; the connection deadline on the poll path counts from here.
    private let startTimestamp: CFAbsoluteTime

    init?(queue: Queue, episode: String, updateCurrentContent: @escaping (NotificationContent) -> Void, completed: @escaping () -> Void, requestIdentifier: String, payload: [AnyHashable: Any], recoveryEnabled: Bool, preparedAccountManager: AccountManager<TelegramAccountManagerTypes>?, receivedAt: CFAbsoluteTime, recoveryPreferences: RGNotificationPreferenceSnapshot?) {
        //debug_linker_fail_test()
        let recoveryBudget: RGNotificationResourceBudget? = recoveryEnabled ? RGNotificationResourceBudget() : nil
        self.queue = queue
        self.startTimestamp = recoveryEnabled ? receivedAt : CFAbsoluteTimeGetCurrent()

        // In the extension, database BEGIN/COMMIT/step failures must crash (the system then
        // falls back to displaying the unmodified push) instead of failing silently: silent
        // failures under cross-process lock contention produce non-atomic writes and pin the
        // account state, turning the difference polling loop into an infinite livelock.
        setValueBoxStrictErrorHandling(true)

        guard let appBundleIdentifier = Bundle.main.bundleIdentifier, let lastDotRange = appBundleIdentifier.range(of: ".", options: [.backwards]) else {
            return nil
        }

        let baseAppBundleId = String(appBundleIdentifier[..<lastDotRange.lowerBound])
        let buildConfig = BuildConfig(baseAppBundleId: baseAppBundleId)

        let apiId: Int32 = buildConfig.apiId
        let apiHash: String = buildConfig.apiHash
        let languagesCategory = "ios"

        // MARK: Regram — resolve the same App Group as the main app.
        let appGroupName = rgAppGroupIdentifier()
        guard (try? PasscodeEnvironment.shared.configure(PasscodeConfiguration(appGroupIdentifier: appGroupName, processRole: .appExtension))) != nil else {
            return nil
        }
        let maybeAppGroupUrl = rgDataContainerURL()

        guard let appGroupUrl = maybeAppGroupUrl else {
            return nil
        }

        let rootPath = rootPathForBasePath(appGroupUrl.path)

        TempBox.initializeShared(basePath: rootPath, processType: "notification", launchSpecificId: Int64.random(in: Int64.min ... Int64.max))

        let logsPath = rootPath + "/logs/notification-logs"
        let _ = try? FileManager.default.createDirectory(atPath: logsPath, withIntermediateDirectories: true, attributes: nil)

        setupSharedLogger(rootPath: logsPath, path: logsPath)
        
        Logger.shared.log("NotificationService \(episode)", "Started handling notification")

        initializeAccountManagement()

        let appVersion = (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "unknown"

        if recoveryEnabled {
            guard let preparedAccountManager else { return nil }
            self.accountManager = preparedAccountManager
        } else {
            self.accountManager = setupAccountManager(basePath: rootPath + "/accounts-metadata", isTemporary: true, isReadOnly: false, useCaches: false, removeDatabaseOnError: false)
        }

        // MARK: Regram — retry protected/missing key reads instead of overwriting the shared key.
        let deviceSpecificEncryptionParameters: DeviceSpecificEncryptionParameters
        if recoveryEnabled {
            guard let parameters = BuildConfig.notificationEncryptionParameters(rootPath: rootPath) else { return nil }
            deviceSpecificEncryptionParameters = parameters
        } else {
            deviceSpecificEncryptionParameters = BuildConfig.deviceSpecificEncryptionParameters(rootPath, baseAppBundleId: baseAppBundleId)
        }
        self.encryptionParameters = ValueBoxEncryptionParameters(forceEncryptionIfNoSet: false, key: ValueBoxEncryptionParameters.Key(data: deviceSpecificEncryptionParameters.key)!, salt: ValueBoxEncryptionParameters.Salt(data: deviceSpecificEncryptionParameters.salt)!)
        
        // MARK: Regram — never block the extension queue on a metadata transaction.
        // Apply persisted logging settings with the account snapshot below.
        var loggingSettings = LoggingSettings.defaultSettings
        if buildConfig.isInternalBuild {
            loggingSettings = LoggingSettings(logToFile: true, logToConsole: false, redactSensitiveData: true)
        }
        Logger.shared.logToFile = loggingSettings.logToFile
        Logger.shared.logToConsole = loggingSettings.logToConsole
        Logger.shared.redactSensitiveData = loggingSettings.redactSensitiveData

        let networkArguments = NetworkInitializationArguments(apiId: apiId, apiHash: apiHash, languagesCategory: languagesCategory, appVersion: appVersion, voipMaxLayer: 0, voipVersions: [], appData: .single(buildConfig.bundleData(withAppToken: nil, tokenType: nil, tokenEnvironment: nil, signatureDict: nil)), externalRequestVerificationStream: .never(), externalRecaptchaRequestVerification: { _, _ in return .never() }, autolockDeadine: .single(nil), encryptionProvider: OpenSSLEncryptionProvider(), deviceModelName: nil, useBetaFeatures: !buildConfig.isAppStoreBuild, isICloudEnabled: false)
        
        let isLockedMessage: String?
        let isLockedStoryMessage: String?
        // MARK: Regram — a removed managed app passcode must not leave a stale privacy preview.
        // Legacy/unavailable credential information remains fail-closed.
        var rgHasConfiguredPasscode: Bool?
        if recoveryEnabled { do {
            if let managed = try PasscodeCredentialStore.shared.managedReferenceForNotification(timeout: 0.3) {
                rgHasConfiguredPasscode = managed != nil
            }
        } catch { } }
        // MARK: Regram — unreadable lock metadata is private until explicitly known to be removed.
        let lockState = (try? Data(contentsOf: URL(fileURLWithPath: appLockStatePath(rootPath: rootPath)))).flatMap { try? JSONDecoder().decode(LockState.self, from: $0) }
        let fileSaysLocked = lockState.map { isAppLocked(state: $0) } ?? (recoveryEnabled && rgHasConfiguredPasscode != false)
        if RGNotificationRecovery.shouldUseLockedPreview(fileSaysLocked: fileSaysLocked, hasConfiguredPasscode: rgHasConfiguredPasscode) {
            if let notificationsPresentationData = try? Data(contentsOf: URL(fileURLWithPath: notificationsPresentationDataPath(rootPath: rootPath))), let notificationsPresentationDataValue = try? JSONDecoder().decode(NotificationsPresentationData.self, from: notificationsPresentationData) {
                isLockedMessage = notificationsPresentationDataValue.applicationLockedMessageString
                isLockedStoryMessage = notificationsPresentationDataValue.applicationLockedStoryString ?? notificationsPresentationDataValue.applicationLockedMessageString
            } else {
                isLockedMessage = "You have a new message"
                isLockedStoryMessage = "You have a new story"
            }
        } else {
            isLockedMessage = nil
            isLockedStoryMessage = nil
        }
        
        let incomingCallMessage: String
        if let notificationsPresentationData = try? Data(contentsOf: URL(fileURLWithPath: notificationsPresentationDataPath(rootPath: rootPath))), let notificationsPresentationDataValue = try? JSONDecoder().decode(NotificationsPresentationData.self, from: notificationsPresentationData) {
            incomingCallMessage = notificationsPresentationDataValue.incomingCallString
        } else {
            incomingCallMessage = "is calling you"
        }

        Logger.shared.log("NotificationService \(episode)", "Begin processing payload")

        guard var encryptedPayload = payload["p"] as? String else {
            Logger.shared.log("NotificationService \(episode)", "Invalid payload 1")
            return nil
        }
        encryptedPayload = encryptedPayload.replacingOccurrences(of: "-", with: "+")
        encryptedPayload = encryptedPayload.replacingOccurrences(of: "_", with: "/")
        while encryptedPayload.count % 4 != 0 {
            encryptedPayload.append("=")
        }
        guard let payloadData = Data(base64Encoded: encryptedPayload) else {
            Logger.shared.log("NotificationService \(episode)", "Invalid payload 2")
            return nil
        }
        // MARK: Regram — reject truncated headers/ciphertext before decryption's
        // fixed-range reads can terminate the extension instead of completing it.
        guard RGNotificationPolicy.isPlausibleEncryptedPayload(byteCount: payloadData.count) else {
            Logger.shared.log("NotificationService \(episode)", "Invalid encrypted payload size")
            return nil
        }

        let _ = (rgNotificationAccountSnapshot(accountManager: self.accountManager, keyId: notificationPayloadKeyId(data: payloadData), queue: self.queue, recoveryEnabled: recoveryEnabled)
        |> deliverOn(self.queue)).start(next: { [weak self] accountManager, records, sharedData in
            // MARK: Regram — account opens and unread counts use the same fresh snapshot.
            self?.accountManager = accountManager
            // MARK: Regram — settings are optional; their read must not block startup.
            if let loggingSettings = sharedData.entries[SharedDataKeys.loggingSettings]?.get(LoggingSettings.self) {
                Logger.shared.logToFile = loggingSettings.logToFile
                Logger.shared.logToConsole = loggingSettings.logToConsole
                Logger.shared.redactSensitiveData = loggingSettings.redactSensitiveData
            }
            var recordId: AccountRecordId?
            var isCurrentAccount: Bool = false
            
//            var automaticMediaDownloadSettings: MediaAutoDownloadSettings
//            if let value = sharedData.entries[ApplicationSpecificSharedDataKeys.automaticMediaDownloadSettings]?.get(MediaAutoDownloadSettings.self) {
//                automaticMediaDownloadSettings = value
//            } else {
//                automaticMediaDownloadSettings = MediaAutoDownloadSettings.defaultSettings
//            }
            let shouldSynchronizeState = true//automaticMediaDownloadSettings.energyUsageSettings.synchronizeInBackground

            if let keyId = notificationPayloadKeyId(data: payloadData) {
                outer: for listRecord in records.records {
                    for attribute in listRecord.attributes {
                        if case let .backupData(backupData) = attribute {
                            if let notificationEncryptionKeyId = backupData.data?.notificationEncryptionKeyId {
                                if keyId == notificationEncryptionKeyId {
                                    recordId = listRecord.id
                                    isCurrentAccount = records.currentRecord?.id == listRecord.id
                                    break outer
                                }
                            }
                        }
                    }
                }
            }

            let inAppNotificationSettings = sharedData.entries[ApplicationSpecificSharedDataKeys.inAppNotificationSettings]?.get(InAppNotificationSettings.self) ?? InAppNotificationSettings.defaultSettings
            
            let voiceCallSettings: VoiceCallSettings
            if let value = sharedData.entries[ApplicationSpecificSharedDataKeys.voiceCallSettings]?.get(VoiceCallSettings.self) {
                voiceCallSettings = value
            } else {
                voiceCallSettings = VoiceCallSettings.defaultSettings
            }

            guard let strongSelf = self, let recordId = recordId else {
                Logger.shared.log("NotificationService \(episode)", "Couldn't find a matching decryption key")

                var content = NotificationContent(isLockedMessage: nil)
                // MARK: Regram — the key id matched no account record, so this push was encrypted for
                // a session that is not this install. Guarded on `recordId` rather than on reaching
                // this branch at all: a nil `self` means the extension is being torn down, which says
                // nothing about who the push belongs to.
                // MARK: Regram — a routing miss can be a temporarily unpublished local record.
                // It is not proof that an account should be removed or logged out.
                content.isForeignSession = recordId == nil && !recoveryEnabled
                content.routingUnavailable = recoveryEnabled && recordId == nil
                updateCurrentContent(content)
                completed()

                return
            }

            let _ = (rgStandaloneStateManagerWithRetry(
                queue: strongSelf.queue,
                accountManager: strongSelf.accountManager,
                networkArguments: networkArguments,
                id: recordId,
                encryptionParameters: strongSelf.encryptionParameters,
                rootPath: rootPath,
                auxiliaryMethods: accountAuxiliaryMethods,
                recoveryEnabled: recoveryEnabled
            )
            |> deliverOn(strongSelf.queue)).start(next: { stateManager in
                guard let strongSelf = self else {
                    return
                }
                guard let stateManager = stateManager else {
                    Logger.shared.log("NotificationService \(episode)", "Didn't receive stateManager")

                    let content = NotificationContent(isLockedMessage: nil)
                    updateCurrentContent(content)
                    completed()
                    return
                }
                strongSelf.stateManager = stateManager
                
                let accountPeerId = stateManager.accountPeerId
                
                let settings = stateManager.postbox.transaction { transaction -> NotificationSoundList? in
                    return _internal_cachedNotificationSoundList(transaction: transaction)
                }

                // Read up front so that the first content handed over, the one shown if the
                // extension runs out of time, already names the account. Only when it is named:
                // every transaction here takes the database write lock the app may hold.
                let recipientAccountName: Signal<String?, NoError>
                if notificationsNameRecipientAccount(records: records.records, notificationsFromAllAccounts: inAppNotificationSettings.displayNotificationsFromAllAccounts, isCurrentAccount: isCurrentAccount) {
                    recipientAccountName = stateManager.postbox.transaction { transaction -> String? in
                        return notificationRecipientAccountName(accountPeer: transaction.getPeer(accountPeerId).flatMap(EnginePeer.init))
                    }
                } else {
                    recipientAccountName = .single(nil)
                }

                strongSelf.notificationKeyDisposable.set((combineLatest(queue: strongSelf.queue,
                    existingMasterNotificationsKey(postbox: stateManager.postbox),
                    settings,
                    recipientAccountName
                ) |> deliverOn(strongSelf.queue)).start(next: { notificationsKey, notificationSoundList, recipientAccountName in
                    guard let strongSelf = self else {
                        let content = NotificationContent(isLockedMessage: nil)
                        updateCurrentContent(content)
                        completed()

                        return
                    }
                    guard let notificationsKey = notificationsKey, notificationsKey.data.count >= 128 else { // MARK: Regram
                        Logger.shared.log("NotificationService \(episode)", "Didn't receive decryption key")

                        let content = NotificationContent(isLockedMessage: nil)
                        updateCurrentContent(content)
                        completed()

                        return
                    }
                    guard let decryptedPayload = decryptedNotificationPayload(key: notificationsKey, data: payloadData) else {
                        Logger.shared.log("NotificationService \(episode)", "Couldn't decrypt payload")

                        let content = NotificationContent(isLockedMessage: nil)
                        updateCurrentContent(content)
                        completed()

                        return
                    }
                    guard let payloadJson = try? JSONSerialization.jsonObject(with: decryptedPayload, options: []) as? [String: Any] else {
                        Logger.shared.log("NotificationService \(episode)", "Couldn't process payload as JSON")

                        let content = NotificationContent(isLockedMessage: nil)
                        updateCurrentContent(content)
                        completed()

                        return
                    }
                    let isMentionOrReply: Bool = payloadJson["mention"] as? String == "1"
                    var chatId: Int64? = nil
                    if let chatIdString = payloadJson["chat_id"] as? String {
                        chatId = Int64(chatIdString)
                    }

                    Logger.shared.log("NotificationService \(episode)", "Decrypted payload: \(payloadJson)")

                    var peerId: PeerId?
                    var messageId: MessageId.Id?
                    var storyId: Int32?
                    var mediaAttachment: Media?
                    // Commits the notification → message link Siri's announce flow looks up;
                    // the poll path runs it ahead of the fetch so the content is handed to the
                    // system only after the link is stored.
                    var recordNotificationLink: Signal<Never, NoError> = .complete()
                    var downloadNotificationSound: (file: TelegramMediaFile, path: String, fileName: String)?

                    var interactionAuthorId: PeerId?
                    var topicTitle: String?

                    struct CallData {
                        var id: Int64
                        var accessHash: Int64
                        var fromId: PeerId
                        var updates: String
                        var accountId: Int64
                        var peer: EnginePeer?
                        var localContactId: String?
                    }
                    
                    struct GroupCallData {
                        var id: Int64
                        var fromId: PeerId
                        var fromTitle: String
                        var memberCount: Int
                        var isVideo: Bool
                        var messageId: Int32
                        var accountId: Int64
                    }

                    var callData: CallData?
                    var groupCallData: GroupCallData?

                    if let messageIdString = payloadJson["msg_id"] as? String {
                        messageId = Int32(messageIdString)
                    }
                    if let storyIdString = payloadJson["story_id"] as? String {
                        storyId = Int32(storyIdString)
                    }

                    if let fromIdString = payloadJson["from_id"] as? String {
                        if let userIdValue = Int64(fromIdString) {
                            peerId = PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(userIdValue))
                        }
                    } else if let chatIdString = payloadJson["chat_id"] as? String {
                        if let chatIdValue = Int64(chatIdString) {
                            peerId = PeerId(namespace: Namespaces.Peer.CloudGroup, id: PeerId.Id._internalFromInt64Value(chatIdValue))
                        }
                    } else if let channelIdString = payloadJson["channel_id"] as? String {
                        if let channelIdValue = Int64(channelIdString) {
                            peerId = PeerId(namespace: Namespaces.Peer.CloudChannel, id: PeerId.Id._internalFromInt64Value(channelIdValue))
                        }
                    } else if let encryptionIdString = payloadJson["encryption_id"] as? String {
                        if let encryptionIdValue = Int64(encryptionIdString) {
                            peerId = PeerId(namespace: Namespaces.Peer.SecretChat, id: PeerId.Id._internalFromInt64Value(encryptionIdValue))
                        }
                    }
                    
                    #if DEBUG
                    if let locKey = payloadJson["loc-key"] as? String, locKey == "CONF_CALL_REQUEST" {
                    }
                    #endif

                    if let peerId, let locKey = payloadJson["loc-key"] as? String, (locKey == "CONF_CALL_REQUEST" || locKey == "CONF_VIDEOCALL_REQUEST"), let callIdString = payloadJson["call_id"] as? String, let messageIdString = payloadJson["msg_id"] as? String {
                        if let callId = Int64(callIdString), let messageId = Int32(messageIdString) {
                            if let fromTitle = payloadJson["call_conference_from"] as? String {
                                let isVideo = locKey == "CONF_VIDEOCALL_REQUEST"
                                var memberCount = 0
                                if let callParticipantsCountString = payloadJson["call_participants_cnt"] as? String, let callParticipantsCount = Int(callParticipantsCountString) {
                                    memberCount = callParticipantsCount
                                }
                                
                                groupCallData = GroupCallData(
                                    id: callId,
                                    fromId: peerId,
                                    fromTitle: fromTitle,
                                    memberCount: memberCount,
                                    isVideo: isVideo,
                                    messageId: messageId,
                                    accountId: recordId.int64
                                )
                            }
                        }
                    } else if let callIdString = payloadJson["call_id"] as? String, let callAccessHashString = payloadJson["call_ah"] as? String, let peerId = peerId, let updates = payloadJson["updates"] as? String {
                        if let callId = Int64(callIdString), let callAccessHash = Int64(callAccessHashString) {
                            var peer: EnginePeer?
                            
                            var updateString = updates
                            updateString = updateString.replacingOccurrences(of: "-", with: "+")
                            updateString = updateString.replacingOccurrences(of: "_", with: "/")
                            while updateString.count % 4 != 0 {
                                updateString.append("=")
                            }
                            if let updateData = Data(base64Encoded: updateString) {
                                if let callUpdate = AccountStateManager.extractIncomingCallUpdate(data: updateData) {
                                    peer = callUpdate.peer
                                }
                            }
                            
                            callData = CallData(
                                id: callId,
                                accessHash: callAccessHash,
                                fromId: peerId,
                                updates: updates,
                                accountId: recordId.int64,
                                peer: peer
                            )
                        }
                    }

                    enum Action {
                        case logout
                        case poll(peerId: PeerId, content: NotificationContent, messageId: MessageId?, reportDelivery: Bool, enableInlineEmoji: Bool)
                        case pollStories(peerId: PeerId, content: NotificationContent, storyId: Int32, isReaction: Bool)
                        case deleteMessage([MessageId])
                        case readReactions([MessageId])
                        case readMessage(MessageId)
                        case readStories(peerId: PeerId, maxId: Int32)
                        case call(CallData)
                        case groupCall(GroupCallData)
                    }

                    var action: Action?

                    if let callData = callData {
                        action = .call(callData)
                    } else if let groupCallData {
                        action = .groupCall(groupCallData)
                    } else if let locKey = payloadJson["loc-key"] as? String {
                        switch locKey {
                        case "SESSION_REVOKE":
                            action = .logout
                        case "MESSAGE_MUTED":
                            if let peerId = peerId {
                                action = .poll(peerId: peerId, content: NotificationContent(isLockedMessage: nil, isEmpty: true, isMentionOrReply: isMentionOrReply, chatId: chatId), messageId: nil, reportDelivery: false, enableInlineEmoji: false)
                            }
                        case "MESSAGE_DELETED":
                            if let peerId = peerId {
                                if let messageId = messageId {
                                    action = .deleteMessage([MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: messageId)])
                                } else if let messageIds = payloadJson["messages"] as? String {
                                    var messagesDeleted: [MessageId] = []
                                    for messageId in messageIds.split(separator: ",") {
                                        if let messageIdValue = Int32(messageId) {
                                            messagesDeleted.append(MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: messageIdValue))
                                        }
                                    }
                                    action = .deleteMessage(messagesDeleted)
                                }
                            }
                        case "READ_REACTION":
                            if let peerId {
                                if let messageId = messageId {
                                    action = .readReactions([MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: messageId)])
                                } else if let messageIds = payloadJson["messages"] as? String {
                                    var messages: [MessageId] = []
                                    for messageId in messageIds.split(separator: ",") {
                                        if let messageIdValue = Int32(messageId) {
                                            messages.append(MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: messageIdValue))
                                        }
                                    }
                                    action = .readReactions(messages)
                                }
                            }
                        case "READ_HISTORY":
                            if let peerId = peerId {
                                if let messageIdString = payloadJson["max_id"] as? String {
                                    if let maxId = Int32(messageIdString) {
                                        action = .readMessage(MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: maxId))
                                    }
                                }
                            }
                        case "READ_STORIES":
                            if let peerId = peerId {
                                if let storyIdString = payloadJson["max_id"] as? String {
                                    if let maxId = Int32(storyIdString) {
                                        action = .readStories(peerId: peerId, maxId: maxId)
                                    }
                                }
                            }
                        default:
                            break
                        }
                    } else {
                        if let aps = payloadJson["aps"] as? [String: Any], var peerId = peerId {
                            var content: NotificationContent = NotificationContent(isLockedMessage: isLockedMessage, isMentionOrReply: isMentionOrReply, chatId: chatId)
                            content.recipientAccountName = recipientAccountName
                            if let alert = aps["alert"] as? [String: Any] {
                                if let topicTitleValue = payloadJson["topic_title"] as? String {
                                    topicTitle = topicTitleValue
                                    if let title = alert["title"] as? String {
                                        content.title = "\(topicTitleValue) (\(title))"
                                    } else {
                                        content.title = topicTitleValue
                                    }
                                } else {
                                    content.title = alert["title"] as? String
                                }
                                content.subtitle = alert["subtitle"] as? String
                                content.body = alert["body"] as? String
                            } else if let alert = aps["alert"] as? String {
                                content.body = alert
                            } else {
                                completed()
                                return
                            }

                            var messageIdValue: MessageId?
                            if let messageId = messageId {
                                content.userInfo["msg_id"] = "\(messageId)"
                                interactionAuthorId = peerId
                                
                                messageIdValue = MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: messageId)
                            }
                            
                            var isReaction = false
                            if let category = aps["category"] as? String {
                                if peerId.isGroupOrChannel && ["r", "m"].contains(category) {
                                    content.category = "g\(category)"
                                } else {
                                    content.category = category
                                }
                                
                                if aps["r"] != nil || aps["react_emoji"] != nil {
                                    isReaction = true
                                    content.category = "t"
                                } else if payloadJson["r"] != nil || payloadJson["react_emoji"] != nil {
                                    isReaction = true
                                    content.category = "t"
                                }
                                
                                if category == "str" {
                                    isReaction = true
                                }

                                let _ = messageId
                            }
                            
                            if let storyId = storyId {
                                interactionAuthorId = peerId
                                if isReaction {
                                    peerId = accountPeerId
                                }
                                content.userInfo["story_id"] = "\(storyId)"
                            }

                            if peerId.namespace == Namespaces.Peer.CloudUser {
                                content.userInfo["from_id"] = "\(peerId.id._internalGetInt64Value())"
                            } else if peerId.namespace == Namespaces.Peer.CloudGroup {
                                content.userInfo["chat_id"] = "\(peerId.id._internalGetInt64Value())"
                            } else if peerId.namespace == Namespaces.Peer.CloudChannel {
                                content.userInfo["channel_id"] = "\(peerId.id._internalGetInt64Value())"
                            }

                            content.userInfo["peerId"] = "\(peerId.toInt64())"
                            content.userInfo["accountId"] = "\(recordId.int64)"
                            
                            if let silentString = payloadJson["silent"] as? String {
                                if let silentValue = Int(silentString), silentValue != 0 {
                                    content.silent = true
                                }
                            }
                            if var attachmentDataString = payloadJson["attachb64"] as? String {
                                attachmentDataString = attachmentDataString.replacingOccurrences(of: "-", with: "+")
                                attachmentDataString = attachmentDataString.replacingOccurrences(of: "_", with: "/")
                                while attachmentDataString.count % 4 != 0 {
                                    attachmentDataString.append("=")
                                }
                                if let attachmentData = Data(base64Encoded: attachmentDataString) {
                                    mediaAttachment = _internal_parseMediaAttachment(data: attachmentData)
                                }
                            }

                            if let threadId = aps["thread-id"] as? String {
                                content.threadId = threadId
                            }
                            if let topicIdValue = payloadJson["topic_id"] as? String, let topicId = Int(topicIdValue) {
                                if let threadId = content.threadId {
                                    content.threadId = "\(threadId):\(topicId)"
                                }
                                content.userInfo["threadId"] = Int32(clamping: topicId)
                            }

                            if let ringtoneString = aps["ringtone"] as? String, let fileId = Int64(ringtoneString) {
                                content.sound = "0.m4a"
                                if let notificationSoundList = notificationSoundList {
                                    for sound in notificationSoundList.sounds {
                                        if sound.file.fileId.id == fileId {
                                            let containerSoundsPath = appGroupUrl.path + "/Library/Sounds"
                                            let soundFileName = "\(fileId).mp3"
                                            let soundFilePath = containerSoundsPath + "/\(soundFileName)"
                                            
                                            if !FileManager.default.fileExists(atPath: soundFilePath) {
                                                let _ = try? FileManager.default.createDirectory(atPath: containerSoundsPath, withIntermediateDirectories: true, attributes: nil)
                                                if let filePath = stateManager.postbox.mediaBox.completedResourcePath(id: sound.file.resource.id, pathExtension: nil) {
                                                    let _ = try? FileManager.default.copyItem(atPath: filePath, toPath: soundFilePath)
                                                } else {
                                                    downloadNotificationSound = (sound.file, soundFilePath, soundFileName)
                                                }
                                            }
                                            
                                            content.sound = soundFileName
                                            break
                                        }
                                    }
                                }
                            } else if let sound = aps["sound"] as? String {
                                content.sound = sound
                            }

                            if let storyId {
                                if isReaction {
                                    content.category = "str"
                                } else {
                                    content.category = "st"
                                    content.isLockedMessage = isLockedStoryMessage
                                }
                                
                                action = .pollStories(peerId: peerId, content: content, storyId: storyId, isReaction: isReaction)
                            } else {
                                var reportDelivery = false
                                if let reportDeliveryUntilDate = aps["report_delivery_until_date"] as? String, let reportDeliveryUntilDateValue = Int32(reportDeliveryUntilDate) {
                                    let currentTime = Int32(CFAbsoluteTimeGetCurrent() + kCFAbsoluteTimeIntervalSince1970)
                                    if reportDeliveryUntilDateValue > currentTime {
                                        reportDelivery = true
                                    }
                                }
                                var enableInlineEmoji = true
                                if let _ = aps["_ddie"] {
                                    enableInlineEmoji = false
                                }
                                action = .poll(peerId: peerId, content: content, messageId: messageIdValue, reportDelivery: reportDelivery, enableInlineEmoji: enableInlineEmoji)

                                // Siri's announce flow asks the intents extension for the message
                                // behind a delivered notification by the request identifier the
                                // system assigned to it. That identifier exists only here. Reactions
                                // are left out: their category never routes through the search
                                // intent, and the link would read the reacted-to message as new.
                                if let messageIdValue, !isReaction {
                                    recordNotificationLink = stateManager.postbox.transaction { transaction -> Void in
                                        _internal_setNotificationRequestMessageId(transaction: transaction, requestIdentifier: requestIdentifier, messageId: messageIdValue)
                                    }
                                    |> ignoreValues
                                }
                            }

                            updateCurrentContent(content)
                        } else if let aps = payloadJson["aps"] as? [String: Any], let url = payloadJson["url"] as? String {
                            var content: NotificationContent = NotificationContent(isLockedMessage: nil)
                            content.recipientAccountName = recipientAccountName
                            content.userInfo["url"] = url
                            content.userInfo["peerId"] = "777000"
                            content.userInfo["accountId"] = "\(recordId.int64)"
                            if let sound = aps["sound"] as? String {
                                content.sound = sound
                            }
                            if let alert = aps["alert"] as? [String: Any] {
                                if let topicTitleValue = payloadJson["topic_title"] as? String {
                                    topicTitle = topicTitleValue
                                    if let title = alert["title"] as? String {
                                        content.title = "\(topicTitleValue) (\(title))"
                                    } else {
                                        content.title = topicTitleValue
                                    }
                                } else {
                                    content.title = alert["title"] as? String
                                }
                                content.subtitle = alert["subtitle"] as? String
                                content.body = alert["body"] as? String
                            } else if let alert = aps["alert"] as? String {
                                content.body = alert
                            } else {
                                // MARK: Regram — nothing to say: silence it rather than invent the placeholder.
                                content.isEmpty = true
                            }
                            updateCurrentContent(content)
                            completed()
                            return
                        }
                    }

                    if let action = action {
                        switch action {
                        case let .call(callData):
                            if let stateManager = strongSelf.stateManager {
                                let content = NotificationContent(isLockedMessage: nil)
                                updateCurrentContent(content)
                                
                                let _ = (stateManager.postbox.transaction { transaction -> String? in
                                    if let peer = transaction.getPeer(callData.fromId) as? TelegramUser {
                                        return peer.phone
                                    } else {
                                        return nil
                                    }
                                }).start(next: { phoneNumber in
                                    var voipPayload: [AnyHashable: Any] = [
                                        "call_id": "\(callData.id)",
                                        "call_ah": "\(callData.accessHash)",
                                        "from_id": "\(callData.fromId.id._internalGetInt64Value())",
                                        "updates": callData.updates,
                                        "accountId": "\(callData.accountId)"
                                    ]
                                    if let phoneNumber = phoneNumber {
                                        voipPayload["phoneNumber"] = phoneNumber
                                    }

                                    if #available(iOS 14.5, *), voiceCallSettings.enableSystemIntegration {
                                        Logger.shared.log("NotificationService \(episode)", "Will report voip notification")
                                        let content = NotificationContent(isLockedMessage: nil)
                                        updateCurrentContent(content)
                                        
                                        CXProvider.reportNewIncomingVoIPPushPayload(voipPayload, completion: { error in
                                            Logger.shared.log("NotificationService \(episode)", "Did report voip notification, error: \(String(describing: error))")
                                            // MARK: Regram — rejected CallKit handoff is still a real incoming call.
                                            if recoveryEnabled, error != nil {
                                                var fallback = NotificationContent(isLockedMessage: isLockedMessage)
                                                fallback.recipientAccountName = recipientAccountName
                                                fallback.title = callData.peer?.debugDisplayTitle
                                                fallback.body = incomingCallMessage
                                                updateCurrentContent(fallback)
                                            }
                                            completed()
                                        })
                                    } else {
                                        var content = NotificationContent(isLockedMessage: nil)
                                        content.recipientAccountName = recipientAccountName
                                        if let peer = callData.peer {
                                            content.title = peer.debugDisplayTitle
                                            content.body = incomingCallMessage
                                        } else {
                                            content.body = "Incoming Call"
                                        }
                                        
                                        updateCurrentContent(content)
                                        completed()
                                    }
                                })
                            }
                        case let .groupCall(groupCallData):
                            if let stateManager = strongSelf.stateManager {
                                let content = NotificationContent(isLockedMessage: nil)
                                updateCurrentContent(content)
                                
                                let _ = (stateManager.postbox.transaction { transaction -> TelegramUser? in
                                    return transaction.getPeer(groupCallData.fromId) as? TelegramUser
                                }).start(next: { fromPeer in
                                    var voipPayload: [AnyHashable: Any] = [
                                        "group_call_id": "\(groupCallData.id)",
                                        "msg_id": "\(groupCallData.messageId)",
                                        "video": "\(groupCallData.isVideo ? 1 : 0)",
                                        "member_count": "\(groupCallData.memberCount)",
                                        "from_id": "\(groupCallData.fromId.id._internalGetInt64Value())",
                                        "from_title": groupCallData.fromTitle,
                                        "accountId": "\(groupCallData.accountId)"
                                    ]
                                    if let phoneNumber = fromPeer?.phone {
                                        voipPayload["phoneNumber"] = phoneNumber
                                    }

                                    if #available(iOS 14.5, *), voiceCallSettings.enableSystemIntegration {
                                        Logger.shared.log("NotificationService \(episode)", "Will report voip notification")
                                        let content = NotificationContent(isLockedMessage: nil)
                                        updateCurrentContent(content)
                                        
                                        CXProvider.reportNewIncomingVoIPPushPayload(voipPayload, completion: { error in
                                            Logger.shared.log("NotificationService \(episode)", "Did report voip notification, error: \(String(describing: error))")
                                            // MARK: Regram — rejected CallKit handoff is still a real incoming call.
                                            if recoveryEnabled, error != nil {
                                                var fallback = NotificationContent(isLockedMessage: isLockedMessage)
                                                fallback.recipientAccountName = recipientAccountName
                                                fallback.title = fromPeer?.debugDisplayTitle
                                                fallback.body = incomingCallMessage
                                                updateCurrentContent(fallback)
                                            }
                                            completed()
                                        })
                                    } else {
                                        var content = NotificationContent(isLockedMessage: nil)
                                        content.recipientAccountName = recipientAccountName
                                        if let peer = fromPeer {
                                            content.title = peer.debugDisplayTitle
                                            content.body = incomingCallMessage
                                        } else {
                                            content.body = "Incoming Call"
                                        }
                                        
                                        updateCurrentContent(content)
                                        completed()
                                    }
                                })
                            }
                        case .logout:
                            Logger.shared.log("NotificationService \(episode)", "Will logout")

                            let content = NotificationContent(isLockedMessage: nil, isEmpty: true)
                            updateCurrentContent(content)
                            completed()
                        case let .poll(peerId, initialContent, messageId, reportDelivery, enableInlineEmoji):
                            // MARK: Regram — read once for each push, independently of the recovery experiment.
                            let filterPreferences = recoveryPreferences ?? RGNotificationPreferenceSnapshot(defaults: rgCurrentGroupUserDefaults())
                            let memberPreferences = filterPreferences.memberPreferences
                            // MARK: Regram — preserve the decrypted alert while
                            // waiting for network enrichment or attachment downloads.
                            updateCurrentContent(initialContent)
                            Logger.shared.log("NotificationService \(episode)", "Will poll")
                            if let stateManager = strongSelf.stateManager {
                                let shouldKeepConnection = stateManager.network.shouldKeepConnection

                                // iOS expires the extension about 30 s after didReceive. Everything on
                                // this path that needs the connection is cut off at one deadline counted
                                // from handler creation, leaving slack for the postbox-only work after the
                                // fetches (unread count, content generation), so a slow poll cannot push
                                // the fetch step past expiry. The poll additionally has its own 15 s cap:
                                // without one, a push arriving while no connection can be established (a
                                // dead proxy, a blocked network) kept polling until the system expired the
                                // extension, and every retry along the way was a fresh connection attempt
                                // (bugs.telegram.org/c/64534, /c/61583). Giving up shows the payload's own
                                // text instead of the fetched message, which is the same content the
                                // expiry path would have shown, only sooner and without the retries.
                                let connectionDeadline = strongSelf.startTimestamp + (recoveryEnabled ? 19.0 : 25.0)
                                let remainingBudget: () -> Double = {
                                    return max(0.5, connectionDeadline - CFAbsoluteTimeGetCurrent())
                                }
                                let pollBudget: Double = 15.0
                                let pollCompleted = Atomic<Bool>(value: false)
                                let connectionGaveUp = Atomic<Bool>(value: false)

                                let pollCompletion: (NotificationContent, Message?) -> Void = { content, storedMessage in
                                    var content = content

                                    // MARK: Regram
                                    if let mediaAction = storedMessage?.media.first as? TelegramMediaAction, case .pinnedMessageUpdated = mediaAction.action {
                                        content.isPinned = true
                                    }
                                    
                                    queue.async {
                                        guard let strongSelf = self, let stateManager = strongSelf.stateManager else {
                                            let content = NotificationContent(isLockedMessage: isLockedMessage)
                                            updateCurrentContent(content)
                                            completed()
                                            return
                                        }
                                        
                                        let mediaAttachment = notificationMediaAttachment(payloadMedia: mediaAttachment, message: storedMessage)

                                        var fetchMediaSignal: Signal<Data?, NoError> = .single(nil)
                                        if let mediaAttachment {
                                            var contentType: MediaResourceUserContentType = .other
                                            var fetchResource: TelegramMultipartFetchableResource?
                                            if let image = mediaAttachment as? TelegramMediaImage, let representation = rgNotificationImageRepresentation(image.representations, recoveryEnabled: recoveryEnabled), let resource = representation.resource as? TelegramMultipartFetchableResource {
                                                fetchResource = resource
                                                contentType = .image
                                            } else if let file = mediaAttachment as? TelegramMediaFile {
                                                if file.isSticker {
                                                    fetchResource = file.resource as? TelegramMultipartFetchableResource
                                                    contentType = .other
                                                } else if file.isVideo {
                                                    fetchResource = file.previewRepresentations.first?.resource as? TelegramMultipartFetchableResource
                                                    contentType = .video
                                                } else if file.isVoice {
                                                    fetchResource = file.resource as? TelegramMultipartFetchableResource
                                                    contentType = .audio
                                                } else {
                                                    contentType = .file
                                                }
                                            }

                                            if let resource = fetchResource {
                                                if let _ = strongSelf.stateManager?.postbox.mediaBox.completedResourcePath(resource) {
                                                } else {
                                                    let intervals: Signal<[(Range<Int64>, MediaBoxFetchPriority)], NoError> = .single([(0 ..< Int64.max, MediaBoxFetchPriority.maximum)])
                                                    fetchMediaSignal = Signal { subscriber in
                                                        final class DataValue {
                                                            var data = Data()
                                                            var missingRanges = RangeSet<Int64>(0 ..< Int64.max)
                                                        }
                                                        
                                                        let collectedData = Atomic<DataValue>(value: DataValue())
                                                        
                                                        return rgBoundedNotificationFetch(standaloneMultipartFetch(
                                                            accountPeerId: stateManager.accountPeerId,
                                                            postbox: stateManager.postbox,
                                                            network: stateManager.network,
                                                            resource: resource,
                                                            datacenterId: resource.datacenterId,
                                                            size: nil,
                                                            intervals: intervals,
                                                            parameters: MediaResourceFetchParameters(
                                                                tag: nil,
                                                                info: resourceFetchInfo(resource: resource),
                                                                location: messageId.flatMap { messageId in
                                                                    return MediaResourceStorageLocation(
                                                                        peerId: peerId,
                                                                        messageId: messageId
                                                                    )
                                                                },
                                                                contentType: contentType,
                                                                isRandomAccessAllowed: true
                                                            ),
                                                            encryptionKey: nil,
                                                            decryptedSize: nil,
                                                            continueInBackground: false,
                                                            useMainConnection: true
                                                        ), budget: recoveryBudget, resource: resource).start(next: { result in
                                                            switch result {
                                                            case let .dataPart(offset, data, dataRange, _):
                                                                var isCompleted = false
                                                                let _ = collectedData.modify { current in
                                                                    let current = current
                                                                    
                                                                    let fillRange = Int(offset) ..< (Int(offset) + data.count)
                                                                    if current.data.count < fillRange.upperBound {
                                                                        current.data.count = fillRange.upperBound
                                                                    }
                                                                    current.data.withUnsafeMutableBytes { buffer -> Void in
                                                                        let bytes = buffer.baseAddress!.assumingMemoryBound(to: UInt8.self)
                                                                        data.copyBytes(to: bytes.advanced(by: Int(offset)), from: Int(dataRange.lowerBound) ..< Int(dataRange.upperBound))
                                                                    }
                                                                    current.missingRanges.remove(contentsOf: Int64(fillRange.lowerBound) ..< Int64(fillRange.upperBound))
                                                                    
                                                                    if current.missingRanges.isEmpty {
                                                                        isCompleted = true
                                                                    }
                                                                    return current
                                                                }
                                                                if isCompleted {
                                                                    subscriber.putNext(collectedData.with({ $0.data }))
                                                                    subscriber.putCompletion()
                                                                }
                                                            case let .resourceSizeUpdated(size):
                                                                var isCompleted = false
                                                                let _ = collectedData.modify { current in
                                                                    let current = current
                                                                    current.missingRanges.remove(contentsOf: size ..< Int64.max)
                                                                    if current.missingRanges.isEmpty {
                                                                        isCompleted = true
                                                                    }
                                                                    return current
                                                                }
                                                                if isCompleted {
                                                                    subscriber.putNext(collectedData.with({ $0.data }))
                                                                    subscriber.putCompletion()
                                                                }
                                                            default:
                                                                break
                                                            }
                                                        }, error: { _ in
                                                            subscriber.putNext(nil)
                                                            subscriber.putCompletion()
                                                        }, completed: {
                                                            subscriber.putNext(collectedData.with({ $0.data }))
                                                            subscriber.putCompletion()
                                                        })
                                                    }
                                                }
                                            }
                                        }
                                        
                                        var fetchNotificationSoundSignal: Signal<Data?, NoError> = .single(nil)
                                        if let (downloadNotificationSound, _, _) = downloadNotificationSound {
                                            var fetchResource: TelegramMultipartFetchableResource?
                                            fetchResource = downloadNotificationSound.resource as? TelegramMultipartFetchableResource

                                            if let resource = fetchResource {
                                                if let path = strongSelf.stateManager?.postbox.mediaBox.completedResourcePath(resource), let data = recoveryEnabled ? (recoveryBudget?.reserve(size: resource.size) == true ? RGNotificationResourceBudget.cachedData(path: path) : nil) : (try? Data(contentsOf: URL(fileURLWithPath: path))) {
                                                    fetchNotificationSoundSignal = .single(data)
                                                } else {
                                                    let intervals: Signal<[(Range<Int64>, MediaBoxFetchPriority)], NoError> = .single([(0 ..< Int64.max, MediaBoxFetchPriority.maximum)])
                                                    fetchNotificationSoundSignal = Signal { subscriber in
                                                        let collectedData = Atomic<Data>(value: Data())
                                                        return rgBoundedNotificationFetch(standaloneMultipartFetch(
                                                            accountPeerId: stateManager.accountPeerId,
                                                            postbox: stateManager.postbox,
                                                            network: stateManager.network,
                                                            resource: resource,
                                                            datacenterId: resource.datacenterId,
                                                            size: nil,
                                                            intervals: intervals,
                                                            parameters: MediaResourceFetchParameters(
                                                                tag: nil,
                                                                info: resourceFetchInfo(resource: resource),
                                                                location: nil,
                                                                contentType: .other,
                                                                isRandomAccessAllowed: true
                                                            ),
                                                            encryptionKey: nil,
                                                            decryptedSize: nil,
                                                            continueInBackground: false,
                                                            useMainConnection: true
                                                        ), budget: recoveryBudget, resource: resource).start(next: { result in
                                                            switch result {
                                                            case let .dataPart(_, data, _, _):
                                                                let _ = collectedData.modify { current in
                                                                    var current = current
                                                                    current.append(data)
                                                                    return current
                                                                }
                                                            default:
                                                                break
                                                            }
                                                        }, error: { _ in
                                                            subscriber.putNext(nil)
                                                            subscriber.putCompletion()
                                                        }, completed: {
                                                            subscriber.putNext(collectedData.with({ $0 }))
                                                            subscriber.putCompletion()
                                                        })
                                                    }
                                                }
                                            }
                                        }
                                        
                                        let wasDisplayed = stateManager.postbox.transaction { transaction -> Bool in
                                            var wasDisplayed = false
                                            if let messageId {
                                                wasDisplayed = _internal_getMessageNotificationWasDisplayed(transaction: transaction, id: messageId)
                                            }
                                            
                                            return wasDisplayed
                                        }
                                        
                                        let maxEmojiCount: Int = recoveryEnabled ? 2 : 10
                                        var uniqueEmojiIds: [Int64] = []
                                        for emoji in content.customEmoji {
                                            if !uniqueEmojiIds.contains(emoji.fileId) {
                                                uniqueEmojiIds.append(emoji.fileId)
                                                if uniqueEmojiIds.count >= maxEmojiCount {
                                                    break
                                                }
                                            }
                                        }
                                        
                                        var resolvedEmojiFiles: Signal<[Int64: String], NoError> = _internal_resolveInlineStickers(postbox: stateManager.postbox, network: stateManager.network, fileIds: uniqueEmojiIds)
                                        |> mapToSignal { files -> Signal<[Int64: String], NoError> in
                                            var fetchSignals: [Signal<(Int64, String?), NoError>] = []
                                            
                                            for (_, file) in files {
                                                if let resource = file.resource as? TelegramMultipartFetchableResource {
                                                    let fetchSignal: Signal<(Int64, String?), NoError>
                                                    if let path = stateManager.postbox.mediaBox.completedResourcePath(resource), !recoveryEnabled || (RGNotificationResourceBudget.cachedFileIsWithinBudget(path: path) && recoveryBudget?.reserve(size: resource.size) == true) {
                                                        fetchSignal = .single((file.fileId.id, path))
                                                    } else {
                                                        let intervals: Signal<[(Range<Int64>, MediaBoxFetchPriority)], NoError> = .single([(0 ..< Int64.max, MediaBoxFetchPriority.maximum)])
                                                        let fetchDataSignal: Signal<Data?, NoError> = Signal { subscriber in
                                                            final class DataValue {
                                                                var data = Data()
                                                                var missingRanges = RangeSet<Int64>(0 ..< Int64.max)
                                                            }
                                                            
                                                            let collectedData = Atomic<DataValue>(value: DataValue())
                                                            
                                                            return rgBoundedNotificationFetch(standaloneMultipartFetch(
                                                                accountPeerId: stateManager.accountPeerId,
                                                                postbox: stateManager.postbox,
                                                                network: stateManager.network,
                                                                resource: resource,
                                                                datacenterId: resource.datacenterId,
                                                                size: nil,
                                                                intervals: intervals,
                                                                parameters: MediaResourceFetchParameters(
                                                                    tag: nil,
                                                                    info: resourceFetchInfo(resource: resource),
                                                                    location: messageId.flatMap { messageId in
                                                                        return MediaResourceStorageLocation(
                                                                            peerId: peerId,
                                                                            messageId: messageId
                                                                        )
                                                                    },
                                                                    contentType: .sticker,
                                                                    isRandomAccessAllowed: true
                                                                ),
                                                                encryptionKey: nil,
                                                                decryptedSize: nil,
                                                                continueInBackground: false,
                                                                useMainConnection: true
                                                            ), budget: recoveryBudget, resource: resource).start(next: { result in
                                                                switch result {
                                                                case let .dataPart(offset, data, dataRange, _):
                                                                    var isCompleted = false
                                                                    let _ = collectedData.modify { current in
                                                                        let current = current
                                                                        
                                                                        let fillRange = Int(offset) ..< (Int(offset) + data.count)
                                                                        if current.data.count < fillRange.upperBound {
                                                                            current.data.count = fillRange.upperBound
                                                                        }
                                                                        current.data.withUnsafeMutableBytes { buffer -> Void in
                                                                            let bytes = buffer.baseAddress!.assumingMemoryBound(to: UInt8.self)
                                                                            data.copyBytes(to: bytes.advanced(by: Int(offset)), from: Int(dataRange.lowerBound) ..< Int(dataRange.upperBound))
                                                                        }
                                                                        current.missingRanges.remove(contentsOf: Int64(fillRange.lowerBound) ..< Int64(fillRange.upperBound))
                                                                        
                                                                        if current.missingRanges.isEmpty {
                                                                            isCompleted = true
                                                                        }
                                                                        return current
                                                                    }
                                                                    if isCompleted {
                                                                        let data = collectedData.with({ $0.data })
                                                                        subscriber.putNext( data)
                                                                        subscriber.putCompletion()
                                                                    }
                                                                case let .resourceSizeUpdated(size):
                                                                    var isCompleted = false
                                                                    let _ = collectedData.modify { current in
                                                                        let current = current
                                                                        current.missingRanges.remove(contentsOf: size ..< Int64.max)
                                                                        if current.missingRanges.isEmpty {
                                                                            isCompleted = true
                                                                        }
                                                                        return current
                                                                    }
                                                                    if isCompleted {
                                                                        let data = collectedData.with({ $0.data })
                                                                        subscriber.putNext(data)
                                                                        subscriber.putCompletion()
                                                                    }
                                                                default:
                                                                    break
                                                                }
                                                            }, error: { _ in
                                                                subscriber.putNext(nil)
                                                                subscriber.putCompletion()
                                                            }, completed: {
                                                                let data = collectedData.with({ $0.data })
                                                                subscriber.putNext(data)
                                                                subscriber.putCompletion()
                                                            })
                                                        }
                                                        fetchSignal = fetchDataSignal |> map { data -> (Int64, String?) in
                                                            guard let data else {
                                                                return (file.fileId.id, nil)
                                                            }
                                                            stateManager.postbox.mediaBox.storeResourceData(resource.id, data: data, synchronous: true)
                                                            if let path = stateManager.postbox.mediaBox.completedResourcePath(resource) {
                                                                return (file.fileId.id, path)
                                                            } else {
                                                                return (file.fileId.id, nil)
                                                            }
                                                        }
                                                    }
                                                    fetchSignals.append(fetchSignal)
                                                }
                                            }
                                            return combineLatest(fetchSignals)
                                            |> map { results -> [Int64: String] in
                                                var result: [Int64: String] = [:]
                                                for (id, path) in results {
                                                    if let path {
                                                        result[id] = path
                                                    }
                                                }
                                                return result
                                            }
                                        }

                                        if connectionGaveUp.with({ $0 }) {
                                            // The poll never got a connection. Each fetch below would only sit
                                            // out its own 10 s timeout on the same dead connection, past the
                                            // point where iOS expires the extension.
                                            Logger.shared.log("NotificationService \(episode)", "Skipping media fetches: no connection during the poll")
                                            fetchMediaSignal = .single(nil)
                                            fetchNotificationSoundSignal = .single(nil)
                                            resolvedEmojiFiles = .single([:])
                                        }

                                        // Each fetch gets at most 10 s, and never more than is left before
                                        // the deadline.
                                        let fetchBudget = min(10.0, remainingBudget())

                                        Logger.shared.log("NotificationService \(episode)", "Will fetch media")
                                        let _ = (combineLatest(queue: queue,
                                            fetchMediaSignal
                                            |> timeout(fetchBudget, queue: queue, alternate: .single(nil)),
                                            fetchNotificationSoundSignal
                                            |> timeout(fetchBudget, queue: queue, alternate: .single(nil)),
                                            wasDisplayed,
                                            resolvedEmojiFiles
                                            |> timeout(fetchBudget, queue: queue, alternate: .single([:])),
                                        )
                                        |> deliverOn(queue)).start(next: { mediaData, notificationSoundData, wasDisplayed, resolvedEmojiFiles in
                                            guard let strongSelf = self, let stateManager = strongSelf.stateManager else {
                                                completed()
                                                return
                                            }
                                            
                                            shouldKeepConnection.set(.single(false))

                                            Logger.shared.log("NotificationService \(episode)", "Did fetch media \(mediaData == nil ? "Empty" : "Non-empty")")
                                            
                                            if let notificationSoundData = notificationSoundData {
                                                Logger.shared.log("NotificationService \(episode)", "Did fetch notificationSoundData")
                                                
                                                if let (_, filePath, _) = downloadNotificationSound {
                                                    let _ = try? notificationSoundData.write(to: URL(fileURLWithPath: filePath))
                                                }
                                            }

                                            Logger.shared.log("NotificationService \(episode)", "Will get unread count")
                                            let _ = (getCurrentRenderedTotalUnreadCount(
                                                accountManager: strongSelf.accountManager,
                                                postbox: stateManager.postbox
                                            )
                                            |> deliverOn(strongSelf.queue)).start(next: { value in
                                                guard let strongSelf = self, let stateManager = strongSelf.stateManager else {
                                                    completed()
                                                    return
                                                }

                                                if isCurrentAccount && !content.dismissAfterDelivery && !content.isEmpty {
                                                    content.badge = Int(value.0)
                                                }

                                                Logger.shared.log("NotificationService \(episode)", "Unread count: \(value.0), isCurrentAccount: \(isCurrentAccount)")
                                                
                                                Logger.shared.log("NotificationService \(episode)", "mediaAttachment: \(String(describing: mediaAttachment)), mediaData: \(String(describing: mediaData?.count))")

                                                if let image = mediaAttachment as? TelegramMediaImage, let resource = rgNotificationImageRepresentation(image.representations, recoveryEnabled: recoveryEnabled)?.resource {
                                                    if let mediaData = mediaData {
                                                        stateManager.postbox.mediaBox.storeResourceData(resource.id, data: mediaData, synchronous: true)
                                                        if let messageId {
                                                            let _ = addSynchronizeAutosaveItemOperation(postbox: stateManager.postbox, messageId: messageId, mediaId: image.imageId).start()
                                                        }
                                                    }
                                                    if let storedPath = stateManager.postbox.mediaBox.completedResourcePath(resource, pathExtension: "jpg") {
                                                        if let attachment = try? UNNotificationAttachment(identifier: "image", url: URL(fileURLWithPath: storedPath), options: nil) {
                                                            content.attachments.append(attachment)
                                                        }
                                                    }
                                                } else if let file = mediaAttachment as? TelegramMediaFile {
                                                    if file.isStaticSticker {
                                                        let resource = file.resource

                                                        if let mediaData = mediaData {
                                                            stateManager.postbox.mediaBox.storeResourceData(resource.id, data: mediaData, synchronous: true)
                                                        }
                                                        if let storedPath = stateManager.postbox.mediaBox.completedResourcePath(resource) {
                                                            if let data = try? Data(contentsOf: URL(fileURLWithPath: storedPath)), let image = WebP.convert(fromWebP: data) {
                                                                let tempFile = TempBox.shared.tempFile(fileName: "image.png")
                                                                let _ = try? image.pngData()?.write(to: URL(fileURLWithPath: tempFile.path))
                                                                if let attachment = try? UNNotificationAttachment(identifier: "image", url: URL(fileURLWithPath: tempFile.path), options: nil) {
                                                                    content.attachments.append(attachment)
                                                                }
                                                            }
                                                        }
                                                    } else if file.isAnimatedSticker {
                                                        let resource = file.resource

                                                        if let mediaData = mediaData {
                                                            stateManager.postbox.mediaBox.storeResourceData(resource.id, data: mediaData, synchronous: true)
                                                        }
                                                        if let storedPath = stateManager.postbox.mediaBox.completedResourcePath(resource) {
                                                            if let data = try? Data(contentsOf: URL(fileURLWithPath: storedPath)), let image = convertLottieImage(data: data, size: CGSize(width: 200.0, height: 200.0), forceSquare: false) {
                                                                let tempFile = TempBox.shared.tempFile(fileName: "image.png")
                                                                let _ = try? image.pngData()?.write(to: URL(fileURLWithPath: tempFile.path))
                                                                if let attachment = try? UNNotificationAttachment(identifier: "image", url: URL(fileURLWithPath: tempFile.path), options: nil) {
                                                                    content.attachments.append(attachment)
                                                                }
                                                            }
                                                        }
                                                    } else if file.isVideo, let representation = file.previewRepresentations.first {
                                                        let resource = representation.resource

                                                        if let mediaData = mediaData {
                                                            stateManager.postbox.mediaBox.storeResourceData(resource.id, data: mediaData, synchronous: true)
                                                        }
                                                        if let storedPath = stateManager.postbox.mediaBox.completedResourcePath(resource, pathExtension: "jpg") {
                                                            if let attachment = try? UNNotificationAttachment(identifier: "image", url: URL(fileURLWithPath: storedPath), options: nil) {
                                                                content.attachments.append(attachment)
                                                            }
                                                        }
                                                    } else if file.isVoice {
                                                        if let mediaData = mediaData {
                                                            stateManager.postbox.mediaBox.storeResourceData(file.resource.id, data: mediaData, synchronous: true)
                                                        }
                                                        if let storedPath = stateManager.postbox.mediaBox.completedResourcePath(file.resource, pathExtension: nil), !recoveryEnabled || (remainingBudget() >= 6.0 && RGNotificationResourceBudget.cachedFileIsWithinBudget(path: storedPath)) {
                                                            let semaphore = DispatchSemaphore(value: 0)
                                                            let tempFile = TempBox.shared.tempFile(fileName: "audio.m4a")
                                                            let _ = (convertOpusToAAC(sourcePath: storedPath, allocateTempFile: {
                                                                return tempFile.path
                                                            })
                                                            |> timeout(5.0, queue: .concurrentDefaultQueue(), alternate: .single(nil))).startStandalone(next: { _ in
                                                                semaphore.signal()
                                                            })
                                                            semaphore.wait()
                                                            if let attachment = try? UNNotificationAttachment(identifier: "audio", url: URL(fileURLWithPath: tempFile.path), options: nil) {
                                                                content.attachments.append(attachment)
                                                            }
                                                        }
                                                    }
                                                }
                                                
                                                content.resolvedEmojiFiles = resolvedEmojiFiles

                                                Logger.shared.log("NotificationService \(episode)", "Updating content to \(content)")

                                                if wasDisplayed {
                                                    content = NotificationContent(isLockedMessage: nil, isMentionOrReply: isMentionOrReply, chatId: chatId)
                                                    content.dismissAfterDelivery = true
                                                    Logger.shared.log("NotificationService \(episode)", "Was already displayed, skipping content")
                                                } else if let messageId {
                                                    let _ = (stateManager.postbox.transaction { transaction -> Void in
                                                        _internal_setMessageNotificationWasDisplayed(transaction: transaction, id: messageId)
                                                    }).start()
                                                }
                                                
                                                updateCurrentContent(content)

                                                completed()
                                            })
                                        })
                                    }
                                }

                                let pollSignal: Signal<Never, NoError>

                                if !shouldSynchronizeState {
                                    pollSignal = .complete()
                                } else {
                                    shouldKeepConnection.set(.single(true))
                                    let unboundedPollSignal: Signal<Never, NoError>
                                    if peerId.namespace == Namespaces.Peer.CloudChannel {
                                        Logger.shared.log("NotificationService \(episode)", "Will poll channel \(peerId)")

                                        unboundedPollSignal = stateManager.standalonePollChannel(peerId: peerId)
                                    } else {
                                        Logger.shared.log("NotificationService \(episode)", "Will perform non-specific getDifference")
                                        enum ControlError {
                                            case restart
                                        }
                                        // Unbounded on its own: getDifference is paginated and restarted
                                        // until the state catches up, which never happens offline.
                                        unboundedPollSignal = stateManager.standalonePollDifference()
                                        |> castError(ControlError.self)
                                        |> mapToSignal { result -> Signal<Never, ControlError> in
                                            if result {
                                                return .complete()
                                            } else {
                                                return .fail(.restart)
                                            }
                                        }
                                        |> restartIfError
                                    }

                                    // `timeout` disposes the poll when it fires, which stops the
                                    // getDifference loop and its reconnects; the flag makes the fetch step
                                    // skip work that would only wait on the same dead connection. The
                                    // timer's handler can still run once after a completion it was too
                                    // late to cancel, hence the `pollCompleted` guard: a poll that just
                                    // made it keeps its fetches.
                                    let pollTimeout = min(pollBudget, remainingBudget())
                                    pollSignal = (unboundedPollSignal
                                    |> afterCompleted {
                                        let _ = pollCompleted.swap(true)
                                    })
                                    |> timeout(pollTimeout, queue: queue, alternate: Signal { subscriber in
                                        if !pollCompleted.with({ $0 }) {
                                            Logger.shared.log("NotificationService \(episode)", "Poll did not complete within \(pollTimeout) s, giving up on the connection")
                                            let _ = connectionGaveUp.swap(true)
                                        }
                                        subscriber.putCompletion()
                                        return EmptyDisposable
                                    })
                                }

                                let pollWithUpdatedContent: Signal<(NotificationContent, Message?), NoError>
                                if interactionAuthorId != nil || messageId != nil {
                                    pollWithUpdatedContent = stateManager.postbox.transaction { transaction -> (NotificationContent, Message?) in
                                        var content = initialContent
                                        
                                        if let interactionAuthorId = interactionAuthorId {
                                            if inAppNotificationSettings.displayNameOnLockscreen, var peer = transaction.getPeer(interactionAuthorId) {
                                                if let channel = peer as? TelegramChannel, channel.isMonoForum, let linkedMonoforumId = channel.linkedMonoforumId, let mainChannel = transaction.getPeer(linkedMonoforumId) {
                                                    peer = mainChannel
                                                }
                                                
                                                var foundLocalId: String?
                                                transaction.enumerateDeviceContactImportInfoItems({ _, value in
                                                    if let value = value as? TelegramDeviceContactImportedData {
                                                        switch value {
                                                        case let .imported(data, _, peerId):
                                                            if peerId == interactionAuthorId {
                                                                foundLocalId = data.localIdentifiers.first
                                                                return false
                                                            }
                                                        default:
                                                            break
                                                        }
                                                    }
                                                    return true
                                                })
                                                
                                                content.addSenderInfo(mediaBox: stateManager.postbox.mediaBox, accountPeerId: stateManager.accountPeerId, peer: peer, availableReplyColors: currentAvailableColorOptions(transaction: transaction, scope: .replies), topicTitle: topicTitle, contactIdentifier: foundLocalId, isStory: false)
                                            }
                                        }
                                        
                                        if let messageId = messageId {
                                            if let readState = transaction.getCombinedPeerReadState(messageId.peerId) {
                                                for (namespace, state) in readState.states {
                                                    if namespace == messageId.namespace {
                                                        switch state {
                                                        case let .idBased(maxIncomingReadId, _, _, _, _):
                                                            if maxIncomingReadId >= messageId.id {
                                                                Logger.shared.log("NotificationService \(episode)", "maxIncomingReadId: \(maxIncomingReadId), messageId: \(messageId.id), skipping")
                                                                content = NotificationContent(isLockedMessage: nil, isMentionOrReply: isMentionOrReply, chatId: chatId)
                                                                content.dismissAfterDelivery = true
                                                            } else {
                                                                Logger.shared.log("NotificationService \(episode)", "maxIncomingReadId: \(maxIncomingReadId), messageId: \(messageId.id), not skipping")
                                                            }
                                                        case .indexBased:
                                                            break
                                                        }
                                                    }
                                                }
                                            }
                                        }

                                        return (content, nil)
                                    }
                                    |> then(
                                        pollSignal
                                        |> map { _ -> (NotificationContent, Message?) in }
                                    )
                                    |> takeLast
                                    |> mapToSignal { content, _ -> Signal<(NotificationContent, Message?), NoError> in
                                        return stateManager.postbox.transaction { transaction -> (NotificationContent, Message?) in
                                            var content = content
                                            // MARK: Regram — opt-in notification filtering shares the same keyword
                                            // and hidden-sender preferences, using original text rather than alert prefixes.
                                            if let messageId, let message = transaction.getMessage(messageId), !content.dismissAfterDelivery, !content.isEmpty, filterPreferences.filterEnabled {
                                                content.filteredByContentRule = RGNotificationFilterPolicy.shouldHide(text: message.rgTextContent, senderId: message.author?.id.toInt64(), peerId: message.id.peerId.toInt64(), isIncoming: message.flags.contains(.Incoming), rules: filterPreferences.rules, hiddenSenders: filterPreferences.hiddenSenders, disabledChats: filterPreferences.disabledChats, accountId: stateManager.accountPeerId.toInt64(), groupHiddenSenders: filterPreferences.groupHiddenSenders)
                                            }
                                            // MARK: Regram — never revive read/control/filtered pushes or infer a sender from alert text.
                                            if let messageId, let message = transaction.getMessage(messageId), !content.dismissAfterDelivery, !content.isEmpty, !content.forceIsEmpty, rgShouldRemindGroupMember(message: message, accountPeerId: stateManager.accountPeerId, preferences: memberPreferences) {
                                                content.isGroupMemberReminder = true
                                                content.silent = false
                                                content.sound = content.sound ?? "0.m4a"
                                            }
                                            
                                            let storedMessage = messageId.flatMap(transaction.getMessage)
                                            if let message = storedMessage, !content.dismissAfterDelivery, !content.isEmpty, !message.containsSecretMedia, !message.attributes.contains(where: { $0 is MediaSpoilerMessageAttribute }) {
                                                if enableInlineEmoji, let author = message.author {
                                                    let authorTitle = author.debugDisplayTitle
                                                    var needsPrefix = false
                                                    if message.id.peerId.namespace == Namespaces.Peer.CloudGroup {
                                                        needsPrefix = true
                                                    } else if let channel = message.peers[message.id.peerId] as? TelegramChannel {
                                                        if case .group = channel.info {
                                                            needsPrefix = true
                                                        }
                                                    }
                                                    let messagePrefix = needsPrefix ? "\(authorTitle): " : ""
                                                    let messagePrefixLength = (messagePrefix as NSString).length
                                                    if let textEntitiesAttribute = message.textEntitiesAttribute {
                                                        for entity in textEntitiesAttribute.entities {
                                                            if case let .CustomEmoji(_, fileId) = entity.type {
                                                                content.customEmoji.append(NotificationContent.CustomEmoji(range: (entity.range.lowerBound + messagePrefixLength) ..< (entity.range.upperBound + messagePrefixLength), fileId: fileId))
                                                            }
                                                        }
                                                        if !content.customEmoji.isEmpty {
                                                            content.body = messagePrefix + message.text
                                                        }
                                                    }
                                                    // A rich message's emoji are in its page, and its text is empty: the server's
                                                    // body is kept, with each emoji found in it by its alt text.
                                                    if content.customEmoji.isEmpty, let richText = message.richText, let body = content.body {
                                                        let page = richText.fullInstantPage ?? richText.instantPage
                                                        let start = body.hasPrefix(messagePrefix) ? messagePrefixLength : 0
                                                        for emoji in notificationRichTextCustomEmoji(body: body, from: start, runs: page.customEmojiTextRuns) {
                                                            content.customEmoji.append(NotificationContent.CustomEmoji(range: emoji.range, fileId: emoji.fileId))
                                                        }
                                                    }
                                                }
                                            }
                                            
                                            return (content, storedMessage)
                                        }
                                    }
                                } else {
                                    pollWithUpdatedContent = pollSignal
                                    |> map { _ -> (NotificationContent, Message?) in }
                                }
                                
                                let reportDeliverySignal: Signal<Bool, NoError>
                                if reportDelivery, let messageId {
                                    // Combined with the poll below, so it needs the same deadline: a
                                    // request that never gets a connection would otherwise hold the
                                    // completion back even after the poll has given up. Delivery reports
                                    // are best-effort, so dropping the in-flight request is fine.
                                    reportDeliverySignal = _internal_reportMessageDelivery(postbox: stateManager.postbox, network: stateManager.network, messageIds: [messageId], fromPushNotification: true)
                                    |> timeout(remainingBudget(), queue: queue, alternate: .single(true))
                                } else {
                                    reportDeliverySignal = .single(true)
                                }

                                var updatedContent = initialContent
                                var updatedMessage: Message?
                                // The link is stored before any network work so the deadline and
                                // payload-only fallbacks, which still deliver this notification, find
                                // it committed; `then` keeps the fetch behind it.
                                let linkedPollWithUpdatedContent = (recordNotificationLink
                                |> map { _ -> (NotificationContent, Message?) in })
                                |> then(pollWithUpdatedContent)

                                strongSelf.pollDisposable.set(combineLatest(linkedPollWithUpdatedContent, reportDeliverySignal).start(next: { contentAndMessage, _ in
                                    updatedContent = contentAndMessage.0
                                    updatedMessage = contentAndMessage.1
                                }, completed: {
                                    pollCompletion(updatedContent, updatedMessage)
                                }))
                            } else {
                                completed()
                            }
                        case let .pollStories(peerId, initialContent, storyId, isReaction):
                            // MARK: Regram — a slow story fetch must retain its decoded alert.
                            updateCurrentContent(initialContent)
                            Logger.shared.log("NotificationService \(episode)", "Will poll stories for \(peerId) isReaction: \(isReaction)")
                            if let stateManager = strongSelf.stateManager {
                                let pollCompletion: (NotificationContent) -> Void = { content in
                                    let content = content

                                    queue.async {
                                        guard let strongSelf = self, let stateManager = strongSelf.stateManager else {
                                            let content = NotificationContent(isLockedMessage: isReaction ? isLockedMessage : isLockedStoryMessage, isEmpty: true)
                                            updateCurrentContent(content)
                                            completed()
                                            return
                                        }
                                        
                                        let shouldKeepConnection = stateManager.network.shouldKeepConnection
                                        shouldKeepConnection.set(.single(true))
                                        
                                        var fetchStoriesSignal: Signal<Void, NoError> = .single(Void())
                                        fetchStoriesSignal = _internal_pollPeerStories(postbox: stateManager.postbox, network: stateManager.network, accountPeerId: stateManager.accountPeerId, peerId: peerId)
                                        |> map { _ -> Void in
                                        }
                                        |> then(
                                            stateManager.postbox.transaction { transaction -> (MediaResourceReference, Int64?)? in
                                                guard let state = transaction.getPeerStoryState(peerId: peerId)?.entry.get(Stories.PeerState.self) else {
                                                    return nil
                                                }
                                                let firstUnseenItem = transaction.getStoryItems(peerId: peerId).first(where: { entry in
                                                    return entry.id > state.maxReadId
                                                })
                                                if isReaction {
                                                    return nil
                                                } else {
                                                    guard let firstUnseenItem, firstUnseenItem.id == storyId else {
                                                        return nil
                                                    }
                                                }
                                                guard let peer = transaction.getPeer(peerId).flatMap(PeerReference.init) else {
                                                    return nil
                                                }
                                                
                                                if let storyItem = transaction.getStory(id: StoryId(peerId: peerId, id: storyId))?.get(Stories.StoredItem.self), case let .item(item) = storyItem, let media = item.media {
                                                    var resource: MediaResource?
                                                    var fetchSize: Int64?
                                                    if let image = media as? TelegramMediaImage {
                                                        resource = rgNotificationImageRepresentation(image.representations, recoveryEnabled: recoveryEnabled)?.resource
                                                    } else if let file = media as? TelegramMediaFile {
                                                        resource = file.resource
                                                        for attribute in file.attributes {
                                                            if case let .Video(_, _, _, preloadSize, _, _) = attribute {
                                                                fetchSize = preloadSize.flatMap(Int64.init)
                                                            }
                                                        }
                                                    }
                                                    
                                                    guard let resource else {
                                                        return nil
                                                    }
                                                    return (MediaResourceReference.media(media: .story(peer: peer, id: storyId, media: media), resource: resource), fetchSize)
                                                }
                                                
                                                return nil
                                            }
                                            |> mapToSignal { resourceData -> Signal<Void, NoError> in
                                                guard let (resource, _) = resourceData, let resourceValue = resource.resource as? TelegramMultipartFetchableResource else {
                                                    return .single(Void())
                                                }
                                                
                                                let intervals: Signal<[(Range<Int64>, MediaBoxFetchPriority)], NoError> = .single([(0 ..< Int64.max, MediaBoxFetchPriority.maximum)])
                                                return Signal<Void, NoError> { subscriber in
                                                    let collectedData = Atomic<Data>(value: Data())
                                                    return rgBoundedNotificationFetch(standaloneMultipartFetch(
                                                        accountPeerId: stateManager.accountPeerId,
                                                        postbox: stateManager.postbox,
                                                        network: stateManager.network,
                                                        resource: resourceValue,
                                                        datacenterId: resourceValue.datacenterId,
                                                        size: nil,
                                                        intervals: intervals,
                                                        parameters: MediaResourceFetchParameters(
                                                            tag: nil,
                                                            info: resourceFetchInfo(reference: resource),
                                                            location: .init(peerId: peerId, messageId: nil),
                                                            contentType: .other,
                                                            isRandomAccessAllowed: true
                                                        ),
                                                        encryptionKey: nil,
                                                        decryptedSize: nil,
                                                        continueInBackground: false,
                                                        useMainConnection: true
                                                    ), budget: recoveryBudget, resource: resourceValue).start(next: { result in
                                                        switch result {
                                                        case let .dataPart(_, data, _, _):
                                                            let _ = collectedData.modify { current in
                                                                var current = current
                                                                current.append(data)
                                                                return current
                                                            }
                                                        default:
                                                            break
                                                        }
                                                    }, error: { _ in
                                                        subscriber.putNext(Void())
                                                        subscriber.putCompletion()
                                                    }, completed: {
                                                        stateManager.postbox.mediaBox.storeResourceData(resource.resource.id, data: collectedData.with({ $0 }))
                                                        subscriber.putNext(Void())
                                                        subscriber.putCompletion()
                                                    })
                                                }
                                            }
                                        )
                                        |> afterDisposed { [weak shouldKeepConnection] in
                                            shouldKeepConnection?.set(.single(false))
                                        }

                                        let fetchMediaSignal: Signal<Data?, NoError> = .single(nil)
                                        
                                        var fetchNotificationSoundSignal: Signal<Data?, NoError> = .single(nil)
                                        if let (downloadNotificationSound, _, _) = downloadNotificationSound {
                                            var fetchResource: TelegramMultipartFetchableResource?
                                            fetchResource = downloadNotificationSound.resource as? TelegramMultipartFetchableResource

                                            if let resource = fetchResource {
                                                if let path = strongSelf.stateManager?.postbox.mediaBox.completedResourcePath(resource), let data = recoveryEnabled ? (recoveryBudget?.reserve(size: resource.size) == true ? RGNotificationResourceBudget.cachedData(path: path) : nil) : (try? Data(contentsOf: URL(fileURLWithPath: path))) {
                                                    fetchNotificationSoundSignal = .single(data)
                                                } else {
                                                    let intervals: Signal<[(Range<Int64>, MediaBoxFetchPriority)], NoError> = .single([(0 ..< Int64.max, MediaBoxFetchPriority.maximum)])
                                                    fetchNotificationSoundSignal = Signal { subscriber in
                                                        let collectedData = Atomic<Data>(value: Data())
                                                        return rgBoundedNotificationFetch(standaloneMultipartFetch(
                                                            accountPeerId: stateManager.accountPeerId,
                                                            postbox: stateManager.postbox,
                                                            network: stateManager.network,
                                                            resource: resource,
                                                            datacenterId: resource.datacenterId,
                                                            size: nil,
                                                            intervals: intervals,
                                                            parameters: MediaResourceFetchParameters(
                                                                tag: nil,
                                                                info: resourceFetchInfo(resource: resource),
                                                                location: nil,
                                                                contentType: .other,
                                                                isRandomAccessAllowed: true
                                                            ),
                                                            encryptionKey: nil,
                                                            decryptedSize: nil,
                                                            continueInBackground: false,
                                                            useMainConnection: true
                                                        ), budget: recoveryBudget, resource: resource).start(next: { result in
                                                            switch result {
                                                            case let .dataPart(_, data, _, _):
                                                                let _ = collectedData.modify { current in
                                                                    var current = current
                                                                    current.append(data)
                                                                    return current
                                                                }
                                                            default:
                                                                break
                                                            }
                                                        }, error: { _ in
                                                            subscriber.putNext(nil)
                                                            subscriber.putCompletion()
                                                        }, completed: {
                                                            subscriber.putNext(collectedData.with({ $0 }))
                                                            subscriber.putCompletion()
                                                        })
                                                    }
                                                }
                                            }
                                        }
                                        
                                        let wasDisplayed: Signal<Bool, NoError>
                                        if isReaction {
                                            wasDisplayed = .single(false)
                                        } else {
                                            wasDisplayed = stateManager.postbox.transaction { transaction -> Bool in
                                                return _internal_getStoryNotificationWasDisplayed(transaction: transaction, id: StoryId(peerId: peerId, id: storyId))
                                            }
                                        }

                                        Logger.shared.log("NotificationService \(episode)", "Will fetch media")
                                        let _ = (combineLatest(queue: queue,
                                            fetchMediaSignal
                                            |> timeout(10.0, queue: queue, alternate: .single(nil)),
                                            fetchNotificationSoundSignal
                                            |> timeout(10.0, queue: queue, alternate: .single(nil)),
                                            fetchStoriesSignal
                                            |> timeout(10.0, queue: queue, alternate: .single(Void())),
                                            wasDisplayed
                                        )
                                        |> deliverOn(queue)).start(next: { mediaData, notificationSoundData, _, wasDisplayed in
                                            guard let strongSelf = self, let stateManager = strongSelf.stateManager else {
                                                completed()
                                                return
                                            }

                                            Logger.shared.log("NotificationService \(episode)", "Did fetch media \(mediaData == nil ? "Non-empty" : "Empty")")
                                            
                                            if let notificationSoundData = notificationSoundData {
                                                Logger.shared.log("NotificationService \(episode)", "Did fetch notificationSoundData")
                                                
                                                if let (_, filePath, _) = downloadNotificationSound {
                                                    let _ = try? notificationSoundData.write(to: URL(fileURLWithPath: filePath))
                                                }
                                            }
                                            
                                            var content = content
                                            if wasDisplayed {
                                                content = NotificationContent(isLockedMessage: nil)
                                            } else {
                                                let _ = (stateManager.postbox.transaction { transaction -> Void in
                                                    _internal_setStoryNotificationWasDisplayed(transaction: transaction, id: StoryId(peerId: peerId, id: storyId))
                                                }).start()
                                            }

                                            Logger.shared.log("NotificationService \(episode)", "Updating content to \(content)")

                                            updateCurrentContent(content)

                                            completed()
                                        })
                                    }
                                }

                                let pollWithUpdatedContent: Signal<NotificationContent, NoError>
                                if interactionAuthorId != nil || messageId != nil {
                                    pollWithUpdatedContent = stateManager.postbox.transaction { transaction -> NotificationContent in
                                        var content = initialContent
                                        
                                        if let interactionAuthorId = interactionAuthorId {
                                            if inAppNotificationSettings.displayNameOnLockscreen, var peer = transaction.getPeer(interactionAuthorId) {
                                                if let channel = peer as? TelegramChannel, channel.isMonoForum, let linkedMonoforumId = channel.linkedMonoforumId, let mainChannel = transaction.getPeer(linkedMonoforumId) {
                                                    peer = mainChannel
                                                }
                                                
                                                var foundLocalId: String?
                                                transaction.enumerateDeviceContactImportInfoItems({ _, value in
                                                    if let value = value as? TelegramDeviceContactImportedData {
                                                        switch value {
                                                        case let .imported(data, _, peerId):
                                                            if peerId == interactionAuthorId {
                                                                foundLocalId = data.localIdentifiers.first
                                                                return false
                                                            }
                                                        default:
                                                            break
                                                        }
                                                    }
                                                    return true
                                                })
                                                
                                                content.addSenderInfo(mediaBox: stateManager.postbox.mediaBox, accountPeerId: stateManager.accountPeerId, peer: peer, availableReplyColors: currentAvailableColorOptions(transaction: transaction, scope: .replies), topicTitle: topicTitle, contactIdentifier: foundLocalId, isStory: false)
                                            }
                                        }

                                        return content
                                    }
                                } else {
                                    pollWithUpdatedContent = .complete()
                                }
                                
                                

                                var updatedContent = initialContent
                                strongSelf.pollDisposable.set(pollWithUpdatedContent.start(next: { content in
                                    updatedContent = content
                                }, completed: {
                                    pollCompletion(updatedContent)
                                }))
                            } else {
                                completed()
                            }
                        case let .deleteMessage(ids):
                            Logger.shared.log("NotificationService \(episode)", "Will delete messages \(ids)")
                            let mediaBox = stateManager.postbox.mediaBox
                            let _ = (stateManager.postbox.transaction { transaction -> Void in
                                _internal_deleteMessages(transaction: transaction, mediaBox: mediaBox, ids: ids, deleteMedia: true)
                            }
                            |> deliverOn(strongSelf.queue)).start(completed: {
                                UNUserNotificationCenter.current().getDeliveredNotifications(completionHandler: { notifications in
                                    var removeIdentifiers: [String] = []
                                    for notification in notifications {
                                        if let peerIdString = notification.request.content.userInfo["peerId"] as? String, let peerIdValue = Int64(peerIdString), let messageIdString = notification.request.content.userInfo["msg_id"] as? String, let messageIdValue = Int32(messageIdString) {
                                            for id in ids {
                                                if PeerId(peerIdValue) == id.peerId && messageIdValue == id.id {
                                                    removeIdentifiers.append(notification.request.identifier)
                                                }
                                            }
                                        }
                                    }

                                    let completeRemoval: () -> Void = {
                                        guard let strongSelf = self else {
                                            return
                                        }
                                        let _ = (getCurrentRenderedTotalUnreadCount(
                                            accountManager: strongSelf.accountManager,
                                            postbox: stateManager.postbox
                                        )
                                        |> deliverOn(strongSelf.queue)).start(next: { value in
                                            var content = NotificationContent(isLockedMessage: nil, isEmpty: true)
                                            if isCurrentAccount {
                                                content.badge = Int(value.0)
                                            }
                                            Logger.shared.log("NotificationService \(episode)", "Unread count: \(value.0), isCurrentAccount: \(isCurrentAccount)")
                                            Logger.shared.log("NotificationService \(episode)", "Updating content to \(content)")

                                            updateCurrentContent(content)

                                            completed()
                                        })
                                    }

                                    if !removeIdentifiers.isEmpty {
                                        Logger.shared.log("NotificationService \(episode)", "Will try to remove \(removeIdentifiers.count) notifications")
                                        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: removeIdentifiers)
                                        queue.after(1.0, {
                                            completeRemoval()
                                        })
                                    } else {
                                        completeRemoval()
                                    }
                                })
                            })
                        case let .readReactions(ids):
                            Logger.shared.log("NotificationService \(episode)", "Will read reactions \(ids)")
                            UNUserNotificationCenter.current().getDeliveredNotifications(completionHandler: { notifications in
                                var removeIdentifiers: [String] = []
                                for notification in notifications {
                                    if notification.request.content.categoryIdentifier != "t" {
                                        continue
                                    }
                                    if let peerIdString = notification.request.content.userInfo["peerId"] as? String, let peerIdValue = Int64(peerIdString), let messageIdString = notification.request.content.userInfo["msg_id"] as? String, let messageIdValue = Int32(messageIdString) {
                                        for id in ids {
                                            if PeerId(peerIdValue) == id.peerId && messageIdValue == id.id {
                                                removeIdentifiers.append(notification.request.identifier)
                                            }
                                        }
                                    }
                                }
                                
                                let completeRemoval: () -> Void = {
                                    let content = NotificationContent(isLockedMessage: nil, isEmpty: true)
                                    Logger.shared.log("NotificationService \(episode)", "Updating content to \(content)")
                                    
                                    updateCurrentContent(content)
                                    
                                    completed()
                                }
                                
                                if !removeIdentifiers.isEmpty {
                                    Logger.shared.log("NotificationService \(episode)", "Will try to remove \(removeIdentifiers.count) notifications")
                                    UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: removeIdentifiers)
                                    queue.after(1.0, {
                                        completeRemoval()
                                    })
                                } else {
                                    completeRemoval()
                                }
                            })
                        case let .readMessage(id):
                            Logger.shared.log("NotificationService \(episode)", "Will read message \(id)")
                            let _ = (stateManager.postbox.transaction { transaction -> Void in
                                transaction.applyIncomingReadMaxId(id)
                            }
                            |> deliverOn(strongSelf.queue)).start(completed: {
                                UNUserNotificationCenter.current().getDeliveredNotifications(completionHandler: { notifications in
                                    let notificationDebugList = notifications.map { notification -> String in
                                        if let peerIdString = notification.request.content.userInfo["peerId"] as? String, let peerIdValue = Int64(peerIdString), let messageIdString = notification.request.content.userInfo["msg_id"] as? String, let messageIdValue = Int32(messageIdString) {
                                            return "peerId: \(peerIdValue), messageId: \(messageIdValue)"
                                        } else {
                                            return "unknown: \(String(describing: notification.request.content.userInfo))"
                                        }
                                    }.joined(separator: "\n")
                                    Logger.shared.log("NotificationService \(episode)", "Filtering delivered notifications: \(notificationDebugList)")
                                    
                                    var removeIdentifiers: [String] = []
                                    for notification in notifications {
                                        if let peerIdString = notification.request.content.userInfo["peerId"] as? String, let peerIdValue = Int64(peerIdString), let messageIdString = notification.request.content.userInfo["msg_id"] as? String, let messageIdValue = Int32(messageIdString) {
                                            if PeerId(peerIdValue) == id.peerId && messageIdValue <= id.id {
                                                removeIdentifiers.append(notification.request.identifier)
                                            }
                                        }
                                    }

                                    let completeRemoval: () -> Void = {
                                        guard let strongSelf = self else {
                                            return
                                        }
                                        let _ = (getCurrentRenderedTotalUnreadCount(
                                            accountManager: strongSelf.accountManager,
                                            postbox: stateManager.postbox
                                        )
                                        |> deliverOn(strongSelf.queue)).start(next: { value in
                                            var content = NotificationContent(isLockedMessage: nil, isEmpty: true)
                                            if isCurrentAccount {
                                                content.badge = Int(value.0)
                                            }

                                            Logger.shared.log("NotificationService \(episode)", "Unread count: \(value.0), isCurrentAccount: \(isCurrentAccount)")
                                            Logger.shared.log("NotificationService \(episode)", "Updating content to \(content)")

                                            updateCurrentContent(content)

                                            completed()
                                        })
                                    }

                                    if !removeIdentifiers.isEmpty {
                                        Logger.shared.log("NotificationService \(episode)", "Will try to remove \(removeIdentifiers.count) notifications")
                                        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: removeIdentifiers)
                                        queue.after(1.0, {
                                            completeRemoval()
                                        })
                                    } else {
                                        completeRemoval()
                                    }
                                })
                            })
                        case let .readStories(peerId, maxId):
                            Logger.shared.log("NotificationService \(episode)", "Will read stories peerId: \(peerId) maxId: \(maxId)")
                            let _ = (stateManager.postbox.transaction { transaction -> Void in
                            }
                            |> deliverOn(strongSelf.queue)).start(completed: {
                                UNUserNotificationCenter.current().getDeliveredNotifications(completionHandler: { notifications in
                                    var removeIdentifiers: [String] = []
                                    for notification in notifications {
                                        if let peerIdString = notification.request.content.userInfo["peerId"] as? String, let peerIdValue = Int64(peerIdString), let messageIdString = notification.request.content.userInfo["story_id"] as? String, let messageIdValue = Int32(messageIdString) {
                                            if PeerId(peerIdValue) == peerId && messageIdValue <= maxId {
                                                removeIdentifiers.append(notification.request.identifier)
                                            }
                                        }
                                    }

                                    let completeRemoval: () -> Void = {
                                        let content = NotificationContent(isLockedMessage: nil, isEmpty: true)
                                        updateCurrentContent(content)
                                        
                                        completed()
                                    }

                                    if !removeIdentifiers.isEmpty {
                                        Logger.shared.log("NotificationService \(episode)", "Will try to remove \(removeIdentifiers.count) notifications")
                                        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: removeIdentifiers)
                                        queue.after(1.0, {
                                            completeRemoval()
                                        })
                                    } else {
                                        completeRemoval()
                                    }
                                })
                            })
                        }
                    } else {
                        let content = NotificationContent(isLockedMessage: nil)
                        updateCurrentContent(content)

                        completed()
                    }
                }))
            })
        })
    }

    deinit {
        self.pollDisposable.dispose()
        self.stateManager?.network.shouldKeepConnection.set(.single(false))
    }
}

@available(iOSApplicationExtension 10.0, iOS 10.0, *)
private final class BoxedNotificationServiceHandler {
    let value: NotificationServiceHandler?

    init(value: NotificationServiceHandler?) {
        self.value = value
    }
}

@available(iOSApplicationExtension 10.0, iOS 10.0, *)
@objc(NotificationService)
final class NotificationService: UNNotificationServiceExtension {
    private var impl: QueueLocalObject<BoxedNotificationServiceHandler>?

    private var initialContent: UNNotificationContent?
    private let content = Atomic<NotificationContent?>(value: nil)
    private var contentHandler: ((UNNotificationContent) -> Void)?
    private let completionLock = NSLock()
    private var currentRequestIdentifier: String?
    private var episode: String?
    private var recoveryEnabled = false // MARK: Regram
    private var recoveryPreferences: RGNotificationPreferenceSnapshot?
    private let rgAccountStartupDisposable = MetaDisposable()
    private var receivedAt: CFAbsoluteTime = 0
    // MARK: Regram — completion uses an immutable snapshot of its own request.
    private var rgDeadlineWorkItem: DispatchWorkItem?
    private struct RGDelivery {
        let handler: (UNNotificationContent) -> Void
        let content: NotificationContent?
        let initialContent: UNNotificationContent?
        let requestIdentifier: String?
        let episode: String?
        let recoveryEnabled: Bool
    }
    // MARK: Regram
    
    override init() {
        super.init()
    }
    
    // MARK: Regram
    func removeEmptyNotificationsOnce() {
        // MARK: Regram — cleanup also covers failed filtering and unmarked system fallbacks.
        self.completionLock.lock()
        let recoveryEnabled = self.recoveryEnabled
        self.completionLock.unlock()
        if recoveryEnabled {
            RGNotificationRecovery.removeDeliveredPlaceholders()
        } else if RG_SILENCE_EMPTY_NOTIFICATIONS {
            UNUserNotificationCenter.current().getDeliveredNotifications { notifications in
                let ids = notifications.filter { $0.request.content.threadIdentifier == "empty-notification" }.map { $0.request.identifier }
                if !ids.isEmpty { UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: ids) }
            }
        }
    }

    func removeEmptyNotifications() {
        self.completionLock.lock()
        let requestId = self.currentRequestIdentifier
        let recoveryEnabled = self.recoveryEnabled
        self.completionLock.unlock()
        guard let requestId else { return }
        self.removeEmptyNotifications(requestId: requestId, recoveryEnabled: recoveryEnabled)
    }

    private func removeEmptyNotifications(requestId: String, recoveryEnabled: Bool? = nil) {
        let enabled: Bool
        if let recoveryEnabled {
            enabled = recoveryEnabled
        } else {
            self.completionLock.lock()
            enabled = self.recoveryEnabled
            self.completionLock.unlock()
        }
        guard enabled || RG_SILENCE_EMPTY_NOTIFICATIONS else { return }
        NotificationService.removeEmptyNotification(requestId: requestId, attempt: 0, recoveryEnabled: enabled)
    }

    // Static, capturing nothing: the retries run after the content handler was called, when the
    // extension object may already have been released. A weak reference then ended the chain after
    // the first miss and left the silenced row in place until the app's own sweep on next launch.
    private static func removeEmptyNotification(requestId: String, attempt: Int, recoveryEnabled: Bool) {
        guard attempt < 8 else { return }
        let delay = min(1.0, 0.05 * pow(2.0, Double(attempt)))
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + delay) {
            UNUserNotificationCenter.current().getDeliveredNotifications { notifications in
                let matches = notifications.filter { $0.request.identifier == requestId && (recoveryEnabled ? RGNotificationRecovery.shouldRemove($0.request.content) : $0.request.content.threadIdentifier == "empty-notification") }
                if !matches.isEmpty {
                    UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [requestId])
                } else {
                    NotificationService.removeEmptyNotification(requestId: requestId, attempt: attempt + 1, recoveryEnabled: recoveryEnabled)
                }
            }
        }
    }

    private func rgTakeDelivery(episode: String? = nil) -> RGDelivery? {
        self.completionLock.lock()
        defer { self.completionLock.unlock() }
        if let episode, self.episode != episode { return nil }
        guard let handler = self.contentHandler else { return nil }
        let result = RGDelivery(handler: handler, content: self.content.with({ $0 }), initialContent: self.initialContent, requestIdentifier: self.currentRequestIdentifier, episode: self.episode, recoveryEnabled: self.recoveryEnabled)
        self.contentHandler = nil
        self.rgDeadlineWorkItem?.cancel()
        self.rgDeadlineWorkItem = nil
        return result
    }

    private func rgIsPendingRequest(_ episode: String) -> Bool {
        self.completionLock.lock()
        defer { self.completionLock.unlock() }
        return self.episode == episode && self.contentHandler != nil
    }

    // MARK: Regram — checking ownership and publishing content must be atomic.
    private func rgUpdateCurrentContent(_ value: NotificationContent, episode: String) {
        self.completionLock.lock()
        defer { self.completionLock.unlock() }
        guard self.episode == episode, self.contentHandler != nil else { return }
        var snapshot = value
        snapshot.recoveryEnabled = self.recoveryEnabled
        snapshot.recoveryPreferences = self.recoveryPreferences
        let _ = self.content.swap(snapshot)
    }

    // MARK: Regram — network/database stalls also happen after installation.
    // A separate queue can finish even while the worker awaits account data.
    private func rgComplete(episode: String? = nil, reason: String) {
        guard let delivery = self.rgTakeDelivery(episode: episode) else { return }
        Logger.shared.log("NotificationService \(delivery.episode ?? "???")", "Completing: \(reason), hasContent=\(delivery.content != nil)")
        self.rgAccountStartupDisposable.set(nil)
        self.rgDeliver(delivery)
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.completionLock.lock()
            defer { self.completionLock.unlock() }
            if self.episode == delivery.episode {
                self.impl = nil
            }
        }
    }
    
    override func didReceive(_ request: UNNotificationRequest, withContentHandler contentHandler: @escaping (UNNotificationContent) -> Void) {
        // MARK: Regram — an OS request identifier may be reused; each receive
        // needs its own generation for callbacks and deadline ownership.
        self.rgComplete(reason: "superseded")
        // MARK: Regram — refresh shared preference wrappers across reused extension invocations.
        RGSimpleSettings.shared.reloadSharedPreferences()
        let recoveryEnabled = RGNotificationExperiment.isEnabled
        let receivedAt = CFAbsoluteTimeGetCurrent()
        let episode = UUID().uuidString
        let deadline = DispatchWorkItem { [weak self] in
            self?.rgComplete(episode: episode, reason: "processing deadline")
        }
        let sharedDefaults = rgCurrentGroupUserDefaults()
        let snapshot = RGNotificationPreferenceSnapshot(defaults: sharedDefaults)
        self.completionLock.lock()
        self.episode = episode
        self.receivedAt = receivedAt
        self.initialContent = request.content
        let _ = self.content.swap(nil)
        self.currentRequestIdentifier = request.identifier
        self.contentHandler = contentHandler
        self.recoveryEnabled = recoveryEnabled
        // MARK: Regram — read the shared preferences for every request, not only in the recovery
        // experiment: iOS reuses this process, so process-wide caches would keep pre-change settings
        // (pinned/mention policies are process-wide constants otherwise).
        self.recoveryPreferences = snapshot
        self.rgDeadlineWorkItem = deadline
        self.impl = nil
        self.completionLock.unlock()

        self.removeEmptyNotificationsOnce() // MARK: Regram — before database/network startup.
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + RGNotificationPolicy.processingDeadline, execute: deadline)
        self.rgStartHandler(request: request, episode: episode, attempt: 1, recoveryEnabled: recoveryEnabled)
    }

    // MARK: Regram — transient App Group resolution can also fail before an
    // account is opened. Retries belong to this request and stop after expiry.
    private func rgStartHandler(request: UNNotificationRequest, episode: String, attempt: Int, recoveryEnabled: Bool, preparedAccountManager: AccountManager<TelegramAccountManagerTypes>? = nil, didPrepare: Bool = false) {
        guard self.rgIsPendingRequest(episode) else { return }
        // MARK: Regram — prepare metadata asynchronously with a failable, non-destructive path.
        if recoveryEnabled && !didPrepare {
            setValueBoxStrictErrorHandling(true)
            guard let container = rgDataContainerURL(),
                  (try? PasscodeEnvironment.shared.configure(PasscodeConfiguration(appGroupIdentifier: rgAppGroupIdentifier(), processRole: .appExtension))) != nil else {
                self.rgComplete(episode: episode, reason: "shared container unavailable")
                return
            }
            self.rgAccountStartupDisposable.set(((openNotificationAccountManager(basePath: rootPathForBasePath(container.path) + "/accounts-metadata") as Signal<AccountManager<TelegramAccountManagerTypes>?, NoError>)
            |> deliverOnMainQueue).start(next: { [weak self] manager in
                guard let self, self.rgIsPendingRequest(episode) else { return }
                if manager == nil, attempt < RGNotificationPolicy.maximumStartupAttempts {
                    Queue.mainQueue().after(RGNotificationPolicy.retryDelay(attempt: attempt)) { [weak self] in
                        self?.rgStartHandler(request: request, episode: episode, attempt: attempt + 1, recoveryEnabled: recoveryEnabled)
                    }
                } else if manager == nil {
                    self.rgComplete(episode: episode, reason: "metadata unavailable")
                } else {
                    self.rgStartHandler(request: request, episode: episode, attempt: attempt, recoveryEnabled: recoveryEnabled, preparedAccountManager: manager, didPrepare: true)
                }
            }))
            return
        }
        self.completionLock.lock()
        let receivedAt = self.receivedAt
        let recoveryPreferences = self.recoveryPreferences
        let isStillPending = self.episode == episode && self.contentHandler != nil
        self.completionLock.unlock()
        guard isStillPending else { return }
        let newImpl = QueueLocalObject(queue: queue, generate: { [weak self] in
            guard self?.rgIsPendingRequest(episode) == true else { return BoxedNotificationServiceHandler(value: nil) }
            let handler = NotificationServiceHandler(
                queue: queue,
                episode: episode,
                updateCurrentContent: { value in
                    self?.rgUpdateCurrentContent(value, episode: episode)
                },
                completed: {
                    self?.rgComplete(episode: episode, reason: "handler completed")
                },
                requestIdentifier: request.identifier,
                payload: request.content.userInfo,
                recoveryEnabled: recoveryEnabled,
                preparedAccountManager: preparedAccountManager,
                receivedAt: receivedAt,
                recoveryPreferences: recoveryPreferences
            )
            // MARK: Regram — a handler that fails to start never calls `completed`, so the push used
            // to wait out the whole time limit and then show its placeholder alert.
            if handler == nil, let strongSelf = self, strongSelf.rgIsPendingRequest(episode) {
                if attempt < RGNotificationPolicy.maximumStartupAttempts {
                    queue.after(RGNotificationPolicy.retryDelay(attempt: attempt)) { [weak self] in
                        DispatchQueue.main.async { [weak self] in
                            guard let self, self.rgIsPendingRequest(episode) else { return }
                            self.completionLock.lock()
                            if self.episode == episode { self.impl = nil }
                            self.completionLock.unlock()
                            self.rgStartHandler(request: request, episode: episode, attempt: attempt + 1, recoveryEnabled: recoveryEnabled)
                        }
                    }
                } else {
                    strongSelf.rgComplete(episode: episode, reason: "handler startup exhausted")
                }
            }
            return BoxedNotificationServiceHandler(value: handler)
        })
        self.completionLock.lock()
        if self.episode == episode && self.contentHandler != nil {
            self.impl = newImpl
        }
        self.completionLock.unlock()
    }

    // MARK: Regram — delivers `generated`, then sweeps it out of Notification Center if `generate()`
    // silenced it (see RG_SILENCE_EMPTY_NOTIFICATIONS): a silenced notification is still delivered.
    private func rgDeliver(_ delivery: RGDelivery) {
        let generated: UNNotificationContent
        if let content = delivery.content {
            generated = content.generate()
        } else if let initial = delivery.initialContent, initial.userInfo["p"] is String || (delivery.recoveryEnabled && RGNotificationRecovery.shouldRemove(initial)) {
            // An unresolved encrypted alert is the server placeholder, not the
            // decrypted privacy preview. Preserve its badge in the passive fallback.
            var content = NotificationContent(isLockedMessage: nil, isEmpty: true)
            content.recoveryEnabled = delivery.recoveryEnabled
            content.badge = delivery.recoveryEnabled ? nil : initial.badge?.intValue
            generated = content.generate()
        } else {
            delivery.handler(delivery.initialContent ?? UNNotificationContent())
            return
        }
        let isSilenced = generated.threadIdentifier == "empty-notification"
        var delivered = generated
        // A notification with nothing to show still has to update the badge. The failure paths
        // (no account could be opened, a payload that did not decrypt) give up before counting
        // anything, so fall back to the badge the push itself carried — except for a push meant for
        // another session, whose badge counts another account.
        let isForeignSession = delivery.content?.isForeignSession ?? false
        let isControl = delivery.content.map { $0.isEmpty || $0.dismissAfterDelivery || $0.forceIsEmpty } ?? false
        let silenceEmpty = delivery.recoveryEnabled ? RG_RECOVERY_SILENCE_EMPTY_NOTIFICATIONS : RG_SILENCE_EMPTY_NOTIFICATIONS
        if silenceEmpty, generated.badge == nil, (!delivery.recoveryEnabled || (delivery.content != nil && delivery.content?.routingUnavailable != true)), RGNotificationPolicy.shouldRecoverBadge(foreignSession: isForeignSession, markedControl: isControl), isSilenced || (generated.title.isEmpty && generated.body.isEmpty), let badge = delivery.initialContent?.badge, let mutable = generated.mutableCopy() as? UNMutableNotificationContent {
            mutable.badge = badge
            delivered = mutable
        }
        // MARK: Regram — distinguish intentional privacy previews and real messages whose text
        // happens to match the server placeholder from unresolved encrypted/control pushes.
        let expectedSuppression = delivery.content.map { $0.shouldSuppressAsEmptyControlNotification || $0.isForeignSession } ?? (delivery.initialContent?.userInfo["p"] is String || delivery.initialContent.map(RGNotificationRecovery.shouldRemove) == true)
        if delivery.recoveryEnabled, !expectedSuppression, delivery.content != nil, let resolved = delivered.mutableCopy() as? UNMutableNotificationContent {
            resolved.userInfo[RGNotificationRecovery.resolvedKey] = true
            delivered = resolved
        }
        self.removeEmptyNotificationsOnce()
        delivery.handler(delivered)
        // Cleanup is independent of the eligibility decision: APNs headers or signing can still
        // prevent an apparently authorized empty-content filter from taking effect.
        if (delivery.recoveryEnabled && expectedSuppression) || isSilenced, let requestId = delivery.requestIdentifier {
            self.removeEmptyNotifications(requestId: requestId, recoveryEnabled: delivery.recoveryEnabled)
        }
    }

    deinit { self.rgAccountStartupDisposable.dispose() }

    override func serviceExtensionTimeWillExpire() {
        self.rgAccountStartupDisposable.set(nil)
        self.completionLock.lock()
        self.impl = nil
        self.completionLock.unlock()
        self.rgComplete(reason: "system expiry")
    }
}

typealias CMJImage = UIImage

// MARK: - Public Namespace

/// A lightweight utility for turning ordinary bitmap images into ``NSAdaptiveImageGlyph`` (Apple “Genmoji”) objects.
///
/// ## Overview
/// The public API is minimal — a single call to generate a glyph and helper utilities for
/// de/serialising attributed strings.
///
/// ```swift
/// // Synchronous usage
/// let glyph = try Customoji.makeGlyph(
///     from: image,
///     description: "alt text",
///     cropToSquare: true
/// )
/// let attr = NSAttributedString(adaptiveImageGlyph: glyph, attributes: [:])
/// ```
///
/// ## Requirements
/// * iOS 18 / macOS 15
/// * Swift 5.10+
///
/// ## Topics
/// - Generating glyphs: ``makeGlyph(from:description:identifier:tileSizes:cropToSquare:heicQuality:)``
/// - Generating glyphs asynchronously: ``makeGlyphAsync(from:description:identifier:tileSizes:cropToSquare:heicQuality:)``
/// - Serialising: ``decompose(_:)`` / ``recompose(plain:ranges:blobs:)``
///
public struct Customoji {

    // MARK: Library-scoped Errors
    /// Errors that can be thrown by ``Customoji``.
    public enum Error: Swift.Error, LocalizedError {
        /// The input image is not square and ``makeGlyph(from:description:identifier:tileSizes:cropToSquare:heicQuality:)`` was called with `cropToSquare == false`.
        case nonSquare
        /// The longest side of the input image exceeds ``maxSide`` pixels (defaults to 4096).
        case imageTooLarge
        /// Failed to create an in-memory HEIC container via *Image I/O*.
        case heicDestinationCreationFailed
        /// Failed to finalise the HEIC container after writing all tiles.
        case heicFinalizeFailed
        /// Internal resize operation failed when generating a tile.
        case imageScaleFailed
        /// A `CGImage` representation could not be extracted from the source image.
        case cgImageUnavailable
        /// The `tileSizes` parameter was empty, not strictly ascending, contained duplicates, or exceeded the source size.
        case invalidTileSizes
        /// No tiles were generated — normally unreachable unless all requested sizes were invalid.
        case noTilesGenerated
        /// The current platform is neither UIKit- nor AppKit-based (unlikely in practice).
        case unsupportedPlatform
        /// The `heicQuality` parameter was outside the 0.0 … 1.0 range.
        case invalidHeicQuality
        /// Cropping or scaling to a square failed.
        case squareCropFailed

        /// Textual description suitable for presenting to users.
        public var errorDescription: String? {
            switch self {
            case .nonSquare: return "Input image must be square."
            case .imageTooLarge:
                return "Source image is too large to process safely."
            case .heicDestinationCreationFailed:
                return
                    "Failed to create an in-memory HEIC destination container."
            case .heicFinalizeFailed: return "Failed to finalize HEIC encoding."
            case .imageScaleFailed: return "Failed to rescale CGImage tile."
            case .cgImageUnavailable:
                return "Unable to obtain CGImage from the source image."
            case .invalidTileSizes:
                return
                    "Tile sizes must be unique, strictly ascending, and not exceed the source size."
            case .noTilesGenerated:
                return "No tiles were generated from the source image."
            case .unsupportedPlatform:
                return
                    "Unsupported platform when attempting to extract CGImage."
            case .invalidHeicQuality:
                return "HEIC quality must be between 0.0 and 1.0."
            case .squareCropFailed:
                return "Failed to create a square crop of the input image."
            }
        }
    }

    /// Default tile sizes (in pixels) officially used by Apple for Genmoji.
    public static let defaultTileSizes = [40, 64, 96, 160, 320]

    /// Maximum allowed side length (in pixels) to guard against excessive memory consumption.
    private static let maxSide = 4_096

    // MARK: - Synchronous Builder
    #if swift(>=5.10)
        @available(iOS 18.0, macCatalyst 18.0, macOS 15.0, *)
        /// Generates an ``NSAdaptiveImageGlyph`` synchronously on the **current** thread.
        ///
        /// - Parameters:
        ///   - image: Source image. Can be rectangular; see `cropToSquare`.
        ///   - description: A human-readable accessibility description (VoiceOver/Narrator).
        ///   - identifier: A globally unique content identifier. Defaults to a fresh UUID.
        ///   - tileSizes: Desired tile sizes, in pixels. Must be strictly ascending. Defaults to ``defaultTileSizes``.
        ///   - cropToSquare: When `true`, the central square area is cropped if the input image is not square.
        ///   - heicQuality: Lossy compression quality between `0.0` and `1.0`. Defaults to `0.8`.
        /// - Throws: ``Customoji/Error`` if validation or encoding fails.
        /// - Returns: A fully-formed glyph ready for attribution.
        static func makeGlyph(
            from image: CMJImage,
            description: String,
            identifier: String = UUID().uuidString,
            tileSizes: [Int] = defaultTileSizes,
            cropToSquare: Bool = false,
            heicQuality: CGFloat = 0.8
        ) throws -> NSAdaptiveImageGlyph {
            try validatePixelSide(of: image)
            let cg = try extractCGImage(from: image)

            return try coreMakeGlyph(
                from: cg,
                description: description,
                identifier: identifier,
                tileSizes: tileSizes,
                cropToSquare: cropToSquare,
                heicQuality: heicQuality
            )
        }
    #endif

    // MARK: - AttributedString Utilities
    #if swift(>=5.10)
        @available(iOS 18.0, macCatalyst 18.0, macOS 15.0, *)
        /// Breaks an ``NSAttributedString`` that may contain adaptive-image glyphs into three parts.
        ///
        /// This is handy when you need to **serialise** rich text for network transport or persistent
        /// storage, because `NSAdaptiveImageGlyph` itself is not `Codable`.
        ///
        /// ```swift
        /// let (plain, ranges, blobs) = Customoji.decompose(attrString)
        /// ```
        ///
        /// - Returns: A tuple where:
        ///   - plain: UTF-16 plain text.
        ///   - ranges: An array mapping text ranges to glyph identifiers.
        ///   - blobs: A dictionary mapping identifier → raw HEIC data.
        @inlinable
        public static func decompose(_ attr: NSAttributedString) -> (
            plain: String, ranges: [(NSRange, String)], blobs: [String: Data]
        ) {
            var ranges = [(NSRange, String)]()
            var blobs = [String: Data]()

            attr.enumerateAttribute(
                .adaptiveImageGlyph,
                in: NSRange(location: 0, length: attr.length)
            ) { value, range, _ in
                guard let g = value as? NSAdaptiveImageGlyph else { return }
                let id = g.contentIdentifier
                ranges.append((range, id))
                blobs[id] = blobs[id] ?? g.imageContent
            }

            return (attr.string, ranges, blobs)
        }

        @available(iOS 18.0, macCatalyst 18.0, macOS 15.0, *)
        /// Reassembles an attributed string previously produced by ``decompose(_:)``.
        ///
        /// - Parameters:
        ///   - plain: The plain UTF-16 text.
        ///   - ranges: An array of `(NSRange, identifier)` pairs.
        ///   - blobs: A dictionary of identifier → HEIC data. *Must* contain every identifier referenced by `ranges`.
        /// - Returns: A fully restored `NSAttributedString` with adaptive-image glyphs reinstated.
        public static func recompose(
            plain: String,
            ranges: [(NSRange, String)],
            blobs: [String: Data]
        ) -> NSAttributedString {
            let out = NSMutableAttributedString(string: plain)
            var cache = [String: NSAdaptiveImageGlyph]()

            ranges.forEach { (range, id) in
                if cache[id] == nil, let data = blobs[id] {
                    cache[id] = NSAdaptiveImageGlyph(imageContent: data)
                }
                if let glyph = cache[id] {
                    out.addAttribute(
                        .adaptiveImageGlyph,
                        value: glyph,
                        range: range
                    )
                }
            }
            return out
        }
    #endif

    // MARK: - Helper: Pixel-Side Validation
    /// Ensures that the image’s **longer edge** does not exceed ``maxSide`` pixels, guarding against
    /// excessive memory usage during HEIC encoding.
    private static func validatePixelSide(of image: CMJImage) throws {
        #if canImport(UIKit)
            let scale = image.scale == 0 ? 1 : image.scale
            let px = Int(max(image.size.width, image.size.height) * scale)
        #elseif canImport(AppKit)
            let px = Int(
                max(image.size.width, image.size.height)
                    * CGFloat(NSScreen.main?.backingScaleFactor ?? 1)
            )
        #endif
        guard px <= maxSide else { throw Error.imageTooLarge }
    }
}

// =============================================================
//  Below this line lies the internal implementation.
//  Public-facing symbols have already been documented above.
// =============================================================

// MARK: - Core Builder
@available(iOS 18.0, macCatalyst 18.0, macOS 15.0, *)
extension Customoji {
    @Sendable fileprivate static func coreMakeGlyph(
        from original: CGImage,
        description: String,
        identifier: String,
        tileSizes: [Int],
        cropToSquare: Bool,
        heicQuality: CGFloat
    ) throws -> NSAdaptiveImageGlyph {
        let cg = try ensureSquare(original, cropIfNeeded: cropToSquare)
        guard cg.width <= maxSide else { throw Error.imageTooLarge }

        let validSizes = try validatedTileSizes(tileSizes, max: cg.width)
        let data = try heicData(
            from: cg,
            id: identifier,
            description: description,
            tileSizes: validSizes,
            quality: heicQuality
        )
        return NSAdaptiveImageGlyph(imageContent: data)
    }
}

// MARK: - HEIC Encoder
@available(iOS 18.0, macCatalyst 18.0, macOS 15.0, *)
extension Customoji {
    fileprivate static func heicData(
        from cg: CGImage,
        id: String,
        description: String,
        tileSizes: [Int],
        quality: CGFloat
    ) throws -> Data {
        guard (0...1).contains(quality) else { throw Error.invalidHeicQuality }

        let destData = NSMutableData()
        guard
            let dest = CGImageDestinationCreateWithData(
                destData,
                "public.heic" as CFString, // MARK: Regram — UTType is iOS 14; this extension keeps a 13.0 floor
                tileSizes.count,
                nil
            )
        else {
            throw Error.heicDestinationCreationFailed
        }

        // Attach Genmoji metadata
        let meta = CGImageMetadataCreateMutable()
        CGImageMetadataSetValueWithPath(
            meta,
            nil,
            "tiff:\(kCGImagePropertyTIFFDocumentName)" as CFString,
            id as CFString
        )
        CGImageMetadataSetValueWithPath(
            meta,
            nil,
            "dc:description" as CFString,
            description as CFString
        )

        for (idx, side) in tileSizes.enumerated() {
            if Task.isCancelled { throw CancellationError() }
            guard let img = cg.scaled(to: side) else {
                throw Error.imageScaleFailed
            }
            let opts =
                [kCGImageDestinationLossyCompressionQuality: quality]
                as CFDictionary
            if idx == 0 {
                CGImageDestinationAddImageAndMetadata(dest, img, meta, opts)
            } else {
                CGImageDestinationAddImage(dest, img, opts)
            }
        }

        guard CGImageDestinationFinalize(dest) else {
            throw Error.heicFinalizeFailed
        }
        return destData as Data
    }
}

// MARK: - CGImage Helpers
extension CGImage {
    /// Returns a copy whose longer edge equals `side` pixels. *Assumes the input is already square.*
    fileprivate func scaled(to side: Int) -> CGImage? {
        guard width != side else { return self }
        guard let cs = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }

        let hasAlpha: Bool = {
            switch alphaInfo {
            case .none, .noneSkipFirst, .noneSkipLast: return false
            default: return true
            }
        }()
        let bitmapInfo: UInt32 =
            hasAlpha
            ? CGImageAlphaInfo.premultipliedLast.rawValue
            : CGImageAlphaInfo.noneSkipLast.rawValue

        guard
            let ctx = CGContext(
                data: nil,
                width: side,
                height: side,
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: cs,
                bitmapInfo: bitmapInfo
            )
        else { return nil }

        ctx.interpolationQuality = .high
        ctx.draw(self, in: CGRect(x: 0, y: 0, width: side, height: side))
        return ctx.makeImage()
    }
}

// MARK: - Image Extraction Helpers
extension Customoji {
    fileprivate static func extractCGImage(from image: CMJImage) throws
        -> CGImage
    {
        #if canImport(UIKit)
            if let cg = (image as UIImage).cgImage { return cg }

            var rendered: CGImage?
            let work = { rendered = renderCGImage(image) }
            if Thread.isMainThread {
                work()
            } else {
                DispatchQueue.main.sync(execute: work)
            }
            if let cg = rendered { return cg }
        #elseif canImport(AppKit)
            var rect = CGRect(origin: .zero, size: image.size)
            if let cg = (image as NSImage).cgImage(
                forProposedRect: &rect,
                context: nil,
                hints: nil
            ) {
                return cg
            }
            if let tiff = (image as NSImage).tiffRepresentation,
                let rep = NSBitmapImageRep(data: tiff), let cg = rep.cgImage
            {
                return cg
            }
        #endif
        throw Error.cgImageUnavailable
    }

    #if canImport(UIKit)
        private static func renderCGImage(_ image: UIImage) -> CGImage? {
            precondition(Thread.isMainThread, "Must be on main thread")
            let fmt = UIGraphicsImageRendererFormat()
            fmt.scale = image.scale == 0 ? 1 : image.scale
            fmt.opaque = false
            return UIGraphicsImageRenderer(size: image.size, format: fmt).image
            { _ in image.draw(at: .zero) }.cgImage
        }
    #endif
}

// MARK: - Square Enforcement
extension Customoji {
    fileprivate static func ensureSquare(_ cg: CGImage, cropIfNeeded: Bool)
        throws -> CGImage
    {
        guard cg.width == cg.height else {
            guard cropIfNeeded else { throw Error.nonSquare }

            let side = min(cg.width, cg.height)
            let rect = CGRect(
                x: (cg.width - side) / 2,
                y: (cg.height - side) / 2,
                width: side,
                height: side
            )

            if let cropped = cg.cropping(to: rect) { return cropped }
            if let scaled = cg.scaled(to: side) { return scaled }
            throw Error.squareCropFailed
        }
        return cg
    }
}

// MARK: - Tile Size Validation
extension Customoji {
    fileprivate static func validatedTileSizes(_ sizes: [Int], max: Int) throws
        -> [Int]
    {
        guard !sizes.isEmpty else { throw Error.invalidTileSizes }
        for (prev, curr) in zip(sizes, sizes.dropFirst()) where curr <= prev {
            throw Error.invalidTileSizes
        }
        guard sizes.allSatisfy({ $0 > 0 && $0 <= max }) else {
            throw Error.invalidTileSizes
        }
        return sizes
    }
}

extension NotificationContent {
    var forceIsEmpty: Bool {
        if self.filteredByContentRule { return true }
        // MARK: Regram — notification options are permanent local features.
        if !self.isEmpty {
            if self.isPinned {
                var desiredAction = self.recoveryPreferences?.pinnedAction ?? PINNED_MESSAGE_ACTION
                if let chatId = chatId, let exceptionAction = (self.recoveryPreferences?.pinnedExceptions ?? PINNED_MESSAGE_ACTION_EXCEPTIONS)["\(chatId)"] {
                    desiredAction = exceptionAction
                }
                if desiredAction == "disabled" {
                    return true
                }
            }
            if self.isMentionOrReply {
                var desiredAction = self.recoveryPreferences?.mentionAction ?? MENTION_AND_REPLY_ACTION
                if let chatId = chatId, let exceptionAction = (self.recoveryPreferences?.mentionExceptions ?? MENTION_AND_REPLY_ACTION_EXCEPTIONS)["\(chatId)"] {
                    desiredAction = exceptionAction
                }
                if desiredAction == "disabled" {
                    return true
                }
            }
        }
        return false
    }
    var forceIsSilent: Bool {
        if self.isGroupMemberReminder { return false } // MARK: Regram
        if !self.silent {
            if self.isPinned {
                var desiredAction = self.recoveryPreferences?.pinnedAction ?? PINNED_MESSAGE_ACTION
                if let chatId = chatId, let exceptionAction = (self.recoveryPreferences?.pinnedExceptions ?? PINNED_MESSAGE_ACTION_EXCEPTIONS)["\(chatId)"] {
                    desiredAction = exceptionAction
                }
                if desiredAction == "silenced" {
                    return true
                }
            }
            if self.isMentionOrReply {
                var desiredAction = self.recoveryPreferences?.mentionAction ?? MENTION_AND_REPLY_ACTION
                if let chatId = chatId, let exceptionAction = (self.recoveryPreferences?.mentionExceptions ?? MENTION_AND_REPLY_ACTION_EXCEPTIONS)["\(chatId)"] {
                    desiredAction = exceptionAction
                }
                if desiredAction == "silenced" {
                    return true
                }
            }
        }
        return false
    }
}
