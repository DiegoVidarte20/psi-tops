// Estado de planta que entrega el backend (`GET /planta/estado?detalle=false`,
// ver docs/PLANTA.md del backend).
//
// El backend ya resuelve tags, turnos, conversiones y el estado de cada
// máquina; aquí solo se lee esa respuesta, tolerando campos ausentes.
import '../../core/utils/format.dart';

String _s(Object? v) => v == null ? '' : '$v';

double? _d(Object? v) {
  if (v is num) return v.toDouble();
  if (v is String) return double.tryParse(v);
  return null;
}

int? _i(Object? v) {
  if (v is int) return v;
  if (v is num) return v.toInt();
  if (v is String) return int.tryParse(v);
  return null;
}

Map<String, dynamic> _m(Object? v) =>
    v is Map ? Map<String, dynamic>.from(v) : <String, dynamic>{};

List<Map<String, dynamic>> _maps(Object? v) => [
  if (v is List)
    for (final e in v)
      if (e is Map) Map<String, dynamic>.from(e),
];

/// Estado de una máquina. El backend manda el texto ("EN MARCHA",
/// "DETENIDA", "SIN COMUNICACIÓN", "SIN ORIGEN"); no existe "en pausa".
enum PlantStatus { run, stop, offline, noSource }

extension PlantStatusX on PlantStatus {
  String get label => switch (this) {
    PlantStatus.run => 'En marcha',
    PlantStatus.stop => 'Detenida',
    PlantStatus.offline => 'Sin comunicación',
    PlantStatus.noSource => 'Sin origen',
  };
}

/// Cualquier texto que no se reconozca cuenta como sin comunicación: nunca
/// se muestra "en marcha" por descarte.
PlantStatus parsePlantStatus(Object? v) {
  final s = _s(v).trim().toUpperCase();
  if (s == 'EN MARCHA') return PlantStatus.run;
  if (s.startsWith('DETENID')) return PlantStatus.stop;
  if (s == 'SIN ORIGEN') return PlantStatus.noSource;
  return PlantStatus.offline;
}

/// Decimales con que se muestra cada unidad (igual que el backend).
int plantDecimals(String unit) => switch (unit) {
  'm/min' => 1,
  'h' => 2,
  '%' => 1,
  _ => 0,
};

/// Un campo ya resuelto: un dato de la tarjeta de una máquina o una entrada
/// de su `resumen`.
class PlantField {
  const PlantField({
    required this.code,
    this.name = '',
    this.type = '',
    this.role = '',
    this.unit = '',
    this.value,
    this.text = '—',
    this.variable = '',
    this.calc = '',
    this.tags = const [],
    this.quality = '',
    this.reason = '',
  });

  final String code;
  final String name;

  /// `tipo`: tag, turno, estado, calculado, no_necesario…
  final String type;

  /// `rol`: velocidad_principal, produccion_turno, horometro…
  final String role;
  final String unit;

  /// `valor` tal como llega: número, texto (estado) o null si no hay dato.
  final Object? value;

  /// `texto` que arma el backend ("06:00 – 14:00", "EN MARCHA", "—").
  final String text;

  /// Nombre con que se guarda en la base (`vel_salida`, `estado_maquina`…).
  final String variable;

  /// `calculo` de los campos que calcula el backend (`promedio_turno`…).
  final String calc;

  /// Tags del PLC de donde sale: uno, o los de T1/T2/T3.
  final List<String> tags;

  /// `calidad`: ok, sin_comunicacion, sin_tag, sin_origen, no_necesario…
  final String quality;

  /// `motivo` de que no haya dato (vacío si lo hay).
  final String reason;

  double? get number => _d(value);

  bool get isState => type == 'estado' || role == 'estado';

  /// El Excel de equivalencias marca el dato como "No necesario": se omite.
  bool get notNeeded => type == 'no_necesario' || quality == 'no_necesario';

  /// Texto fijo de la pantalla (botones, rótulos): no lleva valor.
  bool get isInterface => type == 'interfaz';

  /// Indicadores BOOL del PLC ("turno en curso").
  bool get isOn => value == true || number == 1;

  /// Valor con el formato de la app ("1 234,5"); "—" si no hay dato.
  String get display {
    final n = number;
    return n == null ? '—' : formatNumber(n, plantDecimals(unit));
  }

  /// Unidad para mostrar ("" si no aplica, p. ej. "adimensional").
  String get shownUnit => unit == 'adimensional' ? '' : unit;

