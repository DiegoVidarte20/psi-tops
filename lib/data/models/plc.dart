/// Estado de la conexión del backend con un PLC.
enum PlcStatus { disconnected, connecting, connected, error }

extension PlcStatusX on PlcStatus {
  String get label => switch (this) {
    PlcStatus.connected => 'Conectado',
    PlcStatus.connecting => 'Conectando…',
    PlcStatus.error => 'Sin respuesta',
    PlcStatus.disconnected => 'Desconectado',
  };
}

/// Convierte el `estado` que manda la API ("conectado", "reconectando",
/// "desconectado", "error"...) o un booleano en [PlcStatus].
PlcStatus parsePlcStatus(Object? v) {
  if (v is bool) return v ? PlcStatus.connected : PlcStatus.disconnected;
  final s = (v ?? '').toString().trim().toLowerCase();
  if (s.isEmpty) return PlcStatus.connecting;
  if (s.startsWith('des') || s.startsWith('disc') || s == 'offline') {
    return PlcStatus.disconnected;
  }
  if (s.contains('error') ||
      s.contains('fall') ||
      s.contains('timeout') ||
      s.contains('sin respuesta')) {
    return PlcStatus.error;
  }
  if (s.contains('reconect') ||
      s.contains('conectando') ||
      s.contains('connecting') ||
      s.contains('pendiente') ||
      s.contains('inicia')) {
    return PlcStatus.connecting;
  }
  if (s == 'conectado' || s == 'connected' || s == 'online' || s == 'ok') {
    return PlcStatus.connected;
  }
  return PlcStatus.connecting;
}
