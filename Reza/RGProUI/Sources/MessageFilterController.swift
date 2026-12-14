import Foundation
import UIKit
import UniformTypeIdentifiers
import SwiftUI
import RGSwiftUI
import RGStrings
import RGSimpleSettings
import AccountContext
import LegacyUI
import Display
import ItemListUI
import Postbox
import PresentationDataUtils
import SwiftSignalKit
import TelegramCore
import TelegramPresentationData

// MARK: Regram — UIDocumentPickerViewController keeps only a weak reference to its delegate, so a
// coordinator created inline would be released before the user picks anything and the callback would
// never fire. Held here for the lifetime of the picker.
private var rgMessageFilterImportDelegate: RGMessageFilterImportDelegate?

private final class RGMessageFilterImportDelegate: NSObject, UIDocumentPickerDelegate {
    private let onPick: (URL) -> Void

    init(onPick: @escaping (URL) -> Void) {
        self.onPick = onPick
        super.init()
    }

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        if let url = urls.first {
            // Copy mode hands back a file in the app's own container, so no security scope to open.
            self.onPick(url)
        }
        rgMessageFilterImportDelegate = nil
    }

    func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
        rgMessageFilterImportDelegate = nil
    }
}

// MARK: Regram — Edit/Done for the rule list. The screen sits under the wrapper's native navigation
// bar, so that its back button is the one every other Regram screen shows, and the Edit button has to
// live in that bar as well. The SwiftUI list follows `isEditing` through its edit-mode environment.
// A bar button only keeps a weak reference to its target; the view holding this object keeps it alive.
@available(iOS 13.0, *)
final class MessageFilterEditingState: NSObject, ObservableObject {
    @Published var isEditing = false {
        didSet {
            if self.isEditing != oldValue {
                self.updateButton()
            }
        }
    }

    private weak var controller: ViewController?
    private let strings: PresentationStrings

    init(controller: ViewController, strings: PresentationStrings) {
        self.controller = controller
        self.strings = strings
        super.init()
        self.updateButton()
    }

    private func updateButton() {
        let item = UIBarButtonItem(title: self.isEditing ? self.strings.Common_Done : self.strings.Common_Edit, style: self.isEditing ? .done : .plain, target: self, action: #selector(self.toggle))
        item.accessibilityLabel = self.isEditing ? self.strings.Common_Done : self.strings.Common_Edit
        self.controller?.navigationItem.rightBarButtonItem = item
    }

    @objc private func toggle() {
        self.isEditing.toggle()
    }
}

@available(iOS 13.0, *)
struct MessageFilterKeywordInputView: View {
    @Environment(\.rgSettingsColors) private var colors
    @Environment(\.lang) var lang: String
    @Binding var newKeyword: String
    let isRegex: Bool
    let onAdd: () -> Void

    /// A regex that does not compile must not be added: it would be inert and look like the filter
    /// silently stopped working, so the add button stays disabled until the pattern parses.
    private var canAdd: Bool {
        let trimmed = newKeyword.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            return false
        }
        if isRegex {
            return RGMessageFilter.compiledRegex(for: trimmed) != nil
        }
        return true
    }

    var body: some View {
        let placeholder = (isRegex ? "MessageFilter.InputPlaceholderRegex" : "MessageFilter.InputPlaceholder").i18n(lang)
        HStack(alignment: .top, spacing: 8) {
            ZStack(alignment: .topLeading) {
                RGSettingsTextEditor(text: $newKeyword, autocorrection: false)
                    .frame(height: 112)
                    .accessibilityLabel(placeholder)
                if newKeyword.isEmpty {
                    Text(placeholder)
                        .foregroundColor(colors.secondary)
                        .padding(.leading, 5)
                        .padding(.top, 8)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }

            Button(action: onAdd) {
                Image(systemName: "plus.circle.fill")
                    .foregroundColor(canAdd ? colors.accent : colors.secondary)
                    .imageScale(.large)
                    .frame(width: 44, height: 44)
            }
            .disabled(!canAdd)
            .buttonStyle(PlainButtonStyle())
            .accessibilityLabel("MessageFilter.Selection.Add".i18n(lang))
        }
    }
}

@available(iOS 13.0, *)
struct MessageFilterView: View {
    @Environment(\.rgSettingsColors) private var colors
    weak var wrapperController: LegacyController?
    let selectChats: (Set<Int64>, @escaping (Set<Int64>) -> Void) -> Void
    // MARK: Regram — editing a rule is a native pushed screen, not a SwiftUI sheet or alert. A
    // modal would have to be presented by the UIHostingController, which is a *child* of the
    // LegacyController here; that never reaches the surface and instead tears this screen down back
    // to Regram Pro. `selectChats` above already pushes a native controller for the same reason.
    let editPatternExternally: (RGMessageFilterRule, @escaping (String?, String) -> Void) -> Void
    let testRulesExternally: ([RGMessageFilterRule]) -> Void
    let openAdSamples: () -> Void
    @ObservedObject var editing: MessageFilterEditingState
    @Environment(\.lang) var lang: String

