import Foundation
import UIKit
import AsyncDisplayKit
import Display
import AccountContext
import TelegramCore
import Postbox
import TelegramPresentationData
import PresentationDataUtils
import SwiftSignalKit
import RGStrings
import RGSwiftUI
import RGAdFilter

public func rgAdSamplesController(context: AccountContext, peerId: Int64? = nil) -> ViewController {
    RGAdLibraryController(context: context, peerId: peerId)
}

public func rgAdSampleController(context: AccountContext, message: Message) -> ViewController? {
    let original = rgAdOriginalMessage(message)
    guard rgCanCorrectAds(original) else { return nil }
    return RGAdEditorController(context: context, message: original)
}

public func rgAdSampleController(context: AccountContext, messages: [Message]) -> ViewController? {
    let originals = messages.map(rgAdOriginalMessage).filter(rgCanCorrectAds)
    guard !originals.isEmpty else { return nil }
    if originals.count == 1 { return rgAdSampleController(context: context, message: originals[0]) }
    return RGAdAlbumController(context: context, messages: originals)
}

private class RGAdTableController: ViewController, UITableViewDataSource, UITableViewDelegate {
    let context: AccountContext
    let session: RGAdFilterSession
    let table = UITableView(frame: .zero, style: .insetGrouped)
    var data: PresentationData
    var lang: String { data.strings.rgLanguageCode }
    private let appearance = MetaDisposable()
    init(context: AccountContext) {
        self.context = context; session = RGAdFilterSession.get(context)
        data = context.sharedContext.currentPresentationData.with { $0 }
        super.init(navigationBarPresentationData: NavigationBarPresentationData(presentationData: data, glassStyle: .default))
        _hasGlassStyle = true
        navigationItem.backBarButtonItem = UIBarButtonItem(title: data.strings.Common_Back, style: .plain, target: nil, action: nil)
        appearance.set((context.sharedContext.presentationData |> deliverOnMainQueue).start(next: { [weak self] value in
            guard let self else { return }; self.data = value
            self.navigationBar?.updatePresentationData(NavigationBarPresentationData(presentationData: value, glassStyle: .default), transition: .immediate)
            if self.isNodeLoaded { self.applyTheme(); self.table.reloadData() }
        }))
    }
    required init(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    deinit { appearance.dispose() }
    override func loadDisplayNode() {
        displayNode = ASDisplayNode(); displayNodeDidLoad()
        table.dataSource = self; table.delegate = self; table.contentInsetAdjustmentBehavior = .never
        table.rowHeight = UITableView.automaticDimension; table.estimatedRowHeight = 70
        displayNode.view.addSubview(table); applyTheme()
    }
    func applyTheme() {
        table.overrideUserInterfaceStyle = data.theme.overallDarkAppearance ? .dark : .light
        table.backgroundColor = data.theme.list.blocksBackgroundColor; table.separatorColor = data.theme.list.itemBlocksSeparatorColor
        table.tintColor = data.theme.list.itemAccentColor
        displayNode.backgroundColor = data.theme.list.blocksBackgroundColor
        statusBar.statusBarStyle = data.theme.rootController.statusBarStyle.style
    }
    override func containerLayoutUpdated(_ layout: ContainerViewLayout, transition: ContainedViewLayoutTransition) {
        super.containerLayoutUpdated(layout, transition: transition)
        let top = navigationLayout(layout: layout).navigationFrame.maxY
        transition.updateFrame(view: table, frame: CGRect(x: 0, y: top, width: layout.size.width, height: max(0, layout.size.height - top)))
        table.contentInset.bottom = layout.insets(options: []).bottom
    }
    func numberOfSections(in tableView: UITableView) -> Int { 1 }
    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int { 0 }
    func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? { nil }
    func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? { nil }
    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell { cell("") }
    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) { tableView.deselectRow(at: indexPath, animated: true) }
    private func configureCell(_ cell: UITableViewCell, title: String, detail: String?, action: Bool) -> UITableViewCell {
        cell.backgroundColor = data.theme.list.itemBlocksBackgroundColor
        cell.textLabel?.text = title; cell.detailTextLabel?.text = detail
        cell.textLabel?.numberOfLines = 0; cell.detailTextLabel?.numberOfLines = 0
        cell.textLabel?.font = .preferredFont(forTextStyle: .body); cell.detailTextLabel?.font = .preferredFont(forTextStyle: .footnote)
        cell.textLabel?.adjustsFontForContentSizeCategory = true; cell.detailTextLabel?.adjustsFontForContentSizeCategory = true
        cell.textLabel?.textColor = action ? data.theme.list.itemAccentColor : data.theme.list.itemPrimaryTextColor
        cell.detailTextLabel?.textColor = data.theme.list.itemSecondaryTextColor
        cell.textLabel?.isEnabled = true
        cell.isUserInteractionEnabled = true
        cell.accessoryType = .none
        cell.accessoryView = nil
        cell.selectionStyle = action ? .default : .none
        if cell.selectedBackgroundView == nil {
            cell.selectedBackgroundView = UIView()
        }
        cell.selectedBackgroundView?.backgroundColor = data.theme.list.itemHighlightedBackgroundColor
        return cell
    }
    func cell(_ title: String, detail: String? = nil, action: Bool = false) -> UITableViewCell {
        let cell = table.dequeueReusableCell(withIdentifier: "adCell") ?? UITableViewCell(style: .subtitle, reuseIdentifier: "adCell")
        return configureCell(cell, title: title, detail: detail, action: action)
    }
    func stackCell(_ views: [UIView]) -> UITableViewCell {
        let result = configureCell(UITableViewCell(style: .subtitle, reuseIdentifier: nil), title: "", detail: nil, action: false)
        let stack = UIStackView(arrangedSubviews: views); stack.axis = .vertical; stack.spacing = 10; stack.translatesAutoresizingMaskIntoConstraints = false
        result.contentView.addSubview(stack)
        NSLayoutConstraint.activate([stack.topAnchor.constraint(equalTo: result.contentView.topAnchor, constant: 12), stack.bottomAnchor.constraint(equalTo: result.contentView.bottomAnchor, constant: -12), stack.leadingAnchor.constraint(equalTo: result.contentView.leadingAnchor, constant: 16), stack.trailingAnchor.constraint(equalTo: result.contentView.trailingAnchor, constant: -16)])
        return result
    }
    func label(_ text: String) -> UILabel {
        let label = UILabel(); label.text = text; label.numberOfLines = 0; label.font = .preferredFont(forTextStyle: .body)
        label.adjustsFontForContentSizeCategory = true; label.textColor = data.theme.list.itemPrimaryTextColor
        return label
    }
    func showError(_ error: Error) {
        let text = (error as? RGAdSampleError) == .capacity ? "AdSamples.Capacity" : "AdSamples.Error"
        let alert = UIAlertController(title: text.i18n(lang), message: nil, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: data.strings.Common_OK, style: .default))
        show(alert)
    }
    func show(_ controller: UIViewController) {
        guard var presenter = view.window?.rootViewController else { return }
        while let next = presenter.presentedViewController { presenter = next }
        if let popover = controller.popoverPresentationController { popover.sourceView = presenter.view; popover.sourceRect = CGRect(x: presenter.view.bounds.midX, y: presenter.view.bounds.midY, width: 1, height: 1) }
        presenter.present(controller, animated: true)
    }
    func pushAdController(_ controller: ViewController) { (navigationController as? NavigationController)?.pushViewController(controller) }
}

