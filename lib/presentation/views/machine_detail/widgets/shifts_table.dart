import 'package:flutter/material.dart';
import '../../../../core/responsive/breakpoints.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_text.dart';
import '../../../../data/models/plant_models.dart';
import '../../../widgets/app_card.dart';
import '../logic/machine_kpis.dart';

/// "Turnos de hoy": la tabla de turnos que manda el backend para la máquina
/// (una fila por turno; las columnas son las que la máquina tiene asignadas)
/// y, debajo, los totales y la disponibilidad del turno.
class ShiftsTable extends StatelessWidget {
  const ShiftsTable({super.key, required this.machine, required this.date});

  final PlantMachine machine;
  final String date;

  @override
  Widget build(BuildContext context) {
    final pad = context.isSm ? 18.0 : 16.0;
    final groups = machine.groups;
    final tableAt = groups.indexWhere(isShiftTableGroup);

    // Filas (turnos) y columnas en el orden en que llegan.
    final rows = <String, _ShiftRow>{};
    final columns = <String>[];
    if (tableAt >= 0) {
      for (final f in groups[tableAt].fields) {
        final s = f.segments;
        if (s.length < 3) continue;
        final row = rows.putIfAbsent(s[1], () => _ShiftRow(_rowName(s[1])));
        final col = cleanLabel(s.sublist(2).join(' · '));
        final key = col.toLowerCase();
        if (key.contains('en curso')) {
          if (f.isOn) row.current = true;
        } else if (key.contains('horario') || key.startsWith('hora de')) {
          if (f.text.contains(RegExp(r'\d'))) row.schedule.add(f.text);
        } else if (!f.notNeeded && !f.isInterface) {
          row.cells[col] = f;
          if (!columns.contains(col)) columns.add(col);
        }
      }
    }
    // Totales y disponibilidad: los grupos que siguen a la tabla.
    final extras = <PlantField>[
      if (tableAt >= 0)
        for (final g in groups.skip(tableAt + 1))
          if (!isVariablesGroup(g))
            for (final f in g.fields)
              if (!f.notNeeded && !f.isInterface && !f.isState) f,
    ];

    final head = AppText.overline(height: 1.2);
    final mono = AppText.mono(size: 13);

    TableRow row(_ShiftRow r) => TableRow(
      decoration: BoxDecoration(
        color: r.current ? AppColors.primarySoft.withValues(alpha: 0.6) : null,
        border: const Border(top: BorderSide(color: AppColors.lineSoft)),
      ),
      children: [
        Padding(
          padding: EdgeInsets.fromLTRB(pad, 10, 8, 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                r.name,
                style: AppText.sans(
                  size: 13,
                  weight: r.current || r.isTotal
                      ? FontWeight.w600
                      : FontWeight.w400,
                ),
              ),
              if (r.sub.isNotEmpty)
                Text(
                  r.sub,
                  style: AppText.sans(size: 11.5, color: AppColors.inkMuted),
                ),
            ],
          ),
        ),
        for (var i = 0; i < columns.length; i++)
          _cell(
            r.cells[columns[i]]?.valueText ?? '—',
            mono,
            right: i == columns.length - 1 ? pad : 8,
          ),
      ],
    );

    return AppCard(
      padding: EdgeInsets.symmetric(vertical: pad),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: EdgeInsets.symmetric(horizontal: pad),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              children: [
                Expanded(
                  child: Text(
                    'Turnos de hoy',
                    style: AppText.sans(size: 15, weight: FontWeight.w700),
                  ),
                ),
                Text(
                  date,
                  style: AppText.sans(size: 12.5, color: AppColors.inkMuted),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          if (columns.isEmpty)
            Padding(
              padding: EdgeInsets.symmetric(horizontal: pad),
              child: Text(
                'Esta máquina no tiene datos de turnos asignados.',
                style: AppText.sans(size: 12.5, color: AppColors.inkMuted),
              ),
            )
          else
            // Tabla a todo el ancho; si no entra, scroll horizontal.
            LayoutBuilder(
              builder: (context, c) => SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                // Igual que AppDataTable: ancho = el del contenido, nunca
                // menos que la tarjeta; la columna del turno reparte lo que
                // sobra.
                child: ConstrainedBox(
                  constraints: BoxConstraints(minWidth: c.maxWidth),
                  child: IntrinsicWidth(
                    child: Table(
                    columnWidths: {
                      0: const MaxColumnWidth(
                        IntrinsicColumnWidth(),
                        FlexColumnWidth(),
                      ),
                      for (var i = 0; i < columns.length; i++)
                        i + 1: const IntrinsicColumnWidth(),
                    },
                    defaultVerticalAlignment: TableCellVerticalAlignment.middle,
                    children: [
                      TableRow(
                        children: [
                          Padding(
                            padding: EdgeInsets.fromLTRB(pad, 8, 8, 8),
                            child: Text('TURNO', style: head),
                          ),
                          for (var i = 0; i < columns.length; i++)
                            _cell(
                              columns[i].toUpperCase(),
                              head,
                              right: i == columns.length - 1 ? pad : 8,
                            ),
                        ],
                      ),
                      ...rows.values.map(row),
                    ],
                    ),
                  ),
                ),
              ),
            ),
          if (extras.isNotEmpty)
            Padding(
              padding: EdgeInsets.fromLTRB(pad, 0, pad, 0),
              child: Container(
                padding: const EdgeInsets.only(top: 12),
                margin: const EdgeInsets.only(top: 12),
                decoration: const BoxDecoration(
                  border: Border(top: BorderSide(color: AppColors.lineSoft)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (var i = 0; i < extras.length; i++) ...[
                      if (i > 0) const SizedBox(height: 8),
                      ..._extra(extras[i]),
                    ],
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }

  /// "T1" -> "Turno 1"; "TOTAL" -> "Turno total"; el resto, tal cual.
  static String _rowName(String raw) {
    final m = RegExp(r'^T(\d)$').firstMatch(raw);
    if (m != null) return 'Turno ${m.group(1)}';
    if (raw.toUpperCase() == 'TOTAL') return 'Turno total';
    return raw;
  }

  /// Un dato suelto bajo la tabla. Los porcentajes llevan además su barra.
  static List<Widget> _extra(PlantField f) {
    final label = cleanLabel(
      f.name.replaceFirst('Turnos de hoy · ', '').replaceFirst('barra ', ''),
    );
    final pending = f.quality == 'pendiente';
    final pct = f.unit == '%' ? f.number : null;
    return [
      if (pct != null) ...[
        ClipRRect(
          borderRadius: BorderRadius.circular(999),
          child: SizedBox(
            height: 8,
            child: Row(
              // stretch: sin esto la barra mide 0 px de alto
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  flex: pct.round().clamp(0, 100).toInt(),
                  child: const ColoredBox(color: AppColors.run),
                ),
                Expanded(
                  flex: 100 - pct.round().clamp(0, 100).toInt(),
                  child: const ColoredBox(color: AppColors.pause),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 8),
      ],
      _kv(
        label,
        pending ? 'Pendiente' : f.valueText,
        pct != null ? AppColors.run : AppColors.ink,
        pct != null ? FontWeight.w600 : FontWeight.w400,
      ),
    ];
  }

  static Widget _cell(String text, TextStyle style, {double right = 8}) =>
      Padding(
        padding: EdgeInsets.fromLTRB(8, 10, right, 10),
        child: Text(
          text,
          softWrap: false,
          textAlign: TextAlign.right,
          style: style,
        ),
      );

  static Widget _kv(String k, String v, Color color, FontWeight weight) => Row(
    crossAxisAlignment: CrossAxisAlignment.baseline,
    textBaseline: TextBaseline.alphabetic,
    children: [
      Expanded(
        child: Text(
          k,
          style: AppText.sans(size: 12.5, color: AppColors.inkMuted),
        ),
      ),
      const SizedBox(width: 12),
      Text(
        v,
        style: AppText.mono(size: 12.5, color: color, weight: weight),
      ),
    ],
  );
}

/// Una fila de la tabla (un turno o el total).
class _ShiftRow {
  _ShiftRow(this.name);

  final String name;

  /// "06:00 – 14:00", o inicio y fin por separado.
  final List<String> schedule = [];

  /// El PLC marca este turno como el que está en curso.
  bool current = false;

  /// Columna -> campo.
  final Map<String, PlantField> cells = {};

  bool get isTotal => name.toLowerCase().contains('total');

  String get sub {
    final s = schedule.join(' – ');
    if (!current) return s;
    return s.isEmpty ? 'en curso' : '$s · en curso';
  }
}