    @State private var newRuleName: String = ""
    @State private var newKeyword: String
    @State private var newIsRegex: Bool = false
    @State private var rules: [RGMessageFilterRule] {
        didSet {
            RGSimpleSettings.shared.messageFilterRules = rules
        }
    }

    init(wrapperController: LegacyController?, editing: MessageFilterEditingState, initialKeyword: String, selectChats: @escaping (Set<Int64>, @escaping (Set<Int64>) -> Void) -> Void, editPatternExternally: @escaping (RGMessageFilterRule, @escaping (String?, String) -> Void) -> Void, testRulesExternally: @escaping ([RGMessageFilterRule]) -> Void, openAdSamples: @escaping () -> Void) {
        self.wrapperController = wrapperController
        self.editing = editing
        self.selectChats = selectChats
        self.editPatternExternally = editPatternExternally
        self.testRulesExternally = testRulesExternally
        self.openAdSamples = openAdSamples
        _newKeyword = State(initialValue: initialKeyword)
        _rules = State(initialValue: RGSimpleSettings.shared.messageFilterRules)
    }

    private func subtitle(for rule: RGMessageFilterRule) -> String {
        var parts: [String] = []
        if !rule.isEnabled { parts.append("MessageFilter.Rule.Disabled".i18n(lang)) }
        if rule.isException { parts.append("MessageFilter.Rule.Keep".i18n(lang)) }
        if rule.isRegex {
            parts.append("MessageFilter.Rule.Regex".i18n(lang))
        }
        if rule.appliesToAllChats {
            parts.append("MessageFilter.Rule.AllChats".i18n(lang))
        } else {
            parts.append("MessageFilter.Rule.SelectedChats".i18n(lang) + " (\(rule.peerIds.count))")
        }
        if rule.isRegex && !rule.isValid {
            parts.append("MessageFilter.Rule.InvalidRegex".i18n(lang))
        }
        return parts.joined(separator: " · ")
    }

