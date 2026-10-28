import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:psi_tops/core/theme/app_colors.dart';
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

      expect(find.text('Guardar vista'), findsOneWidget);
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
      expect(find.text('Línea 2 · PLC L2-INT · DB_DATA'), findsOneWidget);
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
    Future<void> openDetail(WidgetTester tester, Size size, String id) async {
      setScreen(tester, size);
      await tester.pumpWidget(MyApp(plcController: testPlc().ctrl));
      await tester.pump();
      final nav = tester.state<NavigatorState>(find.byType(Navigator).first);
      nav.pushReplacementNamed('/maquina/$id');
      await tester.pumpAndSettle();
    }

    testWidgets('web: KPIs, gráficas, turnos y variables', (tester) async {
      await openDetail(tester, const Size(1440, 900), 'integrado-1a');

      expect(find.text('En marcha desde 06:12'), findsOneWidget);
      expect(find.text('VELOCIDAD DE SALIDA'), findsOneWidget);
      expect(find.text('HORÓMETRO'), findsOneWidget);
      expect(
        find.text('Estado de máquina · encendido / apagado'),
        findsOneWidget,
      );
      expect(find.text('Velocidad de máquina (m/min)'), findsOneWidget);
      expect(find.text('Turnos de hoy'), findsOneWidget);
      expect(find.text('Variables monitoreadas'), findsOneWidget);
      expect(find.text('DB_DATA.VEL_SALIDA'), findsOneWidget);
      expect(tester.takeException(), isNull);

      // Columna derecha fija de 340 px a la derecha de las gráficas
      final speed = tester.getRect(find.text('Velocidad de máquina (m/min)'));
      final shifts = tester.getRect(find.text('Turnos de hoy'));
      expect(shifts.left, greaterThan(speed.left + 300));
    });

    testWidgets('botones de rango compactos (web y móvil)', (tester) async {
      for (final size in const [Size(1440, 900), Size(390, 844)]) {
        await openDetail(tester, size, 'integrado-1a');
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
      await openDetail(tester, const Size(1440, 900), 'integrado-1a');
      await tester.tap(find.text('24 h'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Turno'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });

    testWidgets('web: rompedora muestra sus KPIs propios', (tester) async {
      await openDetail(tester, const Size(1440, 900), 'rompedora-2a');
      expect(find.text('VELOCIDAD DE MÁQUINA'), findsOneWidget);
      expect(find.text('ESTIRAMIENTO'), findsOneWidget);
      expect(find.text('DB_DATA.ESTIRAMIENTO'), findsOneWidget);
    });

    testWidgets('web: botón Ver histórico navega', (tester) async {
      await openDetail(tester, const Size(1440, 900), 'integrado-1a');
      await tester.tap(find.text('Ver histórico'));
      await tester.pumpAndSettle();
      expect(find.text('Histórico y gráficas'), findsWidgets);
      expect(find.text('Guardar vista'), findsOneWidget);
    });

    testWidgets('móvil: todo apilado y sin errores', (tester) async {
      await openDetail(tester, const Size(360, 800), 'integrado-2b');
      expect(find.text('En pausa desde 09:38'), findsOneWidget);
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
    Future<void> openHistory(WidgetTester tester, Size size) async {
      setScreen(tester, size);
      await tester.pumpWidget(MyApp(plcController: testPlc().ctrl));
      await tester.pump();
      tester
          .state<NavigatorState>(find.byType(Navigator).first)
          .pushReplacementNamed('/historico');
      await tester.pumpAndSettle();
    }

    Finder vScroll() => find
        .byWidgetPredicate(
          (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
        )
        .first;

    testWidgets('web: filtros en 6 columnas, KPIs y gráficas', (tester) async {
      await openHistory(tester, const Size(1440, 900));

      expect(find.text('DESDE'), findsOneWidget);
      expect(find.text('AGRUPACIÓN'), findsOneWidget);
      expect(find.text('MÁQUINAS A GRAFICAR'), findsOneWidget);
      expect(find.text('REGISTROS CARGADOS'), findsOneWidget);
      expect(find.text('PARADAS DETECTADAS'), findsOneWidget);
      // xl: los 6 campos en una sola fila
      expect(
        tester.getRect(find.text('AGRUPACIÓN')).top,
        tester.getRect(find.text('DESDE')).top,
      );
      // Por defecto se cargan Integrado 1A e Integrado 1B
      expect(find.text('Integrado 1A + Integrado 1B'), findsOneWidget);
      expect(
        find.text('Producción por día (m) · Integrado 1A vs 1B'),
        findsOneWidget,
      );

      await tester.scrollUntilVisible(
        find.text('Horas trabajo vs pausa por turno · rango'),
        300,
        scrollable: vScroll(),
      );
      // lg: barras y panel de turnos lado a lado
      final bars = tester.getRect(
        find.text('Producción por día (m) · Integrado 1A vs 1B'),
      );
      final hours = tester.getRect(
        find.text('Horas trabajo vs pausa por turno · rango'),
      );
      expect((bars.top - hours.top).abs(), lessThan(4));
      expect(hours.left, greaterThan(bars.right));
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

    testWidgets('cargar otra selección actualiza las series', (tester) async {
      await openHistory(tester, const Size(1440, 900));
      // agrega Rompedora 1A (tipo: Todos no es necesario, el chip es de la línea)
      await tester.tap(find.text('Rompedora 1A'));
      await tester.pump();
      await tester.tap(find.text('Cargar datos'));
      await tester.pump();
      expect(find.text('Cargando'), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pumpAndSettle();
      expect(
        find.text('Rompedora 1A + Integrado 1A + Integrado 1B'),
        findsOneWidget,
      );
      expect(find.text('3 máquinas'), findsNothing);
      expect(tester.takeException(), isNull);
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
        find.text('Horas trabajo vs pausa por turno · rango'),
        300,
        scrollable: vScroll(),
      );
      final bars = tester.getRect(
        find.text('Producción por día (m) · Integrado 1A vs 1B'),
      );
      final hours = tester.getRect(
        find.text('Horas trabajo vs pausa por turno · rango'),
      );
      expect(hours.top, greaterThan(bars.bottom));
      expect(tester.takeException(), isNull);
    });

    testWidgets('Desde/Hasta alineados con los selects y abren calendario', (
      tester,
    ) async {
      await openHistory(tester, const Size(1440, 900));
      final desde = tester.getRect(
        find
            .ancestor(
              of: find.text('07/10/2026 06:00'),
              matching: find.byType(AnimatedContainer),
            )
            .first,
      );
      final linea = tester.getRect(
        find
            .ancestor(
              of: find.byType(DropdownButton<int>),
              matching: find.byType(Container),
            )
            .first,
      );
      expect(desde.height, linea.height);
      expect(desde.top, linea.top);

      await tester.tap(find.text('07/10/2026 06:00'));
      await tester.pumpAndSettle();
      expect(find.byType(DatePickerDialog), findsOneWidget);
      expect(find.text('Cancelar'), findsOneWidget); // en español
      await tester.tap(find.text('Cancelar'));
      await tester.pumpAndSettle();
      expect(find.byType(DatePickerDialog), findsNothing);
    });

    testWidgets('barras verde/ámbar visibles (horas por turno)', (
      tester,
    ) async {
      await openHistory(tester, const Size(1440, 900));
      Finder bars(Color c) => find.descendant(
        of: find.byType(ShiftHoursPanel),
        matching: find.byWidgetPredicate(
          (w) => w is ColoredBox && w.color == c,
        ),
      );
      expect(bars(AppColors.run), findsNWidgets(3));
      expect(bars(AppColors.pause), findsNWidgets(3));
      for (var i = 0; i < 3; i++) {
        expect(tester.getSize(bars(AppColors.run).at(i)).height, 10);
        expect(tester.getSize(bars(AppColors.pause).at(i)).height, 10);
      }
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
        .pushReplacementNamed('/maquina/integrado-1a');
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
    Future<void> openDb(WidgetTester tester, Size size) async {
      setScreen(tester, size);
      await tester.pumpWidget(MyApp(plcController: testPlc().ctrl));
      await tester.pump();
      tester
          .state<NavigatorState>(find.byType(Navigator).first)
          .pushReplacementNamed('/base-datos');
      await tester.pumpAndSettle();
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

    // Integrado 1A: 12 del diseño + 300×2 velocidades + 50 estados = 662
    const total = '662 registros filtrados';

    testWidgets('web: columna de filtros + tabla + resumen', (tester) async {
      await openDb(tester, const Size(1440, 900));
      expect(find.text('Filtros de consulta'), findsOneWidget);
      expect(find.text('Tabla de registros'), findsOneWidget);
      expect(find.textContaining('$total · mostrando 1 – 25'), findsOneWidget);
      // xl: columna izquierda de 280 px a la izquierda de la tabla
      final filters = tester.getRect(find.text('Filtros de consulta'));
      final table = tester.getRect(find.text('Tabla de registros'));
      expect(table.left, greaterThan(filters.left + 270));
      expect((table.top - filters.top).abs(), lessThan(4));
      expect(tester.takeException(), isNull);
    });

    testWidgets('paginación: páginas, flechas y filas por página', (
      tester,
    ) async {
      await openDb(tester, const Size(1440, 900));
      await showPager(tester);
      // 662 / 25 = 27 páginas -> ‹ 1 2 3 … 27 ›
      expect(find.text('27'), findsOneWidget);

      await tester.tap(find.text('2').last);
      await tester.pumpAndSettle();
      expect(find.textContaining('mostrando 26 – 50'), findsOneWidget);

      await tester.tap(find.bySemanticsLabel('Página siguiente'));
      await tester.pumpAndSettle();
      expect(find.textContaining('mostrando 51 – 75'), findsOneWidget);

      await tester.tap(find.text('27'));
      await tester.pumpAndSettle();
      expect(find.textContaining('mostrando 651 – 662'), findsOneWidget);

      // 100 filas por página -> vuelve a la página 1, 7 páginas
      await tester.tap(find.byType(DropdownButton<int>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('100').last);
      await tester.pumpAndSettle();
      expect(find.textContaining('mostrando 1 – 100'), findsOneWidget);
      await showPager(tester);
      expect(find.text('7'), findsOneWidget);
      expect(find.text('27'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('búsqueda sin resultados muestra aviso', (tester) async {
      await openDb(tester, const Size(1440, 900));
      await tester.enterText(find.byType(TextField), 'zzz-no-existe');
      await tester.pumpAndSettle();
      expect(find.textContaining('0 registros filtrados'), findsOneWidget);
      expect(
        find.text('Ningún registro coincide con «zzz-no-existe».'),
        findsOneWidget,
      );
    });

    testWidgets('aplicar filtros (todas las máquinas) cambia el total', (
      tester,
    ) async {
      await openDb(tester, const Size(1440, 900));
      await tester.tap(find.text('Integrado 1A').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Todas las máquinas').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Aplicar filtros'));
      await tester.pump();
      expect(
        find.textContaining('3\u00A0262 registros filtrados'),
        findsOneWidget,
      );
      await tester.pumpAndSettle(const Duration(seconds: 5));
    });

    testWidgets('pestañas de configuración', (tester) async {
      await openDb(tester, const Size(1440, 900));
      await tester.tap(find.text('Usuarios'));
      await tester.pumpAndSettle();
      expect(find.text('Carlos Huamán'), findsOneWidget);
      await tester.tap(find.text('Turnos'));
      await tester.pumpAndSettle();
      expect(find.text('Cierre 14:05 · Excel'), findsOneWidget);
      await tester.tap(find.text('Variables por máquina'));
      await tester.pumpAndSettle();
      expect(find.text('DB_DATA.VEL_SALIDA'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('móvil: apilado, tabla con scroll y paginación', (
      tester,
    ) async {
      await openDb(tester, const Size(390, 844));
      await showPager(tester);
      final filters = tester.getRect(find.text('Filtros de consulta'));
      final table = tester.getRect(find.text('Tabla de registros'));
      expect(table.top, greaterThan(filters.bottom));
      // móvil: 0 vecinos -> ‹ 1 … 27 ›
      expect(find.text('27'), findsOneWidget);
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
      // lista: IP · familia · tags, y estado de cada uno
      expect(find.text('192.168.0.1 · S7-1500 · 4 tags'), findsOneWidget);
      expect(find.text('192.168.0.3 · S7-1500 · 1 tags'), findsOneWidget);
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
      expect(find.text('DB_OPCUA_Test'), findsOneWidget);
      expect(find.text('var_plc2'), findsOneWidget);
      expect(find.text('1\u00A0200'), findsOneWidget);
      expect(find.text('InitDone'), findsOneWidget); // estructura Data
      expect(find.text('ON'), findsOneWidget);
      expect(find.text('Data.Real32'), findsOneWidget); // array
      expect(find.text('VALUE'), findsOneWidget); // columna = campo
      expect(find.text('PERIOD'), findsOneWidget);
      expect(find.text('[0]'), findsOneWidget); // fila = elemento
      expect(find.text('22,5'), findsOneWidget);
      expect(find.text('500 ms'), findsOneWidget);
      // plegar el array oculta su matriz
      await tester.tap(find.text('Data.Real32'));
      await tester.pump();
      expect(find.text('22,5'), findsNothing);
      // filtro por tipo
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
      expect(find.textContaining('No se pudo conectar con la API'), findsOneWidget);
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
