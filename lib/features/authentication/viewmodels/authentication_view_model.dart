import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_sign_in/google_sign_in.dart';

import '../../../core/database/account_storage.dart';
import '../models/auth_mode.dart';
import '../models/authentication_state.dart';
import '../../security/app_lock_providers.dart';

final firebaseAuthProvider = Provider<FirebaseAuth>(
  (ref) => FirebaseAuth.instance,
);

final authenticatedUserProvider = StreamProvider<User?>((ref) {
  // userChanges also refreshes the UI when profile fields such as name change.
  return ref.watch(firebaseAuthProvider).userChanges();
});

final authenticationViewModelProvider =
    NotifierProvider<AuthenticationViewModel, AuthenticationState>(
      AuthenticationViewModel.new,
    );

/// Handles Firebase sign-in, registration, Google sign-in, and sign-out.
class AuthenticationViewModel extends Notifier<AuthenticationState> {
  bool _googleSignInInitialized = false;

  FirebaseAuth get _auth => ref.read(firebaseAuthProvider);

  @override
  AuthenticationState build() => const AuthenticationState();

  void selectMode(AuthMode mode) {
    state = state.copyWith(mode: mode, clearError: true);
  }

  void clearError() {
    if (state.errorMessage != null) {
      state = state.copyWith(clearError: true);
    }
  }

  Future<bool> signIn({required String email, required String password}) async {
    return _runAuthAction(
      () => _auth.signInWithEmailAndPassword(
        email: email.trim(),
        password: password,
      ),
    );
  }

  Future<bool> register({
    required String name,
    required String email,
    required String password,
    required String confirmPassword,
  }) async {
    final cleanName = name.trim();
    if (cleanName.isEmpty) {
      state = state.copyWith(errorMessage: 'Enter your name.');
      return false;
    }
    if (password != confirmPassword) {
      state = state.copyWith(errorMessage: 'The passwords do not match.');
      return false;
    }

    return _runAuthAction(() async {
      final account = await _auth.createUserWithEmailAndPassword(
        email: email.trim(),
        password: password,
      );
      await account.user?.updateDisplayName(cleanName);
      return account;
    });
  }

  Future<bool> signInWithGoogle() async {
    state = state.copyWith(isLoading: true, clearError: true);

    try {
      await _initializeGoogleSignIn();
      final googleUser = await GoogleSignIn.instance.authenticate();
      final googleAuthentication = googleUser.authentication;
      final credential = GoogleAuthProvider.credential(
        idToken: googleAuthentication.idToken,
      );
      await _auth.signInWithCredential(credential);
      state = state.copyWith(isLoading: false, clearError: true);
      return true;
    } on GoogleSignInException catch (error) {
      if (error.code == GoogleSignInExceptionCode.canceled) {
        state = state.copyWith(isLoading: false, clearError: true);
        return false;
      }
      state = state.copyWith(
        isLoading: false,
        errorMessage: _googleErrorMessage(error),
      );
      return false;
    } on FirebaseAuthException catch (error) {
      state = state.copyWith(
        isLoading: false,
        errorMessage: _firebaseErrorMessage(error),
      );
      return false;
    } catch (_) {
      state = state.copyWith(
        isLoading: false,
        errorMessage: 'Google sign-in could not be completed.',
      );
      return false;
    }
  }

  Future<bool> updateDisplayName(String name) async {
    final cleanName = name.trim();
    if (cleanName.isEmpty) {
      state = state.copyWith(errorMessage: 'Enter your name.');
      return false;
    }

    final user = _auth.currentUser;
    if (user == null) {
      state = state.copyWith(
        errorMessage: 'Sign in before changing your name.',
      );
      return false;
    }

    state = state.copyWith(isLoading: true, clearError: true);
    try {
      await user.updateDisplayName(cleanName);
      state = state.copyWith(isLoading: false, clearError: true);
      return true;
    } on FirebaseAuthException catch (error) {
      state = state.copyWith(
        isLoading: false,
        errorMessage: _firebaseErrorMessage(error),
      );
      return false;
    } catch (_) {
      state = state.copyWith(
        isLoading: false,
        errorMessage: 'Could not update your name. Please try again.',
      );
      return false;
    }
  }