    // MARK: Regram — export/import sits on the keyword list header rather than in the navigation
    // bar, whose two slots are already taken by the back button and Edit.
    @ViewBuilder
    private var keywordsHeader: some View {
        HStack {
            Text("MessageFilter.Keywords.Title".i18n(lang))
            Spacer()
            if #available(iOS 14.0, *) {
                Menu {
                    Button("MessageFilter.Export".i18n(lang)) { exportRules() }
                        .disabled(rules.isEmpty)
                    Button("MessageFilter.Import".i18n(lang)) { importRules() }
                    Button("MessageFilter.Test.Title".i18n(lang)) { testRulesExternally(rules) }
                    if !rules.isEmpty {
                        Divider()
                        if #available(iOS 15.0, *) {
                            Button("MessageFilter.ClearAll".i18n(lang), role: .destructive) { confirmClearAllRules() }
                        } else {
                            Button("MessageFilter.ClearAll".i18n(lang)) { confirmClearAllRules() }
                        }
                    }
                } label: {
                    // The header's own font is a small caps caption, which would make the control
                    // both hard to see and hard to hit.
                    Image(systemName: "ellipsis.circle")
                        .font(.body)
                        .foregroundColor(.accentColor)
                }
            }
        }
    }

    var bodyContent: some View {
            RGSettingsList {
                RGSettingsSection(header: Text("AdSamples.AutomaticSection".i18n(lang)), footer: Text("AdSamples.EntryNotice".i18n(lang))) {
                    Button(action: openAdSamples) {
                        HStack { Text("AdSamples.Title".i18n(lang)).foregroundColor(colors.primary); Spacer(); Image(systemName: "chevron.right").rgSecondaryText() }
                            .contentShape(Rectangle())
                    }
                }
                RGSettingsSection(footer: Text("MessageFilter.SubTitle".i18n(lang) + "\n\n" + "MessageFilter.Regex.Notice".i18n(lang))) {
                    TextField("MessageFilter.Rule.NamePlaceholder".i18n(lang), text: $newRuleName)
                        .foregroundColor(colors.primary)
                    MessageFilterKeywordInputView(newKeyword: $newKeyword, isRegex: newIsRegex, onAdd: addRule)
                    Toggle("MessageFilter.Regex".i18n(lang), isOn: $newIsRegex)
                }

                RGSettingsSection(header: keywordsHeader, footer: Text("MessageFilter.Rules.Notice".i18n(lang))) {
                    ForEach(rules.reversed(), id: \.id) { rule in
                        // Tap edits the keyword/name, long press reaches everything else. The scope
                        // picker is a full-screen chat selector, which is too heavy to be what a
                        // stray tap lands on.
                        Button(action: {
                            editPattern(of: rule)
                        }) {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    if let name = rule.displayName {
                                        Text(name)
                                            .fontWeight(.medium)
                                            .foregroundColor(rule.isEnabled ? colors.primary : colors.secondary)
                                            .lineLimit(1)
                                        Text(rule.pattern)
                                            .font(.footnote)
                                            .foregroundColor(colors.secondary)
                                            .lineLimit(2)
                                    } else {
                                        Text(rule.pattern)
                                            .foregroundColor(rule.isEnabled ? colors.primary : colors.secondary)
                                            .lineLimit(2)
                                    }
                                    Text(subtitle(for: rule))
                                        .font(.caption)
                                        .rgSecondaryText()
                                }
                                Spacer()
                                Image(systemName: "pencil")
                                    .font(.caption)
                                    .rgSecondaryText()
                            }
                        }
                        .contextMenu {
                            Button(rule.isEnabled ? "MessageFilter.Rule.Disable".i18n(lang) : "MessageFilter.Rule.Enable".i18n(lang)) { toggleEnabled(of: rule) }
                            Button(rule.isException ? "MessageFilter.Rule.Hide".i18n(lang) : "MessageFilter.Rule.Keep".i18n(lang)) { toggleException(of: rule) }
                            Button(action: {
                                editScope(of: rule)
                            }) {
                                Text("MessageFilter.Rule.LimitToChats".i18n(lang))
                            }
                            Button(action: {
                                toggleRegex(of: rule)
                            }) {
                                Text(rule.isRegex ? "MessageFilter.Rule.MakePlain".i18n(lang) : "MessageFilter.Rule.MakeRegex".i18n(lang))
                            }
                            Button(action: {
                                delete(rule)
                            }) {
                                Text("MessageFilter.Rule.Delete".i18n(lang))
                            }
                        }
                    }
                    .onDelete { indexSet in
                        // The list is rendered newest-first, so offsets have to be mapped back.
                        let originalIndices = IndexSet(indexSet.map { rules.count - 1 - $0 })
                        deleteRules(at: originalIndices)
                    }
                }
        }
    }

    // No NavigationView: back and Edit are in the wrapper's native navigation bar.
    var body: some View {
        bodyContent
            .environment(\.editMode, Binding<EditMode>(get: {
                return self.editing.isEditing ? EditMode.active : EditMode.inactive
            }, set: { value in
                self.editing.isEditing = value.isEditing
            }))
    }

    private func addRule() {
        let trimmedKeyword = newKeyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedKeyword.isEmpty else { return }
        if newIsRegex, RGMessageFilter.compiledRegex(for: trimmedKeyword) == nil {
            return
        }

        let exists = rules.contains {
            $0.hasSameDefinition(as: RGMessageFilterRule(pattern: trimmedKeyword, isRegex: newIsRegex))
        }

        guard !exists else {
            return
        }

        let normalizedName = RGMessageFilterRule.normalizedName(newRuleName)
        withAnimation {
            rules.append(RGMessageFilterRule(pattern: trimmedKeyword, isRegex: newIsRegex, name: normalizedName))
        }
        newRuleName = ""
        newKeyword = ""
    }

    private func editPattern(of rule: RGMessageFilterRule) {
        editPatternExternally(rule) { enteredName, enteredPattern in
            updateRule(rule, name: enteredName, pattern: enteredPattern)
        }
    }

    private func confirmClearAllRules() {
        guard !rules.isEmpty, let presenter = topPresenter() else { return }
        let alert = UIAlertController(
            title: "MessageFilter.ClearAll".i18n(lang),
            message: "MessageFilter.ClearAllConfirm".i18n(lang, args: "\(rules.count)"),
            preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(title: "Common.Cancel".i18n(lang), style: .cancel))
        alert.addAction(UIAlertAction(title: "MessageFilter.ClearAll".i18n(lang), style: .destructive) { _ in
            withAnimation {
                rules = []
            }
        })
        presenter.present(alert, animated: true)
    }

    /// Walks to the topmost presented controller. UIKit controllers cannot go through
    /// `present(_:in:)`, and presenting on this screen's own host would put them underneath its modal.
    private func topPresenter() -> UIViewController? {
        var presenter: UIViewController? = wrapperController?.view.window?.rootViewController
        while let presented = presenter?.presentedViewController {
            presenter = presented
        }
        return presenter
    }

    private func exportRules() {
        guard !rules.isEmpty, let presenter = topPresenter() else {
            return
        }
        let json = RGMessageFilter.encode(rules)
        // A fixed name: it is how a copy shared into a chat is recognised for quick import there.
        let url = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent(RGMessageFilter.exportFileName)
        guard let data = json.data(using: .utf8), (try? data.write(to: url, options: .atomic)) != nil else {
            return
        }
        let controller = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        // Required on iPad, where a share sheet without an anchor is a runtime trap.
        controller.popoverPresentationController?.sourceView = presenter.view
        controller.popoverPresentationController?.sourceRect = CGRect(x: presenter.view.bounds.midX, y: presenter.view.bounds.midY, width: 0.0, height: 0.0)
        presenter.present(controller, animated: true, completion: nil)
    }

    private func importRules() {
        guard let presenter = topPresenter() else {
            return
        }
        // MARK: Regram — keep import-copy semantics with the iOS 14+ typed document picker.
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.json, .text], asCopy: true)
        let delegate = RGMessageFilterImportDelegate { url in
            guard let data = try? Data(contentsOf: url), let json = String(data: data, encoding: .utf8) else {
                showImportError()
                return
            }
            let imported = RGMessageFilter.decode(json)
            guard !imported.isEmpty else {
                showImportError()
                return
            }
            if rules.isEmpty {
                rules = RGMessageFilter.replacing(with: imported)
                return
            }
            // Wait for the document picker dismissal before presenting the merge/overwrite prompt.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                guard let alertPresenter = topPresenter() else {
                    rules = RGMessageFilter.merging(imported, into: rules).rules
                    return
                }
                let alert = UIAlertController(
                    title: "MessageFilter.ImportMode.Title".i18n(lang),
                    message: "MessageFilter.ImportMode.Message".i18n(lang, args: "\(imported.count)", "\(rules.count)"),
                    preferredStyle: .alert
                )
                alert.addAction(UIAlertAction(title: "MessageFilter.ImportMode.Merge".i18n(lang), style: .default) { _ in
                    rules = RGMessageFilter.merging(imported, into: rules).rules
                })
                alert.addAction(UIAlertAction(title: "MessageFilter.ImportMode.Overwrite".i18n(lang), style: .destructive) { _ in
                    rules = RGMessageFilter.replacing(with: imported)
                })
                alert.addAction(UIAlertAction(title: "Common.Cancel".i18n(lang), style: .cancel))
                alertPresenter.present(alert, animated: true)
            }
        }
        picker.delegate = delegate
        rgMessageFilterImportDelegate = delegate
        presenter.present(picker, animated: true, completion: nil)
    }

    private func showImportError() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
            guard let presenter = topPresenter() else { return }
            let alert = UIAlertController(title: "MessageFilter.ImportFailed".i18n(lang), message: nil, preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: "Common.OK".i18n(lang), style: .default))
            presenter.present(alert, animated: true)
        }
    }

    /// Rewrites an existing rule's name and keyword in place, keeping its id and chat scope.
    private func updateRule(_ rule: RGMessageFilterRule, name: String?, pattern: String) {
        guard let index = rules.firstIndex(where: { $0.id == rule.id }) else { return }
        // Editing one rule into an exact duplicate of another would leave two rows that cannot be
        // told apart; drop the edit instead.
        var candidate = rule
        candidate.pattern = pattern
        if rules.contains(where: { $0.id != rule.id && $0.hasSameDefinition(as: candidate) }) {
            return
        }
        var updated = rules
        updated[index].name = RGMessageFilterRule.normalizedName(name)
        updated[index].pattern = pattern
        rules = updated
    }

    private func toggleRegex(of rule: RGMessageFilterRule) {
        guard let index = rules.firstIndex(where: { $0.id == rule.id }) else { return }
        var updated = rules
        updated[index].isRegex.toggle()
        withAnimation {
            rules = updated
        }
    }

    private func toggleEnabled(of rule: RGMessageFilterRule) {
        guard let index = rules.firstIndex(where: { $0.id == rule.id }) else { return }
        var updated = rules
        updated[index].isEnabled.toggle()
        rules = updated
    }

    private func toggleException(of rule: RGMessageFilterRule) {
        guard let index = rules.firstIndex(where: { $0.id == rule.id }) else { return }
        var updated = rules
        updated[index].isException.toggle()
        rules = updated
    }

    private func delete(_ rule: RGMessageFilterRule) {
        guard let index = rules.firstIndex(where: { $0.id == rule.id }) else { return }
        deleteRules(at: IndexSet(integer: index))
    }

    private func editScope(of rule: RGMessageFilterRule) {
        selectChats(Set(rule.peerIds)) { selected in
            guard let index = rules.firstIndex(where: { $0.id == rule.id }) else { return }
            var updated = rules
            updated[index].peerIds = Array(selected)
            rules = updated
        }
    }

    private func deleteRules(at offsets: IndexSet) {
        withAnimation {
            rules.remove(atOffsets: offsets)
        }
    }
}

