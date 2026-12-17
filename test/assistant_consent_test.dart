import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:floosy/data/repositories/app_preferences_repository.dart';
import 'package:floosy/domain/repositories/app_preferences_repository.dart';
import 'package:floosy/domain/usecases/assistant_tools.dart';
import 'package:floosy/features/ai/presentation/cubit/ai_chat_cubit.dart';

class _Tools extends Fake implements AssistantTools {}

class _Preferences implements AppPreferencesRepository {
  final values = <String, String>{};
  Completer<String?>? readGate;
  Completer<void>? writeGate;
  bool failRead = false, failWrite = false;
  @override
  Future<String?> read(String key) async {
    if (failRead) throw StateError('read failed');
    if (readGate case final gate?) return gate.future;
    return values[key];
  }

  @override
  Future<void> write(String key, String value) async {
    await writeGate?.future;
    if (failWrite) throw StateError('write failed');
    values[key] = value;
  }

  @override
  Future<void> remove(String key) async => values.remove(key);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  String? user;
  AIChatCubit create(AppPreferencesRepository preferences) {
    final cubit = AIChatCubit(
      null,
      _Tools(),
      () => user,
      () => null,
      () {},
      preferences: preferences,
    );
    addTearDown(() async {
      if (!cubit.isClosed) await cubit.close();
    });
    return cubit;
  }

  setUp(() {
    user = 'account-a';
    SharedPreferences.setMockInitialValues({});
  });

  test(
    'one agreement survives restart, new chats and logout for the same account',
    () async {
      final first = create(SharedAppPreferences());
      await first.restoreConsent();
      expect(first.state.enabled, false);
      await first.enable();
      first.newConversation('Hello');
      expect(first.state.enabled, true);
      user = null;
      first.reset();
      expect(first.state.enabled, false);
      await first.close();
      user = 'account-a';
      final restarted = create(SharedAppPreferences());
      await restarted.restoreConsent();
      expect(restarted.state.enabled, true);
    },
  );

  test(
    'each account agrees separately and disabling persists across restart',
    () async {
      final preferences = SharedAppPreferences();
      final cubit = create(preferences);
      await cubit.enable();
      user = 'account-b';
      cubit.reset();
      await cubit.restoreConsent();
      expect(cubit.state.enabled, false);
      await cubit.enable();
      user = 'account-a';
      cubit.reset();
      await cubit.restoreConsent();
      expect(cubit.state.enabled, true);
      await cubit.disable();
      await cubit.close();
      final restarted = create(SharedAppPreferences());
      await restarted.restoreConsent();
      expect(restarted.state.enabled, false);
      user = 'account-b';
      restarted.reset();
      await restarted.restoreConsent();
      expect(restarted.state.enabled, true);
    },
  );

  test('late saved permission cannot enable another account', () async {
    final preferences = _Preferences()..readGate = Completer<String?>();
    final cubit = create(preferences);
    final restore = cubit.restoreConsent();
    await Future<void>.delayed(Duration.zero);
    user = 'account-b';
    cubit.reset();
    preferences.readGate!.complete('granted');
    await restore;
    expect(cubit.state.enabled, false);
  });

  test('late agreement write cannot enable another account', () async {
    final preferences = _Preferences()..writeGate = Completer<void>();
    final cubit = create(preferences);
    final enable = cubit.enable();
    await Future<void>.delayed(Duration.zero);
    user = 'account-b';
    cubit.reset();
    preferences.writeGate!.complete();
    await enable;
    expect(cubit.state.enabled, false);
    user = 'account-a';
    cubit.reset();
    await cubit.restoreConsent();
    expect(cubit.state.enabled, true);
  });

  test(
    'failed storage does not enable AI and a retry can save agreement',
    () async {
      final preferences = _Preferences()..failWrite = true;
      final cubit = create(preferences);
      await expectLater(cubit.enable(), throwsStateError);
      expect(cubit.state.enabled, false);
      preferences.failWrite = false;
      await cubit.enable();
      expect(cubit.state.enabled, true);
      preferences.failRead = true;
      cubit.reset();
      await cubit.restoreConsent();
      expect(cubit.state.enabled, false);
    },
  );

  test(
    'revoking while agreement is being written wins and remains revoked',
    () async {
      final preferences = _Preferences()..writeGate = Completer<void>();
      final cubit = create(preferences);
      final enable = cubit.enable();
      final disable = cubit.disable();
      preferences.writeGate!.complete();
      await Future.wait([enable, disable]);
      expect(cubit.state.enabled, false);
      await cubit.restoreConsent();
      expect(cubit.state.enabled, false);
    },
  );
}
