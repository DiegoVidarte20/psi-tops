import '../../../../data/models/plant_models.dart';

// Cómo se reparten en la pantalla de detalle los widgets que manda el
// backend (`GET /planta/estado/{maquina}`, un grupo por "ID" de la hoja de
// equivalencias). No se fija nada por máquina: se mira qué trae cada grupo.

/// Recuadros de arriba ("RECUADRO 1 · Velocidad de salida · Valor actual").
bool isKpiGroup(PlantGroup g) =>
    g.fields.any((f) => f.name.startsWith('RECUADRO'));

/// Gráficas (se dibujan con las lecturas guardadas, no con estos campos).
bool isChartGroup(PlantGroup g) => g.name.startsWith('Gráfico');

/// Filas de "Variables monitoreadas".
bool isVariablesGroup(PlantGroup g) =>
    g.fields.any((f) => f.name.startsWith('Variables monitoreadas'));

/// Tabla de turnos: varios campos "tabla · fila · columna".
bool isShiftTableGroup(PlantGroup g) =>
    !isKpiGroup(g) &&
    !isChartGroup(g) &&
    !isVariablesGroup(g) &&
    g.fields.where((f) => f.segments.length >= 3).length >= 3;

class DetailKpi {
  const DetailKpi(this.label, this.value, this.unit, this.sub);

  final String label;
  final String value;
  final String? unit;
  final String sub;
}

/// Un recuadro por cada grupo "RECUADRO n" de la máquina: el primer campo
/// es el valor y los demás, el subtexto.
List<DetailKpi> buildDetailKpis(PlantMachine m) => [
  for (final g in m.groups)
    if (isKpiGroup(g) && g.fields.isNotEmpty) _kpi(g),
];

DetailKpi _kpi(PlantGroup g) {
  final main = g.fields.first;
  // Dato "No necesario" en la hoja de equivalencias: el recuadro se
  // conserva, pero avisando de que este equipo no lo tiene.
  if (main.notNeeded) {
    return DetailKpi(g.title, '—', null, 'No disponible en este equipo');
  }
  final subs = <String>[];
  for (final f in g.fields.skip(1)) {
    if (f.notNeeded) continue;
    subs.add(f.isInterface ? f.shortLabel : '${f.shortLabel} ${f.valueText}');
  }
  final unit = main.shownUnit;
  return DetailKpi(
    g.title,
    main.number == null ? main.text : main.display,
    unit.isEmpty ? null : unit,
    subs.join(' · '),
  );
}
