import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shodasha_donor/core/donor_locale.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    DonorLocaleController.instance.resetForTest('en');
  });

  test('DonorLocaleController toggles en/hi and keeps Latin digits', () async {
    final c = DonorLocaleController.instance;
    expect(c.isHindi, isFalse);
    expect(dtr('₹30 / जार', '₹30 / jar'), '₹30 / jar');

    await c.setLanguage('hi');
    expect(c.isHindi, isTrue);
    final label = dtr('₹30 / जार', '₹30 / jar');
    expect(label, '₹30 / जार');
    expect(RegExp(r'[0-9]').hasMatch(label), isTrue); // Latin digits invariant

    c.resetForTest('en');
    await c.init();
    expect(c.isHindi, isTrue);
  });
}
