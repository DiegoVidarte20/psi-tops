import 'dart:async';
import 'dart:convert';
import 'package:http/http.dart' as http;
import '../../core/config/api_config.dart';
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

  Future<Object?> _send(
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

    Object? decoded;
    final text = utf8.decode(res.bodyBytes, allowMalformed: true);
    if (text.trim().isNotEmpty) {
      try {
        decoded = jsonDecode(text);
      } on FormatException {
        decoded = text;
      }
    }
    if (res.statusCode >= 400) {
      throw ApiException(
        ApiException.messageFrom(
          decoded,
          fallback: 'Error ${res.statusCode} en ${req.url.path}',
        ),
        statusCode: res.statusCode,
      );
    }
    return decoded;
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
