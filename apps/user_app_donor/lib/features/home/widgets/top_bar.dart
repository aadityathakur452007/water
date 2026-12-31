// Donor top bar, wired to real state. The address comes from GET /addresses.
// Option A Sky-Water Seamless Header: sky-blue to #F8FAFC page-ground fade,
// clear frosted water-bubble notification button, and frosted address capsule.

import 'package:material_ui/material_ui.dart';

import 'package:shodasha_ui/shodasha_ui.dart';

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
      padding: const EdgeInsets.fromLTRB(
        AppGrid.page,
        AppGrid.x2,
        AppGrid.page,
        AppGrid.mid,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 40,
                height: 40,
                padding: const EdgeInsets.all(6),
                decoration: BoxDecoration(
                  color: ShodashaTheme.glassTintOf(context),
                  borderRadius: BorderRadius.circular(AppGrid.rInner),
                  border: Border.all(
                    color: ShodashaTheme.glassBorderTopOf(context),
                  ),
                  boxShadow: ShodashaTheme.subtleCardShadow,
                ),
                child: Image.asset(
                  'assets/logo.png',
                  fit: BoxFit.contain,
                  errorBuilder: (_, _, _) => Icon(
                    Icons.water_drop_rounded,
                    color: ShodashaTheme.blueAccentOf(context),
                    size: 20,
                  ),
                ),
              ),
              const SizedBox(width: AppGrid.x2),
              Expanded(
                child: Text(
                  'Shodasha',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: ShodashaType.titleOf(context),
                ),
              ),
              WaterBubbleIconButton(
                icon: Icons.notifications_outlined,
                tooltip: 'Notifications',
                onPressed: onNotifications,
              ),
            ],
          ),
          const SizedBox(height: AppGrid.x2),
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
          borderRadius: BorderRadius.circular(AppGrid.rCard),
          child: LayeredGlassSurface(
            borderRadius: AppGrid.rCard,
            blurSigma: 14,
            fillAlpha: 0.74,
            padding: const EdgeInsets.symmetric(
              horizontal: AppGrid.x2,
              vertical: AppGrid.x1,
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
                                color: ShodashaTheme.blue.withValues(
                                  alpha: 0.12,
                                ),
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
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: ShodashaTheme.inkOf(context),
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
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: ShodashaTheme.mutedOf(context),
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
                  Text(
                    'Retry',
                    style: TextStyle(
                      color: ShodashaTheme.blueAccentOf(context),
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
