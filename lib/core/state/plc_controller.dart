import 'dart:async';
import 'package:flutter/widgets.dart';
import '../../data/api/api_exception.dart';
import '../../data/api/plc_api.dart';
import '../../data/api/plc_socket.dart';
import '../../data/models/plc.dart';
import '../../data/models/plc_api_models.dart';
import 'tag_cache.dart';

/// Estado global de los PLC Siemens que gestiona la API (FastAPI):
/// lista de PLC, tags con su último valor y conexión del WebSocket.
///
/// - REST (`PlcApi`) para cargar y para las acciones (agregar, editar,
///   quitar, reconectar).
/// - WebSocket (`PlcSocket`) para estados y valores en vivo.
/// - Los cambios se agrupan cada [flushInterval] antes de redibujar, para que
///   una ráfaga de valores no reconstruya la app cientos de veces por segundo.
/// - Si el WebSocket se cae, se refresca por REST cada [pollInterval].
/// - Último valor: los refrescos COMBINAN en vez de reemplazar, así que si el
///   PLC se desconecta (o la API manda `value: null`) se sigue viendo el
///   último valor con su hora. Los tags solo se borran al quitar el PLC.
/// - Con [cache] esos últimos valores se guardan en el dispositivo cada
///   [cacheInterval] y se muestran al volver a abrir la app.
class PlcController extends ChangeNotifier {
  PlcController({
    required this.api,
    required PlcSocket socket,
    this.cache,
    this.flushInterval = const Duration(milliseconds: 250),
    this.pollInterval = const Duration(seconds: 5),
    this.cacheInterval = const Duration(seconds: 5),
  }) : _socket = socket;

  /// Conexión real con la URL de `ApiConfig` y caché en el dispositivo.
  factory PlcController.live() {
    final api = PlcApi();
    return PlcController(
      api: api,
      socket: WsPlcSocket(api.wsUri),
      cache: PrefsTagCache(),
    );
  }

  final PlcApi api;
  final PlcSocket _socket;
  final Duration flushInterval;
  final Duration pollInterval;

  /// null = no se guarda nada en el dispositivo (tests).
  final TagCache? cache;
  final Duration cacheInterval;

  final Map<String, PlcInfo> _plcs = {};
  final Map<String, LiveTag> _tags = {};

  StreamSubscription<PlcSocketEvent>? _sub;
  Timer? _flush;
  Timer? _poll;
  Timer? _cacheTimer;
  bool _cacheLoaded = false;
  bool _cacheDirty = false;

  /// true después de un `GET /plcs` correcto: desde ahí la lista de PLC de
  /// la caché ya no se usa (manda la API).
  bool _apiLoaded = false;
  bool _started = false;
  bool _disposed = false;
  bool _refreshing = false;
  bool _refreshAgain = false;

  // ---------------------------------------------------------------- Estado

  /// true cuando terminó la primera carga (bien o con error).
  bool loaded = false;

  /// Último error al hablar con la API (null = todo bien).
  String? apiError;

  bool get socketConnected => _socket.isConnected;

  /// Clientes conectados al WebSocket del servidor (mensaje `presence`).
  int clients = 0;

  /// Hora del último valor recibido.
  DateTime? lastValueAt;

  /// Hora en que se guardaron los datos que se cargaron de la caché
  /// (null = no se cargó nada de la caché).
  DateTime? cachedAt;

  String get apiBase => api.baseUrl;

  List<PlcInfo> get plcs => _plcs.values.toList(growable: false);
  PlcInfo? plc(String id) => _plcs[id];

  int get total => _plcs.length;
  int get connectedCount =>
      _plcs.values.where((p) => p.status == PlcStatus.connected).length;
  int get connectingCount =>
      _plcs.values.where((p) => p.status == PlcStatus.connecting).length;
  int get errorCount => _plcs.values
      .where(
        (p) =>
            p.status == PlcStatus.error || p.status == PlcStatus.disconnected,
      )
      .length;

  int get totalTags => _tags.length;

  List<LiveTag> tagsOf(String plcId) =>
      _tags.values.where((t) => t.plcId == plcId).toList(growable: false);

  /// Hora de la lectura más reciente de un PLC (para "último dato").
  DateTime? lastValueOf(String plcId) {
    DateTime? last;
    for (final t in _tags.values) {
      if (t.plcId != plcId || t.timestamp == null) continue;
      if (last == null || t.timestamp!.isAfter(last)) last = t.timestamp;
    }
    return last;
  }

  int tagCountOf(String plcId) {
    final live = _tags.values.where((t) => t.plcId == plcId).length;
    return live > 0 ? live : (_plcs[plcId]?.tagCount ?? 0);
  }

  // ------------------------------------------------------------ Arranque