// MARK: Regram — the keyword editor.
//
// A native ItemList screen rather than a SwiftUI sheet or a UIAlertController: the SwiftUI content
// above is hosted by a UIHostingController installed as a *child* of the LegacyController, so
// anything it tries to present modally tears the whole screen down back to Regram Pro instead. The
// chat scope picker below already works around this the same way, by pushing on the wrapper.
//
// A full screen is also what the keyword itself wants — an alert text field shows one short line,
// which is unusable for the regular expressions this list mostly holds.

private final class RGMessageFilterPatternArguments {
    let updateText: (String) -> Void

    init(updateText: @escaping (String) -> Void) {
        self.updateText = updateText
    }
}

private enum RGMessageFilterPatternSection: Int32 {
    case pattern
}

private enum RGMessageFilterPatternEntryTag: ItemListItemTag {
    case pattern

    func isEqual(to other: ItemListItemTag) -> Bool {
        if let other = other as? RGMessageFilterPatternEntryTag {
            return self == other
        } else {
            return false
        }
    }
}

private enum RGMessageFilterPatternEntry: ItemListNodeEntry {
    case pattern(String, String)
    case info(String)

    var section: ItemListSectionId {
        return RGMessageFilterPatternSection.pattern.rawValue
    }

    var stableId: Int32 {
        switch self {
        case .pattern:
            return 0
        case .info:
            return 1
        }
    }

