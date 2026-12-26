import 'package:flutter_test/flutter_test.dart';
import 'package:shodasha_core/shodasha_core.dart';

void main() {
  test('evaluateVersionGate handles ok, soft, hard, and fail-open', () {
    expect(
      evaluateVersionGate(
        currentVersion: '1.2.0+5',
        minSoft: '1.2.0',
        minHard: '1.0.0',
      ),
      VersionGateStatus.ok,
    );
    expect(
      evaluateVersionGate(
        currentVersion: '1.1.9',
        minSoft: '1.2.0',
        minHard: '1.0.0',
      ),
      VersionGateStatus.softUpdate,
    );
    expect(
      evaluateVersionGate(
        currentVersion: '0.9.9',
        minSoft: '1.2.0',
        minHard: '1.0.0',
      ),
      VersionGateStatus.hardUpdate,
    );
    // Strictly fail-open on malformed or empty versions.
    expect(
      evaluateVersionGate(currentVersion: '', minSoft: '2.0.0', minHard: '2.0.0'),
      VersionGateStatus.ok,
    );
    expect(
      evaluateVersionGate(currentVersion: 'bad', minSoft: '2.0.0', minHard: '2.0.0'),
      VersionGateStatus.ok,
    );
    expect(
      evaluateVersionGate(currentVersion: '1.0.0', minSoft: 'not-a-ver', minHard: ''),
      VersionGateStatus.ok,
    );
  });

  test('AppConfigSnapshot parses nested server payload with defaults', () {
    final snap = AppConfigSnapshot.fromJson({
      'app': 'vendor',
      'support': {'phone': '+919999988888', 'hours': '8 AM – 8 PM'},
      'version': {'min_soft': '1.1.0', 'min_hard': '1.0.0'},
      'rates': {'deposit_per_jar_paise': 0, 'cap_charge_paise': 300, 'damage_charge_per_jar_paise': 65000},
    });
    expect(snap.app, 'vendor');
    expect(snap.supportPhone, '+919999988888');
    expect(snap.minVersionSoft, '1.1.0');
    expect(snap.damageChargePerJarPaise, 65000);
  });
}
