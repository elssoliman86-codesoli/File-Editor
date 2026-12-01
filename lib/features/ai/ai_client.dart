import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'ai_config.dart';

class AiException implements Exception {
  const AiException(this.message, {this.status});
  final String message;
  final int? status;

  @override
  String toString() => message;
}

class AiMessage {
  const AiMessage(this.role, this.content);
  final String role;
  final String content;

  Map<String, String> toJson() => {'role': role, 'content': content};
}

/// Minimal client for any OpenAI-compatible server (`/models` and
/// `/chat/completions`, with or without streaming). It uses `dart:io` only, so
/// the app needs no extra dependency.
class AiClient {
  AiClient(this.config, {HttpClient Function()? clientFactory})
    : _factory = clientFactory ?? HttpClient.new;

  final AiConfig config;
  final HttpClient Function() _factory;

  static const _connectTimeout = Duration(seconds: 25);
  static const _idleTimeout = Duration(seconds: 150);

  String get _base => config.baseUrl.trim().replaceAll(RegExp(r'/+$'), '');

  Uri _uri(String path, {String? base}) => Uri.parse('${base ?? _base}/$path');

  HttpClient _newClient() => _factory()..connectionTimeout = _connectTimeout;

  Future<HttpClientRequest> _open(
    HttpClient client,
    String method,
    Uri uri,
  ) async {
    final request = await (method == 'GET'
        ? client.getUrl(uri)
        : client.postUrl(uri));
    request.headers
      ..set(HttpHeaders.acceptHeader, 'application/json, text/event-stream')
      ..set(HttpHeaders.authorizationHeader, 'Bearer ${config.apiKey.trim()}');
    return request;
  }

  Future<String> _readBody(HttpClientResponse response) =>
      response.transform(utf8.decoder).join().timeout(_idleTimeout);

  AiException _failure(int status, String body) {
    var detail = body.trim();
    try {
      final decoded = jsonDecode(body);
      final error = decoded is Map ? decoded['error'] : null;
      if (error is Map && error['message'] is String) {
        detail = error['message'] as String;
      } else if (error is String) {
        detail = error;
      }
    } on FormatException {
      // Keep the raw text.
    }
    if (detail.length > 400) detail = '${detail.substring(0, 400)}…';
    final hint = switch (status) {
      401 || 403 => 'The API key was rejected.',
      404 => 'Endpoint not found: check the Base URL (often it ends with /v1).',
      429 => 'Rate limit or quota reached.',
      _ => 'The server returned an error.',
    };
    return AiException('HTTP $status — $hint\n$detail', status: status);
  }

  /// Lists the model ids offered by the server. Tries the URL as given and, if
  /// it is not found, the same URL with `/v1`.
  Future<List<String>> listModels() async {
    final candidates = <String>[_base];
    if (!_base.endsWith('/v1')) candidates.add('$_base/v1');
    AiException? last;
    for (final base in candidates) {
      final client = _newClient();
      try {
        final request = await _open(client, 'GET', _uri('models', base: base));
        final response = await request.close().timeout(_idleTimeout);
        final body = await _readBody(response);
        if (response.statusCode == 404) {
          last = _failure(404, body);
          continue;
        }
        if (response.statusCode < 200 || response.statusCode >= 300) {
          throw _failure(response.statusCode, body);
        }
        final models = parseModelIds(body);
        if (models.isEmpty) {
          throw const AiException('The server returned no models.');
        }
        return models;
      } on SocketException catch (e) {
        throw AiException('Cannot reach the server: ${e.message}');
      } on HandshakeException {
        throw const AiException('Secure connection failed (certificate).');
      } on TimeoutException {
        throw const AiException('The server took too long to answer.');
      } finally {
        client.close(force: true);
      }
    }
    throw last ?? const AiException('Could not read the model list.');
  }

