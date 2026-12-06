import '../../../../core/database/diary_database.dart';

class TrashRepository {
  const TrashRepository(this._diaryDatabase);

  final DiaryDatabase _diaryDatabase;

  Future<List<DiaryEntryMap>> getTrashedEntries() {
    return _diaryDatabase.getTrashedEntries();
  }

  Future<void> restoreEntry(String date) {
    return _diaryDatabase.restoreEntry(date);
  }

  Future<void> permanentlyDeleteEntry(String date) {
    return _diaryDatabase.permanentlyDeleteEntry(date);
  }

  Future<int> permanentlyDeleteExpiredEntries() {
    return _diaryDatabase.permanentlyDeleteExpiredEntries();
  }

  Future<List<Map<String, Object?>>> getTrashedImages() {
    return _diaryDatabase.getTrashedImages();
  }

  Future<void> restoreImage(int imageId) {
    return _diaryDatabase.restoreImage(imageId);
  }

  Future<void> permanentlyDeleteImage(int imageId) {
    return _diaryDatabase.permanentlyDeleteImage(imageId);
  }

  Future<int> permanentlyDeleteExpiredImages() {
    return _diaryDatabase.permanentlyDeleteExpiredImages();
  }
}
