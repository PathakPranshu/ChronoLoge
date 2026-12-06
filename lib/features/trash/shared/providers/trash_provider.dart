import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/database/database_providers.dart';
import '../../data/repositories/trash_repository.dart';

final trashRepositoryProvider = Provider<TrashRepository>((ref) {
  return TrashRepository(ref.watch(diaryDatabaseProvider));
});
