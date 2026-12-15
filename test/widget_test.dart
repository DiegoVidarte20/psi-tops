import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:psi_tops/core/theme/app_colors.dart';
import 'package:psi_tops/core/utils/save_file.dart';
import 'package:psi_tops/main.dart';
import 'package:psi_tops/presentation/layout/app_logo.dart';
import 'package:psi_tops/presentation/views/connection/widgets/add_plc_sheet.dart';
import 'package:psi_tops/presentation/views/connection/widgets/live_tags_table.dart';
import 'package:psi_tops/presentation/layout/section_nav.dart';
import 'package:psi_tops/presentation/layout/sidebar.dart';
import 'package:psi_tops/presentation/views/history/widgets/shift_hours_panel.dart';
import 'package:psi_tops/data/api/plc_socket.dart';
import 'package:psi_tops/data/models/plc.dart';
import 'package:psi_tops/data/models/plc_api_models.dart';
import 'package:psi_tops/presentation/views/machine_detail/widgets/shifts_table.dart';
import 'package:psi_tops/presentation/widgets/chip_checkbox.dart';
import 'package:psi_tops/presentation/widgets/date_time_field.dart';

import 'support/fake_plc_api.dart';

/// Ajusta el tamaño de la "pantalla" del test (en px lógicos).
void setScreen(WidgetTester tester, Size size) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
}

/// Carga IBM Plex desde los assets de la app para que los textos midan
/// igual que en el dispositivo (la fuente por defecto de los tests es más ancha).
Future<void> loadAppFonts() async {
  const fonts = {
    'IBMPlexSans': ['Regular', 'Medium', 'SemiBold', 'Bold'],
    'IBMPlexMono': ['Regular', 'Medium', 'SemiBold'],
  };
  for (final e in fonts.entries) {
    final loader = FontLoader(e.key);
    for (final w in e.value) {
      loader.addFont(rootBundle.load('assets/fonts/${e.key}-$w.ttf'));
    }
    await loader.load();
  }
}

/// Texto dentro del sidebar / de la barra de secciones / del drawer.
Finder inSidebar(String text) =>
    find.descendant(of: find.byType(Sidebar), matching: find.text(text));
Finder inSectionNav(String text) =>
    find.descendant(of: find.byType(SectionNav), matching: find.text(text));

