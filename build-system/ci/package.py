#!/usr/bin/env python3
"""Package and validate a re-signable reference IPA without exposing CI configuration."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import plistlib
import shutil
import subprocess
import tempfile
import zipfile

from prepare import PROFILE_SUFFIXES


def run(args, cwd=None):
    result = subprocess.run(args, cwd=cwd, capture_output=True)
    if result.returncode:
        raise RuntimeError(f'{Path(args[0]).name} failed during reference IPA validation')
    return result.stdout


def checksum(path):
    with path.open('rb') as stream:
        return hashlib.file_digest(stream, 'sha256').hexdigest()


def info(bundle):
    return plistlib.loads((bundle / 'Info.plist').read_bytes())


def verify_notification_filtering(bundle, entitlements):
    service = info(bundle).get('NSExtension', {}).get('NSExtensionPointIdentifier') == 'com.apple.usernotifications.service'
    declared = entitlements.get('com.apple.developer.usernotifications.filtering') is True
    if service != declared:
        raise RuntimeError('Notification filtering must be declared only by the notification service extension')


def verify_share_access_entitlements(bundle_id, entitlements):
    if not bundle_id.endswith('.Share'):
        return
    team = entitlements.get('com.apple.developer.team-identifier')
    keychain = entitlements.get('keychain-access-groups')
    if not isinstance(team, str) or not team or not isinstance(keychain, list) or not keychain or not all(isinstance(group, str) and group for group in keychain):
        raise RuntimeError('Share extension must retain its profile team and keychain declarations')


def extract(archive, directory):
    with zipfile.ZipFile(archive) as reader:
        if reader.testzip() is not None:
            raise RuntimeError('IPA archive is corrupt')
    run(['unzip', '-q', str(archive.resolve()), '-d', str(directory)])
    apps = list((directory / 'Payload').glob('*.app'))
    if len(apps) != 1:
        raise RuntimeError('IPA must contain exactly one app')
    return apps[0]


def package(ipa, symbols, destination, build_number, configuration, report_path):
    root = Path.cwd()
    config = json.loads(configuration.read_text())
    destination.mkdir(parents=True, exist_ok=True)
    version = json.loads((root / 'versions.json').read_text())['app']
    if config['telegram_bundle_id'] != 'app.swiftgram.ios':
        raise RuntimeError('Only the original Swiftgram installation identity is supported')
    filename = f'Reza-{version}-b{build_number}.ipa'
    final = destination / filename
    if final.exists():
        raise RuntimeError('Refusing to replace an existing reference IPA')
    with tempfile.TemporaryDirectory(prefix='reza-ci-package-') as temporary:
        work = Path(temporary)
        staging = work / 'staging'
        app = extract(ipa, staging)
        if str(info(app)['CFBundleShortVersionString']) != version:
            raise RuntimeError('App version must match the IPA filename')
        bundles = [app] + sorted((app / 'PlugIns').glob('*.appex'))
        expected = {config['telegram_bundle_id'] + suffix for suffix in PROFILE_SUFFIXES.values()}
        if {info(b)['CFBundleIdentifier'] for b in bundles} != expected:
            raise RuntimeError('App and six extension identities must match the CI configuration')
        for bundle in bundles:
            metadata = info(bundle)
            # MARK: Regram — the app and its extensions ship a 13.0 floor; WidgetKit's extension is
            # built for 14.0 because the framework does not exist below that.
            expected_minimum = '14.0' if metadata['CFBundleIdentifier'].endswith('.Widget') else '13.4'
            if str(metadata['CFBundleVersion']) != str(build_number) or metadata['MinimumOSVersion'] != expected_minimum:
                raise RuntimeError('Unexpected build number or minimum iOS version')
            entitlements = plistlib.loads(run(['codesign', '-d', '--entitlements', ':-', str(bundle)]))
            verify_notification_filtering(bundle, entitlements)
            verify_share_access_entitlements(metadata['CFBundleIdentifier'], entitlements)
            if entitlements.get('com.apple.security.application-groups') != ['group.' + config['telegram_bundle_id']]:
                raise RuntimeError('Every bundle must use its own identity App Group')
        for profile in app.rglob('embedded.mobileprovision'):
            profile.unlink()
        for bundle in bundles[1:] + [app]:
            run(['codesign', '--force', '--sign', '-', '--preserve-metadata=identifier,entitlements,flags', str(bundle)])
        run(['codesign', '--verify', '--deep', '--strict', str(app)])
        archive = work / filename
        run(['zip', '-qry', str(archive), 'Payload'], cwd=staging)
        verified = extract(archive, work / 'verified')
        run(['codesign', '--verify', '--deep', '--strict', str(verified)])
        if info(verified).get('NSSupportsLiveActivities') is not True:
            raise RuntimeError('The generated app plist must declare Live Activity support')
        for bundle in [verified] + sorted((verified / 'PlugIns').glob('*.appex')):
            entitlements = plistlib.loads(run(['codesign', '-d', '--entitlements', ':-', str(bundle)]))
            verify_notification_filtering(bundle, entitlements)
            verify_share_access_entitlements(info(bundle)['CFBundleIdentifier'], entitlements)
        if list(verified.rglob('embedded.mobileprovision')):
            raise RuntimeError('Reference package must not contain provisioning profiles')
        catalog = root / 'Reza/RGTypography/RGFontCatalog.json'
        if checksum(verified / catalog.name) != checksum(catalog):
            raise RuntimeError('Font catalog does not match source')
        for entry in json.loads(catalog.read_text())['files']:
            if (verified / entry['file']).exists():
                raise RuntimeError('Downloadable fonts must not be embedded')
        for entry in json.loads((root / 'Reza/RGTypography/FONT-SOURCES.json').read_text())['files']:
            if entry['file'].startswith('Licenses/'):
                packed = verified / Path(entry['file']).name
                if not packed.exists() or checksum(packed) != entry['sha256']:
                    raise RuntimeError('Bundled font license does not match source')
        magic = {bytes.fromhex(value) for value in ['cffaedfe', 'feedfacf', 'cefaedfe', 'feedface', 'cafebabe', 'bebafeca']}
        uuids = {}
        for path in verified.rglob('*'):
            if not path.is_file():
                continue
            with path.open('rb') as stream:
                header = stream.read(4)
            if header not in magic:
                continue
            run(['codesign', '--verify', '--strict', str(path)])
            if run(['xcrun', 'lipo', '-archs', str(path)]).strip() != b'arm64':
                raise RuntimeError('Unexpected Mach-O architecture')
            uuids[str(path.relative_to(verified))] = run(['xcrun', 'dwarfdump', '--uuid', str(path)]).decode().split()[1]
        dsym_sources = []
        symbol_uuids = set()
        needed_uuids = set(uuids.values())
        # An incremental output directory can contain symbols from earlier product names.
        for source in sorted(symbols.glob('*.dSYM')):
            matches = set()
            for dwarf in (source / 'Contents/Resources/DWARF').iterdir():
                for line in run(['xcrun', 'dwarfdump', '--uuid', str(dwarf)]).decode().splitlines():
                    uuid = line.split()[1]
                    if uuid in needed_uuids:
                        matches.add(uuid)
            if matches:
                dsym_sources.append(source)
                symbol_uuids.update(matches)
        expected_binaries = 13  # Reza.app + 6 frameworks (incl. WidgetRuntimeFramework in 13.5) + 6 extensions
        if len(uuids) != expected_binaries or len(dsym_sources) != expected_binaries or not set(uuids.values()) <= symbol_uuids:
            raise RuntimeError(f'All {expected_binaries} binaries must have matching debug symbols')
        if archive.stat().st_size >= 150 * 1024 * 1024:
            raise RuntimeError('Reference IPA is unexpectedly large')
        for language in ['en', 'zh-hans', 'zh-hant']:
            source = root / 'Reza/RGStrings/Strings' / (language + '.lproj') / 'RGLocalizable.strings'
            packed = verified / (language + '.lproj') / 'RGLocalizable.strings'
            if plistlib.loads(run(['plutil', '-convert', 'xml1', '-o', '-', str(source)])) != plistlib.loads(run(['plutil', '-convert', 'xml1', '-o', '-', str(packed)])):
                raise RuntimeError('Packaged localization differs from source')
        symbol_output = destination / f'Reza-{version}-b{build_number}.DSYMs.zip'
        symbol_work = work / 'symbols/DSYMs'
        symbol_work.mkdir(parents=True)
        for symbol in dsym_sources: shutil.copytree(symbol, symbol_work / symbol.name)
        run(['zip', '-qry', str(symbol_output.resolve()), 'DSYMs'], cwd=symbol_work.parent)
        shutil.move(archive, final)
    Path(str(final) + '.sha256').write_text(checksum(final) + '  ' + filename + '\n')
    manifest = {
        'source_commit': run(['git', 'rev-parse', 'HEAD']).decode().strip(),
        'build_number': str(build_number), 'version': version, 'minimum_ios': '13.4',
        'bundle_id': config['telegram_bundle_id'], 'app_group': 'group.' + config['telegram_bundle_id'],
        'extension_count': 6, 'macho_count': 13, 'dsym_count': 13, 'profile_count': 0,
        'signatures_and_architectures_verified': True, 'matching_debug_symbols': True,
        'font_catalog_and_licenses_verified': True, 'device_tested': False,
        'notification_filtering_declaration_verified': True,
        'share_access_entitlements_verified': True,
        'live_activity_declaration_verified': True,
        'artifacts': {final.name: {'size_bytes': final.stat().st_size, 'sha256': checksum(final)}},
    }
    report_path.parent.mkdir(parents=True, exist_ok=True)
    report_path.write_text(json.dumps(manifest, indent=2) + '\n')
    if summary := os.environ.get('GITHUB_STEP_SUMMARY'):
        with open(summary, 'a') as stream:
            stream.write(f"### {filename}\n\nSource: `{manifest['source_commit']}`\n\nSHA-256: `{checksum(final)}`\n\nMain app, six extensions, arm64 signatures and 13 dSYM UUIDs verified.\n")
    print(f'Packaged and validated {filename}: main app, six extensions and 13 matching dSYMs')


if __name__ == '__main__':
    parser = argparse.ArgumentParser()
    parser.add_argument('--ipa', type=Path, required=True)
    parser.add_argument('--symbols', type=Path, required=True)
    parser.add_argument('--output', type=Path, required=True)
    parser.add_argument('--build-number', required=True)
    parser.add_argument('--configuration', type=Path, default=Path('build-input/ci/configuration.json'))
    parser.add_argument('--report', type=Path, default=Path('build-input/ci/BUILD-MANIFEST.json'))
    args = parser.parse_args()
    package(args.ipa, args.symbols, args.output, args.build_number, args.configuration, args.report)
