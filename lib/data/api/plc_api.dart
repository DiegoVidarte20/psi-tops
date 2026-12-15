import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'package:http/http.dart' as http;
import '../../core/config/api_config.dart';
import '../models/history_models.dart';
import '../models/plant_models.dart';
import '../models/plc_api_models.dart';
import 'api_exception.dart';

/// Cliente REST de la API de PLC Siemens (FastAPI).
/// Ver `ApiConfig` para la URL; el WebSocket va aparte en `PlcSocket`.
class PlcApi {
  PlcApi({
    String? baseUrl,
    http.Client? client,
    this.apiKey = ApiConfig.apiKey,
    this.user = ApiConfig.user,
    this.timeout = const Duration(seconds: 15),
  }) : baseUrl = (baseUrl ?? ApiConfig.baseUrl).replaceAll(RegExp(r'/+$'), ''),
       _client = client ?? http.Client();

  final String baseUrl;
  final String apiKey;
  final String user;
  final Duration timeout;
  final http.Client _client;

  Uri get wsUri => ApiConfig.wsUri(baseUrl, apiKey: apiKey);

  void close() => _client.close();

  // ------------------------------------------------------------- Sistema

  Future<Map<String, dynamic>> health() async =>
      _asMap(await _send('GET', ['health']));

  Future<Map<String, dynamic>> sistema() async =>
      _asMap(await _send('GET', ['sistema']));

  // ---------------------------------------------------------------- PLCs

  Future<List<PlcInfo>> listPlcs() async =>
      PlcInfo.listFrom(await _send('GET', ['plcs']));

  /// `POST /plcs`. Si la API responde `ok: false` (p. ej. duplicado) lanza
  /// [ApiException] con su mensaje.
  Future<AddPlcResult> addPlc(PlcRequest req) async {
    final r = AddPlcResult.fromJson(
      _asMap(await _send('POST', ['plcs'], body: req.toCreateJson())),
    );
    if (!r.ok) {
      throw ApiException(r.message ?? 'La API rechazó el PLC', statusCode: 409);
    }
    return r;
  }

  Future<Map<String, dynamic>> updatePlc(String id, PlcRequest req) async =>
      _okOrThrow(await _send('PUT', ['plcs', id], body: req.toUpdateJson()));

  Future<Map<String, dynamic>> deletePlc(String id) async =>
      _okOrThrow(await _send('DELETE', ['plcs', id]));

  Future<Map<String, dynamic>> reconnect(String id) async =>
      _okOrThrow(await _send('POST', ['plcs', id, 'reconectar']));

  /// Escanea la subred en el 4840 (puede tardar).
  Future<Map<String, dynamic>> discover() async => _okOrThrow(
    await _send('POST', ['discover'], timeout: const Duration(seconds: 90)),
  );

  // ---------------------------------------------------------------- Tags

  Future<List<LiveTag>> tags({String? plc}) async => LiveTag.listFrom(
    await _send('GET', ['tags'], query: {'plc': ?plc}),
    plcId: plc,
  );

  /// Árbol por Data Block (forma cruda: aún no se usa en la UI).
  Future<Map<String, dynamic>> browse({String? plc}) async =>
      _asMap(await _send('GET', ['browse'], query: {'plc': ?plc}));

  // -------------------------------------------------------------- Planta

  /// `GET /planta/estado?detalle=false`: la planta ordenada (líneas →
  /// máquinas) con el estado de cada máquina y los campos de su tarjeta ya
  /// resueltos por el backend (turno activo, conversiones, calidad).
  Future<PlantState> plantState() async => PlantState.fromJson(
    _asMap(
      await _send('GET', ['planta', 'estado'], query: {'detalle': 'false'}),
    ),
  );

  /// `GET /planta/estado/{maquina}`: una máquina con todos los widgets de su
  /// pantalla de detalle. 404 si el código no está en el modelo de planta.
  Future<PlantMachineDetail> plantMachine(String code) async =>
      PlantMachineDetail.fromJson(
        _asMap(await _send('GET', ['planta', 'estado', code])),
      );

