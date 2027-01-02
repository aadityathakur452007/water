// Checkout sheet: Address → Schedule (recurring) → Payment.
//
// Money law: the amount shown and sent to the gateway is always the
// server-issued quote (once) or the server first-cycle estimate (recurring).
// There is no client-side payable math and no client-minted UPI link.
//
// UPI: real Razorpay refs open the gateway; FAKE-*/server links open the
// server-issued `upi://` link. After the intent we poll GET /orders/{id}
// at most 5× every 2s for `payment_status == 'paid_upi'`. Unconfirmed →
// honest retry + COD fallback (COD is gated by the contract cap).
//
// Holds contract tunables: COD cap Rs 2,000, hold-block 3, quote TTL 15m.

import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/api_client.dart';

import 'package:shodasha_ui/shodasha_ui.dart';
import 'package:shodasha_core/shodasha_core.dart' hide newIdempotencyKey;

import '../../shared/audio/confirm_sound.dart';
import '../addresses/address_screen.dart';
import 'booking_controller.dart';
import 'checkout_service.dart';

part 'booking_sheet_widgets.dart';

/// Opens checkout. [address] may be null → step 1 asks for one.
///
/// [onDone] is called with the server-confirmed result while the sheet is
/// still open; the caller closes the sheet and shows its confirmation.
Future<void> showCheckoutSheet(
  BuildContext context, {
  required BookingController controller,
  required ApiClient api,
  String razorpayKeyId = '',
  required AddressEntry? address,
  required VoidCallback onChangeAddress,
  required ValueChanged<CheckoutResult> onDone,
  VoidCallback? onSignIn,
}) {
  controller.refreshIdempotencyKey();
  return showAppSheet<void>(
    context: context,
    // Checkout is an explicit task; a stray swipe must never drop the
    // payment poller. Back/barrier are still guarded while paying (P2-3).
    enableDrag: false,
    initialLarge: true,
    builder: (_) => _CheckoutSheet(
      controller: controller,
      api: api,
      address: address,
      onChangeAddress: onChangeAddress,
      onDone: onDone,
      onSignIn: onSignIn,
    ),
  );
}

class _Slot {
  const _Slot({required this.start, required this.end});

  final String start;
  final String end;
}

enum _Phase { form, paying, error }

/// What the error phase may honestly offer. Once an order/subscription
/// exists, create is NEVER re-posted — only the payment step is retried
/// (same idempotency key → server replays the same row).
enum _Recovery {
  none,
  retry, // nothing created — safe to retry create with the same key
  created, // row exists — retry payment / open Orders
  unconfirmed, // payment sent, webhook silent — re-check / open Orders
  checkOnly, // response unusable — review Orders/Subscriptions first
}

const Map<DeliveryType, String> _deliveryLabels = {
  DeliveryType.once: 'One-time',
  DeliveryType.daily: 'Daily plan',
  DeliveryType.alternate: 'Alternate days',
};

const Map<DeliveryType, IconData> _deliveryIcons = {
  DeliveryType.once: Icons.bolt_outlined,
  DeliveryType.daily: Icons.repeat,
  DeliveryType.alternate: Icons.event_repeat_outlined,
};

class _CheckoutSheet extends StatefulWidget {
  const _CheckoutSheet({
    required this.controller,
    required this.api,
    required this.address,
    required this.onChangeAddress,
    required this.onDone,
    this.onSignIn,
  });

  final BookingController controller;
  final ApiClient api;
  final AddressEntry? address;
  final VoidCallback onChangeAddress;
  final ValueChanged<CheckoutResult> onDone;
  final VoidCallback? onSignIn;

  @override
  State<_CheckoutSheet> createState() => _CheckoutSheetState();
}

class _CheckoutSheetState extends State<_CheckoutSheet> {
  int _step = 0;
  _Phase _phase = _Phase.form;
  String _error = '';
  bool _needsSignIn = false;
  bool _orderSuccess = false;

  bool _loadingSlots = false;
  bool _slotsFailed = false;
  bool _unserviceable = false;
  List<_Slot> _slots = const [];
  int _slotIdx = 0;
  String _slotDate = '';

  /// Server quote for a one-time order (verbatim from POST /quotes).
  Map<String, dynamic>? _quote;
  bool _quoteLoading = false;
  String _quoteError = '';
  Timer? _quoteDebounce;
  int _quoteSeq = 0;

  /// Server first-cycle total for a recurring checkout.
  int? _subTotal;
  String _estScheduleType = '';
  int _estQty = 0;
  bool _estimateLoading = false;
  String _estimateError = '';
  int _estSeq = 0;

  bool _advancing = false;

  /// The created order/subscription. Set as soon as the server confirms it;
  /// the recovery flow never re-posts create while this is non-null.
  CheckoutResult? _placed;
  _Recovery _recovery = _Recovery.none;

  /// Payment is in flight: back/barrier must confirm before leaving.
  bool _allowPop = false;
  bool _confirmingLeave = false;
  bool _agreedToDamage = false;
  bool _alreadyAcceptedDamage = false;
  static const _damagePrefKey = 'shodasha.damage_agreement_v1';

  final TextEditingController _duesPayCtrl = TextEditingController();
  bool _duesPayBusy = false;
  String? _duesPayError;
  String? _duesPayCode;
  int _duesPayRequestedPaise = 0;
  String _duesPickupIdemKey = newIdempotencyKey();

  BookingController get c => widget.controller;
  bool get _isOnce => c.deliveryType == DeliveryType.once;
  bool get _paying => _phase == _Phase.paying;

  int get _payStepIdx => _isOnce ? 1 : 2;
  List<String> get _titles => _isOnce
      ? const ['Address', 'Payment']
      : const ['Address', 'Schedule', 'Payment'];

