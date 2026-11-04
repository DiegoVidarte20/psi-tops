import 'dart:async';
import 'dart:convert';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:psi_tops/core/state/plc_controller.dart';
import 'package:psi_tops/data/api/plc_api.dart';
import 'package:psi_tops/data/api/plc_socket.dart';

/// WebSocket simulado: los tests empujan eventos con [emit].
class FakePlcSocket implements PlcSocket {
  final _c = StreamController<PlcSocketEvent>.broadcast(sync: true);
  bool connected = true;
  bool snapshotRequested = false;

  void emit(PlcSocketEvent e) => _c.add(e);

  @override
  Stream<PlcSocketEvent> get events => _c.stream;

  @override
  bool get isConnected => connected;

  @override
  void connect() {}

  @override
  void requestSnapshot() => snapshotRequested = true;

  @override
  Future<void> close() async {
    if (!_c.isClosed) await _c.close();
  }
}

/// Servidor FastAPI simulado en memoria (respuestas con la forma de la doc).
class FakePlcServer {
  FakePlcServer({List<Map<String, dynamic>>? plcs, List<Map<String, dynamic>>? tags})
    : plcs = plcs ?? [],
      tags = tags ?? [];

  final List<Map<String, dynamic>> plcs;
  final List<Map<String, dynamic>> tags;
  final List<http.Request> requests = [];
  Map<String, dynamic>? lastAdd;

  /// Cuerpo del último POST /export/excel.
  Map<String, dynamic>? lastExport;

  /// true = el servidor no responde (error de red).
  bool down = false;

  /// `GET /db/conexion` (por defecto conectada a psi_top).
  Map<String, dynamic> db = {
    'configurada': true,
    'estado': 'conectada',
    'conexion': {'host': '192.168.18.8', 'port': 1435, 'database': 'psi_top'},
    'ultimo_error': '',
  };

  /// `GET /historico` (forma real del 03/11/2026).
  final Map<String, dynamic> hist = {
    'activo': false,
    'id_usuario': null,
    'id_turnos': null,
    'modo': 'cambios',
    'intervalo_ms': 1000,
    'num_tags': 0,
    'tags': <Map<String, dynamic>>[],
    'cola': 0,
    'insertadas': 0,
    'no_numericas': 0,
    'ultimo_insert': '',
    'ultimo_error': '',
  };

  /// Tabla Turnos.
  final List<Map<String, dynamic>> turnos = [];

  /// Tabla Plc_VR (con su VR_maquina), forma real de GET /plc-vr.
  final List<Map<String, dynamic>> readings = [];

  /// Simula que el historizador guardó [n] filas en el turno actual.
  void addReadings(int n) {
    hist['insertadas'] = (hist['insertadas'] as int) + n;
    hist['ultimo_insert'] = '2026-11-03T17:08:26.565689+00:00';
    final id = hist['id_turnos'];
    for (final t in turnos) {
      if (t['id'] == id) t['lecturas'] = (t['lecturas'] as int) + n;
    }
    for (var i = 0; i < n; i++) {
      readings.add({
        'id': readings.length + 1,
        'id_usuario': hist['id_usuario'],
        'id_turnos': id,
        'maquina': 'PLC_1',
        'variable': 'var_plc1',
        'valor': 0.0,
        'unidad': null,
        'fecha_hora': _now(),
        'estado': 'ok',
      });
    }
  }

  /// Hora local como la guarda Plc_VR ("2026-11-03 13:35:57").
  static String _now() {
    String two(int v) => v.toString().padLeft(2, '0');
    final t = DateTime.now();
    return '${t.year}-${two(t.month)}-${two(t.day)} '
        '${two(t.hour)}:${two(t.minute)}:${two(t.second)}';
  }

