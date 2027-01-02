// Donor profile screen, backed by GET /auth/me. The donor version hardcoded
// "Rahul Sharma", a fake order count and a local notification list. Here the
// identity comes from the profile controller; the only unread state shown is
// derived from real orders/subscriptions by the notifications screen.

import 'package:material_ui/material_ui.dart';

import 'package:shodasha_ui/shodasha_ui.dart';

import '../../core/donor_locale.dart';
import '../../shared/ui/app_banner.dart';
import '../../shared/ui/app_card.dart';
import '../../shared/ui/app_state_view.dart';
import '../addresses/address_screen.dart';
import '../auth/auth_controller.dart';
import '../household/household.dart';
import '../legal/privacy_policy_screen.dart';
import 'edit_profile_sheet.dart';
import 'profile_controller.dart';

class DonorProfileScreen extends StatefulWidget {
  const DonorProfileScreen({
    super.key,
    required this.auth,
    required this.controller,
    required this.addressController,
    this.household,
    required this.orderCount,
    required this.onOpenWallet,
    required this.onOpenNotifications,
    required this.onOpenSupport,
    required this.onOpenSubscriptions,
    this.onOpenHousehold,
    this.onSignIn,
  });

  final AuthController auth;
  final ProfileController controller;
  final AddressController addressController;
  final HouseholdController? household;
  final int orderCount;
  final VoidCallback onOpenWallet;
  final VoidCallback onOpenNotifications;
  final VoidCallback onOpenSupport;
  final VoidCallback onOpenSubscriptions;
  final VoidCallback? onOpenHousehold;
  final VoidCallback? onSignIn;

  @override
  State<DonorProfileScreen> createState() => _DonorProfileScreenState();
}

class _DonorProfileScreenState extends State<DonorProfileScreen> {
  bool _loggedOut = false;

  bool get _isGuest =>
      widget.onSignIn != null &&
      !widget.auth.isAuthenticated &&
      widget.controller.user == null;

