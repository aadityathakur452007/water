/// Formats server paise as Indian rupees for display only (e.g. ₹12,000).
String formatInr(int paise) {
  final sign = paise < 0 ? '-' : '';
  final abs = paise.abs();
  final rupees = abs ~/ 100;
  final rem = abs % 100;
  final grouped = _formatIndianInt(rupees);
  if (rem == 0) return '$sign\u20B9$grouped';
  return '$sign\u20B9$grouped.${rem.toString().padLeft(2, '0')}';
}

String _formatIndianInt(int n) {
  final s = n.toString();
  if (s.length <= 3) return s;
  final last3 = s.substring(s.length - 3);
  return '${_indianPrefix(s.substring(0, s.length - 3))},$last3';
}

String _indianPrefix(String prefix) {
  if (prefix.length <= 2) return prefix;
  final parts = <String>[];
  var i = prefix.length;
  while (i > 2) {
    parts.add(prefix.substring(i - 2, i));
    i -= 2;
  }
  parts.add(prefix.substring(0, i));
  return parts.reversed.join(',');
}

/// 8600 -> `Rs 86`; 15000 -> `Rs 150`. Negative keeps `-`.
String rupees(int paise) {
  final neg = paise < 0;
  final abs = paise.abs();
  final whole = abs ~/ 100;
  final frac = abs % 100;
  final body =
      frac == 0 ? '$whole' : '$whole.${frac.toString().padLeft(2, '0')}';
  return '${neg ? '-' : ''}Rs $body';
}

/// Deposit display helper (legacy default 150 Rs if unconfigured). Prefer
/// [depositDuePaise] with live server [depositPerJarPaise].
int depositDueRs(
  int containersOrdered,
  int emptiesDeclared, {
  bool walletHoldsDeposit = false,
  int depositPerJarRs = 150,
}) {
  if (containersOrdered <= 0 || walletHoldsDeposit || depositPerJarRs <= 0) {
    return 0;
  }
  final short = containersOrdered - emptiesDeclared.clamp(0, containersOrdered);
  return (short > 0 ? short : 0) * depositPerJarRs;
}

/// Exact integer-paise deposit formula (no truncating `~/` division).
int depositDuePaise(
  int containersOrdered,
  int emptiesDeclared, {
  required int depositPerJarPaise,
  int depositHeldPaise = 0,
}) {
  if (containersOrdered <= 0 || depositPerJarPaise <= 0) return 0;
  final covered = emptiesDeclared.clamp(0, containersOrdered);
  final gross = (containersOrdered - covered) * depositPerJarPaise;
  final credit = depositHeldPaise < 0 ? 0 : depositHeldPaise;
  final due = gross - credit;
  return due > 0 ? due : 0;
}

/// Exact integer-paise missing-cap charge from live server `cap_charge`.
int capChargePaise(int capsMissing, {required int capChargePerJarPaise}) =>
    capsMissing <= 0 || capChargePerJarPaise <= 0
        ? 0
        : capsMissing * capChargePerJarPaise;

/// Cap-missing charge display helper (legacy 3 Rs/cap). Prefer [capChargePaise].
int capChargeRs(int capsMissing, {int perCapRs = 3}) =>
    capsMissing <= 0 || perCapRs <= 0 ? 0 : capsMissing * perCapRs;

/// Parses a rupee string with up to 2 decimal places (`"28"` or `"28.50"`)
/// into exact integer paise without floating-point or `~/` truncation.
int? parseRupeesToPaise(String raw) {
  final s = raw.trim();
  if (s.isEmpty) return null;
  if (!RegExp(r'^\d+(?:\.\d{0,2})?$').hasMatch(s)) return null;
  final dot = s.indexOf('.');
  if (dot == -1) {
    final whole = int.tryParse(s);
    return whole == null ? null : whole * 100;
  }
  final wholePart = s.substring(0, dot);
  final fracPart = s.substring(dot + 1);
  final whole = int.tryParse(wholePart.isEmpty ? '0' : wholePart);
  if (whole == null) return null;
  final padded = fracPart.padRight(2, '0');
  final frac = int.tryParse(padded);
  if (frac == null) return null;
  return whole * 100 + frac;
}

/// Formats integer paise for editable rupee inputs (`2800` -> `'28'`, `2850` -> `'28.50'`).
String formatPaiseForInput(int paise) {
  final abs = paise < 0 ? 0 : paise;
  final whole = abs ~/ 100;
  final frac = abs % 100;
  if (frac == 0) return '$whole';
  return '$whole.${frac.toString().padLeft(2, '0')}';
}