private final class RGAdAlbumController: RGAdTableController {
    private let messages: [Message]
    init(context: AccountContext, messages: [Message]) {
        self.messages = messages; super.init(context: context); title = "AdSamples.OriginalAction".i18n(lang)
    }
    required init(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int { messages.count }
    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let message = messages[indexPath.row]
        let preview = message.text.isEmpty ? "AdSamples.Media".i18n(lang) : String(message.text.prefix(120))
        let row = cell("\(indexPath.row + 1) · " + preview, action: true); row.accessoryType = .disclosureIndicator; return row
    }
    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        super.tableView(tableView, didSelectRowAt: indexPath)
        if let editor = rgAdSampleController(context: context, message: messages[indexPath.row]) { pushAdController(editor) }
    }
}

private final class RGAdLibraryController: RGAdTableController {
    private enum Section { case automatic, export, actions, records }
    private enum StatusFilter: Int, CaseIterable { case all = 0, pending = 1, reviewed = 2 }
    private enum ActionRow { case filter, confirmSelected, markNormalSelected, deleteSelected, deleteAllPending, deleteAll }
    private let sections: [Section]
    private let peerId: Int64?
    private var samples: [RGAdSample] = []
    private var filteredSamples: [RGAdSample] = []
    private var pendingCount = 0
    private var reviewedCount = 0
    private var statusFilter: StatusFilter = .all
    private var selectedIds = Set<String>()
    private var enabled = false
    private var loading = true
    private var hasLoaded = false
    private var failed = false
    private var modelAvailable = false
    private var recordingFailed = false
    private var reloadGeneration: UInt64 = 0
    private var selectionBarState: (editing: Bool, enabled: Bool, allSelected: Bool)?
    init(context: AccountContext, peerId: Int64?) {
        self.peerId = peerId
        sections = peerId == nil ? [.automatic, .export, .actions, .records] : [.actions, .records]
        super.init(context: context)
        title = (peerId == nil ? "AdSamples.Title" : "AdSamples.PerChat.Records").i18n(lang)
    }
    override func loadDisplayNode() {
        super.loadDisplayNode()
        table.allowsMultipleSelectionDuringEditing = true
        updateSelectionControls()
    }
    required init(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        if !hasLoaded || failed { reload() }
    }
    private func rebuildFilteredSamples() {
        var pending = 0
        var reviewed = 0
        for sample in samples {
            if sample.reviewedAt == nil { pending += 1 } else { reviewed += 1 }
        }
        pendingCount = pending
        reviewedCount = reviewed
        switch statusFilter {
        case .all: filteredSamples = samples
        case .pending: filteredSamples = samples.filter { $0.reviewedAt == nil }
        case .reviewed: filteredSamples = samples.filter { $0.reviewedAt != nil }
        }
        let validIds = Set(filteredSamples.map(\.id))
        selectedIds.formIntersection(validIds)
    }
    private func reload() {
        if table.isEditing { table.setEditing(false, animated: false) }
        selectedIds.removeAll()
        reloadGeneration &+= 1
        let generation = reloadGeneration
        loading = true; table.reloadData(); updateSelectionControls()
        if let peerId {
            session.perform({ try $0.load(peerId: peerId) }) { [weak self] result in
                guard let self, self.reloadGeneration == generation else { return }
                self.displaySamples(result)
            }
            return
        }
        session.perform({ store in (try store.load(), try store.isEnabled(), store.recordingFailed) }) { [weak self] result in
            // Model preflight shares the classifier lock with live predictions. Waiting for it
            // must not occupy the session queue that publishes ready filtering results.
            DispatchQueue.global(qos: .utility).async {
                let available = RGAdSemanticClassifier.shared.prepareModel()
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.reloadGeneration == generation else { return }
                    self.modelAvailable = available
                    self.displaySamples(result.map { samples, enabled, recordingFailed in
                        self.enabled = enabled
                        self.recordingFailed = recordingFailed
                        return samples
                    })
                }
            }
        }
    }
    private func displaySamples(_ result: Result<[RGAdSample], Error>) {
        loading = false
        switch result {
        case let .success(records):
            samples = records
            hasLoaded = true
            failed = false
        case let .failure(error):
            samples = []
            failed = true
            showError(error)
        }
        rebuildFilteredSamples()
        table.reloadData()
        updateSelectionControls()
    }
    private func applySavedSample(_ saved: RGAdSample) {
        if let index = samples.firstIndex(where: { $0.id == saved.id }) {
            samples[index] = saved
        } else {
            samples.insert(saved, at: 0)
        }
        samples.sort { $0.recordedAt > $1.recordedAt }
        recordingFailed = false
        rebuildFilteredSamples()
        table.reloadData()
        updateSelectionControls()
    }
    private func applyDeletedSamples(ids: Set<String>) {
        samples.removeAll { ids.contains($0.id) }
        selectedIds.subtract(ids)
        recordingFailed = false
        rebuildFilteredSamples()
        table.reloadData()
        updateSelectionControls()
    }
    private var actionRows: [ActionRow] {
        guard !loading else { return [] }
        if failed { return peerId == nil && !table.isEditing ? [.deleteAll] : [] }
        guard !samples.isEmpty else { return [] }
        if table.isEditing {
            return [.filter, .confirmSelected, .markNormalSelected, .deleteSelected]
        }
        var rows: [ActionRow] = [.filter]
        if pendingCount > 0 { rows.append(.deleteAllPending) }
        rows.append(.deleteAll)
        return rows
    }
    private var selectedPendingIds: [String] {
        guard !selectedIds.isEmpty else { return [] }
        return filteredSamples.compactMap { sample in
            sample.reviewedAt == nil && selectedIds.contains(sample.id) ? sample.id : nil
        }
    }
    private func scopeShortTitle(_ scope: RGAdCorrectionScope) -> String {
        switch scope {
        case .message: return "AdSamples.Scope.Message".i18n(lang)
        case .chat: return "AdSamples.Scope.Chat".i18n(lang)
        case .global: return "AdSamples.Scope.Global".i18n(lang)
        }
    }
    override func numberOfSections(in tableView: UITableView) -> Int { sections.count }
    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        switch sections[section] {
        case .automatic: return 1
        case .export: return 3
        case .actions: return actionRows.count
        case .records: return max(1, filteredSamples.count)
        }
    }
    override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        switch sections[section] {
        case .automatic: return "AdSamples.AutomaticSection".i18n(lang)
        case .export: return nil
        case .actions: return actionRows.isEmpty ? nil : "AdSamples.ManageSection".i18n(lang)
        case .records:
            if statusFilter == .all { return "AdSamples.Records".i18n(lang) + " (\(samples.count))" }
            return "AdSamples.Records".i18n(lang) + " (\(filteredSamples.count)/\(samples.count))"
        }
    }
    override func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? {
        let notice: String
        switch sections[section] {
        case .automatic: return "AdSamples.AutomaticNotice".i18n(lang)
        case .export: return "AdSamples.LocalNotice".i18n(lang)
        case .actions: return nil
        case .records: notice = "AdSamples.LibraryNotice".i18n(lang)
        }
        if peerId == nil && (recordingFailed || reviewedCount >= RGAdSampleStore.maximumSamples) {
            return "AdSamples.RecordingPaused".i18n(lang) + "\n" + notice
        }
        return notice
    }
    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        if sections[indexPath.section] == .automatic {
            let status = loading ? "AdSamples.Loading" : modelAvailable ? (enabled ? "AdSamples.ModelReady" : "AdSamples.ModelDisabled") : "AdSamples.ModelUnavailable"
            let row = cell("AdSamples.Enabled".i18n(lang), detail: status.i18n(lang)); let toggle = UISwitch(); toggle.isOn = enabled; toggle.isEnabled = !loading && !failed
            toggle.onTintColor = data.theme.list.itemAccentColor; toggle.addTarget(self, action: #selector(toggleEnabled(_:)), for: .valueChanged); toggle.accessibilityLabel = "AdSamples.Enabled".i18n(lang); row.accessoryView = toggle; return row
        }
        if sections[indexPath.section] == .export {
            let key: String
            let enabledRow: Bool
            switch indexPath.row {
            case 0:
                key = "AdSamples.Export"
                enabledRow = !samples.isEmpty
            case 1:
                key = "AdSamples.ExportTraining"
                enabledRow = samples.contains(where: { $0.isTrainingReady })
            default:
                key = "AdSamples.ExportSanitizedDataset"
                enabledRow = samples.contains(where: { $0.isTrainingReady })
            }
            let row = cell(key.i18n(lang), action: true)
            row.isUserInteractionEnabled = !loading && !failed && enabledRow
            row.textLabel?.isEnabled = row.isUserInteractionEnabled
            return row
        }
        if sections[indexPath.section] == .actions {
            let rows = actionRows
            guard rows.indices.contains(indexPath.row) else { return cell("") }
            switch rows[indexPath.row] {
            case .filter:
                let items = [
                    "AdSamples.Filter.All".i18n(lang) + " (\(samples.count))",
                    "AdSamples.Pending".i18n(lang) + " (\(pendingCount))",
                    "AdSamples.Reviewed".i18n(lang) + " (\(reviewedCount))"
                ]
                let segment = UISegmentedControl(items: items)
                segment.selectedSegmentIndex = statusFilter.rawValue
                segment.addTarget(self, action: #selector(changeFilter(_:)), for: .valueChanged)
                return stackCell([segment])
            case .confirmSelected:
                let count = selectedPendingIds.count
                let row = cell("AdSamples.ConfirmSelected".i18n(lang, args: "\(count)"), action: true)
                row.isUserInteractionEnabled = count > 0
                row.textLabel?.isEnabled = count > 0
                return row
            case .markNormalSelected:
                let count = selectedIds.count
                let row = cell("AdSamples.MarkNormalSelected".i18n(lang, args: "\(count)"), action: true)
                row.isUserInteractionEnabled = count > 0
                row.textLabel?.isEnabled = count > 0
                return row
            case .deleteSelected:
                let count = selectedIds.count
                let row = cell("AdSamples.DeleteSelected".i18n(lang, args: "\(count)"), action: true)
                row.textLabel?.textColor = data.theme.list.itemDestructiveColor
                row.isUserInteractionEnabled = count > 0
                row.textLabel?.isEnabled = count > 0
                return row
            case .deleteAllPending:
                let key = peerId == nil ? "AdSamples.DeleteAllPending" : "AdSamples.PerChat.DeleteAllPending"
                let row = cell(key.i18n(lang, args: "\(pendingCount)"), action: true)
                row.textLabel?.textColor = data.theme.list.itemDestructiveColor
                return row
            case .deleteAll:
                let key = peerId == nil ? "AdSamples.DeleteAll" : "AdSamples.PerChat.DeleteAll"
                let row = cell(key.i18n(lang), action: true)
                row.textLabel?.textColor = data.theme.list.itemDestructiveColor
                return row
            }
        }
        if failed { return cell("AdSamples.Retry".i18n(lang), action: true) }
        guard !filteredSamples.isEmpty else {
            let empty: String
            if loading { empty = "AdSamples.Loading" }
            else if samples.isEmpty { empty = peerId == nil ? "AdSamples.Empty" : "AdSamples.PerChat.Empty" }
            else { empty = "AdSamples.Filter.Empty" }
            return cell(empty.i18n(lang))
        }
        let sample = filteredSamples[indexPath.row]
        var parts = [
            (sample.reviewedAt == nil ? "AdSamples.Pending" : "AdSamples.Reviewed").i18n(lang),
            (sample.hasUncertainty ? "AdSamples.Uncertain" : sample.hasAds ? "AdSamples.Ad" : "AdSamples.Normal").i18n(lang)
        ]
        if sample.effectiveHitCount > 1 {
            parts.append("×\(sample.effectiveHitCount)")
        }
        if sample.reviewedAt != nil && sample.effectiveScope != .chat {
            parts.append(scopeShortTitle(sample.effectiveScope))
        }
        parts.append(DateFormatter.localizedString(from: Date(timeIntervalSince1970: sample.recordedAt), dateStyle: .short, timeStyle: .short))
        let preview = String(sample.input.text.prefix(100))
        let row = cell(preview.isEmpty ? "AdSamples.Media".i18n(lang) : preview, detail: parts.joined(separator: " · "), action: true)
        row.textLabel?.numberOfLines = 3; row.textLabel?.textColor = data.theme.list.itemPrimaryTextColor; row.accessoryType = .disclosureIndicator
        return row
    }
    func tableView(_ tableView: UITableView, willDisplay cell: UITableViewCell, forRowAt indexPath: IndexPath) {
        guard tableView.isEditing, sections[indexPath.section] == .records, filteredSamples.indices.contains(indexPath.row) else { return }
        if selectedIds.contains(filteredSamples[indexPath.row].id) {
            tableView.selectRow(at: indexPath, animated: false, scrollPosition: .none)
        } else {
            tableView.deselectRow(at: indexPath, animated: false)
        }
    }
    @objc private func toggleEnabled(_ sender: UISwitch) {
        let value = sender.isOn; sender.isEnabled = false
        session.perform(changes: true, { try $0.setEnabled(value) }) { [weak self] result in
            guard let self else { return }
            sender.isEnabled = true
            switch result {
            case .success:
                self.enabled = value
                if let index = self.sections.firstIndex(of: .automatic) {
                    self.table.reloadSections(IndexSet(integer: index), with: .none)
                }
            case let .failure(error):
                sender.setOn(!value, animated: true)
                self.showError(error)
            }
        }
    }
    @objc private func changeFilter(_ sender: UISegmentedControl) {
        guard let next = StatusFilter(rawValue: sender.selectedSegmentIndex), next != statusFilter else { return }
        statusFilter = next
        rebuildFilteredSamples()
        table.reloadData()
        updateSelectionControls()
    }
    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        if tableView.isEditing && sections[indexPath.section] == .records {
            if filteredSamples.indices.contains(indexPath.row) {
                selectedIds.insert(filteredSamples[indexPath.row].id)
            }
            updateSelectionControls()
            return
        }
        super.tableView(tableView, didSelectRowAt: indexPath)
        guard !loading else { return }
        if sections[indexPath.section] == .actions {
            let rows = actionRows
            guard rows.indices.contains(indexPath.row) else { return }
            switch rows[indexPath.row] {
            case .filter: break
            case .confirmSelected: confirmSelectedPending()
            case .markNormalSelected: promptMarkNormalSelected()
            case .deleteSelected: confirmDeleteSelected()
            case .deleteAllPending: confirmDeleteAllPending()
            case .deleteAll: confirmDeleteAll()
            }
            return
        }
        if sections[indexPath.section] == .records {
            if failed {
                reload()
            } else if filteredSamples.indices.contains(indexPath.row) {
                let sample = filteredSamples[indexPath.row]
                pushAdController(RGAdEditorController(context: context, sample: sample, onSaved: { [weak self] saved in
                    self?.applySavedSample(saved)
                }, onDeleted: { [weak self] deletedId in
                    self?.applyDeletedSamples(ids: [deletedId])
                }))
            }
        } else if sections[indexPath.section] == .export, !samples.isEmpty, !failed {
            if indexPath.row == 2 {
                confirmExportSanitizedDataset()
            } else {
                confirmExport(trainingOnly: indexPath.row == 1)
            }
        }
    }
    func tableView(_ tableView: UITableView, didDeselectRowAt indexPath: IndexPath) {
        guard tableView.isEditing, sections[indexPath.section] == .records else { return }
        if filteredSamples.indices.contains(indexPath.row) {
            selectedIds.remove(filteredSamples[indexPath.row].id)
        }
        updateSelectionControls()
    }
    func tableView(_ tableView: UITableView, canEditRowAt indexPath: IndexPath) -> Bool {
        sections[indexPath.section] == .records && !loading && !failed && filteredSamples.indices.contains(indexPath.row)
    }
    func tableView(_ tableView: UITableView, shouldIndentWhileEditingRowAt indexPath: IndexPath) -> Bool {
        sections[indexPath.section] == .records
    }
    // MARK: Selection & Batch Operations
    @objc private func toggleSelection() {
        guard table.isEditing || (!loading && !failed && !filteredSamples.isEmpty) else { return }
        let editing = !table.isEditing
        selectedIds.removeAll()
        table.setEditing(editing, animated: true)
        if let index = sections.firstIndex(of: .actions) {
            table.reloadSections(IndexSet(integer: index), with: .none)
        }
        updateSelectionControls()
    }
    @objc private func toggleSelectAll() {
        guard table.isEditing, !filteredSamples.isEmpty else { return }
        let allSelected = selectedIds.count >= filteredSamples.count
        if allSelected {
            selectedIds.removeAll()
        } else {
            selectedIds = Set(filteredSamples.map(\.id))
        }
        if let recordsSection = sections.firstIndex(of: .records) {
            for indexPath in table.indexPathsForVisibleRows ?? [] where indexPath.section == recordsSection {
                if allSelected {
                    table.deselectRow(at: indexPath, animated: false)
                } else {
                    table.selectRow(at: indexPath, animated: false, scrollPosition: .none)
                }
            }
        }
        updateSelectionControls()
    }
    private func updateSelectionControls() {
        guard isNodeLoaded else { return }
        var exitedEditing = false
        if table.isEditing && (loading || failed || filteredSamples.isEmpty) {
            selectedIds.removeAll()
            table.setEditing(false, animated: true)
            exitedEditing = true
        }
        let allSelected = table.isEditing && !filteredSamples.isEmpty && selectedIds.count >= filteredSamples.count
        let barState = (editing: table.isEditing, enabled: table.isEditing || (!loading && !failed && !filteredSamples.isEmpty), allSelected: allSelected)
        if selectionBarState.map({ $0.editing != barState.editing || $0.enabled != barState.enabled || $0.allSelected != barState.allSelected }) ?? true {
            selectionBarState = barState
            let rightItem = UIBarButtonItem(title: barState.editing ? data.strings.Common_Done : data.strings.Common_Select, style: barState.editing ? .done : .plain, target: self, action: #selector(toggleSelection))
            rightItem.isEnabled = barState.enabled
            navigationItem.rightBarButtonItem = rightItem
            if barState.editing {
                let leftTitle = (barState.allSelected ? "AdSamples.DeselectAll" : "AdSamples.SelectAll").i18n(lang)
                navigationItem.leftBarButtonItem = UIBarButtonItem(title: leftTitle, style: .plain, target: self, action: #selector(toggleSelectAll))
            } else {
                navigationItem.leftBarButtonItem = nil
            }
        }
        if let index = sections.firstIndex(of: .actions), table.numberOfSections > index {
            let expected = actionRows.count
            if exitedEditing || table.numberOfRows(inSection: index) != expected {
                table.reloadSections(IndexSet(integer: index), with: .none)
            } else if table.isEditing && expected > 1 {
                let paths = (1 ..< expected).map { IndexPath(row: $0, section: index) }
                table.reloadRows(at: paths, with: .none)
            }
        }
    }
    private func confirmSelectedPending() {
        let ids = selectedPendingIds
        guard !ids.isEmpty else { return }
        let idSet = Set(ids)
        let now = Date().timeIntervalSince1970
        let previous = samples
        // Optimistic UI update: never block on disk/model reload.
        for index in samples.indices where idSet.contains(samples[index].id) {
            for (buttonId, label) in samples[index].buttonLabels where label == .uncertain {
                samples[index].buttonLabels[buttonId] = (samples[index].detection?.removedButtonIds.contains(buttonId) == true) ? .ad : .normal
            }
            if samples[index].mediaLabel == .uncertain {
                samples[index].mediaLabel = (samples[index].detection?.hidMessage == true) ? .ad : .normal
            }
            samples[index].reviewedAt = now
        }
        samples.sort { $0.recordedAt > $1.recordedAt }
        selectedIds.removeAll()
        if table.isEditing { table.setEditing(false, animated: true) }
        rebuildFilteredSamples()
        table.reloadData()
        updateSelectionControls()
        session.perform(changes: true, { try $0.confirmPending(ids: ids) }) { [weak self] result in
            guard let self else { return }
            switch result {
            case let .success(updated):
                let byId = Dictionary(uniqueKeysWithValues: updated.map { ($0.id, $0) })
                for index in self.samples.indices {
                    if let saved = byId[self.samples[index].id] { self.samples[index] = saved }
                }
                self.samples.sort { $0.recordedAt > $1.recordedAt }
                self.rebuildFilteredSamples()
                self.table.reloadData()
                self.updateSelectionControls()
            case let .failure(error):
                self.samples = previous
                self.rebuildFilteredSamples()
                self.table.reloadData()
                self.updateSelectionControls()
                self.showError(error)
            }
        }
    }
    private func promptMarkNormalSelected() {
        let ids = Array(selectedIds)
        guard !ids.isEmpty else { return }
        let sheet = UIAlertController(
            title: "AdSamples.MarkNormalSelectedTitle".i18n(lang, args: "\(ids.count)"),
            message: "AdSamples.MarkNormalSelectedMessage".i18n(lang),
            preferredStyle: .actionSheet
        )
        for scope in RGAdCorrectionScope.allCases {
            sheet.addAction(UIAlertAction(title: scopeShortTitle(scope), style: .default) { [weak self] _ in
                self?.markNormalSelected(ids: ids, scope: scope)
            })
        }
        sheet.addAction(UIAlertAction(title: data.strings.Common_Cancel, style: .cancel))
        show(sheet)
    }
    private func markNormalSelected(ids: [String], scope: RGAdCorrectionScope) {
        guard !ids.isEmpty else { return }
        let idSet = Set(ids)
        let now = Date().timeIntervalSince1970
        let previous = samples
        for index in samples.indices where idSet.contains(samples[index].id) {
            samples[index].spans = []
            samples[index].buttonLabels = samples[index].buttonLabels.mapValues { _ in .normal }
            samples[index].mediaLabel = .normal
            samples[index].scope = scope
            samples[index].reviewedAt = now
        }
        samples.sort { $0.recordedAt > $1.recordedAt }
        selectedIds.removeAll()
        if table.isEditing { table.setEditing(false, animated: true) }
        rebuildFilteredSamples()
        table.reloadData()
        updateSelectionControls()
        session.perform(changes: true, { try $0.markNormal(ids: ids, scope: scope) }) { [weak self] result in
            guard let self else { return }
            switch result {
            case let .success(updated):
                let byId = Dictionary(uniqueKeysWithValues: updated.map { ($0.id, $0) })
                for index in self.samples.indices {
                    if let saved = byId[self.samples[index].id] { self.samples[index] = saved }
                }
                self.samples.sort { $0.recordedAt > $1.recordedAt }
                self.rebuildFilteredSamples()
                self.table.reloadData()
                self.updateSelectionControls()
            case let .failure(error):
                self.samples = previous
                self.rebuildFilteredSamples()
                self.table.reloadData()
                self.updateSelectionControls()
                self.showError(error)
            }
        }
    }
    private func confirmDeleteSelected() {
        let ids = Array(selectedIds)
        guard !ids.isEmpty else { return }
        let idSet = Set(ids)
        let alert = UIAlertController(title: nil, message: "AdSamples.DeleteSelectedConfirm".i18n(lang, args: "\(ids.count)"), preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: data.strings.Common_Cancel, style: .cancel))
        alert.addAction(UIAlertAction(title: data.strings.Common_Delete, style: .destructive) { [weak self] _ in
            guard let self else { return }
            let previous = self.samples
            if self.table.isEditing { self.table.setEditing(false, animated: true) }
            self.applyDeletedSamples(ids: idSet)
            self.session.perform(changes: true, { try $0.remove(ids: ids) }) { [weak self] result in
                guard let self else { return }
                if case let .failure(error) = result {
                    self.samples = previous
                    self.rebuildFilteredSamples()
                    self.table.reloadData()
                    self.updateSelectionControls()
                    self.showError(error)
                }
            }
        })
        show(alert)
    }
    private func confirmDeleteAllPending() {
        guard pendingCount > 0 else { return }
        let peerId = self.peerId
        let key = peerId == nil ? "AdSamples.DeleteAllPendingConfirm" : "AdSamples.PerChat.DeleteAllPendingConfirm"
        let alert = UIAlertController(title: nil, message: key.i18n(lang, args: "\(pendingCount)"), preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: data.strings.Common_Cancel, style: .cancel))
        alert.addAction(UIAlertAction(title: data.strings.Common_Delete, style: .destructive) { [weak self] _ in
            guard let self else { return }
            let previous = self.samples
            let removedIds = Set(self.samples.filter { $0.reviewedAt == nil }.map(\.id))
            self.applyDeletedSamples(ids: removedIds)
            self.session.perform(changes: false, { try $0.removePending(peerId: peerId) }) { [weak self] result in
                guard let self else { return }
                if case let .failure(error) = result {
                    self.samples = previous
                    self.rebuildFilteredSamples()
                    self.table.reloadData()
                    self.updateSelectionControls()
                    self.showError(error)
                }
            }
        })
        show(alert)
    }
    private func confirmDeleteAll() {
        let peerId = self.peerId
        let message = (peerId == nil ? "AdSamples.DeleteAllConfirm" : "AdSamples.PerChat.DeleteAllConfirm").i18n(lang)
        let alert = UIAlertController(title: nil, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: data.strings.Common_Cancel, style: .cancel))
        alert.addAction(UIAlertAction(title: data.strings.Common_Delete, style: .destructive) { [weak self] _ in
            guard let self else { return }
            self.loading = true; self.table.reloadData(); self.updateSelectionControls()
            self.session.perform(changes: true, { try $0.removeAll(peerId: peerId) }) { [weak self] result in
                guard let self else { return }
                self.loading = false
                switch result {
                case .success:
                    self.samples = []
                    self.failed = false
                    self.hasLoaded = true
                    self.recordingFailed = false
                    self.selectedIds.removeAll()
                    self.rebuildFilteredSamples()
                    self.table.reloadData()
                    self.updateSelectionControls()
                case let .failure(error):
                    self.showError(error)
                    self.reload()
                }
            }
        })
        show(alert)
    }
    func tableView(_ tableView: UITableView, trailingSwipeActionsConfigurationForRowAt indexPath: IndexPath) -> UISwipeActionsConfiguration? {
        guard !tableView.isEditing, sections[indexPath.section] == .records, !loading, !failed, filteredSamples.indices.contains(indexPath.row) else { return nil }
        let sample = filteredSamples[indexPath.row]
        let remove = UIContextualAction(style: .normal, title: data.strings.Common_Delete) { [weak self] _, _, done in
            guard let self else { done(false); return }
            let previous = self.samples
            let wasReviewed = sample.reviewedAt != nil
            self.applyDeletedSamples(ids: [sample.id])
            done(true)
            self.session.perform(changes: wasReviewed, { try $0.remove(sample) }) { [weak self] result in
                guard let self else { return }
                if case let .failure(error) = result {
                    self.samples = previous
                    self.rebuildFilteredSamples()
                    self.table.reloadData()
                    self.updateSelectionControls()
                    self.showError(error)
                }
            }
        }
        remove.backgroundColor = rgSettingsSwipeActionColor(data.theme.list.itemDestructiveColor)
        var actions: [UIContextualAction] = [remove]
        if sample.reviewedAt == nil {
            let confirm = UIContextualAction(style: .normal, title: "AdSamples.ConfirmAction".i18n(lang)) { [weak self] _, _, done in
                guard let self else { done(false); return }
                let previous = self.samples
                var optimistic = sample
                for (buttonId, label) in optimistic.buttonLabels where label == .uncertain {
                    optimistic.buttonLabels[buttonId] = (optimistic.detection?.removedButtonIds.contains(buttonId) == true) ? .ad : .normal
                }
                if optimistic.mediaLabel == .uncertain {
                    optimistic.mediaLabel = (optimistic.detection?.hidMessage == true) ? .ad : .normal
                }
                optimistic.reviewedAt = Date().timeIntervalSince1970
                self.applySavedSample(optimistic)
                done(true)
                self.session.perform(changes: true, { try $0.confirmPending(ids: [sample.id]) }) { [weak self] result in
                    guard let self else { return }
                    switch result {
                    case let .success(updated):
                        if let saved = updated.first { self.applySavedSample(saved) }
                    case let .failure(error):
                        self.samples = previous
                        self.rebuildFilteredSamples()
                        self.table.reloadData()
                        self.updateSelectionControls()
                        self.showError(error)
                    }
                }
            }
            confirm.backgroundColor = rgSettingsSwipeActionColor(data.theme.list.itemAccentColor)
            actions.append(confirm)
        }
        if sample.reviewedAt == nil || sample.hasAds || sample.hasUncertainty {
            let markNormal = UIContextualAction(style: .normal, title: "AdSamples.MarkNormalAction".i18n(lang)) { [weak self] _, _, done in
                guard let self else { done(false); return }
                let previous = self.samples
                var optimistic = sample
                optimistic.spans = []
                optimistic.buttonLabels = optimistic.buttonLabels.mapValues { _ in .normal }
                optimistic.mediaLabel = .normal
                optimistic.scope = .chat
                optimistic.reviewedAt = Date().timeIntervalSince1970
                self.applySavedSample(optimistic)
                done(true)
                self.session.perform(changes: true, { try $0.markNormal(ids: [sample.id], scope: .chat) }) { [weak self] result in
                    guard let self else { return }
                    switch result {
                    case let .success(updated):
                        if let saved = updated.first { self.applySavedSample(saved) }
                    case let .failure(error):
                        self.samples = previous
                        self.rebuildFilteredSamples()
                        self.table.reloadData()
                        self.updateSelectionControls()
                        self.showError(error)
                    }
                }
            }
            markNormal.backgroundColor = rgSettingsSwipeActionColor(UIColor(red: 0.20, green: 0.72, blue: 0.42, alpha: 1.0))
            actions.append(markNormal)
        }
        let config = UISwipeActionsConfiguration(actions: actions); config.performsFirstActionWithFullSwipe = false; return config
    }
    private func confirmExport(trainingOnly: Bool) {
        guard !trainingOnly || samples.contains(where: { $0.isTrainingReady }) else { return }
        let alert = UIAlertController(title: "AdSamples.Export".i18n(lang), message: (trainingOnly ? "AdSamples.ExportTrainingNotice" : "AdSamples.ExportNotice").i18n(lang), preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: data.strings.Common_Cancel, style: .cancel))
        alert.addAction(UIAlertAction(title: "AdSamples.Export".i18n(lang), style: .default) { [weak self] _ in self?.export(trainingOnly: trainingOnly) }); show(alert)
    }
    private func export(trainingOnly: Bool) {
        session.perform({ try $0.export(trainingOnly: trainingOnly) }) { [weak self] result in
            guard let self else { return }
            do {
                let bytes = try result.get()
                let directory = FileManager.default.temporaryDirectory.appendingPathComponent("ad-samples-" + UUID().uuidString)
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                let file = directory.appendingPathComponent(trainingOnly ? "Reza-ad-training-reviewed.jsonl" : "Reza-ad-samples-with-pending.jsonl")
                do { try bytes.write(to: file, options: .atomic) } catch { try? FileManager.default.removeItem(at: directory); throw error }
                let share = UIActivityViewController(activityItems: [file], applicationActivities: nil)
                share.completionWithItemsHandler = { _, _, _, _ in try? FileManager.default.removeItem(at: directory) }
                self.show(share)
            } catch { self.showError(error) }
        }
    }
    private func confirmExportSanitizedDataset() {
        guard samples.contains(where: { $0.isTrainingReady }) else { return }
        session.perform({ try $0.exportSanitizedDataset(trainingOnly: true) }) { [weak self] result in
            guard let self else { return }
            do {
                let exported = try result.get()
                guard exported.count > 0 else { return }
                let snippet = String(exported.preview.prefix(600))
                let message = "AdSamples.ExportSanitizedDatasetNotice".i18n(lang, args: "\(exported.count)") + "\n\n" + snippet
                let alert = UIAlertController(title: "AdSamples.ExportSanitizedDataset".i18n(lang), message: message, preferredStyle: .alert)
                alert.addAction(UIAlertAction(title: self.data.strings.Common_Cancel, style: .cancel))
                alert.addAction(UIAlertAction(title: "AdSamples.Export".i18n(lang), style: .default) { [weak self] _ in
                    guard let self else { return }
                    do {
                        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("resieve-dataset-" + UUID().uuidString)
                        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                        let file = directory.appendingPathComponent("Reza-resieve-dataset-sanitized.jsonl")
                        do { try exported.data.write(to: file, options: .atomic) } catch { try? FileManager.default.removeItem(at: directory); throw error }
                        let share = UIActivityViewController(activityItems: [file], applicationActivities: nil)
                        share.completionWithItemsHandler = { _, _, _, _ in try? FileManager.default.removeItem(at: directory) }
                        self.show(share)
                    } catch { self.showError(error) }
                })
                self.show(alert)
            } catch { self.showError(error) }
        }
    }
}

