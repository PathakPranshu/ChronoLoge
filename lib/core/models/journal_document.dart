import 'dart:convert';

// Only media attached to this entry can be embedded. Row IDs survive backup restores.
String? mapJournalImages(
  String? json,
  List<Map<String, Object?>> media, {
  required bool forStorage,
}) {
  if (json == null) return null;
  final images = <String, String>{};
  for (final row in media.where((row) => row['type'] == 'image')) {
    final id = row['id'].toString();
    final path = row['location'] as String;
    images[forStorage ? path : id] = forStorage ? id : path;
  }
  final result = <Map<String, dynamic>>[];
  try {
    for (final op in jsonDecode(json) as List) {
      final insert = op['insert'];
      if (insert is String) {
        result.add(Map<String, dynamic>.from(op as Map));
      } else if (insert is Map && images.containsKey(insert['image'])) {
        result.add({
          'insert': {'image': images[insert['image']]},
        });
      }
    }
  } on Object {
    if (forStorage) rethrow;
    return null; // Use the searchable text if a restored document is unreadable.
  }
  if (!result.any(
    (op) => op['insert'] is Map || (op['insert'] as String).trim().isNotEmpty,
  )) {
    return null;
  }
  return jsonEncode(result);
}
