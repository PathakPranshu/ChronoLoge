import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_quill/flutter_quill.dart' as q;
import 'package:url_launcher/url_launcher.dart';

import 'encrypted_media_image.dart';
import 'messages.dart';
import '../themes/app_tokens.dart';

// The journal editor's box: white (the card colour) with a thin outline.
const _journalRadius = 22.0;

/// The diary's Title field, styled like the editor box below it.
InputDecoration journalTitleDecoration(BuildContext context) {
  final colors = Theme.of(context).colorScheme;
  OutlineInputBorder outline(Color color, [double width = 1]) =>
      OutlineInputBorder(
        borderRadius: BorderRadius.circular(_journalRadius),
        borderSide: BorderSide(color: color, width: width),
      );
  return InputDecoration(
    hintText: 'Title',
    fillColor: colors.surfaceContainerLow,
    border: outline(colors.outlineVariant),
    enabledBorder: outline(colors.outlineVariant),
    disabledBorder: outline(colors.outlineVariant),
    focusedBorder: outline(colors.primary, 2),
  );
}

/// The diary text with its formatting and photos.
///
/// It is saved twice: [json] keeps the formatting, and [text] is the plain
/// copy used by search and AI summaries.
class JournalController extends q.QuillController {
  JournalController()
    : super(
        document: q.Document(),
        selection: const TextSelection.collapsed(offset: 0),
      );

  String get json => jsonEncode(document.toDelta().toJson());
  String get text {
    final content = document
        .toDelta()
        .toList()
        .map((op) => op.data)
        .whereType<String>()
        .join();
    return content.endsWith('\n')
        ? content.substring(0, content.length - 1)
        : content;
  }

  void load(String plain, String? rich) {
    if (rich != null) {
      try {
        document = q.Document.fromJson(jsonDecode(rich) as List);
        return;
      } on Object {
        // Older or damaged documents still have a plain-text copy.
      }
    }
    document = q.Document.fromJson([
      ..._withLinks(plain),
      {'insert': '\n'},
    ]);
  }

  // The news sources in an AI summary come as [name](address).
  static final _link = RegExp(r'\[([^\[\]\n]+)\]\((https://[^\s()]+)\)');

  static List<Map<String, Object>> _withLinks(String plain) {
    final parts = <Map<String, Object>>[];
    var end = 0;
    for (final link in _link.allMatches(plain)) {
      if (link.start > end) {
        parts.add({'insert': plain.substring(end, link.start)});
      }
      parts.add({
        'insert': link[1]!,
        'attributes': {'link': link[2]!},
      });
      end = link.end;
    }
    if (end < plain.length) parts.add({'insert': plain.substring(end)});
    return parts;
  }

  /// The address of the link at [offset], or null. Right after a link is not
  /// on it, so tapping below the text still places the cursor there.
  String? linkAt(int offset) {
    final link = document.collectStyle(offset, 0).attributes['link'];
    return link?.value as String?;
  }

  void insertPhotos(Iterable<String> paths) {
    for (final path in paths) {
      final index = selection.start.clamp(0, document.length - 1);
      replaceText(
        index,
        0,
        q.BlockEmbed.image(path),
        TextSelection.collapsed(offset: index + 1),
      );
    }
  }

  // Goes backwards, so removing one photo doesn't shift the ones before it.
  void removePhoto(String path) {
    var offset = document.length;
    for (final op in document.toDelta().toList().reversed) {
      offset -= op.length!;
      if (op.data is Map && (op.data as Map)['image'] == path) {
        replaceText(offset, 1, '', TextSelection.collapsed(offset: offset));
      }
    }
  }
}

/// The writing area with its font, photo and bold/italic/underline buttons.
class JournalEditor extends StatefulWidget {
  const JournalEditor({
    super.key,
    required this.controller,
    required this.images,
    this.readOnly = false,
  });
  final JournalController controller;
  final List<String> images;
  final bool readOnly;
  @override
  State<JournalEditor> createState() => _JournalEditorState();
}

class _JournalEditorState extends State<JournalEditor> {
  final focus = FocusNode();
  final scroll = ScrollController();

  @override
  void dispose() {
    focus.dispose();
    scroll.dispose();
    super.dispose();
  }

  // Opens a tapped link. Returns false for any other tap, which then moves
  // the cursor as usual.
  bool _openLink(
    TapUpDetails details,
    TextPosition Function(Offset offset) positionAt,
  ) {
    final offset = positionAt(details.globalPosition).offset;
    final uri = Uri.tryParse(widget.controller.linkAt(offset) ?? '');
    if (uri == null || !uri.isScheme('https')) return false;
    tryOrShow(context, () async {
      if (!await launchUrl(uri, mode: LaunchMode.externalApplication)) {
        throw StateError('No app opened the link');
      }
    }, 'Could not open this link.');
    return true;
  }

