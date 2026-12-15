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

/// `ethernetip`: un equipo detrás de un gateway PROFIBUS DP ↔ EtherNet/IP
/// (los S7-300 por PROFIBUS). Ver docs/ETHERNETIP.md del backend.
enum PlcTransport { opcua, s7comm, ethernetip }

extension PlcTransportX on PlcTransport {
  String get apiValue => name; // "opcua" | "s7comm" | "ethernetip"
  String get label => switch (this) {
    PlcTransport.opcua => 'OPC UA',
    PlcTransport.s7comm => 'S7comm',
    PlcTransport.ethernetip => 'EtherNet/IP',
  };
  int get defaultPort => switch (this) {
    PlcTransport.opcua => 4840,
    PlcTransport.s7comm => 102,
    PlcTransport.ethernetip => 44818,
  };

  static PlcTransport? parse(Object? v) {
    final s = (v ?? '').toString().toLowerCase();
    if (s.contains('enip') || s.contains('ethernet') || s == 'eip') {
      return PlcTransport.ethernetip;
    }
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
    this.enipTags = '',
    this.enip = const {},
  });

  /// Solo EtherNet/IP: la lista `nombre;IN|OUT;offset;TIPO[;factor]` y las
  /// opciones del gateway (modo, instancias, tamaños…), como las guarda la
  /// API. Vacíos en los demás transportes.
  final String enipTags;
  final Map<String, dynamic> enip;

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

  /// IP del PLC (o el id si no hay host).
  String get ip => host ?? id;

  /// Nombre corto, sin la parte del servidor OPC UA:
  /// "SIMATIC.S7-1500.OPC-UAServer:PLC_1" -> "SIMATIC.S7-1500".
  /// Sin nombre: la IP.
  String get shortName {
    final n = name;
    if (n == null || n == id || n == host) return ip;
    final base = n.split(':').first.trim();
    final m = RegExp(r'^(.*?S7-\d{3,4}[A-Za-z]?)(?=[.\s_]|$)').firstMatch(base);
    return m?.group(1) ?? base;
  }

  /// Columna `maquina` al grabar: lo que va tras ':' en el nombre
  /// ("SIMATIC.S7-1500.OPC-UAServer:PLC_1" -> "PLC_1"); sin nombre, la IP.
  String get machineName {
    final n = name;
    if (n == null || !n.contains(':')) return ip;
    final m = n.split(':').last.trim();
    return m.isEmpty ? ip : m;
  }

  /// Título del PLC: "SIMATIC.S7-1500 · 192.168.0.1" (o solo la IP).
  String get displayName => shortName == ip ? ip : '$shortName · $ip';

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
    // El id es el que usan /tags y el WebSocket (hoy la IP). Ojo: la API
    // puede mandar `plc_id: ""` y el id real en `plc`; el nombre va al final
    // porque no coincide con el `plc` de los tags.
    final id =
        _str(json, const ['plc_id', 'plc', 'id']) ??
        fallbackId ??
        host ??
        _str(json, const ['nombre', 'name']) ??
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
      enipTags: _str(json, const ['enip_tags']) ?? '',
      enip: json['enip'] is Map
          ? Map<String, dynamic>.from(json['enip'] as Map)
          : const {},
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
    enipTags: o.enipTags.isNotEmpty ? o.enipTags : enipTags,
    enip: o.enip.isNotEmpty ? o.enip : enip,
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
    enipTags: enipTags,
    enip: enip,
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
    this.enipTags = '',
    this.enip = const {},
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

  /// Solo EtherNet/IP: lista `nombre;IN|OUT;offset;TIPO[;factor]` y las
  /// opciones del gateway (`modo`, `entrada`, `salida`, `tam_entrada`…).
  final String enipTags;
  final Map<String, dynamic> enip;

  bool get isS7 => transport == PlcTransport.s7comm;
  bool get isEnip => transport == PlcTransport.ethernetip;
  bool get isOpc => transport == PlcTransport.opcua;

  /// Cuerpo de `POST /plcs` (NuevoPlc).
  Map<String, dynamic> toCreateJson() => {
    'host': host.trim(),
    'transporte': transport.apiValue,
    if (isOpc) 'puerto': port ?? 4840,
    if (name.trim().isNotEmpty) 'nombre': name.trim(),
    if (isS7) 'rack': rack ?? 0,
    if (isS7) 'slot': slot ?? 1,
    if (isS7) 's7_tags': s7Tags.trim(),
    if (isOpc && user.trim().isNotEmpty) 'usuario': user.trim(),
    if (isOpc && password.isNotEmpty) 'password': password,
    if (isEnip) 'enip_tags': enipTags.trim(),
    if (isEnip) 'enip': enip,
  };

  /// Cuerpo de `PUT /plcs/{id}` (CambioPlc): lo que no se manda no cambia.
  Map<String, dynamic> toUpdateJson() => {
    'host': host.trim(),
    'transporte': transport.apiValue,
    if (isOpc) 'puerto': port ?? 4840,
    if (name.trim().isNotEmpty) 'nombre': name.trim(),
    if (isS7) 'rack': rack ?? 0,
    if (isS7) 'slot': slot ?? 1,
    if (isS7 && s7Tags.trim().isNotEmpty) 's7_tags': s7Tags.trim(),
    if (isOpc && user.trim().isNotEmpty) 'usuario': user.trim(),
    if (isOpc && password.isNotEmpty) 'password': password,
    if (isEnip && enipTags.trim().isNotEmpty) 'enip_tags': enipTags.trim(),
    if (isEnip && enip.isNotEmpty) 'enip': enip,
  };
}

