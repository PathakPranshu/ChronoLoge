import 'package:image_picker/image_picker.dart';

import '../../places/services/place_search_service.dart';

/// What the user entered in the add/edit note dialog.
class SnippetDraft {
  const SnippetDraft({
    required this.occurredAt,
    required this.text,
    required this.mood,
    required this.retainedImageLocations,
    required this.newImages,
    required this.retainedVoiceMemoLocations,
    required this.newVoiceMemoLocations,
    this.place,
  });

  final DateTime occurredAt;
  final String text;
  final String mood;

  /// Photos and voice memos the note already had and keeps, and new ones.
  final List<String> retainedImageLocations;
  final List<XFile> newImages;
  final List<String> retainedVoiceMemoLocations;
  final List<String> newVoiceMemoLocations;

  /// Where the user says this really happened, when the GPS got it wrong.
  final ChosenPlace? place;
}
