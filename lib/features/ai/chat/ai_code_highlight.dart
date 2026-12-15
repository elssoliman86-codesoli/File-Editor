import 'package:flutter/material.dart';

/// A small syntax highlighter for the code blocks in answers: comments,
/// strings, numbers and common keywords. It does not need to know the
/// language exactly; unknown ones simply get the shared keyword set.
class AiCodeHighlight {
  const AiCodeHighlight._();

  static const _keywords = {
    'if',
    'else',
    'for',
    'while',
    'return',
    'class',
    'def',
    'function',
    'var',
    'let',
    'const',
    'final',
    'import',
    'from',
    'export',
    'new',
    'null',
    'true',
    'false',
    'this',
    'super',
    'static',
    'void',
    'int',
    'double',
    'String',
    'bool',
    'async',
    'await',
    'try',
    'catch',
    'throw',
    'switch',
    'case',
    'break',
    'continue',
    'in',
    'is',
    'as',
    'extends',
    'implements',
    'public',
    'private',
    'protected',
    'None',
    'True',
    'False',
    'self',
    'with',
    'yield',
    'select',
    'where',
    'join',
    'group',
    'order',
    'by',
    'insert',
    'update',
    'delete',
    'create',
    'table',
  };

  static final _token = RegExp(
    r'(?<comment>//[^\n]*|#[^\n]*|/\*[\s\S]*?\*/|--[^\n]*)|'
    r'''(?<string>"(?:\\.|[^"\\])*"|'(?:\\.|[^'\\])*'|`(?:\\.|[^`\\])*`)|'''
    r'(?<number>\b\d+(?:\.\d+)?\b)|'
    r'(?<word>[A-Za-z_][A-Za-z0-9_]*)',
  );

  static List<TextSpan> spans(
    String code, {
    required TextStyle base,
    required ColorScheme scheme,
  }) {
    final comment = base.copyWith(
      color: scheme.outline,
      fontStyle: FontStyle.italic,
    );
    final string = base.copyWith(color: scheme.tertiary);
    final number = base.copyWith(color: scheme.secondary);
    final keyword = base.copyWith(
      color: scheme.primary,
      fontWeight: FontWeight.w700,
    );
    final out = <TextSpan>[];
    var last = 0;
    for (final m in _token.allMatches(code)) {
      if (m.start > last) {
        out.add(TextSpan(text: code.substring(last, m.start), style: base));
      }
      final text = m.group(0)!;
      TextStyle? style;
      if (m.namedGroup('comment') != null) {
        style = comment;
      } else if (m.namedGroup('string') != null) {
        style = string;
      } else if (m.namedGroup('number') != null) {
        style = number;
      } else if (_keywords.contains(text)) {
        style = keyword;
      }
      out.add(TextSpan(text: text, style: style ?? base));
      last = m.end;
    }
    if (last < code.length) {
      out.add(TextSpan(text: code.substring(last), style: base));
    }
    return out;
  }
}
