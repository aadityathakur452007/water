// Privacy Policy & account deletion for the rider app (055).
// Short-form counterpart of the donor privacy page: same deletion contract
// (20-day grace, fresh login cancels, settled blockers first).

import 'package:material_ui/material_ui.dart';

import 'package:shodasha_core/shodasha_core.dart' show friendlyErrorText;
import 'package:shodasha_ui/shodasha_ui.dart';

class PrivacyPolicyScreen extends StatelessWidget {
  const PrivacyPolicyScreen({super.key, this.onRequestDeletion, this.onDeleted});

  /// POST /account/deletion-request action. Null hides the in-app request.
  final Future<Map<String, dynamic>> Function()? onRequestDeletion;

  /// Called after a successful request (shift signs the rider out).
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
    return Scaffold(
      backgroundColor: ShodashaTheme.bgOf(context),
      appBar: AppBar(
        backgroundColor: ShodashaTheme.surfaceOf(context),
        foregroundColor: ShodashaTheme.inkOf(context),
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
          'Privacy Policy',
          style: TextStyle(fontSize: 18, color: ShodashaTheme.inkOf(context)),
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
                  'Rider profile (name, phone, assigned vendor), your duty '
                  'state, delivery stops assigned to you, and cash collected '
                  'on deliveries. Your live location is recorded only while '
                  'you are on duty during a shift, so your vendor can track '
                  'deliveries. We never sell data or use it for advertising.',
            ),
            const SizedBox(height: AppSpacing.md),
            _section(
              context,
              title: '2. Security',
              body:
                  'Data is encrypted in transit (TLS) and at rest. You see '
                  'only stops assigned to your shift — no other riders\' or '
                  'customers\' billing history.',
            ),
            const SizedBox(height: AppSpacing.md),
            _section(
              context,
              title: '3. Account deletion',
              body:
                  'Request deletion in-app below. Deletion completes 20 days '
                  'after your request unless you sign in again before then — '
                  'signing in cancels it. Before requesting: go off duty and '
                  'finish pending stops. At deletion your sign-in details, '
                  'rider profile and sessions are deleted. An anonymized '
                  'record of amounts billed on your deliveries is kept so '
                  'our accounts stay reconcilable.',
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
              color: ShodashaTheme.inkOf(context),
            ),
          ),
          const SizedBox(height: AppSpacing.sm),
          Text(
            body,
            style: TextStyle(
              fontSize: 13,
              height: 1.45,
              color: ShodashaTheme.inkOf(context),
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
                        'again before then. Go off duty and finish pending stops '
                        'first.',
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