  // ------------------------------------------------------------- Siemens

  Future<IdentifyResult> identify(
    String host, {
    int rack = 0,
    int? slot,
    int timeoutMs = 2500,
  }) async => IdentifyResult.fromJson(
    _asMap(
      await _send(
        'POST',
        ['siemens', 'identificar'],
        body: {
          'host': host.trim(),
          'rack': rack,
          'slot': ?slot,
          'timeout_ms': timeoutMs,
        },
        timeout: const Duration(seconds: 40),
      ),
    ),
  );

  Future<Map<String, dynamic>> probeDbs(
    String host, {
    int rack = 0,
    int slot = 1,
    List<int>? dbs,
  }) async => _asMap(
    await _send(
      'POST',
      ['siemens', 'sondear-dbs'],
      body: {'host': host.trim(), 'rack': rack, 'slot': slot, 'dbs': ?dbs},
      timeout: const Duration(seconds: 90),
    ),
  );

  /// Calcula los tags S7comm desde fuentes de TIA. Con [host] además sondea
  /// el PLC para saber el número de cada DB.
  Future<ImportResult> importTia(
    List<TiaSource> sources, {
    String host = '',
    int rack = 0,
    int slot = 1,
  }) async => ImportResult.fromJson(
    _asMap(
      await _send(
        'POST',
        ['siemens', 'importar'],
        body: {
          'host': host.trim(),
          'rack': rack,
          'slot': slot,
          'fuentes': [for (final s in sources) s.toJson()],
        },
        timeout: const Duration(seconds: 90),
      ),
    ),
  );

  Future<TagValidation> validateTags(String s7Tags) async =>
      TagValidation.fromJson(
        _asMap(
          await _send(
            'POST',
            ['siemens', 'validar-tags'],
            body: {'s7_tags': s7Tags},
          ),
        ),
      );

  // --------------------------------------------------------- EtherNet/IP
  // Equipos detrás de un gateway PROFIBUS DP ↔ EtherNet/IP (S7-300). Las
  // tres primeras no registran nada: sirven para averiguar, con el equipo
  // delante, instancias, tamaños y orden de bytes antes del alta.

  /// `POST /ethernetip/identificar`: ¿responde el gateway y qué equipo es?
  /// (producto, revisión, número de serie).
  Future<Map<String, dynamic>> enipIdentify(String host) async => _asMap(
    await _send(
      'POST',
      ['ethernetip', 'identificar'],
      body: {'host': host.trim()},
      timeout: const Duration(seconds: 30),
    ),
  );

  /// `POST /ethernetip/leer-assembly`: el bloque crudo de una instancia
  /// (`bytes`, `hex`, `uint16`). Solo en modo explícito.
  Future<Map<String, dynamic>> enipReadAssembly(
    String host, {
    required int instance,
    String byteOrder = 'big',
  }) async => _asMap(
    await _send(
      'POST',
      ['ethernetip', 'leer-assembly'],
      body: {
        'host': host.trim(),
        'instancia': instance,
        'orden_bytes': byteOrder,
      },
      timeout: const Duration(seconds: 30),
    ),
  );

  /// `POST /ethernetip/probar-conexion`: abre la conexión de E/S cíclica
  /// (modo implícito) con las opciones [enip], espera un paquete y cierra.
  /// `ok: false` con su `mensaje` si conecta pero no llega nada.
  Future<Map<String, dynamic>> enipTestConnection(
    String host,
    Map<String, dynamic> enip,
  ) async => _asMap(
    await _send(
      'POST',
      ['ethernetip', 'probar-conexion'],
      body: {'host': host.trim(), 'enip': enip},
      timeout: const Duration(seconds: 40),
    ),
  );

