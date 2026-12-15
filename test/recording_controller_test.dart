import 'package:flutter_test/flutter_test.dart';
import 'package:psi_tops/core/state/recording_controller.dart';
import 'package:psi_tops/data/api/api_exception.dart';
import 'package:psi_tops/data/api/plc_api.dart';

import 'support/fake_plc_api.dart';

void main() {
  late FakePlcServer server;
  late RecordingController r;

  RecordingController make() => RecordingController(
    api: PlcApi(baseUrl: 'http://api.test:8000', client: server.client),
    machineOf: (id) => id == 'p1' ? 'PLC_1' : id,
    userId: 7,
    // Sin sondeo automático: los tests llaman a refresh().
    activePoll: const Duration(hours: 1),
    idlePoll: const Duration(hours: 1),
  );

  setUp(() {
    server = FakePlcServer();
    r = make();
  });
  tearDown(() => r.dispose());

  test('selección y estimado', () {
    r.setMany('p1', ['DB.a', 'DB.b', 'DB.c'], true);
    r.toggle('p2', 'DB.x');
    expect(r.total, 4);
    expect(r.plcCount, 2);
    expect(r.perHour, 4 * 3600);
    r.setInterval(RecordInterval.m1);
    expect(r.perHour, 4 * 60);
    r.setInterval(RecordInterval.changes);
    expect(r.perHour, isNull);
    r.forgetPlc('p2');
    expect(r.total, 3);
  });

  test('variable = ruta sin el DB', () {
    expect(
      RecordingController.variableOf('DB_OPCUA_Test.Data.Real32.0.Value'),
      'Data.Real32.0.Value',
    );
    expect(RecordingController.variableOf('var_suelta'), 'var_suelta');
  });

  test('las variables del modelo de planta se graban con su nombre', () async {
    server.addShift('Turno 1');
    server.plantaTags.add({
      'plc_id': 'p1',
      'tag': 'DB100.VEL',
      'maquina': 'I1A',
      'variable': 'vel_salida',
      'unidad': 'm/min',
      'activo': true,
    });
    r.setMany('p1', ['DB100.VEL', 'DB100.OTRA'], true);
    await r.start(shiftId: 1, shiftName: 'Turno 1');

    final tags = (server.hist['tags'] as List).cast<Map>();
    expect(tags, hasLength(2)); // solo lo marcado, no todo el modelo
    // La del modelo: máquina y variable como las buscan las pantallas.
    final vel = tags.firstWhere((t) => t['tag'] == 'DB100.VEL');
    expect(vel['maquina'], 'I1A');
    expect(vel['variable'], 'vel_salida');
    expect(vel['unidad'], 'm/min');
    // La que no está en el modelo: PLC y ruta del tag, como siempre.
    final otra = tags.firstWhere((t) => t['tag'] == 'DB100.OTRA');
    expect(otra['maquina'], 'PLC_1');
    expect(otra['variable'], 'OTRA');
  });

  test('graba en el turno elegido, pausa, reanuda y detiene', () async {
    server.addShift('Turno 1');
    r.setMany('p1', ['DB_OPCUA_Test.Data.Real32.0.Value'], true);
    r.setInterval(RecordInterval.s5);
    await r.start(shiftId: 1, shiftName: 'Turno 1');

    expect(r.isActive, isTrue);
    expect(r.locked, isTrue);
    expect(r.shiftId, 1);
    expect(r.name, 'Turno 1');
    expect(r.chosenShiftId, 1);
    final tags = server.hist['tags'] as List;
    expect(tags.single['maquina'], 'PLC_1');
    expect(tags.single['variable'], 'Data.Real32.0.Value');
    expect(server.hist['modo'], 'muestreo');
    expect(server.hist['intervalo_ms'], 5000);
    expect(server.hist['id_usuario'], 7);
    expect(server.hist['id_turnos'], 1); // el turno elegido, no uno nuevo
    expect(server.turnos, hasLength(1));

    // Bloqueado mientras graba.
    r.toggle('p1', 'DB.otro');
    expect(r.total, 1);

    // Registros = filas de Plc_VR del turno desde que empezó el grabado.
    server.addReadings(12);
    await r.refresh();
    expect(r.records, 12);

    await r.pause();
    expect(r.isPaused, isTrue);
    expect(server.hist['activo'], isFalse);

    await r.resume();
    expect(r.state, RecordState.recording);
    expect(server.hist['id_turnos'], 1);

    server.addReadings(3);
    final res = await r.stop();
    expect(res.records, 15);
    expect(r.isActive, isFalse);
    // El turno NO se cierra: se vuelve a usar en el próximo grabado.
    expect(server.turnos.single['estado'], 'abierto');
    expect(r.total, 1); // la selección queda
  });

  test('un turno que ya tenía lecturas cuenta solo las de este grabado', () async {
    server.addShift('Turno 1');
    server.hist['id_turnos'] = 1;
    server.readings.add({
      'id': 1,
      'id_turnos': 1,
      'maquina': 'PLC_1',
      'variable': 'viejo',
      'fecha_hora': '2026-01-01 08:00:00',
      'estado': 'ok',
    });
    r.toggle('p1', 'DB.a');
    await r.start(shiftId: 1, shiftName: 'Turno 1');
    server.addReadings(4);
    await r.refresh();
    expect(r.records, 4);
  });

  test('sin base de datos no inicia y avisa', () async {
    server.db = {'configurada': true, 'estado': 'error', 'ultimo_error': 'Login failed'};
    r.toggle('p1', 'DB.a');
    await expectLater(r.start(shiftId: 1), throwsA(isA<ApiException>()));
    expect(r.isActive, isFalse);
    expect(r.dbReady, isFalse);
    expect(r.error, 'Login failed');
    expect(server.hist['activo'], isFalse);
  });

  test('sin variables no arranca', () async {
    await r.start(shiftId: 1);
    expect(r.isActive, isFalse);
    expect(server.requests.where((q) => q.method != 'GET'), isEmpty);
  });

  test('si ya estaba grabando (otra pantalla) lo muestra y bloquea', () async {
    server.addShift('Turno 2');
    server.hist
      ..['activo'] = true
      ..['id_turnos'] = 1
      ..['modo'] = 'muestreo'
      ..['intervalo_ms'] = 10000
      ..['tags'] = [
        {'plc_id': '192.168.0.1', 'tag': 'DB.Data.a', 'activo': true},
        {'plc_id': '192.168.0.1', 'tag': 'DB.Data.b', 'activo': true},
      ];
    server.addReadings(30);
    await r.refresh();
    expect(r.state, RecordState.recording);
    expect(r.locked, isTrue);
    expect(r.total, 2);
    expect(r.isSelected('192.168.0.1', 'DB.Data.b'), isTrue);
    expect(r.interval, RecordInterval.s10);
    expect(r.records, 30);
    expect(r.name, 'Turno 2');

    // Lo detienen desde otro lado.
    server.hist['activo'] = false;
    await r.refresh();
    expect(r.isActive, isFalse);
  });

  test('turno abierto con el historizador parado = detenido', () async {
    server.addShift('Turno 1');
    server.hist
      ..['id_turnos'] = 1
      ..['tags'] = [
        {'plc_id': 'p1', 'tag': 'DB.a', 'activo': true},
      ];
    await r.refresh();
    expect(r.isActive, isFalse);
  });
}
