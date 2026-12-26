import 'dart:convert';

// Chat exports sometimes escape Markdown brackets. Only repair structural
// brackets, preserving string contents (including quotes and backslashes).
String _restoreArrays(String text) {
  if (!text.contains(r'\[') && !text.contains(r'\]')) return text;
  final out = StringBuffer();
  var quoted = false;
  for (var i = 0; i < text.length; i++) {
    final ch = text[i];
    if (ch == '"') quoted = !quoted;
    if (ch == '\\' && i + 1 < text.length) {
      if (quoted) {
        out.write(ch);
        out.write(text[++i]);
        continue;
      }
      if (text[i + 1] == '[' || text[i + 1] == ']') continue;
    }
    out.write(ch);
  }
  return out.toString();
}

dynamic decodeChatJson(String source) {
  if (source.length > 2000000) {
    throw const FormatException('Split the paste into smaller batches.');
  }
  var text = source
      .trim()
      .replaceFirst(
        RegExp(r'^Worked for (?:\d+[hms][ \t]*)+\r?\n', caseSensitive: false),
        '',
      )
      .trimLeft();
  final fenced = RegExp(
    r'^```(?:json)?\s*([\s\S]*?)\s*```$',
    caseSensitive: false,
  ).firstMatch(text);
  if (fenced != null) text = fenced[1]!;
  final dynamic json;
  try {
    json = jsonDecode(_restoreArrays(text));
  } on FormatException catch (e) {
    final position = (e.offset ?? 0) + 1;
    throw FormatException(
      'Invalid JSON near character $position. Copy just the complete JSON block, without commentary.',
    );
  }
  return json;
}