  @override
  void initState() {
    super.initState();
    if (!_isGuest && widget.controller.status == ProfileStatus.initial) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !_isGuest) widget.controller.load();
      });
    }
  }

  Future<void> _refresh() async {
    if (_isGuest) return;
    await Future.wait([
      widget.controller.load(),
      if (widget.household?.state.canViewAddresses ?? true)
        widget.addressController.load(),
      if (widget.household != null) widget.household!.load(),
    ]);
  }

  void _openHousehold() {
    if (widget.onOpenHousehold != null) {
      widget.onOpenHousehold!();
      return;
    }
    final hh = widget.household;
    if (hh == null) return;
    Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => HouseholdScreen(
          controller: hh,
          onSignedOutAfterLeave: () => widget.auth.logout(),
        ),
      ),
    );
  }

  Future<void> _edit() async {
    await showAppSheet<bool>(
      context: context,
      enableDrag: false,
      builder: (_) => EditProfileSheet(controller: widget.controller),
    );
  }

  Future<void> _openAddresses() async {
    if (_isGuest) {
      widget.onSignIn?.call();
      return;
    }
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => AddressScreen(controller: widget.addressController),
      ),
    );
    if (mounted) await widget.addressController.load();
  }

  Future<void> _logout() async {
    if (_loggedOut) return;
    final ok = await showConfirmSheet(
      context: context,
      title: 'Log out?',
      message:
          'You will need your mobile number and password to sign in again. '
          'Your orders and deposit stay safe on the server.',
      confirmLabel: 'Log out',
      cancelLabel: 'Cancel',
      destructive: true,
    );
    if (ok != true || !mounted) return;
    setState(() => _loggedOut = true);
    await Future<void>.delayed(const Duration(milliseconds: 300));
    if (!mounted) return;
    await widget.auth.logout();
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
                SkyWaterPageHeader(
                  title: 'Profile',
                  trailing: _isGuest
                      ? null
                      : WaterBubbleIconButton(
                          icon: Icons.refresh_rounded,
                          tooltip: 'Refresh profile',
                          onPressed: _refresh,
                        ),
                ),
                Expanded(
                  child: ListenableBuilder(
                    listenable: Listenable.merge([
                      widget.controller,
                      widget.addressController,
                      if (widget.household != null) widget.household!,
                    ]),
                    builder: (context, _) {
                      final hhState = widget.household?.state;
                      final user = widget.controller.user;
                      final name = _text(user, 'name');
                      final phone = _text(user, 'phone');
                      final email = _text(user, 'email');
                      final addresses = widget.addressController.items.length;
                      final initials = _initials(
                        name.isEmpty ? 'Shodasha' : name,
                      );
                      final loading =
                          user == null &&
                          (widget.controller.status == ProfileStatus.initial ||
                              widget.controller.status ==
                                  ProfileStatus.loading);
                      final loadFailed =
                          user == null &&
                          widget.controller.status == ProfileStatus.error;

                      return RefreshIndicator(
                        onRefresh: _refresh,
                        child: Scrollbar(
                          child: ListView(
                            physics: const AlwaysScrollableScrollPhysics(),
                            padding: EdgeInsets.fromLTRB(
                              AppGrid.page,
                              0,
                              AppGrid.page,
                              MediaQuery.viewPaddingOf(context).bottom + 92,
                            ),
                            children: [
                              if (_isGuest)
                                LayeredGlassSurface(
                                  padding: const EdgeInsets.all(AppGrid.x2),
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.stretch,
                                    children: [
                                      Row(
                                        children: [
                                          CircleAvatar(
                                            radius: 28,
                                            backgroundColor: ShodashaTheme
                                                .blueTintOf(context),
                                            child: Icon(
                                              Icons.person_outline_rounded,
                                              size: 28,
                                              color: ShodashaTheme.blueAccentOf(
                                                context,
                                              ),
                                            ),
                                          ),
                                          const SizedBox(width: AppGrid.x2),
                                          Expanded(
                                            child: Column(
                                              crossAxisAlignment:
                                                  CrossAxisAlignment.start,
                                              children: [
                                                Text(
                                                  'Guest user',
                                                  style: ShodashaType.titleOf(
                                                    context,
                                                  ),
                                                ),
                                                const SizedBox(height: 4),
                                                Text(
                                                  'Browse pricing & build plans freely. Sign in when you are ready to save an address and order.',
                                                  style: ShodashaType.micro
                                                      .copyWith(
                                                        color: ShodashaTheme
                                                            .mutedOf(context),
                                                      ),
                                                ),
                                              ],
                                            ),
                                          ),
                                        ],
                                      ),
                                      const SizedBox(height: AppGrid.x2),
                                      AppButton(
                                        label: 'Sign in or create account',
                                        kind: AppButtonKind.primary,
                                        onPressed: widget.onSignIn,
                                      ),
                                    ],
                                  ),
                                )
                              else if (loading)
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
                                    color: ShodashaTheme.surfaceOf(context),
                                    borderRadius: BorderRadius.circular(
                                      ShodashaTheme.radius,
                                    ),
                                    border: Border.all(
                                      color: ShodashaTheme.borderOf(context),
                                    ),
                                  ),
                                  child: Column(
                                    children: [
                                      Row(
                                        children: [
                                          Semantics(
                                            label: 'Profile avatar for $name',
                                            child: CircleAvatar(
                                              radius: 32,
                                              backgroundColor:
                                                  ShodashaTheme.blueTintOf(
                                                    context,
                                                  ),
                                              child: Text(
                                                initials,
                                                style: TextStyle(
                                                  fontSize: 22,
                                                  fontWeight: FontWeight.w900,
                                                  color:
                                                      ShodashaTheme.blueAccentOf(
                                                        context,
                                                      ),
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
                                                  style: TextStyle(
                                                    fontSize: 18,
                                                    fontWeight: FontWeight.w700,
                                                    letterSpacing: -0.2,
                                                    color: ShodashaTheme.inkOf(
                                                      context,
                                                    ),
                                                  ),
                                                ),
                                                if (phone.isNotEmpty) ...[
                                                  const SizedBox(height: 4),
                                                  Text(
                                                    phone,
                                                    style: TextStyle(
                                                      fontSize: 12,
                                                      color:
                                                          ShodashaTheme.mutedOf(
                                                            context,
                                                          ),
                                                    ),
                                                  ),
                                                ],
                                                if (email.isNotEmpty)
                                                  Text(
                                                    email,
                                                    style: TextStyle(
                                                      fontSize: 12,
                                                      color:
                                                          ShodashaTheme.mutedOf(
                                                            context,
                                                          ),
                                                    ),
                                                  ),
                                              ],
                                            ),
                                          ),
                                          IconButton(
                                            tooltip: 'Edit profile',
                                            onPressed: _edit,
                                            icon: Icon(
                                              Icons.edit_outlined,
                                              color: ShodashaTheme.blueAccentOf(
                                                context,
                                              ),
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
                                          color: ShodashaTheme.blueAccentOf(
                                            context,
                                          ).withValues(alpha: 0.10),
                                          borderRadius: BorderRadius.circular(
                                            ShodashaTheme.radiusSm,
                                          ),
                                        ),
                                        child: Row(
                                          mainAxisAlignment:
                                              MainAxisAlignment.spaceAround,
                                          children: [
                                            _stat(
                                              '${widget.orderCount}',
                                              'Orders',
                                            ),
                                            Container(
                                              height: 28,
                                              width: 1,
                                              color: ShodashaTheme.borderOf(
                                                context,
                                              ),
                                            ),
                                            _stat('$addresses', 'Addresses'),
                                          ],
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              if (widget.controller.status ==
                                      ProfileStatus.error &&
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
                              if (hhState?.pendingInvite != null) ...[
                                HouseholdInviteBanner(
                                  invite: hhState!.pendingInvite!,
                                  busy: widget.household!.busy,
                                  onAccept: () async {
                                    final err = await widget.household!
                                        .acceptInvite(
                                          hhState.pendingInvite!.id,
                                        );
                                    if (!context.mounted) return;
                                    showAppToast(
                                      context,
                                      err ?? 'Joined household',
                                      tone: err != null
                                          ? AppToastTone.error
                                          : AppToastTone.success,
                                    );
                                  },
                                  onDecline: () async {
                                    final ok = await showConfirmSheet(
                                      context: context,
                                      title: householdStrings['declineTitle']!,
                                      message: householdStrings['declineBody']!,
                                      confirmLabel:
                                          householdStrings['declineConfirm']!,
                                      cancelLabel: 'Keep',
                                      destructive: true,
                                    );
                                    if (ok != true || !context.mounted) return;
                                    final err = await widget.household!
                                        .declineInvite(
                                          hhState.pendingInvite!.id,
                                        );
                                    if (!context.mounted) return;
                                    showAppToast(
                                      context,
                                      err ?? 'Invite declined',
                                      tone: err != null
                                          ? AppToastTone.error
                                          : AppToastTone.info,
                                    );
                                  },
                                ),
                                const SizedBox(height: AppSpacing.lg),
                              ],
                              Text(
                                'Account',
                                style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w700,
                                  color: ShodashaTheme.mutedOf(context),
                                ),
                              ),
                              const SizedBox(height: AppSpacing.sm),
                              if (!_isGuest && widget.household != null)
                                _menuTile(
                                  icon: Icons.group_outlined,
                                  title: 'Household & Members',
                                  subtitle: hhState == null
                                      ? 'Manage family access'
                                      : hhState.isPendingInvite
                                      ? 'Invite pending · Tap to review'
                                      : hhState.isHead
                                      ? 'Head · ${hhState.slotsUsed} / ${hhState.maxTotalPhones} phones'
                                      : '${hhState.role.displayLabel} · ${hhState.headName ?? 'Household'}',
                                  onTap: _openHousehold,
                                ),
                              if (_isGuest)
                                _menuTile(
                                  icon: Icons.location_on_outlined,
                                  title: 'Delivery addresses',
                                  subtitle: 'Sign in to add your delivery address',
                                  onTap: _openAddresses,
                                )
                              else if (hhState == null ||
                                  hhState.canViewAddresses)
                                _menuTile(
                                  icon: Icons.location_on_outlined,
                                  title: 'Saved addresses',
                                  subtitle: addresses == 0
                                      ? 'Add a delivery address'
                                      : '$addresses saved',
                                  onTap: _openAddresses,
                                ),
                              if (!_isGuest)
                                _menuTile(
                                  icon: Icons.notifications_outlined,
                                  title: 'Notifications',
                                  subtitle: 'Order and subscription updates',
                                  onTap: widget.onOpenNotifications,
                                ),
                              if (!_isGuest)
                                Padding(
                                  padding: const EdgeInsets.only(bottom: AppSpacing.sm),
                                  child: AppCard(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: AppSpacing.md,
                                      vertical: 6,
                                    ),
                                    child: SwitchListTile.adaptive(
                                      contentPadding: EdgeInsets.zero,
                                      secondary: Icon(
                                        Icons.verified_user_outlined,
                                        color: ShodashaTheme.blueAccentOf(context),
                                      ),
                                      title: Text(
                                        'Delivery OTP',
                                        style: TextStyle(
                                          fontSize: 14.5,
                                          fontWeight: FontWeight.w700,
                                          color: ShodashaTheme.inkOf(context),
                                        ),
                                      ),
                                      subtitle: Text(
                                        widget.controller.requireDeliveryOtp
                                            ? 'Ask rider for 4-digit OTP on delivery'
                                            : 'No OTP needed — direct doorstep drop',
                                        style: TextStyle(
                                          fontSize: 12,
                                          color: ShodashaTheme.mutedOf(context),
                                        ),
                                      ),
                                      value: widget.controller.requireDeliveryOtp,
                                      activeTrackColor: ShodashaTheme.blue,
                                      onChanged: widget.controller.saving
                                          ? null
                                          : (v) async {
                                              final err = await widget.controller
                                                  .setDeliveryOtpRequired(v);
                                              if (!context.mounted) return;
                                              showAppToast(
                                                context,
                                                err ??
                                                    (v
                                                        ? 'Delivery OTP enabled'
                                                        : 'Delivery OTP turned off'),
                                                tone: err != null
                                                    ? AppToastTone.error
                                                    : AppToastTone.success,
                                              );
                                            },
                                    ),
                                  ),
                                ),
                              const SizedBox(height: AppSpacing.xl),
                              Text(
                                'Help & legal',
                                style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w700,
                                  color: ShodashaTheme.mutedOf(context),
                                ),
                              ),
                              const SizedBox(height: AppSpacing.sm),
                              _menuTile(
                                icon: Icons.headset_mic_outlined,
                                title: 'Help & support',
                                subtitle: 'Call, WhatsApp or raise a complaint',
                                onTap: widget.onOpenSupport,
                              ),
                              _menuTile(
                                icon: Icons.verified_outlined,
                                title: 'Water quality',
                                subtitle: 'RO + UV + Ozone · 20L sealed jars',
                                onTap: () => _showQuality(),
                              ),
                              const ShodashaThemeSelector(),
                              const SizedBox(height: AppSpacing.lg),
                              ListenableBuilder(
                                listenable: DonorLocaleController.instance,
                                builder: (context, _) {
                                  final hi = DonorLocaleController.instance.isHindi;
                                  return _menuTile(
                                    icon: Icons.translate_rounded,
                                    title: dtr('भाषा (Language)', 'Language'),
                                    subtitle: hi ? 'हिंदी (Hindi)' : 'English',
                                    onTap: () => DonorLocaleController.instance
                                        .setLanguage(hi ? 'en' : 'hi'),
                                  );
                                },
                              ),
                              if (!_isGuest) ...[
                                _menuTile(
                                  icon: Icons.shield_outlined,
                                  title: 'Privacy Policy & Terms',
                                  subtitle:
                                      'DPDP Act 2023 · Data security · Grievance',
                                  onTap: () => PrivacyPolicyScreen.open(
                                    context,
                                    onRequestDeletion: widget
                                        .controller
                                        .requestAccountDeletion,
                                    onDeleted: () {
                                      widget.auth.logout();
                                    },
                                  ),
                                ),
                                const SizedBox(height: AppSpacing.xl),
                                AppButton(
                                  label: 'Log out',
                                  kind: AppButtonKind.danger,
                                  icon: Icons.logout_rounded,
                                  success: _loggedOut,
                                  successLabel: 'Logged out',
                                  onPressed: _loggedOut ? null : _logout,
                                ),
                              ] else
                                _menuTile(
                                  icon: Icons.shield_outlined,
                                  title: 'Privacy Policy & Terms',
                                  subtitle:
                                      'DPDP Act 2023 · Data security · Grievance',
                                  onTap: () => PrivacyPolicyScreen.open(context),
                                ),
                              const SizedBox(height: AppSpacing.md),
                              Center(
                                child: Text(
                                  'Shodasha · Version 1.0.0 (1)',
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: ShodashaTheme.mutedOf(context),
                                    fontFeatures: const [
                                      FontFeature.tabularFigures(),
                                    ],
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
        ],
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
        child: Text(
          'Every Shodasha 20L can undergoes automated 9-stage purification '
          '(RO + UV + Ozonation), batch tested daily at our certified Bhopal '
          'facility. Mineral analysis reports are verified and available upon request.',
          style: TextStyle(
            height: 1.5,
            fontSize: 14,
            color: ShodashaTheme.inkOf(ctx),
          ),
        ),
      ),
    );
  }

  Widget _stat(String value, String label) {
    return Builder(
      builder: (context) => Column(
        children: [
          Text(
            value,
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w800,
              color: ShodashaTheme.blueAccentOf(context),
            ),
          ),
          const SizedBox(height: 2),
          Text(
            label,
            style: TextStyle(
              fontSize: 12,
              color: ShodashaTheme.mutedOf(context),
            ),
          ),
        ],
      ),
    );
  }

  Widget _menuTile({
    required IconData icon,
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
          child: Builder(
            builder: (context) => Row(
              children: [
                Container(
                  height: 40,
                  width: 40,
                  decoration: BoxDecoration(
                    color: ShodashaTheme.blueTintOf(context),
                    borderRadius: BorderRadius.circular(ShodashaTheme.radius),
                  ),
                  child: Icon(
                    icon,
                    color: ShodashaTheme.blueAccentOf(context),
                    size: 20,
                  ),
                ),
                const SizedBox(width: AppSpacing.md),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Text(
                        title,
                        style: TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 14,
                          color: ShodashaTheme.inkOf(context),
                        ),
                      ),
                      const SizedBox(height: 1),
                      Text(
                        subtitle,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12,
                          color: ShodashaTheme.mutedOf(context),
                        ),
                      ),
                    ],
                  ),
                ),
                Icon(
                  Icons.chevron_right_rounded,
                  color: ShodashaTheme.mutedOf(context),
                  size: 22,
                ),
              ],
            ),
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
    final skeleton = ShodashaTheme.skeletonOf(context);
    Widget box(double width, double height) => Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        color: skeleton,
        borderRadius: BorderRadius.circular(8),
      ),
    );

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
              Container(
                width: 64,
                height: 64,
                decoration: BoxDecoration(
                  color: skeleton,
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