  /// Emails a password reset link. Returns an error message, or null once
  /// sent. Firebase doesn't reveal whether an account exists for [email].
  Future<String?> sendPasswordReset(String email) async {
    final address = email.trim();
    if (!address.contains('@') || !address.contains('.')) {
      return 'Enter a valid email address.';
    }
    try {
      await _auth.sendPasswordResetEmail(email: address);
      return null;
    } on FirebaseAuthException catch (error) {
      return _firebaseErrorMessage(error);
    } catch (_) {
      return 'The reset email could not be sent. Please try again.';
    }
  }

  /// Whether the user can sign in with an email and password, as opposed to
  /// only with Google.
  bool get hasPassword =>
      _auth.currentUser?.providerData.any(
        (info) => info.providerId == EmailAuthProvider.PROVIDER_ID,
      ) ??
      false;

  // Sends a confirmation link to [newEmail]; the address changes once the
  // user opens it.
  Future<bool> changeEmail({required String newEmail, String? password}) async {
    final email = newEmail.trim();
    if (!email.contains('@')) {
      state = state.copyWith(errorMessage: 'Enter a valid email address.');
      return false;
    }
    return _runAccountAction(() async {
      final user = await _reauthenticate(password);
      await user.verifyBeforeUpdateEmail(email);
    });
  }

  Future<bool> changePassword({
    required String currentPassword,
    required String newPassword,
    required String confirmPassword,
  }) async {
    if (newPassword.length < 6) {
      state = state.copyWith(
        errorMessage: 'Use a stronger password with at least 6 characters.',
      );
      return false;
    }
    if (newPassword != confirmPassword) {
      state = state.copyWith(errorMessage: 'The passwords do not match.');
      return false;
    }
    return _runAccountAction(() async {
      final user = await _reauthenticate(currentPassword);
      await user.updatePassword(newPassword);
    });
  }

  /// Deletes the cloud backups and the Firebase account, then erases the
  /// account's diary from this phone and clears its sign-in state.
  Future<bool> deleteAccount({
    String? password,
    required Future<void> Function() deleteCloudBackups,
    required Future<void> Function() eraseThisPhone,
  }) async {
    final userId = _auth.currentUser?.uid;
    final deleted = await _runAccountAction(() async {
      final user = await _reauthenticate(password);
      await deleteCloudBackups();
      await user.delete();
    });
    if (!deleted) return false;
    // The account is gone either way; a leftover file isn't worth an error.
    try {
      await eraseThisPhone();
    } catch (_) {}
    await _clearLocalSession(userId);
    state = const AuthenticationState();
    return true;
  }

  // Firebase requires a recent sign-in before changing the email or
  // password, or deleting the account.
  Future<User> _reauthenticate(String? password) async {
    final user = _auth.currentUser;
    if (user == null) throw StateError('Sign in first.');
    final AuthCredential credential;
    if (hasPassword) {
      if (password == null || password.isEmpty) {
        throw FirebaseAuthException(code: 'missing-password');
      }
      credential = EmailAuthProvider.credential(
        email: user.email ?? '',
        password: password,
      );
    } else {
      await _initializeGoogleSignIn();
      final googleUser = await GoogleSignIn.instance.authenticate();
      credential = GoogleAuthProvider.credential(
        idToken: googleUser.authentication.idToken,
      );
    }
    await user.reauthenticateWithCredential(credential);
    return user;
  }

  Future<bool> _runAccountAction(Future<void> Function() action) async {
    state = state.copyWith(isLoading: true, clearError: true);
    try {
      await action();
      state = state.copyWith(isLoading: false, clearError: true);
      return true;
    } on FirebaseAuthException catch (error) {
      state = state.copyWith(
        isLoading: false,
        errorMessage: switch (error.code) {
          'missing-password' => 'Enter your current password.',
          'invalid-credential' ||
          'wrong-password' => 'That password is incorrect.',
          'requires-recent-login' =>
            'For your security, sign out and sign in again, then retry.',
          _ => _firebaseErrorMessage(error),
        },
      );
      return false;
    } on GoogleSignInException catch (error) {
      state = state.copyWith(
        isLoading: false,
        errorMessage: error.code == GoogleSignInExceptionCode.canceled
            ? 'Confirm with Google to continue.'
            : _googleErrorMessage(error),
      );
      return false;
    } catch (_) {
      state = state.copyWith(
        isLoading: false,
        errorMessage: 'That could not be completed. Please try again.',
      );
      return false;
    }
  }

