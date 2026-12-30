import 'staff_push.dart';

/// Outside a browser there is no notification to turn on.
StaffPush staffPush() => const _NoPush();

class _NoPush extends StaffPush {
  const _NoPush();
  @override
  PushReach get reach => PushReach.none;
  @override
  bool get phone => false;
  @override
  bool get apple => false;
  @override
  Future<bool> subscribed() async => false;
  @override
  Future<String?> token(String publicKey, {required bool ask}) async => null;
  @override
  Future<void> unsubscribe() async {}
  @override
  String? get owner => null;
  @override
  String? get device => null;
  @override
  void remember(String? account, String? device) {}
  @override
  String? get stopped => null;
  @override
  set stopped(String? account) {}
  @override
  String? takeOpening() => null;
  @override
  void listen({void Function(String section)? opened, void Function()? arrived}) {}
}