  /// `POST /ethernetip/validar-tags`: comprueba la lista y dice cuántos
  /// bytes ocupa en la entrada y en la salida. 400 con el número de línea
  /// si algo no se entiende.
  Future<Map<String, dynamic>> enipValidateTags(
    String tags, {
    Map<String, dynamic>? enip,
  }) async => _asMap(
    await _send(
      'POST',
      ['ethernetip', 'validar-tags'],
      body: {'enip_tags': tags, 'enip': ?enip},
    ),
  );

  /// `GET /planta/plcs`: los PLC lógicos del modelo de planta y si ya
  /// están dados de alta.
  Future<List<PlantPlc>> plantPlcs() async {
    final items = _asMap(await _send('GET', ['planta', 'plcs']))['items'];
    return [
      if (items is List)
        for (final p in items)
          if (p is Map) PlantPlc.fromJson(p),
    ];
  }

  /// Enlaza un PLC lógico del modelo de planta con su gateway EtherNet/IP y
  /// lo da de alta: `PUT /planta/plcs/{nombre}` (host, transporte, tags y
  /// opciones) + `POST /planta/plcs/alta`. Así sus máquinas quedan ligadas
  /// en la Vista de planta. Lanza [ApiException] si el alta no sale.
  Future<AddPlcResult> registerPlantPlc(String name, PlcRequest req) async {
    await _send(
      'PUT',
      ['planta', 'plcs', name],
      body: {
        'host': req.host.trim(),
        'transporte': req.transport.apiValue,
        'enip_tags': req.enipTags.trim(),
        'enip': req.enip,
      },
    );
    final items = _asMap(
      await _send('POST', ['planta', 'plcs', 'alta'], body: {'solo': [name]}),
    )['items'];
    Map? mine;
    if (items is List) {
      for (final i in items) {
        if (i is Map && i['plc'] == name) mine = i;
      }
    }
    if (mine == null) {
      throw ApiException('El servidor no dio de alta $name.');
    }
    final message = '${mine['mensaje'] ?? ''}';
    if (mine['ok'] != true) {
      throw ApiException(
        message.isEmpty ? 'No se pudo dar de alta $name.' : message,
        statusCode: 409,
      );
    }
    return AddPlcResult(
      ok: true,
      plcId: '${mine['plc_id'] ?? req.host.trim()}',
      message: message.isEmpty ? null : message,
    );
  }

  // ------------------------------------------------------------- Interno

  Uri _uri(List<String> segments, [Map<String, String>? query]) {
    final base = Uri.parse(baseUrl);
    return base.replace(
      pathSegments: [
        ...base.pathSegments.where((s) => s.isNotEmpty),
        ...segments,
      ],
      queryParameters: (query == null || query.isEmpty) ? null : query,
    );
  }

  // ------------------------------------------- Base de datos e histórico

  /// `GET /db/conexion`: si el backend está conectado a SQL Server.
  Future<DbStatus> dbStatus() async =>
      DbStatus.fromJson(_asMap(await _send('GET', ['db', 'conexion'])));

  /// `GET /historico`: estado del historizador (qué guarda y cuánto).
  Future<HistorianStatus> historian() async =>
      HistorianStatus.fromJson(_asMap(await _send('GET', ['historico'])));

  /// `PUT /historico/tags`: REEMPLAZA la lista de tags a guardar.
  Future<Map<String, dynamic>> setHistorianTags(List<HistorianTag> tags) async =>
      _okOrThrow(
        await _send(
          'PUT',
          ['historico', 'tags'],
          body: {'tags': [for (final t in tags) t.toJson()]},
        ),
      );

  /// `GET /planta/historizar` (solo lectura): las variables del modelo de
  /// planta tal como se guardan en la base (máquina = código "I1A",
  /// variable = nombre del modelo "vel_salida"), ya casadas con los tags que
  /// publica cada PLC. No toca el historizador.
  Future<List<HistorianTag>> plantHistorianTags() async {
    final tags = _asMap(await _send('GET', ['planta', 'historizar']))['tags'];
    return [
      if (tags is List)
        for (final t in tags)
          if (t is Map) HistorianTag.fromJson(t),
    ];
  }

