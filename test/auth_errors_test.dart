// Login / sign-up error messages: no raw technical text for the user.
// Run: flutter test test/auth_errors_test.dart
import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mad_job_recruitment_system/services/auth_service.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  group('AE - auth errors', () {
    test('AE-01 no connection is recognised however it arrives', () {
      expect(AuthService.isNetworkError(const SocketException('Failed host lookup')), isTrue);
      expect(AuthService.isNetworkError(TimeoutException('slow')), isTrue);
      expect(
        AuthService.isNetworkError(AuthException(
            "ClientException with SocketException: Failed host lookup: 'abc.supabase.co'")),
        isTrue,
      );
    });

    test('AE-02 real auth answers are not treated as "no connection"', () {
      expect(AuthService.isNetworkError(AuthException('Invalid login credentials')), isFalse);
      expect(AuthService.isNetworkError(AuthException('Email not confirmed')), isFalse);
      expect(AuthService.isNetworkError(Exception('duplicate key value')), isFalse);
    });

    test('AE-03 an unfinished account shows its message as is', () {
      final e = AccountSetupException('Your account setup did not finish. Please contact support.');
      expect(e.toString(), 'Your account setup did not finish. Please contact support.');
    });
  });
}
