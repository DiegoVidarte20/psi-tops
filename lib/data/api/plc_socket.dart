import 'dart:async';
import 'dart:convert';
import 'package:web_socket_channel/web_socket_channel.dart';
import '../models/plc.dart';
import '../models/plc_api_models.dart';

// ---------------------------------------------------------------------------
// Mensajes del WebSocket /ws
// ---------------------------------------------------------------------------

sealed class PlcSocketEvent {
  const PlcSocketEvent();
}

/// El socket se abrió o se cayó.
class SocketConnectionChanged extends PlcSocketEvent {
  const SocketConnectionChanged(this.connected);
  final bool connected;
}

/// `{"type":"snapshot","plcs":{id:{estado,modelo}},"tags":{"plc|tag":{...}}}`
class SocketSnapshot extends PlcSocketEvent {
  const SocketSnapshot(this.plcs, this.tags);
  final List<PlcInfo> plcs;
  final List<LiveTag> tags;
}

/// Cambio de valor: cualquier mensaje que trae `tag`.
class SocketValue extends PlcSocketEvent {
  const SocketValue(this.tag);
  final LiveTag tag;
}

/// `{"type":"status","plc":"...","status":"conectado|reconectando"}`
class SocketStatus extends PlcSocketEvent {
  const SocketStatus(this.plcId, this.status, this.raw);
  final String plcId;
  final PlcStatus status;
  final String raw;
}

/// `{"type":"plc_removed","plc_removed":"..."}`
class SocketPlcRemoved extends PlcSocketEvent {
  const SocketPlcRemoved(this.plcId);
  final String plcId;
}

/// `{"type":"presence","usuarios":[...],"num_clientes":3}`
class SocketPresence extends PlcSocketEvent {
  const SocketPresence(this.clients, this.users);
  final int clients;
  final List<String> users;
}

/// Traduce un mensaje ya decodificado del WebSocket. null = no se reconoce.
PlcSocketEvent? parseSocketMessage(Object? msg) {
  if (msg is! Map) return null;
  final type = (msg['type'] ?? msg['tipo'])?.toString();

  // Si trae `tag` es un cambio de valor (así lo define la API).
  if (msg['tag'] != null && type != 'snapshot') {
    return SocketValue(LiveTag.fromJson(msg));
  }

  switch (type) {
    case 'snapshot':
      final plcs = PlcInfo.listFrom(msg['plcs']);
      final rawTags = msg['tags'];
      return SocketSnapshot(plcs, LiveTag.listFrom(rawTags));
    case 'status':
      final id = (msg['plc'] ?? msg['plc_id'])?.toString();
      if (id == null) return null;
      final raw = (msg['status'] ?? msg['estado'] ?? '').toString();
      return SocketStatus(id, parsePlcStatus(raw), raw);
    case 'plc_removed':
      final id = (msg['plc_removed'] ?? msg['plc'] ?? msg['plc_id'])
          ?.toString();
      return id == null ? null : SocketPlcRemoved(id);
    case 'presence':
      final users = msg['usuarios'];
      final list = users is List
          ? [
              for (final u in users)
                u is Map
                    ? (u['usuario'] ?? u['nombre'] ?? u['id'] ?? '?')
                          .toString()
                    : '$u',
            ]
          : const <String>[];
      final n = msg['num_clientes'];
      return SocketPresence(n is num ? n.toInt() : list.length, list);
  }
  return null;
}

// ---------------------------------------------------------------------------
// Conexión
// ---------------------------------------------------------------------------

/// Fuente de eventos en vivo. Interfaz para poder simularla en los tests.
abstract class PlcSocket {
  Stream<PlcSocketEvent> get events;
  bool get isConnected;

  /// Abre la conexión (y la mantiene: reconecta sola).
  void connect();

  /// Pide al servidor un snapshot completo.
  void requestSnapshot();

  Future<void> close();
}

/// WebSocket real con reconexión automática (1, 2, 4, 8, 15, 30 s) y ping.
class WsPlcSocket implements PlcSocket {
  WsPlcSocket(
    this.uri, {
    this.pingInterval = const Duration(seconds: 20),
    WebSocketChannel Function(Uri uri)? connector,
  }) : _connector = connector ?? WebSocketChannel.connect;

  final Uri uri;
  final Duration pingInterval;
  final WebSocketChannel Function(Uri uri) _connector;

  final _events = StreamController<PlcSocketEvent>.broadcast();
  WebSocketChannel? _channel;
  StreamSubscription<dynamic>? _sub;
  Timer? _ping;
  Timer? _retry;
  int _attempt = 0;
  bool _connected = false;
  bool _closed = false;
  bool _opening = false;

  static const _backoff = [1, 2, 4, 8, 15, 30];

  @override
  Stream<PlcSocketEvent> get events => _events.stream;

  @override
  bool get isConnected => _connected;

  @override
  void connect() {
    if (_closed || _opening || _channel != null) return;
    _open();
  }

  Future<void> _open() async {
    _opening = true;
    _retry?.cancel();
    try {
      final ch = _connector(uri);
      _channel = ch;
      await ch.ready;
      if (_closed) {
        await ch.sink.close();
        return;
      }
      _sub = ch.stream.listen(
        _onData,
        onError: (_) => _drop(),
        onDone: _drop,
        cancelOnError: true,
      );
      _attempt = 0;
      _setConnected(true);
      _ping?.cancel();
      _ping = Timer.periodic(pingInterval, (_) => _sendJson({'tipo': 'ping'}));
    } catch (_) {
      _drop();
    } finally {
      _opening = false;
    }
  }

  void _onData(dynamic data) {
    Object? decoded;
    try {
      decoded = jsonDecode(data is String ? data : utf8.decode(data as List<int>));
    } catch (_) {
      return;
    }
    // Algunos servidores mandan lotes como lista.
    final msgs = decoded is List ? decoded : [decoded];
    for (final m in msgs) {
      final e = parseSocketMessage(m);
      if (e != null && !_events.isClosed) _events.add(e);
    }
  }

  void _drop() {
    _ping?.cancel();
    _sub?.cancel();
    _sub = null;
    final ch = _channel;
    _channel = null;
    if (ch != null) {
      ch.sink.close().catchError((_) {});
    }
    _setConnected(false);
    if (_closed) return;
    final wait = _backoff[_attempt.clamp(0, _backoff.length - 1)];
    _attempt++;
    _retry?.cancel();
    _retry = Timer(Duration(seconds: wait), () {
      if (!_closed && _channel == null) _open();
    });
  }

  void _setConnected(bool v) {
    if (_connected == v) return;
    _connected = v;
    if (!_events.isClosed) _events.add(SocketConnectionChanged(v));
  }

  void _sendJson(Map<String, dynamic> m) {
    try {
      _channel?.sink.add(jsonEncode(m));
    } catch (_) {}
  }

  @override
  void requestSnapshot() => _sendJson({'tipo': 'snapshot'});

  @override
  Future<void> close() async {
    _closed = true;
    _retry?.cancel();
    _ping?.cancel();
    await _sub?.cancel();
    try {
      await _channel?.sink.close();
    } catch (_) {}
    _channel = null;
    _connected = false;
    await _events.close();
  }
}
