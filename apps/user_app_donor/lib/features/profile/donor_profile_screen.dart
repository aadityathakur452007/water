// Donor profile screen, backed by GET /auth/me. The donor version hardcoded
// "Rahul Sharma", a fake order count and a local notification list. Here the
// identity comes from the profile controller; the only unread state shown is
// derived from real orders/subscriptions by the notifications screen.

import 'package:material_ui/material_ui.dart';

import 'package:shodasha_ui/shodasha_ui.dart';

import '../../shared/ui/app_card.dart';
import '../../shared/ui/app_state_view.dart';
import '../addresses/address_screen.dart';
import '../auth/auth_controller.dart';
import '../legal/privacy_policy_screen.dart';
import 'edit_profile_sheet.dart';
import 'profile_controller.dart';

class DonorProfileScreen extends StatefulWidget {
  const DonorProfileScreen({
    super.key,
    required this.auth,
    required this.controller,
    required this.addressController,
    required this.orderCount,
    required this.onOpenWallet,
    required this.onOpenNotifications,
    required this.onOpenSupport,
    required this.onOpenSubscriptions,
  });

  final AuthController auth;
  final ProfileController controller;
  final AddressController addressController;
  final int orderCount;
  final VoidCallback onOpenWallet;
  final VoidCallback onOpenNotifications;
  final VoidCallback onOpenSupport;
  final VoidCallback onOpenSubscriptions;

  @override
  State<DonorProfileScreen> createState() => _DonorProfileScreenState();
}

class _DonorProfileScreenState extends State<DonorProfileScreen> {
  bool _loggingOut = false;

