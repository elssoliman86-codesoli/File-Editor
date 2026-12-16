import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// A command the user wrote once and can run on any document: a name for the
/// chip in the panel and the instruction that is sent when it is tapped.
class AiCustomCommand {
  const AiCustomCommand({
    required this.id,
    required this.name,
    required this.prompt,
    this.edit = false,
  });

  final String id;
  final String name;
  final String prompt;

  /// True when the result is a change to the document (shown for approval);
  /// false when it is an answer to read.
  final bool edit;

  AiCustomCommand copyWith({String? name, String? prompt, bool? edit}) =>
      AiCustomCommand(
        id: id,
        name: name ?? this.name,
        prompt: prompt ?? this.prompt,
        edit: edit ?? this.edit,
      );

  Map<String, Object> toJson() => {
    'id': id,
    'name': name,
    'prompt': prompt,
    'edit': edit,
  };

  static AiCustomCommand? fromJson(Object? json) {
    if (json is! Map) return null;
    final id = '${json['id'] ?? ''}';
    final name = '${json['name'] ?? ''}'.trim();
    final prompt = '${json['prompt'] ?? ''}'.trim();
    if (id.isEmpty || name.isEmpty || prompt.isEmpty) return null;
    return AiCustomCommand(
      id: id,
      name: name,
      prompt: prompt,
      edit: json['edit'] == true,
    );
  }
}

/// The saved commands. They live on the device (shared preferences) and are
/// never sent anywhere until the user runs one.
class AiCustomCommandsController extends Notifier<List<AiCustomCommand>> {
  static const storageKey = 'aicmds.v1';
  static const maxCommands = 24;
  Future<void>? _loading;

  @override
  List<AiCustomCommand> build() {
    _loading = _load();
    return const [];
  }

  Future<List<AiCustomCommand>> loaded() async {
    await _loading;
    return state;
  }

  Future<void> _load() async {
    final p = await SharedPreferences.getInstance();
    state = decode(p.getString(storageKey));
  }

  static List<AiCustomCommand> decode(String? raw) {
    if (raw == null || raw.isEmpty) return const [];
    try {
      final json = jsonDecode(raw);
      if (json is! List) return const [];
      return [
        for (final entry in json)
          if (AiCustomCommand.fromJson(entry) case final c?) c,
      ];
    } on Object {
      return const [];
    }
  }

  Future<void> _save(List<AiCustomCommand> next) async {
    state = next;
    final p = await SharedPreferences.getInstance();
    await p.setString(
      storageKey,
      jsonEncode([for (final c in next) c.toJson()]),
    );
  }

  /// Adds a command, or replaces the one with the same id.
  Future<void> upsert(AiCustomCommand command) async {
    await _loading;
    final next = [...state];
    final at = next.indexWhere((c) => c.id == command.id);
    if (at >= 0) {
      next[at] = command;
    } else if (next.length < maxCommands) {
      next.add(command);
    }
    await _save(next);
  }

  Future<void> remove(String id) async {
    await _loading;
    await _save([
      for (final c in state)
        if (c.id != id) c,
    ]);
  }

  static String newId() => DateTime.now().microsecondsSinceEpoch.toString();
}

final aiCustomCommandsProvider =
    NotifierProvider<AiCustomCommandsController, List<AiCustomCommand>>(
      AiCustomCommandsController.new,
    );
