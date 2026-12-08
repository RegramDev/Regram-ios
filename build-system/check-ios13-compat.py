#!/usr/bin/env python3
"""Audit the tree for APIs newer than the iOS deployment target.

The app target compiles with `minimum_os_version` from `Telegram/BUILD`. Lowering it
below 15.0 turns every unguarded use of an iOS 14/15/16 API into a Swift compile error
("only available in iOS X or newer"). This script lists those call sites so the port
can be driven by evidence instead of a full build.

It is a static approximation: a hit is a *candidate*, not proof of a violation. A hit
inside an `if #available(...)` / `@available(...)` region, or in a file the target does
not compile, is a false positive to be dismissed during review.

Usage:
    build-system/check-ios13-compat.py                 # summary + hits
    build-system/check-ios13-compat.py --json out.json # machine-readable report
    build-system/check-ios13-compat.py --min 14.0      # only APIs newer than 14.0
    build-system/check-ios13-compat.py --fail          # exit 1 when hits exist
"""
import argparse
import json
import re
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]

# Directories that are vendored, generated or built by a different toolchain.
SKIP_DIRS = {
    'submodules', 'third-party', 'build-input', 'buildbox', 'bazel-out', 'bazel-bin',
    'catalyst-build', '.git', 'node_modules', 'prototypes',
}
# The embedded watch app is built by xcodebuild with its own deployment target
# (Telegram/prebuilt_watchos.bzl) and is a synced snapshot of another repo.
SKIP_PATHS = ('Telegram/WatchApp/',)

