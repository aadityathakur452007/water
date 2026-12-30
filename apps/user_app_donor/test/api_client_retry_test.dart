import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shodasha_donor/core/api_client.dart';

http.Response _json(Object body, [int status = 200]) => http.Response(
  jsonEncode(body),
  status,
  headers: const {'content-type': 'application/json'},
);

http.Response _error(int status, String code) => _json({
  'error': {'code': code, 'message': 'failed'},
}, status);

ApiClient _api(http.Client client, {String? Function()? tokenGetter}) =>
    ApiClient(
      client: client,
      baseUrl: 'http://127.0.0.1/v1',
      accessTokenGetter: tokenGetter,
    );

void main() {
  group('first-call cold-start retries', () {
    test(
      'createQuote retries a 503 once and carries the bearer token',
      () async {
        var calls = 0;
        final authHeaders = <String?>[];
        final api = _api(
          MockClient((request) async {
            calls += 1;
            authHeaders.add(request.headers['Authorization']);
            return calls == 1
                ? _error(503, 'SERVER')
                : _json({
                    'total': 2800,
                    'quote_hash': 'h',
                    'rate_version': 'v1',
                  });
          }),
          tokenGetter: () => 'tok-a',
        );

        final quote = await api.createQuote(
          items: const [
            {'sku': 'refill', 'qty': 1},
          ],
          empties: 0,
          addressId: 'addr-1',
          windowStart: '2026-12-19T08:00:00Z',
        );

        expect(calls, 2);
        expect(quote['total'], 2800);
        expect(authHeaders, ['Bearer tok-a', 'Bearer tok-a']);
      },
    );

    test('subscriptionEstimate retries a 503 once', () async {
      var calls = 0;
      final api = _api(
        MockClient((request) async {
          calls += 1;
          return calls == 1 ? _error(503, 'SERVER') : _json({'total': 5600});
        }),
        tokenGetter: () => 'tok-a',
      );

      final est = await api.subscriptionEstimate(qty: 2, skuMix: 'refill');

      expect(calls, 2);
      expect(est['total'], 5600);
    });

    test('createOrder replays the same Idempotency-Key after a 503', () async {
      var calls = 0;
      final keys = <String?>[];
      final api = _api(
        MockClient((request) async {
          calls += 1;
          keys.add(request.headers['Idempotency-Key']);
          return calls == 1
              ? _error(503, 'SERVER')
              : _json({'id': 'ord-1'}, 201);
        }),
        tokenGetter: () => 'tok-a',
      );

      final order = await api.createOrder(
        items: const [
          {'sku': 'refill', 'qty': 1},
        ],
        empties: 0,
        addressId: 'addr-1',
        windowStart: '2026-12-19T08:00:00Z',
        quoteHash: 'h',
        quoteTotal: 2800,
        quoteRateVersion: 'v1',
        quoteExpiresAt: '2026-12-19T08:15:00Z',
        paymentMode: 'cod',
        idempotencyKey: 'idem-123',
      );

      expect(calls, 2);
      expect(order['id'], 'ord-1');
      expect(keys, ['idem-123', 'idem-123']);
    });

    test('catalog with a token is authed and retries a cold 503', () async {
      var calls = 0;
      final authHeaders = <String?>[];
      final api = _api(
        MockClient((request) async {
          calls += 1;
          authHeaders.add(request.headers['Authorization']);
          return calls == 1 ? _error(503, 'SERVER') : _json({'version': 'v1'});
        }),
        tokenGetter: () => 'tok-a',
      );

      final catalog = await api.catalog();

      expect(calls, 2);
      expect(catalog['version'], 'v1');
      expect(authHeaders, ['Bearer tok-a', 'Bearer tok-a']);
    });

    test('catalog without a token stays anonymous', () async {
      final authHeaders = <String?>[];
      final api = _api(
        MockClient((request) async {
          authHeaders.add(request.headers['Authorization']);
          return _json({'version': 'v1'});
        }),
      );

      await api.catalog();

      expect(authHeaders, [null]);
    });
  });

  group('authed catalog cache isolation', () {
    test('token B never serves token A cached rates', () async {
      var calls = 0;
      var token = 'tok-a';
      final api = _api(
        MockClient((request) async {
          calls += 1;
          return _json({'version': request.headers['Authorization']});
        }),
        tokenGetter: () => token,
      );

      expect((await api.catalog())['version'], 'Bearer tok-a');
      token = 'tok-b';
      expect((await api.catalog())['version'], 'Bearer tok-b');
      expect(calls, 2);

      // Switching back hits token A's scoped entry without a new request.
      token = 'tok-a';
      expect((await api.catalog())['version'], 'Bearer tok-a');
      expect(calls, 2);
    });
  });

  group('resume offline protection', () {
    test('catalogFresh retries transient socket failure without marking offline', () async {
      var calls = 0;
      final api = _api(
        MockClient((request) async {
          calls += 1;
          if (calls == 2) throw http.ClientException('stale socket');
          return _json({'version': 'v$calls'});
        }),
        tokenGetter: () => 'tok-a',
      );

      await api.catalogFresh();
      await api.catalogFresh();
      expect(calls, 3);
      expect(api.offline.value, isFalse);
    });

    test('setAppBackground suppresses offline banner on backgrounded socket abort', () async {
      final api = _api(
        MockClient((request) async {
          throw http.ClientException('background abort');
        }),
      );
      api.setAppBackground(true);
      await expectLater(api.send('GET', '/orders', maxAttempts: 1), throwsA(isA<ApiException>()));
      expect(api.offline.value, isFalse);

      api.setAppBackground(false);
      await expectLater(api.send('GET', '/orders', maxAttempts: 1), throwsA(isA<ApiException>()));
      expect(api.offline.value, isTrue);
    });
  });
}
