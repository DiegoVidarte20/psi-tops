import 'plc.dart';

// ---------------------------------------------------------------------------
// Lectura tolerante del JSON: la API está en evolución y todavía no se vio
// /tags ni /plcs con datos reales, así que se aceptan varios nombres de campo.
// ---------------------------------------------------------------------------

Object? _pick(Map m, List<String> keys) {
  for (final k in keys) {
    final v = m[k];
    if (v != null) return v;
  }
  return null;
}

String? _str(Map m, List<String> keys) {
  final v = _pick(m, keys);
  if (v == null) return null;
  final s = v.toString().trim();
  return s.isEmpty ? null : s;
}

int? _int(Map m, List<String> keys) {
  final v = _pick(m, keys);
  if (v is int) return v;
  if (v is num) return v.round();
  if (v is String) return int.tryParse(v.trim());
  return null;
}

bool? _bool(Map m, List<String> keys) {
  final v = _pick(m, keys);
  if (v is bool) return v;
  if (v is num) return v != 0;
  if (v is String) {
    final s = v.toLowerCase();
    if (s == 'true' || s == 'si' || s == 'sí' || s == '1') return true;
    if (s == 'false' || s == 'no' || s == '0') return false;
  }
  return null;
}

DateTime? _date(Map m, List<String> keys) {
  final v = _pick(m, keys);
  if (v is String) return DateTime.tryParse(v)?.toLocal();
  if (v is num) {
    // epoch en s o ms
    final ms = v > 1e12 ? v.toInt() : (v * 1000).toInt();
    return DateTime.fromMillisecondsSinceEpoch(ms);
  }
  return null;
}

List<String> _strings(Object? v) {
  if (v is List) {
    return [
      for (final e in v)
        if (e is Map)
          (_str(e, const ['mensaje', 'message', 'msg', 'error', 'texto']) ??
              e.toString())
        else
          '$e',
    ];
  }
  if (v is String && v.isNotEmpty) return [v];
  return const [];
}

// ---------------------------------------------------------------------------
// Transporte
// ---------------------------------------------------------------------------

enum PlcTransport { opcua, s7comm }

extension PlcTransportX on PlcTransport {
  String get apiValue => name; // "opcua" | "s7comm"
  String get label => this == PlcTransport.opcua ? 'OPC UA' : 'S7comm';
  int get defaultPort => this == PlcTransport.opcua ? 4840 : 102;

  static PlcTransport? parse(Object? v) {
    final s = (v ?? '').toString().toLowerCase();
    if (s.contains('s7')) return PlcTransport.s7comm;
    if (s.contains('opc')) return PlcTransport.opcua;
    return null;
  }
}

/// Familia Siemens a partir del modelo de CPU:
/// "CPU 1516-3 PN/DP" / "CPU 1511T-1 PN" -> S7-1500, "CPU 1214C" -> S7-1200,
/// "CPU 315-2 DP" -> S7-300, "CPU 414-3" -> S7-400.
String? siemensFamily(String? model) {
  if (model == null) return null;
  final m = RegExp(r'CPU\s*(\d{3,4})', caseSensitive: false).firstMatch(model);
  if (m == null) return null;
  final n = m.group(1)!;
  if (n.length == 4 && n.startsWith('15')) return 'S7-1500';
  if (n.length == 4 && n.startsWith('12')) return 'S7-1200';
  if (n.length == 3 && n.startsWith('3')) return 'S7-300';
  if (n.length == 3 && n.startsWith('4')) return 'S7-400';
  return null;
}

// ---------------------------------------------------------------------------
// PLC gestionado (GET /plcs, snapshot del WebSocket)
// ---------------------------------------------------------------------------

class PlcInfo {
  const PlcInfo({
    required this.id,
    this.host,
    this.port,
    this.transport,
    this.endpoint,
    this.name,
    this.model,
    this.family,
    this.rack,
    this.slot,
    this.status = PlcStatus.connecting,
    this.error,
    this.tagCount,
    this.reconnects,
    this.connectedSince,
    this.readMode,
    this.messages,
    this.origin,
    this.samplingMs,
    this.publishingMs,
  });

  final String id;
  final String? host;
  final int? port;
  final PlcTransport? transport;
  final String? endpoint;
  final String? name;
  final String? model;
  final String? family;
  final int? rack;
  final int? slot;
  final PlcStatus status;
  final String? error;
  final int? tagCount;
  final int? reconnects;

