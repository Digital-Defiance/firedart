final _simpleFieldName = RegExp(r'^[a-zA-Z_][a-zA-Z_0-9]*$');

/// Backtick-quotes [name] when it is not a simple field name (letters, digits
/// and underscores, not starting with a digit), so Firestore reads it as one
/// literal path segment.
String quoteFieldName(String name) =>
    _simpleFieldName.hasMatch(name)
        ? name
        : '`${name.replaceAll(r'\', r'\\').replaceAll('`', r'\`')}`';

/// Splits a field path like `a.b.c` into its field names. Dots separate
/// nested fields, except inside backticks: ``a.`b.c` `` has the two field
/// names `a` and `b.c`. Inside backticks, a backslash escapes the next
/// character.
///
/// A path with an unterminated backtick is returned as a single name, so the
/// server reports it as invalid.
List<String> parseFieldPath(String path) {
  final names = <String>[];
  var i = 0;
  while (true) {
    final buffer = StringBuffer();
    if (i < path.length && path[i] == '`') {
      var j = i + 1;
      while (j < path.length && path[j] != '`') {
        if (path[j] == r'\' && j + 1 < path.length) j++;
        buffer.write(path[j]);
        j++;
      }
      if (j >= path.length || (j + 1 < path.length && path[j + 1] != '.')) {
        return [path];
      }
      i = j + 1;
    } else {
      while (i < path.length && path[i] != '.') {
        buffer.write(path[i]);
        i++;
      }
    }
    names.add(buffer.toString());
    if (i >= path.length) return names;
    i++; // the dot
  }
}

/// Returns [path] with every field name that is not simple backtick-quoted,
/// the form Firestore requires in queries. Already quoted names are kept.
String quoteFieldPath(String path) =>
    parseFieldPath(path).map(quoteFieldName).join('.');