  /// `PUT /historico/config`: "cambios" o "muestreo" cada [intervalMs].
  Future<Map<String, dynamic>> setHistorianConfig({
    required String mode,
    int? intervalMs,
  }) async => _okOrThrow(
    await _send(
      'PUT',
      ['historico', 'config'],
      body: {'modo': mode, 'intervalo_ms': ?intervalMs},
    ),
  );

  /// `POST /historico/iniciar`. Sin [shiftId] usa el turno abierto del
  /// usuario o abre uno nuevo llamado [shiftName].
  Future<Map<String, dynamic>> startHistorian({
    required int userId,
    int? shiftId,
    String shiftName = '',
  }) async => _okOrThrow(
    await _send(
      'POST',
      ['historico', 'iniciar'],
      body: {
        'id_usuario': userId,
        'id_turnos': ?shiftId,
        if (shiftName.isNotEmpty) 'turno': shiftName,
      },
    ),
  );

  /// `POST /historico/detener`; con [closeShift] también cierra el turno.
  Future<Map<String, dynamic>> stopHistorian({bool closeShift = false}) async =>
      _okOrThrow(
        await _send(
          'POST',
          ['historico', 'detener'],
          body: {'cerrar_turno': closeShift},
        ),
      );

  /// `GET /turnos/{id}`: inicio, estado y número de lecturas del turno.
  Future<ShiftInfo> shift(int id) async =>
      ShiftInfo.fromJson(_asMap(await _send('GET', ['turnos', '$id'])));

  /// `POST /turnos`: crea un turno ("Turno 1", 06:00–14:00).
  Future<Map<String, dynamic>> createShift({
    required int userId,
    required String name,
    required DateTime start,
    required DateTime end,
    bool active = true,
  }) async => _okOrThrow(
    await _send(
      'POST',
      ['turnos'],
      body: {
        'id_usuario': userId,
        'turno': name,
        'inicio': apiLocalTime(start),
        'fin': apiLocalTime(end),
        'estado': active ? 'abierto' : 'cerrado',
      },
    ),
  );

  /// `PUT /turnos/{id}`: cambia nombre, horario o estado.
  Future<Map<String, dynamic>> updateShift(
    int id, {
    String? name,
    DateTime? start,
    DateTime? end,
    bool? active,
  }) async => _okOrThrow(
    await _send(
      'PUT',
      ['turnos', '$id'],
      body: {
        'turno': ?name,
        if (start != null) 'inicio': apiLocalTime(start),
        if (end != null) 'fin': apiLocalTime(end),
        if (active != null) 'estado': active ? 'abierto' : 'cerrado',
      },
    ),
  );

  /// `DELETE /turnos/{id}`.
  Future<Map<String, dynamic>> deleteShift(int id) async =>
      _okOrThrow(await _send('DELETE', ['turnos', '$id']));

  /// `POST /turnos/{id}/cerrar`.
  Future<Map<String, dynamic>> closeShift(int id) async =>
      _okOrThrow(await _send('POST', ['turnos', '$id', 'cerrar']));

  // ------------------------------------------------------ Exportar Excel