  /// `conectado_desde` (hora local).
  final DateTime? connectedSince;

  /// `modo_lectura`: "subscription" (OPC UA) o "polling" (S7comm).
  final String? readMode;

  /// `mensajes_emitidos` por el servidor para este PLC.
  final int? messages;

  /// `origen`: "manual" o del escaneo de red.
  final String? origin;
  final int? samplingMs;
  final int? publishingMs;

  String get displayName => (name != null && name != id) ? name! : id;

  factory PlcInfo.fromJson(Map json, {String? fallbackId}) {
    final endpoint = _str(json, const ['endpoint', 'url']);
    final epUri = endpoint == null ? null : Uri.tryParse(endpoint);
    final transport =
        PlcTransportX.parse(_pick(json, const ['transporte', 'transport'])) ??
        (epUri == null ? null : PlcTransportX.parse(epUri.scheme));
    final host =
        _str(json, const ['host', 'ip', 'direccion']) ??
        ((epUri?.host.isNotEmpty ?? false) ? epUri!.host : null);
    final tagsField = json['tags'];
    final id =
        _str(json, const ['plc_id', 'id']) ??
        fallbackId ??
        _str(json, const ['nombre', 'name']) ??
        host ??
        '?';
    // `estado_conexion` primero: `conectado` es false también al reconectar.
    final statusRaw = _pick(json, const [
      'estado_conexion',
      'estado',
      'status',
      'conectado',
    ]);
    final model = _str(json, const ['modelo', 'cpu', 'model']);
    return PlcInfo(
      id: id,
      host: host,
      port:
          _int(json, const ['puerto', 'port']) ??
          ((epUri?.hasPort ?? false) ? epUri!.port : null),
      transport: transport,
      endpoint: endpoint,
      name: _str(json, const ['nombre', 'name']),
      model: model,
      family: _str(json, const ['familia', 'family']) ?? siemensFamily(model),
      rack: _int(json, const ['rack']),
      slot: _int(json, const ['slot']),
      status: statusRaw == null
          ? PlcStatus.connecting
          : parsePlcStatus(statusRaw),
      error: _str(json, const ['error', 'ultimo_error', 'last_error']),
      tagCount:
          _int(json, const ['num_tags', 'total_tags', 'n_tags']) ??
          (tagsField is List
              ? tagsField.length
              : (tagsField is int ? tagsField : null)),
      reconnects: _int(json, const ['reconexiones', 'reconnects']),
      connectedSince: _date(json, const ['conectado_desde', 'connected_since']),
      readMode: _str(json, const ['modo_lectura', 'read_mode']),
      messages: _int(json, const ['mensajes_emitidos', 'messages']),
      origin: _str(json, const ['origen', 'origin']),
      samplingMs: _int(json, const ['sampling_interval_ms']),
      publishingMs: _int(json, const ['publishing_interval_ms']),
    );
  }

  /// Une la info de un snapshot (normalmente solo estado/modelo) sobre esta.
  PlcInfo merge(PlcInfo o) => PlcInfo(
    id: id,
    host: o.host ?? host,
    port: o.port ?? port,
    transport: o.transport ?? transport,
    endpoint: o.endpoint ?? endpoint,
    name: o.name ?? name,
    model: o.model ?? model,
    family: o.family ?? family,
    rack: o.rack ?? rack,
    slot: o.slot ?? slot,
    status: o.status,
    error: o.error ?? (o.status == PlcStatus.connected ? null : error),
    tagCount: o.tagCount ?? tagCount,
    reconnects: o.reconnects ?? reconnects,
    connectedSince: o.connectedSince ?? connectedSince,
    readMode: o.readMode ?? readMode,
    messages: o.messages ?? messages,
    origin: o.origin ?? origin,
    samplingMs: o.samplingMs ?? samplingMs,
    publishingMs: o.publishingMs ?? publishingMs,
  );

  PlcInfo withStatus(PlcStatus s) => PlcInfo(
    id: id,
    host: host,
    port: port,
    transport: transport,
    endpoint: endpoint,
    name: name,
    model: model,
    family: family,
    rack: rack,
    slot: slot,
    status: s,
    error: s == PlcStatus.connected ? null : error,
    tagCount: tagCount,
    reconnects: reconnects,
    connectedSince: s == PlcStatus.connected ? connectedSince : null,
    readMode: readMode,
    messages: messages,
    origin: origin,
    samplingMs: samplingMs,
    publishingMs: publishingMs,
  );

