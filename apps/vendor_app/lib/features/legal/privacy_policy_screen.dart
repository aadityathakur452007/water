// Privacy Policy & account deletion for the vendor (partner) app (055).
// Short-form counterpart of the donor privacy page: same deletion contract
// (20-day grace, fresh login cancels, settled blockers first).

import 'package:material_ui/material_ui.dart';

import 'package:shodasha_core/shodasha_core.dart' show friendlyErrorText;
import 'package:shodasha_ui/shodasha_ui.dart';

import '../../core/vendor_locale.dart';

class PrivacyPolicyScreen extends StatelessWidget {
  const PrivacyPolicyScreen({super.key, this.onRequestDeletion, this.onDeleted});

  /// POST /account/deletion-request action. Null hides the in-app request
  /// (signed-out contexts keep the Grievance Cell email path).
  final Future<Map<String, dynamic>> Function()? onRequestDeletion;

  /// Called after a successful request (profile signs the vendor out).
  final VoidCallback? onDeleted;

  static Future<void> open(
    BuildContext context, {
    Future<Map<String, dynamic>> Function()? onRequestDeletion,
    VoidCallback? onDeleted,
  }) {
    return Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => PrivacyPolicyScreen(
          onRequestDeletion: onRequestDeletion,
          onDeleted: onDeleted,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final ink = ShodashaTheme.inkOf(context);
    return Scaffold(
      backgroundColor: ShodashaTheme.bgOf(context),
      appBar: AppBar(
        backgroundColor: ShodashaTheme.surfaceOf(context),
        foregroundColor: ink,
        leading: IconButton(
          constraints: const BoxConstraints(
            minWidth: ShodashaTheme.minTarget,
            minHeight: ShodashaTheme.minTarget,
          ),
          tooltip: 'Back',
          icon: const Icon(Icons.arrow_back_ios_new_rounded, size: 20),
          onPressed: () => Navigator.of(context).pop(),
        ),
        title: Text(
          vtr('गोपनीयता नीति', 'Privacy Policy'),
          style: TextStyle(fontSize: 18, color: ink),
        ),
      ),
      body: Scrollbar(
        child: ListView(
          padding: EdgeInsets.fromLTRB(
            AppSpacing.lg,
            AppSpacing.lg,
            AppSpacing.lg,
            BottomPadding.of(context, minimum: 28),
          ),
          children: [
            _section(
              context,
              title: '1. Data we collect',
              body:
                  'Shop profile (name, phone, optional email, address, hours, '
                  'pincodes), app device ID and push notification token, the '
                  'riders and customers you manage (names, phones, addresses, GPS '
                  'pins), orders and stops, cash dues pickup requests, and cash '
                  'custody (cash in hand) for reconciliation. Rider live GPS '
                  'location is shared with you while a rider is on duty during a '
                  'shift. We never sell data or use it for advertising.',
            ),
            const SizedBox(height: AppSpacing.md),
            _section(
              context,
              title: '2. Security',
              body:
                  'Data is encrypted in transit (TLS) and at rest on Cloudflare’s '
                  'global edge network (Workers, Durable Objects, KV, Queues) and '
                  'Asia-Pacific (APAC) D1 databases. Third-party services used for '
                  'app operation include Cloudflare (hosting/routing), Google / '
                  'Firebase Cloud Messaging (alerts), Carto & OpenStreetMap (map '
                  'tiles), OSRM (route paths), and SMS/WhatsApp providers where '
                  'enabled. Access is role-based across vendors, riders, and customers.',
            ),
            const SizedBox(height: AppSpacing.md),
            _section(
              context,
              title: '3. Account deletion',
              body:
                  'Request deletion in-app below. Deletion completes 20 days '
                  'after your request unless you sign in again before then — '
                  'signing in cancels it. Before requesting: hand over cash '
                  'in hand, remove or reassign active riders, and finish or '
                  'cancel open deliveries. At deletion your sign-in details, '
                  'shop profile and sessions are deleted, and your customers '
                  'and riders become unassigned. An anonymized record of '
                  'amounts billed is kept so our accounts stay reconcilable.',
            ),
            const SizedBox(height: AppSpacing.md),
            _section(
              context,
              title: '4. Grievance officer',
              body:
                  'Data Protection & Grievance Cell, Shodasha Mineral Waters '
                  'Pvt. Ltd., Bhopal, Madhya Pradesh - 462001.\n'
                  'Email: shodashacontact@gmail.com\n'
                  'Acknowledgment within 48 hours; resolution within 30 days.',
            ),
            const SizedBox(height: AppSpacing.xl),
            AppButton(
              label: 'Request Account & Data Deletion',
              kind: AppButtonKind.secondary,
              icon: Icons.delete_outline_rounded,
              onPressed: () => _showDeletionSheet(context),
            ),
            const SizedBox(height: AppSpacing.xxl),
          ],
        ),
      ),
    );
  }

  Widget _section(
    BuildContext context, {
    required String title,
    required String body,
  }) {
    final ink = ShodashaTheme.inkOf(context);
    return Container(
      padding: const EdgeInsets.all(AppSpacing.lg),
      decoration: BoxDecoration(
        color: ShodashaTheme.surfaceOf(context),
        borderRadius: BorderRadius.circular(ShodashaTheme.radius),
        border: Border.all(color: ShodashaTheme.borderOf(context)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w700,
              color: ink,
            ),
          ),
          const SizedBox(height: AppSpacing.sm),
          Text(
            body,
            style: TextStyle(
              fontSize: 13,
              height: 1.45,
              color: ink,
            ),
          ),
        ],
      ),
    );
  }

  void _showDeletionSheet(BuildContext context) {
    showAppSheet<void>(
      context: context,
      expandable: false,
      builder: (_) => _DeletionSheet(
        onRequestDeletion: onRequestDeletion,
        onDeleted: onDeleted,
      ),
    );
  }
}

