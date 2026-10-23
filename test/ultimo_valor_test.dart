import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:psi_tops/core/state/plc_controller.dart';
import 'package:psi_tops/core/state/tag_cache.dart';
import 'package:psi_tops/data/api/plc_api.dart';
import 'package:psi_tops/data/api/plc_socket.dart';
import 'package:psi_tops/data/models/plc.dart';
import 'package:psi_tops/data/models/plc_api_models.dart';
import 'package:psi_tops/main.dart';

import 'support/fake_plc_api.dart';

/// Último valor: los datos del PLC se quedan al desconectarse, al refrescar
/// con `value: null` y al volver a abrir la app (caché del dispositivo).

const _plc1 = '192.168.0.1';
const _real = 'DB_OPCUA_Test.Data.Real32.0.Value';

PlcController _ctrl(
  FakePlcServer server,
  FakePlcSocket socket, {
  TagCache? cache,
}) => PlcController(
  api: PlcApi(baseUrl: 'http://api.test:8000', client: server.client),
  socket: socket,
  cache: cache,
  flushInterval: const Duration(milliseconds: 10),
  cacheInterval: const Duration(milliseconds: 30),
);

LiveTag _tag(PlcController c, String name) =>
    c.tagsOf(_plc1).firstWhere((t) => t.name == name);

Future<void> _wait([int ms = 40]) =>
    Future<void>.delayed(Duration(milliseconds: ms));

/// Pone el PLC 1 como desconectado en el servidor simulado.
void _disconnectOnServer(FakePlcServer s) {
  final p = s.plcs.firstWhere((p) => p['plc_id'] == _plc1);
  p['conectado'] = false;
  p['estado_conexion'] = 'desconectado';
}

