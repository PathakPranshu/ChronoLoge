import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../database/database_providers.dart';
import 'media_encryption_service.dart';

/// Encrypts media with the signed-in account's own key and folders.
final mediaEncryptionServiceProvider = Provider<MediaEncryptionService>((ref) {
  final account = ref.watch(accountProvider);
  if (account == null) throw StateError('Sign in to use diary media.');
  return MediaEncryptionService(account);
});