  static List<String> parseModelIds(String body) {
    final decoded = jsonDecode(body);
    final raw = decoded is Map
        ? (decoded['data'] ?? decoded['models'])
        : decoded;
    final ids = <String>[];
    if (raw is List) {
      for (final item in raw) {
        if (item is Map && item['id'] is String) {
          ids.add(item['id'] as String);
        } else if (item is Map && item['name'] is String) {
          ids.add(item['name'] as String);
        } else if (item is String) {
          ids.add(item);
        }
      }
    }
    ids.sort();
    return ids;
  }

  /// Streams the assistant text. Servers that ignore `stream: true` and answer
  /// with one JSON document still work (the text arrives as a single chunk).
  Stream<String> streamChat(
    List<AiMessage> messages, {
    double temperature = 0.3,
    int? maxTokens,
  }) async* {
    final client = _newClient();
    try {
      final base = _base;
      final request = await _open(client, 'POST', _uri('chat/completions'));
      request.headers.contentType = ContentType.json;
      request.add(
        utf8.encode(
          jsonEncode({
            'model': config.model.trim(),
            'messages': [for (final m in messages) m.toJson()],
            'temperature': temperature,
            'stream': true,
            if (maxTokens != null) 'max_tokens': maxTokens,
          }),
        ),
      );
      final response = await request.close().timeout(_idleTimeout);
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw _failure(response.statusCode, await _readBody(response));
      }
      final type = response.headers.contentType?.mimeType ?? '';
      if (!type.contains('event-stream')) {
        final body = await _readBody(response);
        final text = parseCompletion(body);
        if (text.isEmpty) {
          throw AiException('The model returned an empty answer. ($base)');
        }
        yield text;
        return;
      }
      var produced = false;
      await for (final line
          in response
              .transform(utf8.decoder)
              .transform(const LineSplitter())
              .timeout(_idleTimeout)) {
        final delta = parseStreamLine(line);
        if (delta == _done) break;
        if (delta != null && delta.isNotEmpty) {
          produced = true;
          yield delta;
        }
      }
      if (!produced) {
        throw const AiException('The model returned an empty answer.');
      }
    } on SocketException catch (e) {
      throw AiException('Connection lost: ${e.message}');
    } on TimeoutException {
      throw const AiException('The model stopped answering (timeout).');
    } finally {
      client.close(force: true);
    }
  }

  /// Whole answer in one string.
  Future<String> chat(
    List<AiMessage> messages, {
    double temperature = 0.2,
    int? maxTokens,
  }) async {
    final out = StringBuffer();
    await for (final chunk in streamChat(
      messages,
      temperature: temperature,
      maxTokens: maxTokens,
    )) {
      out.write(chunk);
    }
    return out.toString();
  }

  static const _done = '\u0000done';

  /// One SSE line → text delta, [_done] for the end marker, or null.
  static String? parseStreamLine(String line) {
    final trimmed = line.trim();
    if (!trimmed.startsWith('data:')) return null;
    final data = trimmed.substring(5).trim();
    if (data == '[DONE]') return _done;
    try {
      final decoded = jsonDecode(data);
      if (decoded is! Map) return null;
      final choices = decoded['choices'];
      if (choices is! List || choices.isEmpty) return null;
      final choice = choices.first;
      if (choice is! Map) return null;
      final delta = choice['delta'];
      if (delta is Map && delta['content'] is String) {
        return delta['content'] as String;
      }
      final message = choice['message'];
      if (message is Map && message['content'] is String) {
        return message['content'] as String;
      }
    } on FormatException {
      return null;
    }
    return null;
  }

  /// A normal (non streamed) completion body → text.
  static String parseCompletion(String body) {
    try {
      final decoded = jsonDecode(body);
      if (decoded is Map) {
        final choices = decoded['choices'];
        if (choices is List && choices.isNotEmpty && choices.first is Map) {
          final choice = choices.first as Map;
          final message = choice['message'];
          if (message is Map && message['content'] is String) {
            return message['content'] as String;
          }
          if (choice['text'] is String) return choice['text'] as String;
        }
      }
    } on FormatException {
      // Not JSON.
    }
    return '';
  }
}
