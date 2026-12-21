import 'ai_client.dart';
import 'ai_edit.dart';

/// Sends the open document and an instruction to the model and applies the
/// operations it answers with.
class AiEditor {
  AiEditor(this.client);

  final AiClient client;

  static String systemPrompt({required bool plain, String style = ''}) =>
      '''
You edit a document that is open in the user's editor, IN PLACE. You receive the document as a numbered outline and the user's instruction (it may contain pasted data such as a list of names). You do NOT rewrite the document. You answer with ONE JSON object and nothing else:

{"summary":"one short sentence, in the user's language, saying what you changed","ops":[ ... ]}

Items are numbered like [7]. Numbers never change while you work, even after you insert or delete. Operations:

- {"op":"replace","id":7,"text":"new text"}            replace the text of paragraph 7 (use \\n for several paragraphs)
- {"op":"insert_after","id":7,"text":"new text"}        add paragraph(s) after item 7 (id 0 = at the very start)
- {"op":"delete","id":7}   or  {"op":"delete","ids":[7,8]}   or {"op":"delete_range","from":7,"to":12}
- {"op":"replace_text","find":"old","replace":"new"}     replace every occurrence in the whole document, tables included
${plain ? '' : '''- {"op":"set_style","id":7,"style":"heading1|heading2|heading3|bullet|number|normal"}   (also accepted as "style" on replace and insert_after)
'''}${plain ? '' : '''
Tables (an item shown as TABLE with rows r0, r1, … and columns numbered from 0):
- {"op":"fill_column","table":5,"col":0,"values":["a","b",…],"sort":"asc"}   write values down a column starting at the first body row (or "start_row"). The app sorts them for you when you pass "sort":"asc" or "desc" (add "numeric":true for numbers) — NEVER sort a long list yourself. The table grows automatically when there are more values than rows.
- {"op":"fill_row","table":5,"row":1,"values":["a","b"],"start_col":0}
- {"op":"set_cells","table":5,"cells":[{"r":1,"c":2,"text":"…"}]}   individual cells
- {"op":"sort_rows","table":5,"col":0,"order":"asc|desc","numeric":false}   reorder whole existing rows by a column
- {"op":"add_rows","table":5,"count":3}   or with "rows":[["a","b"],["c","d"]] ; optional "after_row"
- {"op":"delete_rows","table":5,"rows":[3,4]}  or "from"/"to"  or "empty":true for every empty row
- {"op":"add_column","table":5,"header":"Title","values":[…],"numbered":true,"index":0}   "numbered" writes 1,2,3… for you
- {"op":"delete_column","table":5,"col":2}
- {"op":"insert_table","after":7,"header":true,"rows":[["h1","h2"],["a","b"]]}   a new table
'''}
Rules:
- Do exactly what the instruction asks and touch nothing else. Do not repeat unchanged items.
- Pasted data in the instruction (names, numbers, lines) must be used as given: copy every entry, do not skip, merge or invent entries.
- Never write placeholders such as [name], "…", "etc." or "TBD". Empty cells you were not given data for stay empty.
- Keep the document's language and tone. New text is in the language of the surrounding text unless told otherwise.
- "this", "here" or "selected" means the items listed under SELECTION, when there are any.
- If the instruction is a question, or cannot be done with these operations, answer {"summary":"<short explanation or answer>","ops":[]}.
- Output the JSON object only: no markdown fences, no commentary.
${plain ? '- This is a plain text file: every item is one line. Write markdown syntax yourself when the file is markdown (# for headings, - for bullets, | for tables).\n' : ''}${style.isEmpty ? '' : '\n$style\n'}''';

  static String userPrompt({
    required String instruction,
    required String outline,
    required String documentName,
    List<int> selection = const [],
    String conversation = '',
  }) =>
      '''
DOCUMENT: $documentName
${selection.isEmpty ? '' : 'SELECTION: the user selected item(s) ${selection.length == 1 ? '[${selection.first}]' : '[${selection.first}] to [${selection.last}]'}\n'}
OUTLINE:
$outline
${conversation.isEmpty ? '' : '\nEARLIER IN THIS CONVERSATION (earlier proposals were NOT applied; the outline above is the current document, so answer relative to it; if the user is revising a proposal, produce a fresh complete set of operations):\n$conversation\n'}
INSTRUCTION:
$instruction''';

  /// One try, plus one more with a reminder when the answer is not JSON.
  Future<AiEditResult> edit(
    AiEditEngine engine, {
    required String instruction,
    required String documentName,
    required bool plain,
    List<int> selection = const [],
    String style = '',
    String conversation = '',
    double? temperature = 0.1,
  }) async {
    final messages = [
      AiMessage('system', systemPrompt(plain: plain, style: style)),
      AiMessage(
        'user',
        userPrompt(
          instruction: instruction,
          outline: engine.outline(),
          documentName: documentName,
          selection: selection,
          conversation: conversation,
        ),
      ),
    ];
    AiEditPlan? plan;
    Object? failure;
    for (var attempt = 0; attempt < 2 && plan == null; attempt++) {
      final answer = await client.chat(
        attempt == 0
            ? messages
            : [
                ...messages,
                const AiMessage(
                  'user',
                  'Your last answer was not a single valid JSON object. '
                      'Answer again with the JSON object only.',
                ),
              ],
        temperature: temperature,
      );
      try {
        plan = AiEditPlan.parse(answer);
      } on FormatException catch (e) {
        failure = e;
      }
    }
    if (plan == null) throw AiException('${failure ?? 'bad answer'}');
    return engine.apply(plan);
  }
}