    static func ==(lhs: RGMessageFilterPatternEntry, rhs: RGMessageFilterPatternEntry) -> Bool {
        switch lhs {
        case let .pattern(lhsText, lhsPlaceholder):
            if case let .pattern(rhsText, rhsPlaceholder) = rhs, lhsText == rhsText, lhsPlaceholder == rhsPlaceholder {
                return true
            } else {
                return false
            }
        case let .info(lhsText):
            if case let .info(rhsText) = rhs, lhsText == rhsText {
                return true
            } else {
                return false
            }
        }
    }

    static func <(lhs: RGMessageFilterPatternEntry, rhs: RGMessageFilterPatternEntry) -> Bool {
        return lhs.stableId < rhs.stableId
    }

    func item(presentationData: ItemListPresentationData, arguments: Any) -> ListViewItem {
        let arguments = arguments as! RGMessageFilterPatternArguments
        switch self {
        case let .pattern(text, placeholder):
            return ItemListMultilineInputItem(presentationData: presentationData, systemStyle: .glass, text: text, placeholder: placeholder, maxLength: nil, sectionId: self.section, style: .blocks, capitalization: false, autocorrection: false, returnKeyType: .default, minimalHeight: 120.0, textUpdated: { updatedText in
                arguments.updateText(updatedText)
            }, tag: RGMessageFilterPatternEntryTag.pattern)
        case let .info(text):
            return ItemListTextItem(presentationData: presentationData, text: .plain(text), sectionId: self.section)
        }
    }
}

