#!/usr/bin/env python3
"""Exercise production RG configuration storage, ownership rules, and reset flags."""
from pathlib import Path
import re
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[3]


def verify_shared_user_defaults_coverage() -> None:
    """Ensure RGSimpleSettings.sharedUserDefaultsKeys covers every shared-suite key."""
    simple_settings = (ROOT / 'Reza/RGSimpleSettings/Sources/SimpleSettings.swift').read_text()
    network_policy = (ROOT / 'Reza/RGSimpleSettings/Sources/RGNetworkPolicy.swift').read_text()
    notification_exp = (ROOT / 'Reza/RGAppGroupIdentifier/Sources/RGNotificationExperiment.swift').read_text()
    notification_svc = (ROOT / 'Telegram/NotificationService/Sources/NotificationService.swift').read_text()
    db_reset = (ROOT / 'Reza/RGDBReset/Sources/File.swift').read_text()

    exp_key_match = re.search(r'public static let key\s*=\s*"([^"]+)"', notification_exp)
    assert exp_key_match, 'RGNotificationExperiment.key not found'
    exp_key = exp_key_match.group(1)

    list_match = re.search(
        r'public static let sharedUserDefaultsKeys:\s*\[String\]\s*=\s*\[(.*?)\n    \]',
        simple_settings,
        re.S,
    )
    assert list_match, 'RGSimpleSettings.sharedUserDefaultsKeys not found'

    declared_keys: list[str] = []
    for raw_line in list_match.group(1).splitlines():
        line = raw_line.split('//', 1)[0].strip().rstrip(',')
        if not line:
            continue
        if m := re.fullmatch(r'Keys\.(\w+)\.rawValue', line):
            declared_keys.append(m.group(1))
        elif m := re.fullmatch(r'"migrated_\\\(Keys\.(\w+)\.rawValue\)"', line):
            declared_keys.append('migrated_' + m.group(1))
        elif line == 'RGNotificationExperiment.key':
            declared_keys.append(exp_key)
        elif m := re.fullmatch(r'"([^"]+)"', line):
            declared_keys.append(m.group(1))
        else:
            raise AssertionError(f'Unrecognized sharedUserDefaultsKeys entry: {line!r}')

    assert len(declared_keys) == len(set(declared_keys)), (
        f'Duplicate keys in RGSimpleSettings.sharedUserDefaultsKeys: {declared_keys}'
    )
    declared = set(declared_keys)

    expected: set[str] = set()
    # 1. All @UserDefault(..., isShared: true) wrappers in SimpleSettings.swift
    expected.update(
        re.findall(r'@UserDefault\(key:\s*Keys\.(\w+)\.rawValue[^)]*isShared:\s*true', simple_settings)
    )
    # 2. All keys in groupDefaultValues
    gdv_match = re.search(
        r'public static let groupDefaultValues:\s*\[String:\s*Any\]\s*=\s*\[(.*?)\n    \]',
        simple_settings,
        re.S,
    )
    assert gdv_match, 'RGSimpleSettings.groupDefaultValues not found'
    expected.update(re.findall(r'Keys\.(\w+)\.rawValue', gdv_match.group(1)))
    # 3. Migration keys written to groupUserDefaults
    for var_name, key_name in re.findall(
        r'let (\w+MigrationKey)\s*=\s*"migrated_\\\(Keys\.(\w+)\.rawValue\)"', simple_settings
    ):
        if re.search(rf'groupUserDefaults\.set\([^)]*forKey:\s*{var_name}\)', simple_settings):
            expected.add('migrated_' + key_name)
    # 4. RGNetworkPolicy.save(to:) keys (mirrored to APP_GROUP_USER_DEFAULTS)
    save_match = re.search(r'public func save\(to defaults: UserDefaults\)\s*\{([^}]+)\}', network_policy)
    assert save_match, 'RGNetworkPolicy.save(to:) not found'
    expected.update(re.findall(r'forKey:\s*"([^"]+)"', save_match.group(1)))
    # 5. RGNotificationExperiment keys
    expected.add(exp_key)
    expected.update(re.findall(r'(?:forKey|removeObject\(forKey):\s*"([^"]+)"', notification_exp))
    # 6. NotificationService shared defaults reads
    expected.update(re.findall(r'rgCurrentGroupUserDefaults\(\)\?\.\w+\(forKey:\s*"([^"]+)"\)', notification_svc))
    snap_match = re.search(r'struct RGNotificationPreferenceSnapshot\s*\{(.*?)\n\}', notification_svc, re.S)
    assert snap_match, 'RGNotificationPreferenceSnapshot not found'
    expected.update(re.findall(r'defaults\?\.\w+\(forKey:\s*"([^"]+)"\)', snap_match.group(1)))

    missing = sorted(expected - declared)
    assert not missing, f'Shared UserDefaults keys missing from RGSimpleSettings.sharedUserDefaultsKeys: {missing}'

    # RGDBReset must consume the static list and never instantiate RGSimpleSettings.shared during wipe.
    assert 'RGSimpleSettings.sharedUserDefaultsKeys' in db_reset, (
        'Reza/RGDBReset/Sources/File.swift must clear keys from RGSimpleSettings.sharedUserDefaultsKeys'
    )
    assert 'RGSimpleSettings.shared.' not in db_reset and 'RGSimpleSettings.shared)' not in db_reset, (
        'Reza/RGDBReset/Sources/File.swift must not instantiate RGSimpleSettings.shared during wipe'
    )
    print(f'Shared UserDefaults drift check passed: {len(declared)} keys covered.')