/// Un PLC lógico del modelo de planta (`GET /planta/plcs`): el PLC de una o
/// varias máquinas, esté o no dado de alta todavía en el backend.
class PlantPlc {
  const PlantPlc({
    required this.name,
    this.model = '',
    this.network = '',
    this.host = '',
    this.plcId = '',
    this.registered = false,
    this.machines = const [],
  });

  /// Nombre en el modelo ("R3A-PLC").
  final String name;

  /// "S7-300", "S7-1200"…
  final String model;

  /// Cómo cuelga de la red según TIA ("Subnet: PROFIBUS_1 · Address: 10").
  final String network;
  final String host;
  final String plcId;

  /// Ya está dado de alta en el backend.
  final bool registered;

  /// Códigos de las máquinas que lee ("R3A", "R3B").
  final List<String> machines;

  /// "R3A-PLC · S7-300 · R3A, R3B".
  String get label => [
    name,
    if (model.isNotEmpty) model,
    if (machines.isNotEmpty) machines.join(', '),
  ].join(' · ');

  factory PlantPlc.fromJson(Map json) => PlantPlc(
    name: _str(json, const ['nombre']) ?? '',
    model: _str(json, const ['modelo']) ?? '',
    network: _str(json, const ['red']) ?? '',
    host: _str(json, const ['host']) ?? '',
    plcId: _str(json, const ['plc_id']) ?? '',
    registered: _bool(json, const ['dado_de_alta']) ?? false,
    machines: _strings(json['maquinas']),
  );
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
    plcId: _str(json, const ['plc_id', 'plc', 'id']) ?? '',
    endpoint: _str(json, const ['endpoint']),
    message: _str(json, const ['mensaje', 'message']),
  );
}

// ---------------------------------------------------------------------------
// Base de datos e historizador (GET /db/conexion, /historico, /turnos/{id})
// ---------------------------------------------------------------------------

/// Estado de la conexión del backend con SQL Server (`GET /db/conexion`).
class DbStatus {
  const DbStatus({
    required this.configured,
    required this.state,
    this.database,
    this.error,
  });

  final bool configured;

  /// "conectada", "sin_configurar", "error", "reconectando"…
  final String state;
  final String? database;
  final String? error;

  bool get connected => state == 'conectada';

  /// Texto para el usuario cuando no se puede grabar.
  String get problem => !configured
      ? 'La base de datos no está configurada en el servidor.'
      : (error ?? 'La base de datos no está conectada ($state).');

  factory DbStatus.fromJson(Map json) {
    final c = json['conexion'];
    return DbStatus(
      configured: _bool(json, const ['configurada']) ?? false,
      state: _str(json, const ['estado']) ?? 'desconocido',
      database: c is Map ? _str(c, const ['database']) : null,
      error: _str(json, const ['ultimo_error', 'detail']),
    );
  }
}

/// Un tag que el historizador guarda en `Plc_VR` (`PUT /historico/tags`).
class HistorianTag {
  const HistorianTag({
    required this.plcId,
    required this.tag,
    this.machine = '',
    this.variable = '',
    this.unit = '',
    this.active = true,
  });

  final String plcId;

  /// Nombre completo del tag, como en GET /tags.
  final String tag;

  /// Columna `maquina` (vacío = plc_id en el backend).
  final String machine;

  /// Columna `variable` (vacío = último tramo del tag en el backend).
  final String variable;
  final String unit;
  final bool active;