private final class RGMessageFilterRuleEditorArguments {
    let updateName: (String) -> Void
    let updatePattern: (String) -> Void

    init(updateName: @escaping (String) -> Void, updatePattern: @escaping (String) -> Void) {
        self.updateName = updateName
        self.updatePattern = updatePattern
    }
}

private enum RGMessageFilterRuleEditorSection: Int32 {
    case name
    case pattern
}

private enum RGMessageFilterRuleEditorEntry: ItemListNodeEntry {
    case nameHeader(String)
    case name(String, String)
    case patternHeader(String)
    case pattern(String, String)
    case info(String)

    var section: ItemListSectionId {
        switch self {
        case .nameHeader, .name:
            return RGMessageFilterRuleEditorSection.name.rawValue
        case .patternHeader, .pattern, .info:
            return RGMessageFilterRuleEditorSection.pattern.rawValue
        }
    }

    var stableId: Int32 {
        switch self {
        case .nameHeader: return 0
        case .name: return 1
        case .patternHeader: return 2
        case .pattern: return 3
        case .info: return 4
        }
    }

    static func <(lhs: RGMessageFilterRuleEditorEntry, rhs: RGMessageFilterRuleEditorEntry) -> Bool {
        return lhs.stableId < rhs.stableId
    }

    func item(presentationData: ItemListPresentationData, arguments: Any) -> ListViewItem {
        let arguments = arguments as! RGMessageFilterRuleEditorArguments
        switch self {
        case let .nameHeader(text), let .patternHeader(text):
            return ItemListSectionHeaderItem(presentationData: presentationData, text: text, sectionId: self.section)
        case let .name(text, placeholder):
            return ItemListSingleLineInputItem(presentationData: presentationData, systemStyle: .glass, title: NSAttributedString(string: ""), text: text, placeholder: placeholder, type: .regular(capitalization: true, autocorrection: false), returnKeyType: .next, clearType: .onFocus, maxLength: 120, sectionId: self.section, textUpdated: arguments.updateName, action: {})
        case let .pattern(text, placeholder):
            return ItemListMultilineInputItem(presentationData: presentationData, systemStyle: .glass, text: text, placeholder: placeholder, maxLength: nil, sectionId: self.section, style: .blocks, capitalization: false, autocorrection: false, returnKeyType: .default, minimalHeight: 120.0, textUpdated: arguments.updatePattern, tag: RGMessageFilterPatternEntryTag.pattern)
        case let .info(text):
            return ItemListTextItem(presentationData: presentationData, text: .plain(text), sectionId: self.section)
        }
    }
}

