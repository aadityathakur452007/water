// Donor top bar, wired to real state. The address comes from GET /addresses.
// Option A Sky-Water Seamless Header: sky-blue to #F8FAFC page-ground fade,
// clear frosted water-bubble notification button, and frosted address capsule.

import 'package:flutter/material.dart';

import '../../../core/theme.dart';
import '../../../shared/ui/liquid_glass_header.dart';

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

    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 20, 24, 20),
      child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  width: 36,
                  height: 36,
                  padding: const EdgeInsets.all(4),
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.88),
                    borderRadius: BorderRadius.circular(11),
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
                const SizedBox(width: 12),
                const Expanded(
                  child: Text(
                    'Shodasha',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 26,
                      height: 1.2,
                      fontWeight: FontWeight.w700,
                      letterSpacing: -0.5,
                      color: ShodashaTheme.ink,
                    ),
                  ),
                ),
                WaterBubbleIconButton(
                  icon: Icons.notifications_outlined,
                  tooltip: 'Notifications',
                  onPressed: onNotifications,
                ),
              ],
            ),
            const SizedBox(height: 16),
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
