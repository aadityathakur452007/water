// S7 — Payments & deposits history, fed only by GET /v1/payments/me.
//
// Every amount/status/date is a server field (no client math). States.md
// coverage: loading (spinner), loaded (receipt cards), empty (honest copy),
// error (message + retry), unauthorised (login prompt, zero network),
// session-expired (401/403 copy), refreshing (pull-to-refresh keeps cards).

import 'package:material_ui/material_ui.dart';

import '../../core/api_client.dart';

import 'package:shodasha_core/shodasha_core.dart';
import 'package:shodasha_ui/shodasha_ui.dart';

import '../../shared/ui/app_banner.dart';
import '../../shared/ui/app_state_view.dart';

/// One receipt row from GET /v1/payments/me. Field names mirror the server
/// (payment_repo.list_user_payments) — no rupee doubles, integer paise only.
@immutable
class PaymentRecord {
  const PaymentRecord({
    required this.amountPaise,
    required this.method,
    required this.status,
    required this.jarsCount,
    required this.depositPaise,
    required this.dateIso,
    required this.providerRef,
  });

  final int amountPaise;
  final String method;
  final String status;
  final int jarsCount;
  final int depositPaise;
  final String? dateIso;
  final String providerRef;

  bool get isPaid => status == 'paid';
  bool get isRefund => status == 'refunded';

  static PaymentRecord fromApi(Map<String, dynamic> p) => PaymentRecord(
    amountPaise: _int(p['amount']),
    method: (p['method'] ?? 'upi').toString().toUpperCase(),
    status: (p['status'] ?? 'paid').toString().toLowerCase(),
    jarsCount: _int(p['jars_count']),
    depositPaise: _int(p['deposit_due']),
    dateIso: (p['verified_at'] ?? p['created_at']) as String?,
    providerRef: (p['provider_ref'] ?? '').toString(),
  );
}

int _int(Object? v) => v is num ? v.toInt() : int.tryParse('$v') ?? 0;

class PaymentHistoryScreen extends StatefulWidget {
  const PaymentHistoryScreen({
    super.key,
    required this.api,
    this.onLoginRequired,
  });

  final ApiClient api;

  /// 401 fallback CTA; the root navigator normally pops to login first.
  final VoidCallback? onLoginRequired;

  @override
  State<PaymentHistoryScreen> createState() => _PaymentHistoryScreenState();
}

class _PaymentHistoryScreenState extends State<PaymentHistoryScreen> {
  /// Server default page size for GET /payments/me; it has no cursor, so a
  /// full page means there may be older receipts we cannot reach (P2-8).
  static const int _pageLimit = 50;

  bool _loading = true;
  bool _isAuthError = false;
  String? _error;
  List<PaymentRecord> _payments = const [];

  bool get _isCapped => _payments.length >= _pageLimit;

  @override
  void initState() {
    super.initState();
    _fetch();
  }

