// Privacy Policy and Legal Terms screen for Shodasha Mineral Waters.
// Formulated in strict compliance with the Digital Personal Data Protection
// Act, 2023 (DPDP Act), IT SPDI Rules 2011, and CERT-In Cyber Directions 2022.

import 'package:material_ui/material_ui.dart';

import 'package:shodasha_ui/shodasha_ui.dart';

import '../../core/api_client.dart';

class PrivacyPolicyScreen extends StatelessWidget {
  const PrivacyPolicyScreen({
    super.key,
    this.onRequestDeletion,
    this.onDeleted,
  });

  /// Signed-in request action (055). Null on the signed-out login entry point,
  /// where the sheet falls back to the Grievance Cell email path.
  final Future<Map<String, dynamic>> Function()? onRequestDeletion;

  /// Called after a successful request (profile signs the user out).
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
        elevation: 0,
        scrolledUnderElevation: 0,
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
          'Privacy Policy & Terms',
          style: TextStyle(
            fontWeight: FontWeight.w700,
            fontSize: 18,
            color: ShodashaTheme.inkOf(context),
          ),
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
            _complianceBanner(context),
            const SizedBox(height: AppSpacing.md),
            _quickSummaryCard(context),
            const SizedBox(height: AppSpacing.md),
            _policySection(
              context,
              icon: Icons.inventory_2_outlined,
              title: '1. Data We Collect & Purpose Limitation',
              tag: 'DPDP ACT SEC 5 & 6',
              body:
                  'We only collect information strictly required to fulfill your '
                  'water deliveries and maintain reusable jar inventory:\n\n'
                  '• Mobile Number, Name & Optional Email: For account sign-in, '
                  'delivery coordination, household invites, and service updates.\n'
                  '• Delivery Address & Map Pin Coordinates (GPS): To verify '
                  'serviceability and locate your doorstep accurately.\n'
                  '• Referral & Household Numbers: Optional friend mobile numbers '
                  'entered for referrals or household member invites.\n'
                  '• Order, Dues & Jar Ledger: To track bottles delivered, empty '
                  'or damaged jars, and cash dues settlements.\n'
                  '• App Device ID & Notification Token: App-generated device ID '
                  'for security/rate-limiting and push tokens when alerts are enabled.\n\n'
                  'We never sell your data, show third-party ads, or track your '
                  'activity outside Shodasha delivery operations.',
            ),
            const SizedBox(height: AppSpacing.md),
            _policySection(
              context,
              icon: Icons.lock_outline_rounded,
              title: '2. Data Storage & Security Safeguards',
              tag: 'AES-256 · TLS 1.3',
              body:
                  'All personal information is protected with TLS encryption in '
                  'transit and encrypted cloud storage at rest.\n\n'
                  'Infrastructure & Transfers: Requests are processed over '
                  'Cloudflare’s global edge network (Workers, Durable Objects, KV, '
                  'and Queues) with primary D1 databases hosted in the '
                  'Asia-Pacific (APAC) region — data may traverse global edge nodes.\n\n'
                  'Third-Party Processors: Depending on the features you use, '
                  'limited data is shared with Cloudflare (API hosting, database, '
                  'and security), Google / Firebase Cloud Messaging (push delivery), '
                  'Carto & OpenStreetMap (map tile requests), OSRM (anonymized '
                  'coordinates for route geometry), and SMS or WhatsApp messaging '
                  'providers (when delivery alerts are enabled).\n\n'
                  'Role-Based Access Control (RBAC): Delivery riders can only see '
                  'the name, address, and phone number of stops assigned to their '
                  'current shift, with zero access to other users’ records.',
            ),
            const SizedBox(height: AppSpacing.md),
            _policySection(
              context,
              icon: Icons.shield_outlined,
              title: '3. Data Breach & Incident Response',
              tag: 'CERT-IN & DPDP ACT SEC 8(6)',
              body:
                  'Shodasha adheres to strict incident handling policies. In the '
                  'unlikely event of any unauthorized data access or security incident:\n\n'
                  '• 6-Hour Reporting: We immediately notify the Indian Computer '
                  'Emergency Response Team (CERT-In) within 6 hours of discovery.\n'
                  '• User Breach Notification: We inform every affected user and '
                  'the Data Protection Board of India without delay, detailing the '
                  'nature of the incident, data impacted, mitigation taken, and '
                  'recommended safety steps.\n'
                  '• Zero Cover-Up Guarantee: We believe in complete transparency '
                  'and proactive security containment.',
            ),
            const SizedBox(height: AppSpacing.md),
            _policySection(
              context,
              icon: Icons.assignment_return_outlined,
              title: '4. ₹650 Reusable Jar Asset Terms',
              tag: 'REUSABLE CONTAINER RULES',
              body:
                  'Shodasha delivers water in premium 20L food-grade polycarbonate '
                  'jars without charging advance deposit for convenience.\n\n'
                  '• Empty Jar Return: Empty jars remain the property of Shodasha '
                  'and must be returned to the delivery partner on the next order.\n'
                  '• Damage or Loss Charge: If a jar is physically cracked, broken, '
                  'contaminated, or lost/unreturned, a replacement charge of ₹650 '
                  'per jar will be billed to your account.\n'
                  '• Explicit Agreement: You are prompted to confirm this agreement '
                  'on each order checkout.',
            ),
            const SizedBox(height: AppSpacing.md),
            _policySection(
              context,
              icon: Icons.person_outline_rounded,
              title: '5. Your Rights as a Data Principal',
              tag: 'DPDP ACT SEC 11-13',
              body:
                  'Under Indian law, you have full control over your personal data:\n\n'
                  '• Right to Access: View your addresses, orders, and wallet balance '
                  'anytime in-app.\n'
                  '• Right to Correction: Edit your name, email and delivery '
                  'addresses directly from the Profile section.\n'
                  '• Right to Erasure: Request deletion in-app below. Deletion '
                  'completes 20 days after your request unless you sign in again '
                  'before then — signing in cancels it. Outstanding dues, '
                  'unreturned jars and advance credit must be settled first. '
                  'Your name, phone, addresses and sign-in details are deleted; '
                  'an anonymized record of amounts billed is kept so our '
                  'accounts stay reconcilable.',
            ),
            const SizedBox(height: AppSpacing.md),
            _policySection(
              context,
              icon: Icons.support_agent_outlined,
              title: '6. Grievance Redressal Officer',
              tag: 'STATUTORY REDRESSAL',
              body:
                  'If you have any questions, feedback, or data privacy complaints, '
                  'contact our designated Grievance Officer:\n\n'
                  'Officer: Data Protection & Grievance Cell\n'
                  'Entity: Shodasha Mineral Waters Pvt. Ltd.\n'
                  'Location: Bhopal, Madhya Pradesh, India - 462001\n'
                  'Email: shodashacontact@gmail.com\n\n'
                  'Acknowledgment: Within 48 hours.\n'
                  'Resolution: Within 30 days under Indian IT & DPDP rules.',
            ),
            const SizedBox(height: AppSpacing.xl),
            AppButton(
              label: 'Request Account & Data Deletion',
              kind: AppButtonKind.secondary,
              icon: Icons.delete_outline_rounded,
              onPressed: () => _showAccountDeletionSheet(context),
            ),
            const SizedBox(height: AppSpacing.xxl),
          ],
        ),
      ),
    );
  }

  Widget _complianceBanner(BuildContext context) {
    final accent = ShodashaTheme.blueAccentOf(context);
    return Container(
      padding: const EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(
        color: ShodashaTheme.softBlueTintOf(context),
        borderRadius: BorderRadius.circular(ShodashaTheme.radius),
        border: Border.all(color: accent.withValues(alpha: 0.30)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            Icons.verified_user_rounded,
            color: accent,
            size: 22,
          ),
          const SizedBox(width: AppSpacing.sm),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'DPDP Act 2023 Compliant',
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                    color: accent,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  'Your data is protected under Indian privacy laws. We collect '
                  'only what is necessary and never monetize your data.',
                  style: TextStyle(
                    fontSize: 12,
                    height: 1.4,
                    color: ShodashaTheme.inkOf(context),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _quickSummaryCard(BuildContext context) {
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
            'Privacy at a Glance',
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w700,
              color: ShodashaTheme.inkOf(context),
            ),
          ),
          const SizedBox(height: AppSpacing.sm),
          _summaryPoint(
            context,
            Icons.check_circle_outline,
            'Zero data selling or third-party ads',
          ),
          _summaryPoint(
            context,
            Icons.check_circle_outline,
            'Strictly limited to water delivery logistics',
          ),
          _summaryPoint(
            context,
            Icons.check_circle_outline,
            'Encrypted in transit (TLS 1.3) & at rest',
          ),
          _summaryPoint(
            context,
            Icons.check_circle_outline,
            'Full right to edit or erase your data',
          ),
        ],
      ),
    );
  }

  Widget _summaryPoint(BuildContext context, IconData icon, String text) {
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 16, color: ShodashaTheme.blueAccentOf(context)),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              text,
              style: TextStyle(
                fontSize: 13,
                height: 1.3,
                color: ShodashaTheme.inkOf(context),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _policySection(
    BuildContext context, {
    required IconData icon,
    required String title,
    required String tag,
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
          Row(
            children: [
              Icon(icon, size: 18, color: ShodashaTheme.blueAccentOf(context)),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  title,
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                    color: ink,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
            decoration: BoxDecoration(
              color: ShodashaTheme.bgOf(context),
              borderRadius: BorderRadius.circular(4),
            ),
            child: Text(
              tag,
              style: TextStyle(
                fontSize: 10,
                fontWeight: FontWeight.w800,
                letterSpacing: 0.5,
                color: ShodashaTheme.mutedOf(context),
              ),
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

  void _showAccountDeletionSheet(BuildContext context) {
    showAppSheet<void>(
      context: context,
      expandable: false,
      builder: (_) => _AccountDeletionSheet(
        onRequestDeletion: onRequestDeletion,
        onDeleted: onDeleted,
      ),
    );
  }
}

/// 055 deletion sheet: signed-in users request in-app (20-day grace, fresh
/// login cancels); signed-out entry keeps the Grievance Cell email path.
class _AccountDeletionSheet extends StatefulWidget {
  const _AccountDeletionSheet({this.onRequestDeletion, this.onDeleted});

  final Future<Map<String, dynamic>> Function()? onRequestDeletion;
  final VoidCallback? onDeleted;

  @override
  State<_AccountDeletionSheet> createState() => _AccountDeletionSheetState();
}

class _AccountDeletionSheetState extends State<_AccountDeletionSheet> {
  bool _busy = false;
  String? _error;
  String? _scheduledFor;

  static const _months = [
    'Jan',
    'Feb',
    'Mar',
    'Apr',
    'May',
    'Jun',
    'Jul',
    'Aug',
    'Sep',
    'Oct',
    'Nov',
    'Dec',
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
        () => _error = friendlyErrorText(
          e,
          fallback: 'Could not schedule deletion. Try again.',
        ),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final signedIn = widget.onRequestDeletion != null;
    final dangerInk = ShodashaTheme.dangerInkOf(context);
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(AppSpacing.xl),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  Icons.warning_amber_rounded,
                  color: dangerInk,
                  size: 24,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Delete Account & Data',
                    style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w700,
                      color: ShodashaTheme.inkOf(context),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.md),
            Text(
              _scheduledFor != null
                  ? 'Deletion scheduled for $_scheduledFor. '
                        'Sign in again before then and the request is cancelled.'
                  : 'Under the DPDP Act 2023, you have the right to request erasure of '
                        'your personal data. Deletion completes 20 days after your '
                        'request unless you sign in again before then — signing in '
                        'cancels it. Dues, unreturned jars and advance credit must '
                        'be settled first.',
              style: TextStyle(
                fontSize: 13,
                height: 1.45,
                color: ShodashaTheme.inkOf(context),
              ),
            ),
            if (!signedIn && _scheduledFor == null) ...[
              const SizedBox(height: AppSpacing.md),
              Text(
                'To proceed, please submit an erasure request to our Grievance Cell '
                'at shodashacontact@gmail.com with your registered phone number.',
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
                  color: dangerInk,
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