  /// Valor con su unidad ("12,5 m/min"). Lo que no es número (horarios,
  /// estados) sale con el texto del backend; sin dato, "—".
  String get valueText {
    final v = value;
    if (v is Map) {
      // Varios números a la vez ({en_marcha, detenida}): "34,45 / 1,50 h".
      final parts = <String>[];
      for (final e in v.values) {
        final x = _d(e);
        if (x != null) parts.add(formatNumber(x, plantDecimals(unit)));
      }
      if (parts.isNotEmpty && parts.length == v.length) {
        final u = shownUnit;
        return u.isEmpty ? parts.join(' / ') : '${parts.join(' / ')} $u';
      }
    }
    final n = number;
    if (n == null) return text.isEmpty ? '—' : text;
    final u = shownUnit;
    return u.isEmpty ? display : '$display $u';
  }

  /// Partes del nombre: "Tabla de turnos · T1 · Producción" ->
  /// ["Tabla de turnos", "T1", "Producción"].
  List<String> get segments => [
    for (final p in name.split(' · '))
      if (p.trim().isNotEmpty) p.trim(),
  ];

  /// Rótulo corto: el último tramo del nombre, sin "Subtexto:" ni comillas.
  String get shortLabel => cleanLabel(segments.isEmpty ? name : segments.last);

  factory PlantField.fromJson(Map json, {String? code}) => PlantField(
    code: code ?? _s(json['codigo']),
    name: _s(json['nombre']),
    type: _s(json['tipo']),
    role: _s(json['rol']),
    unit: _s(json['unidad']),
    value: json['valor'],
    text: _s(json['texto']).isEmpty ? '—' : _s(json['texto']),
    variable: _s(json['variable']),
    calc: _s(json['calculo']),
    tags: _sourceTags(json),
    quality: _s(json['calidad']),
    reason: _s(json['motivo']),
  );

  /// `fuente.tag` (un tag) o `fuentes.T1/T2/T3.tag` (uno por turno).
  static List<String> _sourceTags(Map json) {
    final out = <String>[];
    final one = _s(_m(json['fuente'])['tag']);
    if (one.isNotEmpty) out.add(one);
    for (final f in _m(json['fuentes']).values) {
      final t = _s(_m(f)['tag']);
      if (t.isNotEmpty && !out.contains(t)) out.add(t);
    }
    return out;
  }
}

/// Quita de un rótulo del modelo lo que es de la hoja de equivalencias:
/// "Subtexto: horas EN MARCHA" -> "Horas EN MARCHA"; «…» -> sin comillas.
String cleanLabel(String raw) {
  var s = raw.replaceAll('«', '').replaceAll('»', '').trim();
  for (final prefix in const ['Subtexto:', 'Subtexto', 'fila']) {
    if (s.startsWith(prefix)) s = s.substring(prefix.length).trim();
  }
  if (s.isEmpty) return s;
  return s[0].toUpperCase() + s.substring(1);
}

/// Un widget de la pantalla de detalle (un "ID" de la hoja de
/// equivalencias: D07, D14…) con sus campos.
class PlantGroup {
  const PlantGroup({
    required this.code,
    this.name = '',
    this.fields = const [],
  });

  final String code;
  final String name;
  final List<PlantField> fields;

  /// Título del widget: el nombre hasta el primer " · ".
  String get title => cleanLabel(name.split(' · ').first);

  factory PlantGroup.fromJson(Map json) => PlantGroup(
    code: _s(json['codigo']),
    name: _s(json['nombre']),
    fields: [for (final f in _maps(json['campos'])) PlantField.fromJson(f)],
  );
}

/// Una máquina con su estado y los campos de su tarjeta.
class PlantMachine {
  const PlantMachine({
    required this.code,
    required this.name,
    this.family = '',
    this.line = '',
    this.order = 0,
    this.plc = '',
    this.plcId = '',
    this.status = PlantStatus.offline,
    this.since,
    this.reason = '',
    this.activeShift,
    this.shiftStart,
    this.shiftEnd,
    this.idleSeconds,
    this.card = const [],
    this.summary = const {},
    this.groups = const [],
    this.source = '',
  });

  /// Código del backend: "I1A", "R3B". Es también el id de su pantalla de
  /// detalle (`/maquina/I1A`).
  final String code;
  final String name;

