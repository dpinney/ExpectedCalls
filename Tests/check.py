"""Static contract checks only. Does not execute Swift or CallKit."""
import pathlib, plistlib
root = pathlib.Path(__file__).resolve().parents[1]
def load(filename):
    return plistlib.loads((root / filename).read_bytes())
d, h = load('Directory/Info.plist'), load('Host/Info.plist')
assert d['ExpectedGroup'] == h['ExpectedGroup']
assert [h['ExpectedGroup']] == load('Core/Shared.entitlements')['com.apple.security.application-groups']
assert d['NSExtension']['NSExtensionPointIdentifier'] == 'com.apple.callkit.call-directory'
assert d['NSExtension']['NSExtensionPrincipalClass'] == '$(PRODUCT_MODULE_NAME).Provider'
config = (root/'ExpectedCalls.xcodeproj/project.pbxproj').read_text()
assert 'PRODUCT_BUNDLE_IDENTIFIER = "$(EXPECTED_BASE).Directory"' in config
assert 'EXPECTED_BASE = org.pinney.ExpectedCalls;' in config
assert 'Directory.appex in Embed App Extensions' in config
assert config.count('Rules.c in Sources') == 4
assert config.count('Store.swift in Sources') == 4
assert h['ITSAppUsesNonExemptEncryption'] is False
assert h['CFBundleVersion'] == d['CFBundleVersion'] == '$(CURRENT_PROJECT_VERSION)'
assert 'AppIcon' in config
assert load('Core/PrivacyInfo.xcprivacy')['NSPrivacyTracking'] is False
provider = (root/'Directory/Provider.swift').read_text()
assert 'if context.isIncremental { context.removeAllIdentificationEntries() }' in provider
assert 'context.addIdentificationEntry(' in provider
for path in root.rglob('*.swift'):
    code = path.read_text()
    for forbidden in ('addBlockingEntry', 'import Contacts', 'URLSession', 'tel://', 'UIPasteboard.general', 'import ContactsUI'):
        assert forbidden not in code
    if 'import EventKit' in code:
        assert path.parent == root / 'Host'
    if path.parent in (root / 'Core', root / 'Directory'):
        assert 'Suggestion' not in code
    if path.name in ('SuggestionInbox.swift', 'SuggestionCenter.swift', 'ActivityReader.swift', 'Suggestions.swift', 'ContextTopics.swift'):
        for forbidden in ('Directory.shared', 'Store.write(', 'containerURL(', 'CXCallDirectory', 'UserDefaults', 'print('):
            assert forbidden not in code
for key in ('NSCalendarsFullAccessUsageDescription', 'NSRemindersFullAccessUsageDescription'):
    assert h[key] and key not in d
assert 'NSContactsUsageDescription' not in h
host_sources = config.split('00000000000000000000001B /* Sources */ = {')[1].split('runOnlyForDeploymentPostprocessing')[0]
for path in (root / 'Host').glob('*.swift'):
    assert config.count(path.name + ' in Sources') == 2
    assert path.name + ' in Sources' in host_sources
reader = (root / 'Host' / 'ActivityReader.swift').read_text()
for mutation in ['.save(', '.remove(', '.commit(', '.saveCalendar(', '.removeCalendar(']:
    assert 'store' + mutation not in reader
assert '.canceled' in reader and '.declined' in reader and 'isCompleted' in reader
print('PASS static checks of group, extension metadata, target wiring and identification-only source')
