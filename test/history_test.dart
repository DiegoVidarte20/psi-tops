import 'package:flutter_test/flutter_test.dart';
import 'package:psi_tops/data/api/plc_api.dart';
import 'package:psi_tops/data/models/plant_models.dart';
import 'package:psi_tops/presentation/views/history/logic/history_logic.dart';

import 'support/fake_plc_api.dart';

/// Consultas del histórico (backend 1.6) y los totales de la pantalla
/// "Histórico y gráficas", sin widgets.
void main() {
  late FakePlcServer server;
  late PlcApi api;

  setUp(() {
    server = FakePlcServer()..conHistorico = true;
    api = PlcApi(baseUrl: 'http://api.test:8000', client: server.client);
  });

  HistoryController controller() => HistoryController(
    api: api,
    now: () => DateTime(2026, 12, 2, 12, 30),
  )..setPlant(PlantState.fromJson(plantaEstado()));

  Map<String, String> lastQuery(String path) => server.requests
      .lastWhere((r) => r.url.path == path)
      .url
      .queryParameters;

  test('serie por cambios: hora local, huecos y valor inicial', () async {
    final from = DateTime(2026, 12, 1);
    final r = await api.historySeries(
      machines: ['I1A'],
      variables: ['estado_maquina'],
      from: from,
      to: DateTime(2026, 12, 2),
      aggregation: 'cambios',
      gapSeconds: 180,
    );
    final q = lastQuery('/historico/serie');
    expect(q['maquina'], 'I1A');
    expect(q['desde'], '2026-12-01T00:00:00');
    expect(q['hasta'], '2026-12-02T00:00:00');
    expect(q['agregacion'], 'cambios');
    expect(q['hueco_s'], '180');

    final s = r.find('I1A', 'estado_maquina')!;
    expect(s.points.map((p) => p.value).toList(), [1.0, 0.0, 1.0]);
    expect(s.points.first.time, from);
    expect(s.isEmpty, isFalse);
    expect(r.intervalSeconds, isNull); // por cambios no hay intervalo
  });

  test('serie: la variable que la máquina no tiene llega vacía', () async {
    final r = await api.historySeries(
      machines: ['I1A', 'R1A'],
      variables: ['vel_salida'],
      from: DateTime(2026, 12, 1),
      to: DateTime(2026, 12, 2),
    );
    expect(lastQuery('/historico/serie')['maquina'], 'I1A,R1A');
    expect(r.intervalSeconds, 3600);
    expect(r.find('I1A', 'vel_salida')!.points, hasLength(24));
    expect(r.find('I1A', 'vel_salida')!.unit, 'm/min');
    final sin = r.find('R1A', 'vel_salida')!;
    expect(sin.isEmpty, isTrue);
    expect(sin.reason, contains('sin lecturas'));
  });

  test('resumen: lo que no se puede calcular es null con su motivo', () async {
    final r = await api.historySummary(
      machines: ['I1A', 'R1A'],
      from: DateTime(2026, 12, 1),
      to: DateTime(2026, 12, 2),
    );
    final i1a = r.of('I1A')!;
    expect(i1a.speedVariable, 'vel_salida');
    expect(i1a.production, 16044);
    expect(i1a.stops, 3);
    expect(i1a.longestStopStart, DateTime(2026, 12, 1, 18, 30));
    // La rompedora no tiene contadores: null, nunca cero.
    final r1a = r.of('R1A')!;
    expect(r1a.speedVariable, 'vel_maquina');
    expect(r1a.production, isNull);
    expect(r1a.reasons['produccion_m'], contains('contadores'));
  });

  test('controlador: selección inicial, consulta y totales', () async {
    final c = controller();
    // Primera línea, sus dos integrados y los últimos 7 días.
    expect(c.line, '1');
    expect(c.machines, ['I1A', 'I1B']);
    expect(c.from, DateTime(2026, 11, 26));
    expect(c.to, DateTime(2026, 12, 2, 12, 30));

    await c.load();
    expect(c.error, isNull);
    expect(c.loading, isFalse);
    final d = c.data!;
    expect(d.machines.map((m) => m.name).toList(), [
      'Integrado 1A',
      'Integrado 1B',
    ]);
    // La gráfica: la velocidad principal que el servidor dice de cada una.
    expect(lastQuery('/historico/serie')['variable'], 'vel_salida');
    expect(d.lines.keys.toList(), ['I1A', 'I1B']);
    expect(d.unit, 'm/min');
    expect(d.dataMachines, ['I1A', 'I1B']);

    final t = HistoryTotals.of(d);
    expect(t.readings, 39732);
    expect(t.production, 32088);
    expect(t.productionNames, ['Integrado 1A', 'Integrado 1B']);
    expect(t.speedAvg, closeTo(11.402, 0.001));
    expect(t.speedMachines, 2);
    expect(t.hoursRunning, closeTo(44.66, 0.001));
    expect(t.availability, closeTo(95.02, 0.01));
    expect(t.stops, 6);
    expect(t.longest?.machine, 'I1A');
  });

  test('controlador: base sin lecturas no da ceros', () async {
    server.conHistorico = false;
    final c = controller();
    await c.load();
    final t = HistoryTotals.of(c.data!);
    expect(t.readings, 0);
    expect(t.production, isNull);
    expect(t.speedAvg, isNull);
    expect(t.hoursRunning, isNull);
    expect(t.availability, isNull);
    expect(t.stops, isNull);
    expect(t.reason, contains('sin lecturas'));
  });

  test('agrupación: pide los puntos que dan ese intervalo', () async {
    final c = controller();
    await c.load();
    expect(lastQuery('/historico/serie')['puntos'], '600'); // automática

    // 26/11 00:00 → 02/12 12:30 son 156,5 h: 157 puntos de una hora.
    c.setGrouping('hora');
    await c.load();
    expect(lastQuery('/historico/serie')['puntos'], '157');

    // Contadores: el último valor de cada intervalo, no el promedio.
    c.setVariable('horometro');
    await c.load();
    final q = lastQuery('/historico/serie');
    expect(q['variable'], 'horometro');
    expect(q['agregacion'], 'ultimo');
  });

  test('sin PLC no se ofrece; tipo y línea cambian la selección', () {
    final c = controller();
    c.setMachineType(TypeFilter.rompedora);
    expect(c.lineMachines.map((m) => m.code).toList(), ['R1A', 'R1B']);
    expect(c.machinesWithoutPlc.map((m) => m.code).toList(), ['R1C']);
    expect(c.machines, ['R1A', 'R1B']);
    c.setLine('2');
    expect(c.machines, ['R2A', 'R2B']);
  });

  test('abierto desde el detalle: esa máquina ya elegida', () {
    final c = HistoryController(api: api);
    final chosen = c.setPlant(
      PlantState.fromJson(plantaEstado()),
      preferred: 'R2A',
    );
    expect(chosen, isTrue);
    expect(c.line, '2');
    expect(c.machineType, TypeFilter.rompedora);
    expect(c.machines, ['R2A']);
    // El refresco periódico de la planta no vuelve a tocar la selección.
    c.toggleMachine('R2B');
    expect(c.setPlant(PlantState.fromJson(plantaEstado())), isFalse);
    expect(c.machines, ['R2A', 'R2B']);
  });

  test('servidor caído: error y se conserva la consulta anterior', () async {
    final c = controller();
    await c.load();
    final before = c.data;
    server.down = true;
    await c.load();
    expect(c.error, isNotNull);
    expect(c.loading, isFalse);
    expect(c.data, same(before));
  });
}
