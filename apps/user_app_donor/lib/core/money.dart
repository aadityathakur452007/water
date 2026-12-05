// Money display — the ONE rupee formatter (P1-12).
//
// The backend sends integer paise everywhere; the client never derives money.
// 2dp appears only when the amount has paise (5600 → ₹56, 5650 → ₹56.50,
// 5 → ₹0.05). Negative amounts keep the sign outside the symbol.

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
