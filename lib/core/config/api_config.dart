/// Configuración de la API de PLC (FastAPI · Siemens OPC UA / S7comm).
///
/// Se cambia al compilar, sin tocar código:
/// ```
/// flutter run -d chrome --dart-define=API_BASE=http://192.168.1.50:8000
/// flutter run --dart-define=API_KEY=xxxx --dart-define=API_USER=christian
/// flutter run --dart-define=API_USER_ID=1   (usuario que graba)
/// ```
class ApiConfig {
  ApiConfig._();

  static const baseUrl = String.fromEnvironment(
    'API_BASE',
    defaultValue: 'http://161.132.235.184:8000',
  );

  /// Vacío = no se manda X-API-Key (hoy la API la tiene desactivada).
  static const apiKey = String.fromEnvironment('API_KEY');

  /// Va en X-Usuario para la auditoría del backend.
  static const user = String.fromEnvironment(
    'API_USER',
    defaultValue: 'psi_tops',
  );

  /// Usuario (tabla Usuarios) al que se atribuyen las lecturas grabadas.
  /// Fijo hasta que haya login: `--dart-define=API_USER_ID=1`.
  static const userId = int.fromEnvironment('API_USER_ID', defaultValue: 1);

  /// http://host:8000 -> ws://host:8000/ws (https -> wss).
  static Uri wsUri(String base, {String apiKey = ''}) {
    final b = Uri.parse(base);
    return b.replace(
      scheme: b.scheme == 'https' ? 'wss' : 'ws',
      path: '${b.path.replaceAll(RegExp(r'/+$'), '')}/ws',
      queryParameters: apiKey.isEmpty ? null : {'api_key': apiKey},
    );
  }
}
