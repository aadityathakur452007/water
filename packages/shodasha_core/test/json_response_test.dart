import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:shodasha_core/shodasha_core.dart';

void main() {
  group('decodeJsonResponseBody', () {
    test('decodes valid JSON objects and lists', () {
      final obj = decodeJsonResponseBody(
        utf8.encode('{"ok":true,"count":2}'),
        contentType: 'application/json',
      );
      expect(obj, {'ok': true, 'count': 2});

      final arr = decodeJsonResponseBody(
        utf8.encode('[1,2,3]'),
        contentType: 'application/json; charset=utf-8',
      );
      expect(arr, [1, 2, 3]);
    });

    test('returns null on empty body', () {
      expect(decodeJsonResponseBody(const []), isNull);
      expect(decodeJsonResponseBody(utf8.encode('   ')), isNull);
    });

    test('maps hotel Wi-Fi captive-portal HTML 200 OK to NETWORK ApiException', () {
      expect(
        () => decodeJsonResponseBody(
          utf8.encode('<!doctype html><html><body>Hotel Wi-Fi Login</body></html>'),
          contentType: 'text/html; charset=utf-8',
        ),
        throwsA(
          isA<ApiException>()
              .having((e) => e.code, 'code', 'NETWORK')
              .having((e) => e.statusCode, 'statusCode', 0),
        ),
      );
    });

    test('maps malformed non-JSON 2xx body to NETWORK ApiException', () {
      expect(
        () => decodeJsonResponseBody(
          utf8.encode('<html>proxy error'),
          contentType: 'application/json',
        ),
        throwsA(
          isA<ApiException>().having((e) => e.isOffline, 'isOffline', isTrue),
        ),
      );
    });
  });
}