  @override
  void initState() {
    super.initState();
    c.addListener(_onChange);
    _loadDamageAcceptance();
    if (c.duesPaise > 0) {
      _duesPayCtrl.text = '${c.duesPaise ~/ 100}';
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      c.paymentMode = PaymentMode.cod;
      if (!widget.api.hasToken) return;
      widget.api
          .dailyAllowance(addressId: widget.address?.id)
          .then((res) {
            if (mounted) c.applyAllowance(res);
          })
          .catchError((_) {});
      widget.api
          .me()
          .then((res) {
            if (!mounted) return;
            final u = res['user'] is Map ? res['user'] as Map : res;
            final val = u['require_delivery_otp'];
            if (val is bool) c.setRequireOtp(val);
          })
          .catchError((_) {});
      if (_isOnce) {
        _loadSlots();
      } else {
        _fetchEstimate();
      }
    });
  }

  @override
  void dispose() {
    _quoteDebounce?.cancel();
    _duesPayCtrl.dispose();
    c.removeListener(_onChange);
    super.dispose();
  }

  Future<void> _submitDuesPickupInCheckout(int maxDuesPaise) async {
    if (_duesPayBusy) return;
    final rawRs = int.tryParse(_duesPayCtrl.text.trim()) ?? 0;
    final reqPaise = rawRs * 100;
    if (reqPaise <= 0 || reqPaise > maxDuesPaise) {
      setState(() {
        _duesPayError =
            'Enter a cash amount between Rs 1 and Rs ${maxDuesPaise ~/ 100}.';
      });
      return;
    }
    setState(() {
      _duesPayBusy = true;
      _duesPayError = null;
    });
    try {
      final res = await widget.api.requestDuesCashPickup(
        amountPaise: reqPaise,
        note: 'Clear dues before COD order',
        idempotencyKey: _duesPickupIdemKey,
      );
      _duesPickupIdemKey = newIdempotencyKey();
      final req = (res['request'] as Map?)?.cast<String, dynamic>() ?? res;
      if (!mounted) return;
      setState(() {
        _duesPayBusy = false;
        _duesPayRequestedPaise =
            (req['requested_amount_paise'] as num?)?.toInt() ?? reqPaise;
        _duesPayCode = (req['verification_code'] ?? '').toString();
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _duesPayBusy = false;
        _duesPayError = friendlyErrorText(
          e,
          fallback: 'Could not notify vendor & rider. Try again.',
        );
      });
    }
  }

  Future<void> _refreshLedgerInCheckout() async {
    if (_duesPayBusy) return;
    setState(() => _duesPayBusy = true);
    try {
      final led = await widget.api.ledgerMe();
      if (!mounted) return;
      c.applyLedger(
        dues: (led['dues'] as num?)?.toInt() ?? 0,
        held: (led['held'] as num?)?.toInt() ?? 0,
        depositPaid:
            (led['wallet_held'] as num?)?.toInt() ??
            (led['deposit_paid'] as num?)?.toInt() ??
            0,
      );
      setState(() {
        _duesPayBusy = false;
        _duesPayError = null;
        if (c.duesPaise <= kCodCapPaise) _duesPayCode = null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _duesPayBusy = false;
        _duesPayError = friendlyErrorText(
          e,
          fallback: 'Could not refresh dues. Check connection.',
        );
      });
    }
  }

  void _onChange() {
    if (mounted) setState(() {});
  }

  Future<void> _loadSlots() async {
    final addr = widget.address;
    if (addr == null || !_isOnce) return;
    setState(() {
      _loadingSlots = true;
      _slotsFailed = false;
      _unserviceable = false;
    });
    try {
      final day = nextServiceableDay(DateTime.now());
      final date = ApiClient.dateOnly(day);
      final res = await widget.api.windows(date: date, pincode: addr.pincode);
      if (!mounted) return;
      final raw = (res['windows'] as List?) ?? const [];
      setState(() {
        _slots = raw
            .whereType<Map>()
            .map(
              (w) => _Slot(
                start: (w['start'] ?? '') as String,
                end: (w['end'] ?? '') as String,
              ),
            )
            .where((s) => s.start.isNotEmpty)
            .toList();
        _slotDate = (res['date'] as String?) ?? date;
        _unserviceable = (res['serviceable'] as bool?) == false;
        _slotIdx = 0;
        _slotsFailed = false;
        _loadingSlots = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _slots = const [];
        _slotsFailed = true;
        _loadingSlots = false;
      });
    }
  }

  /// Valid window_start from the selected server slot. Empty until the real
  /// windows load — the client never fabricates an 08:00 promise.
  String get _windowStart {
    if (_slots.isEmpty) return '';
    final idx = _slotIdx.clamp(0, _slots.length - 1);
    return '${_slotDate}T${_slots[idx].start}:00';
  }

  String get _windowLabel {
    if (_isOnce) {
      if (_slots.isEmpty) return 'Delivery window not selected';
      return '${_slotDateLabel(_slotDate)} • Morning (7 AM – 12 PM)';
    }
    return _deliveryLabels[c.deliveryType] ?? 'Recurring';
  }

  String get _recurrence => '';

  bool get _stepValid {
    if (_step == 0) return widget.address != null;
    if (_step == _payStepIdx) return true;
    return true;
  }

  Future<void> _fetchEstimate() async {
    if (_isOnce) return;
    final seq = ++_estSeq;
    final targetQty = c.totalJars;
    final targetSchedule = scheduleTypeOf(c.deliveryType);
    setState(() {
      _subTotal = null;
      _estimateLoading = true;
      _estimateError = '';
    });
    try {
      final res = await widget.api.subscriptionEstimate(
        qty: targetQty,
        skuMix: skuMixOf(),
        scheduleType: targetSchedule,
      );
      if (!mounted || seq != _estSeq) return;
      final estimate = res['first_cycle_estimate'];
      final total =
          (res['total'] as num?)?.toInt() ??
          (estimate is Map ? (estimate['total'] as num?)?.toInt() : null);
      setState(() {
        _subTotal = total;
        _estQty = targetQty;
        _estScheduleType = targetSchedule;
        _estimateError = total == null
            ? 'Could not load subscription estimate. Please retry.'
            : '';
        _estimateLoading = false;
      });
    } catch (_) {
      if (!mounted || seq != _estSeq) return;
      setState(() {
        _subTotal = null;
        _estimateLoading = false;
        _estimateError =
            'Could not fetch the first-cycle amount. Please retry.';
      });
    }
  }

  Future<void> _loadQuote({bool keepOptimistic = false}) async {
    final addr = widget.address;
    if (!_isOnce || addr == null) return;
    if (_windowStart.isEmpty) {
      setState(() {
        _quote = null;
        _quoteLoading = false;
        _quoteError = _loadingSlots
            ? 'Loading delivery windows…'
            : _slotsFailed
            ? 'Delivery slots unavailable. Tap to retry.'
            : 'Choose a delivery window before paying.';
      });
      return;
    }
    final seq = ++_quoteSeq;
    setState(() {
      if (!keepOptimistic) _quote = null;
      _quoteLoading = true;
      _quoteError = '';
    });
    try {
      final quote = await fetchServerQuote(
        api: widget.api,
        controller: c,
        addressId: addr.id,
        windowStart: _windowStart,
      );
      if (!mounted || seq != _quoteSeq) return;
      setState(() {
        _quote = quote;
        _quoteLoading = false;
      });
    } on ApiException catch (e) {
      if (!mounted || seq != _quoteSeq) return;
      setState(() {
        _quote = null;
        _quoteLoading = false;
        _quoteError = checkoutErrorFor(e);
      });
    } on ServerDataException catch (e) {
      if (!mounted || seq != _quoteSeq) return;
      setState(() {
        _quote = null;
        _quoteLoading = false;
        _quoteError = e.message;
      });
    } catch (_) {
      if (!mounted || seq != _quoteSeq) return;
      setState(() {
        _quote = null;
        _quoteLoading = false;
        _quoteError = 'Could not fetch the live price. Please retry.';
      });
    }
  }

  void _next() {
    if (_advancing || !_stepValid || _step >= _payStepIdx) return;
    _advancing = true;
    if (_step == 0 && _isOnce && !_loadingSlots && _slotsFailed) {
      _loadSlots();
    }
    setState(() => _step++);
    if (_step == _payStepIdx) {
      if (_isOnce) {
        if (_quote == null || c.currentHash != c.frozenHash) _loadQuote();
      } else if (_subTotal == null ||
          _estQty != c.totalJars ||
          _estScheduleType != scheduleTypeOf(c.deliveryType)) {
        _fetchEstimate();
      }
    }
    // Release the guard after this frame so one tap can only advance once.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _advancing = false;
    });
  }

  void _back() {
    if (_step > 0) setState(() => _step--);
  }

  bool _canPay(bool busy) {
    if (busy || widget.address == null || !_stepValid) return false;
    // Once the server has minted a row, this sheet must never create another.
    if (_placed != null) return false;
    // >3 jars with the customer blocks every new order, not just COD.
    if (c.holdBlocked) return false;
    if (!_agreedToDamage) return false;
    if (_isOnce) {
      if (_quote == null ||
          _quoteLoading ||
          c.serverTotalPaise == null ||
          c.currentHash != c.frozenHash ||
          _quoteError.isNotEmpty ||
          _loadingSlots ||
          _slots.isEmpty ||
          _windowStart.isEmpty ||
          _slotsFailed ||
          _unserviceable) {
        return false;
      }
      if (c.paymentMode == PaymentMode.cod && !c.codAllowed) return false;
      return true;
    }
    return !_estimateLoading &&
        _subTotal != null &&
        _estQty == c.totalJars &&
        _estScheduleType == scheduleTypeOf(c.deliveryType) &&
        _estimateError.isEmpty;
  }

  Future<void> _pay() async {
    final addr = widget.address;
    if (addr == null || !_stepValid) return;
    // A placed row is only ever paid through _recoverPayment/_switchToCod.
    if (_placed != null) return;
    if (_quoteDebounce?.isActive == true ||
        (_isOnce && c.currentHash != c.frozenHash)) {
      _quoteDebounce?.cancel();
      await _loadQuote();
      if (!mounted) return;
    }
    if (!_canPay(_phase == _Phase.paying)) return;
    _saveDamageAcceptance();
    setState(() {
      _phase = _Phase.paying;
      _error = '';
      _needsSignIn = false;
      _recovery = _Recovery.none;
    });

    // Address identity: the id the sheet opened with must still exist.
    // Fetch failures pass through — the server revalidates at create.
    try {
      final listed = await widget.api.listAddresses();
      if (!addressStillListed(listed, addr.id)) {
        if (!mounted) return;
        setState(() {
          _phase = _Phase.error;
          _recovery = _Recovery.retry;
          _error = 'This address changed. Go back and choose it again.';
        });
        return;
      }
    } catch (_) {
      // Offline never blocks checkout; the server is the enforcer.
    }

    try {
      final result = await placeCheckout(
        api: widget.api,
        controller: c,
        addressId: addr.id,
        windowStart: _isOnce ? _windowStart : _windowLabel,
        windowLabel: _windowLabel,
        recurrence: _recurrence,
        addressLabel: '${addr.label} • ${addr.addressLine}',
        quote: _isOnce ? _quote : null,
      );
      if (!mounted) return;
      _placed = result;
      if (result.isSubscription || c.paymentMode == PaymentMode.cod) {
        setState(() {
          _phase = _Phase.form;
          _orderSuccess = true;
        });
        unawaited(ConfirmSound.play());
        c.resetBookingSession();
        widget.onDone(result);
        return;
      }
      if (result.providerRef.isEmpty && result.upiLink.isEmpty) {
        // The order exists; only the payment step failed (caught in
        // placeCheckout, so no throw and no key rotation).
        setState(() {
          _phase = _Phase.error;
          _recovery = _Recovery.created;
          _error = result.attentionMessage.isNotEmpty
              ? result.attentionMessage
              : 'Your order is placed. The payment could not be started — '
                    'retry payment, use Cash on Delivery, or check Orders.';
        });
        return;
      }
      await _collectUpi(result);
    } on PriceChangedException catch (e) {
      if (!mounted) return;
      setState(() {
        _quote = null;
        _phase = _Phase.error;
        _recovery = _Recovery.retry;
        _error = e.message;
      });
      await _loadQuote();
    } on UnconfirmedCreateException catch (e) {
      // The row may exist but the response was unusable — retrying would
      // create a duplicate, so send the user to Orders/Subscriptions.
      if (!mounted) return;
      setState(() {
        _phase = _Phase.error;
        _recovery = _Recovery.checkOnly;
        _error = e.message;
      });
    } on ServerDataException catch (e) {
      if (!mounted) return;
      setState(() {
        _phase = _Phase.error;
        _recovery = _Recovery.retry;
        _error = e.message;
      });
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _phase = _Phase.error;
        _recovery = _Recovery.retry;
        _needsSignIn = e.statusCode == 401 || e.statusCode == 403;
        _error = checkoutErrorFor(e);
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _phase = _Phase.error;
        _recovery = _Recovery.retry;
        _error = 'Something went wrong. Please retry.';
      });
    }
  }

  void _signIn() {
    final callback = widget.onSignIn;
    Navigator.of(context).pop();
    callback?.call();
  }

  Future<void> _collectUpi(CheckoutResult result) async {
    // Every branch below runs AFTER the order exists — the key is never
    // rotated and create is never re-posted; only the payment step retries.
    if (result.providerRef.isEmpty && result.upiLink.isEmpty) {
      if (!mounted) return;
      setState(() {
        _phase = _Phase.error;
        _recovery = _Recovery.created;
        _error = result.attentionMessage.isNotEmpty
            ? result.attentionMessage
            : 'Your order is placed. The payment could not be started — '
                  'retry payment, use Cash on Delivery, or check Orders.';
      });
      return;
    }

    if (!result.needsGateway) {
      // Server-issued link only — the client never mints a UPI URI.
      if (result.upiLink.isEmpty) {
        if (!mounted) return;
        setState(() {
          _phase = _Phase.error;
          _recovery = _Recovery.created;
          _error =
              'Your order is placed, but the payment link is missing. '
              'Retry payment, use Cash on Delivery, or check Orders.';
        });
        return;
      }
      bool opened;
      try {
        opened = await launchUrl(
          Uri.parse(result.upiLink),
          mode: LaunchMode.externalApplication,
        );
      } catch (_) {
        opened = false;
      }
      if (!mounted) return;
      if (!opened) {
        setState(() {
          _phase = _Phase.error;
          _recovery = _Recovery.created;
          _error =
              'Your order is placed. No UPI app opened — retry the '
              'payment, use Cash on Delivery, or check Orders.';
        });
        return;
      }
      setState(() => _phase = _Phase.paying);
      await _verifyOrPollPayment(result);
      return;
    }

    if (!mounted) return;
    setState(() {
      _phase = _Phase.error;
      _recovery = _Recovery.created;
      _error =
          'Your order is placed. Online payment is not enabled right '
          'now — use Cash on Delivery or check Orders.';
    });
  }

  /// Retry the payment step for the already-created order: re-request the
  /// intent (same key → server replays the same row) or re-open the payment
  /// that was issued. Never touches create.
  Future<void> _recoverPayment() async {
    final placed = _placed;
    if (placed == null || _phase == _Phase.paying) return;
    if (placed.providerRef.isEmpty && placed.upiLink.isEmpty) {
      await _requestIntent();
    } else {
      await _collectUpi(placed);
    }
  }

  /// COD fallback for a placed UPI order whose payment cannot start: the SAME
  /// order is converted server-side. No second order, no new idempotency key.
  Future<void> _switchToCod() async {
    final placed = _placed;
    if (placed == null || placed.isSubscription || _phase == _Phase.paying) {
      return;
    }
    setState(() {
      _phase = _Phase.paying;
      _error = '';
    });
    try {
      await widget.api.switchOrderToCod(placed.orderId);
      if (!mounted) return;
      final cod = placed.asCod();
      _placed = cod;
      _allowPop = true;
      setState(() {
        _phase = _Phase.form;
        _orderSuccess = true;
      });
      unawaited(ConfirmSound.play());
      c.resetBookingSession();
      widget.onDone(cod);
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _phase = _Phase.error;
        _recovery = _Recovery.created;
        _error = e.code == 'COD_NOT_ALLOWED'
            ? 'Cash on Delivery is unavailable for this order. Retry the '
                  'UPI payment or check Orders.'
            : 'Could not switch to Cash on Delivery. Retry the payment or '
                  'check Orders.';
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _phase = _Phase.error;
        _recovery = _Recovery.created;
        _error =
            'Could not switch to Cash on Delivery. Retry the payment or '
            'check Orders.';
      });
    }
  }

  Future<void> _requestIntent() async {
    final placed = _placed;
    if (placed == null) return;
    setState(() {
      _phase = _Phase.paying;
      _error = '';
    });
    final String failCopy =
        'The payment link is still unavailable. Try '
        'again, use Cash on Delivery, or check Orders.';
    try {
      final intent = await widget.api.upiIntent(
        orderId: placed.orderId,
        idempotencyKey: c.ensureIdempotencyKey(),
      );
      final ref = (intent['provider_ref'] ?? '') as String;
      final link = (intent['link'] ?? '') as String;
      if (!mounted) return;
      if (ref.isEmpty && link.isEmpty) {
        setState(() {
          _phase = _Phase.error;
          _recovery = _Recovery.created;
          _error = failCopy;
        });
        return;
      }
      await _collectUpi(placed.withIntent(providerRef: ref, upiLink: link));
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _phase = _Phase.error;
        _recovery = _Recovery.created;
        _error = failCopy;
      });
    }
  }

  Future<void> _checkPaymentAgain() async {
    final placed = _placed;
    if (placed == null || _phase == _Phase.paying) return;
    setState(() => _phase = _Phase.paying);
    await _verifyOrPollPayment(placed);
  }

  void _checkOrders() {
    final placed = _placed;
    if (placed == null) return;
    // Shell's onDone pops this sheet and shows the confirmation/pending view.
    // If we got here from a payment error, the sheet must say pending, never
    // "Order confirmed".
    widget.onDone(placed.isSubscription ? placed : placed.asPending());
  }

  Future<void> _verifyOrPollPayment(CheckoutResult pending) async {
    for (var i = 0; i < 5; i++) {
      if (!mounted) return;
      await Future<void>.delayed(const Duration(seconds: 2));
      if (!mounted) return;
      try {
        final fresh = await widget.api.getOrder(pending.orderId);
        final data = (fresh['order'] as Map<String, dynamic>?) ?? fresh;
        final status = (data['payment_status'] ?? '') as String;
        if (status == 'paid_upi') {
          setState(() {
            _phase = _Phase.form;
            _orderSuccess = true;
          });
          unawaited(ConfirmSound.play());
          c.resetBookingSession();
          widget.onDone(pending);
          return;
        }
      } catch (_) {
        // Transient error — keep polling.
      }
    }
    if (!mounted) return;
    // Do NOT complete an unconfirmed order and do NOT mint a new key — the
    // order stays placed; the user can re-check or open Orders.
    setState(() {
      _phase = _Phase.error;
      _recovery = _Recovery.unconfirmed;
      _error =
          'Payment is not confirmed yet. Your order is placed — check '
          'the payment again or open Orders.';
    });
  }

  /// Leaving mid-payment is allowed, but only after an explicit warning:
  /// the order may already exist and the payment may still settle.
  Future<void> _confirmLeaveWhilePaying() async {
    if (_confirmingLeave || !mounted) return;
    _confirmingLeave = true;
    final leave = await showConfirmSheet(
      context: context,
      title: 'Payment still processing',
      message:
          'Your payment may still go through. If you leave now, check '
          'Orders before paying again.',
      confirmLabel: 'Leave',
      cancelLabel: 'Stay',
      destructive: true,
    );
    _confirmingLeave = false;
    if (leave != true || !mounted) return;
    setState(() => _allowPop = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) Navigator.of(context).pop();
    });
  }

  @override
  Widget build(BuildContext context) {
    // Only an in-flight payment blocks leaving. Window loading must never trap
    // the user inside checkout.
    final busy = _phase == _Phase.paying;
    return PopScope(
      canPop: _allowPop || !_paying,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop || !mounted) return;
        _confirmLeaveWhilePaying();
      },
      child: _buildSheet(busy),
    );
  }

  Widget _buildSheet(bool busy) {
    if (!widget.api.hasToken) {
      final rates = c.rates;
      final qty = c.containerQty > 0 ? c.containerQty : 1;
      final estTotal = rates != null ? rates.containerPaise * qty : null;
      return SafeArea(
        child: Padding(
          padding: EdgeInsets.only(
            bottom: MediaQuery.viewInsetsOf(context).bottom,
          ),
          child: AppSheet(
            title: 'Preview order',
            onClose: () => Navigator.of(context).pop(),
            footer: AppButton(
              label: 'Sign in to add address & order',
              kind: AppButtonKind.primary,
              onPressed: () {
                Navigator.of(context).pop();
                widget.onSignIn?.call();
              },
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _scheduleChips(),
                const SizedBox(height: AppGrid.x2),
                Container(
                  padding: const EdgeInsets.all(AppGrid.x2),
                  decoration: BoxDecoration(
                    color: ShodashaTheme.bgOf(context),
                    borderRadius: BorderRadius.circular(ShodashaTheme.radiusSm),
                    border: Border.all(color: ShodashaTheme.borderOf(context)),
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '20L Water Container',
                              style: ShodashaType.bodyBoldOf(context),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              rates != null
                                  ? '${rupeesLabel(rates.containerPaise)} / jar · ₹0 deposit'
                                  : '₹0 upfront jar deposit',
                              style: ShodashaType.micro.copyWith(
                                color: ShodashaTheme.mutedOf(context),
                              ),
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        tooltip: 'Decrease jars',
                        onPressed: qty > 1
                            ? () => c.setContainer(qty - 1)
                            : null,
                        icon: const Icon(Icons.remove_circle_outline_rounded),
                      ),
                      Text(
                        '$qty',
                        style: ShodashaType.titleOf(context).copyWith(
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                      IconButton(
                        tooltip: 'Increase jars',
                        onPressed: qty < 10
                            ? () => c.setContainer(qty + 1)
                            : null,
                        icon: const Icon(Icons.add_circle_outline_rounded),
                      ),
                    ],
                  ),
                ),
                if (estTotal != null) ...[
                  const SizedBox(height: AppGrid.x2),
                  Container(
                    padding: const EdgeInsets.all(AppGrid.x2),
                    decoration: BoxDecoration(
                      color: ShodashaTheme.blueTintOf(context),
                      borderRadius: BorderRadius.circular(ShodashaTheme.radiusSm),
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            _isOnce ? 'Estimated order total' : 'Per-delivery estimate',
                            style: ShodashaType.bodyOf(context),
                          ),
                        ),
                        Text(
                          rupeesLabel(estTotal),
                          style: ShodashaType.titleOf(context).copyWith(
                            color: ShodashaTheme.blueAccentOf(context),
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
                const SizedBox(height: AppGrid.x2),
                Text(
                  'Your selection stays ready while you sign in and add a delivery address.',
                  style: ShodashaType.micro.copyWith(
                    color: ShodashaTheme.mutedOf(context),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.only(
          bottom: MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(context).height * 0.9,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 16, 8, 0),
                child: Row(
                  children: [
                    Expanded(
                      child: _StepHeader(step: _step, titles: _titles),
                    ),
                    AppIconButton(
                      icon: Icons.close_rounded,
                      tooltip: 'Close checkout',
                      color: ShodashaTheme.mutedOf(context),
                      onPressed: busy
                          ? null
                          : () => Navigator.of(context).pop(),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 8),
              Flexible(
                child: SingleChildScrollView(
                  keyboardDismissBehavior:
                      ScrollViewKeyboardDismissBehavior.onDrag,
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (_step == 0)
                        _AddressRow(
                          address: widget.address,
                          onChange: widget.onChangeAddress,
                        )
                      else if (_step == _payStepIdx)
                        _payStep(busy)
                      else
                        _scheduleStep(),
                    ],
                  ),
                ),
              ),
              Container(
                decoration: BoxDecoration(
                  color: ShodashaTheme.surfaceOf(context),
                  border: Border(
                    top: BorderSide(color: ShodashaTheme.borderOf(context)),
                  ),
                ),
                padding: const EdgeInsets.fromLTRB(20, 12, 20, 12),
                child: Row(
                  children: [
                    if (_step > 0)
                      Expanded(
                        child: AppButton(
                          label: 'Back',
                          kind: AppButtonKind.secondary,
                          skyBlue: true,
                          onPressed: busy ? null : _back,
                        ),
                      ),
                    if (_step > 0) const SizedBox(width: 12),
                    Expanded(
                      flex: 2,
                      child: _step < _payStepIdx
                          ? AppButton(
                              label: 'Next',
                              skyBlue: true,
                              onPressed: (_stepValid && !busy && !_advancing)
                                  ? _next
                                  : null,
                            )
                          : AppButton(
                              label: _payLabel,
                              kind: AppButtonKind.primary,
                              skyBlue: true,
                              busy: busy,
                              success: _orderSuccess,
                              busyLabel: _isOnce
                                  ? 'Ordering…'
                                  : 'Starting plan…',
                              successLabel: _isOnce
                                  ? 'Order placed'
                                  : 'Plan started',
                              successHaptic: false,
                              onPressed: _canPay(busy) ? _pay : null,
                            ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  String get _payLabel {
    if (_isOnce) {
      final total = c.serverTotalPaise;
      if (_quoteLoading || total == null || c.currentHash != c.frozenHash) {
        return 'Updating price…';
      }
      return 'Place Order · ${rupeesLabel(total)}';
    }
    // No online subscription payment is collected in this flow. Never imply
    // the first cycle was charged.
    return _estimateLoading ? 'Loading plan…' : 'Start plan';
  }

  Widget _scheduleStep() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _scheduleChips(),
        const SizedBox(height: 12),
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: ShodashaTheme.softBlueTintOf(context),
            borderRadius: BorderRadius.circular(ShodashaTheme.radius),
          ),
          child: Text(
            'A subscription will be created. Pause or skip any time.',
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: ShodashaTheme.inkOf(context),
            ),
          ),
        ),
      ],
    );
  }

  Widget _scheduleChips() {
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: DeliveryType.values.where(_deliveryLabels.containsKey).map((t) {
        final selected = t == c.deliveryType;
        return ChoiceChip(
          avatar: Icon(
            _deliveryIcons[t],
            size: 18,
            color: selected ? Colors.white : ShodashaTheme.mutedOf(context),
          ),
          label: Text(_deliveryLabels[t] ?? ''),
          selected: selected,
          onSelected: (_) {
            setState(() {
              c.deliveryType = t;
              _subTotal = null;
              _estimateError = '';
            });
            if (t == DeliveryType.once) {
              if (_slots.isEmpty && !_loadingSlots) _loadSlots();
              if (_quote == null || c.currentHash != c.frozenHash) _loadQuote();
            } else {
              _fetchEstimate();
            }
          },
          backgroundColor: ShodashaTheme.surfaceElevatedOf(context),
          selectedColor: ShodashaTheme.blue,
          labelStyle: TextStyle(
            color: selected ? Colors.white : ShodashaTheme.inkOf(context),
            fontWeight: FontWeight.w700,
          ),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 16),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(ShodashaTheme.radius),
            side: BorderSide(
              color: selected
                  ? ShodashaTheme.blue
                  : ShodashaTheme.borderOf(context),
            ),
          ),
        );
      }).toList(),
    );
  }

  Widget _payStep(bool busy) {
    final codOk = c.codAllowed;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (_isOnce) ...[_scheduleRecap(), const SizedBox(height: 12)],
        if (_isOnce) ...[
          _moneyCard(),
          const SizedBox(height: 12),
          if (c.heldJars > 0) ...[
            _extraEmptiesCard(busy),
            const SizedBox(height: 12),
          ],
        ] else ...[
          _estimateCard(),
          const SizedBox(height: 12),
        ],
        if (_isOnce) ...[
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: ShodashaTheme.successTintOf(context),
              border: Border.all(
                color: ShodashaTheme.successInkOf(context).withValues(alpha: 0.4),
              ),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Row(
              children: [
                Icon(
                  Icons.payments_outlined,
                  size: 18,
                  color: ShodashaTheme.successInkOf(context),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Cash on Delivery only — pay cash when your delivery partner arrives.',
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      color: ShodashaTheme.successInkOf(context),
                    ),
                  ),
                ),
              ],
            ),
          ),
          if (!codOk)
            Padding(
              padding: const EdgeInsets.only(top: 8, bottom: 4),
              child: c.duesPaise > kCodCapPaise
                  ? _buildCheckoutDuesPickupBox(busy)
                  : Text(
                      'Cash on delivery orders are capped at Rs 2,000 per order. Reduce jars to continue.',
                      style: TextStyle(
                        color: ShodashaTheme.dangerInkOf(context),
                        fontSize: 13,
                      ),
                    ),
            ),
        ] else
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: ShodashaTheme.softBlueTintOf(context),
              borderRadius: BorderRadius.circular(ShodashaTheme.radius),
            ),
            child: Row(
              children: [
                Icon(
                  Icons.info_outline,
                  size: 18,
                  color: ShodashaTheme.blueAccentOf(context),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'No advance charge today · Pay upon delivery',
                    style: TextStyle(
                      fontSize: 12,
                      color: ShodashaTheme.inkOf(context),
                    ),
                  ),
                ),
              ],
            ),
          ),
        if (_isOnce) ...[
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
            decoration: BoxDecoration(
              color: ShodashaTheme.surfaceElevatedOf(context),
              border: Border.all(color: ShodashaTheme.borderOf(context)),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Material(
              color: Colors.transparent,
              child: SwitchListTile.adaptive(
                contentPadding: EdgeInsets.zero,
                title: Text(
                  'Require delivery OTP',
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                    color: ShodashaTheme.inkOf(context),
                  ),
                ),
                subtitle: Text(
                  c.requireOtp
                      ? 'Share 4-digit OTP at the door'
                      : 'Allow direct delivery without OTP',
                  style: TextStyle(
                    fontSize: 11.5,
                    color: ShodashaTheme.mutedOf(context),
                  ),
                ),
                value: c.requireOtp,
                activeTrackColor: ShodashaTheme.blue,
                onChanged: busy
                    ? null
                    : (v) => setState(() => c.setRequireOtp(v)),
              ),
            ),
          ),
        ],
        _damageAgreementCard(busy),
        if (_phase == _Phase.error) ...[
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: ShodashaTheme.dangerTintOf(context),
              borderRadius: BorderRadius.circular(ShodashaTheme.radius),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Icon(
                    Icons.error_outline,
                    size: 18,
                    color: ShodashaTheme.dangerInkOf(context),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        _error,
                        style: TextStyle(
                          color: ShodashaTheme.dangerInkOf(context),
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 8,
                        runSpacing: 4,
                        children: [
                          if (_needsSignIn) ...[
                            AppButton(
                              label: 'Sign in again',
                              kind: AppButtonKind.secondary,
                              expand: false,
                              height: 40,
                              onPressed: busy ? null : _signIn,
                            ),
                          ] else if (_recovery == _Recovery.retry) ...[
                            AppButton(
                              label: 'Retry',
                              kind: AppButtonKind.secondary,
                              expand: false,
                              height: 40,
                              onPressed: busy ? null : _pay,
                            ),
                          ] else if (_recovery == _Recovery.created) ...[
                            AppButton(
                              label: 'Retry payment',
                              kind: AppButtonKind.secondary,
                              expand: false,
                              height: 40,
                              onPressed: busy ? null : _recoverPayment,
                            ),
                            if (_isOnce && codOk)
                              AppButton(
                                label: 'Use Cash on Delivery',
                                kind: AppButtonKind.primary,
                                expand: false,
                                height: 40,
                                onPressed: busy ? null : _switchToCod,
                              ),
                            AppButton(
                              label: 'Check Orders',
                              kind: AppButtonKind.secondary,
                              expand: false,
                              height: 40,
                              onPressed: busy ? null : _checkOrders,
                            ),
                          ] else if (_recovery == _Recovery.unconfirmed) ...[
                            AppButton(
                              label: 'Check payment again',
                              kind: AppButtonKind.secondary,
                              expand: false,
                              height: 40,
                              onPressed: busy ? null : _checkPaymentAgain,
                            ),
                            AppButton(
                              label: 'Check Orders',
                              kind: AppButtonKind.primary,
                              expand: false,
                              height: 40,
                              onPressed: busy ? null : _checkOrders,
                            ),
                          ] else if (_recovery == _Recovery.checkOnly)
                            AppButton(
                              label: 'Close',
                              kind: AppButtonKind.secondary,
                              expand: false,
                              height: 40,
                              onPressed: busy
                                  ? null
                                  : () => Navigator.of(context).pop(),
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }

  Widget _scheduleRecap() {
    final d = DateTime.tryParse(_slotDate);
    final now = DateTime.now();
    final isToday =
        d != null &&
        d.year == now.year &&
        d.month == now.month &&
        d.day == now.day;
    final isTomorrow =
        d != null &&
        (() {
          final t = now.add(const Duration(days: 1));
          return d.year == t.year && d.month == t.month && d.day == t.day;
        })();

    final String helperText;
    if (isToday) {
      helperText = "Delivered during today's morning route (7 AM – 12 PM)";
    } else if (isTomorrow && isAfterTodayCutoff()) {
      helperText = "Today's delivery cutoff is closed. Your order will arrive tomorrow morning.";
    } else {
      helperText = "Delivered during morning route (7 AM – 12 PM)";
    }

    final when = _loadingSlots
        ? 'Loading delivery windows…'
        : _unserviceable
        ? 'This address is not serviceable'
        : _slotsFailed
        ? 'Delivery window unavailable'
        : _slots.isEmpty
        ? 'No delivery windows for this day'
        : '${_slotDateLabel(_slotDate)} • Morning (7 AM – 12 PM)';
    final dangerInk = ShodashaTheme.dangerInkOf(context);
    final accent = ShodashaTheme.blueAccentOf(context);
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: ShodashaTheme.surfaceElevatedOf(context),
        border: Border.all(color: ShodashaTheme.borderOf(context)),
        borderRadius: BorderRadius.circular(ShodashaTheme.radius),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 36,
                height: 36,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: ShodashaTheme.softBlueTintOf(context),
                  shape: BoxShape.circle,
                ),
                child: Icon(
                  Icons.wb_sunny_outlined,
                  color: accent,
                  size: 20,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      when,
                      style: TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 14,
                        color: ShodashaTheme.inkOf(context),
                      ),
                    ),
                    if (!_loadingSlots &&
                        !_unserviceable &&
                        !_slotsFailed &&
                        _slots.isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(
                        helperText,
                        style: TextStyle(
                          fontSize: 12,
                          color: ShodashaTheme.mutedOf(context),
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
          if (_unserviceable)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Row(
                children: [
                  Icon(
                    Icons.error_outline,
                    size: 16,
                    color: dangerInk,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      "We don't deliver to this pincode yet — change your "
                      'address.',
                      style: TextStyle(color: dangerInk),
                    ),
                  ),
                ],
              ),
            ),
          if (_slotsFailed) _slotsFailureRow(),
        ],
      ),
    );
  }

  Widget _slotsFailureRow() {
    final dangerInk = ShodashaTheme.dangerInkOf(context);
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: BoxDecoration(
          color: ShodashaTheme.dangerTintOf(context),
          borderRadius: BorderRadius.circular(ShodashaTheme.radius),
        ),
        child: Row(
          children: [
            Icon(
              Icons.error_outline,
              size: 16,
              color: dangerInk,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                'Delivery windows did not load — the time is not confirmed.',
                style: TextStyle(color: dangerInk),
              ),
            ),
            TextButton(
              onPressed: _loadingSlots ? null : _loadSlots,
              child: const Text('Retry'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _extraEmptiesCard(bool busy) {
    final maxEmpties = c.heldJars;
    final val = c.emptiesQty.clamp(0, maxEmpties);
    void step(int delta) {
      final next = (val + delta).clamp(0, maxEmpties);
      if (next == val) return;
      HapticFeedback.selectionClick();
      c.setReturnedEmpties(next);
      setState(() {
        _quote = null;
        _quoteError = '';
      });
      _quoteDebounce?.cancel();
      _quoteDebounce = Timer(const Duration(milliseconds: 200), () {
        if (mounted) _loadQuote();
      });
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: ShodashaTheme.surfaceElevatedOf(context),
        border: Border.all(color: ShodashaTheme.borderOf(context)),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Empty jars to return',
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                    color: ShodashaTheme.inkOf(context),
                  ),
                ),
                Text(
                  'You have $maxEmpties held ${maxEmpties == 1 ? 'jar' : 'jars'} — select how many to return',
                  style: TextStyle(
                    fontSize: 12,
                    color: ShodashaTheme.mutedOf(context),
                  ),
                ),
              ],
            ),
          ),
          IconButton(
            onPressed: busy || val <= 0 ? null : () => step(-1),
            icon: const Icon(Icons.remove_circle_outline),
          ),
          Text(
            '$val',
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w700,
              color: ShodashaTheme.inkOf(context),
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
          IconButton(
            onPressed: busy || val >= maxEmpties ? null : () => step(1),
            icon: const Icon(Icons.add_circle_outline),
          ),
        ],
      ),
    );
  }

  Widget _moneyCard() {
    final activeQty = c.containerQty;
    final canStep = _placed == null && _phase != _Phase.paying;
    final displayTotal = c.serverTotalPaise;
    final hasFreshTotal =
        displayTotal != null && !_quoteLoading && c.currentHash == c.frozenHash;
    final waterDisplay = c.serverWaterPaise ?? (displayTotal ?? 0);
    final dangerInk = ShodashaTheme.dangerInkOf(context);
    final accent = ShodashaTheme.blueAccentOf(context);
    final ink = ShodashaTheme.inkOf(context);
    final inkSec = ShodashaTheme.inkSecondaryOf(context);
    final muted = ShodashaTheme.mutedOf(context);

    if (_quoteError.isNotEmpty && displayTotal == null && !_quoteLoading) {
      return Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: ShodashaTheme.dangerTintOf(context),
          borderRadius: BorderRadius.circular(ShodashaTheme.radius),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(
              Icons.error_outline,
              size: 18,
              color: dangerInk,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                _quoteError,
                style: TextStyle(color: dangerInk),
              ),
            ),
            TextButton(onPressed: _loadQuote, child: const Text('Retry')),
          ],
        ),
      );
    }

    void stepActive(int delta) {
      final next = (activeQty + delta).clamp(1, c.effectiveStepperMax);
      if (next == activeQty) return;
      HapticFeedback.selectionClick();
      c.setContainer(next);
      setState(() {
        _quote = null;
        _quoteError = '';
      });
      _quoteDebounce?.cancel();
      _quoteDebounce = Timer(const Duration(milliseconds: 200), () {
        if (mounted) _loadQuote();
      });
    }

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: ShodashaTheme.surfaceElevatedOf(context),
        border: Border.all(color: accent.withValues(alpha: 0.35)),
        borderRadius: BorderRadius.circular(18),
        boxShadow: [
          BoxShadow(
            color: accent.withValues(alpha: 0.08),
            blurRadius: 14,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (hasFreshTotal && (c.serverDepositPaise ?? 0) > 0)
                      Text(
                        'Water ${rupeesLabel(waterDisplay)} + Deposit '
                        '${rupeesLabel(c.serverDepositPaise ?? 0)}',
                        style: TextStyle(
                          fontSize: 13,
                          color: muted,
                        ),
                      )
                    else if (hasFreshTotal)
                      Text(
                        'Water ${rupeesLabel(waterDisplay)} · Pay cash on delivery',
                        style: TextStyle(
                          fontSize: 12.5,
                          color: inkSec,
                        ),
                      )
                    else
                      Text(
                        '$activeQty × 20L Water Container · Pay cash on delivery',
                        style: TextStyle(
                          fontSize: 12.5,
                          color: inkSec,
                        ),
                      ),
                    const SizedBox(height: 3),
                    if (hasFreshTotal)
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            'Total ',
                            style: TextStyle(
                              fontWeight: FontWeight.w900,
                              fontSize: 20,
                              letterSpacing: -0.3,
                              color: ink,
                            ),
                          ),
                          ClipRect(
                            child: AnimatedSwitcher(
                              duration: const Duration(milliseconds: 180),
                              switchInCurve: const Cubic(0.23, 1.0, 0.32, 1.0),
                              switchOutCurve: Curves.easeOut,
                              transitionBuilder: (child, anim) =>
                                  FadeTransition(
                                    opacity: anim,
                                    child: SlideTransition(
                                      position: Tween<Offset>(
                                        begin: const Offset(0, 0.45),
                                        end: Offset.zero,
                                      ).animate(anim),
                                      child: child,
                                    ),
                                  ),
                              child: Text(
                                rupeesLabel(displayTotal),
                                key: ValueKey('total-$displayTotal-$activeQty'),
                                style: TextStyle(
                                  fontWeight: FontWeight.w900,
                                  fontSize: 20,
                                  letterSpacing: -0.3,
                                  color: ink,
                                  fontFeatures: const [
                                    FontFeature.tabularFigures(),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ],
                      )
                    else
                      Text(
                        'Updating price…',
                        style: TextStyle(
                          fontWeight: FontWeight.w800,
                          fontSize: 17,
                          color: accent,
                        ),
                      ),
                  ],
                ),
              ),
              Container(
                decoration: BoxDecoration(
                  color: ShodashaTheme.softBlueTintOf(context),
                  border: Border.all(color: accent.withValues(alpha: 0.35)),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      constraints: const BoxConstraints(
                        minWidth: ShodashaTheme.minTarget,
                        minHeight: ShodashaTheme.minTarget,
                      ),
                      padding: EdgeInsets.zero,
                      tooltip: 'Remove jar',
                      onPressed: canStep && activeQty > 1
                          ? () => stepActive(-1)
                          : null,
                      icon: Icon(
                        Icons.remove,
                        size: 18,
                        color: accent,
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 6),
                      child: ClipRect(
                        child: AnimatedSwitcher(
                          duration: const Duration(milliseconds: 160),
                          switchInCurve: const Cubic(0.23, 1.0, 0.32, 1.0),
                          switchOutCurve: Curves.easeOut,
                          transitionBuilder: (child, anim) => FadeTransition(
                            opacity: anim,
                            child: SlideTransition(
                              position: Tween<Offset>(
                                begin: const Offset(0, 0.45),
                                end: Offset.zero,
                              ).animate(anim),
                              child: child,
                            ),
                          ),
                          child: Text(
                            '$activeQty',
                            key: ValueKey('qty-$activeQty'),
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w800,
                              color: ink,
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                    IconButton(
                      constraints: const BoxConstraints(
                        minWidth: ShodashaTheme.minTarget,
                        minHeight: ShodashaTheme.minTarget,
                      ),
                      padding: EdgeInsets.zero,
                      tooltip: 'Add jar',
                      onPressed: canStep && activeQty < c.effectiveStepperMax
                          ? () => stepActive(1)
                          : null,
                      icon: Icon(
                        Icons.add,
                        size: 18,
                        color: accent,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          if (c.serverQuoteCapNote.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(
              c.serverQuoteCapNote,
              style: TextStyle(fontSize: 12, color: muted),
            ),
          ],
        ],
      ),
    );
  }

  Widget _estimateCard() {
    if (_estimateLoading) {
      return const _InfoCard(
        icon: Icons.hourglass_empty,
        text: 'Fetching the first-cycle amount…',
      );
    }
    if (_estimateError.isNotEmpty) {
      final dangerInk = ShodashaTheme.dangerInkOf(context);
      return Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: ShodashaTheme.dangerTintOf(context),
          borderRadius: BorderRadius.circular(ShodashaTheme.radius),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(
              Icons.error_outline,
              size: 18,
              color: dangerInk,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                _estimateError,
                style: TextStyle(color: dangerInk),
              ),
            ),
            TextButton(onPressed: _fetchEstimate, child: const Text('Retry')),
          ],
        ),
      );
    }
    final total = _subTotal;
    if (total == null) {
      return const _InfoCard(
        icon: Icons.hourglass_empty,
        text: 'Waiting for the server amount…',
      );
    }
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: ShodashaTheme.surfaceElevatedOf(context),
        border: Border.all(color: ShodashaTheme.borderOf(context)),
        borderRadius: BorderRadius.circular(ShodashaTheme.radius),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'First delivery ${rupeesLabel(total)}',
            style: TextStyle(
              fontWeight: FontWeight.w900,
              fontSize: 18,
              color: ShodashaTheme.inkOf(context),
            ),
          ),
          const SizedBox(height: 4),
          Text(
            'Billed as usual — nothing is charged now.',
            style: TextStyle(
              fontSize: 12,
              color: ShodashaTheme.mutedOf(context),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _loadDamageAcceptance() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (prefs.getBool(_damagePrefKey) == true && mounted) {
        setState(() {
          _agreedToDamage = true;
          _alreadyAcceptedDamage = true;
        });
      }
    } catch (_) {}
  }

  Future<void> _saveDamageAcceptance() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_damagePrefKey, true);
    } catch (_) {}
  }

  Widget _damageAgreementCard(bool busy) {
    if (_alreadyAcceptedDamage) {
      return const SizedBox.shrink();
    }
    final accent = ShodashaTheme.blueAccentOf(context);
    return Container(
      margin: const EdgeInsets.only(top: 14),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: _agreedToDamage
            ? ShodashaTheme.softBlueTintOf(context)
            : ShodashaTheme.surfaceElevatedOf(context),
        border: Border.all(
          color: _agreedToDamage ? accent : ShodashaTheme.borderOf(context),
          width: _agreedToDamage ? 1.5 : 1.0,
        ),
        borderRadius: BorderRadius.circular(ShodashaTheme.radius),
      ),
      child: InkWell(
        onTap: busy
            ? null
            : () => setState(() => _agreedToDamage = !_agreedToDamage),
        borderRadius: BorderRadius.circular(ShodashaTheme.radius),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              height: 24,
              width: 24,
              child: Checkbox(
                value: _agreedToDamage,
                activeColor: ShodashaTheme.blue,
                onChanged: busy
                    ? null
                    : (val) => setState(() => _agreedToDamage = val ?? false),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'I agree to pay ₹650 if the jar is damaged or lost.',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: ShodashaTheme.inkOf(context),
                      height: 1.3,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '20L water jars are reusable assets delivered without advance deposit. You agree to return jars in good condition.',
                    style: TextStyle(
                      fontSize: 11,
                      color: ShodashaTheme.mutedOf(context),
                      height: 1.35,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildCheckoutDuesPickupBox(bool busy) {
    final code = _duesPayCode;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: code != null && code.isNotEmpty
            ? ShodashaTheme.successTintOf(context)
            : ShodashaTheme.dangerTintOf(context),
        borderRadius: BorderRadius.circular(ShodashaTheme.radius),
        border: Border.all(
          color: (code != null && code.isNotEmpty
                  ? ShodashaTheme.successInkOf(context)
                  : ShodashaTheme.dangerInkOf(context))
              .withValues(alpha: 0.3),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Pending dues (${formatInr(c.duesPaise)}) exceed the Rs 2,000 COD limit.',
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w700,
              color: code != null && code.isNotEmpty
                  ? ShodashaTheme.successInkOf(context)
                  : ShodashaTheme.dangerInkOf(context),
            ),
          ),
          const SizedBox(height: 6),
          if (code != null && code.isNotEmpty) ...[
            Text(
              'Vendor & rider notified for ${formatInr(_duesPayRequestedPaise)} cash pickup. '
              'Share code ${code.split('').join(' ')} when paying cash — dues clear once they submit collection.',
              style: TextStyle(
                fontSize: 12.5,
                color: ShodashaTheme.inkOf(context),
              ),
            ),
            const SizedBox(height: 8),
            AppButton(
              label: 'Refresh dues',
              kind: AppButtonKind.secondary,
              busy: _duesPayBusy,
              busyLabel: 'Checking…',
              onPressed: busy || _duesPayBusy ? null : _refreshLedgerInCheckout,
            ),
          ] else ...[
            Text(
              'Enter how much cash you want to pay now. Your vendor and rider will be notified.',
              style: TextStyle(
                fontSize: 12,
                color: ShodashaTheme.inkSecondaryOf(context),
              ),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _duesPayCtrl,
                    enabled: !busy && !_duesPayBusy,
                    keyboardType: TextInputType.number,
                    inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                    decoration: const InputDecoration(
                      labelText: 'Cash amount (₹)',
                      prefixText: '₹ ',
                      isDense: true,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                AppButton(
                  label: 'Pay dues',
                  kind: AppButtonKind.primary,
                  expand: false,
                  busy: _duesPayBusy,
                  busyLabel: 'Sending…',
                  onPressed: busy || _duesPayBusy
                      ? null
                      : () => _submitDuesPickupInCheckout(c.duesPaise),
                ),
              ],
            ),
            if (_duesPayError != null) ...[
              const SizedBox(height: 6),
              Text(
                _duesPayError!,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: ShodashaTheme.dangerInkOf(context),
                ),
              ),
            ],
          ],
        ],
      ),
    );
  }
}

String _slotDateLabel(String isoDate) {
  final d = DateTime.tryParse(isoDate);
  if (d == null) return isoDate;
  final now = DateTime.now();
  final isToday =
      d.year == now.year && d.month == now.month && d.day == now.day;
  final tomorrow = now.add(const Duration(days: 1));
  final isTomorrow =
      d.year == tomorrow.year &&
      d.month == tomorrow.month &&
      d.day == tomorrow.day;
  const days = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
  const months = kShortMonths;
  final dateFormatted =
      '${days[d.weekday - 1]}, ${d.day} ${months[d.month - 1]}';
  if (isToday) return 'Today ($dateFormatted)';
  if (isTomorrow) return 'Tomorrow ($dateFormatted)';
  return dateFormatted;
}

/// Date-only equality (no collection helpers).
bool Function(DateTime) isSameDayCompat(DateTime a) =>
    (DateTime b) => a.year == b.year && a.month == b.month && a.day == b.day;
