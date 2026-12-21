# Third-party licenses

This summary is reviewed manually on 2026-11-20; `pubspec.lock` records the exact transitive graph after package resolution.

- Flutter and Dart SDK: BSD 3-Clause.
- flutter_quill and pdfrx: MIT.
- pdf / printing: Apache License 2.0.
- flutter_tts and speech_to_text: BSD-3-Clause / MIT-family licenses (they use the speech services installed on the device).
- PDFium: BSD-style license; bundled through pdfrx's native dependency chain.
- archive, xml, Riverpod, go_router, file_picker, image_picker, shared_preferences, path_provider, sqflite, share_plus, enough_convert, crypto, intl and related Dart packages: permissive MIT/BSD-family licenses; consult package license files for their exact notices.
- image: BSD-family image codec package; consult its exact package LICENSE in the resolved dependency graph.
- Tajawal: SIL Open Font License 1.1 (`assets/fonts/Tajawal-OFL.txt`).
- Noto Naskh Arabic: SIL Open Font License 1.1 (`assets/fonts/NotoNaskhArabic-OFL.txt`).

No MuPDF or iText code is included. No Syncfusion component is included.