class _DeletionSheet extends StatefulWidget {
  const _DeletionSheet({this.onRequestDeletion, this.onDeleted});

  final Future<Map<String, dynamic>> Function()? onRequestDeletion;
  final VoidCallback? onDeleted;

  @override
  State<_DeletionSheet> createState() => _DeletionSheetState();
}

class _DeletionSheetState extends State<_DeletionSheet> {
  bool _busy = false;
  String? _error;
  String? _scheduledFor;

  static const _months = [
    'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
    'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
  ];

  String _fmtDate(Object? raw) {
    final dt = DateTime.tryParse('${raw ?? ''}')?.toLocal();
    if (dt == null) return 'in 20 days';
    return '${dt.day} ${_months[dt.month - 1]} ${dt.year}';
  }

  Future<void> _request() async {
    final action = widget.onRequestDeletion;
    if (action == null || _busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final res = await action();
      if (!mounted) return;
      setState(() => _scheduledFor = _fmtDate(res['purge_after']));
    } catch (e) {
      if (!mounted) return;
      setState(
        () => _error = friendlyErrorText(e, fallback: 'Could not schedule deletion. Try again.'),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final signedIn = widget.onRequestDeletion != null;
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(AppSpacing.xl),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Delete Account & Data',
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.w700,
                color: ShodashaTheme.inkOf(context),
              ),
            ),
            const SizedBox(height: AppSpacing.md),
            Text(
              _scheduledFor != null
                  ? 'Deletion scheduled for $_scheduledFor. '
                        'Sign in again before then and the request is cancelled.'
                  : 'Deletion completes 20 days after your request unless you sign in '
                        'again before then. Hand over cash in hand, remove or '
                        'reassign active riders, and finish open deliveries first. '
                        'Your customers and riders become unassigned at deletion.',
              style: TextStyle(
                fontSize: 13,
                height: 1.45,
                color: ShodashaTheme.inkOf(context),
              ),
            ),
            if (!signedIn && _scheduledFor == null) ...[
              const SizedBox(height: AppSpacing.md),
              Text(
                'To proceed, submit an erasure request to our Grievance Cell at '
                'shodashacontact@gmail.com with your registered phone number.',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: ShodashaTheme.blueAccentOf(context),
                ),
              ),
            ],
            if (_error != null) ...[
              const SizedBox(height: AppSpacing.md),
              Text(
                _error!,
                style: TextStyle(
                  fontSize: 13,
                  height: 1.45,
                  fontWeight: FontWeight.w600,
                  color: ShodashaTheme.dangerInkOf(context),
                ),
              ),
            ],
            const SizedBox(height: AppSpacing.xl),
            if (signedIn && _scheduledFor == null)
              AppButton(
                label: 'Request deletion',
                kind: AppButtonKind.danger,
                busy: _busy,
                busyLabel: 'Scheduling…',
                onPressed: _busy ? null : _request,
              )
            else
              AppButton(
                label: 'Close',
                kind: AppButtonKind.secondary,
                onPressed: () {
                  Navigator.of(context).pop();
                  if (_scheduledFor != null) widget.onDeleted?.call();
                },
              ),
          ],
        ),
      ),
    );
  }
}