def verify_keychain_service_coverage() -> None:
    """Ensure Reza Keychain kSecAttrService suffixes are all listed in RGDBReset."""
    db_reset = (ROOT / 'Reza/RGDBReset/Sources/File.swift').read_text()
    expected_suffixes: set[str] = set()
    for path in sorted((ROOT / 'Reza').rglob('Sources/**/*.swift')):
        text = path.read_text()
        expected_suffixes.update(
            re.findall(r'kSecAttrService\s+as\s+String:\s*\(Bundle\.main\.bundleIdentifier\s*\?\?\s*"Regram"\)\s*\+\s*"([^"]+)"', text)
        )
    assert expected_suffixes, 'No Reza kSecAttrService suffixes found'
    missing = sorted(
        suffix for suffix in expected_suffixes
        if f'"\\(bundlePrefix){suffix}"' not in db_reset
    )
    assert not missing, f'Reza Keychain services missing from Reza/RGDBReset/Sources/File.swift: {missing}'
    print(f'Keychain service drift check passed: {len(expected_suffixes)} Reza services covered ({sorted(expected_suffixes)}).')


verify_shared_user_defaults_coverage()
verify_keychain_service_coverage()

with tempfile.TemporaryDirectory(prefix='regram-storage-checks-') as temporary:
    work = Path(temporary)
    sources = [
        'submodules/TelegramCore/Sources/TelegramEngine/Utils/StringCodingKey.swift',
        'submodules/TelegramCore/Sources/SyncCore/SyncCore_JSON.swift',
        'Reza/RGWebSettingsScheme/Sources/File.swift',
        'Reza/RGGHSettingsScheme/Sources/RGGHSettingsScheme.swift',
        'submodules/TelegramCore/Sources/SyncCore/SyncCore_AppConfiguration.swift',
        'Reza/RGSimpleSettings/Sources/AppIconNames.swift',
    ]
    # Flatten imports only; all Codable and key-selection implementations remain production code.
    source = work / 'Storage.swift'
    source.write_text('import Foundation\n' + '\n'.join(
        '\n'.join(line for line in (ROOT / name).read_text().splitlines()
                  if not line.startswith('import ')) for name in sources
    ))
    for name, paths in [
        ('storage', [source, ROOT / 'Reza/RGAppGroupIdentifier/Tests/SettingsStorageTests.swift']),
        ('ownership', [ROOT / 'Reza/RGAppGroupIdentifier/Sources/RGAppGroupIdentifier.swift',
                       ROOT / 'Reza/RGAppGroupIdentifier/Tests/ContainerOwnershipTests.swift']),
        ('reset', [ROOT / 'Reza/RGDBReset/Sources/RGLaunchResetCoordinator.swift',
                   ROOT / 'Reza/RGDBReset/Tests/LaunchResetTests.swift']),
    ]:
        binary = work / name
        subprocess.run(['xcrun', 'swiftc', '-swift-version', '5', '-warnings-as-errors',
                        '-parse-as-library', *map(str, paths), '-o', str(binary)], check=True)
        subprocess.run([str(binary)], check=True, timeout=20)
