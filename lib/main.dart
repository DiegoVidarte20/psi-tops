import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'core/state/plant_controller.dart';
import 'core/state/plc_controller.dart';
import 'core/state/recording_controller.dart';
import 'core/theme/app_theme.dart';
import 'presentation/widgets/app_toast.dart';
import 'presentation/routes/app_routes.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Carga la librería de íconos al arranque: en debug web (DDC) cargarla
  // desde dentro del árbol de widgets desborda la pila (Stack Overflow).
  LucideIcons.menu.codePoint;
  await initializeDateFormatting('es', null); // inicializa locale español
  runApp(const MyApp());
}

class MyApp extends StatefulWidget {
  const MyApp({super.key, this.plcController});

  /// Para tests: un controlador con API/WebSocket simulados. Por defecto se
  /// conecta a la API real (ver ApiConfig). La app lo libera al cerrarse.
  final PlcController? plcController;

  @override
  State<MyApp> createState() => _MyAppState();
}

class _MyAppState extends State<MyApp> {
  // Estado global de PLC (lo usan el sidebar y "Conexión y grabado").
  late final PlcController _plc =
      (widget.plcController ?? PlcController.live())..start();

  // Grabado: qué variables se graban, en el historizador del backend
  // (tabla Plc_VR). `maquina` = nombre corto del PLC ("PLC_1").
  late final _rec = RecordingController(
    api: _plc.api,
    machineOf: (id) => _plc.plc(id)?.machineName ?? id,
  );

  // Estado de planta (líneas, máquinas y su estado) que calcula el backend:
  // lo usan "Vista de planta" y la lista de máquinas del sidebar.
  late final _plant = PlantController(api: _plc.api)..start();

  @override
  void dispose() {
    _plant.dispose();
    _plc.dispose();
    _rec.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      scaffoldMessengerKey: AppToast.messengerKey,
      builder: (context, child) => PlcScope(
        controller: _plc,
        child: RecordingScope(
          controller: _rec,
          child: PlantScope(controller: _plant, child: child!),
        ),
      ),
      title: 'Monitoreo de producción · Planta Tops',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light,
      locale: const Locale('es'),
      supportedLocales: const [Locale('es'), Locale('en')],
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      onGenerateRoute: AppRoutes.generateRoute,
      // Evita que una URL profunda (ej. /maquina/I2A) apile '/', '/maquina', ...
      onGenerateInitialRoutes: (name) => [
        AppRoutes.generateRoute(RouteSettings(name: name)),
      ],
      initialRoute: AppRoutes.plantView,
    );
  }
}