  /// "Integrados" o "Rompedoras".
  final String family;
  final String line;
  final int order;

  /// PLC lógico ("I1A-PLC") y su id en el backend (hoy la IP).
  final String plc;
  final String plcId;
  final PlantStatus status;

  /// Desde cuándo está en ese estado (hora local).
  final DateTime? since;

  /// Por qué no hay comunicación u origen (vacío si todo va bien).
  final String reason;
  final int? activeShift;

  /// Inicio y fin del turno activo (`turno.inicio` / `turno.fin`, solo en
  /// el detalle); null si no se conoce el horario de turnos.
  final DateTime? shiftStart;
  final DateTime? shiftEnd;

  /// Segundos desde la última actividad del PLC (null = sin lecturas).
  final double? idleSeconds;

  /// Campos de la tarjeta de la vista de planta, en el orden del backend.
  final List<PlantField> card;

  /// `resumen`: un campo por rol (velocidad_principal, horometro…).
  final Map<String, PlantField> summary;

  /// Widgets del detalle (solo llegan con `GET /planta/estado/{maquina}`).
  final List<PlantGroup> groups;

  /// `maquina_fuente`: máquina cuyo PLC alimenta a esta (I3A lee de I1A).
  final String source;

  /// Máquina con la que se guardan sus lecturas en la base.
  String get historyCode => source.isEmpty ? code : source;

  /// Primer campo con dato asignado para un rol (`velocidad_principal`…).
  PlantField? byRole(String role) {
    for (final g in groups) {
      for (final f in g.fields) {
        if (f.role == role && !f.notNeeded && f.variable.isNotEmpty) return f;
      }
    }
    return null;
  }

  bool get isBreaker => family.isEmpty
      ? code.toUpperCase().startsWith('R')
      : family.toLowerCase().startsWith('romp');

  String get kindLabel => isBreaker ? 'ROMPEDORA' : 'INTEGRADO';

  /// Filas de la tarjeta: sin el estado (va en la insignia), sin el
  /// horómetro (va al pie) y sin los datos "No necesario".
  List<PlantField> get metrics => [
    for (final f in card)
      if (!f.isState && !f.notNeeded && f.role != 'horometro') f,
  ];

  /// Horómetro, si la máquina lo tiene asignado.
  PlantField? get hourMeter {
    final f = summary['horometro'];
    return f == null || f.notNeeded ? null : f;
  }

  /// Pie de la tarjeta: hace cuánto se leyó, o por qué no hay lectura.
  String get lastSeen {
    if (status == PlantStatus.noSource) return 'Sin PLC asignado';
    final idle = idleSeconds;
    if (status != PlantStatus.offline && idle != null) {
      if (idle < 60) return 'hace ${idle.round()} s';
      return 'hace ${(idle / 60).round()} min';
    }
    return reason;
  }

  factory PlantMachine.fromJson(Map json) {
    final com = _m(json['comunicacion']);
    final resumen = _m(json['resumen']);
    final turno = _m(json['turno']);
    return PlantMachine(
      code: _s(json['codigo']),
      name: _s(json['nombre']),
      family: _s(json['familia']),
      line: _s(json['linea']),
      order: _i(json['orden']) ?? 0,
      plc: _s(json['plc']),
      plcId: _s(json['plc_id']),
      status: parsePlantStatus(json['estado']),
      since: DateTime.tryParse(_s(json['estado_desde']))?.toLocal(),
      reason: _s(json['motivo']),
      activeShift: _i(json['turno_activo']),
      shiftStart: DateTime.tryParse(_s(turno['inicio']))?.toLocal(),
      shiftEnd: DateTime.tryParse(_s(turno['fin']))?.toLocal(),
      idleSeconds: _d(com['sin_actividad_s']),
      card: [for (final f in _maps(json['tarjeta'])) PlantField.fromJson(f)],
      summary: {
        for (final e in resumen.entries)
          if (e.value is Map)
            e.key: PlantField.fromJson(e.value as Map, code: e.key),
      },
      groups: [for (final g in _maps(json['grupos'])) PlantGroup.fromJson(g)],
      source: _s(json['maquina_fuente']),
    );
  }
}

/// Respuesta de `GET /planta/estado/{maquina}`: la máquina con todos sus
/// widgets y los parámetros del modelo que hacen falta para interpretarla.
class PlantMachineDetail {
  const PlantMachineDetail({required this.machine, this.runValue = 1});

