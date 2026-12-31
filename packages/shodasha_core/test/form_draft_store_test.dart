import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shodasha_core/shodasha_core.dart';

void main() {
  test('FormDraftStore persists form values, strips secrets, and clears cleanly', () async {
    SharedPreferences.setMockInitialValues({});

    await FormDraftStore.write('customer.auth', {
      'name': 'Aarav',
      'phone': '9876543210',
      'password': 'must-never-be-saved',
      'otp': '1234',
      'sign_in_code': '9999',
    });

    final restored = await FormDraftStore.read('customer.auth');
    expect(restored, isNotNull);
    expect(restored!['name'], 'Aarav');
    expect(restored['phone'], '9876543210');
    expect(restored.containsKey('password'), isFalse);
    expect(restored.containsKey('otp'), isFalse);
    expect(restored.containsKey('sign_in_code'), isFalse);

    await FormDraftStore.clear('customer.auth');
    expect(await FormDraftStore.read('customer.auth'), isNull);
  });
}