  @override
  void initState() {
    super.initState();
    if (widget.controller.status == ProfileStatus.initial) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) widget.controller.load();
      });
    }
  }

  Future<void> _refresh() async {
    await Future.wait([
      widget.controller.load(),
      widget.addressController.load(),
    ]);
  }

  Future<void> _edit() async {
    final saved = await showAppSheet<bool>(
      context: context,
      enableDrag: false,
      builder: (_) => EditProfileSheet(controller: widget.controller),
    );
    if (saved == true && mounted) {
      showAppToast(context, 'Profile updated', tone: AppToastTone.success);
    }
  }

  Future<void> _openAddresses() async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => AddressScreen(controller: widget.addressController),
      ),
    );
    if (mounted) await widget.addressController.load();
  }

  Future<void> _logout() async {
    if (_loggingOut) return;
    final ok = await showConfirmSheet(
      context: context,
      title: 'Log out?',
      message:
          'You will need your mobile number and password to sign in again.',
      confirmLabel: 'Log out',
      cancelLabel: 'Cancel',
      destructive: true,
    );
    if (ok != true || !mounted) return;
    setState(() => _loggingOut = true);
    await widget.auth.logout();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: ShodashaTheme.bg,
      body: SafeArea(
        bottom: false,
        child: Column(
          children: [
            SkyWaterPageHeader(
              title: 'Profile',
              trailing: WaterBubbleIconButton(
                icon: AppIcons.sync,
                tooltip: 'Refresh profile',
                onPressed: _refresh,
              ),
            ),
            Expanded(
              child: ListenableBuilder(
                listenable: Listenable.merge([
                  widget.controller,
                  widget.addressController,
                ]),
                builder: (context, _) {
                  final user = widget.controller.user;
                  final name = _text(user, 'name');
                  final phone = _text(user, 'phone');
                  final email = _text(user, 'email');
                  final addresses = widget.addressController.items.length;
                  final initials = _initials(name.isEmpty ? 'Shodasha' : name);
                  final loading =
                      user == null &&
                      (widget.controller.status == ProfileStatus.initial ||
                          widget.controller.status == ProfileStatus.loading);
                  final loadFailed =
                      user == null &&
                      widget.controller.status == ProfileStatus.error;

                  return RefreshIndicator(
                    onRefresh: _refresh,
                    child: Scrollbar(
                      child: ListView(
                        physics: const AlwaysScrollableScrollPhysics(),
                        padding: EdgeInsets.fromLTRB(
                          24,
                          0,
                          24,
                          MediaQuery.viewPaddingOf(context).bottom + 92,
                        ),
                        children: [
                          if (loading)
                            const _ProfileSkeleton()
                          else if (loadFailed)
                            _ProfileError(
                              message:
                                  widget.controller.errorMessage ??
                                  'Could not load your profile.',
                              onRetry: _refresh,
                            )
                          else
                            Container(
                              padding: const EdgeInsets.all(AppSpacing.lg),
                              decoration: BoxDecoration(
                                color: ShodashaTheme.surface,
                                borderRadius: BorderRadius.circular(
                                  ShodashaTheme.radius,
                                ),
                                border: Border.all(color: ShodashaTheme.border),
                              ),
                              child: Column(
                                children: [
                                  Row(
                                    children: [
                                      Semantics(
                                        label: 'Profile avatar for $name',
                                        child: CircleAvatar(
                                          radius: 32,
                                          backgroundColor: ShodashaTheme.blue
                                              .withValues(alpha: 0.12),
                                          child: Text(
                                            initials,
                                            style: const TextStyle(
                                              fontSize: 22,
                                              fontWeight: FontWeight.w900,
                                              color: ShodashaTheme.blue,
                                            ),
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 14),
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Text(
                                              name.isEmpty
                                                  ? 'Your profile'
                                                  : name,
                                              style: const TextStyle(
                                                fontSize: 18,
                                                fontWeight: FontWeight.w700,
                                                letterSpacing: -0.2,
                                                color: ShodashaTheme.ink,
                                              ),
                                            ),
                                            if (phone.isNotEmpty) ...[
                                              const SizedBox(height: 4),
                                              Text(
                                                phone,
                                                style: const TextStyle(
                                                  fontSize: 12,
                                                  color: ShodashaTheme.muted,
                                                ),
                                              ),
                                            ],
                                            if (email.isNotEmpty)
                                              Text(
                                                email,
                                                style: const TextStyle(
                                                  fontSize: 12,
                                                  color: ShodashaTheme.muted,
                                                ),
                                              ),
                                          ],
                                        ),
                                      ),
                                      IconButton(
                                        tooltip: 'Edit profile',
                                        onPressed: _edit,
                                        icon: const Icon(
                                          Icons.edit_outlined,
                                          color: ShodashaTheme.blue,
                                        ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: AppSpacing.lg),
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 14,
                                      vertical: 12,
                                    ),
                                    decoration: BoxDecoration(
                                      color: ShodashaTheme.blue.withValues(
                                        alpha: 0.06,
                                      ),
                                      borderRadius: BorderRadius.circular(
                                        ShodashaTheme.radiusSm,
                                      ),
                                    ),
                                    child: Row(
                                      mainAxisAlignment:
                                          MainAxisAlignment.spaceAround,
                                      children: [
                                        _stat('${widget.orderCount}', 'Orders'),
                                        Container(
                                          height: 28,
                                          width: 1,
                                          color: ShodashaTheme.border,
                                        ),
                                        _stat('$addresses', 'Addresses'),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          if (widget.controller.status == ProfileStatus.error &&
                              user != null) ...[
                            const SizedBox(height: AppSpacing.md),
                            AppBanner.stale(
                              message:
                                  widget.controller.errorMessage ??
                                  'Could not refresh your profile.',
                              onRetry: _refresh,
                            ),
                          ],
                          const SizedBox(height: AppSpacing.xl),
                          const Text(
                            'Account',
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                              color: ShodashaTheme.muted,
                            ),
                          ),
                          const SizedBox(height: AppSpacing.sm),
                          _menuTile(
                            icon: AppIcons.mapPin,
                            iconColor: InkHues.blue,
                            title: 'Saved addresses',
                            subtitle: addresses == 0
                                ? 'Add a delivery address'
                                : '$addresses saved',
                            onTap: _openAddresses,
                          ),
                          _menuTile(
                            icon: AppIcons.bell,
                            iconColor: InkHues.amber,
                            title: 'Notifications',
                            subtitle: 'Order and subscription updates',
                            onTap: widget.onOpenNotifications,
                          ),
                          const SizedBox(height: AppSpacing.xl),
                          const Text(
                            'Help & legal',
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                              color: ShodashaTheme.muted,
                            ),
                          ),
                          const SizedBox(height: AppSpacing.sm),
                          _menuTile(
                            icon: AppIcons.support,
                            iconColor: InkHues.violet,
                            title: 'Help & support',
                            subtitle: 'Call, WhatsApp or raise a complaint',
                            onTap: widget.onOpenSupport,
                          ),
                          _menuTile(
                            icon: AppIcons.droplets,
                            iconColor: InkHues.cyan,
                            title: 'Water quality',
                            subtitle: 'RO + UV + Ozone · 20L sealed jars',
                            onTap: () => _showQuality(),
                          ),
                          _menuTile(
                            icon: AppIcons.shield,
                            iconColor: InkHues.green,
                            title: 'Privacy Policy & Terms',
                            subtitle:
                                'DPDP Act 2023 · Data security · Grievance',
                            onTap: () => PrivacyPolicyScreen.open(
                              context,
                              onRequestDeletion: widget.controller.requestAccountDeletion,
                              onDeleted: () {
                                widget.auth.logout();
                              },
                            ),
                          ),
                          const SizedBox(height: AppSpacing.xl),
                          AppButton(
                            label: _loggingOut ? 'Logging out…' : 'Log out',
                            kind: AppButtonKind.danger,
                            icon: AppIcons.logout,
                            busy: _loggingOut,
                            onPressed: _logout,
                          ),
                          const SizedBox(height: AppSpacing.md),
                          const Center(
                            child: Text(
                              'Shodasha · Version 1.0.0 (1)',
                              style: TextStyle(
                                fontSize: 12,
                                color: ShodashaTheme.muted,
                                fontFeatures: [FontFeature.tabularFigures()],
                              ),
                            ),
                          ),
                          const SizedBox(height: AppSpacing.xl),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _showQuality() {
    showAppSheet<void>(
      context: context,
      expandable: false,
      builder: (ctx) => AppSheet(
        title: 'Water quality',
        onClose: () => Navigator.of(ctx).pop(),
        footer: AppButton(
          label: 'Close',
          kind: AppButtonKind.secondary,
          onPressed: () => Navigator.of(ctx).pop(),
        ),
        child: const Text(
          'RO + UV purified. Batch tested daily.',
          style: TextStyle(height: 1.5, fontSize: 14, color: ShodashaTheme.ink),
        ),
      ),
    );
  }

  Widget _stat(String value, String label) {
    return Column(
      children: [
        Text(
          value,
          style: const TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.w800,
            color: ShodashaTheme.blue,
          ),
        ),
        const SizedBox(height: 2),
        Text(
          label,
          style: const TextStyle(fontSize: 12, color: ShodashaTheme.muted),
        ),
      ],
    );
  }

  Widget _menuTile({
    required IconData icon,
    required Color iconColor,
    required String title,
    required String subtitle,
    required VoidCallback onTap,
  }) {
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.sm),
      child: AppCard(
        onTap: onTap,
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.md,
          vertical: AppSpacing.sm,
        ),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: ShodashaTheme.minTarget),
          child: Row(
            children: [
              InkSurface(
                padding: const EdgeInsets.all(10),
                borderRadius: BorderRadius.circular(12),
                child: AppIcon(icon, color: iconColor, size: 20),
              ),
              const SizedBox(width: AppSpacing.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Text(
                      title,
                      style: const TextStyle(
                        fontWeight: FontWeight.w700,
                        fontSize: 14,
                        color: ShodashaTheme.ink,
                      ),
                    ),
                    const SizedBox(height: 1),
                    Text(
                      subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 12,
                        color: ShodashaTheme.muted,
                      ),
                    ),
                  ],
                ),
              ),
              const Icon(
                Icons.chevron_right_rounded,
                color: ShodashaTheme.muted,
                size: 22,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ProfileSkeleton extends StatelessWidget {
  const _ProfileSkeleton();

  @override
  Widget build(BuildContext context) {
    Widget box(double width, double height) => Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        color: ShodashaTheme.skeleton,
        borderRadius: BorderRadius.circular(8),
      ),
    );

    return Container(
      padding: const EdgeInsets.all(AppSpacing.lg),
      decoration: BoxDecoration(
        color: ShodashaTheme.surface,
        borderRadius: BorderRadius.circular(ShodashaTheme.radius),
        border: Border.all(color: ShodashaTheme.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 64,
                height: 64,
                decoration: const BoxDecoration(
                  color: ShodashaTheme.skeleton,
                  shape: BoxShape.circle,
                ),
              ),
              const SizedBox(width: 14),
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  box(150, 16),
                  const SizedBox(height: 8),
                  box(110, 12),
                ],
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.lg),
          box(double.infinity, 42),
        ],
      ),
    );
  }
}

class _ProfileError extends StatelessWidget {
  const _ProfileError({required this.message, required this.onRetry});

  final String message;
  final Future<void> Function() onRetry;

  @override
  Widget build(BuildContext context) {
    return AppStateView.error(
      title: 'Profile unavailable',
      message: message,
      onRetry: onRetry,
    );
  }
}

String _text(Map<String, dynamic>? user, String key) {
  final value = user?[key];
  return value is String ? value.trim() : '';
}

String _initials(String name) {
  final parts = name.trim().split(RegExp(r'\s+'));
  final letters = parts.where((p) => p.isNotEmpty).take(2).map((p) => p[0]);
  return letters.join().toUpperCase();
}
