import 'package:flutter_test/flutter_test.dart';
import 'package:psi_tops/data/models/plant_models.dart';

import 'support/fake_plc_api.dart';

void main() {
  test('estado de planta: contadores, líneas y tarjetas', () {
    final p = PlantState.fromJson(plantaEstado());
    expect(p.lines.length, 6);
    expect(p.allMachines.length, 25);
    expect(p.withSource, 16);
    expect(p.running, 16);
    expect(p.noSource, 9);
    expect(p.activeShift, 1);
    expect(p.production, 1600);
    expect(p.productionCoverage, '8/8');
    expect(p.hoursRunning, 46.2);
    expect(p.hoursStopped, 3.8);
    expect(p.lines.first.summary, '3 rompedoras · 2 integrados');

    final i1a = p.allMachines.firstWhere((m) => m.code == 'I1A');
    expect(i1a.name, 'Integrado 1A');
    expect(i1a.status, PlantStatus.run);
    expect(i1a.isBreaker, isFalse);
    expect(i1a.metrics.map((f) => f.name).toList(), [
      'Vel. salida',
      'Vel. alimentación',
      'Producción del turno activo',
    ]);
    expect(i1a.metrics.first.display, '12,5');
    expect(i1a.hourMeter?.number, 21304.5);
    expect(i1a.lastSeen, 'hace 0 s');

    // Máquina sin PLC: ni valores ni horómetro, y se dice por qué.
    final r1c = p.allMachines.firstWhere((m) => m.code == 'R1C');
    expect(r1c.status, PlantStatus.noSource);
    expect(r1c.isBreaker, isTrue);
    expect(r1c.metrics, isEmpty);
    expect(r1c.hourMeter, isNull);
    expect(r1c.lastSeen, 'Sin PLC asignado');
  });

  test('PLC desconectado: sin valores y con el motivo', () {
    // Forma real del backend 1.5 con el PLC fuera de la red.
    final m = PlantMachine.fromJson({
      'codigo': 'R1A',
      'nombre': 'Rompedora 1A',
      'familia': 'Rompedoras',
      'linea': '1',
      'orden': 1,
      'plc': 'R1A-PLC',
      'plc_id': '172.16.50.10',
      'estado': 'SIN COMUNICACIÓN',
      'estado_desde': '2026-12-01T21:32:10+00:00',
      'motivo': 'PLC desconectado',
      'turno_activo': null,
      'comunicacion': {
        'conectado': false,
        'valida': false,
        'sin_actividad_s': null,
        'motivo': 'PLC desconectado',
      },
      'resumen': {
        'estado': {'valor': 'SIN COMUNICACIÓN', 'calidad': 'sin_comunicacion'},
        'horometro': {'valor': null, 'unidad': 'h', 'calidad': 'sin_tag'},
      },
      'tarjeta': [
        {
          'codigo': 'estado_de_maquina',
          'tipo': 'estado',
          'rol': 'estado',
          'valor': 'SIN COMUNICACIÓN',
          'calidad': 'sin_comunicacion',
        },
        {
          'codigo': 'vel_maquina',
          'nombre': 'Vel. máquina',
          'tipo': 'tag',
          'rol': 'velocidad_principal',
          'unidad': 'm/min',
          'valor': null,
          'calidad': 'sin_tag',
        },
        {
          'codigo': 'vel_banda_enfr',
          'nombre': 'Vel. banda enfr.',
          'tipo': 'no_necesario',
          'rol': '',
          'unidad': 'm/min',
          'valor': null,
          'calidad': 'no_necesario',
        },
        {
          'codigo': 'horometro',
          'nombre': 'Horómetro',
          'tipo': 'tag',
          'rol': 'horometro',
          'unidad': 'h',
          'valor': null,
          'calidad': 'sin_tag',
        },
      ],
    });
    expect(m.status, PlantStatus.offline);
    expect(m.metrics.single.name, 'Vel. máquina');
    expect(m.metrics.single.display, '—');
    expect(m.hourMeter?.number, isNull);
    expect(m.lastSeen, 'PLC desconectado');
  });

  test('un estado que no se reconoce nunca cuenta como en marcha', () {
    expect(parsePlantStatus('EN MARCHA'), PlantStatus.run);
    expect(parsePlantStatus('DETENIDA'), PlantStatus.stop);
    expect(parsePlantStatus('SIN ORIGEN'), PlantStatus.noSource);
    expect(parsePlantStatus('SIN COMUNICACIÓN'), PlantStatus.offline);
    expect(parsePlantStatus('ALGO NUEVO'), PlantStatus.offline);
    expect(parsePlantStatus(null), PlantStatus.offline);
  });
}
