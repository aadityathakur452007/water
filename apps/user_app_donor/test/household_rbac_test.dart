import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shodasha_donor/core/api_client.dart';
import 'package:shodasha_donor/features/addresses/address_screen.dart';
import 'package:shodasha_donor/features/auth/auth_controller.dart';
import 'package:shodasha_donor/features/auth/login_screen.dart';
import 'package:shodasha_donor/features/booking/booking_controller.dart';
import 'package:shodasha_donor/features/home/customer_home_screen.dart';
import 'package:shodasha_donor/features/household/household.dart';
import 'package:shodasha_donor/features/orders/orders_controller.dart';
import 'package:shodasha_donor/features/profile/donor_profile_screen.dart';
import 'package:shodasha_donor/features/profile/profile_controller.dart';
import 'package:shodasha_donor/features/subscriptions/subscription_screen.dart';
import 'package:shodasha_donor/features/wallet/donor_wallet_screen.dart';
import 'package:shodasha_donor/shared/ui/app_banner.dart';
import 'package:shodasha_donor/shared/ui/app_state_view.dart';
import 'package:shodasha_ui/shodasha_ui.dart';

class _StubAuthApi implements AuthApi {
  @override
  Future<AuthSession> login({
    required String phone,
    required String password,
    required String deviceId,
  }) => throw UnimplementedError();

  @override
  Future<AuthSession> register({
    required String name,
    required String email,
    required String phone,
    required String password,
    required String deviceId,
    String? referrerPhone,
  }) => throw UnimplementedError();

  @override
  Future<AuthSession> refresh({required String refreshToken}) =>
      throw UnimplementedError();

  @override
  Future<void> logout(String accessToken) async {}
}

class _FakeHouseholdApi extends ApiClient {
  _FakeHouseholdApi({
    Map<String, dynamic>? initialHousehold,
    this.loadCompleter,
    this.inviteError,
  }) : _household =
           initialHousehold ??
           {
             'household_id': 'hh-1',
             'role': 'head',
             'entity_user_id': 'u-head',
             'head_name': 'Ravi Verma',
             'head_phone_masked': '+91 ••••• 00001',
             'max_total_phones': 5,
             'active_count': 1,
             'pending_count': 0,
             'slots_used': 2,
             'slots_remaining': 3,
             'members': [
               {
                 'id': 'hm-1',
                 'member_user_id': 'u-m1',
                 'name': 'Priya Verma',
                 'phone_masked': '+91 ••••• 11111',
                 'role': 'receiver',
                 'status': 'active',
               },
             ],
             'pending_invite': null,
             'permissions': ['household:manage'],
           },
       super(accessToken: 'test-token');

  Map<String, dynamic> _household;
  Completer<Map<String, dynamic>>? loadCompleter;
  Object? loadError;
  Object? inviteError;

  int walletApiCalls = 0;
  int householdOpenedCount = 0;
  String? removedMemberId;
  String? updatedRole;
  String? acceptedInviteId;
  String? declinedInviteId;
  bool leftHouseholdCalled = false;
  bool inviteOtpStarted = false;
  String? verifiedPhone;
  String? verifiedPassword;

  @override
  Future<Map<String, dynamic>> me() async => {
    'user': {
      'id': 'u-head',
      'name': 'Ravi Verma',
      'phone': '+919900000001',
      'role': 'user',
    },
    'household': _household,
  };

  @override
  Future<List<dynamic>> listAddresses() async => [
    {
      'id': 'addr-1',
      'type': 'home',
      'label': 'Home',
      'lat': 23.2599,
      'lng': 77.4126,
      'formatted': '10 Lake Road, Bhopal',
      'pincode': '462011',
      'serviceable': true,
    },
  ];

  @override
  Future<Map<String, dynamic>> getHousehold() async {
    if (loadCompleter != null) return loadCompleter!.future;
    if (loadError != null) throw loadError!;
    return _household;
  }