  Future<void> _insertAttachedPhoto() async {
    final document = widget.controller.document;
    final paths = List.of(widget.images);
    final path = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              'Insert a photo',
              style: Theme.of(context).textTheme.titleLarge,
            ),
            Flexible(
              child: GridView.builder(
                shrinkWrap: true,
                padding: const EdgeInsets.all(AppSpacing.lg),
                gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                  maxCrossAxisExtent: 150,
                  crossAxisSpacing: 8,
                  mainAxisSpacing: 8,
                ),
                itemCount: paths.length,
                itemBuilder: (context, index) => Semantics(
                  button: true,
                  label: 'Photo ${index + 1}',
                  child: InkWell(
                    onTap: () => Navigator.pop(context, paths[index]),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(12),
                      child: EncryptedMediaImage(filePath: paths[index]),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
    // The day may have changed, or the photo been deleted, meanwhile.
    if (mounted &&
        path != null &&
        identical(document, widget.controller.document) &&
        widget.images.contains(path)) {
      widget.controller.insertPhotos([path]);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final c = widget.controller;
    c.readOnly = widget.readOnly;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors.surfaceContainerLow,
        borderRadius: BorderRadius.circular(_journalRadius),
        border: Border.all(color: colors.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ListenableBuilder(
            listenable: c,
            builder: (context, _) {
              final attrs = c.getSelectionStyle().attributes;
              final font = attrs[q.Attribute.font.key]?.value;
              return Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  PopupMenuButton<String>(
                    enabled: !widget.readOnly,
                    tooltip: 'Writing font',
                    onSelected: (value) => c.formatSelection(
                      q.FontAttribute(value == 'Default' ? null : value),
                    ),
                    itemBuilder: (_) => [
                      for (final name in [
                        'Default',
                        'Spectral',
                        'CourierPrime',
                      ])
                        PopupMenuItem(
                          value: name,
                          child: Text(
                            name == 'CourierPrime' ? 'Typewriter' : name,
                            style: TextStyle(
                              fontFamily: name == 'Default' ? null : name,
                            ),
                          ),
                        ),
                    ],
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: AppSpacing.lg,
                        vertical: AppSpacing.md,
                      ),
                      child: Text(
                        switch (font) {
                          'CourierPrime' => 'Typewriter',
                          'Spectral' => 'Spectral',
                          _ => 'Default',
                        },
                        style: TextStyle(
                          color: colors.primary,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
                  if (widget.images.isNotEmpty)
                    IconButton(
                      tooltip: 'Insert an attached photo',
                      onPressed: widget.readOnly ? null : _insertAttachedPhoto,
                      icon: const Icon(Icons.photo_library_outlined),
                    ),
                  for (final (attr, icon, label) in [
                    (q.Attribute.bold, Icons.format_bold, 'Bold'),
                    (q.Attribute.italic, Icons.format_italic, 'Italic'),
                    (
                      q.Attribute.underline,
                      Icons.format_underlined,
                      'Underline',
                    ),
                  ])
                    IconButton(
                      tooltip: label,
                      isSelected: attrs.containsKey(attr.key),
                      color: attrs.containsKey(attr.key)
                          ? colors.primary
                          : colors.onSurfaceVariant,
                      onPressed: widget.readOnly
                          ? null
                          : () => c.formatSelection(
                              attrs.containsKey(attr.key)
                                  ? q.Attribute.clone(attr, null)
                                  : attr,
                            ),
                      icon: Icon(icon),
                    ),
                ],
              );
            },
          ),
          Divider(height: 1, color: colors.outlineVariant),
          q.QuillEditor(
            controller: c,
            focusNode: focus,
            scrollController: scroll,
            config: q.QuillEditorConfig(
              scrollable: false,
              minHeight: 175,
              padding: const EdgeInsets.all(AppSpacing.xl),
              placeholder: 'Write about your day…',
              onTapUp: _openLink,
              embedBuilders: [_PhotoBuilder(widget.images)],
            ),
          ),
        ],
      ),
    );
  }
}

/// Draws a photo inside the text, as long as it still belongs to the day.
class _PhotoBuilder extends q.EmbedBuilder {
  _PhotoBuilder(this.images);
  final List<String> images;
  @override
  String get key => q.BlockEmbed.imageType;
  @override
  Widget build(BuildContext context, q.EmbedContext embedContext) {
    final path = embedContext.node.value.data;
    if (path is! String || !images.contains(path)) {
      return const Icon(Icons.image_not_supported_outlined);
    }
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(14),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 300),
          child: EncryptedMediaImage(filePath: path, fit: BoxFit.contain),
        ),
      ),
    );
  }
}
