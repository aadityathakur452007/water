/// Shared helpers for constructing Indian WhatsApp confirmation links
/// (`https://wa.me/91<10digits>?text=...`) on delivery completion.
class WhatsAppReceipt {
  const WhatsAppReceipt._();

  /// Normalizes an Indian mobile string to `91XXXXXXXXXX`, or returns null.
  static String? normalizeIndianDigits(String? raw) {
    if (raw == null) return null;
    final digits = raw.replaceAll(RegExp(r'\D'), '');
    if (digits.length == 10 && RegExp(r'^[6-9]\d{9}$').hasMatch(digits)) {
      return '91$digits';
    }
    if (digits.length == 11 &&
        digits.startsWith('0') &&
        RegExp(r'^0[6-9]\d{9}$').hasMatch(digits)) {
      return '91${digits.substring(1)}';
    }
    if (digits.length == 12 &&
        digits.startsWith('91') &&
        RegExp(r'^91[6-9]\d{9}$').hasMatch(digits)) {
      return digits;
    }
    return null;
  }

  /// Formats IST display phone number `+91 XXXXX XXXXX` or raw fallback.
  static String formatPhoneDisplay(String? raw) {
    final norm = normalizeIndianDigits(raw);
    if (norm == null) return (raw ?? '').trim();
    final ten = norm.substring(2);
    return '+91 ${ten.substring(0, 5)} ${ten.substring(5)}';
  }

  /// Builds the pre-filled delivery confirmation text including the
  /// rider/vendor's contact number as requested.
  static String buildDeliveryMessage({
    required String customerName,
    required int fullsDelivered,
    required int emptiesReturned,
    required int cashCollectedPaise,
    required String senderRoleLabel,
    required String senderName,
    required String senderPhone,
    String? deliveredTimeLabel,
  }) {
    final cust = customerName.trim().isEmpty ? 'Customer' : customerName.trim();
    final timePart = (deliveredTimeLabel != null && deliveredTimeLabel.trim().isNotEmpty)
        ? ' at ${deliveredTimeLabel.trim()}'
        : '';
    final cashRs = cashCollectedPaise ~/ 100;
    final cashLine = cashRs > 0 ? '\nCash collected: ₹$cashRs' : '';
    final emptiesLine = emptiesReturned > 0 ? '\nEmpty jars returned: $emptiesReturned' : '';
    final phoneFormatted = formatPhoneDisplay(senderPhone);
    final senderLine = phoneFormatted.isNotEmpty
        ? '\n$senderRoleLabel: ${senderName.trim().isEmpty ? senderRoleLabel : senderName.trim()} ($phoneFormatted)'
        : (senderName.trim().isNotEmpty ? '\n$senderRoleLabel: ${senderName.trim()}' : '');

    return 'Namaste $cust,\n'
        "Today's Shodasha 20L water delivery is successfully delivered$timePart.\n"
        'Jars delivered: $fullsDelivered'
        '$emptiesLine'
        '$cashLine'
        '$senderLine\n'
        'Thank you for choosing Shodasha!';
  }

  static Uri? buildUri({
    required String customerPhone,
    required String message,
  }) {
    final target = normalizeIndianDigits(customerPhone);
    if (target == null) return null;
    return Uri.parse(
      'https://wa.me/$target?text=${Uri.encodeComponent(message)}',
    );
  }
}
