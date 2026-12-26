// Shared fail-open version gate & public /v1/app-config snapshot (WS-I2a, REQ-A13/A19).

enum VersionGateStatus { ok, softUpdate, hardUpdate }

class AppConfigSnapshot {
  const AppConfigSnapshot({
    required this.app,
    this.supportPhone = '',
    this.supportWhatsapp = '',
    this.supportHours = '7 AM – 9 PM',
    this.minVersionSoft = '1.0.0',
    this.minVersionHard = '1.0.0',
    this.depositPerJarPaise = 0,
    this.capChargePaise = 300,
    this.damageChargePerJarPaise = 65000,
  });

  final String app;
  final String supportPhone;
  final String supportWhatsapp;
  final String supportHours;
  final String minVersionSoft;
  final String minVersionHard;
  final int depositPerJarPaise;
  final int capChargePaise;
  final int damageChargePerJarPaise;

  factory AppConfigSnapshot.fromJson(Map<String, dynamic> j, {String fallbackApp = 'user'}) {
    final support = j['support'] is Map ? Map<String, dynamic>.from(j['support'] as Map) : const <String, dynamic>{};
    final version = j['version'] is Map ? Map<String, dynamic>.from(j['version'] as Map) : const <String, dynamic>{};
    final rates = j['rates'] is Map ? Map<String, dynamic>.from(j['rates'] as Map) : const <String, dynamic>{};
    return AppConfigSnapshot(
      app: (j['app'] ?? fallbackApp).toString(),
      supportPhone: (support['phone'] ?? '').toString(),
      supportWhatsapp: (support['whatsapp'] ?? '').toString(),
      supportHours: (support['hours'] ?? '7 AM – 9 PM').toString(),
      minVersionSoft: (version['min_soft'] ?? '1.0.0').toString(),
      minVersionHard: (version['min_hard'] ?? '1.0.0').toString(),
      depositPerJarPaise: (rates['deposit_per_jar_paise'] as num?)?.toInt() ?? 0,
      capChargePaise: (rates['cap_charge_paise'] as num?)?.toInt() ?? 300,
      damageChargePerJarPaise: (rates['damage_charge_per_jar_paise'] as num?)?.toInt() ?? 65000,
    );
  }
}

/// Parses `X.Y.Z` (stripping any `+build` suffix). Returns null when malformed.
List<int>? _parseSemver(String raw) {
  final clean = raw.trim().split('+').first.split('-').first;
  if (clean.isEmpty) return null;
  final parts = clean.split('.');
  if (parts.length < 2 || parts.length > 3) return null;
  final nums = <int>[];
  for (final p in parts) {
    final n = int.tryParse(p);
    if (n == null || n < 0) return null;
    nums.add(n);
  }
  while (nums.length < 3) {
    nums.add(0);
  }
  return nums;
}

/// Returns negative if [a] < [b], 0 if equal, positive if [a] > [b], or null if invalid.
int? compareVersions(String a, String b) {
  final pa = _parseSemver(a);
  final pb = _parseSemver(b);
  if (pa == null || pb == null) return null;
  for (var i = 0; i < 3; i++) {
    if (pa[i] != pb[i]) return pa[i] - pb[i];
  }
  return 0;
}

/// Strictly fail-open version gate (REQ-A19): returns [VersionGateStatus.ok]
/// whenever current/floor version is missing or malformed.
VersionGateStatus evaluateVersionGate({
  required String currentVersion,
  String? minSoft,
  String? minHard,
}) {
  if (minHard != null && minHard.trim().isNotEmpty) {
    final cmp = compareVersions(currentVersion, minHard);
    if (cmp != null && cmp < 0) return VersionGateStatus.hardUpdate;
  }
  if (minSoft != null && minSoft.trim().isNotEmpty) {
    final cmp = compareVersions(currentVersion, minSoft);
    if (cmp != null && cmp < 0) return VersionGateStatus.softUpdate;
  }
  return VersionGateStatus.ok;
}