  /// Agrega un turno como los que se crean en Base de datos → Turnos.
  Map<String, dynamic> addShift(String name, {bool active = true}) {
    final t = {
      'id': turnos.length + 1,
      'id_usuario': 1,
      'usuario': 'admin',
      'turno': name,
      'inicio': '2026-11-03 06:00:00',
      'fin': '2026-11-03 14:00:00',
      'estado': active ? 'abierto' : 'cerrado',
      'lecturas': 0,
    };
    turnos.add(t);
    return t;
  }

  http.Client get client => MockClient(_handle);

  static http.Response _json(Object body, [int status = 200]) => http.Response(
    jsonEncode(body),
    status,
    headers: {'content-type': 'application/json; charset=utf-8'},
  );

  Future<http.Response> _handle(http.Request req) async {
    requests.add(req);
    if (down) throw http.ClientException('Connection refused', req.url);
    final segs = req.url.pathSegments;
    final path = '/${segs.join('/')}';
    final body = req.body.isEmpty ? null : jsonDecode(req.body);

    switch ((req.method, path)) {
      case ('GET', '/plcs'):
        return _json({
          'plcs': plcs,
          'ids': [for (final p in plcs) p['plc_id']],
        });
      case ('GET', '/tags'):
        final plc = req.url.queryParameters['plc'];
        return _json({
          'plc': plc,
          'tags': [
            for (final t in tags)
              if (plc == null || t['plc'] == plc) t,
          ],
        });
      case ('POST', '/plcs'):
        final b = body as Map<String, dynamic>;
        lastAdd = b;
        final id = (b['nombre'] as String?) ?? b['host'] as String;
        if (plcs.any((p) => p['plc_id'] == id)) {
          return _json({
            'ok': false,
            'plc_id': id,
            'mensaje': 'Ese PLC ya está gestionado (id=$id).',
          });
        }
        final s7 = b['transporte'] == 's7comm';
        final endpoint = s7
            ? 's7://${b['host']}:102/${b['rack']}/${b['slot']}'
            : 'opc.tcp://${b['host']}:${b['puerto']}';
        plcs.add({
          'plc_id': id,
          'host': b['host'],
          'transporte': b['transporte'],
          'endpoint': endpoint,
          'estado': 'conectando',
        });
        return _json({
          'ok': true,
          'plc_id': id,
          'endpoint': endpoint,
          'transporte': b['transporte'],
          'mensaje': 'PLC $id (${b['transporte']}) añadido; conectando...',
        });
      case ('POST', '/siemens/identificar'):
        return _json({
          'ok': true,
          'modelo': 'CPU 1516-3 PN/DP',
          'familia': 'S7-1500',
          'nombre': 'PLC_1',
          'estado': 'Run',
          'rack': 0,
          'slot': 1,
          'opcua': true,
          's7comm': true,
          'transporte_sugerido': 'opcua',
          'mensaje': 'Es un S7-1500 con servidor OPC UA.',
        });
      case ('POST', '/siemens/importar'):
        return _json({
          'ok': true,
          'bloques': [
            {
              'nombre': 'DB_Datos',
              'clase': 'global',
              'optimizado': false,
              'tamano': 32,
              'db': null,
              'tags': [
                {
                  'nombre': 'Temperatura',
                  'offset': 0,
                  'bit': 0,
                  'tipo': 'REAL',
                  'longitud': 0,
                  'linea': 'Temperatura;DB?;0;REAL',
                },
                {
                  'nombre': 'Motor_1',
                  'offset': 30,
                  'bit': 0,
                  'tipo': 'BOOL',
                  'longitud': 0,
                },
              ],
              'avisos': [],
            },
          ],
          'dbs_plc': {},
          'avisos': [],
        });
      case ('GET', '/db/conexion'):
        return _json(db);
      case ('GET', '/historico'):
        return _json(hist);
      case ('PUT', '/historico/tags'):
        final list = ((body as Map)['tags'] as List).cast<Map>();
        hist['tags'] = [for (final t in list) Map<String, dynamic>.from(t)];
        hist['num_tags'] = list.length;
        return _json({'ok': true, 'num_tags': list.length});
      case ('PUT', '/historico/config'):
        final b = body as Map;
        if (b['modo'] != null) hist['modo'] = b['modo'];
        if (b['intervalo_ms'] != null) hist['intervalo_ms'] = b['intervalo_ms'];
        return _json({'ok': true});
      case ('POST', '/historico/iniciar'):
        final b = body as Map;
        if (db['estado'] != 'conectada') {
          return _json({'detail': 'No hay conexión con la base de datos.'}, 409);
        }
        if ((hist['tags'] as List).isEmpty) {
          return _json({'detail': 'No hay tags que historizar.'}, 400);
        }
        var id = b['id_turnos'] as int?;
        if (id != null && !turnos.any((t) => t['id'] == id)) {
          return _json({'detail': 'Turno no encontrado'}, 404);
        }
        if (id == null) {
          id = turnos.length + 1;
          turnos.add({
            'id': id,
            'id_usuario': b['id_usuario'],
            'turno': b['turno'] ?? '',
            'inicio': '2026-11-03 12:05:07',
            'fin': null,
            'estado': 'abierto',
            'lecturas': 0,
          });
        }
        hist['activo'] = true;
        hist['id_usuario'] = b['id_usuario'];
        hist['id_turnos'] = id;
        return _json({'ok': true, 'id_turnos': id});
      case ('POST', '/historico/detener'):
        hist['activo'] = false;
        if ((body as Map?)?['cerrar_turno'] == true) {
          for (final t in turnos) {
            if (t['id'] == hist['id_turnos']) t['estado'] = 'cerrado';
          }
        }
        return _json({'ok': true});
      case ('GET', '/plc-vr'):
        final q = req.url.queryParameters;
        String norm(String v) => v.replaceFirst('T', ' ');
        var list = readings.where((r) {
          if (q['maquina'] != null && r['maquina'] != q['maquina']) return false;
          if (q['variable'] != null && r['variable'] != q['variable']) {
            return false;
          }
          if (q['id_turnos'] != null && '${r['id_turnos']}' != q['id_turnos']) {
            return false;
          }
          if (q['estado'] != null && r['estado'] != q['estado']) return false;
          final t = r['fecha_hora'] as String;
          if (q['desde'] != null && t.compareTo(norm(q['desde']!)) < 0) {
            return false;
          }
          if (q['hasta'] != null && t.compareTo(norm(q['hasta']!)) > 0) {
            return false;
          }
          return true;
        }).toList();
        list.sort((a, b) => (b['id'] as int).compareTo(a['id'] as int));
        if (q['orden'] == 'asc') list = list.reversed.toList();
        final limite = int.parse(q['limite'] ?? '200');
        final pagina = int.parse(q['pagina'] ?? '1');
        return _json({
          'total': list.length,
          'pagina': pagina,
          'limite': limite,
          'items': list.skip((pagina - 1) * limite).take(limite).toList(),
        });
      case ('GET', '/plc-vr/maquinas'):
        final names = {for (final r in readings) r['maquina']};
        return _json({
          'items': [
            for (final m in names) {'maquina': m},
          ],
        });
      case ('GET', '/plc-vr/variables'):
        final m = req.url.queryParameters['maquina'];
        final seen = <String>{};
        return _json({
          'items': [
            for (final r in readings)
              if ((m == null || r['maquina'] == m) &&
                  seen.add('${r['maquina']}|${r['variable']}'))
                {
                  'maquina': r['maquina'],
                  'variable': r['variable'],
                  'unidad': null,
                  'lecturas': readings
                      .where(
                        (x) =>
                            x['maquina'] == r['maquina'] &&
                            x['variable'] == r['variable'],
                      )
                      .length,
                  'primera': r['fecha_hora'],
                  'ultima': r['fecha_hora'],
                },
          ],
        });
      case ('GET', '/plc-vr/ultimos'):
        final m = req.url.queryParameters['maquina'];
        final last = <String, Map<String, dynamic>>{};
        for (final r in readings) {
          if (m == null || r['maquina'] == m) {
            last['${r['maquina']}|${r['variable']}'] = r;
          }
        }
        return _json({'items': last.values.toList()});
      case ('GET', '/plc-vr/resumen'):
        return _json({
          'lecturas': readings.length,
          'maquinas': {for (final r in readings) r['maquina']}.length,
          'variables': {for (final r in readings) r['variable']}.length,
          'primera': readings.isEmpty ? null : readings.first['fecha_hora'],
          'ultima': readings.isEmpty ? null : readings.last['fecha_hora'],
        });
      case ('POST', '/turnos'):
        final b = Map<String, dynamic>.from(body as Map);
        final id = turnos.isEmpty ? 1 : (turnos.last['id'] as int) + 1;
        final t = {...b, 'id': id, 'usuario': 'admin', 'lecturas': 0};
        turnos.add(t);
        return _json(t);
      case ('POST', '/export/excel'):
        lastExport = Map<String, dynamic>.from(body as Map);
        return http.Response.bytes(
          [0x50, 0x4b, 3, 4],
          200,
          headers: {
            'content-type':
                'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
            'content-disposition':
                'attachment; filename="${(body['nombre_fichero'] as String?)?.isNotEmpty == true ? body['nombre_fichero'] : 'historico_20261103_153458.xlsx'}"',
          },
        );
      case ('GET', '/turnos'):
        return _json({
          'total': turnos.length,
          'pagina': 1,
          'limite': 200,
          'items': turnos.reversed.toList(),
        });
      case ('POST', '/siemens/validar-tags'):
        return _json({'ok': true, 'num_tags': 1});
    }
    if (segs.isNotEmpty && segs[0] == 'turnos' && segs.length >= 2) {
      final t = turnos.where((t) => '${t['id']}' == segs[1]).firstOrNull;
      if (t == null) return _json({'detail': 'Turno no encontrado'}, 404);
      if (segs.length == 2 && req.method == 'DELETE') {
        turnos.remove(t);
        return _json({'ok': true});
      }
      if (segs.length == 2 && req.method == 'PUT') {
        t.addAll(Map<String, dynamic>.from(body as Map));
      }
      if (segs.length == 3 && segs[2] == 'cerrar') t['estado'] = 'cerrado';
      // Igual que la API real: un turno suelto NO trae `lecturas`.
      return _json(Map.of(t)..remove('lecturas'));
    }
    if (segs.length == 2 && segs[0] == 'plcs' && req.method == 'DELETE') {
      plcs.removeWhere((p) => p['plc_id'] == segs[1]);
      tags.removeWhere((t) => t['plc'] == segs[1]);
      return _json({'ok': true});
    }
    if (segs.length == 3 && segs[2] == 'reconectar') {
      return _json({'ok': true});
    }
    return _json({'detail': 'Not Found'}, 404);
  }
}

