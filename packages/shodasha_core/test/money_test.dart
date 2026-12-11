import 'package:flutter_test/flutter_test.dart';
import 'package:shodasha_core/shodasha_core.dart';

void main() {
  group('money helpers', () {
    test('parseRupeesToPaise parses whole and 2-decimal rupee strings without float drift', () {
      expect(parseRupeesToPaise('28'), 2800);
      expect(parseRupeesToPaise('28.5'), 2850);
      expect(parseRupeesToPaise('28.50'), 2850);
      expect(parseRupeesToPaise('0.05'), 5);
      expect(parseRupeesToPaise('100.00'), 10000);
      expect(parseRupeesToPaise(' 42.25 '), 4225);
      expect(parseRupeesToPaise(''), isNull);
      expect(parseRupeesToPaise('-10'), isNull);
      expect(parseRupeesToPaise('12.345'), isNull);
      expect(parseRupeesToPaise('abc'), isNull);
    });

    test('formatPaiseForInput omits trailing .00 cleanly', () {
      expect(formatPaiseForInput(2800), '28');
      expect(formatPaiseForInput(2850), '28.50');
      expect(formatPaiseForInput(2805), '28.05');
      expect(formatPaiseForInput(-50), '0');
    });

    test('depositDuePaise subtracts exact paise without integer division truncation', () {
      // 2 containers @ Rs 150 = Rs 300 gross, Rs 100 held => Rs 200 due (20000 paise)
      expect(
        depositDuePaise(2, 0, depositPerJarPaise: 15000, depositHeldPaise: 10000),
        20000,
      );
      // 1 empty offsets 1 container -> 15000 gross - 10000 credit = 5000 due
      expect(
        depositDuePaise(2, 1, depositPerJarPaise: 15000, depositHeldPaise: 10000),
        5000,
      );
      // Deposit held >= gross => 0 due
      expect(
        depositDuePaise(1, 0, depositPerJarPaise: 15000, depositHeldPaise: 20000),
        0,
      );
      // Configured zero deposit => 0 due
      expect(
        depositDuePaise(3, 0, depositPerJarPaise: 0, depositHeldPaise: 0),
        0,
      );
    });

    test('capChargePaise computes live missing cap fees', () {
      expect(capChargePaise(0, capChargePerJarPaise: 300), 0);
      expect(capChargePaise(2, capChargePerJarPaise: 300), 600);
      expect(capChargePaise(2, capChargePerJarPaise: 0), 0);
    });

    test('formatInr formats Indian grouping and non-zero paise', () {
      expect(formatInr(2800), '\u20B928');
      expect(formatInr(2850), '\u20B928.50');
      expect(formatInr(1200000), '\u20B912,000');
    });
  });
}
