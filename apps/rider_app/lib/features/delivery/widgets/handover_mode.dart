part of 'pod_sheet.dart';

enum HandoverMode {
  /// Daily subscription refill: ₹0 due, do not collect daily cash
  dailySubscription,

  /// Subscription month-end dues: cash collection required for accumulated dues
  monthEndDues,

  /// One-time Cash on Delivery: cash collection required for order total
  standardCod,

  /// Completed Cash on Delivery: cash already collected at doorstep
  paidCash,

  /// Completed delivery marked unpaid today (Udhaar added to ledger dues)
  unpaidUdhaar,

  /// Prepaid (UPI confirmed or ₹0 due): no doorstep cash collection
  prepaid,
}

/// Pure resolution function for Doorstep Handover Mode.
HandoverMode resolveHandoverMode(Map<String, dynamic> stop) {
  final isSub = stop['is_subscription'] == true;
  final isAdvancePaid = stop['is_advance_paid'] == true;
  final isMonthlyDues = stop['is_monthly_dues'] == true;
  final isCod = stop['payment_mode'] == 'cod';
  final amountDue = (stop['amount_due'] as num?)?.toInt() ?? 0;
  final cashCollected = (stop['cash_collected'] as num?)?.toInt() ?? 0;
  final unpaidToday = stop['unpaid_today'] == true;
  final isDone = stop['status'] == 'done';
  final paymentStatus = stop['payment_status']?.toString() ?? '';
  final isPaid = paymentStatus == 'paid_upi' ||
      paymentStatus == 'paid_cash' ||
      stop['is_paid'] == true;

  if (unpaidToday ||
      (isDone && isCod && !isPaid && cashCollected == 0 && !isSub && !isAdvancePaid)) {
    return HandoverMode.unpaidUdhaar;
  }
  if (isCod && (isPaid || (isDone && cashCollected > 0))) {
    return HandoverMode.paidCash;
  }
  if (isPaid) {
    return HandoverMode.prepaid;
  }
  if ((isSub || isAdvancePaid) && (!isMonthlyDues || amountDue <= 0)) {
    return HandoverMode.dailySubscription;
  }
  if (isMonthlyDues && amountDue > 0) {
    return HandoverMode.monthEndDues;
  }
  if (!isSub && isCod && amountDue > 0) {
    return HandoverMode.standardCod;
  }
  if (amountDue == 0 || !isCod) {
    return HandoverMode.prepaid;
  }
  return HandoverMode.standardCod;
}

