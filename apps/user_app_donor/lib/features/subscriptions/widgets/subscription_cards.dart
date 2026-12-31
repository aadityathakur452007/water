part of '../subscription_screen.dart';

class _SubsSkeleton extends StatelessWidget {
  const _SubsSkeleton();

  @override
  Widget build(BuildContext context) => ListView.separated(
    padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
    itemCount: 3,
    separatorBuilder: (_, _) => const SizedBox(height: 12),
    itemBuilder: (_, _) => Container(
      height: 96,
      decoration: BoxDecoration(
        color: ShodashaTheme.surfaceOf(context),
        border: Border.all(color: ShodashaTheme.borderOf(context)),
        borderRadius: BorderRadius.circular(ShodashaTheme.radiusLg),
      ),
      padding: const EdgeInsets.all(AppSpacing.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            height: 14,
            width: 140,
            decoration: BoxDecoration(
              color: ShodashaTheme.skeletonOf(context),
              borderRadius: BorderRadius.circular(4),
            ),
          ),
          const SizedBox(height: AppSpacing.sm),
          Container(
            height: 12,
            width: 220,
            decoration: BoxDecoration(
              color: ShodashaTheme.skeletonOf(context),
              borderRadius: BorderRadius.circular(4),
            ),
          ),
        ],
      ),
    ),
  );
}

class _ErrorState extends StatelessWidget {
  const _ErrorState({required this.message, required this.onRetry});

  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) => ListView(
    physics: const AlwaysScrollableScrollPhysics(),
    padding: const EdgeInsets.all(24),
    children: [
      const SizedBox(height: 64),
      Icon(
        Icons.cloud_off_outlined,
        size: 40,
        color: ShodashaTheme.mutedOf(context),
      ),
      const SizedBox(height: 12),
      Text(
        message,
        textAlign: TextAlign.center,
        style: TextStyle(
          fontSize: 14,
          fontWeight: FontWeight.w600,
          color: ShodashaTheme.inkOf(context),
        ),
      ),
      const SizedBox(height: 16),
      Center(
        child: OutlinedButton(
          onPressed: onRetry,
          child: Text(subStrings['retry']!),
        ),
      ),
    ],
  );
}

class _StaleBanner extends StatelessWidget {
  const _StaleBanner({required this.onRetry});

  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final warningInk = ShodashaTheme.warningInkOf(context);
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 8, 4, 8),
      decoration: BoxDecoration(
        color: ShodashaTheme.warningTintOf(context),
        border: Border.all(color: warningInk.withValues(alpha: 0.4)),
        borderRadius: BorderRadius.circular(ShodashaTheme.radius),
      ),
      child: Row(
        children: [
          Icon(
            Icons.warning_amber_outlined,
            size: 16,
            color: warningInk,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              subStrings['refreshFailed']!,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: warningInk,
              ),
            ),
          ),
          TextButton(
            onPressed: onRetry,
            style: TextButton.styleFrom(
              foregroundColor: ShodashaTheme.blueAccentOf(context),
            ),
            child: Text(subStrings['retry']!),
          ),
        ],
      ),
    );
  }
}

/// COD-first dues summary: shows pending cash bill collected by rider at doorstep.
class _DuesStrip extends StatelessWidget {
  const _DuesStrip({
    required this.duesPaise,
    required this.busy,
    required this.onPay,
    this.activeRequestCode,
    this.activeRequestAmountPaise,
    this.onCancelRequest,
    this.onOpenWallet,
  });

  final int duesPaise;
  final String? activeRequestCode;
  final int? activeRequestAmountPaise;
  final bool busy;
  final VoidCallback onPay;
  final VoidCallback? onCancelRequest;
  final VoidCallback? onOpenWallet;

