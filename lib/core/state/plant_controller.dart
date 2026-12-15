import 'dart:async';
import 'package:flutter/widgets.dart';
import '../../data/api/api_exception.dart';
import '../../data/api/plc_api.dart';
import '../../data/models/plant_models.dart';

/// Estado de planta en vivo: líneas, máquinas, su estado (en marcha,
/// detenida, sin comunicación, sin origen) y los datos de cada tarjeta.
///
/// Todo lo calcula el backend (`GET /planta/estado`); aquí solo se consulta
/// cada [pollInterval] y se guarda la última respuesta. Si una consulta
/// falla se conserva el último estado recibido y [error] dice por qué, para
/// que la pantalla avise de que lo que se ve ya no es en vivo.
class PlantController extends ChangeNotifier {
  PlantController({
    required this.api,
    this.pollInterval = const Duration(seconds: 2),
  });

  final PlcApi api;
  final Duration pollInterval;

  /// Última respuesta correcta (null = todavía no hubo ninguna).
  PlantState? state;

  /// Error de la última consulta (null = fue bien).
  String? error;

  /// true cuando terminó la primera consulta (bien o con error).
  bool loaded = false;

  Timer? _timer;
  bool _started = false;
  bool _disposed = false;
  bool _busy = false;

  /// Primera consulta y refresco periódico. Se llama una sola vez.
  void start() {
    if (_started || _disposed) return;
    _started = true;
    unawaited(refresh());
    _timer = Timer.periodic(pollInterval, (_) => refresh());
  }

  Future<void> refresh() async {
    if (_disposed || _busy) return;
    _busy = true;
    PlantState? next;
    String? failure;
    try {
      next = await api.plantState();
    } on ApiException catch (e) {
      failure = e.message;
    } catch (_) {
      failure = 'El servidor respondió algo que no se pudo leer.';
    }
    _busy = false;
    if (_disposed) return;
    if (next != null) state = next;
    error = failure;
    loaded = true;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _timer?.cancel();
    super.dispose();
  }
}

/// Da acceso al [PlantController] en toda la app y reconstruye a quien lo use.
class PlantScope extends InheritedNotifier<PlantController> {
  const PlantScope({
    super.key,
    required PlantController controller,
    required super.child,
  }) : super(notifier: controller);

  static PlantController of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<PlantScope>()!.notifier!;

  /// null si no hay [PlantScope] por encima (widgets probados sueltos).
  static PlantController? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<PlantScope>()?.notifier;
}
