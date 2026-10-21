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

  /// true = el servidor no responde (error de red).
  bool down = false;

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
      case ('POST', '/siemens/validar-tags'):
        return _json({'ok': true, 'num_tags': 1});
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