  /// `POST /export/excel`: el .xlsx del histórico (hojas Información, Datos,
  /// Registros, Estadísticas y Tendencia) con los filtros dados. Devuelve
  /// el archivo y su nombre (de `Content-Disposition`). Puede tardar con
  /// muchos datos: espera hasta 2 min.
  Future<({Uint8List bytes, String fileName})> exportExcel({
    String title = 'Histórico de variables',
    String? machine,
    List<String> machines = const [],
    List<String> variables = const [],
    int? shiftId,
    DateTime? from,
    DateTime? to,
    String fileName = '',
  }) async {
    final res = await _request(
      'POST',
      ['export', 'excel'],
      timeout: const Duration(minutes: 2),
      body: {
        'titulo': title,
        'maquina': machine ?? '',
        if (machines.isNotEmpty) 'maquinas': machines,
        'variables': variables,
        'id_turnos': shiftId,
        'desde': from == null ? null : apiLocalTime(from),
        'hasta': to == null ? null : apiLocalTime(to),
        'nombre_fichero': fileName,
      },
    );
    return (
      bytes: res.bodyBytes,
      fileName: _fileNameOf(res) ?? (fileName.isEmpty ? 'historico.xlsx' : fileName),
    );
  }

  /// `filename="historico_20261103_153458.xlsx"` de Content-Disposition.
  static String? _fileNameOf(http.Response res) {
    final d = res.headers['content-disposition'];
    if (d == null) return null;
    final m = RegExp(r'filename="?([^";]+)"?').firstMatch(d);
    return m?.group(1);
  }

  // --------------------------------------------- Lecturas (tabla Plc_VR)

  /// `GET /plc-vr`: lecturas filtradas y paginadas (más nuevas primero).
  Future<PlcVrPage> readings({
    String? machine,
    String? variable,
    int? shiftId,
    int? userId,
    DateTime? from,
    DateTime? to,
    String? state,
    bool ascending = false,
    int limit = 25,
    int page = 1,
  }) async => PlcVrPage.fromJson(
    _asMap(
      await _send(
        'GET',
        ['plc-vr'],
        query: {
          'maquina': ?machine,
          'variable': ?variable,
          if (shiftId != null) 'id_turnos': '$shiftId',
          if (userId != null) 'id_usuario': '$userId',
          if (from != null) 'desde': apiLocalTime(from),
          if (to != null) 'hasta': apiLocalTime(to),
          'estado': ?state,
          'orden': ascending ? 'asc' : 'desc',
          'limite': '$limit',
          'pagina': '$page',
        },
      ),
    ),
  );

  /// Filas de Plc_VR de un turno (= registros guardados de un grabado).
  /// `GET /turnos/{id}` no trae el conteo; `GET /plc-vr` sí (`total`).
  /// Con [from], solo las guardadas desde esa hora (un grabado dentro de un
  /// turno que se usa muchas veces).
  Future<int> shiftReadings(int shiftId, {DateTime? from}) async =>
      (await readings(shiftId: shiftId, from: from, limit: 1)).total;

  /// `GET /plc-vr/maquinas`: máquinas con lecturas guardadas.
  Future<List<String>> readingMachines() async {
    final items = _asMap(await _send('GET', ['plc-vr', 'maquinas']))['items'];
    return [
      if (items is List)
        for (final m in items)
          if (m is Map && m['maquina'] != null) '${m['maquina']}',
    ];
  }

  /// `GET /plc-vr/variables`: (máquina, variable) con lecturas guardadas.
  Future<List<({String machine, String variable, String? unit})>>
  readingVariables({String? machine}) async {
    final items = _asMap(
      await _send(
        'GET',
        ['plc-vr', 'variables'],
        query: {'maquina': ?machine},
      ),
    )['items'];
    return [
      if (items is List)
        for (final v in items)
          if (v is Map && v['variable'] != null)
            (
              machine: '${v['maquina'] ?? ''}',
              variable: '${v['variable']}',
              unit: v['unidad'] as String?,
            ),
    ];
  }

  /// `GET /plc-vr/variables` con lecturas, primera y última de cada una.
  Future<List<VariableStat>> variableStats({String? machine}) async {
    final items = _asMap(
      await _send(
        'GET',
        ['plc-vr', 'variables'],
        query: {'maquina': ?machine},
      ),
    )['items'];
    return [
      if (items is List)
        for (final v in items)
          if (v is Map) VariableStat.fromJson(v),
    ];
  }

