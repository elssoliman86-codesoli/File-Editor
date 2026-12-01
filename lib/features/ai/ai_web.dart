import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;

/// Small, safe web helpers used while generating a document: Wikipedia for
/// research, and Wikimedia Commons (or a direct link from the model) for
/// photos. Every call is best-effort: a failure returns null / empty and the
/// document is still produced.
class AiWeb {
  AiWeb({HttpClient Function()? clientFactory, this.apiHost})
    : _factory = clientFactory ?? HttpClient.new;

  final HttpClient Function() _factory;

  /// Overrides the host of the Wikipedia / Commons API (tests).
  final String? apiHost;

  static const maxImageBytes = 6 * 1024 * 1024;
  static const _agent = 'Midad/0.2 (document editor; https://github.com/)';

  Future<Uint8List?> _get(
    Uri uri, {
    int limit = 2 * 1024 * 1024,
    Duration timeout = const Duration(seconds: 20),
  }) async {
    final client = _factory()..connectionTimeout = const Duration(seconds: 10);
    try {
      final request = await client.getUrl(uri).timeout(timeout);
      request.headers.set(HttpHeaders.userAgentHeader, _agent);
      final response = await request.close().timeout(timeout);
      if (response.statusCode < 200 || response.statusCode >= 300) {
        await response.drain<void>();
        return null;
      }
      final builder = BytesBuilder(copy: false);
      await for (final chunk in response.timeout(timeout)) {
        builder.add(chunk);
        if (builder.length > limit) return null;
      }
      return builder.takeBytes();
    } on Object {
      return null;
    } finally {
      client.close(force: true);
    }
  }

  Future<Map<String, dynamic>?> _json(Uri uri) async {
    final bytes = await _get(uri);
    if (bytes == null) return null;
    try {
      final decoded = jsonDecode(utf8.decode(bytes));
      return decoded is Map<String, dynamic> ? decoded : null;
    } on FormatException {
      return null;
    }
  }

  Uri _api(String host, Map<String, String> query) => Uri(
    scheme: apiHost == null ? 'https' : 'http',
    host: apiHost == null ? host : apiHost!.split(':').first,
    port: apiHost == null ? null : int.parse(apiHost!.split(':').last),
    path: '/w/api.php',
    queryParameters: query,
  );

  /// Intro extracts of the best Wikipedia matches for each query, formatted as
  /// numbered sources the model can cite. Empty when nothing was found.
  Future<String> research(List<String> queries, {required bool arabic}) async {
    final out = StringBuffer();
    final seen = <String>{};
    var n = 0;
    for (final query in queries.take(3)) {
      if (query.trim().isEmpty) continue;
      for (final lang in arabic ? const ['ar', 'en'] : const ['en']) {
        final json = await _json(
          _api('$lang.wikipedia.org', {
            'action': 'query',
            'format': 'json',
            'generator': 'search',
            'gsrsearch': query,
            'gsrlimit': '2',
            'prop': 'extracts|info',
            'inprop': 'url',
            'exintro': '1',
            'explaintext': '1',
            'exlimit': '2',
          }),
        );
        final pages = (json?['query'] as Map?)?['pages'];
        if (pages is! Map) continue;
        final list = pages.values.whereType<Map<dynamic, dynamic>>().toList()
          ..sort(
            (a, b) => ((a['index'] as num?) ?? 9).compareTo(
              (b['index'] as num?) ?? 9,
            ),
          );
        for (final page in list) {
          final url = '${page['fullurl'] ?? ''}';
          var extract = '${page['extract'] ?? ''}'.trim();
          if (extract.isEmpty || !seen.add(url)) continue;
          if (extract.length > 1800) extract = '${extract.substring(0, 1800)}…';
          n++;
          out.writeln('[$n] ${page['title']} - $url\n$extract\n');
        }
        if (n > 0 && lang == 'ar') break;
      }
    }
    return out.toString().trim();
  }

  /// A downloaded, validated and shrunk photo (JPEG bytes), or null.
  Future<Uint8List?> photo({String url = '', String query = ''}) async {
    final uri = Uri.tryParse(url);
    if (uri != null && uri.scheme == 'https' && uri.host.isNotEmpty) {
      final bytes = await _get(
        uri,
        limit: maxImageBytes,
        timeout: const Duration(seconds: 25),
      );
      final ready = bytes == null ? null : await normalizeImage(bytes);
      if (ready != null) return ready;
    }
    final found = await _commonsUrl(query);
    if (found == null) return null;
    final bytes = await _get(
      found,
      limit: maxImageBytes,
      timeout: const Duration(seconds: 25),
    );
    return bytes == null ? null : normalizeImage(bytes);
  }

  Future<Uri?> _commonsUrl(String query) async {
    if (query.trim().isEmpty) return null;
    final json = await _json(
      _api('commons.wikimedia.org', {
        'action': 'query',
        'format': 'json',
        'generator': 'search',
        'gsrnamespace': '6',
        'gsrsearch': '$query filetype:bitmap',
        'gsrlimit': '6',
        'prop': 'imageinfo',
        'iiprop': 'url|mime|size',
        'iiurlwidth': '1000',
      }),
    );
    final pages = (json?['query'] as Map?)?['pages'];
    if (pages is! Map) return null;
    final list = pages.values.whereType<Map<dynamic, dynamic>>().toList()
      ..sort(
        (a, b) =>
            ((a['index'] as num?) ?? 9).compareTo((b['index'] as num?) ?? 9),
      );
    for (final page in list) {
      final infos = page['imageinfo'];
      if (infos is! List || infos.isEmpty || infos.first is! Map) continue;
      final info = infos.first as Map;
      final mime = '${info['mime']}';
      if (mime != 'image/jpeg' && mime != 'image/png') continue;
      final width = (info['width'] as num?) ?? 0;
      if (width < 400) continue;
      final thumb = '${info['thumburl'] ?? info['url'] ?? ''}';
      final uri = Uri.tryParse(thumb);
      if (uri != null && uri.scheme == 'https') return uri;
    }
    return null;
  }

  /// Validates [bytes] as an image and returns a JPEG no wider than 1000 px.
  static Future<Uint8List?> normalizeImage(Uint8List bytes) =>
      compute(_normalize, bytes);
}

Uint8List? _normalize(Uint8List bytes) {
  try {
    var decoded = img.decodeImage(bytes);
    if (decoded == null || decoded.width < 40 || decoded.height < 40) {
      return null;
    }
    if (decoded.width > 1000) decoded = img.copyResize(decoded, width: 1000);
    return Uint8List.fromList(img.encodeJpg(decoded, quality: 84));
  } on Object {
    return null;
  }
}