  @override
  Widget build(BuildContext context) {
    final hasRequest =
        activeRequestCode != null && activeRequestCode!.trim().isNotEmpty;
    final successInk = ShodashaTheme.successInkOf(context);
    final accent = ShodashaTheme.blueAccentOf(context);
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: hasRequest
            ? ShodashaTheme.successTintOf(context)
            : ShodashaTheme.softBlueTintOf(context),
        border: Border.all(
          color: hasRequest
              ? successInk.withValues(alpha: 0.45)
              : accent.withValues(alpha: 0.35),
        ),
        borderRadius: BorderRadius.circular(ShodashaTheme.radius),
      ),
      child: Row(
        children: [
          Icon(
            hasRequest ? Icons.check_circle_outline : Icons.payments_outlined,
            size: 20,
            color: hasRequest ? successInk : accent,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  hasRequest
                      ? 'Cash dues pickup requested'
                      : 'Pending water bill',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: hasRequest ? successInk : accent,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  rupeesLabel(activeRequestAmountPaise ?? duesPaise),
                  style: TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.w700,
                    color: ShodashaTheme.inkOf(context),
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  hasRequest
                      ? 'Settlement code ${activeRequestCode!.split('').join(' ')} ready in Wallet.'
                      : 'Settle past delivered dues in Wallet with your rider.',
                  style: TextStyle(
                    fontSize: 12,
                    color: ShodashaTheme.mutedOf(context),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          if (onOpenWallet != null)
            FilledButton(
              onPressed: busy ? null : onOpenWallet,
              style: FilledButton.styleFrom(
                backgroundColor: hasRequest
                    ? const Color(0xFF15803D)
                    : ShodashaTheme.blue,
                foregroundColor: Colors.white,
                minimumSize: const Size(112, 48),
              ),
              child: Text(hasRequest ? 'View code' : 'Pay in Wallet'),
            )
          else if (!hasRequest)
            FilledButton(
              onPressed: busy ? null : onPay,
              style: FilledButton.styleFrom(
                backgroundColor: ShodashaTheme.blue,
                foregroundColor: Colors.white,
                minimumSize: const Size(88, 48),
              ),
              child: const Text('Pay dues'),
            )
          else if (onCancelRequest != null)
            OutlinedButton(
              onPressed: busy ? null : onCancelRequest,
              style: OutlinedButton.styleFrom(minimumSize: const Size(88, 44)),
              child: const Text('Cancel'),
            ),
        ],
      ),
    );
  }
}

class _EmptyState extends StatelessWidget {
  const _EmptyState({required this.onBuild});

  final VoidCallback onBuild;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(20),
    decoration: BoxDecoration(
      color: ShodashaTheme.surfaceOf(context),
      border: Border.all(color: ShodashaTheme.borderOf(context)),
      borderRadius: BorderRadius.circular(ShodashaTheme.radius),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: 48,
          height: 48,
          decoration: BoxDecoration(
            color: ShodashaTheme.softBlueTintOf(context),
            shape: BoxShape.circle,
          ),
          child: Icon(
            Icons.event_repeat,
            color: ShodashaTheme.blueAccentOf(context),
          ),
        ),
        const SizedBox(height: 12),
        Text(
          subStrings['emptyTitle']!,
          style: TextStyle(
            fontSize: 20,
            fontWeight: FontWeight.w700,
            letterSpacing: -0.3,
            color: ShodashaTheme.inkOf(context),
          ),
        ),
        const SizedBox(height: 6),
        Text(
          subStrings['emptyHint']!,
          style: TextStyle(
            fontSize: 13,
            height: 1.35,
            color: ShodashaTheme.mutedOf(context),
          ),
        ),
        const SizedBox(height: 16),
        AppButton(
          label: subStrings['buildPlan']!,
          kind: AppButtonKind.primary,
          icon: Icons.add,
          onPressed: onBuild,
        ),
      ],
    ),
  );
}

class _PlanCard extends StatelessWidget {
  const _PlanCard({
    required this.sub,
    required this.busy,
    this.canManage = true,
    this.canSkip = true,
    required this.onTopUp,
    required this.onPause,
    required this.onResume,
    required this.onSkip,
    required this.onCancel,
  });

