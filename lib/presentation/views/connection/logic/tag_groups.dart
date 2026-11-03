import 'dart:collection';
import '../../../../data/models/plc_api_models.dart';

/// Agrupa los tags de un PLC como se ven en TIA:
/// - variables sueltas del DB,
/// - estructuras ("Data" con InitDone, Heartbeat, DigitalOutput[3]…),
/// - arrays de estructuras ("Data.Real32" = 30 elementos × 6 campos), que la
///   tabla muestra como una matriz (una fila por elemento, una columna por
///   campo) en vez de 30 grupos sueltos.
/// Todo va en orden natural: [2] antes que [10].

final _indexed = RegExp(r'^(.+)\[(\d+)\]$');

/// Compara textos con números por su valor ("Real32[2]" < "Real32[10]").
int naturalCompare(String a, String b) {
  final re = RegExp(r'(\d+)|(\D+)');
  final ta = re.allMatches(a).map((m) => m.group(0)!).toList();
  final tb = re.allMatches(b).map((m) => m.group(0)!).toList();
  for (var i = 0; i < ta.length && i < tb.length; i++) {
    final x = ta[i], y = tb[i];
    final nx = int.tryParse(x), ny = int.tryParse(y);
    final c = (nx != null && ny != null)
        ? nx.compareTo(ny)
        : x.toLowerCase().compareTo(y.toLowerCase());
    if (c != 0) return c;
  }
  return ta.length.compareTo(tb.length);
}

/// Tipo de dato para los filtros rápidos.
enum TagKind {
  boolean('Booleanos'),
  number('Numéricos'),
  text('Texto'),
  time('Tiempo');

  const TagKind(this.label);
  final String label;
}

TagKind tagKindOf(LiveTag t) {
  final v = t.value;
  final type = (t.type ?? '').toUpperCase();
  if (v is bool || type.contains('BOOL')) return TagKind.boolean;
  if (type == 'TIME' || type.startsWith('TIME_') || type.contains('DURATION')) {
    return TagKind.time;
  }
  if (v is String || type.contains('STRING') || type.contains('CHAR')) {
    return TagKind.text;
  }
  return TagKind.number;
}

/// Grupo de tags que cuelgan del mismo lugar ("" = sueltos del DB).
class TagSection {
  TagSection(this.name);
  final String name;
  final List<LiveTag> tags = [];
}

/// Array de estructuras: índice -> campo -> tag.
class TagArray {
  TagArray(this.name);

  /// "Data.Real32"
  final String name;
  final SplayTreeMap<int, Map<String, LiveTag>> elements = SplayTreeMap();

  /// Campos en el orden en que los declara el PLC (primera aparición).
  final List<String> fields = [];

  /// Todos los tags del array.
  List<LiveTag> get tags => [for (final e in elements.values) ...e.values];

  /// Un campo en todos los elementos (una columna de la matriz).
  List<LiveTag> column(String field) => [
    for (final e in elements.values)
      if (e[field] != null) e[field]!,
  ];

  int get length => elements.length;
  int get count => elements.values.fold(0, (n, e) => n + e.length);
  int get first => elements.firstKey() ?? 0;
  int get last => elements.lastKey() ?? 0;

  /// Hora del dato más nuevo de un elemento.
  DateTime? lastAt(int index) {
    DateTime? best;
    for (final t in elements[index]?.values ?? const <LiveTag>[]) {
      final ts = t.timestamp;
      if (ts != null && (best == null || ts.isAfter(best))) best = ts;
    }
    return best;
  }
}

/// Un Data Block con sus sueltas, estructuras y arrays.
class TagBlock {
  TagBlock(this.name);
  final String name;
  final Map<String, TagSection> _sections = {};
  final Map<String, TagArray> _arrays = {};

  /// Primero las sueltas (""), luego el resto en orden natural.
  List<TagSection> get sections {
    final list = _sections.values.toList()
      ..sort((a, b) {
        if (a.name.isEmpty) return -1;
        if (b.name.isEmpty) return 1;
        return naturalCompare(a.name, b.name);
      });
    return list;
  }

  List<TagArray> get arrays =>
      _arrays.values.toList()..sort((a, b) => naturalCompare(a.name, b.name));

  int get count =>
      _sections.values.fold<int>(0, (n, s) => n + s.tags.length) +
      _arrays.values.fold<int>(0, (n, a) => n + a.count);

  int get looseCount => _sections[''] == null ? 0 : _sections['']!.tags.length;
  int get structCount => _sections.keys.where((k) => k.isNotEmpty).length;
  int get arrayCount => _arrays.length;
}

/// Arma los bloques a partir de los tags (ya filtrados).
List<TagBlock> groupTags(Iterable<LiveTag> tags) {
  final blocks = <String, TagBlock>{};
  for (final t in tags) {
    final block = blocks.putIfAbsent(t.group, () => TagBlock(t.group));
    final path = t.path;
    // Primer tramo con índice que NO es el último: elemento de un array de
    // estructuras ("Real32[0]" en Data.Real32[0].Value).
    var k = -1;
    for (var i = 0; i < path.length - 1; i++) {
      if (_indexed.hasMatch(path[i])) {
        k = i;
        break;
      }
    }
    if (k >= 0) {
      final m = _indexed.firstMatch(path[k])!;
      final name = [...path.sublist(0, k), m.group(1)!].join('.');
      final index = int.parse(m.group(2)!);
      final field = path.sublist(k + 1).join('.');
      final arr = block._arrays.putIfAbsent(name, () => TagArray(name));
      arr.elements.putIfAbsent(index, () => {})[field] = t;
      if (!arr.fields.contains(field)) arr.fields.add(field);
    } else {
      final section = path.length > 1
          ? path.sublist(0, path.length - 1).join('.')
          : '';
      block._sections.putIfAbsent(section, () => TagSection(section)).tags.add(t);
    }
  }
  for (final b in blocks.values) {
    for (final s in b._sections.values) {
      s.tags.sort((x, y) => naturalCompare(x.leafName, y.leafName));
    }
  }
  return blocks.values.toList()..sort((a, b) => naturalCompare(a.name, b.name));
}