  /// Datos fijos del PLC para guardarlos en el dispositivo (sin estado: al
  /// abrir la app se muestra como desconectado hasta que responda la API).
  /// Usa las mismas claves que lee [PlcInfo.fromJson].
  Map<String, dynamic> toCacheJson() => {
    'plc_id': id,
    'host': ?host,
    'puerto': ?port,
    if (transport != null) 'transporte': transport!.apiValue,
    'endpoint': ?endpoint,
    'nombre': ?name,
    'modelo': ?model,
    'familia': ?family,
    'rack': ?rack,
    'slot': ?slot,
  };

  /// `GET /plcs` -> `{"plcs": [...] | {id: {...}}, "ids": [...]}`.
  static List<PlcInfo> listFrom(Object? body) {
    Object? raw = body;
    if (raw is Map && raw.containsKey('plcs')) raw = raw['plcs'];
    if (raw is List) {
      return [
        for (final e in raw)
          if (e is Map) PlcInfo.fromJson(e) else PlcInfo(id: '$e'),
      ];
    }
    if (raw is Map) {
      return [
        for (final e in raw.entries)
          if (e.value is Map)
            PlcInfo.fromJson(e.value as Map, fallbackId: '${e.key}')
          else
            PlcInfo(id: '${e.key}', status: parsePlcStatus(e.value)),
      ];
    }
    return const [];
  }
}

// ---------------------------------------------------------------------------
// Tag con su último valor (GET /tags y mensajes del WebSocket)
// ---------------------------------------------------------------------------

class LiveTag {
  const LiveTag({
    required this.plcId,
    required this.name,
    this.value,
    this.type,
    this.timestamp,
    this.deltaMs,
    this.nodeId,
    this.address,
    this.db,
  });

  final String plcId;

  /// `tag` / `full_name` ("DB_OPCUA_Test.Data.Real32.0.Value") o el nombre
  /// S7comm ("temperatura").
  final String name;

  /// Data Block que manda la API (`db`); si no viene se saca de [name].
  final String? db;
  final Object? value;
  final String? type;
  final DateTime? timestamp;
  final int? deltaMs;
  final String? nodeId;
  final String? address;

  String get key => '$plcId|$name';

  static String _unquote(String s) => s.replaceAll('"', '');

  /// Grupo para la tabla: el DB ("DB_OPCUA_Test") o "Variables".
  String get group {
    if (db != null && db!.isNotEmpty) return _unquote(db!);
    final n = _unquote(name);
    final dot = n.indexOf('.');
    if (dot > 0) return n.substring(0, dot);
    final m = RegExp(r'DB\d+', caseSensitive: false).firstMatch(address ?? '');
    return m?.group(0)?.toUpperCase() ?? 'Variables';
  }

  /// Ruta dentro del DB con los índices de array juntos:
  /// "DB.Data.Real32.0.Value" -> ["Data", "Real32[0]", "Value"].
  List<String> get path {
    final n = _unquote(name);
    final g = group;
    final rest = n.startsWith('$g.') ? n.substring(g.length + 1) : n;
    final out = <String>[];
    for (final seg in rest.split('.')) {
      if (seg.isEmpty) continue;
      if (out.isNotEmpty && RegExp(r'^\d+$').hasMatch(seg)) {
        out[out.length - 1] = '${out.last}[$seg]';
      } else {
        out.add(seg);
      }
    }
    return out.isEmpty ? [rest] : out;
  }

  /// Estructura que contiene al tag ("Data.Real32[0]"); "" si cuelga del DB.
  String get section {
    final p = path;
    return p.length > 1 ? p.sublist(0, p.length - 1).join('.') : '';
  }

  /// Último tramo de la ruta ("Value", "DigitalOutput[3]").
  String get leafName => path.last;

  /// Nombre sin el prefijo del DB ("Data.Real32[0].Value").
  String get shortName => path.join('.');

