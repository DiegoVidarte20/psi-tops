import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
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

  /// Variables del modelo de planta que devuelve `GET /planta/historizar`
  /// (plc_id, tag, maquina, variable, unidad).
  final List<Map<String, dynamic>> plantaTags = [];

  /// PLC lógicos del modelo de planta (`GET /planta/plcs`). Por defecto, el
  /// S7-300 de las rompedoras 3A y 3B: por PROFIBUS, sin dar de alta.
  final List<Map<String, dynamic>> plantaPlcs = [
    {
      'nombre': 'R3A-PLC',
      'modelo': 'S7-300',
      'protocolo': 'S7 / PROFIBUS',
      'red': 'Subnet: PROFIBUS_1 · Address: 10',
      'host': '',
      'plc_id': '',
      'dado_de_alta': false,
      'conectado': false,
      'maquinas': ['R3A', 'R3B'],
    },
  ];

  /// true = el histórico tiene lecturas de las máquinas con PLC (respuestas
  /// con la forma de docs/ejemplos del backend 1.6). false = base vacía:
  /// todo llega null con su motivo, como hace el backend.
  bool conHistorico = false;

  static const _sinPlc = {
    'R1C', 'R4B', 'R5A', 'R5B', 'R6B', 'I4B', 'I5A', 'I5B', 'I6A', //
  };

  /// Hora local sin zona, como la devuelve el histórico.
  static String _iso(DateTime t) {
    String two(int v) => v.toString().padLeft(2, '0');
    return '${t.year}-${two(t.month)}-${two(t.day)}T'
        '${two(t.hour)}:${two(t.minute)}:${two(t.second)}';
  }

  static List<String> _lista(String? v) => [
    for (final x in (v ?? '').split(','))
      if (x.trim().isNotEmpty) x.trim(),
  ];

  bool _conLecturas(String maquina) =>
      conHistorico && !_sinPlc.contains(maquina);

  /// Variables del modelo: integrados y rompedoras no tienen las mismas.
  static bool _tiene(String maquina, String variable) => switch (variable) {
    'estado_maquina' || 'horometro' => true,
    'vel_maquina' => maquina.startsWith('R'),
    'vel_salida' || 'vel_alimentacion' || 'metros' => maquina.startsWith('I'),
    _ => false,
  };

  /// `GET /historico/serie`: 24 puntos por serie (o 3 cambios de estado).
  Map<String, dynamic> _serie(Map<String, String> q) {
    final desde = DateTime.parse(q['desde']!);
    final hasta = q['hasta'] == null
        ? DateTime.now()
        : DateTime.parse(q['hasta']!);
    final cambios = q['agregacion'] == 'cambios';
    final total = hasta.difference(desde).inSeconds;
    final paso = math.max(1, total ~/ 24);
    final series = <Map<String, dynamic>>[];
    for (final m in _lista(q['maquina'])) {
      for (final v in _lista(q['variable'])) {
        final hay = _conLecturas(m) && _tiene(m, v);
        final puntos = <Map<String, dynamic>>[];
        if (hay && cambios) {
          puntos.add({
            't': _iso(desde),
            'valor': 1.0,
            'inicial': true,
            'vigente_desde': _iso(desde.subtract(const Duration(minutes: 1))),
          });
          if (total > 3600) {
            final mitad = desde.add(Duration(seconds: total ~/ 2));
            puntos.add({'t': _iso(mitad), 'valor': 0.0});
            puntos.add({
              't': _iso(mitad.add(const Duration(minutes: 20))),
              'valor': 1.0,
            });
          }
        } else if (hay) {
          for (var i = 0; i < 24; i++) {
            final valor = 11.0 + i % 3;
            puntos.add({
              't': _iso(desde.add(Duration(seconds: paso * i))),
              'valor': valor,
              'min': valor - 0.5,
              'max': valor + 0.5,
              'n': 60,
            });
          }
        }
        series.add({
          'maquina': m,
          'maquina_datos': m,
          'variable': v,
          'unidad': v.startsWith('vel_') ? 'm/min' : '',
          'total': !hay ? 0 : (cambios ? 721 : 1440),
          'puntos': puntos,
          'motivo': puntos.isEmpty
              ? 'sin lecturas de esa variable en el rango'
              : null,
        });
      }
    }
    return {
      'desde': _iso(desde),
      'hasta': _iso(hasta),
      'agregacion': q['agregacion'] ?? 'promedio',
      'intervalo_s': cambios ? null : paso,
      'series': series,
    };
  }

  /// Una máquina de `GET /historico/resumen`.
  Map<String, dynamic> _resumenMaquina(String m, DateTime desde) {
    final integrado = m.startsWith('I');
    final variable = integrado ? 'vel_salida' : 'vel_maquina';
    if (!_conLecturas(m)) {
      const motivo = 'sin lecturas de estado_maquina en el rango';
      return {
        'maquina': m,
        'maquina_datos': m,
        'lecturas': 0,
        'velocidad': {
          'variable': variable,
          'unidad': 'm/min',
          'promedio': null,
          'max': null,
          'min_en_marcha': null,
          'promedio_en_marcha': null,
        },
        'horas': {'en_marcha': null, 'detenida': null, 'sin_datos': 24.0},
        'disponibilidad_pct': null,
        'paradas': {
          'cantidad': null,
          'mas_larga_s': null,
          'mas_larga_inicio': null,
        },
        'produccion_m': null,
        'motivo': motivo,
        'motivos': {'horas': motivo, 'paradas': motivo},
      };
    }
    const sinContador =
        'la máquina no tiene contadores de producción en el modelo';
    return {
      'maquina': m,
      'maquina_datos': m,
      'lecturas': 19866,
      'velocidad': {
        'variable': variable,
        'unidad': 'm/min',
        'promedio': 11.402,
        'max': 13.0,
        'min_en_marcha': 11.0,
        'promedio_en_marcha': 11.997,
      },
      'horas': {'en_marcha': 22.33, 'detenida': 1.17, 'sin_datos': 0.5},
      'disponibilidad_pct': 95.04,
      'paradas': {
        'cantidad': 3,
        'mas_larga_s': 2700,
        'mas_larga_inicio': _iso(
          desde.add(const Duration(hours: 18, minutes: 30)),
        ),
      },
      'produccion_m': integrado ? 16044.0 : null,
      'motivo': integrado ? null : sinContador,
      'motivos': integrado
          ? <String, dynamic>{}
          : {'produccion_m': sinContador},
    };
  }

  /// `GET /historico/produccion-diaria`: un elemento por día y máquina, o
  /// uno solo con el motivo si la máquina no tiene contadores.
  List<Map<String, dynamic>> _produccionDiaria(Map<String, String> q) {
    final desde = DateTime.parse(q['desde']!);
    final hasta = q['hasta'] == null
        ? DateTime.now()
        : DateTime.parse(q['hasta']!);
    final out = <Map<String, dynamic>>[];
    for (final m in _lista(q['maquina'])) {
      if (!m.startsWith('I') || !_conLecturas(m)) {
        out.add({
          'fecha': null,
          'maquina': m,
          'produccion_m': null,
          'motivo': m.startsWith('I')
              ? 'sin lecturas de los contadores de producción en el rango'
              : 'la máquina no tiene contadores de producción en el modelo',
        });
        continue;
      }
      for (
        var d = DateTime(desde.year, desde.month, desde.day);
        d.isBefore(hasta);
        d = DateTime(d.year, d.month, d.day + 1)
      ) {
        out.add({
          'fecha': _iso(d).substring(0, 10),
          'maquina': m,
          'produccion_m': 16044.0,
          'motivo': null,
        });
      }
    }
    return out;
  }

  /// Horas [en marcha, detenida] de los turnos 1, 2 y 3.
  static const _horasPorTurno = [
    [7.58, 0.42],
    [7.25, 0.75],
    [7.5, 0.5],
  ];

  /// `GET /historico/horas-turno`.
  List<Map<String, dynamic>> _horasTurno(Map<String, String> q) => [
    for (final m in _lista(q['maquina']))
      if (_conLecturas(m)) ...[
        for (var i = 0; i < _horasPorTurno.length; i++)
          {
            'maquina': m,
            'turno': i + 1,
            'en_marcha_h': _horasPorTurno[i][0],
            'detenida_h': _horasPorTurno[i][1],
            'motivo': null,
          },
      ] else
        {
          'maquina': m,
          'turno': null,
          'en_marcha_h': null,
          'detenida_h': null,
          'motivo': 'sin lecturas de estado_maquina en el rango',
        },
  ];

  /// `GET /historico/paradas`: dos paradas por máquina con lecturas.
  List<Map<String, dynamic>> _paradas(Map<String, String> q) {
    final desde = DateTime.parse(q['desde']!);
    Map<String, dynamic> parada(String m, Duration tras, int s, int turno) {
      final inicio = desde.add(tras);
      return {
        'maquina': m,
        'inicio': _iso(inicio),
        'fin': _iso(inicio.add(Duration(seconds: s))),
        'duracion_s': s,
        'turno': turno,
        'en_curso': false,
        'motivo': null,
      };
    }

    return [
      for (final m in _lista(q['maquina']))
        if (_conLecturas(m)) ...[
          parada(m, const Duration(hours: 9), 1200, 1),
          parada(m, const Duration(hours: 18, minutes: 30), 2700, 2),
        ] else
          {
            'maquina': m,
            'inicio': null,
            'fin': null,
            'duracion_s': null,
            'turno': null,
            'en_curso': null,
            'motivo': 'sin lecturas de estado_maquina en el rango',
          },
    ];
  }

  /// Tabla Usuarios (forma de `GET /usuarios`, sin contraseña).
  final List<Map<String, dynamic>> usuarios = [
    {
      'id': 1,
      'nombre': 'Admin Planta',
      'correo': 'admin@planta.test',
      'rol': 'admin',
      'fecha_creacion': '2026-10-16 08:00:00',
      'ultimo_acceso': '2026-11-03 09:41:00',
      'estado': true,
    },
  ];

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
      case ('GET', '/planta/estado'):
        return _json(plantaEstado());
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
        final endpoint = b['transporte'] == 'ethernetip'
            ? 'enip://${b['host']}:44818'
            : s7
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
      case ('POST', '/ethernetip/identificar'):
        return _json({
          'ok': true,
          'host': (body as Map)['host'],
          'puerto': 44818,
          'producto': 'Anybus X-gateway',
          'fabricante_id': 90,
          'revision': '1.5',
          'serie': 'A0123456',
        });
      case ('POST', '/ethernetip/leer-assembly'):
        return _json({
          'ok': true,
          'instancia': (body as Map)['instancia'],
          'bytes': 8,
          'hex': '00 01 01 63 04 B0 00 2A',
          'por_byte': [0, 1, 1, 99, 4, 176, 0, 42],
          'uint16': [1, 355, 1200, 42],
          'int16': [1, 355, 1200, 42],
          'orden_bytes': 'big',
        });
      case ('POST', '/ethernetip/validar-tags'):
        final lineas = _lista(
          ((body as Map)['enip_tags'] as String).replaceAll('\n', ','),
        );
        if (lineas.any((l) => l.split(';').length < 4)) {
          return _json({
            'detail': 'Línea 1: se esperaba nombre;IN|OUT;offset;TIPO[;factor].',
          }, 400);
        }
        return _json({
          'ok': true,
          'tags': lineas.length,
          'bytes_necesarios': {'entrada': lineas.length * 2, 'salida': 0},
          'avisos': <String>[],
        });
      case ('GET', '/planta/plcs'):
        return _json({'items': plantaPlcs});
      case ('POST', '/planta/plcs/alta'):
        final solo = ((body as Map)['solo'] as List).cast<String>();
        final items = <Map<String, dynamic>>[];
        for (final p in plantaPlcs.where((p) => solo.contains(p['nombre']))) {
          if ((p['enip_tags'] ?? '') == '') {
            items.add({
              'plc': p['nombre'],
              'ok': false,
              'mensaje': 'sin lista de tags EtherNet/IP',
            });
            continue;
          }
          p['dado_de_alta'] = true;
          p['plc_id'] = p['host'];
          plcs.add({
            'plc_id': p['host'],
            'host': p['host'],
            'nombre': p['nombre'],
            'transporte': p['transporte'],
            'endpoint': 'enip://${p['host']}:44818',
            'enip_tags': p['enip_tags'],
            'enip': p['enip'],
            'estado_conexion': 'conectando',
          });
          items.add({
            'plc': p['nombre'],
            'ok': true,
            'mensaje': 'PLC ${p['host']} (ethernetip) añadido; conectando...',
            'plc_id': p['host'],
          });
        }
        return _json({'items': items});
      case ('GET', '/db/conexion'):
        return _json(db);
      case ('GET', '/historico'):
        return _json(hist);
      case ('PUT', '/historico/tags'):
        final list = ((body as Map)['tags'] as List).cast<Map>();
        hist['tags'] = [for (final t in list) Map<String, dynamic>.from(t)];
        hist['num_tags'] = list.length;
        return _json({'ok': true, 'num_tags': list.length});
      case ('GET', '/planta/historizar'):
        // Solo lectura: no toca la lista del historizador.
        return _json({
          'configurados': 0,
          'generados': plantaTags.length,
          'tags': plantaTags,
        });
      case ('GET', '/historico/serie'):
        return _json(_serie(req.url.queryParameters));
      case ('GET', '/historico/resumen'):
        final q = req.url.queryParameters;
        return _json({
          'desde': q['desde'],
          'hasta': q['hasta'],
          'hueco_s': 180,
          'maquinas': [
            for (final m in _lista(q['maquina']))
              _resumenMaquina(m, DateTime.parse(q['desde']!)),
          ],
        });
      case ('GET', '/historico/produccion-diaria'):
        return _json(_produccionDiaria(req.url.queryParameters));
      case ('GET', '/historico/horas-turno'):
        return _json(_horasTurno(req.url.queryParameters));
      case ('GET', '/historico/paradas'):
        return _json(_paradas(req.url.queryParameters));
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
      case ('GET', '/usuarios'):
        return _json({
          'total': usuarios.length,
          'pagina': 1,
          'limite': 200,
          'items': usuarios,
        });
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
    if (req.method == 'GET' &&
        segs.length == 3 &&
        segs[0] == 'planta' &&
        segs[1] == 'estado') {
      final m = plantaMaquina(segs[2]);
      if (m == null) {
        return _json({
          'detail': "No existe la máquina '${segs[2]}' en el modelo de planta.",
        }, 404);
      }
      return _json({
        'type': 'planta',
        'parametros': {'estado_marcha_valor': 1},
        'maquina': m,
      });
    }
    if (req.method == 'PUT' &&
        segs.length == 3 &&
        segs[0] == 'planta' &&
        segs[1] == 'plcs') {
      final p = plantaPlcs.where((p) => p['nombre'] == segs[2]).firstOrNull;
      if (p == null) {
        return _json({'detail': "No existe el PLC lógico '${segs[2]}'."}, 404);
      }
      p.addAll(Map<String, dynamic>.from(body as Map));
      return _json(p);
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

/// `GET /planta/estado?detalle=false` con la forma del backend 1.5: las 25
/// máquinas en 6 líneas; EN MARCHA las que tienen PLC y SIN ORIGEN las nueve
/// que no lo tienen.
Map<String, dynamic> plantaEstado() {
  const sinPlc = {'R1C', 'R4B', 'R5A', 'R5B', 'R6B', 'I4B', 'I5A', 'I5B', 'I6A'};
  const porLinea = {
    1: ['R1A', 'R1B', 'R1C', 'I1A', 'I1B'],
    2: ['R2A', 'R2B', 'I2A', 'I2B'],
    3: ['R3A', 'R3B', 'I3A', 'I3B'],
    4: ['R4A', 'R4B', 'I4A', 'I4B'],
    5: ['R5A', 'R5B', 'I5A', 'I5B'],
    6: ['R6A', 'R6B', 'I6A', 'I6B'],
  };

  Map<String, dynamic> maquina(String codigo, int linea, int orden) {
    final integrado = codigo.startsWith('I');
    final conPlc = !sinPlc.contains(codigo);
    final tipo = integrado ? 'Integrado' : 'Rompedora';
    final nombre = '$tipo ${codigo.substring(1)}';
    final estado = conPlc ? 'EN MARCHA' : 'SIN ORIGEN';

    Map<String, dynamic> campo(
      String cod,
      String nom,
      String rol,
      String unidad,
      num valor,
    ) => {
      'codigo': cod,
      'nombre': nom,
      'tipo': conPlc ? 'tag' : 'no_necesario',
      'rol': conPlc ? rol : '',
      'unidad': unidad,
      'valor': conPlc ? valor : null,
      'texto': conPlc ? '$valor $unidad' : '—',
      'calidad': conPlc ? 'ok' : 'no_necesario',
      'motivo': '',
    };

    final tarjeta = <Map<String, dynamic>>[
      {
        'codigo': 'estado',
        'nombre': 'Estado de máquina',
        'tipo': 'estado',
        'rol': 'estado',
        'unidad': '',
        'valor': estado,
        'texto': estado,
        'calidad': conPlc ? 'ok' : 'sin_origen',
        'motivo': '',
      },
      if (integrado) ...[
        campo('vel_salida', 'Vel. salida', 'velocidad_principal', 'm/min', 12.5),
        campo(
          'vel_alimentacion',
          'Vel. alimentación',
          'velocidad_alimentacion',
          'm/min',
          10.0,
        ),
        campo(
          'produccion_del_turno_activo',
          'Producción del turno activo',
          'produccion_turno',
          'm',
          200,
        ),
      ] else
        campo('vel_maquina', 'Vel. máquina', 'velocidad_principal', 'm/min', 140.0),
      campo('horometro', 'Horómetro', 'horometro', 'h', 21304.5),
    ];

    return {
      'codigo': codigo,
      'nombre': nombre,
      'familia': integrado ? 'Integrados' : 'Rompedoras',
      'linea': '$linea',
      'orden': orden,
      'plc': conPlc ? '$codigo-PLC' : '',
      'plc_id': conPlc ? '172.16.50.${10 + orden}' : '',
      'maquina_fuente': '',
      'estado': estado,
      'estado_desde': '2026-11-20T06:12:03',
      'motivo': conPlc ? '' : 'máquina sin PLC asignado',
      'turno_activo': conPlc ? 1 : null,
      'comunicacion': {
        'conectado': conPlc,
        'valida': conPlc,
        'sin_actividad_s': conPlc ? 0.4 : null,
        'motivo': '',
      },
      'resumen': {
        'estado': {
          'valor': estado,
          'texto': estado,
          'unidad': '',
          'calidad': 'ok',
        },
        if (conPlc)
          'horometro': {
            'valor': 21304.5,
            'texto': '21304.50 h',
            'unidad': 'h',
            'calidad': 'ok',
          },
      },
      'tarjeta': tarjeta,
    };
  }

  var orden = 0;
  final lineas = <Map<String, dynamic>>[];
  for (final e in porLinea.entries) {
    final rompedoras = e.value.where((c) => c.startsWith('R')).length;
    final integrados = e.value.length - rompedoras;
    lineas.add({
      'codigo': '${e.key}',
      'nombre': 'Línea ${e.key}',
      'orden': e.key,
      'cabecera': {
        'texto': '$rompedoras rompedoras · $integrados integrados',
        'produccion_turno': {'valor': 400, 'cobertura': '2/2'},
      },
      'maquinas': [for (final c in e.value) maquina(c, e.key, ++orden)],
    });
  }

  return {
    'type': 'planta',
    'timestamp': '2026-11-20T10:00:00-05:00',
    'nombre': 'PSI TOPS',
    'turno_planta': {
      'activo': 1,
      'flags': {'T1': true, 'T2': false, 'T3': false},
      'fuente': 'I1A-PLC',
    },
    'contadores': {
      'maquinas': 25,
      'con_origen': 16,
      'en_marcha': 16,
      'detenidas': 0,
      'sin_comunicacion': 0,
      'sin_origen': 9,
    },
    'indicadores': [
      {
        'codigo': 'produccion_turno_planta',
        'unidad': 'm',
        'valor': 1600,
        'texto': '1600 m',
        'calidad': 'ok',
        'cobertura': '8/8',
      },
      {
        'codigo': 'horas_planta',
        'unidad': 'h',
        'valor': {'en_marcha': 46.2, 'detenida': 3.8},
        'texto': '46.20 h / 3.80 h',
        'calidad': 'ok',
      },
    ],
    'lineas': lineas,
  };
}

/// `maquina` de `GET /planta/estado/{codigo}`: la de [plantaEstado] más los
/// widgets de su pantalla de detalle (`grupos`). null si el código no existe.
Map<String, dynamic>? plantaMaquina(String codigo) {
  for (final l in plantaEstado()['lineas'] as List) {
    for (final m in (l as Map)['maquinas'] as List) {
      if ((m as Map)['codigo'] == codigo) {
        // Turno activo con su inicio y fin (backend 1.6): hoy, de 00:00 a
        // 23:59, para que el rango "Turno" siempre tenga inicio.
        String two(int v) => v.toString().padLeft(2, '0');
        final n = DateTime.now();
        final hoy = '${n.year}-${two(n.month)}-${two(n.day)}';
        return {
          ...Map<String, dynamic>.from(m),
          if (m['plc'] != '')
            'turno': {
              'activo': 1,
              'inicio': '${hoy}T00:00:00',
              'fin': '${hoy}T23:59:00',
            },
          'grupos': _gruposDetalle(m),
        };
      }
    }
  }
  return null;
}

/// Widgets del detalle con la forma (y los nombres) del modelo real: los
/// integrados y las rompedoras nombran distinto sus campos.
List<Map<String, dynamic>> _gruposDetalle(Map m) {
  final codigo = m['codigo'] as String;
  final integrado = codigo.startsWith('I');
  final conPlc = m['plc'] != '';
  final plc = '$codigo-PLC';

  Map<String, dynamic> campo(
    String nombre, {
    String tipo = 'tag',
    String rol = '',
    String variable = '',
    String unidad = '',
    Object? valor,
    String? texto,
    String? tag,
    String? calculo,
    bool necesario = true,
  }) {
    final ok = conPlc && necesario;
    return {
      'codigo': nombre.toLowerCase().replaceAll(RegExp('[^a-z0-9]+'), '_'),
      'nombre': nombre,
      'tipo': ok ? tipo : 'no_necesario',
      'rol': ok ? rol : '',
      'variable': ok ? variable : '',
      'unidad': unidad,
      'valor': ok ? valor : null,
      'texto': ok ? (texto ?? (valor == null ? '—' : '$valor $unidad')) : '—',
      'calidad': ok ? 'ok' : 'no_necesario',
      'motivo': '',
      'calculo': ?calculo,
      if (ok && tag != null) 'fuente': {'plc': plc, 'tag': tag},
    };
  }

  Map<String, dynamic> grupo(
    String cod,
    String nombre,
    List<Map<String, dynamic>> campos,
  ) => {'codigo': cod, 'nombre': nombre, 'campos': campos};

  final estado = {
    'codigo': 'estado',
    'nombre': 'Estado de máquina (EN MARCHA / DETENIDA / SIN COMUNICACIÓN)',
    'tipo': 'estado',
    'rol': 'estado',
    'variable': conPlc ? 'estado_maquina' : '',
    'unidad': '',
    'valor': m['estado'],
    'texto': m['estado'],
    'calidad': conPlc ? 'ok' : 'sin_origen',
    'motivo': '',
    if (conPlc) 'fuente': {'plc': plc, 'tag': 'DB_DATA.ESTADO_MAQUINA'},
  };

  if (integrado) {
    const vel = '"Bloque de datos_1".PV_VEL_HSC2';
    return [
      grupo('D02', 'Estado de máquina', [estado]),
      grupo('D07', 'Velocidad de salida', [
        campo(
          'RECUADRO 1 · Velocidad de salida · Valor actual',
          rol: 'velocidad_principal',
          variable: 'vel_salida',
          unidad: 'm/min',
          valor: 12.5,
          tag: vel,
        ),
        campo(
          'RECUADRO 1 · Subtexto: promedio del turno',
          tipo: 'calculado',
          unidad: 'm/min',
          valor: 11.8,
          calculo: 'promedio_turno',
        ),
      ]),
      grupo('D08', 'Velocidad de alimentación', [
        campo(
          'RECUADRO 2 · Velocidad de alimentación · Valor actual',
          rol: 'velocidad_alimentacion',
          variable: 'vel_alimentacion',
          unidad: 'm/min',
          valor: 10.0,
          tag: 'TAG_29',
        ),
      ]),
      grupo('D11', 'HORÓMETRO', [
        campo(
          'RECUADRO 5: HORÓMETRO',
          rol: 'horometro',
          variable: 'horometro',
          unidad: 'h',
          valor: 21304.5,
          tag: 'TOT_HORAS.HOROMETRO_ON',
        ),
      ]),
      grupo('D12', 'Gráfico "Estado de máquina · encendido / apagado"', [
        estado,
      ]),
      grupo('D14', 'Tabla de turnos · T1 · Hora de inicio', [
        campo('Tabla de turnos · T1 · Hora de inicio', texto: '06:00'),
        campo('Tabla de turnos · T1 · Hora de fin', texto: '14:00'),
        campo('Tabla de turnos · T1 · Indicador EN CURSO', valor: true),
        campo('Tabla de turnos · T1 · Horas EN MARCHA', unidad: 'h', valor: 3.6),
        campo('Tabla de turnos · T1 · Horas DETENIDA', unidad: 'h', valor: 0.2),
        campo('Tabla de turnos · T1 · Producción', unidad: 'm', valor: 200),
        campo('Tabla de turnos · T2 · Hora de inicio', texto: '14:00'),
        campo('Tabla de turnos · T2 · Hora de fin', texto: '22:00'),
        campo('Tabla de turnos · T2 · Indicador EN CURSO', valor: false),
        campo('Tabla de turnos · T2 · Horas EN MARCHA', unidad: 'h', valor: 7.4),
        campo('Tabla de turnos · T2 · Horas DETENIDA', unidad: 'h', valor: 0.6),
        campo('Tabla de turnos · T2 · Producción', unidad: 'm', valor: 410),
        campo(
          'Tabla de turnos · TOTAL · Horas EN MARCHA',
          unidad: 'h',
          valor: 11.0,
        ),
        campo(
          'Tabla de turnos · TOTAL · Horas DETENIDA',
          unidad: 'h',
          valor: 0.8,
        ),
        campo('Tabla de turnos · TOTAL · Producción', unidad: 'm', valor: 610),
      ]),
      grupo('D16', 'Barra TIEMPO EN MARCHA DEL TURNO', [
        campo(
          'Barra TIEMPO EN MARCHA DEL TURNO',
          tipo: 'turno',
          rol: 'disponibilidad_turno',
          unidad: '%',
          valor: 91.5,
        ),
      ]),
      grupo('D18', 'Velocidad de salida', [
        campo(
          'Variables monitoreadas: Velocidad de salida',
          rol: 'velocidad_principal',
          variable: 'vel_salida',
          unidad: 'm/min',
          valor: 12.5,
          tag: vel,
        ),
      ]),
    ];
  }

  const vel = '"Bloque de datos_100".VELOCIDAD_1';
  return [
    grupo('D02', 'Estado de máquina', [estado]),
    grupo('D07', 'VELOCIDAD DE MÁQUINA', [
      campo(
        'RECUADRO 1 · VELOCIDAD DE MÁQUINA · Valor actual',
        rol: 'velocidad_principal',
        variable: 'vel_maquina',
        unidad: 'm/min',
        valor: 140.0,
        tag: vel,
      ),
    ]),
    grupo('D09', 'ESTIRAMIENTO', [
      campo(
        'RECUADRO 3 · ESTIRAMIENTO · Valor actual',
        unidad: 'adimensional',
        necesario: false,
      ),
    ]),
    grupo('D14', 'Turnos de hoy · Fecha', [
      campo('Turnos de hoy · Fecha', tipo: 'interfaz'),
      campo(
        'Turnos de hoy · Turno 1 · Horario',
        tipo: 'rango_horario',
        texto: '06:00 – 14:00',
      ),
      campo('Turnos de hoy · Turno 1 · indicador «en curso»', valor: true),
      campo('Turnos de hoy · Turno 1 · TRABAJO', unidad: 'h', valor: 3.6),
      campo('Turnos de hoy · Turno 1 · PAUSA', unidad: 'h', valor: 0.2),
      campo('Turnos de hoy · Turno 1 · PRODUCCIÓN', unidad: 'm', necesario: false),
    ]),
    grupo('D18', 'Velocidad de máquina', [
      campo(
        'Variables monitoreadas · fila «Velocidad de máquina»',
        rol: 'velocidad_principal',
        variable: 'vel_maquina',
        unidad: 'm/min',
        valor: 140.0,
        tag: vel,
      ),
    ]),
  ];
}