  Map<String, dynamic> toJson() => {
    'plc_id': plcId,
    'tag': tag,
    'maquina': machine,
    'variable': variable,
    'unidad': unit,
    'activo': active,
  };

  factory HistorianTag.fromJson(Map json) => HistorianTag(
    plcId: _str(json, const ['plc_id', 'plc']) ?? '',
    tag: _str(json, const ['tag']) ?? '',
    machine: _str(json, const ['maquina']) ?? '',
    variable: _str(json, const ['variable']) ?? '',
    unit: _str(json, const ['unidad']) ?? '',
    active: _bool(json, const ['activo']) ?? true,
  );
}

/// Estado del historizador (`GET /historico`).
class HistorianStatus {
  const HistorianStatus({
    required this.active,
    this.userId,
    this.shiftId,
    this.mode = 'cambios',
    this.intervalMs = 1000,
    this.tags = const [],
    this.inserted = 0,
    this.queued = 0,
    this.nonNumeric = 0,
    this.lastInsert,
    this.error,
    this.autoRecording = false,
    this.autoTags = 0,
  });

  final bool active;
  final int? userId;
  final int? shiftId;

  /// Capa automática (backend 1.6): las variables del modelo de planta se
  /// guardan solas, sin iniciar un grabado. true = está guardando ahora.
  final bool autoRecording;

  /// Variables del modelo que guarda la capa automática.
  final int autoTags;

  /// "cambios" o "muestreo".
  final String mode;
  final int intervalMs;
  final List<HistorianTag> tags;

  /// Filas insertadas desde que arrancó el servicio.
  final int inserted;
  final int queued;

  /// Valores que no se guardaron por no ser numéricos (STRING…).
  final int nonNumeric;
  final DateTime? lastInsert;
  final String? error;

  factory HistorianStatus.fromJson(Map json) {
    final tags = json['tags'];
    final auto = json['automatico'];
    final a = auto is Map ? auto : const <String, dynamic>{};
    return HistorianStatus(
      autoRecording:
          (_bool(a, const ['activo']) ?? false) &&
          (_bool(a, const ['grabando']) ?? false),
      autoTags: _int(a, const ['num_tags']) ?? 0,
      active: _bool(json, const ['activo']) ?? false,
      userId: _int(json, const ['id_usuario']),
      shiftId: _int(json, const ['id_turnos']),
      mode: _str(json, const ['modo']) ?? 'cambios',
      intervalMs: _int(json, const ['intervalo_ms']) ?? 1000,
      tags: [
        if (tags is List)
          for (final t in tags)
            if (t is Map) HistorianTag.fromJson(t),
      ],
      inserted: _int(json, const ['insertadas']) ?? 0,
      queued: _int(json, const ['cola']) ?? 0,
      nonNumeric: _int(json, const ['no_numericas']) ?? 0,
      lastInsert: _date(json, const ['ultimo_insert']),
      error: _str(json, const ['ultimo_error']),
    );
  }
}

/// Un turno (`GET /turnos/{id}`): cada grabado va en un turno.
class ShiftInfo {
  const ShiftInfo({
    required this.id,
    this.name,
    this.user,
    this.start,
    this.end,
    this.state,
    this.readings = 0,
  });

  final int id;
  final String? name;

  /// Nombre del usuario del turno (`usuario` en GET /turnos).
  final String? user;
  final DateTime? start;
  final DateTime? end;

  /// "abierto" | "cerrado".
  final String? state;

  /// Lecturas (filas de Plc_VR) del turno.
  final int readings;

  bool get isOpen => state == 'abierto';

  /// Activo = se puede elegir al grabar (estado "abierto").
  bool get active => isOpen;

  /// "06:00 – 14:00" (solo las horas del turno).
  String get hours {
    String hm(DateTime? d) => d == null
        ? '--:--'
        : '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
    return '${hm(start)} – ${hm(end)}';
  }

  /// Nombre para listas: "Turno 1" (o "Turno #3" si no tiene nombre).
  String get label => name ?? 'Turno #$id';

  factory ShiftInfo.fromJson(Map json) => ShiftInfo(
    id: _int(json, const ['id', 'id_turnos']) ?? 0,
    name: _str(json, const ['turno', 'nombre']),
    user: _str(json, const ['usuario']),
    start: _date(json, const ['inicio']),
    end: _date(json, const ['fin']),
    state: _str(json, const ['estado']),
    readings: _int(json, const ['lecturas']) ?? 0,
  );
}

