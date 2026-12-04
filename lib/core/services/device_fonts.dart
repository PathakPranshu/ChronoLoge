import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

const _channel = MethodChannel('chronologe/fonts');

Future<String?> pickAppleFont() => _channel.invokeMethod<String>('pickFamily');

final effectiveFontProvider = FutureProvider.family<String?, String>((
  ref,
  preferred,
) async {
  if (preferred.isEmpty) return null;
  final available = defaultTargetPlatform == TargetPlatform.iOS
      ? await _channel.invokeMethod<bool>('hasFamily', preferred) ?? false
      : (await ref.watch(deviceFontsProvider.future)).contains(preferred);
  return available ? preferred : null;
});

final deviceFontsProvider = FutureProvider<List<String>>((ref) async {
  try {
    final names = await _channel.invokeListMethod<String>('families');
    return (names ?? []).where((name) => name.isNotEmpty).toSet().toList()
      ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
  } on MissingPluginException {
    return const [];
  }
});