  final PlantMachine machine;

  /// Valor de `ESTADO_MAQUINA` que significa EN MARCHA
  /// (`parametros.estado_marcha_valor`).
  final double runValue;

  factory PlantMachineDetail.fromJson(Map json) => PlantMachineDetail(
    machine: PlantMachine.fromJson(_m(json['maquina'])),
    runValue: _d(_m(json['parametros'])['estado_marcha_valor']) ?? 1,
  );
}

/// Una línea con sus máquinas en el orden de la planta.
class PlantLine {
  const PlantLine({
    required this.code,
    this.name = '',
    this.order = 0,
    this.summary = '',
    this.production,
    this.productionCoverage = '',
    this.machines = const [],
  });

  final String code;
  final String name;
  final int order;

  /// "3 rompedoras · 2 integrados".
  final String summary;

  /// Producción del turno de la línea en metros (null = sin dato).
  final double? production;

  /// Integrados con dato sobre integrados con fuente: "1/2".
  final String productionCoverage;
  final List<PlantMachine> machines;

  factory PlantLine.fromJson(Map json) {
    final cab = _m(json['cabecera']);
    final prod = _m(cab['produccion_turno']);
    return PlantLine(
      code: _s(json['codigo']),
      name: _s(json['nombre']),
      order: _i(json['orden']) ?? 0,
      summary: _s(cab['texto']),
      production: _d(prod['valor']),
      productionCoverage: _s(prod['cobertura']),
      machines: [
        for (final m in _maps(json['maquinas'])) PlantMachine.fromJson(m),
      ],
    );
  }
}

/// La planta completa en un instante.
class PlantState {
  const PlantState({
    this.timestamp,
    this.activeShift,
    this.machines = 0,
    this.withSource = 0,
    this.running = 0,
    this.stopped = 0,
    this.offline = 0,
    this.noSource = 0,
    this.production,
    this.productionCoverage = '',
    this.hoursRunning,
    this.hoursStopped,
    this.lines = const [],
  });

  final DateTime? timestamp;

  /// Turno activo de planta (1, 2 o 3); null si el PLC no lo informa.
  final int? activeShift;

  // Contadores del backend.
  final int machines;
  final int withSource;
  final int running;
  final int stopped;
  final int offline;
  final int noSource;

  /// Producción del turno: suma de los integrados con dato (m).
  final double? production;

  /// Integrados con dato sobre integrados con fuente: "4/8".
  final String productionCoverage;

  /// Horas en marcha y detenida acumuladas del turno.
  final double? hoursRunning;
  final double? hoursStopped;
  final List<PlantLine> lines;

  List<PlantMachine> get allMachines => [
    for (final l in lines) ...l.machines,
  ];

  int get breakers => allMachines.where((m) => m.isBreaker).length;
  int get integrated => allMachines.where((m) => !m.isBreaker).length;

  factory PlantState.fromJson(Map json) {
    final lines = [
      for (final l in _maps(json['lineas'])) PlantLine.fromJson(l),
    ];
    final all = [for (final l in lines) ...l.machines];
    int count(PlantStatus s) => all.where((m) => m.status == s).length;

    final c = _m(json['contadores']);
    final noSource = _i(c['sin_origen']) ?? count(PlantStatus.noSource);

    Map<String, dynamic> indicator(String code) {
      for (final i in _maps(json['indicadores'])) {
        if (i['codigo'] == code) return i;
      }
      return <String, dynamic>{};
    }

    final prod = indicator('produccion_turno_planta');
    final hours = _m(indicator('horas_planta')['valor']);

    return PlantState(
      timestamp: DateTime.tryParse(_s(json['timestamp']))?.toLocal(),
      activeShift: _i(_m(json['turno_planta'])['activo']),
      machines: _i(c['maquinas']) ?? all.length,
      withSource: _i(c['con_origen']) ?? all.length - noSource,
      running: _i(c['en_marcha']) ?? count(PlantStatus.run),
      stopped: _i(c['detenidas']) ?? count(PlantStatus.stop),
      offline: _i(c['sin_comunicacion']) ?? count(PlantStatus.offline),
      noSource: noSource,
      production: _d(prod['valor']),
      productionCoverage: _s(prod['cobertura']),
      hoursRunning: _d(hours['en_marcha']),
      hoursStopped: _d(hours['detenida']),
      lines: lines,
    );
  }
}