  /// Carga /plcs + /tags y abre el WebSocket. Se llama una sola vez.
  /// Antes, si hay caché, muestra los últimos valores guardados.
  void start() {
    if (_started || _disposed) return;
    _started = true;
    _sub = _socket.events.listen(_onEvent);
    _socket.connect();
    unawaited(_loadCache());
    refresh();
    _syncPolling();
    if (cache != null) {
      _cacheTimer = Timer.periodic(cacheInterval, (_) => saveCache());
    }
  }

  // ------------------------------------------------------- Caché local

  Future<void> _loadCache() async {
    final c = cache;
    if (c == null) {
      _cacheLoaded = true;
      return;
    }
    final saved = await c.load();
    if (_disposed) return;
    _cacheLoaded = true;
    if (saved == null) return;
    var used = false;
    // Los PLC de la caché solo se usan si la API todavía no respondió.
    if (!_apiLoaded) {
      for (final p in saved.plcs) {
        if (_plcs.containsKey(p.id)) continue;
        _plcs[p.id] = p.withStatus(PlcStatus.disconnected);
        used = true;
      }
    }
    for (final t in saved.tags) {
      if (!_plcs.containsKey(t.plcId)) continue;
      final now = _tags[t.key];
      // Lo de la API (si ya llegó) manda; la caché solo rellena valores.
      _tags[t.key] = now == null ? t : t.keepLast(now);
      used = true;
    }
    if (used) {
      cachedAt = saved.savedAt;
      _markDirty(immediate: true);
    }
  }

  /// Guarda los PLC y los últimos valores en el dispositivo (si cambiaron).
  Future<void> saveCache() async {
    final c = cache;
    if (c == null || !_cacheLoaded || !_cacheDirty) return;
    _cacheDirty = false;
    await c.save(
      CachedPlcState(
        plcs: _plcs.values.toList(growable: false),
        tags: _tags.values.toList(growable: false),
        savedAt: DateTime.now(),
      ),
    );
  }

  /// Combina tags nuevos sobre los que ya hay sin perder el último valor.
  /// - Tag que llega sin valor -> se queda el valor anterior.
  /// - Tag que el servidor ya no manda -> se conserva, salvo que su PLC esté
  ///   conectado y el servidor sí mandó otros tags de ese PLC (o sea, ese tag
  ///   ya no existe en el PLC).
  /// - Tags de PLC que ya no existen -> se borran.
  void _mergeTags(List<LiveTag> incoming) {
    final next = <String, LiveTag>{};
    final sentFor = <String>{};
    for (final t in incoming) {
      sentFor.add(t.plcId);
      final old = _tags[t.key];
      next[t.key] = old == null ? t : old.keepLast(t);
    }
    for (final e in _tags.entries) {
      if (next.containsKey(e.key)) continue;
      final p = _plcs[e.value.plcId];
      if (p == null) continue; // PLC quitado
      if (p.status == PlcStatus.connected && sentFor.contains(p.id)) continue;
      next[e.key] = e.value; // último valor conocido
    }
    _tags
      ..clear()
      ..addAll(next);
  }

  /// Recarga PLCs y tags por REST.
  Future<void> refresh() async {
    if (_disposed) return;
    if (_refreshing) {
      _refreshAgain = true;
      return;
    }
    _refreshing = true;
    try {
      final list = await api.listPlcs();
      final tags = await api.tags();
      if (_disposed) return;
      final next = <String, PlcInfo>{};
      for (final p in list) {
        final old = _plcs[p.id];
        // Si /plcs no trae estado (queda "conectando") se conserva el del WS.
        next[p.id] = old != null && p.status == PlcStatus.connecting
            ? old.merge(p).withStatus(old.status)
            : (old?.merge(p) ?? p);
      }
      _plcs
        ..clear()
        ..addAll(next);
      _apiLoaded = true;
      _mergeTags(tags);
      apiError = null;
    } on ApiException catch (e) {
      apiError = e.message;
    } finally {
      _refreshing = false;
      loaded = true;
      _markDirty(immediate: true);
    }
    if (_refreshAgain && !_disposed) {
      _refreshAgain = false;
      await refresh();
    }
  }

  // -------------------------------------------------------------- Eventos

  void _onEvent(PlcSocketEvent e) {
    if (_disposed) return;
    switch (e) {
      case SocketConnectionChanged(:final connected):
        _syncPolling();
        if (connected) refresh(); // resincroniza al (re)conectar
        _markDirty(immediate: true);
        return;
      case SocketSnapshot(:final plcs, :final tags):
        final ids = plcs.map((p) => p.id).toSet();
        var unknown = false;
        for (final p in plcs) {
          final old = _plcs[p.id];
          if (old == null) unknown = true;
          _plcs[p.id] = old?.merge(p) ?? p;
        }
        _plcs.removeWhere((id, _) => !ids.contains(id));
        _mergeTags(tags);
        if (unknown) refresh(); // trae host/transporte de los nuevos
      case SocketValue(:final tag):
        final old = _tags[tag.key];
        _tags[tag.key] = old == null ? tag : old.update(tag);
        lastValueAt = DateTime.now();
        // Si llega un valor, ese PLC está conectado.
        final p = _plcs[tag.plcId];
        if (p != null && p.status != PlcStatus.connected) {
          _plcs[tag.plcId] = p.withStatus(PlcStatus.connected);
        }
      case SocketStatus(:final plcId, :final status):
        final p = _plcs[plcId];
        if (p == null) {
          refresh();
        } else {
          _plcs[plcId] = p.withStatus(status);
        }
      case SocketPlcRemoved(:final plcId):
        _plcs.remove(plcId);
        _tags.removeWhere((_, t) => t.plcId == plcId);
      case SocketPresence(:final clients):
        this.clients = clients;
    }
    _markDirty();
  }