/// Un usuario de la tabla `Usuarios` (`GET /usuarios`).
class UserInfo {
  const UserInfo({
    required this.id,
    this.name = '',
    this.email = '',
    this.role = '',
    this.lastAccess,
    this.active = true,
  });

  final int id;
  final String name;
  final String email;

  /// "admin" | "supervisor" | "operador".
  final String role;
  final DateTime? lastAccess;
  final bool active;

  factory UserInfo.fromJson(Map json) => UserInfo(
    id: _int(json, const ['id']) ?? 0,
    name: _str(json, const ['nombre']) ?? '',
    email: _str(json, const ['correo']) ?? '',
    role: _str(json, const ['rol']) ?? '',
    lastAccess: _date(json, const ['ultimo_acceso']),
    active: _bool(json, const ['estado']) ?? true,
  );
}

/// Fecha para los filtros de la API: hora local sin zona
/// ("2026-11-03T12:05:00"), como se guarda `fecha_hora` en Plc_VR.
String apiLocalTime(DateTime t) {
  String two(int v) => v.toString().padLeft(2, '0');
  final l = t.toLocal();
  return '${l.year}-${two(l.month)}-${two(l.day)}T'
      '${two(l.hour)}:${two(l.minute)}:${two(l.second)}';
}

/// Una lectura de la tabla `Plc_VR` con su `VR_maquina` (`GET /plc-vr`).
class PlcVrRecord {
  const PlcVrRecord({
    required this.id,
    this.userId,
    this.shiftId,
    this.machine = '',
    this.variable = '',
    this.value,
    this.unit,
    this.time,
    this.state,
    this.tagPlc,
    this.type,
    this.register,
  });

  final int id;
  final int? userId;
  final int? shiftId;
  final String machine;
  final String variable;
  final double? value;
  final String? unit;

  /// `fecha_hora` (hora local del servidor).
  final DateTime? time;
  final String? state;

  /// `VR_maquina.tag_plc`: tag completo del PLC.
  final String? tagPlc;
  final String? type;

  /// `VR_maquina.registro` (hoy la IP del PLC).
  final String? register;

  factory PlcVrRecord.fromJson(Map json) {
    final v = _pick(json, const ['valor']);
    return PlcVrRecord(
      id: _int(json, const ['id']) ?? 0,
      userId: _int(json, const ['id_usuario']),
      shiftId: _int(json, const ['id_turnos']),
      machine: _str(json, const ['maquina']) ?? '',
      variable: _str(json, const ['variable']) ?? '',
      value: v is num ? v.toDouble() : (v is String ? double.tryParse(v) : null),
      unit: _str(json, const ['unidad']),
      time: _date(json, const ['fecha_hora']),
      state: _str(json, const ['estado']),
      tagPlc: _str(json, const ['tag_plc']),
      type: _str(json, const ['tipo']),
      register: _str(json, const ['registro']),
    );
  }
}

/// Una página de `GET /plc-vr`.
class PlcVrPage {
  const PlcVrPage({
    required this.total,
    required this.page,
    required this.limit,
    required this.items,
  });

  /// Lecturas que cumplen el filtro (todas las páginas).
  final int total;
  final int page;
  final int limit;
  final List<PlcVrRecord> items;

  factory PlcVrPage.fromJson(Map json) {
    final items = json['items'];
    final list = [
      if (items is List)
        for (final r in items)
          if (r is Map) PlcVrRecord.fromJson(r),
    ];
    return PlcVrPage(
      total: _int(json, const ['total']) ?? list.length,
      page: _int(json, const ['pagina']) ?? 1,
      limit: _int(json, const ['limite']) ?? list.length,
      items: list,
    );
  }
}

/// Una variable guardada de una máquina (`GET /plc-vr/variables`).
class VariableStat {
  const VariableStat({
    required this.machine,
    required this.variable,
    this.unit,
    this.readings = 0,
    this.first,
    this.last,
  });

  final String machine;
  final String variable;
  final String? unit;

  /// Filas de Plc_VR de esta máquina·variable.
  final int readings;
  final DateTime? first;
  final DateTime? last;

  factory VariableStat.fromJson(Map json) => VariableStat(
    machine: _str(json, const ['maquina']) ?? '',
    variable: _str(json, const ['variable']) ?? '',
    unit: _str(json, const ['unidad']),
    readings: _int(json, const ['lecturas']) ?? 0,
    first: _date(json, const ['primera']),
    last: _date(json, const ['ultima']),
  );
}