  Future<bool> signOut() async {
    state = state.copyWith(isLoading: true, clearError: true);
    final userId = _auth.currentUser?.uid;
    try {
      await _auth.signOut();
    } catch (_) {
      state = state.copyWith(
        isLoading: false,
        errorMessage: 'Could not sign out. Please try again.',
      );
      return false;
    }

    await _clearLocalSession(userId);
    state = const AuthenticationState();
    return true;
  }

  // Signs out of Google, forgets the app-lock PIN and locks the app.
  Future<void> _clearLocalSession(String? userId) async {
    if (_googleSignInInitialized) {
      try {
        await GoogleSignIn.instance.signOut();
      } catch (_) {
        // Firebase is already signed out, so stale Google state must not
        // prevent the application from locking.
      }
    }

    if (userId != null) {
      try {
        await ref.read(appLockServiceProvider).clear(userId);
      } catch (_) {
        // Firebase is already signed out, so local cleanup can be retried later.
      }
    }
    ref.read(appLockSessionProvider.notifier).lock();
    // The diary stays on the phone, locked to this account; the background
    // worker stops opening it until someone signs in again.
    await AccountStorage.setActive(null);
  }

  Future<bool> _runAuthAction(Future<UserCredential> Function() action) async {
    state = state.copyWith(isLoading: true, clearError: true);
    try {
      await action();
      state = state.copyWith(isLoading: false, clearError: true);
      return true;
    } on FirebaseAuthException catch (error) {
      state = state.copyWith(
        isLoading: false,
        errorMessage: _firebaseErrorMessage(error),
      );
      return false;
    } catch (_) {
      state = state.copyWith(
        isLoading: false,
        errorMessage: 'Authentication failed. Please try again.',
      );
      return false;
    }
  }

  Future<void> _initializeGoogleSignIn() async {
    if (_googleSignInInitialized) return;

    final iosClientId = Firebase.app().options.iosClientId;
    if (defaultTargetPlatform == TargetPlatform.iOS && iosClientId == null) {
      throw StateError('The iOS Google client ID has not been configured.');
    }

    await GoogleSignIn.instance.initialize(
      clientId: defaultTargetPlatform == TargetPlatform.iOS
          ? iosClientId
          : null,
    );
    _googleSignInInitialized = true;
  }

  String _firebaseErrorMessage(FirebaseAuthException error) {
    return switch (error.code) {
      'invalid-email' => 'Enter a valid email address.',
      'invalid-credential' ||
      'user-not-found' ||
      'wrong-password' => 'The email or password is incorrect.',
      'email-already-in-use' =>
        'An account already exists for this email address.',
      'weak-password' => 'Use a stronger password with at least 6 characters.',
      'user-disabled' => 'This account has been disabled.',
      'operation-not-allowed' =>
        'This sign-in method is not enabled in Firebase yet.',
      'network-request-failed' =>
        'Check your internet connection and try again.',
      'too-many-requests' => 'Too many attempts. Please wait and try again.',
      _ => error.message ?? 'Authentication failed. Please try again.',
    };
  }

  String _googleErrorMessage(GoogleSignInException error) {
    return switch (error.code) {
      GoogleSignInExceptionCode.clientConfigurationError ||
      GoogleSignInExceptionCode.providerConfigurationError =>
        'Google sign-in still needs its Firebase platform configuration.',
      GoogleSignInExceptionCode.interrupted =>
        'Google sign-in was interrupted. Please try again.',
      _ => error.description ?? 'Google sign-in could not be completed.',
    };
  }
}
