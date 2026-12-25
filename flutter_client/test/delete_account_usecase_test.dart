import 'package:flutter_test/flutter_test.dart';
import 'package:homesync_client/core/services/firebase_auth_service.dart';
import 'package:homesync_client/features/settings/domain/repositories/settings_repository.dart';
import 'package:homesync_client/features/settings/domain/usecases/delete_account_usecase.dart';

class _Settings implements SettingsRepository {
  _Settings(this.steps, {this.succeeds = true});

  final List<String> steps;
  final bool succeeds;

  @override
  Future<Map<String, dynamic>> deleteAccount() async {
    steps.add('data');
    return {'success': succeeds};
  }
}

class _Auth implements FirebaseAuthService {
  _Auth(this.steps);

  final List<String> steps;

  @override
  Future<void> deleteCurrentUser() async => steps.add('login');

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  test('removes the generated avatars while the server still knows the user',
      () async {
    final steps = <String>[];
    final result = await DeleteAccountUseCase(
      _Settings(steps),
      _Auth(steps),
      deleteGeneratedAvatars: () async => steps.add('avatars'),
    ).execute();

    expect(steps, ['avatars', 'data', 'login']);
    expect(result.isSuccess, isTrue);
  });

  test('a failure with the avatars does not block the deletion', () async {
    final steps = <String>[];
    final result = await DeleteAccountUseCase(
      _Settings(steps),
      _Auth(steps),
      deleteGeneratedAvatars: () async => throw Exception('offline'),
    ).execute();

    expect(steps, ['data', 'login']);
    expect(result.isSuccess, isTrue);
  });

  test('keeps the login when the data could not be deleted', () async {
    final steps = <String>[];
    final result = await DeleteAccountUseCase(
      _Settings(steps, succeeds: false),
      _Auth(steps),
    ).execute();

    expect(steps, ['data']);
    expect(result.isSuccess, isFalse);
  });
}