# (min_os, api, regex). Regexes are matched against Swift and Objective-C sources;
# `\\b` keeps `NSAttributedString` from matching `AttributedString`.
RULES = [
    # ---- iOS 14.0 ------------------------------------------------------------
    ('14.0', 'UniformTypeIdentifiers.UTType', r'(?<!NS)(?<!k)\bUTType\b'),
    ('14.0', 'import UniformTypeIdentifiers', r'^\s*import\s+UniformTypeIdentifiers\b'),
    ('14.0', 'PHPicker', r'\bPHPicker(ViewController|Configuration|Result|Filter)\b'),
    ('14.0', 'UICollectionView.CellRegistration', r'\bCellRegistration\b'),
    ('14.0', 'UICollectionLayoutListConfiguration', r'\bUICollectionLayoutListConfiguration\b'),
    ('14.0', 'UIListContentConfiguration', r'\bUIListContent(Configuration|TextProperties)\b'),
    ('14.0', 'UIBackgroundConfiguration', r'\bUIBackgroundConfiguration\b'),
    ('14.0', 'UICellAccessory', r'\bUICellAccessory\b'),
    ('14.0', 'UIScribbleInteraction', r'\bUIScribbleInteraction\b'),
    ('14.0', 'UIPasteboard.detectPatterns', r'\bdetectPatterns\b'),
    ('14.0', 'NSDiffableDataSourceSectionSnapshot', r'\bNSDiffableDataSourceSectionSnapshot\b'),
    ('14.0', 'UIControl.menu', r'\bshowsMenuAsPrimaryAction\b'),
    ('14.0', 'UIMenu assignment to a control', r'\.menu\s*=\s*UIMenu'),
    ('14.0', 'UISplitViewController triple column', r'\btripleColumn\b'),
    ('14.0', 'CLLocationManager.authorizationStatus (instance)', r'\b(adapter|locationManager)\.authorizationStatus\b'),
    ('14.0', 'os.Logger', r'(?<![A-Za-z])Logger\(\s*subsystem:'),
    ('14.0', 'UIWindowScene.titlebar', r'\.titlebar\b'),
    ('14.0', 'UIActivityItemsConfiguration', r'\bUIActivityItemsConfiguration\b'),
    ('14.0', 'UIPointerInteraction (13.4)', r'\bUIPointerInteraction\b'),
    ('14.0', 'NSItemProvider.loadDataRepresentation', r'\bloadDataRepresentation\b'),

    # ---- iOS 14.0, SwiftUI ---------------------------------------------------
    ('14.0', 'SwiftUI @StateObject', r'@StateObject\b'),
    ('14.0', 'SwiftUI @SceneStorage', r'@SceneStorage\b'),
    ('14.0', 'SwiftUI @AppStorage', r'@AppStorage\b'),
    ('14.0', 'SwiftUI ProgressView', r'(?<![A-Za-z])ProgressView\s*[({]'),
    ('14.0', 'SwiftUI Label', r'(?<![A-Za-z])Label\s*[({]'),
    ('14.0', 'SwiftUI Link', r'(?<![A-Za-z])Link\s*[(]'),
    ('14.0', 'SwiftUI LazyVStack/LazyHStack', r'\bLazy[VH]Stack\b'),
    ('14.0', 'SwiftUI LazyVGrid/LazyHGrid', r'\bLazy[VH]Grid\b'),
    ('14.0', 'SwiftUI TextEditor', r'\bTextEditor\b'),
    ('14.0', 'SwiftUI Menu', r'(?<![A-Za-z])Menu\s*[({]'),
    ('14.0', 'SwiftUI .onChange', r'\.onChange\('),
    ('14.0', 'SwiftUI .toolbar', r'\.toolbar\s*[({]'),
    ('14.0', 'SwiftUI .navigationBarTitleDisplayMode', r'\.navigationBarTitleDisplayMode'),
    ('14.0', 'SwiftUI .listStyle(InsetGrouped)', r'\.listStyle\((InsetGrouped|Sidebar)'),
    ('14.0', 'SwiftUI .toggleStyle(SwitchToggleStyle)', r'\.toggleStyle\(\.?Switch'),
    ('14.0', 'SwiftUI .matchedGeometryEffect', r'\.matchedGeometryEffect'),
    ('14.0', 'SwiftUI .help', r'\.help\('),
    ('14.0', 'SwiftUI .accessibilityLabel', r'\.accessibility(Label|Value|Hint)\('),
    ('14.0', 'SwiftUI .contextMenu(forSelectionType:)', r'\.contextMenu\(forSelectionType:'),
    ('14.0', 'SwiftUI outlineGroup', r'\bOutlineGroup\b'),

    # ---- iOS 14.0, UIKit -----------------------------------------------------
    ('14.0', 'UIView.contentConfiguration', r'\.contentConfiguration\b'),
    ('14.0', 'UIView.automaticallyUpdatesContentConfiguration', r'\bautomaticallyUpdatesContentConfiguration\b'),
    ('14.0', 'UIBarButtonItem.menu', r'UIBarButtonItem\([^\n]*menu\s*:'),
    ('14.0', 'UIButton init(configuration:)', r'UIButton\(configuration:'),

    # ---- iOS 14.5 ------------------------------------------------------------
    ('14.5', 'UIListSeparatorConfiguration', r'\bUIListSeparatorConfiguration\b'),
    ('14.5', 'UIBarButtonItem.primaryAction', r'\bprimaryAction\s*:'),

    # ---- iOS 15.0 ------------------------------------------------------------
    ('15.0', 'UIButton.Configuration', r'\bUIButton\.Configuration\b'),
    ('15.0', 'UIButton.configuration', r'\.configuration\s*=\s*UIButton\.Configuration|\.buttonConfiguration\b'),
    ('15.0', 'UIButton.configurationUpdateHandler', r'\bconfigurationUpdateHandler\b'),
    ('15.0', 'UISheetPresentationController', r'\bUISheetPresentationController\b|\bsheetPresentationController\b'),
    ('15.0', 'sheet detents', r'\.detents\b'),
    ('15.0', 'UIKeyboardLayoutGuide', r'\b(keyboardLayoutGuide|UIKeyboardLayoutGuide)\b'),
    ('15.0', 'UITableView.sectionHeaderTopPadding', r'\bsectionHeaderTopPadding\b'),
    ('15.0', 'UIColor.tintColor', r'\bUIColor\.tintColor\b'),
    ('15.0', 'UITabBar.scrollEdgeAppearance', r'\btabBar\.scrollEdgeAppearance|UITabBarAppearance\(\).*scrollEdge'),
    ('15.0', 'UIWindowScene.keyWindow', r'\.keyWindow\b'),
    ('15.0', 'UIScrollView.allowsKeyboardScrolling', r'\ballowsKeyboardScrolling\b'),
    ('15.0', 'Foundation.AttributedString', r'(?<!NS)(?<!NSMutable)\bAttributedString\b'),
    ('15.0', 'FormatStyle .formatted()', r'\.formatted\('),
    ('15.0', 'Date.now', r'\bDate\.now\b'),
    ('15.0', 'URLSession async', r'\bURLSession\b[^\n]*\.(data|download|upload)\(for:|\.bytes\(from:'),
    ('15.0', 'OSSignposter', r'\bOSSignposter\b'),
    ('15.0', 'SwiftUI .task', r'\.task\s*[({]'),
    ('15.0', 'SwiftUI .tint', r'\.tint\('),
    ('15.0', 'SwiftUI .badge', r'\.badge\(Text|\n\s*\.badge\('),
    ('15.0', 'SwiftUI .listRowSeparator', r'\.listRowSeparator'),
    ('15.0', 'SwiftUI .foregroundStyle', r'\.foregroundStyle\('),
    ('15.0', 'SwiftUI .overlay(alignment:)', r'\.overlay\(alignment:'),
    ('15.0', 'SwiftUI .background(alignment:)', r'\.background\([^)]*alignment:'),
    ('15.0', 'SwiftUI .buttonStyle(.bordered)', r'\.buttonStyle\(\.bordered'),
    ('15.0', 'SwiftUI .symbolRenderingMode', r'\.symbolRenderingMode'),
    ('15.0', 'SwiftUI .searchable', r'\.searchable\('),
    ('15.0', 'SwiftUI .refreshable', r'\.refreshable'),
    ('15.0', 'SwiftUI .confirmationDialog', r'\.confirmationDialog'),
    ('15.0', 'SwiftUI Text .bold()', r'\.bold\(\)'),
    ('15.0', 'SwiftUI .dynamicTypeSize', r'\.dynamicTypeSize'),
    ('15.0', 'SwiftUI .textSelection', r'\.textSelection\('),
    ('15.0', 'SwiftUI AsyncImage', r'\bAsyncImage\b'),
    ('15.0', 'SwiftUI .alert(isPresented:)', r'\.alert\([^)]*isPresented:'),

    ('15.0', 'SwiftUI @FocusState', r'@FocusState\b'),
    ('15.0', 'SwiftUI .focused', r'\.focused\('),
    ('15.0', 'SwiftUI .submitLabel', r'\.submitLabel\('),
    ('15.0', 'SwiftUI Material background', r'\.(ultraThinMaterial|thinMaterial|regularMaterial|thickMaterial|ultraThickMaterial)\b'),
    ('15.0', 'SwiftUI .safeAreaInset', r'\.safeAreaInset\('),
    ('15.0', 'SwiftUI .fileImporter', r'\.fileImporter\('),

    # ---- iOS 15.0, UIKit misc ------------------------------------------------
    ('15.0', 'UIListContentConfiguration.defaultContent', r'\bdefaultContent\b'),
    ('15.0', 'UINavigationItem.backButtonDisplayMode', r'\bbackButtonDisplayMode\b'),
    ('15.0', 'UIBarButtonItem(title:image:primaryAction:)', r'UIBarButtonItem\(title:[^\n]*primaryAction:'),
    ('15.0', 'UIViewController.contentUnavailableConfiguration', r'\bcontentUnavailableConfiguration\b'),

    # ---- iOS 16.0 ------------------------------------------------------------
    ('16.0', 'NavigationStack', r'\bNavigationStack\b'),
    ('16.0', 'NavigationSplitView', r'\bNavigationSplitView\b'),
    ('16.0', 'SwiftUI .toolbar(_, for:)', r'\.toolbar\((\.visible|\.hidden|\.automatic)[^)]*for:'),
    ('16.0', 'SwiftUI .scrollContentBackground', r'\.scrollContentBackground'),
    ('16.0', 'SwiftUI .presentationDetents', r'\.presentationDetents'),
    ('16.0', 'SwiftUI .imageScale', r'\.imageScale\('),
    ('16.0', 'SwiftUI .fontDesign', r'\.fontDesign\('),
    ('16.0', 'SwiftUI .fontWeight', r'\.fontWeight\('),
    ('16.0', 'SwiftUI Grid', r'(?<![A-Za-z])Grid\s*\{'),
    ('16.0', 'SwiftUI AnyLayout', r'\bAnyLayout\b'),
    ('16.0', 'SwiftUI LabeledContent', r'\bLabeledContent\b'),
    ('16.0', 'SwiftUI ShareLink', r'\bShareLink\b'),
    ('16.0', 'SwiftUI Transferable', r'\bTransferable\b'),
    ('16.0', 'SwiftUI .draggable/.dropDestination', r'\.(draggable|dropDestination)\('),
    ('16.0', 'SwiftUI .toolbarBackground', r'\.toolbarBackground'),
    ('16.0', 'SwiftUI .scrollIndicators', r'\.scrollIndicators\('),
    ('16.0', 'UIEditMenuInteraction', r'\bUIEditMenuInteraction\b'),
    ('16.0', 'UIPasteControl', r'\bUIPasteControl\b'),
    ('16.0', 'UINavigationItem.style', r'\bnavigationItem\.style\b'),
    ('16.0', 'UIFont width trait', r'\.withWidth\(|fontWidth:'),
    ('16.0', 'Task.sleep(for:)', r'Task\.sleep\(\s*for:'),
    ('16.0', 'Duration', r'(?<![A-Za-z])Duration\b'),
    ('16.0', 'Regex literal', r'#/[^\n]'),
    ('16.0', 'URL(filePath:)', r'\bURL\(filePath:'),
    ('16.0', 'AppIntents', r'\bAppIntent\b|\bAppShortcut\b'),

    # ---- iOS 17.0 ------------------------------------------------------------
    ('17.0', 'Observation @Observable', r'@Observable\b'),
    ('17.0', 'SwiftData', r'^\s*import\s+SwiftData\b'),
    ('17.0', 'ContentUnavailableView', r'\bContentUnavailableView\b'),
    ('17.0', 'SwiftUI .symbolEffect', r'\.symbolEffect\('),
]