  @override
  Future<Map<String, dynamic>> createHouseholdInvite({
    required String phone,
    required String role,
  }) async {
    if (inviteError != null) throw inviteError!;
    final members = List<Map<String, dynamic>>.from(
      (_household['members'] as List? ?? []).map(
        (e) => Map<String, dynamic>.from(e as Map),
      ),
    );
    members.add({
      'id': 'hm-new',
      'name': '',
      'phone_masked': '+91 ••••• 54321',
      'role': role,
      'status': 'pending_invite',
      'invite_expires_at': DateTime.now()
          .add(const Duration(hours: 48))
          .toUtc()
          .toIso8601String(),
    });
    _household = {
      ..._household,
      'pending_count': ((_household['pending_count'] as int?) ?? 0) + 1,
      'slots_used': ((_household['slots_used'] as int?) ?? 1) + 1,
      'slots_remaining': (((_household['slots_remaining'] as int?) ?? 4) - 1)
          .clamp(0, 4),
      'members': members,
    };
    return {'invite': members.last};
  }

  @override
  Future<void> changeHouseholdMemberRole({
    required String memberId,
    required String role,
  }) async {
    updatedRole = role;
  }

  @override
  Future<void> removeHouseholdMember(String memberId) async {
    removedMemberId = memberId;
    final members = List<Map<String, dynamic>>.from(
      (_household['members'] as List? ?? []).map(
        (e) => Map<String, dynamic>.from(e as Map),
      ),
    )..removeWhere((m) => m['id'] == memberId);
    _household = {
      ..._household,
      'members': members,
      'slots_used': 1 + members.length,
      'slots_remaining': (4 - members.length).clamp(0, 4),
    };
  }

  @override
  Future<Map<String, dynamic>> acceptHouseholdInvite(String inviteId) async {
    acceptedInviteId = inviteId;
    _household = {
      ..._household,
      'role': 'manager',
      'entity_user_id': 'u-head',
      'pending_invite': null,
    };
    return {'role': 'manager'};
  }

  @override
  Future<void> declineHouseholdInvite(String inviteId) async {
    declinedInviteId = inviteId;
    _household = {..._household, 'role': 'head', 'pending_invite': null};
  }

  @override
  Future<void> leaveHousehold() async {
    leftHouseholdCalled = true;
  }

  @override
  Future<Map<String, dynamic>> ledgerMe() async {
    walletApiCalls++;
    return {'held': 0, 'deposit_paid': 0, 'deposit_refunded': 0, 'dues': 0};
  }

  @override
  Future<List<dynamic>> listUserPayments({int limit = 50}) async {
    walletApiCalls++;
    return const [];
  }

  @override
  Future<Map<String, dynamic>> orderSummary({int days = 30}) async {
    walletApiCalls++;
    return const {};
  }

  @override
  Future<List<dynamic>> listSubscriptions() async => [
    {
      'id': 'sub-1',
      'address_id': 'addr-1',
      'qty': 2,
      'sku_mix': 'container',
      'schedule_type': 'daily',
      'status': 'active',
    },
  ];

  @override
  Future<Map<String, dynamic>> billingDues() async => {
    'dues': 0,
    'payable_dues': 0,
    'upcoming_order_due': 0,
  };

  @override
  Future<Map<String, dynamic>> householdInviteOtpStart({
    required String phone,
  }) async {
    inviteOtpStarted = true;
    return {'sent_to_masked': '+91••••••43210'};
  }

