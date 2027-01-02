import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/database/database_providers.dart';
import '../../../../core/services/media_encryption_service.dart';
import '../../data/repositories/create_diary_repository.dart';

final createDiaryRepositoryProvider = Provider<CreateDiaryRepository>((ref) {
  return CreateDiaryRepository(
    appDatabase: ref.watch(appDatabaseProvider),
    diaryDatabase: ref.watch(diaryDatabaseProvider),
    trackingDatabase: ref.watch(trackingDatabaseProvider),
    momentsDatabase: ref.watch(momentsDatabaseProvider),
    mediaEncryption: ref.watch(mediaEncryptionServiceProvider),
  );
});
