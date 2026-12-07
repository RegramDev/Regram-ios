// MARK: Regram — iOS 13 fallbacks for SwiftUI and UIKit API that arrived in iOS 14 or 15.
//
// The app target is built with `minimum_os_version = "13.0"` (Telegram/BUILD). Swift refuses to call
// an API newer than the deployment target unless the call sits behind `#available`, so every Reza
// settings page that used `ProgressView`, `.onChange`, `.textSelection`, `.tint` and friends goes
// through one of the wrappers below. Each wrapper keeps the modern call for iOS 14/15+ and picks the
// closest UIKit-backed equivalent below it instead of dropping the control.
//
// Everything here is deliberately `@available(iOS 13.0, *)`: the fallbacks themselves must not need
// anything newer, or the port reintroduces the same problem one level down.

import SwiftUI
import UIKit

// MARK: - Progress

/// `ProgressView` (iOS 14) with iOS 13 fallbacks.
///
/// - `RGProgressView()` / `RGProgressView("Loading…")`: an indeterminate spinner. Below iOS 14 this
///   is a `UIActivityIndicatorView` bridged into SwiftUI, so layout and animation still come from
///   UIKit.
/// - `RGProgressView(value:total:)`: a determinate bar. Below iOS 14 this is a `UIProgressView`.
@available(iOS 13.0, *)
public struct RGProgressView: View {
    private enum Kind {
        case spinner
        case labeledSpinner(String)
        case bar(value: Double?, total: Double, tint: Color?)
    }

    private let kind: Kind

    public init() {
        self.kind = .spinner
    }

    public init(_ title: String) {
        self.kind = .labeledSpinner(title)
    }

    public init(value: Double?, total: Double = 1.0, tint: Color? = nil) {
        self.kind = .bar(value: value, total: total, tint: tint)
    }

    @ViewBuilder
    public var body: some View {
        if #available(iOS 14.0, *) {
            switch self.kind {
            case .spinner:
                ProgressView()
            case let .labeledSpinner(title):
                ProgressView(title)
            case let .bar(value, total, _):
                ProgressView(value: value, total: total)
            }
        } else {
            switch self.kind {
            case .spinner:
                RGActivityIndicatorView()
            case let .labeledSpinner(title):
                HStack(spacing: 8.0) {
                    RGActivityIndicatorView()
                    Text(title)
                }
            case let .bar(value, total, tint):
                RGProgressBarView(value: value ?? 0.0, total: total, tint: tint)
                    .frame(height: 4.0)
            }
        }
    }
}

@available(iOS 13.0, *)
private struct RGActivityIndicatorView: UIViewRepresentable {
    func makeUIView(context: Context) -> UIActivityIndicatorView {
        let view = UIActivityIndicatorView(style: .medium)
        view.hidesWhenStopped = true
        view.startAnimating()
        return view
    }

    func updateUIView(_ uiView: UIActivityIndicatorView, context: Context) {
        if !uiView.isAnimating {
            uiView.startAnimating()
        }
    }
}

@available(iOS 13.0, *)
private struct RGProgressBarView: UIViewRepresentable {
    let value: Double
    let total: Double
    let tint: Color?

    func makeUIView(context: Context) -> UIProgressView {
        let view = UIProgressView(progressViewStyle: .default)
        view.progress = 0.0
        return view
    }

    func updateUIView(_ uiView: UIProgressView, context: Context) {
        let fraction = self.total > 0.0 ? self.value / self.total : 0.0
        uiView.progress = Float(min(max(fraction, 0.0), 1.0))
        if let tint = self.tint {
            uiView.progressTintColor = tint.uiColor()
        }
    }
}

// MARK: - Label

/// `Label` (iOS 14) as an image + title pair, which is all the app uses it for.
@available(iOS 13.0, *)
public struct RGLabel<Icon: View>: View {
    private let title: String
    private let icon: Icon

    public init(_ title: String, @ViewBuilder icon: () -> Icon) {
        self.title = title
        self.icon = icon()
    }

    @ViewBuilder
    public var body: some View {
        if #available(iOS 14.0, *) {
            SwiftUI.Label(title) { icon }
        } else {
            HStack(spacing: 4.0) {
                icon
                Text(title)
            }
        }
    }
}

public extension RGLabel where Icon == Image {
    init(_ title: String, systemImage: String) {
        self.init(title) { Image(systemName: systemImage) }
    }
}

// MARK: - Grid

/// `LazyVGrid` (iOS 14) with a fixed column count, falling back to rows of `HStack` on iOS 13.
///
/// Only used for short, non-scrolling option grids (app badge icons), so the lazy behaviour the
/// fallback gives up has no cost here.
@available(iOS 13.0, *)
public struct RGNameGrid<Content: View>: View {
    private let names: [String]
    private let columns: Int
    private let spacing: CGFloat
    private let content: (String) -> Content

    public init(names: [String], columns: Int, spacing: CGFloat = 8.0, @ViewBuilder content: @escaping (String) -> Content) {
        self.names = names
        self.columns = max(1, columns)
        self.spacing = spacing
        self.content = content
    }