private func rgMessageFilterRuleEditorController(context: AccountContext, rule: RGMessageFilterRule, apply: @escaping (String?, String) -> Void) -> ViewController {
    struct EditorState: Equatable {
        var name: String
        var pattern: String
    }
    let initial = EditorState(name: rule.displayName ?? "", pattern: rule.pattern)
    let statePromise = ValuePromise(initial, ignoreRepeated: true)
    let stateValue = Atomic(value: initial)

    var dismissImpl: (() -> Void)?

    let arguments = RGMessageFilterRuleEditorArguments(
        updateName: { value in
            statePromise.set(stateValue.modify { current in
                var next = current; next.name = value; return next
            })
        },
        updatePattern: { value in
            statePromise.set(stateValue.modify { current in
                var next = current; next.pattern = value; return next
            })
        }
    )

    let isRegex = rule.isRegex
    let signal = combineLatest(context.sharedContext.presentationData, statePromise.get())
    |> deliverOnMainQueue
    |> map { presentationData, state -> (ItemListControllerState, (ItemListNodeState, RGMessageFilterRuleEditorArguments)) in
        let lang = presentationData.strings.rgLanguageCode
        let trimmedPattern = state.pattern.trimmingCharacters(in: .whitespacesAndNewlines)
        var canSave = !trimmedPattern.isEmpty
        if canSave && isRegex {
            canSave = RGMessageFilter.compiledRegex(for: trimmedPattern) != nil
        }

        let leftNavigationButton = ItemListNavigationButton(content: .text(presentationData.strings.Common_Cancel), style: .regular, enabled: true, action: {
            dismissImpl?()
        })
        let rightNavigationButton = ItemListNavigationButton(content: .text(presentationData.strings.Common_Done), style: .bold, enabled: canSave, action: {
            apply(RGMessageFilterRule.normalizedName(state.name), trimmedPattern)
            dismissImpl?()
        })

        let placeholderKey = isRegex ? "MessageFilter.InputPlaceholderRegex" : "MessageFilter.InputPlaceholder"
        let noticeKey = isRegex ? "MessageFilter.Rule.EditMessageRegex" : "MessageFilter.Rule.EditMessage"
        let entries: [RGMessageFilterRuleEditorEntry] = [
            .nameHeader("MessageFilter.Rule.NameHeader".i18n(lang)),
            .name(state.name, "MessageFilter.Rule.NamePlaceholder".i18n(lang)),
            .patternHeader("MessageFilter.Rule.PatternHeader".i18n(lang)),
            .pattern(state.pattern, placeholderKey.i18n(lang)),
            .info(noticeKey.i18n(lang))
        ]

        let controllerState = ItemListControllerState(presentationData: ItemListPresentationData(presentationData), title: .text("MessageFilter.Rule.EditTitle".i18n(lang)), leftNavigationButton: leftNavigationButton, rightNavigationButton: rightNavigationButton, backNavigationButton: ItemListBackButton(title: presentationData.strings.Common_Back))
        let listState = ItemListNodeState(presentationData: ItemListPresentationData(presentationData), entries: entries, style: .blocks, focusItemTag: RGMessageFilterPatternEntryTag.pattern, animateChanges: false)

        return (controllerState, (listState, arguments))
    }

    let controller = ItemListController(context: context, state: signal)
    controller.navigationPresentation = .modal
    dismissImpl = { [weak controller] in
        controller?.view.endEditing(true)
        controller?.dismiss()
    }
    return controller
}

func rgProTextEditorController(context: AccountContext, value: String, titleKey: String, placeholderKey: String, noticeKey: String, isRegex: Bool = false, apply: @escaping (String) -> Void) -> ViewController {
    let statePromise = ValuePromise(value, ignoreRepeated: true)
    let stateValue = Atomic(value: value)

    var dismissImpl: (() -> Void)?

    let arguments = RGMessageFilterPatternArguments(updateText: { value in
        statePromise.set(stateValue.modify { _ in value })
    })

    let signal = combineLatest(context.sharedContext.presentationData, statePromise.get())
    |> deliverOnMainQueue
    |> map { presentationData, text -> (ItemListControllerState, (ItemListNodeState, RGMessageFilterPatternArguments)) in
        let lang = presentationData.strings.rgLanguageCode
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        // An empty keyword matches nothing and an uncompilable expression is inert; either would
        // look like the filter had silently broken. Removing a rule is a separate, explicit action.
        var canSave = !trimmed.isEmpty
        if canSave && isRegex {
            canSave = RGMessageFilter.compiledRegex(for: trimmed) != nil
        }

        let leftNavigationButton = ItemListNavigationButton(content: .text(presentationData.strings.Common_Cancel), style: .regular, enabled: true, action: {
            dismissImpl?()
        })
        let rightNavigationButton = ItemListNavigationButton(content: .text(presentationData.strings.Common_Done), style: .bold, enabled: canSave, action: {
            apply(trimmed)
            dismissImpl?()
        })

        let entries: [RGMessageFilterPatternEntry] = [
            .pattern(text, placeholderKey.i18n(lang)),
            .info(noticeKey.i18n(lang))
        ]

        let controllerState = ItemListControllerState(presentationData: ItemListPresentationData(presentationData), title: .text(titleKey.i18n(lang)), leftNavigationButton: leftNavigationButton, rightNavigationButton: rightNavigationButton, backNavigationButton: ItemListBackButton(title: presentationData.strings.Common_Back))
        let listState = ItemListNodeState(presentationData: ItemListPresentationData(presentationData), entries: entries, style: .blocks, focusItemTag: RGMessageFilterPatternEntryTag.pattern, animateChanges: false)

        return (controllerState, (listState, arguments))
    }

    let controller = ItemListController(context: context, state: signal)
    controller.navigationPresentation = .modal
    dismissImpl = { [weak controller] in
        controller?.view.endEditing(true)
        controller?.dismiss()
    }
    return controller
}

