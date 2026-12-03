// Donor top bar, wired to real state. The address comes from GET /addresses.
// Option B Sky-Water Frosted Glass header: sky-blue to icy-white gradient,
// rounded 24dp glass bottom edge, water-bubble notification button, and a
// frosted white-glass address capsule.

import 'dart:ui';

import 'package:flutter/material.dart';

import '../../../core/theme.dart';

class DonorTopBar extends StatelessWidget {
  const DonorTopBar({
    super.key,
    required this.addressLabel,
    required this.addressDetail,
    this.cartCount = 0,
    required this.onAddressTap,
    required this.onNotifications,
    this.onProfile,
    this.onCart,
    this.addressLoading = false,
    this.addressError = false,
    this.addressEmpty = false,
    this.onRetryAddress,
  });

  final String? addressLabel;
  final String? addressDetail;
  final int cartCount;
  final VoidCallback onAddressTap;
  final VoidCallback onNotifications;
  final VoidCallback? onProfile;
  final VoidCallback? onCart;
  final bool addressLoading;
  final bool addressError;
  final bool addressEmpty;
  final VoidCallback? onRetryAddress;

  static const _bottomRadius = BorderRadius.vertical(
    bottom: Radius.circular(24),
  );

  @override
  Widget build(BuildContext context) {
    final trimmedLabel = (addressLabel ?? '').trim();
    final hasAddress = trimmedLabel.isNotEmpty;

    final (addressTitle, addressSubtitle) = switch ((
      addressLoading,
      addressError,
      hasAddress,
      addressEmpty,
    )) {
      (true, _, false, _) => ('Loading delivery address…', null),
      (_, true, false, _) => ("Couldn't load address", 'Tap to retry'),
      (_, _, true, _) => ('Delivering to', addressDetail),
      (_, _, _, true) => (
        'Add a delivery address',
        'Tap to set delivery location',
      ),
      _ => ('Add a delivery address', 'Tap to set delivery location'),
    };

    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: _bottomRadius,
        boxShadow: [
          BoxShadow(
            color: ShodashaTheme.blue.withValues(alpha: 0.10),
            blurRadius: 20,
            offset: const Offset(0, 8),
          ),
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.04),
            blurRadius: 8,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: _bottomRadius,
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 24, sigmaY: 24),
          child: Container(
            decoration: BoxDecoration(
              gradient: const LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  Color(0xFFBAE6FD), // Water sky-blue
                  Color(0xFFE0F2FE), // Light sky mist
                  Color(0xF0FFFFFF), // Frosted white bottom
                ],
                stops: [0.0, 0.55, 1.0],
              ),
              borderRadius: _bottomRadius,
              border: Border(
                bottom: BorderSide(
                  color: Colors.white.withValues(alpha: 0.90),
                  width: 1.2,
                ),
              ),
            ),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(
                AppSpacing.lg,
                AppSpacing.sm,
                AppSpacing.lg,
                AppSpacing.md,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Container(
                        width: 32,
                        height: 32,
                        padding: const EdgeInsets.all(3),
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: 0.85),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                            color: Colors.white,
                            width: 1,
                          ),
                          boxShadow: [
                            BoxShadow(
                              color: ShodashaTheme.blue.withValues(alpha: 0.12),
                              blurRadius: 8,
                              offset: const Offset(0, 2),
                            ),
                          ],
                        ),
                        child: Image.asset(
                          'assets/logo.png',
                          fit: BoxFit.contain,
                          errorBuilder: (_, _, _) => const Icon(
                            Icons.water_drop_rounded,
                            color: ShodashaTheme.blue,
                            size: 20,
                          ),
                        ),
                      ),
                      const SizedBox(width: AppSpacing.sm),
                      const Expanded(
                        child: Text(
                          'Shodasha',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 20,
                            fontWeight: FontWeight.w800,
                            letterSpacing: -0.4,
                            color: ShodashaTheme.ink,
                          ),
                        ),
                      ),
                      _WaterBubbleIconButton(
                        icon: Icons.notifications_rounded,
                        tooltip: 'Notifications',
                        onPressed: onNotifications,
                      ),
                    ],
                  ),
                  const SizedBox(height: AppSpacing.sm),
                  _AddressGlassCapsule(
                    hasAddress: hasAddress,
                    addressTag: trimmedLabel,
                    addressTitle: addressTitle,
                    addressSubtitle: addressSubtitle,
                    addressLoading: addressLoading,
                    addressError: addressError,
                    onTap: addressError
                        ? (onRetryAddress ?? onAddressTap)
                        : onAddressTap,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _WaterBubbleIconButton extends StatelessWidget {
  const _WaterBubbleIconButton({
    required this.icon,
    required this.tooltip,
    required this.onPressed,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onPressed,
          customBorder: const CircleBorder(),
          child: Container(
            width: ShodashaTheme.minTarget,
            height: ShodashaTheme.minTarget,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  Colors.white.withValues(alpha: 0.85),
                  ShodashaTheme.blue.withValues(alpha: 0.14),
                  ShodashaTheme.blue.withValues(alpha: 0.22),
                ],
                stops: const [0.0, 0.5, 1.0],
              ),
              border: Border.all(
                color: ShodashaTheme.blue.withValues(alpha: 0.28),
                width: 1.0,
              ),
              boxShadow: [
                BoxShadow(
                  color: ShodashaTheme.blue.withValues(alpha: 0.16),
                  blurRadius: 10,
                  offset: const Offset(0, 3),
                ),
              ],
            ),
            child: Stack(
              alignment: Alignment.center,
              children: [
                Positioned(
                  top: 3,
                  left: 11,
                  right: 11,
                  child: Container(
                    height: 1.5,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(2),
                      gradient: LinearGradient(
                        colors: [
                          Colors.white.withValues(alpha: 0.0),
                          Colors.white.withValues(alpha: 0.95),
                          Colors.white.withValues(alpha: 0.0),
                        ],
                      ),
                    ),
                  ),
                ),
                Icon(
                  icon,
                  color: ShodashaTheme.blue,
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

class _AddressGlassCapsule extends StatelessWidget {
  const _AddressGlassCapsule({
    required this.hasAddress,
    required this.addressTag,
    required this.addressTitle,
    required this.addressSubtitle,
    required this.addressLoading,
    required this.addressError,
    required this.onTap,
  });

  final bool hasAddress;
  final String addressTag;
  final String addressTitle;
  final String? addressSubtitle;
  final bool addressLoading;
  final bool addressError;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final semanticLabel = hasAddress
        ? '$addressTitle $addressTag'
        : addressTitle;

    return Semantics(
      button: true,
      label: semanticLabel,
      hint: addressError ? 'Retry loading your address' : null,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(18),
          child: Container(
            constraints: const BoxConstraints(
              minHeight: 52,
            ),
            padding: const EdgeInsets.symmetric(
              horizontal: 12,
              vertical: 8,
            ),
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.82),
              borderRadius: BorderRadius.circular(18),
              border: Border.all(
                color: addressError
                    ? ShodashaTheme.danger.withValues(alpha: 0.30)
                    : Colors.white.withValues(alpha: 0.95),
                width: 1.2,
              ),
              boxShadow: [
                BoxShadow(
                  color: ShodashaTheme.blue.withValues(alpha: 0.08),
                  blurRadius: 12,
                  offset: const Offset(0, 3),
                ),
              ],
            ),
            child: Row(
              children: [
                Container(
                  width: 34,
                  height: 34,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: addressError
                          ? [
                              ShodashaTheme.danger.withValues(alpha: 0.14),
                              ShodashaTheme.danger.withValues(alpha: 0.08),
                            ]
                          : [
                              const Color(0xFFE0F2FE),
                              ShodashaTheme.blue.withValues(alpha: 0.18),
                            ],
                    ),
                  ),
                  child: addressLoading
                      ? const Padding(
                          padding: EdgeInsets.all(9),
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: ShodashaTheme.blue,
                          ),
                        )
                      : Icon(
                          addressError
                              ? Icons.location_off_rounded
                              : Icons.location_on_rounded,
                          color: addressError
                              ? ShodashaTheme.danger
                              : ShodashaTheme.blue,
                          size: 18,
                        ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          if (hasAddress) ...[
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 7,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: ShodashaTheme.blue.withValues(alpha: 0.12),
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Text(
                                addressTag.toUpperCase(),
                                style: const TextStyle(
                                  color: ShodashaTheme.blue,
                                  fontSize: 10,
                                  fontWeight: FontWeight.w800,
                                  letterSpacing: 0.4,
                                ),
                              ),
                            ),
                            const SizedBox(width: 6),
                          ],
                          Flexible(
                            child: Text(
                              addressTitle,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: ShodashaTheme.ink,
                                fontWeight: FontWeight.w700,
                                fontSize: 13,
                              ),
                            ),
                          ),
                        ],
                      ),
                      if ((addressSubtitle ?? '').trim().isNotEmpty) ...[
                        const SizedBox(height: 2),
                        Text(
                          addressSubtitle!,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: ShodashaTheme.muted,
                            fontSize: 12,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(width: 6),
                if (addressError)
                  const Text(
                    'Retry',
                    style: TextStyle(
                      color: ShodashaTheme.blue,
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                    ),
                  )
                else
                  const Icon(
                    Icons.keyboard_arrow_down_rounded,
                    color: ShodashaTheme.blue,
                    size: 20,
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
