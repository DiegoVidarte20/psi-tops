/// Error de la API de PLC con un mensaje listo para mostrar al usuario.
class ApiException implements Exception {
  const ApiException(this.message, {this.statusCode});

  final String message;

  /// null = no hubo respuesta (sin red, timeout, CORS...).
  final int? statusCode;

  bool get isNetwork => statusCode == null;

  @override
  String toString() => statusCode == null
      ? 'ApiException: $message'
      : 'ApiException($statusCode): $message';

  /// Saca el mensaje de un cuerpo de FastAPI:
  /// `{"detail": "..."}`, `{"detail": [{"loc":[...],"msg":"..."}]}` (422)
  /// o `{"ok": false, "mensaje": "..."}`.
  static String messageFrom(Object? body, {String fallback = 'Error de la API'}) {
    if (body is Map) {
      final detail = body['detail'];
      if (detail is String && detail.isNotEmpty) return detail;
      if (detail is List && detail.isNotEmpty) {
        return detail.map((e) {
          if (e is Map) {
            final loc = (e['loc'] as List?)
                ?.where((p) => p != 'body')
                .join('.');
            final msg = e['msg'] ?? e.toString();
            return loc == null || loc.isEmpty ? '$msg' : '$loc: $msg';
          }
          return '$e';
        }).join(' · ');
      }
      if (detail is Map) return messageFrom(detail, fallback: fallback);
      for (final k in const ['mensaje', 'message', 'error']) {
        final v = body[k];
        if (v is String && v.isNotEmpty) return v;
      }
    }
    if (body is String && body.trim().isNotEmpty) return body.trim();
    return fallback;
  }
}