void main() {
  group('Último valor (controlador)', () {
    test('refresco REST con value null conserva el último valor', () async {
      final server = demoServer();
      final c = _ctrl(server, FakePlcSocket())..start();
      await _wait();
      final before = _tag(c, _real);
      expect(before.value, 22.5);

      // La API ahora manda el tag sin valor.
      server.tags
        ..removeWhere((t) => t['tag'] == _real)
        ..add(apiTag(_plc1, _real, null, 'Float')..remove('timestamp'));
      await c.refresh();

      final after = _tag(c, _real);
      expect(after.value, 22.5); // no queda en "—"
      expect(after.timestamp, before.timestamp); // conserva su hora
      c.dispose();
    });

    test(
      'PLC desconectado: la API ya no manda sus tags y se conservan',
      () async {
        final server = demoServer();
        final socket = FakePlcSocket();
        final c = _ctrl(server, socket)..start();
        await _wait();
        expect(c.tagsOf(_plc1), hasLength(4));

        socket.emit(
          const SocketStatus(_plc1, PlcStatus.disconnected, 'desconectado'),
        );
        _disconnectOnServer(server);
        server.tags.removeWhere((t) => t['plc'] == _plc1);
        await c.refresh();

        expect(c.plc(_plc1)!.status, PlcStatus.disconnected);
        expect(c.tagsOf(_plc1), hasLength(4));
        expect(_tag(c, _real).value, 22.5);
        expect(c.lastValueOf(_plc1), isNotNull);
        c.dispose();
      },
    );

    test('snapshot del WebSocket sin valores no borra los últimos', () async {
      final server = demoServer();
      final socket = FakePlcSocket();
      final c = _ctrl(server, socket)..start();
      await _wait();

      socket.emit(
        SocketSnapshot(
          [
            const PlcInfo(id: _plc1, status: PlcStatus.disconnected),
            const PlcInfo(id: '192.168.0.3', status: PlcStatus.disconnected),
          ],
          const [], // el servidor ya no tiene tags de ese PLC
        ),
      );
      await _wait();
      expect(c.tagsOf(_plc1), hasLength(4));
      expect(_tag(c, _real).value, 22.5);
      c.dispose();
    });

    test('al reconectar, los valores en vivo reemplazan al último', () async {
      final server = demoServer();
      final socket = FakePlcSocket();
      final c = _ctrl(server, socket)..start();
      await _wait();
      socket.emit(
        const SocketStatus(_plc1, PlcStatus.disconnected, 'desconectado'),
      );
      await _wait();

      // Un mensaje sin valor no borra; uno con valor sí actualiza.
      socket.emit(const SocketValue(LiveTag(plcId: _plc1, name: _real)));
      expect(_tag(c, _real).value, 22.5);
      socket.emit(
        const SocketValue(LiveTag(plcId: _plc1, name: _real, value: 30.25)),
      );
      await _wait();

      expect(_tag(c, _real).value, 30.25);
      expect(c.plc(_plc1)!.status, PlcStatus.connected); // vuelve a "en vivo"
      c.dispose();
    });

    test('tags que un PLC conectado ya no tiene sí se borran', () async {
      final server = demoServer();
      final c = _ctrl(server, FakePlcSocket())..start();
      await _wait();
      server.tags.removeWhere((t) => t['tag'] == _real); // PLC sigue conectado
      await c.refresh();
      expect(c.tagsOf(_plc1), hasLength(3));
      c.dispose();
    });

    test('quitar el PLC borra sus valores', () async {
      final server = demoServer();
      final socket = FakePlcSocket();
      final c = _ctrl(server, socket)..start();
      await _wait();
      socket.emit(const SocketPlcRemoved(_plc1));
      await _wait();
      expect(c.tagsOf(_plc1), isEmpty);
      c.dispose();
    });
  });

  group('Último valor (caché del dispositivo)', () {
    test('se guarda y se recupera al volver a abrir sin API', () async {
      final cache = MemoryTagCache();
      final server = demoServer();
      final c1 = _ctrl(server, FakePlcSocket(), cache: cache)..start();
      await _wait(120); // carga + al menos un guardado periódico
      expect(cache.isEmpty, isFalse);
      c1.dispose();

      // Se "reabre" la app con la API caída.
      final down = FakePlcServer()..down = true;
      final socket = FakePlcSocket()..connected = false;
      final c2 = _ctrl(down, socket, cache: cache)..start();
      await _wait(80);

      expect(c2.total, 2);
      expect(c2.plc(_plc1)!.status, PlcStatus.disconnected);
      expect(c2.tagsOf(_plc1), hasLength(4));
      expect(_tag(c2, _real).value, 22.5);
      expect(c2.cachedAt, isNotNull);
      c2.dispose();
    });

    test('si la API responde, manda la API (la caché solo rellena)', () async {
      final cache = MemoryTagCache();
      await cache.save(
        CachedPlcState(
          plcs: const [PlcInfo(id: 'plc-borrado')],
          tags: [
            const LiveTag(plcId: 'plc-borrado', name: 'X', value: 1),
            LiveTag(
              plcId: _plc1,
              name: _real,
              value: 11.0,
              timestamp: DateTime(2026, 10, 20, 8),
            ),
          ],
          savedAt: DateTime(2026, 10, 20, 8),
        ),
      );
      final server = demoServer();
      final c = _ctrl(server, FakePlcSocket(), cache: cache)..start();
      await _wait(80);
      expect(c.plc('plc-borrado'), isNull); // la API no lo tiene
      expect(_tag(c, _real).value, 22.5); // valor actual de la API
      c.dispose();
    });

    test('JSON de la caché: ida y vuelta', () {
      final state = CachedPlcState(
        plcs: const [
          PlcInfo(
            id: _plc1,
            host: _plc1,
            port: 4840,
            transport: PlcTransport.opcua,
            model: 'CPU 1516-3 PN/DP',
          ),
        ],
        tags: [
          LiveTag(
            plcId: _plc1,
            name: _real,
            value: 22.5,
            type: 'Float',
            timestamp: DateTime.utc(2026, 10, 21, 19, 14, 31),
            db: 'DB_OPCUA_Test',
          ),
          const LiveTag(plcId: _plc1, name: 'B', value: true),
          const LiveTag(plcId: _plc1, name: 'L', value: [1, 2, 3]),
        ],
        savedAt: DateTime.utc(2026, 10, 21),
      );
      final back = CachedPlcState.fromJson(state.toJson())!;
      expect(back.plcs.single.model, 'CPU 1516-3 PN/DP');
      expect(back.plcs.single.transport, PlcTransport.opcua);
      expect(back.tags[0].value, 22.5);
      expect(
        back.tags[0].timestamp!.toUtc(),
        DateTime.utc(2026, 10, 21, 19, 14, 31),
      );
      expect(back.tags[0].group, 'DB_OPCUA_Test');
      expect(back.tags[1].value, true);
      expect(back.tags[2].value, [1, 2, 3]);
    });
  });

  group('Último valor (pantalla)', () {
    Future<void> loadFonts() async {
      const fonts = {
        'IBMPlexSans': ['Regular', 'Medium', 'SemiBold', 'Bold'],
        'IBMPlexMono': ['Regular', 'Medium', 'SemiBold'],
      };
      for (final e in fonts.entries) {
        final l = FontLoader(e.key);
        for (final w in e.value) {
          l.addFont(rootBundle.load('assets/fonts/${e.key}-$w.ttf'));
        }
        await l.load();
      }
    }

    setUpAll(loadFonts);

    for (final size in const [Size(1440, 900), Size(390, 844)]) {
      testWidgets('PLC desconectado: aviso y último valor (${size.width})', (
        tester,
      ) async {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final socket = FakePlcSocket();
        final c = _ctrl(demoServer(), socket);
        await tester.pumpWidget(MyApp(plcController: c));
        await tester.pump();
        tester
            .state<NavigatorState>(find.byType(Navigator).first)
            .pushReplacementNamed('/conexion');
        await tester.pumpAndSettle();

        // En vivo: sin aviso.
        expect(find.textContaining('mostrando últimos valores'), findsNothing);
        expect(find.text('22,5'), findsOneWidget);

        socket.emit(
          const SocketStatus(_plc1, PlcStatus.disconnected, 'desconectado'),
        );
        await tester.pump(const Duration(milliseconds: 50));
        await tester.pumpAndSettle();

        expect(
          find.textContaining('PLC desconectado · mostrando últimos valores'),
          findsOneWidget,
        );
        expect(find.text('22,5'), findsOneWidget); // sigue el último valor
        expect(find.text('ÚLTIMO DATO'), findsOneWidget);
        expect(tester.takeException(), isNull);

        // Vuelve la conexión: llega un valor y desaparece el aviso.
        socket.emit(
          const SocketValue(LiveTag(plcId: _plc1, name: _real, value: 30.25)),
        );
        await tester.pump(const Duration(milliseconds: 50));
        await tester.pumpAndSettle();
        expect(find.textContaining('mostrando últimos valores'), findsNothing);
        expect(find.text('30,25'), findsOneWidget);
        expect(tester.takeException(), isNull);
      });
    }
  });
}