void main() {
  setUpAll(loadAppFonts);
  // El grupo "Planta de tops" recuerda si está abierto: cada test parte cerrado.
  setUp(() => Sidebar.plantaOpen.value = false);

  group('Escritorio (1440 x 900)', () {
    testWidgets('muestra sidebar fijo y la vista de planta', (tester) async {
      setScreen(tester, const Size(1440, 900));
      await tester.pumpWidget(MyApp(plcController: testPlc().ctrl));
      await tester.pump();

      // Sidebar fijo: espacio del logo + grupo "Planta de tops" (cerrado)
      expect(find.byIcon(LucideIcons.menu), findsNothing);
      // Ya hay logo (assets/images/logo.png): se muestra la imagen.
      expect(find.byType(AppLogo), findsOneWidget);
      expect(find.text('Su logo aquí'), findsNothing);
      expect(find.text('Monitoreo de\nproducción'), findsNothing);
      expect(inSidebar('Planta de tops'), findsOneWidget);
      expect(inSidebar('Vista de planta'), findsNothing);
      // al abrirlo aparecen las 5 secciones
      await tester.tap(inSidebar('Planta de tops'));
      await tester.pumpAndSettle();
      for (final s in [
        'Vista de planta',
        'Detalle de máquina',
        'Histórico y gráficas',
        'Base de datos',
        'Conexión y grabado',
      ]) {
        // 'Base de datos' también es una fila del estado al pie
        expect(inSidebar(s), s == 'Base de datos' ? findsNWidgets(2) : findsOneWidget);
        expect(inSectionNav(s), findsOneWidget); // barra del contenido
      }

      // Contenido de la vista de planta
      expect(find.text('Estado de planta en tiempo real'), findsOneWidget);
      expect(find.text('EN MARCHA'), findsOneWidget);
      expect(find.text('PRODUCCIÓN DEL TURNO'), findsOneWidget);
      // Las secciones de línea ya no llevan el título "Línea N"
      expect(find.text('Línea 1'), findsNothing);
      expect(find.text('Línea 6'), findsNothing);
      expect(find.text('Integrado 1A'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('navega a otra sección desde el sidebar', (tester) async {
      setScreen(tester, const Size(1440, 900));
      await tester.pumpWidget(MyApp(plcController: testPlc().ctrl));
      await tester.pump();

      await tester.tap(inSidebar('Planta de tops'));
      await tester.pumpAndSettle();
      await tester.tap(inSidebar('Histórico y gráficas'));
      await tester.pumpAndSettle();

      expect(find.text('Exportar selección'), findsOneWidget);
      expect(find.text('Estado de planta en tiempo real'), findsNothing);
      // el grupo sigue abierto en la nueva sección
      expect(inSidebar('Vista de planta'), findsOneWidget);
    });

    testWidgets('navega desde la barra de secciones del contenido', (
      tester,
    ) async {
      setScreen(tester, const Size(1440, 900));
      await tester.pumpWidget(MyApp(plcController: testPlc().ctrl));
      await tester.pump();
      expect(find.text('PLANTA DE TOPS'), findsOneWidget);

      await tester.tap(inSectionNav('Base de datos'));
      await tester.pumpAndSettle();
      expect(find.text('Configuración · Base de datos'), findsOneWidget);
      // la barra está arriba del contenido
      final bar = tester.getRect(find.byType(SectionNav));
      final title = tester.getRect(find.text('Configuración · Base de datos'));
      expect(title.top, greaterThan(bar.bottom));
      expect(tester.takeException(), isNull);
    });

    testWidgets('clic en una máquina abre su detalle', (tester) async {
      setScreen(tester, const Size(1440, 900));
      await tester.pumpWidget(MyApp(plcController: testPlc().ctrl));
      await tester.pump();

      await tester.ensureVisible(find.text('Integrado 2A'));
      await tester.pump();
      await tester.tap(find.text('Integrado 2A'));
      await tester.pumpAndSettle();

      // Lista de máquinas en el sidebar + contenido del detalle
      expect(find.text('MÁQUINAS'), findsOneWidget);
      expect(find.text('Línea 2 · I2A-PLC · 172.16.50.18'), findsOneWidget);
      expect(
        find.text('Estado de máquina · encendido / apagado'),
        findsOneWidget,
      );
    });
  });

  group('Móvil (390 x 844)', () {
    testWidgets('usa header con hamburguesa y oculta el sidebar', (
      tester,
    ) async {
      setScreen(tester, const Size(390, 844));
      await tester.pumpWidget(MyApp(plcController: testPlc().ctrl));
      await tester.pump();

      expect(find.byIcon(LucideIcons.menu), findsOneWidget);
      expect(find.text('Monitoreo de producción'), findsOneWidget);
      expect(find.byType(Sidebar), findsNothing);
      // barra de secciones con scroll horizontal, sin desbordar
      expect(inSectionNav('Vista de planta'), findsOneWidget);
      expect(find.text('Estado de planta en tiempo real'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('el drawer se abre desde la IZQUIERDA y navega', (
      tester,
    ) async {
      setScreen(tester, const Size(390, 844));
      await tester.pumpWidget(MyApp(plcController: testPlc().ctrl));
      await tester.pump();

      await tester.tap(find.byIcon(LucideIcons.menu));
      await tester.pumpAndSettle();

      final drawer = find.byType(Drawer);
      expect(drawer, findsOneWidget);
      expect(tester.getTopLeft(drawer).dx, 0); // pegado al borde izquierdo
      expect(tester.getSize(drawer).width, lessThanOrEqualTo(272));
      // Ya hay logo (assets/images/logo.png): se muestra la imagen.
      expect(find.byType(AppLogo), findsOneWidget);
      expect(find.text('Su logo aquí'), findsNothing);

      await tester.tap(inSidebar('Planta de tops'));
      await tester.pumpAndSettle();
      await tester.tap(inSidebar('Conexión y grabado'));
      await tester.pumpAndSettle();

      expect(find.byType(Drawer), findsNothing);
      expect(find.text('Todavía no hay PLC'), findsOneWidget);
    });

    testWidgets('el botón X cierra el drawer', (tester) async {
      setScreen(tester, const Size(390, 844));
      await tester.pumpWidget(MyApp(plcController: testPlc().ctrl));
      await tester.pump();

      await tester.tap(find.byIcon(LucideIcons.menu));
      await tester.pumpAndSettle();
      await tester.tap(find.byIcon(LucideIcons.x));
      await tester.pumpAndSettle();

      expect(find.byType(Drawer), findsNothing);
      expect(find.text('Estado de planta en tiempo real'), findsOneWidget);
    });
  });

  group('Detalle de máquina', () {
    Future<void> openDetail(
      WidgetTester tester,
      Size size,
      String id, {
      FakePlcServer? server,
    }) async {
      setScreen(tester, size);
      await tester.pumpWidget(MyApp(plcController: testPlc(server).ctrl));
      await tester.pump();
      final nav = tester.state<NavigatorState>(find.byType(Navigator).first);
      nav.pushReplacementNamed('/maquina/$id');
      await tester.pumpAndSettle();
    }

    testWidgets('web: KPIs, gráficas, turnos y variables', (tester) async {
      await openDetail(tester, const Size(1440, 900), 'I1A');

      expect(find.text('En marcha desde 06:12'), findsOneWidget);
      expect(find.text('Línea 1 · I1A-PLC · 172.16.50.14'), findsOneWidget);
      // Recuadros: los del modelo de planta, con su valor y su subtexto.
      expect(find.text('VELOCIDAD DE SALIDA'), findsOneWidget);
      expect(find.text('Promedio del turno 11,8 m/min'), findsOneWidget);
      expect(find.text('HORÓMETRO'), findsOneWidget);
      expect(
        find.text('Estado de máquina · encendido / apagado'),
        findsOneWidget,
      );
      expect(find.text('Velocidad de máquina (m/min)'), findsOneWidget);
      // Sin lecturas guardadas las gráficas lo dicen (no se inventan).
      expect(
        find.text('Sin lecturas guardadas en este rango.'),
        findsNWidgets(2),
      );
      // Turnos: filas y columnas de la máquina; el turno en curso, marcado.
      expect(find.text('Turnos de hoy'), findsOneWidget);
      expect(find.text('06:00 – 14:00 · en curso'), findsOneWidget);
      expect(find.text('HORAS EN MARCHA'), findsOneWidget);
      expect(find.text('Turno total'), findsOneWidget);
      expect(find.text('610 m'), findsOneWidget);
      // Variables: valor actual y tag del PLC de donde sale.
      expect(find.text('Variables monitoreadas'), findsOneWidget);
      expect(find.text('"Bloque de datos_1".PV_VEL_HSC2'), findsOneWidget);
      expect(find.text('Origen: I1A-PLC · 172.16.50.14'), findsOneWidget);
      expect(tester.takeException(), isNull);

      // Columna derecha fija de 340 px a la derecha de las gráficas
      final speed = tester.getRect(find.text('Velocidad de máquina (m/min)'));
      final shifts = tester.getRect(find.text('Turnos de hoy'));
      expect(shifts.left, greaterThan(speed.left + 300));
    });

    testWidgets('botones de rango compactos (web y móvil)', (tester) async {
      for (final size in const [Size(1440, 900), Size(390, 844)]) {
        await openDetail(tester, size, 'I1A');
        final title = tester.getRect(
          find.text('Estado de máquina · encendido / apagado'),
        );
        final b1 = tester.getRect(find.text('1 h'));
        final b24 = tester.getRect(find.text('24 h'));
        // Todos los botones en una sola fila, angostos (no estirados)
        expect(b24.top, b1.top);
        for (final l in const ['1 h', '2 h', '8 h', 'Turno', '24 h']) {
          final btn = find.ancestor(
            of: find.text(l),
            matching: find.byType(AnimatedContainer),
          );
          expect(tester.getSize(btn.first).width, lessThan(100));
        }
        if (size.width >= 1024) {
          // Web: título a la izquierda y botones a la derecha, misma fila
          expect((b1.center.dy - title.center.dy).abs(), lessThan(12));
          expect(b1.left, greaterThan(title.right));
        } else {
          // Móvil: botones debajo del título
          expect(b1.top, greaterThan(title.bottom));
        }
      }
    });

    testWidgets('web: cambia el rango de la gráfica', (tester) async {
      final server = FakePlcServer();
      setScreen(tester, const Size(1440, 900));
      await tester.pumpWidget(MyApp(plcController: testPlc(server).ctrl));
      await tester.pump();
      tester
          .state<NavigatorState>(find.byType(Navigator).first)
          .pushReplacementNamed('/maquina/I1A');
      await tester.pumpAndSettle();

      // Las gráficas piden al servidor las series ya reducidas: el estado
      // por cambios (con los huecos marcados) y las velocidades promediadas.
      Iterable<Map<String, String>> series() => server.requests
          .where((r) => r.url.path == '/historico/serie')
          .map((r) => r.url.queryParameters)
          .where((q) => q['maquina'] == 'I1A');
      expect(
        series().map((q) => q['variable']).toSet(),
        {'estado_maquina', 'vel_salida,vel_alimentacion'},
      );
      final estado = series().firstWhere(
        (q) => q['variable'] == 'estado_maquina',
      );
      expect(estado['agregacion'], 'cambios');
      expect(estado['hueco_s'], '180');
      final before = series().length;

      await tester.tap(find.text('24 h'));
      await tester.pumpAndSettle();
      expect(series().length, before + 2); // vuelve a consultar el rango nuevo
      // "Turno": desde el inicio del turno activo que informa el servidor.
      await tester.tap(find.text('Turno'));
      await tester.pumpAndSettle();
      expect(series().length, before + 4);
      expect(series().last['desde'], endsWith('T00:00:00'));
      await tester.tap(find.text('1 h'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });

    testWidgets('web: con lecturas guardadas dibuja las gráficas', (
      tester,
    ) async {
      await openDetail(
        tester,
        const Size(1440, 900),
        'I1A',
        server: FakePlcServer()..conHistorico = true,
      );
      expect(find.text('Sin lecturas guardadas en este rango.'), findsNothing);
      expect(find.byType(LineChart), findsNWidgets(2));
      // Ventana de 2 h en 24 puntos: uno cada 5 min.
      expect(
        find.text('Promedio cada 5 min · 1\u00A0440 lecturas'),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('web: rompedora muestra sus KPIs propios', (tester) async {
      await openDetail(tester, const Size(1440, 900), 'R2A');
      expect(find.text('VELOCIDAD DE MÁQUINA'), findsOneWidget);
      // Dato "No necesario" del modelo: el recuadro lo dice, sin valor.
      expect(find.text('ESTIRAMIENTO'), findsOneWidget);
      expect(find.text('No disponible en este equipo'), findsOneWidget);
      // Turnos con las columnas de las rompedoras (sin producción).
      expect(find.text('TRABAJO'), findsOneWidget);
      expect(find.text('PRODUCCIÓN'), findsNothing);
      expect(find.text('"Bloque de datos_100".VELOCIDAD_1'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('web: máquina sin PLC no muestra valores', (tester) async {
      await openDetail(tester, const Size(1440, 900), 'R1C');
      expect(find.textContaining('Sin origen'), findsWidgets);
      expect(find.text('Línea 1 · Sin PLC asignado'), findsOneWidget);
      expect(
        find.text('Esta máquina no tiene variables de PLC asignadas.'),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('web: botón Ver histórico abre el histórico de la máquina', (
      tester,
    ) async {
      final server = FakePlcServer()..conHistorico = true;
      await openDetail(tester, const Size(1440, 900), 'R2A', server: server);
      await tester.tap(find.text('Ver histórico'));
      await tester.pumpAndSettle();
      expect(find.text('Histórico y gráficas'), findsWidgets);
      expect(find.text('Exportar selección'), findsOneWidget);
      // Llega con esa máquina marcada y ya consultada.
      expect(
        find.widgetWithText(ChipCheckbox, 'Rompedora 2A'),
        findsOneWidget,
      );
      final resumen = server.requests.lastWhere(
        (r) => r.url.path == '/historico/resumen',
      );
      expect(resumen.url.queryParameters['maquina'], 'R2A');
      expect(tester.takeException(), isNull);
    });

    testWidgets('móvil: todo apilado y sin errores', (tester) async {
      await openDetail(tester, const Size(360, 800), 'I2B');
      expect(find.text('En marcha desde 06:12'), findsOneWidget);
      expect(tester.takeException(), isNull);

      // En móvil la tabla de turnos va debajo de las gráficas
      await tester.scrollUntilVisible(
        find.text('Turnos de hoy'),
        300,
        scrollable: find
            .byWidgetPredicate(
              (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
            )
            .first,
      );
      final speed = tester.getRect(find.text('Velocidad de máquina (m/min)'));
      final shifts = tester.getRect(find.text('Turnos de hoy'));
      expect(shifts.top, greaterThan(speed.top));
      expect(tester.takeException(), isNull);
    });

    testWidgets('máquina inexistente muestra aviso', (tester) async {
      await openDetail(tester, const Size(1440, 900), 'no-existe');
      expect(find.text('Máquina no encontrada'), findsOneWidget);
    });
  });

  group('Histórico y gráficas', () {
    /// Abre la sección. Con [data] el histórico simulado tiene lecturas de
    /// las máquinas con PLC; sin él, la base está vacía.
    Future<FakePlcServer> openHistory(
      WidgetTester tester,
      Size size, {
      bool data = true,
    }) async {
      final server = FakePlcServer()..conHistorico = data;
      setScreen(tester, size);
      await tester.pumpWidget(MyApp(plcController: testPlc(server).ctrl));
      await tester.pump();
      tester
          .state<NavigatorState>(find.byType(Navigator).first)
          .pushReplacementNamed('/historico');
      await tester.pumpAndSettle();
      return server;
    }

    Finder vScroll() => find
        .byWidgetPredicate(
          (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
        )
        .first;

    /// Máquinas de la última consulta de [path] ("I1A,I1B").
    String? lastMachines(FakePlcServer server, String path) => server.requests
        .lastWhere((r) => r.url.path == path)
        .url
        .queryParameters['maquina'];

    const productionTitle = 'Producción por día (m) · Integrado 1A vs 1B';
    const hoursTitle = 'Horas en marcha vs detenida por turno · rango';

    testWidgets('gráfica del rango: acercar, mover y restablecer', (
      tester,
    ) async {
      await openHistory(tester, const Size(1440, 900));
      Future<void> tap(String k) async {
        await tester.ensureVisible(find.byKey(ValueKey(k)));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(ValueKey(k)));
        await tester.pumpAndSettle();
      }

      expect(
        find.text('Rueda del mouse o pellizco para acercar'),
        findsOneWidget,
      );
      await tap('chart-zoom-in');
      await tap('chart-zoom-in');
      expect(find.text('×4.0 · arrastre para moverse'), findsOneWidget);
      // Con zoom, el eje X muestra horas ("26/11 06:00").
      expect(find.textContaining(':00'), findsWidgets);
      await tap('chart-pan-right');
      await tap('chart-zoom-out');
      expect(find.text('×2.0 · arrastre para moverse'), findsOneWidget);
      await tap('chart-reset');
      expect(
        find.text('Rueda del mouse o pellizco para acercar'),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('web: filtros en 6 columnas y cifras del servidor', (
      tester,
    ) async {
      final server = await openHistory(tester, const Size(1440, 900));

      expect(find.text('DESDE'), findsOneWidget);
      expect(find.text('VARIABLE DE LA GRÁFICA'), findsOneWidget);
      expect(find.text('AGRUPACIÓN'), findsOneWidget);
      expect(find.text('MÁQUINAS A GRAFICAR'), findsOneWidget);
      // xl: los 6 campos en una sola fila
      expect(
        tester.getRect(find.text('AGRUPACIÓN')).top,
        tester.getRect(find.text('DESDE')).top,
      );
      // Al abrir se consultan solos los dos integrados de la línea 1, las
      // cinco consultas con las mismas máquinas.
      for (final path in const [
        '/historico/resumen',
        '/historico/produccion-diaria',
        '/historico/horas-turno',
        '/historico/paradas',
        '/historico/serie',
      ]) {
        expect(lastMachines(server, path), 'I1A,I1B', reason: path);
      }
      // La gráfica: la velocidad principal de cada máquina, promediada.
      final serie = server.requests
          .lastWhere((r) => r.url.path == '/historico/serie')
          .url
          .queryParameters;
      expect(serie['variable'], 'vel_salida');
      expect(serie['agregacion'], 'promedio');
      expect(serie['puntos'], '600');

      // Tarjetas: sumas de lo que respondió el servidor (2 × 19 866…). Los
      // miles van con espacio de no separación (\u00A0), como formatNumber.
      expect(find.text('LECTURAS EN EL RANGO'), findsOneWidget);
      expect(find.text('39\u00A0732'), findsOneWidget);
      expect(find.textContaining('32\u00A0088'), findsOneWidget);
      expect(find.text('Integrado 1A + Integrado 1B'), findsOneWidget);
      expect(find.textContaining('media de 2 máquinas'), findsOneWidget);
      expect(find.textContaining('Disponibilidad 95,0 %'), findsOneWidget);
      expect(find.text('PARADAS DETECTADAS'), findsOneWidget);
      expect(find.textContaining('Más larga: 45 min'), findsOneWidget);
      expect(find.text(productionTitle), findsOneWidget);

      await tester.scrollUntilVisible(
        find.text(hoursTitle),
        300,
        scrollable: vScroll(),
      );
      // lg: barras y panel de turnos lado a lado
      final bars = tester.getRect(find.text(productionTitle));
      final hours = tester.getRect(find.text(hoursTitle));
      expect((bars.top - hours.top).abs(), lessThan(4));
      expect(hours.left, greaterThan(bars.right));
      // Paradas una por una, la más larga primero.
      expect(
        find.text('Paradas del rango · de mayor a menor duración'),
        findsOneWidget,
      );
      expect(find.text('45 min'), findsNWidgets(2));
      expect(find.text('20 min'), findsNWidgets(2));
      expect(tester.takeException(), isNull);
    });

    testWidgets('base sin lecturas: lo dice y no inventa nada', (tester) async {
      await openHistory(tester, const Size(1440, 900), data: false);

      expect(
        find.text(
          'Sin lecturas guardadas de «Velocidad principal» en este rango.',
        ),
        findsOneWidget,
      );
      expect(
        find.text('Sin producción registrada en este rango.'),
        findsOneWidget,
      );
      expect(find.text('Sin horas por turno en este rango.'), findsOneWidget);
      expect(
        find.text('No se pudieron calcular las paradas.'),
        findsOneWidget,
      );
      // El motivo que da el servidor, en las tarjetas y en los paneles.
      expect(
        find.textContaining('sin lecturas de estado_maquina en el rango'),
        findsWidgets,
      );
      expect(find.byType(BarChart), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('sin máquinas: Cargar datos muestra error', (tester) async {
      await openHistory(tester, const Size(1440, 900));
      await tester.tap(find.text('Limpiar filtros'));
      await tester.pump();
      await tester.tap(find.text('Cargar datos'));
      await tester.pump();
      expect(
        find.text('Seleccione al menos una máquina para graficar'),
        findsOneWidget,
      );
      await tester.pumpAndSettle(const Duration(seconds: 5));
    });

    testWidgets('cargar otra selección consulta esas máquinas', (tester) async {
      final server = await openHistory(tester, const Size(1440, 900));
      // Se desmarca Integrado 1B: queda solo Integrado 1A.
      await tester.tap(find.widgetWithText(ChipCheckbox, 'Integrado 1B'));
      await tester.pump();
      await tester.tap(find.text('Cargar datos'));
      await tester.pumpAndSettle();
      expect(lastMachines(server, '/historico/resumen'), 'I1A');
      expect(lastMachines(server, '/historico/serie'), 'I1A');
      expect(
        find.text('Producción por día (m) · Integrado 1A'),
        findsOneWidget,
      );
      expect(find.text('19\u00A0866'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('rompedoras: su velocidad y sin producción', (tester) async {
      final server = await openHistory(tester, const Size(1440, 900));
      await tester.tap(find.text('Integrado'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Rompedora').last);
      await tester.pumpAndSettle();
      // Las rompedoras con PLC de la línea; la que no tiene, avisada.
      expect(find.widgetWithText(ChipCheckbox, 'Rompedora 1A'), findsOneWidget);
      expect(
        find.text('Sin PLC asignado (sin histórico): Rompedora 1C'),
        findsOneWidget,
      );
      await tester.tap(find.text('Cargar datos'));
      await tester.pumpAndSettle();

      expect(lastMachines(server, '/historico/resumen'), 'R1A,R1B');
      final serie = server.requests
          .lastWhere((r) => r.url.path == '/historico/serie')
          .url
          .queryParameters;
      expect(serie['variable'], 'vel_maquina');
      // No tienen contadores de producción: se dice, no se pone cero.
      expect(
        find.text('Sin producción registrada en este rango.'),
        findsOneWidget,
      );
      expect(
        find.text(
          'Rompedora 1A: la máquina no tiene contadores de producción '
          'en el modelo',
        ),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('exportar selección: máquinas y rango cargados', (
      tester,
    ) async {
      final saved = <String>[];
      final before = fileSaver;
      fileSaver = (name, bytes, mime) async {
        saved.add(name);
        return true;
      };
      addTearDown(() => fileSaver = before);

      final server = await openHistory(tester, const Size(1440, 900));
      await tester.tap(find.text('Exportar selección'));
      await tester.pumpAndSettle();

      final b = server.lastExport!;
      expect(b['maquinas'], ['I1A', 'I1B']);
      expect(b['desde'], endsWith('T00:00:00'));
      expect(b['hasta'], isNotNull);
      expect(saved.single, endsWith('.xlsx'));
      expect(find.text('Excel exportado'), findsOneWidget);
      await tester.pumpAndSettle(const Duration(seconds: 5));
    });

    testWidgets('móvil: todo apilado y sin errores', (tester) async {
      await openHistory(tester, const Size(390, 844));
      // 1 columna: "Hasta" debajo de "Desde"
      expect(
        tester.getRect(find.text('HASTA')).top,
        greaterThan(tester.getRect(find.text('DESDE')).bottom),
      );
      // Botones Cargar / Limpiar en la misma fila
      await tester.scrollUntilVisible(
        find.text('Limpiar filtros'),
        300,
        scrollable: vScroll(),
      );
      expect(
        tester.getRect(find.text('Cargar datos')).top,
        tester.getRect(find.text('Limpiar filtros')).top,
      );
      await tester.scrollUntilVisible(
        find.text(hoursTitle),
        300,
        scrollable: vScroll(),
      );
      final bars = tester.getRect(find.text(productionTitle));
      final hours = tester.getRect(find.text(hoursTitle));
      expect(hours.top, greaterThan(bars.bottom));
      expect(tester.takeException(), isNull);
    });

    testWidgets('Desde/Hasta alineados con los selects y abren calendario', (
      tester,
    ) async {
      await openHistory(tester, const Size(1440, 900));
      final desde = tester.getRect(
        find
            .descendant(
              of: find.byType(DateTimeField).first,
              matching: find.byType(AnimatedContainer),
            )
            .first,
      );
      final linea = tester.getRect(
        find
            .ancestor(
              of: find.byType(DropdownButton<String>).first,
              matching: find.byType(Container),
            )
            .first,
      );
      expect(desde.height, linea.height);
      expect(desde.top, linea.top);

      await tester.tap(
        find
            .descendant(
              of: find.byType(DateTimeField).first,
              matching: find.byType(AnimatedContainer),
            )
            .first,
      );
      await tester.pumpAndSettle();
      expect(find.byType(DatePickerDialog), findsOneWidget);
      expect(find.text('Cancelar'), findsOneWidget); // en español
      await tester.tap(find.text('Cancelar'));
      await tester.pumpAndSettle();
      expect(find.byType(DatePickerDialog), findsNothing);
    });

    testWidgets('barras verde/roja visibles (horas por turno)', (
      tester,
    ) async {
      await openHistory(tester, const Size(1440, 900));
      Finder bars(Color c) => find.descendant(
        of: find.byType(ShiftHoursPanel),
        matching: find.byWidgetPredicate(
          (w) => w is ColoredBox && w.color == c,
        ),
      );
      // Un tramo en marcha y otro detenida por cada turno (1, 2 y 3).
      expect(bars(AppColors.run), findsNWidgets(3));
      expect(bars(AppColors.stop), findsNWidgets(3));
      for (var i = 0; i < 3; i++) {
        expect(tester.getSize(bars(AppColors.run).at(i)).height, 10);
        expect(tester.getSize(bars(AppColors.stop).at(i)).height, 10);
      }
      // Suma de las dos máquinas: 7,58 + 7,58 y 0,42 + 0,42.
      expect(find.text('15,2 h / 0,8 h'), findsOneWidget);
    });
  });

  testWidgets('barra de disponibilidad visible (detalle de máquina)', (
    tester,
  ) async {
    setScreen(tester, const Size(1440, 900));
    await tester.pumpWidget(MyApp(plcController: testPlc().ctrl));
    await tester.pump();
    tester
        .state<NavigatorState>(find.byType(Navigator).first)
        .pushReplacementNamed('/maquina/I1A');
    await tester.pumpAndSettle();
    final run = find.descendant(
      of: find.byType(ShiftsTable),
      matching: find.byWidgetPredicate(
        (w) => w is ColoredBox && w.color == AppColors.run,
      ),
    );
    expect(tester.getSize(run).height, 8);
  });

  group('Base de datos', () {
    /// Abre la sección con lecturas simuladas en Plc_VR ([server]).
    Future<FakePlcServer> openDb(
      WidgetTester tester,
      Size size, [
      FakePlcServer? server,
    ]) async {
      final s = server ?? dbServer();
      setScreen(tester, size);
      await tester.pumpWidget(MyApp(plcController: testPlc(s).ctrl));
      await tester.pump();
      tester
          .state<NavigatorState>(find.byType(Navigator).first)
          .pushReplacementNamed('/base-datos');
      await tester.pumpAndSettle();
      return s;
    }

    Finder vScroll() => find
        .byWidgetPredicate(
          (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
        )
        .first;

    Future<void> showPager(WidgetTester tester) => tester.scrollUntilVisible(
      find.text('Filas por página'),
      300,
      scrollable: vScroll(),
    );

    /// Parámetros de la última consulta a GET /plc-vr (hay otras llamadas,
    /// como el estado del grabado, entre medio).
    Map<String, String> lastQuery(FakePlcServer s) => s.requests
        .lastWhere((r) => r.url.path == '/plc-vr')
        .url
        .queryParameters;

    // dbServer(): 60 lecturas de hoy (PLC_1, 2 variables alternadas).
    const total = '60 registros filtrados';

    testWidgets('web: filtros (sin Línea) + tabla con lecturas de Plc_VR', (
      tester,
    ) async {
      await openDb(tester, const Size(1440, 900));
      expect(find.text('Filtros de consulta'), findsOneWidget);
      expect(find.text('Tabla de registros'), findsOneWidget);
      expect(find.text('LÍNEA'), findsNothing);
      expect(find.text('Línea'), findsNothing);
      expect(find.textContaining('$total · mostrando 1 – 25'), findsOneWidget);
      // La más nueva primero, con su máquina y turno.
      expect(find.text('60'), findsWidgets);
      expect(find.text('PLC_1'), findsWidgets);
      expect(find.text('Turno 1'), findsWidgets); // columna Turno
      // Resumen real de abajo.
      expect(find.text('Datos guardados (Plc_VR)'), findsOneWidget);
      expect(find.text('Conectada'), findsOneWidget);
      // xl: columna izquierda de 280 px a la izquierda de la tabla
      final filters = tester.getRect(find.text('Filtros de consulta'));
      final table = tester.getRect(find.text('Tabla de registros'));
      expect(table.left, greaterThan(filters.left + 270));
      expect((table.top - filters.top).abs(), lessThan(4));
      expect(tester.takeException(), isNull);
    });

    testWidgets('paginación del servidor y filas por página', (tester) async {
      final server = await openDb(tester, const Size(1440, 900));
      await showPager(tester);
      // 60 / 25 = 3 páginas
      expect(find.text('3'), findsWidgets);
      await tester.tap(find.bySemanticsLabel('Página siguiente'));
      await tester.pumpAndSettle();
      expect(find.textContaining('mostrando 26 – 50'), findsOneWidget);
      expect(lastQuery(server)['pagina'], '2');

      await tester.tap(find.byType(DropdownButton<int>).last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('100').last);
      await tester.pumpAndSettle();
      expect(find.textContaining('mostrando 1 – 60'), findsOneWidget);
      expect(lastQuery(server)['limite'], '100');
      expect(tester.takeException(), isNull);
    });

    testWidgets('filtrar por variable consulta a la API', (tester) async {
      final server = await openDb(tester, const Size(1440, 900));
      await tester.tap(find.text('Todas las variables').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Data.Real32.1.Value').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Aplicar filtros'));
      await tester.pumpAndSettle();
      expect(find.textContaining('30 registros filtrados'), findsOneWidget);
      final q = lastQuery(server);
      expect(q['variable'], 'Data.Real32.1.Value');
      expect(q['desde'], isNotNull);
      await tester.pumpAndSettle(const Duration(seconds: 5));
    });

    testWidgets('orden: más antiguos primero (desde el registro 1)', (
      tester,
    ) async {
      final server = await openDb(tester, const Size(1440, 900));
      expect(lastQuery(server)['orden'], 'desc');
      expect(find.textContaining('más nuevos primero'), findsWidgets);

      // Clic en el encabezado ID invierte el orden.
      await tester.tap(find.bySemanticsLabel(RegExp('Ordenar por id')));
      await tester.pumpAndSettle();
      expect(lastQuery(server)['orden'], 'asc');
      expect(lastQuery(server)['pagina'], '1');
      expect(find.textContaining('más antiguos primero'), findsWidgets);
      // La primera fila es la 1.
      final ids = tester
          .widgetList<Text>(find.text('1'))
          .where((t) => t.style?.fontFamily?.contains('Mono') ?? false);
      expect(ids, isNotEmpty);
      expect(tester.takeException(), isNull);
    });

    testWidgets('exportar a Excel con los filtros aplicados', (tester) async {
      final saved = <String>[];
      final before = fileSaver;
      fileSaver = (name, bytes, mime) async {
        saved.add(name);
        return true;
      };
      addTearDown(() => fileSaver = before);

      final server = await openDb(tester, const Size(1440, 900));
      await tester.tap(find.text('Todas las variables').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Data.Real32.1.Value').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Aplicar filtros'));
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.byKey(const ValueKey('db-export')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('db-export')));
      await tester.pumpAndSettle();

      final b = server.lastExport!;
      expect(b['variables'], ['Data.Real32.1.Value']);
      expect(b['desde'], isNotNull);
      expect(b['hasta'], isNotNull);
      expect(b['titulo'], contains('Data.Real32.1.Value'));
      expect(saved.single, startsWith('psi_top_'));
      expect(saved.single, endsWith('.xlsx'));
      expect(find.text('Excel exportado'), findsOneWidget);
      await tester.pumpAndSettle(const Duration(seconds: 5));
    });

    testWidgets('las columnas marcadas son las de la tabla', (tester) async {
      await openDb(tester, const Size(1440, 900));
      expect(find.text('DB_OPCUA_Test.Data.Real32.1.Value'), findsNothing);
      // La casilla queda por debajo de los 900 px: hay que traerla a la vista.
      await tester.ensureVisible(find.text('Tag del PLC'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Tag del PLC'));
      await tester.pumpAndSettle();
      expect(find.text('DB_OPCUA_Test.Data.Real32.1.Value'), findsWidgets);
      expect(tester.takeException(), isNull);
    });

    testWidgets('tocar un tag filtra por su máquina y variable', (
      tester,
    ) async {
      final server = await openDb(tester, const Size(1440, 900));
      // La casilla y luego la fila quedan fuera de los 900 px: a la vista.
      await tester.ensureVisible(find.text('Tag del PLC'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Tag del PLC'));
      await tester.pumpAndSettle();
      final tag = find.text('DB_OPCUA_Test.Data.Real32.1.Value').first;
      await tester.ensureVisible(tag);
      await tester.pumpAndSettle();
      await tester.tap(tag);
      await tester.pumpAndSettle();
      final q = lastQuery(server);
      expect(q['maquina'], 'PLC_1');
      expect(q['variable'], 'Data.Real32.1.Value');
      expect(find.textContaining('30 registros filtrados'), findsOneWidget);
      expect(
        find.text('Filtrado por DB_OPCUA_Test.Data.Real32.1.Value'),
        findsOneWidget,
      );
      await tester.pumpAndSettle(const Duration(seconds: 5));
    });

    testWidgets('los filtros se conservan al ir a otra sección y volver', (
      tester,
    ) async {
      await openDb(tester, const Size(1440, 900));
      await tester.tap(find.text('Todas las variables').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Data.Real32.1.Value').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Aplicar filtros'));
      await tester.pumpAndSettle();
      expect(find.textContaining('30 registros filtrados'), findsOneWidget);

      final nav = tester.state<NavigatorState>(find.byType(Navigator).first);
      nav.pushReplacementNamed('/historico');
      await tester.pumpAndSettle();
      nav.pushReplacementNamed('/base-datos');
      await tester.pumpAndSettle();
      expect(find.textContaining('30 registros filtrados'), findsOneWidget);
      expect(find.text('Data.Real32.1.Value'), findsWidgets); // en el filtro
      await tester.pumpAndSettle(const Duration(seconds: 5));
    });

    testWidgets('variable: ventana con buscador en vez de lista larga', (
      tester,
    ) async {
      await openDb(tester, const Size(1440, 900));
      await tester.tap(find.text('Todas las variables').first);
      await tester.pumpAndSettle();
      expect(find.text('Elegir variable'), findsOneWidget);
      await tester.enterText(
        find.byKey(const ValueKey('search-select-q')),
        'real32.1',
      );
      await tester.pumpAndSettle();
      // Solo dentro de la ventana: la tabla de detrás sigue mostrando ambas.
      expect(
        find.descendant(
          of: find.byType(Dialog),
          matching: find.text('Data.Real32.0.Value'),
        ),
        findsNothing,
      );
      expect(find.text('1 de 2'), findsOneWidget);
      await tester.tap(find.text('Data.Real32.1.Value').last);
      await tester.pumpAndSettle();
      expect(find.text('Elegir variable'), findsNothing);
      expect(find.text('Data.Real32.1.Value'), findsWidgets); // campo + tabla
      expect(tester.takeException(), isNull);
    });

    testWidgets('búsqueda sin resultados muestra aviso', (tester) async {
      await openDb(tester, const Size(1440, 900));
      await tester.enterText(find.byType(TextField), 'zzz-no-existe');
      await tester.pumpAndSettle();
      expect(
        find.text('Ninguna fila de esta página coincide con «zzz-no-existe».'),
        findsOneWidget,
      );
    });

    testWidgets('API caída: la tabla dice por qué', (tester) async {
      final s = dbServer()..down = true;
      await openDb(tester, const Size(1440, 900), s);
      expect(find.textContaining('No se pudo consultar la base'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('pestañas de configuración', (tester) async {
      await openDb(tester, const Size(1440, 900));
      await tester.tap(find.text('Usuarios'));
      await tester.pumpAndSettle();
      // Los de la tabla Usuarios de la base (GET /usuarios), no en duro.
      expect(find.text('Admin Planta'), findsOneWidget);
      expect(find.text('03/11/2026 09:41'), findsOneWidget);
      await tester.tap(find.text('Turnos'));
      await tester.pumpAndSettle();
      expect(find.text('Crear turno'), findsOneWidget);
      expect(find.text('Reporte'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('variables por máquina: datos de Plc_VR y abrir lecturas', (
      tester,
    ) async {
      final server = await openDb(tester, const Size(1440, 900));
      await tester.tap(find.text('Variables por máquina'));
      await tester.pumpAndSettle();
      expect(find.text('Variables guardadas por máquina'), findsOneWidget);
      expect(find.text('Data.Real32.0.Value'), findsOneWidget);
      expect(find.text('DB_OPCUA_Test.Data.Real32.1.Value'), findsOneWidget);
      expect(find.text('Float'), findsWidgets);
      expect(find.text('30'), findsWidgets); // lecturas de cada variable
      expect(find.text('DB_DATA.VEL_SALIDA'), findsNothing); // ya no en duro

      // La flecha abre Base de datos filtrada por esa variable.
      await tester.tap(
        find.byKey(const ValueKey('vars-open|Data.Real32.1.Value')),
      );
      await tester.pumpAndSettle();
      expect(find.text('Tabla de registros'), findsOneWidget);
      expect(lastQuery(server)['variable'], 'Data.Real32.1.Value');
      expect(find.textContaining('30 registros filtrados'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('turnos: crear, editar y eliminar con la API', (tester) async {
      final server = await openDb(tester, const Size(1440, 900));
      await tester.tap(find.text('Turnos'));
      await tester.pumpAndSettle();
      // El de dbServer(), con sus horas reales.
      expect(find.text('Turno 1'), findsOneWidget);
      // Está cerrado en la base: no se puede elegir al grabar.
      expect(find.text('Inactivo'), findsOneWidget);

      // Crear
      await tester.tap(find.byKey(const ValueKey('shift-new')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).last, 'Turno 2');
      await tester.tap(find.byKey(const ValueKey('shift-save')));
      await tester.pumpAndSettle();
      expect(server.turnos, hasLength(2));
      final t2 = server.turnos.last;
      expect(t2['turno'], 'Turno 2');
      expect(t2['estado'], 'abierto');
      expect(t2['inicio'], endsWith('T06:00:00'));
      expect(t2['fin'], endsWith('T14:00:00'));
      expect(find.text('Turno 2'), findsOneWidget);

      // Editar
      await tester.tap(find.byKey(ValueKey('shift-edit|${t2['id']}')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).last, 'Turno 3');
      await tester.tap(find.byKey(const ValueKey('shift-save')));
      await tester.pumpAndSettle();
      expect(server.turnos.last['turno'], 'Turno 3');

      // Eliminar (pide confirmación)
      await tester.tap(find.byKey(ValueKey('shift-del|${t2['id']}')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Eliminar'));
      await tester.pumpAndSettle(const Duration(seconds: 5));
      expect(server.turnos, hasLength(1));
      // Ya no está en la tabla (el aviso "Turno eliminado" sí lo nombra).
      expect(
        find.descendant(of: find.byType(Table), matching: find.text('Turno 3')),
        findsNothing,
      );
    });

    testWidgets('móvil: apilado, tabla con scroll y paginación', (
      tester,
    ) async {
      await openDb(tester, const Size(390, 844));
      await showPager(tester);
      final filters = tester.getRect(find.text('Filtros de consulta'));
      final table = tester.getRect(find.text('Tabla de registros'));
      expect(table.top, greaterThan(filters.bottom));
      await tester.tap(find.bySemanticsLabel('Página siguiente'));
      await tester.pumpAndSettle();
      expect(find.textContaining('mostrando 26 – 50'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('Conexión y grabado', () {
    /// Abre la sección con una API simulada ([server]).
    Future<FakePlcSocket> openConn(
      WidgetTester tester,
      Size size, [
      FakePlcServer? server,
    ]) async {
      setScreen(tester, size);
      final t = testPlc(server);
      await tester.pumpWidget(MyApp(plcController: t.ctrl));
      await tester.pump();
      tester
          .state<NavigatorState>(find.byType(Navigator).first)
          .pushReplacementNamed('/conexion');
      await tester.pumpAndSettle();
      return t.socket;
    }

    Future<void> settle(WidgetTester tester) async {
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pumpAndSettle();
    }

    testWidgets('sin PLC: estado vacío con botón para agregar', (tester) async {
      await openConn(tester, const Size(1440, 900));
      expect(find.text('Todavía no hay PLC'), findsOneWidget);
      expect(find.text('Agregar el primer PLC'), findsOneWidget);
      expect(inSidebar('0 / 0'), findsOneWidget); // sidebar
      expect(find.text('En línea'), findsWidgets); // servidor (WS simulado)
      expect(tester.takeException(), isNull);
    });

    testWidgets('web: los 2 S7-1500 con estado y variables', (tester) async {
      await openConn(tester, const Size(1440, 900), demoServer());
      expect(find.text('PLC Siemens'), findsOneWidget);
      expect(inSidebar('1 / 2'), findsOneWidget); // sidebar
      // lista sin nombre: IP de título y familia · tags debajo
      expect(find.text('S7-1500 · 4 tags'), findsOneWidget);
      expect(find.text('S7-1500 · 1 tags'), findsOneWidget);
      expect(find.text('Desconectado'), findsOneWidget);
      // detalle del primero (CPU 1516) a la derecha de la lista
      expect(find.text('opc.tcp://192.168.0.1:4840'), findsOneWidget);
      expect(find.text('CPU 1516-3 PN/DP'), findsOneWidget);
      expect(find.text('S7-1500'), findsOneWidget);
      expect(find.text('subscription · 1000 ms'), findsOneWidget);
      expect(find.text('94\u00A0894'), findsOneWidget); // miles con \u00A0
      final list = tester.getRect(find.text('PLC Siemens'));
      final detail = tester.getRect(find.textContaining('Variables del PLC'));
      expect(detail.left, greaterThan(list.left + 350));
      // variables: DB -> sueltas, estructuras y arrays (matriz)
      // La fila del DB lleva su nombre y, en la misma línea, el resumen.
      expect(find.textContaining('DB_OPCUA_Test  · '), findsOneWidget);
      expect(find.text('var_plc2'), findsOneWidget);
      expect(find.text('1\u00A0200'), findsOneWidget);
      expect(find.text('InitDone'), findsOneWidget); // estructura Data
      expect(find.text('ON'), findsOneWidget);
      expect(find.text('Data.Real32'), findsOneWidget); // array
      expect(find.text('VALUE'), findsOneWidget); // columna = campo
      expect(find.text('PERIOD'), findsOneWidget);
      expect(find.text('[0]'), findsOneWidget); // fila = elemento
      expect(find.text('22,5'), findsOneWidget);
      // La matriz se ve de verdad (filas con alto, no de 0 px).
      expect(tester.getSize(find.text('22,5')).height, greaterThan(10));
      expect(tester.getSize(find.text('VALUE')).height, greaterThan(10));
      expect(find.text('500 ms'), findsOneWidget);
      // plegar el array oculta su matriz
      await tester.ensureVisible(find.text('Data.Real32'));
      await tester.pump();
      await tester.tap(find.text('Data.Real32'));
      await tester.pump();
      expect(find.text('22,5'), findsNothing);
      // filtro por tipo
      await tester.ensureVisible(find.textContaining('Booleanos'));
      await tester.pump();
      await tester.tap(find.textContaining('Booleanos'));
      await tester.pump();
      expect(find.text('var_plc2'), findsNothing);
      expect(find.text('InitDone'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('con muchos tags las estructuras arrancan plegadas', (
      tester,
    ) async {
      final server = FakePlcServer(
        plcs: [demoServer().plcs.first],
        tags: [
          for (var i = 0; i < 70; i++)
            apiTag(
              '192.168.0.1',
              'DB_OPCUA_Test.Data.Motor.$i.Speed',
              i * 1.5,
              'Float',
            ),
        ],
      );
      await openConn(tester, const Size(1440, 900), server);
      // 70 elementos = un array plegado, no 70 grupos
      expect(find.text('Data.Motor'), findsOneWidget);
      expect(find.text('SPEED'), findsNothing);
      await tester.tap(find.text('Abrir todo'));
      await tester.pump();
      expect(find.text('SPEED'), findsOneWidget);
      // orden natural y solo los 10 primeros
      expect(find.text('[9]'), findsOneWidget);
      expect(find.text('[10]'), findsNothing);
      // el botón queda debajo del borde de la pantalla: primero scroll
      await tester.ensureVisible(find.text('Mostrar los 70'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Mostrar los 70'));
      await tester.pump();
      expect(find.text('[69]'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('celular: sin scroll interno, se llega al botón "Ver los N"', (
      tester,
    ) async {
      final server = FakePlcServer(
        plcs: [demoServer().plcs.first],
        tags: [
          for (var i = 0; i < 20; i++) ...[
            apiTag('192.168.0.1', 'DB_OPCUA_Test.Data.Alarm.$i.Active', i == 0, 'Boolean'),
            apiTag('192.168.0.1', 'DB_OPCUA_Test.Data.Alarm.$i.Code', 1001 + i, 'UInt16'),
            apiTag('192.168.0.1', 'DB_OPCUA_Test.Data.Alarm.$i.Severity', 500, 'UInt16'),
            apiTag('192.168.0.1', 'DB_OPCUA_Test.Data.Alarm.$i.Text', 'Alarma REAL32 por valor alto $i', 'STRING'),
          ],
        ],
      );
      await openConn(tester, const Size(390, 844), server);
      // En celular la tabla no tiene caja con scroll propio.
      expect(
        find.descendant(
          of: find.byType(LiveTagsTable),
          matching: find.byType(ListView),
        ),
        findsNothing,
      );
      await tester.ensureVisible(find.text('Data.Alarm'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Data.Alarm'));
      await tester.pumpAndSettle();
      // El texto de la alarma va a todo el ancho de la tarjeta.
      final text = find.text('Alarma REAL32 por valor alto 0');
      expect(text, findsOneWidget);
      final card = tester.getRect(find.text('[0]'));
      expect(tester.getSize(text).width, greaterThan(200));
      expect(tester.getRect(text).left, closeTo(card.left, 2));
      // La página baja hasta el botón y se puede tocar.
      await tester.ensureVisible(find.text('Ver los 20 elementos'));
      await tester.pumpAndSettle();
      expect(
        tester.getRect(find.text('Ver los 20 elementos')).bottom,
        lessThanOrEqualTo(844),
      );
      await tester.tap(find.text('Ver los 20 elementos'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('[19]'));
      await tester.pumpAndSettle();
      expect(tester.getRect(find.text('[19]')).bottom, lessThanOrEqualTo(844));
      expect(tester.takeException(), isNull);
    });

    testWidgets('grabado: marcar variables, iniciar, grabar y detener', (
      tester,
    ) async {
      final server = demoServer()..addShift('Turno 1');
      await openConn(tester, const Size(1440, 900), server);
      expect(find.text('Marque las variables que quiere grabar'), findsOneWidget);
      expect(find.text('Detenido'), findsWidgets); // tarjeta + sidebar

      Future<void> tapKey(String k) async {
        await tester.ensureVisible(find.byKey(ValueKey(k)));
        await tester.pump();
        await tester.tap(find.byKey(ValueKey(k)));
        await tester.pump();
      }

      // Una variable suelta…
      await tapKey('rec|DB_OPCUA_Test.var_plc2');
      expect(find.text('1 variable lista · 1 PLC'), findsOneWidget);
      expect(find.text('1 a grabar'), findsOneWidget); // lista de PLC
      // …y la columna Value del array en todos sus elementos.
      await tapKey('rec-col|Data.Real32|Value');
      expect(find.text('2 variables listas · 1 PLC'), findsOneWidget);
      expect(find.text('2 / 4'), findsOneWidget); // fila del DB

      // Iniciar -> diálogo con el resumen -> Iniciar
      await tapKey('rec-start');
      await tester.pumpAndSettle();
      expect(find.text('QUÉ SE VA A GRABAR'), findsOneWidget);
      // Se elige el turno (en vez de escribir un nombre).
      expect(find.text('Turno 1 · 06:00 – 14:00'), findsOneWidget);
      expect(find.text('Data.Real32'), findsWidgets);
      await tester.tap(find.byKey(const ValueKey('rec-confirm')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('GRABANDO · TURNO 1'), findsOneWidget);
      expect(server.hist['id_turnos'], 1);
      expect(find.text('Grabado iniciado'), findsOneWidget);
      expect(find.text('● 2 grabando'), findsOneWidget);

      // Se subió la selección al historizador y empezó a guardar en la BD.
      expect(server.hist['activo'], isTrue);
      expect((server.hist['tags'] as List), hasLength(2));
      expect(server.hist['modo'], 'muestreo');
      // Los registros guardados vienen del turno (se consulta cada 2 s).
      server.addReadings(6);
      await tester.pump(const Duration(seconds: 2));
      await tester.pump();
      expect(find.textContaining('6 registros'), findsOneWidget);

      // Mientras graba, la selección está bloqueada.
      expect(
        find.textContaining('La selección está bloqueada'),
        findsOneWidget,
      );
      await tapKey('rec|DB_OPCUA_Test.var_plc2');
      expect(find.text('● 2 grabando'), findsOneWidget);

      // Detener (pide confirmación)
      await tapKey('rec-stop');
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.text('Detener'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('Grabado detenido'), findsOneWidget); // aviso
      expect(server.hist['activo'], isFalse);
      // El turno queda abierto para volver a usarlo.
      expect(server.turnos.single['estado'], 'abierto');
      expect(find.text('2 variables listas · 1 PLC'), findsOneWidget);
      expect(find.text('2 a grabar'), findsOneWidget); // la selección queda
      expect(tester.takeException(), isNull);
    });

    testWidgets('valores y estados nuevos llegan por el WebSocket', (
      tester,
    ) async {
      final socket = await openConn(
        tester,
        const Size(1440, 900),
        demoServer(),
      );
      socket.emit(
        SocketValue(
          LiveTag(
            plcId: '192.168.0.1',
            name: 'DB_OPCUA_Test.Data.Real32.0.Value',
            value: 48.75,
            timestamp: DateTime(2026, 10, 22, 10, 30, 5),
          ),
        ),
      );
      await settle(tester);
      expect(find.text('48,75'), findsOneWidget);
      expect(find.text('10:30:05'), findsOneWidget);

      socket.emit(
        const SocketStatus('192.168.0.3', PlcStatus.connected, 'conectado'),
      );
      await settle(tester);
      expect(inSidebar('2 / 2'), findsOneWidget);

      socket.emit(const SocketPlcRemoved('192.168.0.3'));
      await settle(tester);
      expect(find.text('192.168.0.3'), findsNothing);
      expect(inSidebar('1 / 1'), findsOneWidget);
    });

    testWidgets('PLC desconectado muestra el motivo', (tester) async {
      await openConn(tester, const Size(1440, 900), demoServer());
      await tester.tap(find.text('192.168.0.3'));
      await settle(tester);
      expect(find.text('Sin respuesta del servidor OPC UA'), findsOneWidget);
      expect(find.text('opc.tcp://192.168.0.3:4840'), findsOneWidget);
      expect(find.text('CPU 1511T-1 PN'), findsOneWidget);
      expect(find.text('Sin datos: el PLC no está conectado'), findsOneWidget);
    });

    testWidgets('agregar S7-1500: identificar + OPC UA', (tester) async {
      final server = FakePlcServer();
      await openConn(tester, const Size(1440, 900), server);
      await tester.tap(find.text('Agregar PLC'));
      await tester.pumpAndSettle();
      expect(find.text('Dirección IP del PLC'.toUpperCase()), findsOneWidget);

      await tester.enterText(find.byType(TextField).first, '192.168.0.10');
      await tester.tap(find.text('Identificar'));
      await settle(tester);
      expect(find.text('CPU 1516-3 PN/DP'), findsOneWidget);
      expect(find.text('RUN'), findsOneWidget);

      await tester.tap(find.text('Agregar PLC').last);
      await settle(tester);
      expect(server.lastAdd, {
        'host': '192.168.0.10',
        'transporte': 'opcua',
        'puerto': 4840,
      });
      expect(find.byType(Dialog), findsNothing);
      expect(find.text('PLC agregado'), findsOneWidget); // toast
      expect(find.text('opc.tcp://192.168.0.10:4840'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('agregar S7-1200: pegar de TIA, nº de DB y S7comm', (
      tester,
    ) async {
      final server = FakePlcServer();
      await openConn(tester, const Size(1440, 900), server);
      await tester.tap(find.text('Agregar PLC'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).first, '192.168.0.20');
      await tester.tap(find.text('S7comm (102)'));
      await tester.pumpAndSettle();

      final paste = find.widgetWithText(
        TextField,
        'Pegue aquí las filas copiadas del DB…',
      );
      await tester.ensureVisible(paste);
      await tester.enterText(paste, 'Temperatura\tReal\t22.0\nMotor_1\tBool\tfalse');
      await tester.pump(const Duration(milliseconds: 800));
      await settle(tester);
      expect(find.text('DB_Datos'), findsOneWidget);
      expect(find.text('2/2'), findsOneWidget);
      // Falta el nº de DB: no deja agregar
      expect(find.text('Falta el número de DB de «DB_Datos»'), findsOneWidget);

      final db = find.widgetWithText(TextField, '?');
      await tester.ensureVisible(db);
      await tester.enterText(db, '1');
      await tester.pumpAndSettle();
      expect(find.text('Falta el número de DB de «DB_Datos»'), findsNothing);

      await tester.tap(find.text('Agregar PLC').last);
      await settle(tester);
      expect(server.lastAdd?['transporte'], 's7comm');
      expect(server.lastAdd?['slot'], 1);
      expect(
        server.lastAdd?['s7_tags'],
        'Temperatura;DB1;0;REAL\nMotor_1;DB1;30.0;BOOL',
      );
      expect(find.byType(Dialog), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('agregar S7-300 por gateway EtherNet/IP, enlazado al modelo', (
      tester,
    ) async {
      final server = FakePlcServer();
      await openConn(tester, const Size(1440, 900), server);
      await tester.tap(find.text('Agregar PLC'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).first, '172.16.50.30');
      await tester.tap(find.text('EtherNet/IP (44818)'));
      await settle(tester);
      expect(
        find.text('Dirección IP del gateway'.toUpperCase()),
        findsOneWidget,
      );
      // Sin la lista de variables no deja agregar.
      expect(find.text('Escriba las variables del bloque'), findsOneWidget);

      // Identificar le pregunta al gateway, no a la CPU.
      await tester.tap(find.text('Identificar'));
      await settle(tester);
      expect(find.text('Anybus X-gateway'), findsOneWidget);

      // Al elegir el PLC del modelo, la lista sale con los nombres que el
      // modelo busca (los de sus tags de TIA).
      const lista = 'ESTADO_MAQUINA;IN;0;UINT\nVELOCIDAD_1;IN;2;UINT';
      await tester.ensureVisible(find.text('Ninguno · PLC suelto'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Ninguno · PLC suelto'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('R3A-PLC · S7-300 · R3A, R3B').last);
      await settle(tester);
      final tags = find.descendant(
        of: find.byKey(const ValueKey('enip-tags')),
        matching: find.byType(TextField),
      );
      expect(tester.widget<TextField>(tags).controller!.text, lista);
      expect(find.text('Escriba las variables del bloque'), findsNothing);

      // El bloque crudo, para comprobar posiciones con el equipo delante.
      await tester.ensureVisible(find.byKey(const ValueKey('enip-read')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('enip-read')));
      await settle(tester);
      expect(find.text('Hex: 00 01 01 63 04 B0 00 2A'), findsOneWidget);
      expect(find.text('UInt: 1 · 355 · 1200 · 42'), findsOneWidget);

      await tester.tap(find.text('Agregar PLC').last);
      await settle(tester);
      // Va por el modelo de planta: queda con su gateway y dado de alta.
      final plc = server.plantaPlcs.single;
      expect(plc['host'], '172.16.50.30');
      expect(plc['transporte'], 'ethernetip');
      expect(plc['enip_tags'], lista);
      expect(plc['enip'], {
        'modo': 'explicito',
        'entrada': 100,
        'salida': 150,
        'orden_bytes': 'big',
      });
      expect(plc['dado_de_alta'], isTrue);
      expect(server.lastAdd, isNull); // no pasó por POST /plcs
      expect(find.byType(Dialog), findsNothing);
      expect(find.text('PLC agregado'), findsOneWidget); // toast
      expect(server.plcs.single['plc_id'], '172.16.50.30');
      expect(tester.takeException(), isNull);
    });

    testWidgets('EtherNet/IP suelto: comprobar la lista y POST /plcs', (
      tester,
    ) async {
      final server = FakePlcServer()..plantaPlcs.clear();
      await openConn(tester, const Size(1440, 900), server);
      await tester.tap(find.text('Agregar PLC'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).first, '172.16.50.31');
      await tester.tap(find.text('EtherNet/IP (44818)'));
      await settle(tester);
      // Sin PLC del modelo pendientes no se ofrece enlazar.
      expect(find.text('Ninguno · PLC suelto'), findsNothing);

      final tags = find.descendant(
        of: find.byKey(const ValueKey('enip-tags')),
        matching: find.byType(TextField),
      );
      await tester.ensureVisible(tags);
      await tester.enterText(tags, 'estado;IN;0;UINT\nvel;IN;2;UINT;0.1');
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Comprobar la lista'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Comprobar la lista'));
      await settle(tester);
      expect(
        find.text('2 variables · entrada 4 bytes · salida 0 bytes'),
        findsOneWidget,
      );

      await tester.tap(find.text('Agregar PLC').last);
      await settle(tester);
      expect(server.lastAdd, {
        'host': '172.16.50.31',
        'transporte': 'ethernetip',
        'enip_tags': 'estado;IN;0;UINT\nvel;IN;2;UINT;0.1',
        'enip': {
          'modo': 'explicito',
          'entrada': 100,
          'salida': 150,
          'orden_bytes': 'big',
        },
      });
      expect(find.byType(Dialog), findsNothing);
      expect(find.text('enip://172.16.50.31:44818'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('quitar un PLC pide confirmación', (tester) async {
      final server = demoServer();
      await openConn(tester, const Size(1440, 900), server);
      await tester.tap(find.text('Quitar'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Quitar PLC'));
      await settle(tester);
      expect(server.plcs.map((p) => p['plc_id']), ['192.168.0.3']);
      expect(find.text('opc.tcp://192.168.0.1:4840'), findsNothing);
      expect(find.text('PLC quitado'), findsOneWidget);
    });

    testWidgets('API caída: aviso con Reintentar', (tester) async {
      await openConn(
        tester,
        const Size(1440, 900),
        FakePlcServer()..down = true,
      );
      // En el aviso de arriba y también en la tarjeta de grabado.
      expect(find.textContaining('No se pudo conectar con la API'), findsWidgets);
      expect(find.text('Reintentar'), findsOneWidget);
    });

    testWidgets('móvil: apilado y el formulario en ventana con márgenes', (
      tester,
    ) async {
      await openConn(tester, const Size(390, 844), demoServer());
      expect(tester.takeException(), isNull);
      final list = tester.getRect(find.text('PLC Siemens'));
      final detail = tester.getRect(find.textContaining('Variables del PLC'));
      expect(detail.top, greaterThan(list.bottom));

      await tester.ensureVisible(find.text('192.168.0.3'));
      await tester.pump();
      await tester.tap(find.text('192.168.0.3'));
      await tester.pumpAndSettle();
      expect(find.text('opc.tcp://192.168.0.3:4840'), findsOneWidget);

      await tester.ensureVisible(find.text('Agregar PLC'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Agregar PLC'));
      await tester.pumpAndSettle();
      // ventana centrada con márgenes (no pantalla completa). Se mide el
      // formulario: la caja del Dialog incluye el margen (insetPadding).
      final dialog = tester.getRect(find.byType(PlcForm));
      expect(dialog.width, lessThan(390));
      expect(dialog.height, lessThan(844));
      // clic fuera la cierra
      await tester.tapAt(const Offset(5, 5));
      await tester.pumpAndSettle();
      expect(find.byType(Dialog), findsNothing);
      await tester.tap(find.text('Agregar PLC'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('S7comm (102)'));
      await tester.pumpAndSettle();
      expect(find.text('Rack'.toUpperCase()), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}