  factory LiveTag.fromJson(Map json, {String? plcId, String? key}) {
    String? keyPlc;
    String? keyTag;
    if (key != null) {
      final i = key.indexOf('|');
      if (i > 0) {
        keyPlc = key.substring(0, i);
        keyTag = key.substring(i + 1);
      } else {
        keyTag = key;
      }
    }
    return LiveTag(
      plcId: _str(json, const ['plc', 'plc_id']) ?? plcId ?? keyPlc ?? '?',
      name:
          _str(json, const [
            'tag',
            'full_name',
            'nombre',
            'name',
            'browse_name',
          ]) ??
          keyTag ??
          '?',
      value: json.containsKey('value') ? json['value'] : json['valor'],
      type: _str(json, const ['type', 'data_type', 'tipo']),
      timestamp: _date(json, const [
        'timestamp',
        'server_ts',
        'source_ts',
        'ts',
      ]),
      deltaMs: _int(json, const ['delta_ms']),
      nodeId: _str(json, const ['node_id', 'nodeid', 'nodeId']),
      address: _str(json, const ['address', 'direccion', 'offset']),
      db: _str(json, const ['db', 'data_block']),
    );
  }

  /// Aplica un cambio de valor recibido por el WebSocket.
  /// Si llega sin valor (`null`) se conserva el último valor y su hora.
  LiveTag update(LiveTag o) {
    final keep = o.value == null && value != null;
    return LiveTag(
      plcId: plcId,
      name: name,
      value: keep ? value : o.value,
      type: o.type ?? type,
      timestamp: keep ? timestamp : (o.timestamp ?? DateTime.now()),
      deltaMs: o.deltaMs ?? deltaMs,
      nodeId: o.nodeId ?? nodeId,
      address: o.address ?? address,
      db: o.db ?? db,
    );
  }

  /// Une lo que trae un refresco (REST, snapshot o caché) sobre este tag sin
  /// perder el último valor: si [o] viene sin valor se queda el de antes.
  /// Si [o] no trae hora y el valor no cambió, se conserva la hora anterior.
  LiveTag keepLast(LiveTag o) {
    final keep = o.value == null && value != null;
    return LiveTag(
      plcId: plcId,
      name: name,
      value: keep ? value : o.value,
      type: o.type ?? type,
      timestamp: keep
          ? timestamp
          : (o.timestamp ??
                (o.value == value ? timestamp : null) ??
                DateTime.now()),
      deltaMs: o.deltaMs ?? deltaMs,
      nodeId: o.nodeId ?? nodeId,
      address: o.address ?? address,
      db: o.db ?? db,
    );
  }

  /// Para guardar el último valor en el dispositivo (ver `TagCache`).
  /// Usa las mismas claves que lee [LiveTag.fromJson].
  Map<String, dynamic> toCacheJson() => {
    'plc': plcId,
    'tag': name,
    'value': _jsonSafe(value),
    'type': ?type,
    if (timestamp != null) 'timestamp': timestamp!.toUtc().toIso8601String(),
    'delta_ms': ?deltaMs,
    'node_id': ?nodeId,
    'address': ?address,
    'db': ?db,
  };

  static Object? _jsonSafe(Object? v) {
    if (v == null || v is num || v is bool || v is String) {
      if (v is double && (v.isNaN || v.isInfinite)) return v.toString();
      return v;
    }
    if (v is List) return [for (final e in v) _jsonSafe(e)];
    if (v is Map) {
      return {for (final e in v.entries) '${e.key}': _jsonSafe(e.value)};
    }
    return v.toString();
  }

  /// `GET /tags` -> `{"plc": null, "tags": [...] | {"plc|tag": {...}}}`.
  static List<LiveTag> listFrom(Object? body, {String? plcId}) {
    Object? raw = body;
    if (raw is Map && raw.containsKey('tags')) raw = raw['tags'];
    if (raw is List) {
      return [
        for (final e in raw)
          if (e is Map) LiveTag.fromJson(e, plcId: plcId),
      ];
    }
    if (raw is Map) {
      return [
        for (final e in raw.entries)
          if (e.value is Map)
            LiveTag.fromJson(e.value as Map, plcId: plcId, key: '${e.key}')
          else
            LiveTag.fromJson({'value': e.value}, plcId: plcId, key: '${e.key}'),
      ];
    }
    return const [];
  }
}

// ---------------------------------------------------------------------------
// POST /siemens/identificar
// ---------------------------------------------------------------------------

class IdentifyResult {
  const IdentifyResult({
    required this.ok,
    this.model,
    this.family,
    this.name,
    this.state,
    this.rack,
    this.slot,
    this.opcua = false,
    this.s7comm = false,
    this.suggested,
    this.message,
  });

  final bool ok;
  final String? model;
  final String? family;
  final String? name;