  void _syncPolling() {
    if (_disposed) return;
    if (_socket.isConnected) {
      _poll?.cancel();
      _poll = null;
    } else {
      _poll ??= Timer.periodic(pollInterval, (_) => refresh());
    }
  }

  void _markDirty({bool immediate = false}) {
    if (_disposed) return;
    _cacheDirty = true;
    if (immediate) {
      _flush?.cancel();
      _flush = null;
      notifyListeners();
      return;
    }
    _flush ??= Timer(flushInterval, () {
      _flush = null;
      if (!_disposed) notifyListeners();
    });
  }

  // -------------------------------------------------------------- Acciones
  // Lanzan ApiException con un mensaje listo para mostrar.

  Future<AddPlcResult> addPlc(PlcRequest req) async {
    final r = await api.addPlc(req);
    if (_disposed) return r;
    _plcs[r.plcId] = PlcInfo(
      id: r.plcId,
      host: req.host.trim(),
      port: req.isOpc ? (req.port ?? 4840) : req.transport.defaultPort,
      transport: req.transport,
      endpoint: r.endpoint,
      name: req.name.trim().isEmpty ? null : req.name.trim(),
      rack: req.isS7 ? req.rack : null,
      slot: req.isS7 ? req.slot : null,
      status: PlcStatus.connecting,
    );
    _markDirty(immediate: true);
    unawaited(refresh());
    return r;
  }

  /// Da de alta un PLC lógico del modelo de planta ([name], p. ej.
  /// "R3A-PLC") con los datos de su gateway EtherNet/IP: queda enlazado con
  /// sus máquinas en la Vista de planta.
  Future<AddPlcResult> addPlantPlc(String name, PlcRequest req) async {
    final r = await api.registerPlantPlc(name, req);
    if (_disposed) return r;
    // Se muestra ya, conectando; el refresco trae el resto.
    _plcs.putIfAbsent(
      r.plcId,
      () => PlcInfo(
        id: r.plcId,
        host: req.host.trim(),
        port: req.transport.defaultPort,
        transport: req.transport,
        name: name,
        status: PlcStatus.connecting,
        enipTags: req.enipTags,
        enip: req.enip,
      ),
    );
    _markDirty(immediate: true);
    unawaited(refresh());
    return r;
  }

  Future<void> updatePlc(String id, PlcRequest req) async {
    await api.updatePlc(id, req);
    _setStatus(id, PlcStatus.connecting);
    unawaited(refresh());
  }

  Future<void> removePlc(String id) async {
    await api.deletePlc(id);
    if (_disposed) return;
    _plcs.remove(id);
    _tags.removeWhere((_, t) => t.plcId == id);
    _markDirty(immediate: true);
  }

  Future<void> reconnect(String id) async {
    await api.reconnect(id);
    _setStatus(id, PlcStatus.connecting);
  }

  /// Escanea la red (OPC UA, puerto 4840) y agrega lo que encuentre.
  Future<Map<String, dynamic>> discover() async {
    final r = await api.discover();
    unawaited(refresh());
    return r;
  }

  void _setStatus(String id, PlcStatus s) {
    final p = _plcs[id];
    if (p == null || _disposed) return;
    _plcs[id] = p.withStatus(s);
    _markDirty(immediate: true);
  }

  @override
  void dispose() {
    unawaited(saveCache()); // último guardado al cerrar
    _disposed = true;
    _flush?.cancel();
    _poll?.cancel();
    _cacheTimer?.cancel();
    _sub?.cancel();
    unawaited(_socket.close());
    api.close();
    super.dispose();
  }
}

/// Da acceso al [PlcController] en toda la app y reconstruye a quien lo use.
class PlcScope extends InheritedNotifier<PlcController> {
  const PlcScope({
    super.key,
    required PlcController controller,
    required super.child,
  }) : super(notifier: controller);

  static PlcController of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<PlcScope>()!.notifier!;

  /// Acceso sin suscribirse a los cambios (para acciones en callbacks).
  static PlcController read(BuildContext context) =>
      context.getInheritedWidgetOfExactType<PlcScope>()!.notifier!;
}
