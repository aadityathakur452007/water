import 'package:flutter/foundation.dart';

enum HouseholdRole {
  head,
  manager,
  receiver,
  pendingInvite;

  static HouseholdRole fromApi(String? raw) => switch (raw) {
    'manager' => HouseholdRole.manager,
    'receiver' => HouseholdRole.receiver,
    'pending_invite' => HouseholdRole.pendingInvite,
    _ => HouseholdRole.head,
  };

  String get apiValue => switch (this) {
    HouseholdRole.head => 'head',
    HouseholdRole.manager => 'manager',
    HouseholdRole.receiver => 'receiver',
    HouseholdRole.pendingInvite => 'pending_invite',
  };

  String get displayLabel => switch (this) {
    HouseholdRole.head => 'Head',
    HouseholdRole.manager => 'Co-Manager',
    HouseholdRole.receiver => 'Delivery Receiver',
    HouseholdRole.pendingInvite => 'Invite Pending',
  };
}

@immutable
class HouseholdMember {
  const HouseholdMember({
    required this.id,
    this.memberUserId,
    required this.name,
    required this.phone,
    required this.phoneMasked,
    required this.role,
    required this.status,
    this.inviteExpiresAt,
    this.acceptedAt,
  });

  final String id;
  final String? memberUserId;
  final String name;
  final String phone;
  final String phoneMasked;
  final HouseholdRole role;
  final String status; // 'active' | 'pending_invite'
  final String? inviteExpiresAt;
  final String? acceptedAt;

  bool get isPending => status == 'pending_invite';
  bool get isActive => status == 'active';

  static HouseholdMember fromApi(Map<String, dynamic> j) => HouseholdMember(
    id: (j['id'] ?? '').toString(),
    memberUserId: j['member_user_id']?.toString(),
    name: (j['name'] ?? '').toString().trim(),
    phone: (j['phone'] ?? '').toString(),
    phoneMasked: (j['phone_masked'] ?? j['phone'] ?? '').toString(),
    role: HouseholdRole.fromApi(j['role']?.toString()),
    status: (j['status'] ?? 'pending_invite').toString(),
    inviteExpiresAt: j['invite_expires_at']?.toString(),
    acceptedAt: j['accepted_at']?.toString(),
  );
}

@immutable
class PendingHouseholdInvite {
  const PendingHouseholdInvite({
    required this.id,
    required this.householdId,
    required this.headName,
    required this.role,
    required this.expiresAt,
    this.permissions = const [],
  });

  final String id;
  final String householdId;
  final String headName;
  final HouseholdRole role;
  final String expiresAt;
  final List<String> permissions;

  static PendingHouseholdInvite? fromApi(Object? raw) {
    if (raw is! Map) return null;
    final id = (raw['id'] ?? '').toString();
    if (id.isEmpty) return null;
    return PendingHouseholdInvite(
      id: id,
      householdId: (raw['household_id'] ?? '').toString(),
      headName: (raw['head_name'] ?? 'Household Head').toString(),
      role: HouseholdRole.fromApi(raw['role']?.toString()),
      expiresAt: (raw['expires_at'] ?? '').toString(),
      permissions: [
        for (final p in (raw['permissions'] as List?) ?? const []) p.toString(),
      ],
    );
  }
}

@immutable
class HouseholdState {
  const HouseholdState({
    this.householdId,
    required this.role,
    required this.entityUserId,
    this.headName,
    this.headPhoneMasked,
    this.maxTotalPhones = 5,
    this.activeCount = 0,
    this.pendingCount = 0,
    this.slotsUsed = 1,
    this.slotsRemaining = 4,
    this.members = const [],
    this.pendingInvite,
    this.permissions = const [],
  });

  static const HouseholdState defaultHead = HouseholdState(
    role: HouseholdRole.head,
    entityUserId: '',
  );

  final String? householdId;
  final HouseholdRole role;
  final String entityUserId;
  final String? headName;
  final String? headPhoneMasked;
  final int maxTotalPhones;
  final int activeCount;
  final int pendingCount;
  final int slotsUsed;
  final int slotsRemaining;
  final List<HouseholdMember> members;
  final PendingHouseholdInvite? pendingInvite;
  final List<String> permissions;

  bool get isHead => role == HouseholdRole.head;
  bool get isManager => role == HouseholdRole.manager;
  bool get isReceiver => role == HouseholdRole.receiver;
  bool get isPendingInvite => role == HouseholdRole.pendingInvite;

  bool get canOrder =>
      role == HouseholdRole.head || role == HouseholdRole.manager;
  bool get canSkipPlan =>
      role == HouseholdRole.head || role == HouseholdRole.manager;
  bool get canSubmitSupport =>
      role == HouseholdRole.head || role == HouseholdRole.manager;
  bool get canManageHousehold => role == HouseholdRole.head;
  bool get canAccessWallet => role == HouseholdRole.head;
  bool get canManagePlans => role == HouseholdRole.head;
  bool get canEditAddresses => role == HouseholdRole.head;
  bool get canViewAddresses =>
      role == HouseholdRole.head || role == HouseholdRole.manager;
  bool get canConfirmDelivery =>
      role == HouseholdRole.head ||
      role == HouseholdRole.manager ||
      role == HouseholdRole.receiver;

  static HouseholdState fromApi(Map<String, dynamic> j) {
    final role = HouseholdRole.fromApi(j['role']?.toString());
    final rawMembers = j['members'];
    final members = <HouseholdMember>[
      if (rawMembers is List)
        for (final item in rawMembers)
          if (item is Map)
            HouseholdMember.fromApi(Map<String, dynamic>.from(item)),
    ];
    final slotsUsed =
        (j['slots_used'] as num?)?.toInt() ??
        (role == HouseholdRole.head
            ? (j['member_count'] as num?)?.toInt() ?? (1 + members.length)
            : 1);
    final maxPhones = (j['max_total_phones'] as num?)?.toInt() ?? 5;
    final slotsRemaining =
        (j['slots_remaining'] as num?)?.toInt() ??
        (maxPhones - slotsUsed).clamp(0, maxPhones);
    return HouseholdState(
      householdId: j['household_id']?.toString(),
      role: role,
      entityUserId: (j['entity_user_id'] ?? '').toString(),
      headName: j['head_name']?.toString(),
      headPhoneMasked: j['head_phone_masked']?.toString(),
      maxTotalPhones: maxPhones,
      activeCount:
          (j['active_count'] as num?)?.toInt() ??
          members.where((m) => m.isActive).length,
      pendingCount:
          (j['pending_count'] as num?)?.toInt() ??
          members.where((m) => m.isPending).length,
      slotsUsed: slotsUsed,
      slotsRemaining: slotsRemaining,
      members: members,
      pendingInvite: PendingHouseholdInvite.fromApi(j['pending_invite']),
      permissions: [
        for (final p in (j['permissions'] as List?) ?? const []) p.toString(),
      ],
    );
  }
}