COMPILED = [(os_ver, api, re.compile(rx)) for os_ver, api, rx in RULES]
SOURCE_SUFFIXES = {'.swift', '.m', '.mm', '.h'}


def iter_sources():
    for path in ROOT.rglob('*'):
        if path.suffix not in SOURCE_SUFFIXES or not path.is_file():
            continue
        rel = path.relative_to(ROOT).as_posix()
        parts = set(rel.split('/'))
        if parts & SKIP_DIRS:
            continue
        if rel.startswith(SKIP_PATHS):
            continue
        yield path, rel


def availability_spans(lines):
    """Lines that already sit inside `#available` / `@available(iOS …)` scope."""
    guarded = set()
    depth = 0
    stack = []
    pending_available = False

    for index, line in enumerate(lines, 1):
        stripped = line.strip()
        if re.search(r'@available\(iOS [0-9]+', stripped):
            pending_available = True

        is_guard = False
        if '#available(' in stripped and stripped.endswith('{'):
            is_guard = True
        elif pending_available and stripped.endswith('{') and re.search(r'\b(struct|class|enum|extension|func|init|var|let)\b', stripped):
            is_guard = True

        if is_guard:
            stack.append(depth)
        if stack:
            guarded.add(index)

        depth += stripped.count('{') - stripped.count('}')
        while stack and depth <= stack[-1]:
            stack.pop()

        if stripped.endswith('{'):
            pending_available = False

    return guarded


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument('--json', type=Path, help='write the full report as JSON')
    parser.add_argument('--min', default='14.0', help='only report APIs newer than this OS version')
    parser.add_argument('--fail', action='store_true', help='exit non-zero when hits remain')
    args = parser.parse_args()
    threshold = tuple(int(part) for part in args.min.split('.'))

    hits = []
    guarded_hits = 0
    for path, rel in iter_sources():
        try:
            text = path.read_text(encoding='utf-8', errors='replace')
        except OSError:
            continue
        if 'available(iOS' not in text and 'available(iOS' not in text:
            pass
        lines = text.splitlines()
        guarded = availability_spans(lines)
        for index, line in enumerate(lines, 1):
            for os_ver, api, pattern in COMPILED:
                if tuple(int(part) for part in os_ver.split('.')) < threshold:
                    continue
                if pattern.search(line):
                    if index in guarded:
                        guarded_hits += 1
                        continue
                    hits.append({
                        'file': rel, 'line': index, 'api': api, 'min_os': os_ver,
                        'text': line.strip()[:200],
                    })

    hits.sort(key=lambda item: (tuple(int(p) for p in item['min_os'].split('.')), item['file'], item['line']))
    by_api = {}
    for hit in hits:
        key = (hit['min_os'], hit['api'])
        by_api[key] = by_api.get(key, 0) + 1
    by_file = {}
    for hit in hits:
        by_file[hit['file']] = by_file.get(hit['file'], 0) + 1

    print(f'unguarded candidates: {len(hits)}   inside availability guards (ignored): {guarded_hits}')
    print(f'files affected: {len(by_file)}\n')
    for (os_ver, api), count in sorted(by_api.items(), key=lambda kv: (-kv[1], kv[0])):
        print(f'{count:5d}  iOS {os_ver:<5s} {api}')
    if by_file:
        print('\nby file:')
        for name, count in sorted(by_file.items(), key=lambda kv: (-kv[1], kv[0])):
            print(f'{count:5d}  {name}')

    if args.json:
        args.json.parent.mkdir(parents=True, exist_ok=True)
        args.json.write_text(json.dumps({'hits': hits, 'summary': {
            'total': len(hits), 'guarded': guarded_hits,
            'by_api': [{'min_os': k[0], 'api': k[1], 'count': v} for k, v in by_api.items()],
            'by_file': [{'file': k, 'count': v} for k, v in by_file.items()],
        }}, indent=2, ensure_ascii=False) + '\n')
        print(f'\nJSON report: {args.json}')
    if args.fail and hits:
        raise SystemExit(1)


if __name__ == '__main__':
    main()
