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

/// Deposit display: container-only once-only (server truth).
int depositDueRs(
  int containersOrdered,
  int emptiesDeclared, {
  bool walletHoldsDeposit = false,
}) {
  if (containersOrdered <= 0 || walletHoldsDeposit) return 0;
  final short = containersOrdered - emptiesDeclared.clamp(0, containersOrdered);
  return (short > 0 ? short : 0) * 150;
}

/// Cap-missing charge display: M x Rs 3.
int capChargeRs(int capsMissing) => capsMissing * 3;