  Future<void> _fetch() async {
    // Contract §4: payments are account data. Guard before the socket so a
    // guest never fires a 401 storm (ADR-112).
    if (!widget.api.hasToken) {
      setState(() {
        _loading = false;
        _error = 'Log in to view your payments';
      });
      return;
    }
    setState(() {
      _loading = _payments.isEmpty;
      _error = null;
      _isAuthError = false;
    });
    try {
      final list = await widget.api.listUserPayments(limit: _pageLimit);
      if (!mounted) return;
      setState(() {
        _payments = [
          for (final row in list)
            if (row is Map<String, dynamic>) PaymentRecord.fromApi(row),
        ];
        _loading = false;
      });
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        final auth = e.statusCode == 401 || e.statusCode == 403;
        _isAuthError = auth;
        _error = auth
            ? 'Session expired — log in again'
            : e.isOffline
            ? 'No internet — try again'
            : e.isServerError
            ? 'Server problem — try again'
            : 'Could not load payments';
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _error = 'Could not load payments';
        _loading = false;
      });
    }
  }

  String _formatDate(String? iso) {
    if (iso == null || iso.isEmpty) return '';
    try {
      return formatDateTimeWithDay(DateTime.parse(iso).toLocal());
    } catch (_) {
      return iso;
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: ShodashaTheme.bgOf(context),
      body: Stack(
        children: [
          const SkyWaterBackdrop(height: 240),
          SafeArea(
            bottom: false,
            child: Column(
              children: [
                const SkyWaterPageHeader(
                  title: 'Payments & deposits',
                  showBack: true,
                ),
                Expanded(child: _buildBody()),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// Close this route before the shell shows login (no dead-end stack).
  void _signIn() {
    Navigator.of(context).pop();
    widget.onLoginRequired?.call();
  }

  Widget _buildBody() {
    if (_loading && _payments.isEmpty) {
      return ListView(
        padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
        children: [
          AppStateView.loading(lines: 4, message: 'Loading your receipts'),
        ],
      );
    }
    if (_error != null && _payments.isEmpty) {
      return _ErrorState(
        message: _error!,
        onRetry: _fetch,
        onSignIn: _isAuthError ? _signIn : null,
      );
    }
    if (_payments.isEmpty) return const _EmptyState();

    return RefreshIndicator(
      color: ShodashaTheme.blue,
      onRefresh: _fetch,
      child: Scrollbar(
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: EdgeInsets.fromLTRB(
            24,
            0,
            24,
            MediaQuery.viewPaddingOf(context).bottom + 24,
          ),
          children: [
            if (_error != null) ...[
              AppBanner.stale(message: _error!, onRetry: _fetch),
              const SizedBox(height: AppSpacing.md),
            ],
            for (final payment in _payments)
              Padding(
                padding: const EdgeInsets.only(bottom: AppSpacing.md),
                child: _PaymentCard(
                  payment: payment,
                  date: _formatDate(payment.dateIso),
                ),
              ),
            // The server caps /payments/me with no cursor, so we can only show
            // the newest page. Say so instead of faking a "load more" (P2-8).
            if (_isCapped) const _CapNote(),
          ],
        ),
      ),
    );
  }
}

class _PaymentCard extends StatelessWidget {
  const _PaymentCard({required this.payment, required this.date});

  final PaymentRecord payment;
  final String date;

  @override
  Widget build(BuildContext context) {
    final ink = ShodashaTheme.inkOf(context);
    final muted = ShodashaTheme.mutedOf(context);
    final accent = ShodashaTheme.blueAccentOf(context);
    final warningInk = ShodashaTheme.warningInkOf(context);
    final (pillBg, pillFg, pillText) = payment.isPaid
        ? (
            ShodashaTheme.successTintOf(context),
            ShodashaTheme.successInkOf(context),
            'Paid',
          )
        : payment.isRefund
        ? (
            ShodashaTheme.warningTintOf(context),
            warningInk,
            'Refunded',
          )
        : (
            ShodashaTheme.bgOf(context),
            muted,
            _titleCase(payment.status),
          );

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: ShodashaTheme.surfaceOf(context),
        border: Border.all(color: ShodashaTheme.borderOf(context)),
        borderRadius: BorderRadius.circular(ShodashaTheme.radiusLg),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Row(
                  children: [
                    CircleAvatar(
                      radius: 20,
                      backgroundColor: payment.isPaid
                          ? ShodashaTheme.softBlueTintOf(context)
                          : (payment.isRefund
                                ? ShodashaTheme.warningTintOf(context)
                                : ShodashaTheme.bgOf(context)),
                      child: Icon(
                        payment.isPaid
                            ? Icons.check_circle_outline
                            : (payment.isRefund ? Icons.undo : Icons.payment),
                        size: 20,
                        color: payment.isPaid
                            ? accent
                            : (payment.isRefund ? warningInk : muted),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            formatInr(payment.amountPaise),
                            style: TextStyle(
                              fontWeight: FontWeight.w900,
                              fontSize: 18,
                              color: ink,
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                          Text(
                            payment.method,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 12,
                              color: muted,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 4,
                ),
                decoration: BoxDecoration(
                  color: pillBg,
                  borderRadius: BorderRadius.circular(ShodashaTheme.radiusSm),
                ),
                child: Text(
                  pillText,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w800,
                    color: pillFg,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Divider(height: 1, color: ShodashaTheme.borderOf(context)),
          const SizedBox(height: 10),
          if (payment.jarsCount > 0 || payment.depositPaise > 0) ...[
            Wrap(
              spacing: 12,
              runSpacing: 4,
              alignment: WrapAlignment.spaceBetween,
              children: [
                if (payment.jarsCount > 0)
                  Text(
                    '${payment.jarsCount} jars delivered',
                    style: TextStyle(
                      fontSize: 13,
                      color: muted,
                    ),
                  ),
                if (payment.depositPaise > 0)
                  Text(
                    'Deposit: ${formatInr(payment.depositPaise)}',
                    style: TextStyle(
                      fontSize: 13,
                      color: ink,
                      fontWeight: FontWeight.w700,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 6),
          ],
          Row(
            children: [
              if (payment.providerRef.isNotEmpty)
                Expanded(
                  child: Text(
                    'Ref: ${payment.providerRef}',
                    style: TextStyle(
                      fontSize: 11,
                      color: muted,
                    ),
                    overflow: TextOverflow.ellipsis,
                  ),
                )
              else
                const Spacer(),
              const SizedBox(width: 8),
              Flexible(
                flex: 0,
                child: Text(
                  date,
                  style: TextStyle(
                    fontSize: 11,
                    color: muted,
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _CapNote extends StatelessWidget {
  const _CapNote();

  @override
  Widget build(BuildContext context) {
    final muted = ShodashaTheme.mutedOf(context);
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: ShodashaTheme.bgOf(context),
        border: Border.all(color: ShodashaTheme.borderOf(context)),
        borderRadius: BorderRadius.circular(ShodashaTheme.radiusSm),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.info_outline, size: 18, color: muted),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              'Showing the latest 50 payments. Older receipts are not '
              'available in the app yet — contact support at $kSupportPhone '
              'if you need one.',
              style: TextStyle(fontSize: 12, color: muted),
            ),
          ),
        ],
      ),
    );
  }
}

class _EmptyState extends StatelessWidget {
  const _EmptyState();

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            CircleAvatar(
              radius: 32,
              backgroundColor: ShodashaTheme.softBlueTintOf(context),
              child: Icon(
                Icons.receipt_long_outlined,
                size: 32,
                color: ShodashaTheme.blueAccentOf(context),
              ),
            ),
            const SizedBox(height: 16),
            Text(
              'No payments yet',
              style: TextStyle(
                fontWeight: FontWeight.w800,
                fontSize: 16,
                color: ShodashaTheme.inkOf(context),
              ),
            ),
            const SizedBox(height: 6),
            Text(
              'Your UPI and cash payments and deposit refunds will appear here.',
              style: TextStyle(
                color: ShodashaTheme.mutedOf(context),
                fontSize: 13,
              ),
              textAlign: TextAlign.center,
            ),
          ],
        ),
      ),
    );
  }
}

class _ErrorState extends StatelessWidget {
  const _ErrorState({
    required this.message,
    required this.onRetry,
    this.onSignIn,
  });

  final String message;
  final Future<void> Function() onRetry;
  final VoidCallback? onSignIn;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.xl),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.error_outline_rounded,
              size: 48,
              color: ShodashaTheme.dangerInkOf(context),
            ),
            const SizedBox(height: AppSpacing.md),
            Text(
              message,
              style: TextStyle(
                color: ShodashaTheme.mutedOf(context),
                fontSize: 14,
              ),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: AppSpacing.lg),
            if (onSignIn != null) ...[
              AppButton(
                label: 'Sign in',
                kind: AppButtonKind.primary,
                onPressed: onSignIn,
              ),
              const SizedBox(height: AppSpacing.sm),
            ],
            AppButton(
              label: 'Try again',
              kind: AppButtonKind.secondary,
              onPressed: () => onRetry(),
            ),
          ],
        ),
      ),
    );
  }
}

String _titleCase(String value) =>
    value.isEmpty ? value : value[0].toUpperCase() + value.substring(1);
