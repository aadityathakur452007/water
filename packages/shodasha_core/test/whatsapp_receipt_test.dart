import 'package:flutter_test/flutter_test.dart';
import 'package:shodasha_core/shodasha_core.dart';

void main() {
  group('WhatsAppReceipt', () {
    test('normalizes valid 10, 11(0+), and 12(91+) digit Indian numbers', () {
      expect(WhatsAppReceipt.normalizeIndianDigits('9876543210'), '919876543210');
      expect(WhatsAppReceipt.normalizeIndianDigits('09876543210'), '919876543210');
      expect(WhatsAppReceipt.normalizeIndianDigits('+91 98765-43210'), '919876543210');
      expect(WhatsAppReceipt.normalizeIndianDigits('12345'), isNull);
    });

    test('builds confirmation message with sender phone and delivery time', () {
      final msg = WhatsAppReceipt.buildDeliveryMessage(
        customerName: 'Asha Devi',
        fullsDelivered: 2,
        emptiesReturned: 1,
        cashCollectedPaise: 14000,
        senderRoleLabel: 'Rider',
        senderName: 'Ramesh',
        senderPhone: '9826012345',
        deliveredTimeLabel: '8:45 AM',
      );
      expect(msg, contains('Asha Devi'));
      expect(msg, contains('8:45 AM'));
      expect(msg, contains('Jars delivered: 2'));
      expect(msg, contains('Cash collected: ₹140'));
      expect(msg, contains('Rider: Ramesh (+91 98260 12345)'));

      final uri = WhatsAppReceipt.buildUri(
        customerPhone: '9911223344',
        message: msg,
      );
      expect(uri, isNotNull);
      expect(uri!.scheme, 'https');
      expect(uri.host, 'wa.me');
      expect(uri.path, '/919911223344');
      expect(uri.queryParameters['text'], msg);
    });
  });
}