    @ViewBuilder
    public var body: some View {
        if #available(iOS 14.0, *) {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: self.spacing), count: self.columns), spacing: self.spacing) {
                ForEach(self.names, id: \.self) { name in
                    self.content(name)
                }
            }
        } else {
            VStack(spacing: self.spacing) {
                ForEach(Array(self.rowStarts), id: \.self) { start in
                    HStack(spacing: self.spacing) {
                        ForEach(0 ..< self.columns, id: \.self) { offset in
                            if start + offset < self.names.count {
                                self.content(self.names[start + offset])
                            } else {
                                Color.clear
                            }
                        }
                    }
                }
            }
        }
    }

    private var rowStarts: [Int] {
        stride(from: 0, to: self.names.count, by: self.columns).map { $0 }
    }
}

// MARK: - View modifiers

@available(iOS 13.0, *)
public extension View {
    /// `.onChange(of:perform:)` (iOS 14). On iOS 13 the action runs when the hosting view goes away;
    /// settings pages write their final values at that point, so nothing is lost, only deferred.
    func rgOnChange<Value: Equatable>(of value: Value, perform action: @escaping (Value) -> Void) -> some View {
        self.modifier(RGOnChangeModifier(value: value, action: action))
    }

    /// `.accessibilityLabel(_:)` (iOS 14), backed by the iOS 13 `accessibility(label:)` modifier.
    func rgAccessibilityLabel(_ text: String) -> some View {
        self.modifier(RGAccessibilityLabelModifier(text: text))
    }

    /// `.accessibilityValue(_:)` (iOS 14).
    func rgAccessibilityValue(_ text: String) -> some View {
        self.modifier(RGAccessibilityValueModifier(text: text))
    }

    /// `.textSelection(.enabled)` (iOS 15). Below iOS 15 the text stays non-selectable.
    func rgTextSelection(_ enabled: Bool = true) -> some View {
        self.modifier(RGTextSelectionModifier(enabled: enabled))
    }

    /// `.tint(_:)` (iOS 15), falling back to `.accentColor(_:)` which iOS 13 honours for controls.
    func rgTint(_ color: Color) -> some View {
        self.modifier(RGTintModifier(color: color))
    }

    /// `.pickerStyle(.menu)` (iOS 14). Below iOS 14 the picker keeps its context default, which in a
    /// hosted settings list is the platform's own row picker.
    func rgMenuPickerStyle() -> some View {
        self.modifier(RGMenuPickerStyleModifier())
    }
}

@available(iOS 13.0, *)
private struct RGOnChangeModifier<Value: Equatable>: ViewModifier {
    let value: Value
    let action: (Value) -> Void

    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(iOS 14.0, *) {
            content.onChange(of: self.value, perform: self.action)
        } else {
            content.onDisappear { self.action(self.value) }
        }
    }
}

@available(iOS 13.0, *)
private struct RGAccessibilityLabelModifier: ViewModifier {
    let text: String

    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(iOS 14.0, *) {
            content.accessibilityLabel(Text(self.text))
        } else {
            content.accessibility(label: Text(self.text))
        }
    }
}

@available(iOS 13.0, *)
private struct RGAccessibilityValueModifier: ViewModifier {
    let text: String

    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(iOS 14.0, *) {
            content.accessibilityValue(Text(self.text))
        } else {
            content.accessibility(value: Text(self.text))
        }
    }
}

@available(iOS 13.0, *)
private struct RGTextSelectionModifier: ViewModifier {
    let enabled: Bool

    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(iOS 15.0, *) {
            if self.enabled {
                content.textSelection(.enabled)
            } else {
                content.textSelection(.disabled)
            }
        } else {
            content
        }
    }
}

@available(iOS 13.0, *)
private struct RGTintModifier: ViewModifier {
    let color: Color

    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(iOS 15.0, *) {
            content.tint(self.color)
        } else {
            content.accentColor(self.color)
        }
    }
}

// MARK: - Unsupported page

/// Stand-in for a hosted page whose implementation needs a newer system than the device runs.
/// Used instead of failing to present anything, so the settings row still explains itself.
@available(iOS 13.0, *)
public struct RGUnsupportedSystemView: View {
    private let minimumSystem: String

    public init(minimumSystem: String) {
        self.minimumSystem = minimumSystem
    }

    public var body: some View {
        VStack(spacing: 12.0) {
            Image(systemName: "exclamationmark.circle")
                .font(.system(size: 34.0))
                .foregroundColor(.secondary)
            Text("此功能需要 iOS " + self.minimumSystem + " 或更高版本")
                .font(.headline)
                .multilineTextAlignment(.center)
            Text("This feature requires iOS " + self.minimumSystem + " or later.")
                .font(.footnote)
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
        }
        .padding(24.0)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

@available(iOS 13.0, *)
private struct RGMenuPickerStyleModifier: ViewModifier {
    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(iOS 14.0, *) {
            content.pickerStyle(.menu)
        } else {
            content
        }
    }
}
