import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as path;
import 'package:path_provider/path_provider.dart';

/// Keeps downloaded place photos on the phone so they show instantly, work
/// offline and are fetched from Wikimedia or Google only once.
abstract final class PhotoCache {
  static Future<Directory>? _directory;

  static Future<Directory> _folder() => _directory ??= () async {
    final base = await getApplicationSupportDirectory();
    final folder = Directory(path.join(base.path, 'place_photos'));
    await folder.create(recursive: true);
    return folder;
  }();

  /// A short, stable file name for any text such as a URL.
  static String keyFor(String text) {
    var hash = 0xcbf29ce484222325;
    for (final unit in utf8.encode(text)) {
      hash = ((hash ^ unit) * 0x100000001b3) & 0xFFFFFFFFFFFFFFFF;
    }
    return hash.toUnsigned(64).toRadixString(16);
  }

  static Future<File> _file(String key, String extension) async =>
      File(path.join((await _folder()).path, '$key.$extension'));

  /// The saved photo for [key], if it was downloaded before.
  static Future<File?> image(String key) async {
    final file = await _file(key, 'img');
    return await file.exists() ? file : null;
  }

  /// Downloads [url] and saves it under [key]; null if the download fails.
  static Future<File?> download(
    String key,
    Uri url, {
    Map<String, String>? headers,
  }) async {
    try {
      final response = await http
          .get(url, headers: headers)
          .timeout(const Duration(seconds: 20));
      if (response.statusCode != 200 || response.bodyBytes.isEmpty) {
        return null;
      }
      final file = await _file(key, 'img');
      final partial = File('${file.path}.part');
      await partial.writeAsBytes(response.bodyBytes, flush: true);
      return await partial.rename(file.path);
    } catch (_) {
      return null;
    }
  }

  /// Small details saved next to a photo, such as its credits.
  static Future<Map<String, dynamic>?> readDetails(String key) async {
    try {
      final file = await _file(key, 'json');
      if (!await file.exists()) return null;
      return jsonDecode(await file.readAsString()) as Map<String, dynamic>;
    } catch (_) {
      return null;
    }
  }

  static Future<void> writeDetails(String key, Map<String, dynamic> details) =>
      _file(
        key,
        'json',
      ).then((file) => file.writeAsString(jsonEncode(details), flush: true));

  /// The saved copy of [url], downloading it the first time; falls back to
  /// loading it over the network if it can't be saved.
  static Future<ImageProvider> provider(
    Uri url, {
    Map<String, String>? headers,
  }) async {
    final key = keyFor(url.toString());
    final file = await image(key) ?? await download(key, url, headers: headers);
    return file != null
        ? FileImage(file)
        : NetworkImage(url.toString(), headers: headers);
  }
}

/// Builds with the saved copy of a photo once it is ready, or with null
/// while it is being fetched the first time.
class CachedPhoto extends StatefulWidget {
  const CachedPhoto({
    required this.url,
    required this.builder,
    this.headers,
    super.key,
  });

  final Uri url;
  final Map<String, String>? headers;
  final Widget Function(BuildContext context, ImageProvider? image) builder;

  @override
  State<CachedPhoto> createState() => _CachedPhotoState();
}

class _CachedPhotoState extends State<CachedPhoto> {
  late Future<ImageProvider> _image = _load();

  Future<ImageProvider> _load() =>
      PhotoCache.provider(widget.url, headers: widget.headers);

  @override
  void didUpdateWidget(CachedPhoto old) {
    super.didUpdateWidget(old);
    if (old.url != widget.url) _image = _load();
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<ImageProvider>(
    future: _image,
    builder: (context, snapshot) => widget.builder(context, snapshot.data),
  );
}