  final SubscriptionEntry sub;
  final bool busy;
  final bool canManage;
  final bool canSkip;
  final VoidCallback onTopUp;
  final VoidCallback onPause;
  final VoidCallback onResume;
  final VoidCallback onSkip;
  final VoidCallback onCancel;

  String get _skuLabel => '20L Water Container';

  String get _scheduleLabel =>
      sub.scheduleType == 'alternate' ? 'Alternate days' : 'Daily';

  String get _billingLabel => subStrings['billingPostpaid']!;

  String get _paymentLabel => subStrings['paymentCod']!;

  @override
  Widget build(BuildContext context) {
    final next = sub.nextRun;
    final holdTo = sub.holdTo;
    final due = sub.dueTodayPaise;
    final monthly = sub.monthlyEstimatePaise;
    final ink = ShodashaTheme.inkOf(context);
    final muted = ShodashaTheme.mutedOf(context);
    final accent = ShodashaTheme.blueAccentOf(context);
    final border = ShodashaTheme.borderOf(context);
    final warningInk = ShodashaTheme.warningInkOf(context);
    final dangerInk = ShodashaTheme.dangerInkOf(context);
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: ShodashaTheme.surfaceOf(context),
        border: Border.all(color: border),
        borderRadius: BorderRadius.circular(ShodashaTheme.radius),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  sub.addressLabel,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                    color: ink,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              _StatusPill(sub: sub),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            sub.qty > 0
                ? '${sub.qty} × $_skuLabel · $_scheduleLabel'
                : '$_skuLabel · $_scheduleLabel',
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: muted,
            ),
          ),
          if (sub.unitRatePaise != null && sub.unitRatePaise! > 0)
            _MoneyRow(label: 'Rate per jar', paise: sub.unitRatePaise!),
          if (sub.window.isNotEmpty)
            Text(
              '${subStrings['windowLabel']}: ${sub.window}',
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: muted,
              ),
            ),
          _DetailRow(label: subStrings['billing']!, value: _billingLabel),
          _DetailRow(label: subStrings['payment']!, value: _paymentLabel),
          if (sub.lifecycle == SubscriptionLifecycle.active &&
              sub.vendorLeaveResumeDate != null) ...[
            const SizedBox(height: 8),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              decoration: BoxDecoration(
                color: ShodashaTheme.softBlueTintOf(context),
                borderRadius: BorderRadius.circular(ShodashaTheme.radiusSm),
                border: Border.all(color: accent.withValues(alpha: 0.35)),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(
                    Icons.event_available_outlined,
                    size: 16,
                    color: accent,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      sub.vendorLeaveEnd != null
                          ? 'Vendor on scheduled leave until ${sub.vendorLeaveEnd} · Deliveries resume ${sub.vendorLeaveResumeDate}'
                          : 'Vendor on scheduled leave · Deliveries resume ${sub.vendorLeaveResumeDate}',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: ink,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
          if (sub.lifecycle == SubscriptionLifecycle.active &&
              next != null) ...[
            const SizedBox(height: 2),
            Row(
              children: [
                Icon(Icons.schedule, size: 14, color: accent),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    '${subStrings['nextRun']}: $next',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: accent,
                    ),
                  ),
                ),
              ],
            ),
          ],
          if (sub.todayDeliveryOtp != null &&
              sub.todayDeliveryOtp!.isNotEmpty) ...[
            const SizedBox(height: 10),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: ShodashaTheme.softBlueTintOf(context),
                borderRadius: BorderRadius.circular(ShodashaTheme.radiusSm),
                border: Border.all(color: accent),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(
                        Icons.pin_rounded,
                        size: 16,
                        color: accent,
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          "Today's delivery OTP",
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: accent,
                          ),
                        ),
                      ),
                      if (sub.todayOrderState != null)
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: ShodashaTheme.surfaceElevatedOf(context),
                            borderRadius: BorderRadius.circular(4),
                          ),
                          child: Text(
                            sub.todayOrderState![0].toUpperCase() +
                                sub.todayOrderState!.substring(1),
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                              color: accent,
                            ),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      Text(
                        sub.todayDeliveryOtp!,
                        style: TextStyle(
                          fontSize: 22,
                          fontWeight: FontWeight.w700,
                          color: accent,
                          letterSpacing: 4,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                      if (sub.todayRiderName != null &&
                          sub.todayRiderName!.isNotEmpty) ...[
                        const SizedBox(width: 8),
                        Icon(
                          Icons.delivery_dining_outlined,
                          size: 16,
                          color: accent,
                        ),
                        const SizedBox(width: 4),
                        Expanded(
                          child: Text(
                            sub.todayRiderName!,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            textAlign: TextAlign.end,
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: accent,
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Share this 4-digit code with your delivery partner at your doorstep.',
                    style: TextStyle(fontSize: 12, color: ink),
                  ),
                ],
              ),
            ),
          ] else if (sub.lifecycle == SubscriptionLifecycle.active) ...[
            const SizedBox(height: 8),
            Text(
              "Today's delivery OTP appears here once your morning order is scheduled.",
              style: TextStyle(fontSize: 12, color: muted),
            ),
          ],
          if (sub.paused)
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Builder(
                builder: (_) {
                  final parsedHoldTo = DateTime.tryParse(sub.holdTo ?? '');
                  final isIndefinite =
                      parsedHoldTo != null &&
                      parsedHoldTo.difference(DateTime.now()).inDays > 180;
                  final text = isIndefinite
                      ? 'Paused indefinitely (tap Resume anytime)'
                      : (holdTo != null
                            ? '${subStrings['pausedUntil']} $holdTo'
                            : 'Paused');
                  return Text(
                    text,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: muted,
                    ),
                  );
                },
              ),
            ),
          if (sub.canceled)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                subStrings['canceledNote']!,
                style: TextStyle(
                  fontSize: 12,
                  fontStyle: FontStyle.italic,
                  color: muted,
                ),
              ),
            ),
          if (!sub.canceled && sub.isPrepaid) ...[
            const SizedBox(height: 6),
            _MoneyRow(
              label: subStrings['prepaidBalance']!,
              paise: sub.creditBalancePaise,
            ),
          ],
          if (!sub.canceled && sub.lowBalance) ...[
            const SizedBox(height: 8),
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: ShodashaTheme.warningTintOf(context),
                border: Border.all(color: warningInk.withValues(alpha: 0.4)),
                borderRadius: BorderRadius.circular(ShodashaTheme.radiusSm),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(
                    Icons.account_balance_wallet_outlined,
                    size: 16,
                    color: warningInk,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      subStrings['lowBalance']!,
                      style: TextStyle(
                        fontSize: 12,
                        height: 1.35,
                        fontWeight: FontWeight.w600,
                        color: warningInk,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
          if (!sub.canceled && (canManage || canSkip)) ...[
            if (due != null && due > 0) ...[
              const SizedBox(height: 6),
              _MoneyRow(label: subStrings['dueToday']!, paise: due),
            ],
            if (monthly != null && monthly > 0)
              _MoneyRow(
                label: subStrings['monthlyEstimate']!,
                paise: monthly,
                soft: true,
              ),
            const SizedBox(height: AppSpacing.sm),
            Divider(height: 1, color: border),
            const SizedBox(height: AppSpacing.xs),
            Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Expanded(
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      if (canManage && sub.isPrepaid)
                        TextButton.icon(
                          onPressed: busy ? null : onTopUp,
                          style: TextButton.styleFrom(
                            foregroundColor: accent,
                            minimumSize: const Size(
                              48,
                              ShodashaTheme.minTarget,
                            ),
                          ),
                          icon: const Icon(Icons.add_card, size: 16),
                          label: Text(subStrings['addTopUp']!),
                        ),
                      if (canManage &&
                          sub.lifecycle == SubscriptionLifecycle.paused)
                        TextButton(
                          onPressed: busy ? null : onResume,
                          style: TextButton.styleFrom(
                            foregroundColor: accent,
                            minimumSize: const Size(
                              48,
                              ShodashaTheme.minTarget,
                            ),
                          ),
                          child: Text(subStrings['resume']!),
                        )
                      else if (canManage &&
                          sub.lifecycle == SubscriptionLifecycle.active)
                        TextButton(
                          onPressed: busy ? null : onPause,
                          style: TextButton.styleFrom(
                            foregroundColor: accent,
                            minimumSize: const Size(
                              48,
                              ShodashaTheme.minTarget,
                            ),
                          ),
                          child: Text(subStrings['pause']!),
                        ),
                      if (canSkip &&
                          sub.lifecycle == SubscriptionLifecycle.active)
                        TextButton(
                          onPressed: busy ? null : onSkip,
                          style: TextButton.styleFrom(
                            foregroundColor: accent,
                            minimumSize: const Size(
                              48,
                              ShodashaTheme.minTarget,
                            ),
                          ),
                          child: Text(subStrings['skipToday']!),
                        ),
                    ],
                  ),
                ),
                if (canManage)
                  PopupMenuButton<String>(
                    tooltip: 'More options',
                    icon: Icon(
                      Icons.more_vert_rounded,
                      color: muted,
                      size: 20,
                    ),
                    onSelected: (value) {
                      if (value == 'cancel' && !busy) onCancel();
                    },
                    itemBuilder: (context) => [
                      PopupMenuItem(
                        value: 'cancel',
                        child: Row(
                          children: [
                            Icon(
                              Icons.cancel_outlined,
                              size: 18,
                              color: dangerInk,
                            ),
                            const SizedBox(width: AppSpacing.sm),
                            Text(
                              subStrings['cancel']!,
                              style: TextStyle(
                                color: dangerInk,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class _StatusPill extends StatelessWidget {
  const _StatusPill({required this.sub});

  final SubscriptionEntry sub;

  @override
  Widget build(BuildContext context) {
    final (label, fg, bg) = switch (sub.lifecycle) {
      SubscriptionLifecycle.canceled => (
        subStrings['canceled']!,
        ShodashaTheme.dangerInkOf(context),
        ShodashaTheme.dangerTintOf(context),
      ),
      SubscriptionLifecycle.paused => (
        subStrings['paused']!,
        ShodashaTheme.mutedOf(context),
        ShodashaTheme.bgOf(context),
      ),
      SubscriptionLifecycle.active => (
        subStrings['active']!,
        ShodashaTheme.blueAccentOf(context),
        ShodashaTheme.softBlueTintOf(context),
      ),
    };
    return Semantics(
      label: 'Status: $label',
      excludeSemantics: true,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(ShodashaTheme.radiusSm),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w800,
            letterSpacing: 0.3,
            color: fg,
          ),
        ),
      ),
    );
  }
}

class _DetailRow extends StatelessWidget {
  const _DetailRow({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 2),
    child: Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(
          label,
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w600,
            color: ShodashaTheme.mutedOf(context),
          ),
        ),
        Text(
          value,
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w700,
            color: ShodashaTheme.inkOf(context),
          ),
        ),
      ],
    ),
  );
}

class _MoneyRow extends StatelessWidget {
  const _MoneyRow({
    required this.label,
    required this.paise,
    this.soft = false,
  });

  final String label;
  final int paise;
  final bool soft;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 2),
    child: Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(
          label,
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w600,
            color: ShodashaTheme.mutedOf(context),
          ),
        ),
        Text(
          rupeesLabel(paise),
          style: TextStyle(
            fontSize: soft ? 12 : 14,
            fontWeight: soft ? FontWeight.w700 : FontWeight.w800,
            color: ShodashaTheme.inkOf(context),
          ),
        ),
      ],
    ),
  );
}

/// Pause range picker (end must be after start — legacy validation).