/// Tag con la forma real de `GET /tags`.
Map<String, dynamic> apiTag(
  String plc,
  String tag,
  Object? value,
  String type,
) => {
  'plc': plc,
  'tag': tag,
  'name': tag.split('.').last,
  'db': tag.split('.').first,
  'node_id': 'ns=3;s="${tag.replaceAll('.', '"."')}"',
  'type': type,
  'value': value,
  'timestamp': '2026-10-21T19:14:31.303637+00:00',
  'source_ts': '2026-10-21T19:14:31.303637+00:00',
  'delta_ms': 993.4,
};

/// Los dos S7-1500 reales (respuesta de GET /plcs del 21/10/2026):
/// 192.168.0.1 conectado con 4 tags y 192.168.0.3 desconectado.
FakePlcServer demoServer() => FakePlcServer(
  plcs: [
    {
      'plc_id': '192.168.0.1',
      'endpoint': 'opc.tcp://192.168.0.1:4840',
      'host': '192.168.0.1',
      'port': 4840,
      'nombre': '',
      'origen': 'manual',
      'transporte': 'opcua',
      'rack': 0,
      'slot': 1,
      's7_tags': '',
      'usuario': '',
      'plc': '192.168.0.1',
      'conectado': true,
      'estado_conexion': 'conectado',
      'conectado_desde': '2026-10-21T19:14:47.404541+00:00',
      'num_tags': 4,
      'modo_lectura': 'subscription',
      'modelo': 'CPU 1516-3 PN/DP',
      'ultimo_error': '',
      'reconexiones': 0,
      'mensajes_emitidos': 94894,
      'sampling_interval_ms': 1000,
      'publishing_interval_ms': 500,
    },
    {
      'plc_id': '192.168.0.3',
      'endpoint': 'opc.tcp://192.168.0.3:4840',
      'host': '192.168.0.3',
      'port': 4840,
      'nombre': '',
      'origen': 'manual',
      'transporte': 'opcua',
      'rack': 0,
      'slot': 1,
      's7_tags': '',
      'usuario': '',
      'plc': '192.168.0.3',
      'conectado': false,
      'estado_conexion': 'desconectado',
      'conectado_desde': null,
      'num_tags': 1,
      'modo_lectura': 'subscription',
      'modelo': 'CPU 1511T-1 PN',
      'ultimo_error': 'Sin respuesta del servidor OPC UA',
      'reconexiones': 3,
      'mensajes_emitidos': 1,
      'sampling_interval_ms': 1000,
      'publishing_interval_ms': 500,
    },
  ],
  tags: [
    apiTag('192.168.0.1', 'DB_OPCUA_Test.Data.Real32.0.Value', 22.5, 'Float'),
    apiTag('192.168.0.1', 'DB_OPCUA_Test.Data.Real32.0.Period', 500, 'TIME'),
    apiTag('192.168.0.1', 'DB_OPCUA_Test.Data.InitDone', true, 'Boolean'),
    apiTag('192.168.0.1', 'DB_OPCUA_Test.var_plc2', 1200, 'Int16'),
  ],
);

