import '../../../core/api_client.dart';
import '../model/household_models.dart';

class HouseholdRepository {
  HouseholdRepository({required this.api});

  final ApiClient api;

  Future<HouseholdState> fetchHousehold() async {
    final res = await api.getHousehold();
    return HouseholdState.fromApi(res);
  }

  Future<Map<String, dynamic>> createInvite({
    required String phone,
    required String role,
  }) => api.createHouseholdInvite(phone: phone, role: role);

  Future<void> cancelInvite(String inviteId) =>
      api.cancelHouseholdInvite(inviteId);

  Future<void> changeMemberRole({
    required String memberId,
    required String role,
  }) => api.changeHouseholdMemberRole(memberId: memberId, role: role);

  Future<void> removeMember(String memberId) =>
      api.removeHouseholdMember(memberId);

  Future<void> leaveHousehold() => api.leaveHousehold();

  Future<HouseholdState> acceptInvite(String inviteId) async {
    final res = await api.acceptHouseholdInvite(inviteId);
    return HouseholdState.fromApi(res);
  }

  Future<void> declineInvite(String inviteId) =>
      api.declineHouseholdInvite(inviteId);
}