  /// "Run" | "Stop" | ...
  final String? state;
  final int? rack;
  final int? slot;
  final bool opcua;
  final bool s7comm;
  final PlcTransport? suggested;
  final String? message;

  bool get isRunning => (state ?? '').toLowerCase().contains('run');

  factory IdentifyResult.fromJson(Map json) => IdentifyResult(
    ok: _bool(json, const ['ok']) ?? true,
    model: _str(json, const ['modelo', 'model']),
    family: _str(json, const ['familia', 'family']),
    name: _str(json, const ['nombre', 'name']),
    state: _str(json, const ['estado', 'state']),
    rack: _int(json, const ['rack']),
    slot: _int(json, const ['slot']),
    opcua: _bool(json, const ['opcua']) ?? false,
    s7comm: _bool(json, const ['s7comm']) ?? false,
    suggested: PlcTransportX.parse(
      _pick(json, const ['transporte_sugerido', 'transporte']),
    ),
    message: _str(json, const ['mensaje', 'message']),
  );
}

// ---------------------------------------------------------------------------
// POST /siemens/importar
// ---------------------------------------------------------------------------

class ImportTag {
  const ImportTag({
    required this.name,
    required this.offset,
    this.bit = 0,
    required this.type,
    this.length = 0,
    this.line,
  });

  final String name;
  final num offset;
  final int bit;

  /// REAL | BOOL | INT | DINT | STRING ...
  final String type;
  final int length;

  /// Línea s7_tags que calculó la API ("temperatura;DB1;0;REAL").
  final String? line;

  bool get isBool => type.toUpperCase() == 'BOOL';

  /// Dirección dentro del DB: "4.0" en BOOL, "6" en el resto.
  String get address => isBool ? '${offset.toInt()}.$bit' : '${offset.toInt()}';

  String get typeLabel =>
      type.toUpperCase().startsWith('STRING') &&
          length > 0 &&
          !type.contains('[')
      ? '${type.toUpperCase()}[$length]'
      : type.toUpperCase();

  /// Línea `nombre;DBn;offset;TIPO` con el número de DB elegido.
  String lineFor(int db) {
    if (line != null) {
      final parts = line!.split(';');
      if (parts.length >= 4) {
        parts[1] = 'DB$db';
        return parts.join(';');
      }
    }
    return '$name;DB$db;$address;$typeLabel';
  }

  factory ImportTag.fromJson(Map json) => ImportTag(
    name: _str(json, const ['nombre', 'name']) ?? '?',
    offset: (_pick(json, const ['offset']) as num?) ?? 0,
    bit: _int(json, const ['bit']) ?? 0,
    type: _str(json, const ['tipo', 'type']) ?? '?',
    length: _int(json, const ['longitud', 'length']) ?? 0,
    line: _str(json, const ['linea', 'line']),
  );
}

class ImportBlock {
  const ImportBlock({
    required this.name,
    this.kind,
    this.optimized = false,
    this.size,
    this.db,
    this.dbSource,
    this.tags = const [],
    this.s7Tags,
    this.warnings = const [],
  });

  final String name;
  final String? kind;
  final bool optimized;
  final int? size;

  /// Número de DB (null = no se pudo saber: hay que escribirlo).
  final int? db;
  final String? dbSource;
  final List<ImportTag> tags;
  final String? s7Tags;
  final List<String> warnings;

  factory ImportBlock.fromJson(Map json) {
    final db = _int(json, const ['db', 'numero_db']);
    return ImportBlock(
      name: _str(json, const ['nombre', 'name']) ?? 'Bloque',
      kind: _str(json, const ['clase', 'kind']),
      optimized: _bool(json, const ['optimizado', 'optimized']) ?? false,
      size: _int(json, const ['tamano', 'tamaño', 'size']),
      db: (db != null && db > 0) ? db : null,
      dbSource: _str(json, const ['db_como']),
      tags: [
        for (final t in (json['tags'] as List? ?? const []))
          if (t is Map) ImportTag.fromJson(t),
      ],
      s7Tags: _str(json, const ['s7_tags']),
      warnings: _strings(json['avisos'] ?? json['warnings']),
    );
  }
}

class ImportResult {
  const ImportResult({
    required this.ok,
    this.blocks = const [],
    this.warnings = const [],
    this.plcDbs = const {},
    this.message,
  });

  final bool ok;
  final List<ImportBlock> blocks;
  final List<String> warnings;