  /// `GET /plc-vr/ultimos`: el último valor guardado de cada
  /// máquina·variable (con su tag_plc y tipo).
  Future<List<PlcVrRecord>> latestReadings({String? machine}) async {
    final items = _asMap(
      await _send(
        'GET',
        ['plc-vr', 'ultimos'],
        query: {'maquina': ?machine},
      ),
    )['items'];
    return [
      if (items is List)
        for (final r in items)
          if (r is Map) PlcVrRecord.fromJson(r),
    ];
  }

  /// `GET /plc-vr/resumen`: lecturas, máquinas, variables, primera, última.
  Future<Map<String, dynamic>> readingsSummary() async =>
      _asMap(await _send('GET', ['plc-vr', 'resumen']));

  // ------------------------------- Consultas del histórico (backend 1.6)

  /// Las consultas del histórico agrupan en SQL Server: con rangos largos
  /// pueden tardar más que el resto de la API.
  static const _historyTimeout = Duration(seconds: 60);

  /// Filtros comunes: máquinas (la API admite varias separadas por comas) y
  /// rango en hora local. Sin [to] el backend toma "ahora".
  static Map<String, String> _historyQuery(
    List<String> machines,
    DateTime from,
    DateTime? to,
  ) => {
    if (machines.isNotEmpty) 'maquina': machines.join(','),
    'desde': apiLocalTime(from),
    if (to != null) 'hasta': apiLocalTime(to),
  };

  static List<Map<String, dynamic>> _asMaps(Object? v) => [
    if (v is List)
      for (final e in v)
        if (e is Map) Map<String, dynamic>.from(e),
  ];

  /// `GET /historico/serie`: puntos ya reducidos en el servidor, una serie
  /// por cada máquina y variable. [aggregation]: "promedio", "ultimo" o
  /// "cambios" (un punto por cambio de valor, para `estado_maquina`; con
  /// [gapSeconds] marca además dónde se interrumpen las lecturas). Si la
  /// máquina lee de otra (I3A → I1A) lo resuelve el backend.
  Future<HistorySeriesResult> historySeries({
    required List<String> machines,
    required List<String> variables,
    required DateTime from,
    DateTime? to,
    int points = 600,
    String aggregation = 'promedio',
    int? gapSeconds,
  }) async => HistorySeriesResult.fromJson(
    _asMap(
      await _send(
        'GET',
        ['historico', 'serie'],
        query: {
          ..._historyQuery(machines, from, to),
          'variable': variables.join(','),
          'puntos': '$points',
          'agregacion': aggregation,
          if (gapSeconds != null) 'hueco_s': '$gapSeconds',
        },
        timeout: _historyTimeout,
      ),
    ),
  );

  /// `GET /historico/resumen`: horas en marcha / detenida, disponibilidad,
  /// paradas, velocidad y producción de cada máquina en el rango.
  Future<HistorySummary> historySummary({
    required List<String> machines,
    required DateTime from,
    DateTime? to,
  }) async => HistorySummary.fromJson(
    _asMap(
      await _send(
        'GET',
        ['historico', 'resumen'],
        query: _historyQuery(machines, from, to),
        timeout: _historyTimeout,
      ),
    ),
  );

  /// `GET /historico/produccion-diaria`: metros por día y máquina.
  Future<List<DailyProduction>> historyDailyProduction({
    required List<String> machines,
    required DateTime from,
    DateTime? to,
  }) async {
    final rows = _asMaps(
      await _send(
        'GET',
        ['historico', 'produccion-diaria'],
        query: _historyQuery(machines, from, to),
        timeout: _historyTimeout,
      ),
    );
    return [for (final r in rows) DailyProduction.fromJson(r)];
  }

  /// `GET /historico/horas-turno`: horas en marcha y detenida por turno.
  Future<List<ShiftHours>> historyShiftHours({
    required List<String> machines,
    required DateTime from,
    DateTime? to,
  }) async {
    final rows = _asMaps(
      await _send(
        'GET',
        ['historico', 'horas-turno'],
        query: _historyQuery(machines, from, to),
        timeout: _historyTimeout,
      ),
    );
    return [for (final r in rows) ShiftHours.fromJson(r)];
  }

