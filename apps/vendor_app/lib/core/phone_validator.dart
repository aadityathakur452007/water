/// Strict Indian 10-digit mobile validator (rejects repeating/dummy numbers).
library;

const Set<String> _dummySequences = {
  '9876543210',
  '6789012345',
  '9999900000',
  '9000000000',
  '8000000000',
  '7000000000',
  '6000000000',
};

String? validateIndianMobile(String raw) {
  final digits = raw.replaceAll(RegExp(r'\D'), '');
  if (!RegExp(r'^[6-9]\d{9}$').hasMatch(digits)) {
    return 'Enter a valid 10-digit Indian mobile starting with 6–9';
  }
  if (digits.split('').toSet().length == 1 || _dummySequences.contains(digits)) {
    return 'Enter a real mobile number (repeating or dummy numbers are blocked)';
  }
  return null;
}