/// Servidor con [n] lecturas de hoy en Plc_VR: PLC_1, dos variables
/// alternadas (Real32.0.Value / Real32.1.Value), una cada 10 s hacia atrás.
FakePlcServer dbServer([int n = 60]) {
  final s = FakePlcServer();
  s.turnos.add({
    'id': 1,
    'id_usuario': 1,
    'usuario': 'admin',
    'turno': 'Turno 1',
    'inicio': '2026-11-03 12:05:07',
    'estado': 'cerrado',
    'lecturas': n,
  });
  String two(int v) => v.toString().padLeft(2, '0');
  final now = DateTime.now();
  final base = DateTime(now.year, now.month, now.day, now.hour, now.minute);
  for (var i = 1; i <= n; i++) {
    final t = base.subtract(Duration(seconds: 10 * (n - i)));
    final v = i.isOdd ? 'Data.Real32.0.Value' : 'Data.Real32.1.Value';
    s.readings.add({
      'id': i,
      'id_usuario': 1,
      'id_turnos': 1,
      'maquina': 'PLC_1',
      'variable': v,
      'valor': -4.0 + i / 2,
      'unidad': null,
      'fecha_hora':
          '${t.year}-${two(t.month)}-${two(t.day)} ${two(t.hour)}:${two(t.minute)}:${two(t.second)}',
      'estado': 'ok',
      'id_vr_maquina': i,
      'tag_plc': 'DB_OPCUA_Test.$v',
      'tipo': 'Float',
      'registro': '192.168.0.1',
    });
  }
  return s;
}

/// Controlador listo para los tests (API y WebSocket simulados).
({PlcController ctrl, FakePlcServer server, FakePlcSocket socket}) testPlc([
  FakePlcServer? server,
]) {
  final s = server ?? FakePlcServer();
  final socket = FakePlcSocket();
  final ctrl = PlcController(
    api: PlcApi(baseUrl: 'http://api.test:8000', client: s.client),
    socket: socket,
    flushInterval: const Duration(milliseconds: 50),
  );
  return (ctrl: ctrl, server: s, socket: socket);
}