private final class RGAdTextView: UITextView {
    override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
        // Do not offer Translate/Look Up services from the local annotation surface.
        [#selector(copy(_:)), #selector(select(_:)), #selector(selectAll(_:))].contains(action) && super.canPerformAction(action, withSender: sender)
    }
}

private final class RGAdEditorController: RGAdTableController, UITextViewDelegate {
    private var sample: RGAdSample?
    private var initial: RGAdSample?
    private let onSaved: ((RGAdSample) -> Void)?
    private let onDeleted: ((String) -> Void)?
    private var busy = false
    private var allowClose = false
    private let textView = RGAdTextView()
    private let labels = RGAdLabel.allCases
    private let scopes = RGAdCorrectionScope.allCases
    private var buttons: [RGAdButton] { sample?.input.buttons.flatMap { $0 } ?? [] }
    init(context: AccountContext, sample: RGAdSample, onSaved: ((RGAdSample) -> Void)? = nil, onDeleted: ((String) -> Void)? = nil) {
        self.sample = sample; initial = sample; self.onSaved = onSaved; self.onDeleted = onDeleted
        super.init(context: context); setup()
    }
    init(context: AccountContext, message: Message) {
        self.onSaved = nil; self.onDeleted = nil
        super.init(context: context); setup()
        let input = rgAdInput(message)
        session.perform({ store -> (RGAdSample, [RGAdSample]) in
            let draft = try rgAdSampleDraft(message, store: store)
            let reviewed = (draft.reviewedAt == nil && draft.detection == nil) ? ((try? store.load(reviewedOnly: true)) ?? []) : []
            return (draft, reviewed)
        }) { [weak self] result in
            guard let self else { return }
            switch result {
            case let .success((draft, reviewed)):
                guard draft.reviewedAt == nil, draft.detection == nil else {
                    self.sample = draft; self.initial = draft; self.refresh(); return
                }
                // Run Core ML inference off the session control queue so live filtering is never blocked.
                DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                    var suggested = draft
                    if let suggestion = try? RGAdPolicy.project(input, samples: reviewed, sourceGroup: draft.sourceGroup, semantic: RGAdSemanticClassifier.shared.predict(input), sampleId: draft.id) {
                        suggested.spans = suggestion.removedRanges.map { RGAdSpan($0, .ad) }
                        for id in suggestion.removedButtonIds { suggested.buttonLabels[id] = .ad }
                        if suggestion.disposition == .hide { suggested.mediaLabel = .ad }
                    }
                    DispatchQueue.main.async { [weak self] in
                        guard let self else { return }
                        self.sample = suggested; self.initial = suggested; self.refresh()
                    }
                }
            case let .failure(error): self.showError(error)
            }
        }
    }
    required init(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    private func setup() {
        title = "AdSamples.Editor".i18n(lang)
        navigationItem.rightBarButtonItem = UIBarButtonItem(title: "AdSamples.Save".i18n(lang), style: .done, target: self, action: #selector(save))
        textView.isEditable = false; textView.isSelectable = true; textView.delegate = self; textView.dataDetectorTypes = []
        textView.textContainerInset = UIEdgeInsets(top: 8, left: 0, bottom: 8, right: 0)
        textView.heightAnchor.constraint(equalToConstant: 320).isActive = true
        textView.accessibilityLabel = "AdSamples.Original".i18n(lang)
        attemptNavigation = { [weak self] navigate in
            guard let self else { return true }
            if self.busy { return false }
            if self.allowClose || self.sample == self.initial { return true }
            let alert = UIAlertController(title: "AdSamples.Discard".i18n(self.lang), message: nil, preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: self.data.strings.Common_Cancel, style: .cancel))
            alert.addAction(UIAlertAction(title: "AdSamples.DiscardAction".i18n(self.lang), style: .destructive) { _ in self.allowClose = true; navigate() })
            self.show(alert); return false
        }
        refresh()
    }
    override func applyTheme() { super.applyTheme(); updateText() }
    private func updateText() {
        let selected = textView.selectedRange, offset = textView.contentOffset
        let text = NSMutableAttributedString(string: sample?.input.text ?? "", attributes: [.font: UIFont.preferredFont(forTextStyle: .body), .foregroundColor: data.theme.list.itemPrimaryTextColor])
        for span in sample?.spans ?? [] {
            let range = span.range.nsRange
            guard range.location >= 0, NSMaxRange(range) <= text.length else { continue }
            text.addAttribute(.backgroundColor, value: (span.label == .ad ? UIColor.systemRed : UIColor.systemOrange).withAlphaComponent(0.22), range: range)
        }
        textView.attributedText = text; textView.backgroundColor = data.theme.list.itemBlocksBackgroundColor; textView.tintColor = data.theme.list.itemAccentColor
        if NSMaxRange(selected) <= text.length { textView.selectedRange = selected }
        textView.setContentOffset(offset, animated: false)
    }
    private func refresh() {
        navigationItem.rightBarButtonItem?.isEnabled = sample != nil && !busy
        updateText(); table.reloadData()
    }
    /// Whether this record is on disk (opened from the list, or a message the filter already recorded or the user
    /// reviewed). A fresh draft for an unrecorded message has nothing to delete.
    private var isStored: Bool { initial.map { $0.reviewedAt != nil || $0.detection != nil } ?? false }
    override func numberOfSections(in tableView: UITableView) -> Int { sample == nil ? 1 : (isStored ? 6 : 5) }
    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        guard sample != nil else { return 1 }
        switch section {
        case 0: return 3
        case 1: return buttons.count
        case 2: return sample?.mediaKinds.isEmpty == false ? 1 : 0
        case 3: return 1
        case 4: return 1
        case 5: return 1
        default: return 0
        }
    }
    override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        guard sample != nil else { return nil }
        switch section {
        case 0: return "AdSamples.Original".i18n(lang)
        case 1: return "AdSamples.Buttons".i18n(lang)
        case 2: return "AdSamples.Media".i18n(lang)
        case 3: return "AdSamples.Scope".i18n(lang)
        case 4: return "AdSamples.Preview".i18n(lang)
        default: return nil
        }
    }
    override func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? {
        guard sample != nil else { return nil }
        switch section {
        case 0: return "AdSamples.MarkNotice".i18n(lang)
        case 1: return "AdSamples.ButtonNotice".i18n(lang)
        case 2: return "AdSamples.MediaNotice".i18n(lang)
        case 3: return "AdSamples.ScopeNotice".i18n(lang)
        case 4: return "AdSamples.SaveNotice".i18n(lang)
        default: return nil
        }
    }
    private func labelTitle(_ label: RGAdLabel) -> String { (label == .normal ? "AdSamples.Normal" : label == .ad ? "AdSamples.Ad" : "AdSamples.Uncertain").i18n(lang) }
    private func scopeTitle(_ scope: RGAdCorrectionScope) -> String {
        switch scope {
        case .message: return "AdSamples.Scope.Message".i18n(lang)
        case .chat: return "AdSamples.Scope.Chat".i18n(lang)
        case .global: return "AdSamples.Scope.Global".i18n(lang)
        }
    }
    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        guard let sample else { return cell("AdSamples.Loading".i18n(lang)) }
        if indexPath.section == 0 {
            if indexPath.row == 0 {
                let actions = UIStackView(); actions.distribution = .fillEqually
                for (index, item) in labels.enumerated() {
                    let button = UIButton(type: .system); button.tag = index; button.setTitle(labelTitle(item), for: .normal)
                    button.addTarget(self, action: #selector(markSelection(_:)), for: .touchUpInside); button.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true; actions.addArrangedSubview(button)
                }
                textView.removeFromSuperview(); return stackCell([textView, actions])
            }
            return cell((indexPath.row == 1 ? "AdSamples.AllNormal" : "AdSamples.AllAd").i18n(lang), action: true)
        }
        if indexPath.section == 1 {
            let button = buttons[indexPath.row]
            let segment = UISegmentedControl(items: labels.map(labelTitle)); segment.tag = indexPath.row
            segment.selectedSegmentIndex = labels.firstIndex(of: sample.buttonLabels[button.id] ?? .uncertain) ?? 2
            segment.addTarget(self, action: #selector(changeButton(_:)), for: .valueChanged)
            segment.accessibilityLabel = button.title
            return stackCell([label(button.title + (button.target.map { "\n" + $0 } ?? "")), segment])
        }
        if indexPath.section == 2 {
            let segment = UISegmentedControl(items: labels.map(labelTitle)); segment.selectedSegmentIndex = labels.firstIndex(of: sample.mediaLabel) ?? 2
            segment.addTarget(self, action: #selector(changeMedia(_:)), for: .valueChanged)
            return stackCell([label("AdSamples.MediaCount".i18n(lang) + " \(sample.mediaKinds.count)"), segment])
        }
        if indexPath.section == 3 {
            let segment = UISegmentedControl(items: scopes.map(scopeTitle))
            segment.selectedSegmentIndex = scopes.firstIndex(of: sample.effectiveScope) ?? 1
            segment.addTarget(self, action: #selector(changeScope(_:)), for: .valueChanged)
            return stackCell([segment])
        }
        if indexPath.section == 5 {
            let row = cell("AdSamples.DeleteRecord".i18n(lang), action: true)
            row.textLabel?.textColor = data.theme.list.itemDestructiveColor
            return row
        }
        return cell("AdSamples.Preview".i18n(lang), action: true)
    }
    private func confirmDelete() {
        guard let initial, isStored, !busy else { return }
        let alert = UIAlertController(title: nil, message: "AdSamples.DeleteRecordConfirm".i18n(lang), preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: data.strings.Common_Cancel, style: .cancel))
        alert.addAction(UIAlertAction(title: data.strings.Common_Delete, style: .destructive) { [weak self] _ in
            guard let self else { return }
            self.busy = true; self.refresh(); self.table.isUserInteractionEnabled = false
            self.session.perform(changes: initial.reviewedAt != nil, { try $0.remove(initial) }) { [weak self] result in
                guard let self else { return }; self.busy = false; self.table.isUserInteractionEnabled = true
                switch result {
                case .success:
                    self.onDeleted?(initial.id)
                    self.allowClose = true; _ = (self.navigationController as? NavigationController)?.popViewController(animated: true)
                case let .failure(error): self.refresh(); self.showError(error)
                }
            }
        })
        show(alert)
    }
    @objc private func markSelection(_ sender: UIButton) { mark(textView.selectedRange, as: labels[sender.tag]) }
    private func mark(_ range: NSRange, as value: RGAdLabel) {
        guard !busy else { return }
        guard range.length > 0 else {
            let alert = UIAlertController(title: "AdSamples.SelectFirst".i18n(lang), message: nil, preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: data.strings.Common_OK, style: .default)); show(alert); return
        }
        do {
            try sample?.mark(range, as: value)
            navigationItem.rightBarButtonItem?.isEnabled = sample != nil && !busy
            updateText()
        } catch { showError(error) }
    }
    @available(iOS 16.0, *)
    func textView(_ textView: UITextView, editMenuForTextIn range: NSRange, suggestedActions: [UIMenuElement]) -> UIMenu? {
        UIMenu(children: labels.map { value in UIAction(title: labelTitle(value)) { [weak self] _ in self?.mark(range, as: value) } })
    }
    @objc private func changeButton(_ sender: UISegmentedControl) {
        guard !busy, buttons.indices.contains(sender.tag), labels.indices.contains(sender.selectedSegmentIndex) else { return }
        // Read the button id before opening the mutable access to sample's label dictionary.
        let id = buttons[sender.tag].id, value = labels[sender.selectedSegmentIndex]
        sample?.buttonLabels[id] = value
    }
    @objc private func changeMedia(_ sender: UISegmentedControl) {
        guard !busy, labels.indices.contains(sender.selectedSegmentIndex) else { return }
        sample?.mediaLabel = labels[sender.selectedSegmentIndex]
    }
    @objc private func changeScope(_ sender: UISegmentedControl) {
        guard !busy, scopes.indices.contains(sender.selectedSegmentIndex) else { return }
        let chosen = scopes[sender.selectedSegmentIndex]
        sample?.scope = chosen
    }
    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        super.tableView(tableView, didSelectRowAt: indexPath)
        guard !busy, var sample else { return }
        if indexPath.section == 0, indexPath.row > 0 {
            let value: RGAdLabel = indexPath.row == 1 ? .normal : .ad
            sample.spans = []
            if value == .ad, !sample.input.text.isEmpty { try? sample.mark(NSRange(location: 0, length: sample.input.text.utf16.count), as: .ad) }
            sample.buttonLabels = sample.buttonLabels.mapValues { _ in value }; sample.mediaLabel = value
            self.sample = sample; refresh()
        } else if indexPath.section == 4 { pushAdController(RGAdPreviewController(context: context, sample: sample)) }
        else if indexPath.section == 5 { confirmDelete() }
    }
    @objc private func save() {
        guard let sample, !busy else { return }; busy = true; refresh(); table.isUserInteractionEnabled = false
        session.perform(changes: true, { try $0.save(sample) }) { [weak self] result in
            guard let self else { return }; self.busy = false; self.table.isUserInteractionEnabled = true
            switch result {
            case let .success(saved):
                self.onSaved?(saved)
                self.allowClose = true; _ = (self.navigationController as? NavigationController)?.popViewController(animated: true)
            case let .failure(error): self.refresh(); self.showError(error)
            }
        }
    }
}

private final class RGAdPreviewController: RGAdTableController {
    private let sample: RGAdSample
    init(context: AccountContext, sample: RGAdSample) { self.sample = sample; super.init(context: context); title = "AdSamples.Preview".i18n(lang) }
    required init(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int { 3 }
    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        if indexPath.row == 0 { return cell(sample.previewText.isEmpty ? "AdSamples.EmptyText".i18n(lang) : sample.previewText) }
        if indexPath.row == 1 {
            let rows = sample.input.buttons.map { $0.filter { sample.buttonLabels[$0.id] != .ad }.map(\.title).joined(separator: "  ·  ") }.filter { !$0.isEmpty }
            return cell("AdSamples.Buttons".i18n(lang), detail: rows.isEmpty ? "AdSamples.None".i18n(lang) : rows.joined(separator: "\n"))
        }
        return cell("AdSamples.MediaNotice".i18n(lang))
    }
}
