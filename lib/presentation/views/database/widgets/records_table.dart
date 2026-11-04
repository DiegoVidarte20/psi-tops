import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import '../../../../core/responsive/breakpoints.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_text.dart';
import '../../../../core/utils/format.dart';
import '../../../../data/models/plc_api_models.dart';
import '../../../widgets/app_button.dart';
import '../../../widgets/app_card.dart';
import '../../../widgets/app_toast.dart';
import '../../../widgets/app_data_table.dart';
import '../../../widgets/pagination_bar.dart';
import '../../../widgets/select_field.dart';
import '../../../widgets/text_input_field.dart';
import '../logic/database_controller.dart';

/// "Tabla de registros": lecturas de Plc_VR (GET /plc-vr) con las columnas
/// marcadas, paginación del servidor y búsqueda dentro de la página.
class RecordsTable extends StatefulWidget {
  const RecordsTable({super.key, required this.ctrl});

  final DatabaseController ctrl;

  @override
  State<RecordsTable> createState() => _RecordsTableState();
}

class _RecordsTableState extends State<RecordsTable> {
  late final _search = TextEditingController(text: widget.ctrl.query);

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  /// Contenido de una celda según la columna de Plc_VR.
  Widget _cell(DbColumn c, PlcVrRecord r) {
    final text = AppText.sans(size: 12.5);
    final mono = AppText.mono(size: 12.5);
    Text t(String v, TextStyle st) => Text(v, softWrap: false, style: st);
    switch (c.key) {
      case 'id':
        return t('${r.id}', mono.copyWith(color: AppColors.inkMuted));
      case 'fecha_hora':
        return t(
          r.time == null ? '—' : _fmtTime(r.time!),
          mono.copyWith(fontWeight: FontWeight.w500),
        );
      case 'maquina':
        return t(r.machine, text.copyWith(fontWeight: FontWeight.w600));
      case 'variable':
        return t(r.variable, mono);
      case 'valor':
        return t(
          r.value == null ? '—' : _fmtValue(r.value!),
          mono.copyWith(fontWeight: FontWeight.w600),
        );
      case 'unidad':
        return t(r.unit ?? '', text.copyWith(color: AppColors.inkMuted));
      case 'estado':
        final ok = (r.state ?? 'ok') == 'ok';
        return ok
            ? TablePill(r.state ?? 'ok')
            : TablePill(
                r.state!,
                bg: AppColors.pauseSoft,
                fg: AppColors.pauseStrong,
              );
      case 'id_turnos':
        // El turno elegido al grabar: "Turno 1", "Turno 2"…
        final s = widget.ctrl.shift(r.shiftId);
        return t(
          r.shiftId == null ? '—' : (s?.label ?? 'Turno #${r.shiftId}'),
          text,
        );
      case 'id_usuario':
        final s = widget.ctrl.shift(r.shiftId);
        return t(
          s?.user ?? (r.userId == null ? '—' : '#${r.userId}'),
          text,
        );
      case 'tag_plc':
        if (r.tagPlc == null) {
          return t('—', mono.copyWith(color: AppColors.inkMuted));
        }
        return _TagLink(
          tag: r.tagPlc!,
          onTap: widget.ctrl.loading ? null : () => _filterByTag(r),
        );
    }
    return const SizedBox.shrink();
  }

  /// Tocar un tag: filtra por su máquina + variable.
  Future<void> _filterByTag(PlcVrRecord r) async {
    final n = await widget.ctrl.filterByRecord(r);
    if (!mounted) return;
    if (widget.ctrl.error != null) {
      AppToast.error(
        context,
        'No se pudo consultar',
        description: widget.ctrl.error,
      );
    } else {
      AppToast.success(
        context,
        'Filtrado por ${r.tagPlc}',
        description: '${formatNumber(n)} registros · ${r.machine} · ${r.variable}',
      );
    }
  }

  static String _two(int v) => v.toString().padLeft(2, '0');

  static String _fmtTime(DateTime d) =>
      '${_two(d.day)}/${_two(d.month)}/${d.year} '
      '${_two(d.hour)}:${_two(d.minute)}:${_two(d.second)}';