  @override
  Future<Map<String, dynamic>> householdInviteOtpVerify({
    required String phone,
    required String code,
    required String name,
    required String password,
  }) async {
    verifiedPhone = phone;
    verifiedPassword = password;
    return {
      'access_token': 'acc-1',
      'refresh_token': 'ref-1',
      'expires_at': DateTime.now()
          .add(const Duration(days: 1))
          .toUtc()
          .toIso8601String(),
      'role': 'user',
    };
  }
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets(
    'DonorProfileScreen displays Household & Members card and opens callback',
    (tester) async {
      final api = _FakeHouseholdApi();
      final auth = AuthController(
        api: _StubAuthApi(),
        store: InMemorySessionStore(),
        rawApi: api,
      );
      final profile = ProfileController(api: api);
      final addresses = AddressController(api: api);
      final household = HouseholdController(api: api);
      addTearDown(() {
        auth.dispose();
        profile.dispose();
        addresses.dispose();
        household.dispose();
      });

      await profile.load();
      await household.load();

      var opened = false;
      await tester.pumpWidget(
        MaterialApp(
          theme: buildShodashaTheme(),
          home: DonorProfileScreen(
            auth: auth,
            controller: profile,
            addressController: addresses,
            household: household,
            orderCount: 1,
            onOpenWallet: () {},
            onOpenNotifications: () {},
            onOpenSupport: () {},
            onOpenSubscriptions: () {},
            onOpenHousehold: () => opened = true,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Household & Members'), findsOneWidget);
      expect(find.text('Head · 2 / 5 phones'), findsOneWidget);

      await tester.tap(find.text('Household & Members'));
      await tester.pumpAndSettle();
      expect(opened, isTrue);
    },
  );

  testWidgets(
    'HouseholdScreen renders loading, empty state, cap lock, and showConfirmSheet remove',
    (tester) async {
      final completer = Completer<Map<String, dynamic>>();
      final api = _FakeHouseholdApi(loadCompleter: completer);
      final hh = HouseholdController(api: api);
      addTearDown(hh.dispose);

      unawaited(hh.load());
      await tester.pumpWidget(
        MaterialApp(
          theme: buildShodashaTheme(),
          home: HouseholdScreen(controller: hh),
        ),
      );
      expect(find.byType(AppStateView), findsOneWidget);

      // Empty members state
      completer.complete({
        'household_id': 'hh-1',
        'role': 'head',
        'entity_user_id': 'u-head',
        'max_total_phones': 5,
        'active_count': 0,
        'pending_count': 0,
        'slots_used': 1,
        'slots_remaining': 4,
        'members': const [],
      });
      await tester.pumpAndSettle();
      expect(find.text(householdStrings['emptyTitle']!), findsOneWidget);

      // 5/5 cap lock + member list + confirm removal
      api.loadCompleter = null;
      api._household = {
        'household_id': 'hh-1',
        'role': 'head',
        'entity_user_id': 'u-head',
        'max_total_phones': 5,
        'active_count': 4,
        'pending_count': 0,
        'slots_used': 5,
        'slots_remaining': 0,
        'members': [
          {
            'id': 'hm-1',
            'member_user_id': 'u-1',
            'name': 'Priya Verma',
            'phone_masked': '+91 ••••• 11111',
            'role': 'receiver',
            'status': 'active',
          },
        ],
      };
      await hh.load();
      await tester.pumpAndSettle();

      expect(find.text(householdStrings['capReached']!), findsOneWidget);
      expect(find.text('Priya Verma'), findsOneWidget);

      await tester.tap(find.text('Remove'));
      await tester.pumpAndSettle();
      expect(find.text(householdStrings['removeTitle']!), findsOneWidget);

      await tester.tap(find.text(householdStrings['removeConfirm']!));
      await tester.pumpAndSettle();
      expect(api.removedMemberId, 'hm-1');

      // Offline load failure after prior data displays offline banner
      api.loadError = ApiException(
        code: 'NETWORK',
        message: 'network error',
        statusCode: 0,
      );
      await hh.load();
      await tester.pumpAndSettle();
      expect(find.byType(AppBanner), findsOneWidget);
    },
  );

  testWidgets(
    'AppointMemberSheet handles validation, uniform 409 conflict, 429 timer, and invite send',
    (tester) async {
      final api = _FakeHouseholdApi(
        inviteError: ApiException(
          code: 'HOUSEHOLD_PHONE_CONFLICT',
          message: 'This phone number already exists or cannot be added.',
          statusCode: 409,
        ),
      );
      final hh = HouseholdController(api: api);
      addTearDown(hh.dispose);
      await hh.load();

      await tester.pumpWidget(
        MaterialApp(
          theme: buildShodashaTheme(),
          home: Scaffold(
            body: Builder(
              builder: (ctx) => Center(
                child: ElevatedButton(
                  onPressed: () => showAppointMemberSheet(ctx, controller: hh),
                  child: const Text('Open'),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();

      // Invalid short phone -> inline validation
      await tester.enterText(find.byType(TextField).first, '12345');
      await tester.tap(find.text(householdStrings['sendInvite']!));
      await tester.pumpAndSettle();
      expect(find.text(householdStrings['phoneError']!), findsOneWidget);

      // Uniform 409 conflict error stays inside sheet
      await tester.enterText(find.byType(TextField).first, '9876543210');
      await tester.tap(find.text(householdStrings['sendInvite']!));
      await tester.pumpAndSettle();
      expect(
        find.text('This phone number already exists or cannot be added.'),
        findsOneWidget,
      );

      // 429 rate-limited retry countdown
      api.inviteError = ApiException(
        code: 'RATE_LIMITED',
        message: 'Too many invites today.',
        statusCode: 429,
        retryAfterSeconds: 30,
      );
      await tester.tap(find.text(householdStrings['sendInvite']!));
      await tester.pumpAndSettle();
      expect(find.text('Wait 30s'), findsOneWidget);

      // Clean success closes sheet once timer finishes
      api.inviteError = null;
      await tester.pump(const Duration(seconds: 31));
      await tester.pumpAndSettle();
      await tester.tap(find.text(householdStrings['sendInvite']!));
      await tester.pumpAndSettle();
      expect(find.text(householdStrings['appointTitle']!), findsNothing);
    },
  );

  testWidgets(
    'HouseholdInviteBanner accept/decline and member Leave Household work with confirmation',
    (tester) async {
      final api = _FakeHouseholdApi(
        initialHousehold: {
          'household_id': null,
          'role': 'pending_invite',
          'entity_user_id': 'u-invitee',
          'pending_invite': {
            'id': 'inv-1',
            'household_id': 'hh-1',
            'head_name': 'Ravi Verma',
            'head_phone_masked': '+91 ••••• 00001',
            'role': 'manager',
            'expires_at': DateTime.now()
                .add(const Duration(hours: 24))
                .toUtc()
                .toIso8601String(),
          },
          'members': const [],
        },
      );
      final hh = HouseholdController(api: api);
      addTearDown(hh.dispose);
      await hh.load();

      var signedOut = false;
      await tester.pumpWidget(
        MaterialApp(
          theme: buildShodashaTheme(),
          home: HouseholdScreen(
            controller: hh,
            onSignedOutAfterLeave: () async => signedOut = true,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(HouseholdInviteBanner), findsOneWidget);
      expect(find.textContaining('Ravi Verma'), findsWidgets);

      await tester.tap(find.text(householdStrings['acceptInvite']!));
      await tester.pumpAndSettle();
      // Let the floating confirmation toast dismiss before tapping Leave household.
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
      expect(api.acceptedInviteId, 'inv-1');
      expect(hh.state.role, HouseholdRole.manager);

      await tester.ensureVisible(find.text(householdStrings['leaveConfirm']!));
      await tester.tap(find.text(householdStrings['leaveConfirm']!));
      await tester.pumpAndSettle();
      expect(find.text(householdStrings['leaveTitle']!), findsOneWidget);

      final modalConfirm = find.descendant(
        of: find.byType(AppSheet),
        matching: find.text(householdStrings['leaveConfirm']!),
      );
      await tester.ensureVisible(modalConfirm);
      await tester.tap(modalConfirm);
      await tester.pumpAndSettle();
      expect(api.leftHouseholdCalled, isTrue);
      expect(signedOut, isTrue);
    },
  );

  testWidgets(
    'Wallet, Plans, and Address screens show CapabilityLockedBanner without firing Head-only requests',
    (tester) async {
      final api = _FakeHouseholdApi(
        initialHousehold: {
          'household_id': 'hh-1',
          'role': 'receiver',
          'entity_user_id': 'u-head',
          'head_name': 'Ravi Verma',
          'members': const [],
        },
      );
      final hh = HouseholdController(api: api);
      final addrCtrl = AddressController(api: api);
      addTearDown(() {
        hh.dispose();
        addrCtrl.dispose();
      });
      await hh.load();

      // Wallet screen blocks API calls and shows capability lock banner
      await tester.pumpWidget(
        MaterialApp(
          theme: buildShodashaTheme(),
          home: DonorWalletScreen(
            api: api,
            household: hh,
            onOpenSubscriptions: () {},
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text(householdStrings['walletLocked']!), findsOneWidget);
      expect(api.walletApiCalls, 0);

      // Subscription screen shows plansLocked banner for receiver
      await tester.pumpWidget(
        MaterialApp(
          theme: buildShodashaTheme(),
          home: SubscriptionScreen(api: api, household: hh),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text(householdStrings['plansLocked']!), findsOneWidget);
      expect(find.text('Build a plan'), findsNothing);

      // Address screen in read-only mode displays addressesLocked banner
      await addrCtrl.load();
      await tester.pumpWidget(
        MaterialApp(
          theme: buildShodashaTheme(),
          home: AddressScreen(controller: addrCtrl, readOnly: true),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text(householdStrings['addressesLocked']!), findsOneWidget);
    },
  );

  testWidgets(
    'DonorLoginScreen inviteOtp mode sends OTP and submits mandatory password',
    (tester) async {
      tester.view.physicalSize = const Size(390, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final api = _FakeHouseholdApi();
      final auth = AuthController(
        api: _StubAuthApi(),
        store: InMemorySessionStore(),
        rawApi: api,
      );
      addTearDown(auth.dispose);

      await tester.pumpWidget(
        MaterialApp(
          theme: buildShodashaTheme(),
          home: DonorLoginScreen(
            controller: auth,
            initialMode: AuthMode.inviteOtp,
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.enterText(find.byType(TextField).first, '9876543210');
      await tester.tap(find.text('Send OTP'));
      await tester.pumpAndSettle();
      expect(api.inviteOtpStarted, isTrue);

      // Target Name, OTP, and Password fields by hintText.
      Finder byHint(String hint) => find.byWidgetPredicate(
        (w) => w is TextField && w.decoration?.hintText == hint,
      );
      await tester.enterText(byHint(authStrings['nameHint']!), 'Priya Verma');
      await tester.enterText(byHint('123456'), '123456');
      await tester.enterText(
        byHint(authStrings['passwordHint']!),
        'PriyaPass1!',
      );

      final verifyBtn = find.text('Verify & Continue');
      await tester.ensureVisible(verifyBtn);
      await tester.tap(verifyBtn);
      await tester.pumpAndSettle();

      expect(api.verifiedPhone, '+919876543210');
      expect(api.verifiedPassword, 'PriyaPass1!');
    },
  );

  testWidgets(
    'DonorHomeTab lets family receiver confirm stale delivery simply without cash prompt or cancel option',
    (tester) async {
      tester.view.physicalSize = const Size(390, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final api = _FakeHouseholdApi(
        initialHousehold: {
          'household_id': 'hh-1',
          'role': 'receiver',
          'entity_user_id': 'u-head',
          'max_total_phones': 5,
          'active_count': 1,
          'pending_count': 0,
          'slots_used': 2,
          'slots_remaining': 3,
          'members': const [],
        },
      );
      final hh = HouseholdController(api: api);
      addTearDown(hh.dispose);
      await hh.load();

      final yesterday = DateTime.now().subtract(const Duration(days: 2));
      final repo = StubOrdersRepository([
        Order(
          id: 'ord-stale-recv-1',
          state: OrderState.assigned,
          windowStart: yesterday,
          windowEnd: yesterday.add(const Duration(minutes: 30)),
          paymentMode: 'cod',
          paymentStatus: 'unpaid',
          itemSummary: '2 × 20L Container',
          containerQty: 2,
          totalPaise: 0,
          createdAt: yesterday,
        ),
      ]);
      final orders = OrdersController(repo: repo);
      addTearDown(orders.dispose);
      await orders.load();

      final booking = BookingController(
        initialRates: const CatalogRates(
          containerPaise: 3000,
          depositPaise: 0,
          capPaise: 300,
        ),
      );
      final addresses = AddressController(api: api);
      addTearDown(booking.dispose);
      addTearDown(addresses.dispose);

      await tester.pumpWidget(
        MaterialApp(
          theme: buildShodashaTheme(),
          home: Scaffold(
            body: DonorHomeTab(
              api: api,
              booking: booking,
              addresses: addresses,
              orders: orders,
              household: hh,
              onInstantOrder: () {},
              onSubscribe: () {},
              onOpenAddresses: () {},
              onOpenNotifications: () {},
              onOpenProfile: () {},
              onOpenSupport: () {},
              onOpenCart: () {},
              onOrderProduct: ({required int container}) {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Receiver sees "No, not yet" -> Cancel Order is hidden, friendly guidance shown
      await tester.tap(find.text('No, not yet'));
      await tester.pumpAndSettle();
      expect(find.text('Deliver Today Morning'), findsOneWidget);
      expect(find.text('Cancel Order'), findsNothing);
      expect(
        find.text('Need to cancel? Ask your household Head or Manager.'),
        findsOneWidget,
      );
      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();

      // Receiver taps "Yes, received" -> confirms directly without Doorstep Payment (COD) sheet
      await tester.tap(find.text('Yes, received'));
      await tester.pumpAndSettle();
      expect(find.text('Doorstep Payment (COD)'), findsNothing);
      expect(orders.allOrders.first.state, OrderState.delivered);
      expect(orders.allOrders.first.paymentStatus, 'unpaid');
    },
  );
}