@available(iOS 13.0, *)
public func rgMessageFilterController(context: AccountContext, presentationData: PresentationData? = nil, initialKeyword: String = "") -> ViewController {
    let theme = presentationData?.theme ?? (UITraitCollection.current.userInterfaceStyle == .dark ? defaultDarkColorPresentationTheme : defaultPresentationTheme)
    let strings = presentationData?.strings ?? defaultPresentationStrings

    let legacyController = LegacySwiftUIController(
        presentation: .navigation,
        theme: theme,
        strings: strings
    )
    legacyController.bindAppearance(context.sharedContext.presentationData)
    legacyController.title = "MessageFilter.Title".i18n(strings.rgLanguageCode)
    legacyController.statusBar.statusBarStyle = theme.rootController
        .statusBarStyle.style
    let editingState = MessageFilterEditingState(controller: legacyController, strings: strings)

    // The chat scope picker is a native controller, so it is pushed on the wrapper rather than
    // presented from SwiftUI.
    let selectChats: (Set<Int64>, @escaping (Set<Int64>) -> Void) -> Void = { [weak legacyController] selected, completion in
        let pickerPresentationData = context.sharedContext.currentPresentationData.with { $0 }
        let lang = pickerPresentationData.strings.rgLanguageCode
        let picker = context.sharedContext.makeContactMultiselectionController(ContactMultiselectionControllerParams(
            context: context,
            mode: .chatSelection(ContactMultiselectionControllerMode.ChatSelection(
                title: "MessageFilter.SelectChats.Title".i18n(lang),
                searchPlaceholder: pickerPresentationData.strings.ChatListFilter_AddChatsSearchPlaceholder,
                selectedChats: Set(selected.map { PeerId($0) }),
                additionalCategories: nil,
                chatListFilters: nil
            )),
            filters: [],
            alwaysEnabled: true
        ))
        picker.navigationPresentation = .modal
        let _ = (picker.result
        |> take(1)
        |> deliverOnMainQueue).startStandalone(next: { [weak picker] result in
            guard case let .result(rawPeerIds, _) = result else {
                picker?.dismiss()
                return
            }
            let peerIds = rawPeerIds.compactMap { id -> Int64? in
                switch id {
                case let .peer(peerId):
                    return peerId.toInt64()
                case .deviceContact:
                    return nil
                }
            }
            completion(Set(peerIds))
            picker?.dismiss()
        })
        legacyController?.push(picker)
    }

    let editPattern: (RGMessageFilterRule, @escaping (String?, String) -> Void) -> Void = { [weak legacyController] rule, completion in
        legacyController?.push(rgMessageFilterRuleEditorController(context: context, rule: rule, apply: completion))
    }

    let swiftUIView = RGSwiftUIView<MessageFilterView>(
        legacyController: legacyController,
        manageSafeArea: true,
        content: {
            MessageFilterView(wrapperController: legacyController, editing: editingState, initialKeyword: initialKeyword, selectChats: selectChats, editPatternExternally: editPattern, testRulesExternally: { [weak legacyController] rules in
                legacyController?.push(rgMessageFilterTestController(context: context, rules: rules))
            }, openAdSamples: { [weak legacyController] in
                legacyController?.push(rgAdSamplesController(context: context))
            })
        }
    )
    let controller = UIHostingController(rootView: swiftUIView, ignoreSafeArea: true)
    // The list starts below the navigation bar; the strip behind the bar should match it.
    controller.view.backgroundColor = theme.list.blocksBackgroundColor
    legacyController.bind(controller: controller)

    return legacyController
}
