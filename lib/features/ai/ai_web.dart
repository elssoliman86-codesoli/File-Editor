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

  /// A downloaded, validated and shrunk photo (JPEG bytes), or null. Sources
  /// are tried in this order: the link the model gave, links found by the web
  /// chat helper ([pool], best word match first), Wikipedia's lead picture,
  /// Wikimedia Commons and Openverse.
  Future<Uint8List?> photo({
    String url = '',
    String query = '',
    List<String> pool = const [],
  }) async {
    final tried = <String>{};
    Future<Uint8List?> attempt(String link) async {
      final uri = Uri.tryParse(link);
      if (uri == null || uri.scheme != 'https' || uri.host.isEmpty) {
        return null;
      }
      if (!tried.add(link)) return null;
      final bytes = await _get(
        uri,
        limit: maxImageBytes,
        timeout: const Duration(seconds: 25),
      );
      return bytes == null ? null : normalizeImage(bytes);
    }

    final direct = await attempt(url);
    if (direct != null) return direct;
    for (final link in rankLinks(pool, query)) {
      final ready = await attempt(link);
      if (ready != null) return ready;
    }
    for (final finder in [_wikipediaImages, _commonsUrls, _openverseUrls]) {
      final links = await finder(query);
      for (final link in links) {
        final ready = await attempt(link.toString());
        if (ready != null) return ready;
      }
    }
    return null;
  }

  /// [links] sorted so the ones whose address shares words with [query] come
  /// first (the helper chat describes each link in a nearby line).
  static List<String> rankLinks(List<String> links, String query) {
    final words = query
        .toLowerCase()
        .split(RegExp(r'[^a-z0-9\u0600-\u06FF]+'))
        .where((w) => w.length > 2)
        .toSet();
    int score(String link) {
      final lower = Uri.decodeFull(link).toLowerCase();
      return words.where(lower.contains).length;
    }

    final indexed = [for (var i = 0; i < links.length; i++) (i, links[i])];
    indexed.sort((a, b) {
      final c = score(b.$2).compareTo(score(a.$2));
      return c != 0 ? c : a.$1.compareTo(b.$1);
    });
    return [for (final e in indexed) e.$2];
  }

  /// Direct picture links (jpg, png, webp) found in free text, in order.
  static List<String> imageLinks(String text) {
    final pattern = RegExp(
      r'https://[^\s<>"\)\]]+?\.(?:jpe?g|png|webp)(?:\?[^\s<>"\)\]]*)?',
      caseSensitive: false,
    );
    final seen = <String>{};
    return [
      for (final m in pattern.allMatches(text))
        if (seen.add(m.group(0)!)) m.group(0)!,
    ];
  }

  /// Lead pictures of the best Wikipedia articles for [query] (English).
  Future<List<Uri>> _wikipediaImages(String query) async {
    if (query.trim().isEmpty) return const [];
    final json = await _json(
      _api('en.wikipedia.org', {
        'action': 'query',
        'format': 'json',
        'generator': 'search',
        'gsrsearch': query,
        'gsrlimit': '4',
        'prop': 'pageimages',
        'piprop': 'thumbnail',
        'pithumbsize': '960',
      }),
    );
    return _thumbnails(json);
  }

  static List<Uri> _thumbnails(Map<String, dynamic>? json) {
    final pages = (json?['query'] as Map?)?['pages'];
    if (pages is! Map) return const [];
    final list = pages.values.whereType<Map<dynamic, dynamic>>().toList()
      ..sort(
        (a, b) =>
            ((a['index'] as num?) ?? 9).compareTo((b['index'] as num?) ?? 9),
      );
    final out = <Uri>[];
    for (final page in list) {
      final thumb = page['thumbnail'];
      if (thumb is! Map) continue;
      final uri = Uri.tryParse('${thumb['source'] ?? ''}');
      if (uri != null && uri.scheme == 'https') out.add(uri);
    }
    return out;
  }

  Future<List<Uri>> _commonsUrls(String query) async {
    if (query.trim().isEmpty) return const [];
    // Wikimedia only serves a fixed set of thumbnail widths; 960 is one.
    final json = await _json(
      _api('commons.wikimedia.org', {
        'action': 'query',
        'format': 'json',
        'generator': 'search',
        'gsrnamespace': '6',
        'gsrsearch': '$query filetype:bitmap',
        'gsrlimit': '8',
        'prop': 'imageinfo',
        'iiprop': 'url|mime|size',
        'iiurlwidth': '960',
      }),
    );
    final pages = (json?['query'] as Map?)?['pages'];
    if (pages is! Map) return const [];
    final list = pages.values.whereType<Map<dynamic, dynamic>>().toList()
      ..sort(
        (a, b) =>
            ((a['index'] as num?) ?? 9).compareTo((b['index'] as num?) ?? 9),
      );
    final out = <Uri>[];
    for (final page in list) {
      final infos = page['imageinfo'];
      if (infos is! List || infos.isEmpty || infos.first is! Map) continue;
      final info = infos.first as Map;
      final mime = '${info['mime']}';
      if (mime != 'image/jpeg' && mime != 'image/png') continue;
      final width = (info['width'] as num?) ?? 0;
      if (width < 400) continue;
      final uri = Uri.tryParse('${info['thumburl'] ?? info['url'] ?? ''}');
      if (uri != null && uri.scheme == 'https') out.add(uri);
    }
    return out;
  }

  Future<List<Uri>> _openverseUrls(String query) async {
    if (query.trim().isEmpty || apiHost != null) return const [];
    final json = await _json(
      Uri.https('api.openverse.org', '/v1/images/', {
        'q': query,
        'page_size': '6',
        'mature': 'false',
      }),
    );
    final results = json?['results'];
    if (results is! List) return const [];
    return [
      for (final r in results)
        if (r is Map)
          if (Uri.tryParse('${r['thumbnail'] ?? ''}') case final uri?)
            if (uri.scheme == 'https') uri,
    ];
  }

  /// The official logo of an organisation (PNG bytes), found through
  /// Wikidata's "logo image" property, or null. [name] is best given in
  /// English as Wikipedia spells it ("Ain Shams University").
  Future<Uint8List?> logo(String name) async {
    if (name.trim().isEmpty) return null;
    for (final lang in const ['en', 'ar']) {
      final found = await _json(
        _api('www.wikidata.org', {
          'action': 'wbsearchentities',
          'format': 'json',
          'search': name,
          'language': lang,
          'type': 'item',
          'limit': '4',
        }),
      );
      final results = found?['search'];
      if (results is! List) continue;
      for (final r in results.take(4)) {
        final id = r is Map ? '${r['id'] ?? ''}' : '';
        if (id.isEmpty) continue;
        final claims = await _json(
          _api('www.wikidata.org', {
            'action': 'wbgetclaims',
            'format': 'json',
            'entity': id,
            'property': 'P154',
          }),
        );
        final file = logoFileName(claims);
        if (file == null) continue;
        final uri = Uri.https(
          'commons.wikimedia.org',
          '/wiki/Special:FilePath/$file',
          {'width': '500'},
        );
        final bytes = await _get(
          uri,
          limit: maxImageBytes,
          timeout: const Duration(seconds: 25),
        );
        final ready = bytes == null ? null : await normalizeLogo(bytes);
        if (ready != null) return ready;
      }
    }
    return null;
  }

  /// The Commons file name of a `wbgetclaims` answer for property P154.
  static String? logoFileName(Map<String, dynamic>? claims) {
    final list = (claims?['claims'] as Map?)?['P154'];
    if (list is! List) return null;
    for (final claim in list) {
      final value =
          (((claim as Map?)?['mainsnak'] as Map?)?['datavalue']
              as Map?)?['value'];
      if (value is String && value.trim().isNotEmpty) {
        return value.trim().replaceAll(' ', '_');
      }
    }
    return null;
  }

  /// Validates [bytes] as an image and returns a JPEG no wider than 1000 px.
  static Future<Uint8List?> normalizeImage(Uint8List bytes) =>
      compute(_normalize, bytes);

  /// Validates [bytes] as a logo: flattened on white, at most 500 px wide,
  /// kept as a PNG so edges stay sharp.
  static Future<Uint8List?> normalizeLogo(Uint8List bytes) =>
      compute(_normalizeLogo, bytes);
}

img.Image _flatten(img.Image source) {
  if (!source.hasAlpha) return source;
  final background = img.Image(
    width: source.width,
    height: source.height,
    numChannels: 3,
  );
  img.fill(background, color: img.ColorRgb8(255, 255, 255));
  img.compositeImage(background, source);
  return background;
}

Uint8List? _normalizeLogo(Uint8List bytes) {
  try {
    var decoded = img.decodeImage(bytes);
    if (decoded == null || decoded.width < 30 || decoded.height < 30) {
      return null;
    }
    decoded = _flatten(decoded);
    if (decoded.width > 500) decoded = img.copyResize(decoded, width: 500);
    return Uint8List.fromList(img.encodePng(decoded));
  } on Object {
    return null;
  }
}

Uint8List? _normalize(Uint8List bytes) {
  try {
    var decoded = img.decodeImage(bytes);
    if (decoded == null || decoded.width < 40 || decoded.height < 40) {
      return null;
    }
    decoded = _flatten(decoded);
    if (decoded.width > 1000) decoded = img.copyResize(decoded, width: 1000);
    return Uint8List.fromList(img.encodeJpg(decoded, quality: 86));
  } on Object {
    return null;
  }
}