  /// Hasta 3 decimales, sin ceros de sobra (22.5 -> "22,5").
  static String _fmtValue(double v) {
    if (v == v.roundToDouble()) return formatNumber(v);
    final s = v.toStringAsFixed(3).replaceAll(RegExp(r'0+$'), '');
    final dec = s.split('.').last.length;
    return formatNumber(v, dec);
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = widget.ctrl;
    final rows = ctrl.pageRows;
    final total = ctrl.total;
    final cols = ctrl.visibleColumns;

    final columns = [
      for (final c in cols)
        AppTableColumn(
          c.label,
          alignRight: c.key == 'valor',
          flex: c.key == 'variable',
          // ID y Fecha/hora: clic para cambiar el orden.
          header: c.key == 'id' || c.key == 'fecha_hora'
              ? _SortHeader(
                  label: c.label,
                  ascending: ctrl.ascending,
                  onTap: ctrl.loading ? null : ctrl.toggleOrder,
                )
              : null,
        ),
    ];

    final tableRows = [
      for (final r in rows)
        AppTableRow([for (final c in cols) _cell(c, r)]),
    ];

    final String empty;
    if (ctrl.error != null) {
      empty = 'No se pudo consultar la base: ${ctrl.error}';
    } else if (ctrl.loading) {
      empty = 'Consultando la base de datos…';
    } else if (cols.isEmpty) {
      empty = 'Marque al menos una columna en «Columnas a visualizar».';
    } else if (ctrl.query.trim().isNotEmpty && ctrl.rows.isNotEmpty) {
      empty = 'Ninguna fila de esta página coincide con «${ctrl.query.trim()}».';
    } else {
      empty = 'Ningún registro coincide con los filtros aplicados.';
    }

    return AppCard(
      clip: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Wrap(
                  spacing: 12,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.end,
                  children: [
                    Text(
                      'Tabla de registros',
                      style: AppText.sans(size: 14, weight: FontWeight.w700),
                    ),
                    Text(
                      ctrl.loading && total == 0
                          ? 'Consultando…'
                          : '${formatNumber(total)} registros filtrados · mostrando ${ctrl.rangeLabel} · ${ctrl.ascending ? 'más antiguos primero' : 'más nuevos primero'}',
                      style: AppText.sans(size: 12, color: AppColors.inkMuted),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    SizedBox(
                      width: context.isSm ? 300 : double.infinity,
                      child: TextInputField(
                        controller: _search,
                        // Busca solo en las filas cargadas (la página).
                        hint: 'Buscar en estas ${ctrl.rows.length} filas…',
                        prefixIcon: LucideIcons.search,
                        height: 36,
                        fontSize: 13,
                        onChanged: ctrl.setQuery,
                      ),
                    ),
                    SizedBox(
                      width: 200,
                      child: SelectField<bool>(
                        key: const ValueKey('db-order'),
                        compact: true,
                        value: ctrl.ascending,
                        options: const {
                          false: 'Más nuevos primero',
                          true: 'Más antiguos primero',
                        },
                        onChanged: ctrl.setAscending,
                      ),
                    ),
                    AppButton(
                      label: ctrl.loading ? 'Actualizando…' : 'Actualizar',
                      size: AppButtonSize.sm,
                      height: 36,
                      variant: AppButtonVariant.outline,
                      icon: const Icon(LucideIcons.refreshCw, size: 14),
                      onPressed: ctrl.loading ? null : ctrl.reload,
                    ),
                  ],
                ),
              ],
            ),
          ),
          if (cols.isEmpty)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 40),
              decoration: const BoxDecoration(
                border: Border(top: BorderSide(color: AppColors.line)),
              ),
              child: Text(
                empty,
                textAlign: TextAlign.center,
                style: AppText.sans(size: 13, color: AppColors.inkMuted),
              ),
            )
          else
          AppDataTable(
            // El ancho lo da el contenido (ver AppDataTable): no se corta.
            minWidth: 0,
            columns: columns,
            rows: tableRows,
            cellPadding: const EdgeInsets.symmetric(
              horizontal: 12,
              vertical: 12,
            ),
            headerPadding: const EdgeInsets.symmetric(
              horizontal: 12,
              vertical: 10,
            ),
            emptyMessage: empty,
          ),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            decoration: const BoxDecoration(
              border: Border(top: BorderSide(color: AppColors.line)),
            ),
            child: Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 12,
              runSpacing: 12,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      'Filas por página',
                      style: AppText.sans(
                        size: 12.5,
                        color: AppColors.inkMuted,
                      ),
                    ),
                    const SizedBox(width: 8),
                    SizedBox(
                      width: 76,
                      child: SelectField<int>(
                        compact: true,
                        value: ctrl.perPage,
                        options: const {25: '25', 50: '50', 100: '100'},
                        onChanged: ctrl.setPerPage,
                      ),
                    ),
                  ],
                ),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  child: PaginationBar(
                    page: ctrl.page,
                    pageCount: ctrl.pageCount,
                    onPage: ctrl.setPage,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Encabezado ordenable: "ID ↑" / "ID ↓". Un clic invierte el orden.
class _SortHeader extends StatelessWidget {
  const _SortHeader({
    required this.label,
    required this.ascending,
    required this.onTap,
  });

  final String label;
  final bool ascending;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    label:
        'Ordenar por ${label.toLowerCase()}: ${ascending ? 'más antiguos primero' : 'más nuevos primero'}',
    child: MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              label.toUpperCase(),
              softWrap: false,
              style: AppText.overline(color: AppColors.ink),
            ),
            const SizedBox(width: 4),
            Icon(
              ascending ? LucideIcons.arrowUp : LucideIcons.arrowDown,
              size: 12,
              color: AppColors.primary,
            ),
          ],
        ),
      ),
    ),
  );
}

/// Tag del PLC como link: al tocarlo filtra la tabla por ese tag.
class _TagLink extends StatefulWidget {
  const _TagLink({required this.tag, required this.onTap});

  final String tag;
  final VoidCallback? onTap;

  @override
  State<_TagLink> createState() => _TagLinkState();
}

class _TagLinkState extends State<_TagLink> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final enabled = widget.onTap != null;
    return Tooltip(
      message: 'Filtrar por este tag',
      child: Semantics(
        button: true,
        label: 'Filtrar por ${widget.tag}',
        child: MouseRegion(
          cursor: enabled ? SystemMouseCursors.click : MouseCursor.defer,
          onEnter: (_) => setState(() => _hover = true),
          onExit: (_) => setState(() => _hover = false),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: widget.onTap,
            child: Text(
              widget.tag,
              softWrap: false,
              style: AppText.mono(
                size: 12.5,
                color: AppColors.primary,
              ).copyWith(
                decoration: _hover && enabled
                    ? TextDecoration.underline
                    : TextDecoration.none,
                decorationColor: AppColors.primary,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
