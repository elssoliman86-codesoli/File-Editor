import 'dart:typed_data';

/// A file the user attached to the project: its readable text.
class AiAttachment {
  const AiAttachment({
    required this.name,
    required this.text,
    this.images = const [],
  });
  final String name;
  final String text;

  /// Page pictures (JPEG) of a scanned file whose text must still be read
  /// by a vision model; [text] is empty until then.
  final List<Uint8List> images;

  bool get needsOcr => text.isEmpty && images.isNotEmpty;

  /// Most files that can be attached to one request.
  static const maxFiles = 3;

  /// Characters of attached text sent to the model, shared by all files.
  static const totalBudget = 40000;

  /// Characters of each file shown to the planning step.
  static const previewChars = 2500;

  /// The attachments cut to fit [totalBudget] (every file gets an equal
  /// share). The flag says whether anything was cut.
  static (List<AiAttachment>, bool) fit(List<AiAttachment> files) {
    if (files.isEmpty) return (const [], false);
    final share = totalBudget ~/ files.length;
    var cut = false;
    final out = <AiAttachment>[];
    for (final f in files) {
      if (f.text.length > share) {
        cut = true;
        out.add(AiAttachment(name: f.name, text: f.text.substring(0, share)));
      } else {
        out.add(f);
      }
    }
    return (out, cut);
  }
}