  /// DB que existen en el PLC -> tamaño en bytes (si se sondeó).
  final Map<int, int> plcDbs;
  final String? message;

  factory ImportResult.fromJson(Map json) {
    final dbs = <int, int>{};
    final raw = json['dbs_plc'];
    if (raw is Map) {
      raw.forEach((k, v) {
        final n = int.tryParse('$k');
        if (n != null && v is num) dbs[n] = v.toInt();
      });
    }
    return ImportResult(
      ok: _bool(json, const ['ok']) ?? true,
      blocks: [
        for (final b in (json['bloques'] as List? ?? const []))
          if (b is Map) ImportBlock.fromJson(b),
      ],
      warnings: _strings(json['avisos'] ?? json['warnings']),
      plcDbs: dbs,
      message: _str(json, const ['mensaje', 'message']),
    );
  }
}

/// Un fichero/texto de TIA para `/siemens/importar`.
class TiaSource {
  const TiaSource(this.name, this.content);
  final String name;
  final String content;
  Map<String, dynamic> toJson() => {'nombre': name, 'contenido': content};
}

// ---------------------------------------------------------------------------
// POST /siemens/validar-tags
// ---------------------------------------------------------------------------

class TagValidation {
  const TagValidation({required this.ok, this.count, this.errors = const []});

  final bool ok;
  final int? count;
  final List<String> errors;

  factory TagValidation.fromJson(Map json) {
    final tags = json['tags'];
    final errors = _strings(
      _pick(json, const ['errores', 'errors', 'invalidos']),
    );
    return TagValidation(
      ok: _bool(json, const ['ok', 'valido', 'valid']) ?? errors.isEmpty,
      count:
          _int(json, const ['num_tags', 'total', 'validos']) ??
          (tags is List ? tags.length : null),
      errors: errors,
    );
  }
}

// ---------------------------------------------------------------------------
// POST /plcs y PUT /plcs/{id}
// ---------------------------------------------------------------------------

class PlcRequest {
  const PlcRequest({
    required this.host,
    required this.transport,
    this.port,
    this.name = '',
    this.rack,
    this.slot,
    this.s7Tags = '',
    this.user = '',
    this.password = '',
  });

  final String host;
  final PlcTransport transport;
  final int? port;
  final String name;
  final int? rack;
  final int? slot;
  final String s7Tags;
  final String user;
  final String password;

  bool get isS7 => transport == PlcTransport.s7comm;

  /// Cuerpo de `POST /plcs` (NuevoPlc).
  Map<String, dynamic> toCreateJson() => {
    'host': host.trim(),
    'transporte': transport.apiValue,
    if (!isS7) 'puerto': port ?? 4840,
    if (name.trim().isNotEmpty) 'nombre': name.trim(),
    if (isS7) 'rack': rack ?? 0,
    if (isS7) 'slot': slot ?? 1,
    if (isS7) 's7_tags': s7Tags.trim(),
    if (!isS7 && user.trim().isNotEmpty) 'usuario': user.trim(),
    if (!isS7 && password.isNotEmpty) 'password': password,
  };

  /// Cuerpo de `PUT /plcs/{id}` (CambioPlc): lo que no se manda no cambia.
  Map<String, dynamic> toUpdateJson() => {
    'host': host.trim(),
    'transporte': transport.apiValue,
    if (!isS7) 'puerto': port ?? 4840,
    if (name.trim().isNotEmpty) 'nombre': name.trim(),
    if (isS7) 'rack': rack ?? 0,
    if (isS7) 'slot': slot ?? 1,
    if (isS7 && s7Tags.trim().isNotEmpty) 's7_tags': s7Tags.trim(),
    if (!isS7 && user.trim().isNotEmpty) 'usuario': user.trim(),
    if (!isS7 && password.isNotEmpty) 'password': password,
  };
}

class AddPlcResult {
  const AddPlcResult({
    required this.ok,
    required this.plcId,
    this.endpoint,
    this.message,
  });

  final bool ok;
  final String plcId;
  final String? endpoint;
  final String? message;

  factory AddPlcResult.fromJson(Map json) => AddPlcResult(
    ok: _bool(json, const ['ok']) ?? true,
    plcId: _str(json, const ['plc_id', 'id']) ?? '',
    endpoint: _str(json, const ['endpoint']),
    message: _str(json, const ['mensaje', 'message']),
  );
}