  /// `GET /historico/paradas`: cada parada con su duración y su turno.
  Future<List<MachineStop>> historyStops({
    required List<String> machines,
    required DateTime from,
    DateTime? to,
  }) async {
    final rows = _asMaps(
      await _send(
        'GET',
        ['historico', 'paradas'],
        query: _historyQuery(machines, from, to),
        timeout: _historyTimeout,
      ),
    );
    return [for (final r in rows) MachineStop.fromJson(r)];
  }

  /// `GET /usuarios`: los usuarios de la base (sin contraseñas).
  Future<List<UserInfo>> users({int limit = 200}) async {
    final items = _asMap(
      await _send('GET', ['usuarios'], query: {'limite': '$limit'}),
    )['items'];
    return [
      if (items is List)
        for (final u in items)
          if (u is Map) UserInfo.fromJson(u),
    ];
  }

  /// `GET /turnos` (los más nuevos primero).
  Future<List<ShiftInfo>> shifts({int limit = 200}) async {
    final items = _asMap(
      await _send('GET', ['turnos'], query: {'limite': '$limit'}),
    )['items'];
    return [
      if (items is List)
        for (final t in items)
          if (t is Map) ShiftInfo.fromJson(t),
    ];
  }

  Future<Object?> _send(
    String method,
    List<String> path, {
    Object? body,
    Map<String, String>? query,
    Duration? timeout,
  }) async {
    final res = await _request(
      method,
      path,
      body: body,
      query: query,
      timeout: timeout,
    );
    return _decode(res);
  }

  /// Hace la petición y lanza [ApiException] si falla la red o el código es
  /// de error (con el `detail` de FastAPI).
  Future<http.Response> _request(
    String method,
    List<String> path, {
    Object? body,
    Map<String, String>? query,
    Duration? timeout,
  }) async {
    final req = http.Request(method, _uri(path, query));
    req.headers['Accept'] = 'application/json';
    if (apiKey.isNotEmpty) req.headers['X-API-Key'] = apiKey;
    if (user.isNotEmpty) req.headers['X-Usuario'] = user;
    if (body != null) {
      req.headers['Content-Type'] = 'application/json';
      req.body = jsonEncode(body);
    }

    final http.Response res;
    try {
      res = await http.Response.fromStream(
        await _client.send(req).timeout(timeout ?? this.timeout),
      ).timeout(timeout ?? this.timeout);
    } on TimeoutException {
      throw const ApiException(
        'La API no respondió a tiempo. Revise la red o el servidor.',
      );
    } catch (_) {
      throw ApiException(
        'No se pudo conectar con la API ($baseUrl). Revise la red o la URL.',
      );
    }
    if (res.statusCode >= 400) {
      throw ApiException(
        ApiException.messageFrom(
          _decode(res),
          fallback: 'Error ${res.statusCode} en ${req.url.path}',
        ),
        statusCode: res.statusCode,
      );
    }
    return res;
  }

  static Object? _decode(http.Response res) {
    final text = utf8.decode(res.bodyBytes, allowMalformed: true);
    if (text.trim().isEmpty) return null;
    try {
      return jsonDecode(text);
    } on FormatException {
      return text;
    }
  }

  static Map<String, dynamic> _asMap(Object? v) =>
      v is Map ? Map<String, dynamic>.from(v) : <String, dynamic>{};

  /// Respuestas `{"ok": false, "mensaje": "..."}` con 200 -> excepción.
  static Map<String, dynamic> _okOrThrow(Object? v) {
    final m = _asMap(v);
    if (m['ok'] == false) {
      throw ApiException(ApiException.messageFrom(m), statusCode: 409);
    }
    return m;
  }
}
