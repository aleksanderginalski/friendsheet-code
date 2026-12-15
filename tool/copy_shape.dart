// Prints the SHAPE of a JSON copy of the first version's data — field paths, types and counts — and never a value.
//
// The real copy lives outside every repo (friendsheet-agents/.claude/rules/personal-data.md); run it there, on this
// computer only:
//
//   dart run tool/copy_shape.dart <path to the copy>
//
// What it prints may enter a Claude session, so it must hold no name and no note. A key that does not look like a field
// name is masked: a map keyed by names or ids prints as `<*>`, a single odd key as `<?>`. ISSUE-003 checks with it that
// every path of the copy has a row in vault 04_ARCHITECTURE/data-model.md → Map; ISSUE-023 runs it again on the fresh
// copy.
import 'dart:convert';
import 'dart:io';

/// A field name: lowercase start, letters, digits and `_`; up to two leading `_` for a format's own tags.
final RegExp _fieldName = RegExp(r'^_{0,2}[a-z][A-Za-z0-9_]{0,39}$');

/// The lines [main] prints for the decoded JSON [root]: one per path, sorted, then nothing else. A path is `$` for the
/// root, `.name` for a field and `[]` for the items of a list.
List<String> describeShape(Object? root) {
  final _Shape shape = _Shape()..walk(root, r'$');
  return shape.lines();
}

class _Shape {
  final Map<String, Map<String, int>> _types = {};
  final Map<String, int> _objects = {};
  final Map<String, int> _present = {};
  final Map<String, List<int>> _lengths = {};

  void walk(Object? node, String path) {
    final Map<String, int> types = _types.putIfAbsent(path, () => {});
    final String type = _typeName(node);
    types[type] = (types[type] ?? 0) + 1;

    if (node is Map<String, Object?>) {
      _objects[path] = (_objects[path] ?? 0) + 1;
      final int odd = node.keys.where((k) => !_fieldName.hasMatch(k)).length;
      final bool keyedByData = node.isNotEmpty && odd * 2 > node.length;
      for (final MapEntry<String, Object?> e in node.entries) {
        final String name = keyedByData
            ? '<*>'
            : (_fieldName.hasMatch(e.key) ? e.key : '<?>');
        final String child = '$path.$name';
        _present[child] = (_present[child] ?? 0) + 1;
        walk(e.value, child);
      }
    } else if (node is List<Object?>) {
      _lengths.putIfAbsent(path, () => []).add(node.length);
      for (final Object? item in node) {
        walk(item, '$path[]');
      }
    }
  }

  List<String> lines() {
    final List<String> paths = _types.keys.toList()..sort();
    return [
      for (final String path in paths)
        [
          path,
          _types[path]!.entries.map((e) => '${e.key}=${e.value}').join(' '),
          if (_present.containsKey(path))
            'present ${_present[path]}/${_objects[_parent(path)]}',
          if (_lengths.containsKey(path)) _lengthsText(_lengths[path]!),
        ].join('  '),
    ];
  }

  static String _parent(String path) =>
      path.substring(0, path.lastIndexOf('.'));

  static String _lengthsText(List<int> lengths) {
    final List<int> sorted = [...lengths]..sort();
    final int empty = sorted.where((n) => n == 0).length;
    return 'lists ${sorted.length}, length min ${sorted.first} '
        'median ${sorted[sorted.length ~/ 2]} max ${sorted.last}, empty $empty';
  }

  static String _typeName(Object? node) => switch (node) {
    null => 'null',
    bool() => 'bool',
    int() => 'int',
    double() => 'double',
    String() => 'string',
    List<Object?>() => 'list',
    Map<String, Object?>() => 'object',
    _ => 'other',
  };
}

Future<void> main(List<String> args) async {
  if (args.length != 1) {
    stderr.writeln('usage: dart run tool/copy_shape.dart <copy.json>');
    exitCode = 64;
    return;
  }
  final Object? root = jsonDecode(await File(args.single).readAsString());
  final List<String> lines = describeShape(root);
  stdout.writeln('${lines.length} paths');
  lines.forEach(stdout.writeln);
}
