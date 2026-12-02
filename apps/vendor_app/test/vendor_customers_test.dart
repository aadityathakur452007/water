import 'package:flutter_test/flutter_test.dart';
import 'package:vendor_app/core/phone_validator.dart';
import 'package:vendor_app/features/customers/customers_controller.dart';

void main() {
  group('Indian mobile strict validation', () {
    test('rejects repeating and dummy numbers', () {
      expect(validateIndianMobile('9999999999'), isNotNull);
      expect(validateIndianMobile('8888888888'), isNotNull);
      expect(validateIndianMobile('9876543210'), isNotNull);
      expect(validateIndianMobile('5123456789'), isNotNull);
      expect(validateIndianMobile('9826012345'), isNull);
    });
  });

  group('VendorCustomer model', () {
    test('parses custom rates, held jars, and dues', () {
      final c = VendorCustomer.fromJson({
        'customer_id': 'u1',
        'customer_name': 'Rajesh Sharma',
        'customer_phone': '+919826012345',
        'held': 2,
        'dues': 14000,
        'refill_paise': 2500,
        'container_paise': 3200,
        'has_custom_rate': true,
        'stops': [],
      });
      expect(c.refillPaise, 2500);
      expect(c.containerPaise, 3200);
      expect(c.hasCustomRate, isTrue);
      expect(c.held, 2);
      expect(c.duesPaise, 14000);
    });
  });
}
