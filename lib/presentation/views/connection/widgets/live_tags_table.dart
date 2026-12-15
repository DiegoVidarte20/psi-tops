import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import '../../../../core/responsive/breakpoints.dart';
import '../../../../core/state/plc_controller.dart';
import '../../../../core/state/recording_controller.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_text.dart';
import '../../../../core/utils/format.dart';
import '../../../../core/utils/time.dart';
import '../../../../data/models/plc.dart';
import '../../../../data/models/plc_api_models.dart';
import '../logic/tag_groups.dart';
import '../../../widgets/app_button.dart';
import '../../../widgets/text_input_field.dart';
import '../../../widgets/text_link.dart';

/// Valor de un tag listo para mostrar. [type] es el tipo OPC UA/S7
/// ("Float", "TIME"...): TIME llega en milisegundos.
String formatTagValue(Object? v, {String? type}) {
  if (v == null) return '—';
  if (v is bool) return v ? 'ON' : 'OFF';
  final t = (type ?? '').toUpperCase();
  if (v is num && (t == 'TIME' || t == 'TIME_MS')) {
    return '${formatNumber(v)} ms';
  }
  if (v is int) return formatNumber(v);
  if (v is double) {
    if (v.isNaN || v.isInfinite) return '$v';
    if (v == v.roundToDouble()) return formatNumber(v);
    // Hasta 3 decimales, sin ceros de relleno: 22.5 -> "22,5".
    return formatNumber(v, 3).replaceFirst(RegExp(r',?0+$'), '');
  }
  if (v is List) return '[${v.map((e) => formatTagValue(e)).join(', ')}]';
  return v.toString();
}

/// Hora de una lectura: "14:32:10" si es de hoy, "21/10 14:32" si no.
String formatTagTime(DateTime t) {
  final now = DateTime.now();
  if (t.year == now.year && t.month == now.month && t.day == now.day) {
    return formatClock(t);
  }
  return '${pad2(t.day)}/${pad2(t.month)} ${formatClock(t, withSeconds: false)}';
}

/// Tags de un PLC con su valor en vivo (opción A del diseño):
/// - caja de alto fijo con scroll interno y cabecera fija,
/// - filtros por tipo, buscador y vista agrupada / lista plana,
/// - DB -> sueltas, estructuras y arrays; cada array de estructuras es una
///   MATRIZ (fila = elemento, columna = campo) en web y TARJETAS en celular.
class LiveTagsTable extends StatefulWidget {
  const LiveTagsTable({super.key, required this.plc});

  final PlcInfo plc;

  @override
  State<LiveTagsTable> createState() => _LiveTagsTableState();
}

class _LiveTagsTableState extends State<LiveTagsTable> {
  /// Con más tags que esto, estructuras y arrays arrancan plegados.
  static const _expandUpTo = 60;

  /// Filas de una matriz (web) / tarjetas (celular) antes de "Mostrar los N".
  static const _matrixRows = 10;
  static const _cardRows = 3;
  static const _flatPage = 200;

  String _query = '';
  TagKind? _kind;
  bool _onlySel = false;
  bool _flat = false;
  int _flatShown = _flatPage;

  /// Grupos abiertos/cerrados a mano: clave -> abierto.
  final Map<String, bool> _open = {};

  /// Arrays con todos sus elementos visibles.
  final Set<String> _showAll = {};

  bool _isOpen(String key, {required bool byDefault}) =>
      _open[key] ?? byDefault;

  void _toggle(String key, bool current) =>
      setState(() => _open[key] = !current);

  bool _matches(LiveTag t, String q, _Sel sel, bool onlySel) {
    if (onlySel && !sel.has(t)) return false;
    if (_kind != null && tagKindOf(t) != _kind) return false;
    if (q.isEmpty) return true;
    return t.name.toLowerCase().contains(q) ||
        (t.type ?? '').toLowerCase().contains(q);
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = PlcScope.of(context);
    final rec = RecordingScope.of(context);
    final sel = _Sel(rec, widget.plc.id);
    final all = ctrl.tagsOf(widget.plc.id);
    final q = _query.trim().toLowerCase();
    final onlySel = _onlySel && sel.selected.isNotEmpty;
    final filtering = q.isNotEmpty || _kind != null || onlySel;
    final visible = filtering
        ? all.where((t) => _matches(t, q, sel, onlySel)).toList()
        : all;

    final counts = <TagKind, int>{};
    for (final t in all) {
      final k = tagKindOf(t);
      counts[k] = (counts[k] ?? 0) + 1;
    }

    // PLC sin conexión pero con datos: se muestran los últimos valores.
    final stale = widget.plc.status != PlcStatus.connected && all.isNotEmpty;
    final blocks = _flat ? const <TagBlock>[] : groupTags(visible);
    final collapse = !filtering && all.length > _expandUpTo;
    final lastAt = ctrl.lastValueOf(widget.plc.id);

    final header = Wrap(
      alignment: WrapAlignment.spaceBetween,
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 12,
      runSpacing: 10,
      children: [
        Text.rich(
          TextSpan(
            children: [
              TextSpan(
                text: 'Variables del PLC',
                style: AppText.sans(size: 15, weight: FontWeight.w700),
              ),
              TextSpan(
                text: '  ${formatNumber(all.length)}',
                style: AppText.mono(size: 13, color: AppColors.inkMuted),
              ),
            ],
          ),
        ),
        if (all.isNotEmpty)
          Wrap(
            spacing: 12,
            runSpacing: 10,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              if (!_flat && collapse)
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TextLink(
                      label: 'Abrir todo',
                      size: 12.5,
                      onTap: () => setState(() {
                        for (final b in groupTags(all)) {
                          _open['db|${b.name}'] = true;
                          for (final s in b.sections) {
                            _open['sec|${b.name}|${s.name}'] = true;
                          }
                          for (final a in b.arrays) {
                            _open['arr|${b.name}|${a.name}'] = true;
                          }
                        }
                      }),
                    ),
                    const SizedBox(width: 12),
                    TextLink(
                      label: 'Cerrar todo',
                      size: 12.5,
                      onTap: () => setState(() {
                        for (final b in groupTags(all)) {
                          for (final s in b.sections) {
                            _open['sec|${b.name}|${s.name}'] = false;
                          }
                          for (final a in b.arrays) {
                            _open['arr|${b.name}|${a.name}'] = false;
                          }
                        }
                      }),
                    ),
                  ],
                ),
              _ViewToggle(
                flat: _flat,
                onChanged: (v) => setState(() {
                  _flat = v;
                  _flatShown = _flatPage;
                }),
              ),
              SizedBox(
                width: context.isSm ? 240 : double.infinity,
                child: TextInputField(
                  hint: 'Buscar variable o tipo…',
                  prefixIcon: LucideIcons.search,
                  height: context.isSm ? 36 : 44,
                  fontSize: 13,
                  onChanged: (v) => setState(() => _query = v),
                ),
              ),
            ],
          ),
      ],
    );

    final chips = [
      _KindChip(
        label: 'Todas',
        count: all.length,
        active: _kind == null && !onlySel,
        onTap: () => setState(() {
          _kind = null;
          _onlySel = false;
        }),
      ),
      if (sel.selected.isNotEmpty)
        _KindChip(
          key: const ValueKey('rec-only'),
          label: rec.isActive ? '● Grabando' : 'Solo marcadas',
          count: sel.selected.length,
          active: onlySel,
          danger: rec.isActive,
          onTap: () => setState(() => _onlySel = !_onlySel),
        ),
      for (final k in TagKind.values)
        if ((counts[k] ?? 0) > 0)
          _KindChip(
            label: k.label,
            count: counts[k]!,
            active: _kind == k,
            onTap: () => setState(() => _kind = _kind == k ? null : k),
          ),
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        header,
        if (all.isNotEmpty) ...[
          const SizedBox(height: 10),
          // Web: en filas. Celular: una fila con scroll horizontal.
          context.isSm
              ? Wrap(spacing: 8, runSpacing: 8, children: chips)
              : SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      for (final c in chips) ...[c, const SizedBox(width: 6)],
                    ],
                  ),
                ),
        ],
        const SizedBox(height: 12),
        if (stale) ...[
          _StaleBanner(status: widget.plc.status, lastAt: lastAt),
          const SizedBox(height: 12),
        ],
        if (rec.locked && sel.selected.isNotEmpty) ...[
          const _LockedNote(),
          const SizedBox(height: 12),
        ],
        if (all.isEmpty)
          _Empty(plc: widget.plc)
        else if (visible.isEmpty)
          const _Message('Ninguna variable coincide con el filtro.')
        else
          LayoutBuilder(
            builder: (context, c) {
              final wide = c.maxWidth >= 560;
              final items = _flat
                  ? _flatItems(visible, wide, stale, sel)
                  : _groupedItems(
                      blocks,
                      wide,
                      stale,
                      filtering,
                      collapse,
                      sel,
                    );
              // Web: caja con scroll propio (como mucho 60 % de la ventana,
              // así siempre queda página para hacer scroll fuera de ella).
              // Celular: SIN caja: la tabla crece y se hace scroll con la
              // página (un scroll dentro de otro deja al dedo atrapado).
              // Pocas filas: tampoco (no deja hueco vacío).
              final tall =
                  wide && (items.length > 14 || (!_flat && _hasOpenMatrix));
              final boxH = (MediaQuery.sizeOf(context).height * 0.6).clamp(
                320.0,
                620.0,
              );
              final body = tall
                  ? SizedBox(
                      height: boxH,
                      child: ListView.builder(
                        padding: EdgeInsets.zero,
                        itemCount: items.length,
                        itemBuilder: (_, i) => items[i](),
                      ),
                    )
                  : Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [for (final b in items) b()],
                    );
              return Container(
                clipBehavior: Clip.antiAlias,
                decoration: BoxDecoration(
                  border: Border.all(color: AppColors.line),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // Cabecera fija: queda arriba mientras la caja hace scroll.
                    if (wide) const _HeaderRow(),
                    body,
                  ],
                ),
              );
            },
          ),
        if (all.isNotEmpty) ...[
          const SizedBox(height: 8),
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            spacing: 16,
            runSpacing: 4,
            children: [
              if (!_flat && context.isMd && !filtering)
                Text(
                  _summary(groupTags(all)),
                  style: AppText.sans(size: 12, color: AppColors.inkMuted),
                ),
              if (lastAt != null)
                Text(
                  'Último valor ${_timeAt(lastAt, stale: stale)}',
                  style: AppText.sans(size: 12, color: AppColors.inkMuted),
                ),
            ],
          ),
        ],
      ],
    );
  }

  bool _hasOpenMatrix = false;

  /// "506 variables = 3 sueltas + 43 en Data + 180 en Data.Real32 + …"
  String _summary(List<TagBlock> blocks) {
    final parts = <String>[];
    var total = 0;
    for (final b in blocks) {
      for (final s in b.sections) {
        total += s.tags.length;
        parts.add(
          s.name.isEmpty
              ? '${s.tags.length} sueltas'
              : '${s.tags.length} en ${s.name}',
        );
      }
      for (final a in b.arrays) {
        total += a.count;
        parts.add('${a.count} en ${a.name}');
      }
    }
    if (parts.length < 2) return '';
    return '${formatNumber(total)} variables = ${parts.join(' + ')}';
  }

  List<Widget Function()> _flatItems(
    List<LiveTag> tags,
    bool wide,
    bool stale,
    _Sel sel,
  ) {
    final sorted = [...tags]..sort((a, b) => naturalCompare(a.name, b.name));
    final shown = sorted.take(_flatShown).toList();
    return [
      for (final t in shown)
        () => _TagRow(
          tag: t,
          label: '${t.group}.${t.shortName}',
          indent: 0,
          wide: wide,
          stale: stale,
          sel: sel,
        ),
      if (sorted.length > shown.length)
        () => _MoreRow(
          text:
              'Mostrando ${formatNumber(shown.length)} de ${formatNumber(sorted.length)}',
          action: 'Mostrar ${formatNumber(_flatPage)} más',
          onTap: () => setState(() => _flatShown += _flatPage),
        ),
    ];
  }

  List<Widget Function()> _groupedItems(
    List<TagBlock> blocks,
    bool wide,
    bool stale,
    bool filtering,
    bool collapse,
    _Sel sel,
  ) {
    final items = <Widget Function()>[];
    _hasOpenMatrix = false;
    for (final b in blocks) {
      final dbKey = 'db|${b.name}';
      final dbOpen = filtering || _isOpen(dbKey, byDefault: true);
      final dbTags = [
        for (final s in b.sections) ...s.tags,
        for (final a in b.arrays) ...a.tags,
      ];
      items.add(
        () => _GroupRow(
          name: b.name,
          count: b.count,
          selected: sel.countOf(dbTags),
          box: sel.box('rec-db|${b.name}', dbTags, 'todo ${b.name}'),
          detail: [
            if (b.looseCount > 0) '${b.looseCount} sueltas',
            if (b.structCount > 0)
              '${b.structCount} estructura${b.structCount == 1 ? '' : 's'}',
            if (b.arrayCount > 0)
              '${b.arrayCount} array${b.arrayCount == 1 ? '' : 's'}',
          ].join(' · '),
          open: dbOpen,
          onTap: filtering ? null : () => _toggle(dbKey, dbOpen),
        ),
      );
      if (!dbOpen) continue;

      for (final s in b.sections) {
        if (s.name.isEmpty) {
          for (final t in s.tags) {
            items.add(
              () => _TagRow(
                tag: t,
                label: t.leafName,
                indent: 1,
                wide: wide,
                stale: stale,
                sel: sel,
              ),
            );
          }
          continue;
        }
        final key = 'sec|${b.name}|${s.name}';
        final open = filtering || _isOpen(key, byDefault: !collapse);
        items.add(
          () => _SectionRow(
            name: s.name,
            preview: s.tags.length > 1
                ? _preview(s.tags.map((t) => t.leafName))
                : null,
            count: s.tags.length,
            selected: sel.countOf(s.tags),
            box: sel.box('rec-sec|${s.name}', s.tags, 'estructura ${s.name}'),
            open: open,
            onTap: filtering ? null : () => _toggle(key, open),
          ),
        );
        if (!open) continue;
        for (final t in s.tags) {
          items.add(
            () => _TagRow(
              tag: t,
              label: t.leafName,
              indent: 2,
              wide: wide,
              stale: stale,
              sel: sel,
            ),
          );
        }
      }

      for (final a in b.arrays) {
        final key = 'arr|${b.name}|${a.name}';
        final open = filtering || _isOpen(key, byDefault: !collapse);
        items.add(
          () => _ArrayHeader(
            array: a,
            selected: sel.countOf(a.tags),
            box: sel.box('rec-arr|${a.name}', a.tags, 'array ${a.name}'),
            open: open,
            onTap: filtering ? null : () => _toggle(key, open),
          ),
        );
        if (!open) continue;
        _hasOpenMatrix = true;
        final all = _showAll.contains(key);
        void toggleAll() => setState(
          () => all ? _showAll.remove(key) : _showAll.add(key),
        );
        items.add(
          () => wide
              ? _ArrayMatrix(
                  array: a,
                  limit: all ? null : _matrixRows,
                  stale: stale,
                  sel: sel,
                  onToggleAll: toggleAll,
                )
              : _ArrayCards(
                  array: a,
                  limit: all ? null : _cardRows,
                  stale: stale,
                  sel: sel,
                  onToggleAll: toggleAll,
                ),
        );
      }
    }
    return items;
  }

  /// "InitRequest, InitDone, Heartbeat, DigitalOutput[…]"
  static String _preview(Iterable<String> names) {
    final seen = <String>[];
    for (final n in names) {
      final base = n.replaceFirst(RegExp(r'\[\d+\]$'), '[…]');
      if (!seen.contains(base)) seen.add(base);
      if (seen.length == 5) break;
    }
    return seen.join(', ');
  }
}

// ---------------------------------------------------------------------------
// Selección para el grabado
// ---------------------------------------------------------------------------

/// Lo que la tabla necesita del grabado para un PLC.
class _Sel {
  _Sel(this.rec, this.plcId) : selected = rec.selectedOf(plcId);

  final RecordingController rec;
  final String plcId;
  final Set<String> selected;

  /// Grabando o en pausa: la selección no se puede cambiar.
  bool get locked => rec.locked;
  bool get active => rec.isActive;

  bool has(LiveTag t) => selected.contains(t.name);

  /// La columna `valor` de Plc_VR es numérica: los textos no se graban.
  static bool recordable(LiveTag t) => tagKindOf(t) != TagKind.text;

  int countOf(Iterable<LiveTag> tags) => tags.where(has).length;

  /// true = todos, false = ninguno, null = algunos (solo los que se pueden
  /// grabar).
  bool? stateOf(Iterable<LiveTag> tags) {
    var on = 0, n = 0;
    for (final t in tags.where(recordable)) {
      n++;
      if (has(t)) on++;
    }
    if (on == 0) return false;
    return on == n ? true : null;
  }

  VoidCallback? toggleOne(LiveTag t) => locked || !recordable(t)
      ? null
      : () => rec.toggle(plcId, t.name);

  /// Marca todos, o desmarca si ya estaban todos (salta los textos).
  VoidCallback? toggleAll(List<LiveTag> tags) {
    final ok = tags.where(recordable).toList();
    if (locked || ok.isEmpty) return null;
    return () => rec.setMany(
      plcId,
      ok.map((t) => t.name),
      stateOf(ok) != true,
    );
  }

  Widget box(String key, List<LiveTag> tags, String label) => _RecBox(
    key: ValueKey(key),
    state: stateOf(tags),
    onTap: toggleAll(tags),
    recording: active,
    label: 'Grabar $label',
  );
}

/// Casilla de grabado (tri-estado). Grabando: punto rojo en lo que se graba.
class _RecBox extends StatelessWidget {
  const _RecBox({
    super.key,
    required this.state,
    required this.onTap,
    required this.recording,
    required this.label,
  });

  final bool? state;
  final VoidCallback? onTap;
  final bool recording;
  final String label;

  @override
  Widget build(BuildContext context) {
    if (recording) {
      return SizedBox(
        width: 28,
        height: 28,
        child: Center(
          child: state == false
              ? const SizedBox.shrink()
              : Container(
                  width: 8,
                  height: 8,
                  decoration: BoxDecoration(
                    color: state == true ? AppColors.stop : null,
                    border: Border.all(color: AppColors.stop, width: 1.5),
                    shape: BoxShape.circle,
                  ),
                ),
        ),
      );
    }
    final on = state != false;
    final box = AnimatedContainer(
      duration: const Duration(milliseconds: 120),
      width: 16,
      height: 16,
      decoration: BoxDecoration(
        color: on ? AppColors.primary : AppColors.white,
        borderRadius: BorderRadius.circular(4),
        border: Border.all(
          color: on ? AppColors.primary : AppColors.lineStrong,
          width: 1.5,
        ),
      ),
      child: on
          ? Icon(
              state == true ? LucideIcons.check : LucideIcons.minus,
              size: 12,
              color: Colors.white,
            )
          : null,
    );
    // Sin acción = no se puede grabar (texto): casilla apagada.
    final enabled = onTap != null;
    final cell = Semantics(
      checked: state == true,
      mixed: state == null,
      enabled: enabled,
      label: label,
      button: true,
      child: MouseRegion(
        cursor: enabled ? SystemMouseCursors.click : MouseCursor.defer,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(6),
            child: Opacity(opacity: enabled ? 1 : 0.35, child: box),
          ),
        ),
      ),
    );
    return enabled ? cell : Tooltip(message: label, child: cell);
  }
}

/// Aviso: mientras se graba la selección está bloqueada.
class _LockedNote extends StatelessWidget {
  const _LockedNote();

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
    decoration: BoxDecoration(
      color: AppColors.surface,
      borderRadius: BorderRadius.circular(6),
    ),
    child: Row(
      children: [
        const Icon(LucideIcons.lock, size: 15, color: AppColors.offlineStrong),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            'La selección está bloqueada mientras se graba. Para cambiar qué se graba, detenga el grabado.',
            style: AppText.sans(size: 12.5, color: AppColors.offlineStrong),
          ),
        ),
      ],
    ),
  );
}

/// "73 / 506" cuando hay variables marcadas; si no, solo el total.
Widget _countLabel(int selected, int count, Color plain) => Text(
  selected > 0
      ? '${formatNumber(selected)} / ${formatNumber(count)}'
      : formatNumber(count),
  style: AppText.mono(
    size: 12,
    weight: selected > 0 ? FontWeight.w600 : FontWeight.w400,
    color: selected > 0 ? AppColors.primaryStrong : plain,
  ),
);

String _timeAt(DateTime? t, {bool stale = false}) =>
    t == null ? '—' : (stale ? formatTagTime(t) : formatClock(t));

// ---------------------------------------------------------------------------
// Controles
// ---------------------------------------------------------------------------

class _KindChip extends StatelessWidget {
  const _KindChip({
    super.key,
    required this.label,
    required this.count,
    required this.active,
    required this.onTap,
    this.danger = false,
  });

  final String label;
  final int count;
  final bool active;
  final VoidCallback onTap;

  /// Rojo (variables grabándose).
  final bool danger;

  @override
  Widget build(BuildContext context) => _Tappable(
    onTap: onTap,
    child: Container(
      padding: EdgeInsets.symmetric(
        horizontal: 12,
        vertical: context.isSm ? 6 : 9,
      ),
      decoration: BoxDecoration(
        color: active
            ? (danger ? AppColors.stopSoft : AppColors.primarySoft)
            : AppColors.white,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(
          color: active
              ? (danger ? AppColors.stop : AppColors.primary)
              : (danger ? AppColors.stop.withValues(alpha: 0.4) : AppColors.line),
        ),
      ),
      child: Text.rich(
        TextSpan(
          children: [
            TextSpan(
              text: '$label ',
              style: AppText.sans(
                size: 12.5,
                weight: active ? FontWeight.w600 : FontWeight.w500,
                color: danger
                    ? AppColors.stopStrong
                    : (active ? AppColors.primaryStrong : AppColors.inkMuted),
              ),
            ),
            TextSpan(
              text: formatNumber(count),
              style: AppText.mono(
                size: 12,
                color: danger
                    ? AppColors.stopStrong
                    : (active ? AppColors.primaryStrong : AppColors.inkMuted),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

class _ViewToggle extends StatelessWidget {
  const _ViewToggle({required this.flat, required this.onChanged});

  final bool flat;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    Widget seg(String label, bool value) {
      final a = flat == value;
      return _Tappable(
        onTap: () => onChanged(value),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          decoration: BoxDecoration(
            color: a ? AppColors.white : AppColors.white.withValues(alpha: 0),
            borderRadius: BorderRadius.circular(4),
            boxShadow: a
                ? const [
                    BoxShadow(
                      color: Color(0x14000000),
                      blurRadius: 2,
                      offset: Offset(0, 1),
                    ),
                  ]
                : null,
          ),
          child: Text(
            label,
            style: AppText.sans(
              size: 12.5,
              weight: FontWeight.w600,
              color: a ? AppColors.ink : AppColors.inkMuted,
            ),
          ),
        ),
      );
    }

    return Semantics(
      label: 'Vista',
      child: Container(
        padding: const EdgeInsets.all(3),
        decoration: BoxDecoration(
          color: AppColors.surface,
          border: Border.all(color: AppColors.line),
          borderRadius: BorderRadius.circular(6),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            seg('Agrupada', false),
            const SizedBox(width: 3),
            seg('Lista plana', true),
          ],
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Filas
// ---------------------------------------------------------------------------

class _HeaderRow extends StatelessWidget {
  const _HeaderRow();

  @override
  Widget build(BuildContext context) {
    Widget h(String t, {TextAlign align = TextAlign.left}) => Text(
      t.toUpperCase(),
      textAlign: align,
      style: AppText.overline(size: 10.5),
    );
    return Container(
      color: AppColors.surface,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
      child: Row(
        children: [
          SizedBox(width: 34, child: h('Rec')),
          Expanded(flex: 5, child: h('Variable')),
          Expanded(flex: 2, child: h('Tipo')),
          Expanded(flex: 3, child: h('Valor', align: TextAlign.right)),
          Expanded(flex: 2, child: h('Actualizado', align: TextAlign.right)),
        ],
      ),
    );
  }
}

Widget _chevron(bool open, Color color, [double size = 14]) => Icon(
  open ? LucideIcons.chevronDown : LucideIcons.chevronRight,
  size: size,
  color: color,
);

class _GroupRow extends StatelessWidget {
  const _GroupRow({
    required this.name,
    required this.count,
    required this.selected,
    required this.box,
    required this.detail,
    required this.open,
    this.onTap,
  });

  final String name;
  final int count;
  final int selected;
  final Widget box;
  final String detail;
  final bool open;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => _Tappable(
    onTap: onTap,
    child: Container(
      decoration: const BoxDecoration(
        color: AppColors.primarySoft,
        border: Border(top: BorderSide(color: AppColors.line)),
      ),
      padding: const EdgeInsets.fromLTRB(6, 3, 12, 3),
      child: Row(
        children: [
          box,
          const SizedBox(width: 2),
          _chevron(open, AppColors.primary),
          const SizedBox(width: 4),
          const Icon(LucideIcons.database, size: 13, color: AppColors.primary),
          const SizedBox(width: 6),
          // Expanded: ocupa todo el sobrante, así el conteo va al borde.
          Expanded(
            child: Text.rich(
              TextSpan(
                children: [
                  TextSpan(
                    text: name,
                    style: AppText.mono(
                      size: 12.5,
                      weight: FontWeight.w600,
                      color: AppColors.primaryStrong,
                    ),
                  ),
                  if (detail.isNotEmpty && context.isSm)
                    TextSpan(
                      text: '  · $detail',
                      style: AppText.sans(
                        size: 12,
                        color: AppColors.primaryStrong,
                      ),
                    ),
                ],
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          const SizedBox(width: 8),
          _countLabel(selected, count, AppColors.primaryStrong),
        ],
      ),
    ),
  );
}

class _SectionRow extends StatelessWidget {
  const _SectionRow({
    required this.name,
    required this.count,
    required this.selected,
    required this.box,
    required this.open,
    this.preview,
    this.onTap,
  });

  final String name;
  final String? preview;
  final int count;
  final int selected;
  final Widget box;
  final bool open;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => _Tappable(
    onTap: onTap,
    child: Container(
      constraints: const BoxConstraints(minHeight: 44),
      decoration: const BoxDecoration(
        color: AppColors.white,
        border: Border(top: BorderSide(color: AppColors.lineSoft)),
      ),
      padding: const EdgeInsets.fromLTRB(6, 4, 12, 4),
      child: Row(
        children: [
          box,
          const SizedBox(width: 2),
          _chevron(open, AppColors.inkMuted),
          const SizedBox(width: 8),
          // Expanded: ocupa todo el sobrante, así el conteo va al borde.
          Expanded(
            child: Row(
              children: [
                Flexible(
                  child: Text(
                    name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppText.mono(size: 12.5, weight: FontWeight.w600),
                  ),
                ),
                if (preview != null && !open && context.isMd) ...[
                  const SizedBox(width: 10),
                  Flexible(
                    flex: 3,
                    child: Text(
                      preview!,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppText.sans(size: 12, color: AppColors.inkMuted),
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(width: 8),
          _countLabel(selected, count, AppColors.inkMuted),
        ],
      ),
    ),
  );
}

class _ArrayHeader extends StatelessWidget {
  const _ArrayHeader({
    required this.array,
    required this.selected,
    required this.box,
    required this.open,
    this.onTap,
  });

  final TagArray array;
  final int selected;
  final Widget box;
  final bool open;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final range = '[${array.first}..${array.last}]';
    return _Tappable(
      onTap: onTap,
      child: Container(
        constraints: const BoxConstraints(minHeight: 44),
        decoration: const BoxDecoration(
          color: AppColors.white,
          border: Border(top: BorderSide(color: AppColors.lineSoft)),
        ),
        padding: const EdgeInsets.fromLTRB(6, 4, 12, 4),
        child: Row(
          children: [
            box,
            const SizedBox(width: 2),
            _chevron(open, AppColors.inkMuted),
            const SizedBox(width: 8),
            // Expanded: ocupa todo el sobrante, así el conteo va al borde.
            Expanded(
              child: Row(
                children: [
                  Flexible(
                    child: Text(
                      array.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppText.mono(size: 12.5, weight: FontWeight.w600),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: AppColors.primarySoft,
                      borderRadius: BorderRadius.circular(4),
                    ),
                    child: Text(
                      context.isSm ? 'ARRAY $range' : '[${array.length}]',
                      style: AppText.mono(
                        size: 10.5,
                        weight: FontWeight.w600,
                        color: AppColors.primaryStrong,
                      ),
                    ),
                  ),
                  if (context.isMd) ...[
                    const SizedBox(width: 10),
                    Flexible(
                      child: Text(
                        '${array.length} elementos × ${array.fields.length} campos',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppText.sans(
                          size: 12,
                          color: AppColors.inkMuted,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(width: 8),
            _countLabel(selected, array.count, AppColors.inkMuted),
          ],
        ),
      ),
    );
  }
}

/// Fila de un tag. Ancho: 4 columnas. Angosto: 2 líneas.
class _TagRow extends StatelessWidget {
  const _TagRow({
    required this.tag,
    required this.label,
    required this.indent,
    required this.wide,
    required this.sel,
    this.stale = false,
  });

  final LiveTag tag;
  final String label;
  final int indent;
  final bool wide;
  final bool stale;
  final _Sel sel;

  @override
  Widget build(BuildContext context) {
    final marked = sel.has(tag);
    final box = _RecBox(
      key: ValueKey('rec|${tag.name}'),
      state: marked,
      onTap: sel.toggleOne(tag),
      recording: sel.active,
      label: _Sel.recordable(tag)
          ? 'Grabar ${tag.shortName}'
          : '${tag.shortName} es texto: no se puede grabar',
    );
    final time = Text(
      _time(tag, stale: stale),
      textAlign: TextAlign.right,
      style: AppText.mono(size: wide ? 12 : 11, color: AppColors.inkMuted),
    );
    final bg = marked
        ? AppColors.primarySoft.withValues(alpha: 0.45)
        : AppColors.white.withValues(alpha: 0);
    if (wide) {
      return Container(
        decoration: BoxDecoration(
          color: bg,
          border: const Border(top: BorderSide(color: AppColors.lineSoft)),
        ),
        padding: const EdgeInsets.fromLTRB(6, 2, 14, 2),
        child: Row(
          children: [
            SizedBox(width: 42, child: Align(alignment: Alignment.centerLeft, child: box)),
            Expanded(
              flex: 5,
              child: Padding(
                padding: EdgeInsets.only(left: 16.0 * indent),
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppText.mono(size: 13),
                ),
              ),
            ),
            Expanded(
              flex: 2,
              child: Text(
                tag.type ?? '—',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppText.mono(size: 12, color: AppColors.inkMuted),
              ),
            ),
            Expanded(
              flex: 3,
              child: Align(
                alignment: Alignment.centerRight,
                child: _Value(tag, stale: stale),
              ),
            ),
            Expanded(flex: 2, child: time),
          ],
        ),
      );
    }
    return Container(
      decoration: BoxDecoration(
        color: bg,
        border: const Border(top: BorderSide(color: AppColors.lineSoft)),
      ),
      padding: EdgeInsets.fromLTRB(4.0 + 8 * indent, 5, 12, 5),
      child: Row(
        children: [
          box,
          const SizedBox(width: 4),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppText.mono(size: 13),
                ),
                const SizedBox(height: 2),
                Text(
                  tag.type ?? '—',
                  style: AppText.mono(size: 11.5, color: AppColors.inkMuted),
                ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              _Value(tag, size: 14, stale: stale),
              const SizedBox(height: 2),
              time,
            ],
          ),
        ],
      ),
    );
  }
}

class _MoreRow extends StatelessWidget {
  const _MoreRow({
    required this.text,
    required this.action,
    required this.onTap,
  });

  final String text;
  final String action;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Container(
    decoration: const BoxDecoration(
      border: Border(top: BorderSide(color: AppColors.lineSoft)),
    ),
    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
    child: Wrap(
      spacing: 12,
      runSpacing: 6,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        AppButton(
          label: action,
          size: AppButtonSize.sm,
          variant: AppButtonVariant.outline,
          onPressed: onTap,
        ),
        Text(text, style: AppText.sans(size: 12, color: AppColors.inkMuted)),
      ],
    ),
  );
}

// ---------------------------------------------------------------------------
// Arrays de estructuras
// ---------------------------------------------------------------------------

/// Web: matriz con una fila por elemento y una columna por campo. La casilla
/// de cada cabecera de columna marca ese campo en TODOS los elementos.
class _ArrayMatrix extends StatelessWidget {
  const _ArrayMatrix({
    required this.array,
    required this.limit,
    required this.stale,
    required this.sel,
    required this.onToggleAll,
  });

  final TagArray array;

  /// null = todos los elementos.
  final int? limit;
  final bool stale;
  final _Sel sel;
  final VoidCallback onToggleAll;

  @override
  Widget build(BuildContext context) {
    final indexes = array.elements.keys.toList();
    final shown = limit == null ? indexes : indexes.take(limit!).toList();
    final fields = array.fields;
    final colState = {for (final f in fields) f: sel.stateOf(array.column(f))};
    TextStyle headStyle([bool on = false]) => AppText.overline(
      size: 10.5,
      color: on ? AppColors.primaryStrong : AppColors.inkMuted,
    );
    // OJO: una celda `fill` no aporta alto a la fila (toma el de las demás).
    // Si todas fueran `fill` la fila mediría 0 px y la matriz no se vería.
    // La columna # (`fill: false`) fija el alto; las otras se estiran a él
    // para poder pintar de celeste la columna marcada.
    Widget cell(
      Widget child, {
      Alignment align = Alignment.centerRight,
      bool marked = false,
      bool fill = true,
    }) => TableCell(
      verticalAlignment: fill
          ? TableCellVerticalAlignment.fill
          : TableCellVerticalAlignment.middle,
      child: Container(
        constraints: fill ? null : const BoxConstraints(minHeight: 40),
        color: marked
            ? AppColors.primarySoft.withValues(alpha: 0.6)
            : AppColors.white.withValues(alpha: 0),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        alignment: align,
        child: child,
      ),
    );

    final table = Table(
      columnWidths: {
        0: const FixedColumnWidth(64),
        for (var i = 0; i < fields.length; i++)
          i + 1: const FlexColumnWidth(),
        // Ancho para "ACTUALIZADO" en una línea (con 96 se partía).
        fields.length + 1: const FixedColumnWidth(116),
      },
      border: const TableBorder(
        horizontalInside: BorderSide(color: AppColors.lineSoft),
      ),
      children: [
        TableRow(
          decoration: const BoxDecoration(color: AppColors.surface),
          children: [
            cell(
              Text('#', style: headStyle()),
              align: Alignment.centerLeft,
              fill: false,
            ),
            for (final f in fields)
              TableCell(
                verticalAlignment: TableCellVerticalAlignment.fill,
                child: Container(
                  color: colState[f] != false
                      ? AppColors.primarySoft
                      : AppColors.primarySoft.withValues(alpha: 0),
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  alignment: Alignment.centerRight,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _RecBox(
                        key: ValueKey('rec-col|${array.name}|$f'),
                        state: colState[f],
                        onTap: sel.toggleAll(array.column(f)),
                        recording: sel.active,
                        label: 'Grabar $f en todos los elementos',
                      ),
                      Flexible(
                        child: Text(
                          f.toUpperCase(),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: headStyle(colState[f] != false),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            cell(
              Text(
                'ACTUALIZADO',
                maxLines: 1,
                softWrap: false,
                overflow: TextOverflow.fade,
                style: headStyle(),
              ),
            ),
          ],
        ),
        for (final i in shown)
          TableRow(
            children: [
              cell(
                Text(
                  '[$i]',
                  style: AppText.mono(size: 12.5, color: AppColors.inkMuted),
                ),
                align: Alignment.centerLeft,
                fill: false,
              ),
              for (final f in fields)
                cell(
                  array.elements[i]![f] == null
                      ? Text(
                          '—',
                          style: AppText.mono(
                            size: 13,
                            color: AppColors.inkFaint,
                          ),
                        )
                      : _Value(array.elements[i]![f]!, stale: stale),
                  marked:
                      array.elements[i]![f] != null &&
                      sel.has(array.elements[i]![f]!),
                ),
              cell(
                Text(
                  _timeAt(array.lastAt(i), stale: stale),
                  style: AppText.mono(size: 12, color: AppColors.inkMuted),
                ),
              ),
            ],
          ),
      ],
    );

    return Container(
      decoration: const BoxDecoration(
        border: Border(top: BorderSide(color: AppColors.lineSoft)),
      ),
      padding: const EdgeInsets.fromLTRB(34, 4, 14, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          LayoutBuilder(
            builder: (context, c) {
              // Muchos campos: la matriz hace scroll horizontal.
              final minW = 64.0 + 96 + fields.length * 120;
              if (minW <= c.maxWidth) return table;
              return SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: SizedBox(width: minW, child: table),
              );
            },
          ),
          if (indexes.length > _LiveTagsTableState._matrixRows) ...[
            const SizedBox(height: 10),
            Wrap(
              spacing: 12,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                AppButton(
                  label: limit == null
                      ? 'Mostrar menos'
                      : 'Mostrar los ${indexes.length}',
                  size: AppButtonSize.sm,
                  variant: AppButtonVariant.outline,
                  onPressed: onToggleAll,
                ),
                Text(
                  'Mostrando ${shown.length} de ${indexes.length}',
                  style: AppText.sans(size: 12, color: AppColors.inkMuted),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

/// Celular: arriba los campos a grabar (botones), debajo una tarjeta por
/// elemento con sus campos en 3 columnas.
class _ArrayCards extends StatelessWidget {
  const _ArrayCards({
    required this.array,
    required this.limit,
    required this.stale,
    required this.sel,
    required this.onToggleAll,
  });

  final TagArray array;
  final int? limit;
  final bool stale;
  final _Sel sel;
  final VoidCallback onToggleAll;

  @override
  Widget build(BuildContext context) {
    final indexes = array.elements.keys.toList();
    final shown = limit == null ? indexes : indexes.take(limit!).toList();
    return Container(
      decoration: const BoxDecoration(
        border: Border(top: BorderSide(color: AppColors.lineSoft)),
      ),
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            sel.active
                ? 'Campos que se graban en los ${array.length} elementos'
                : 'Campos a grabar en los ${array.length} elementos',
            style: AppText.sans(size: 12, color: AppColors.inkMuted),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final f in array.fields)
                _FieldChip(
                  key: ValueKey('rec-col|${array.name}|$f'),
                  label: f,
                  state: sel.stateOf(array.column(f)),
                  recording: sel.active,
                  onTap: sel.toggleAll(array.column(f)),
                ),
            ],
          ),
          const SizedBox(height: 12),
          for (final i in shown) ...[
            _ElementCard(
              index: i,
              fields: array.fields,
              values: array.elements[i]!,
              lastAt: array.lastAt(i),
              stale: stale,
            ),
            const SizedBox(height: 8),
          ],
          if (indexes.length > _LiveTagsTableState._cardRows)
            AppButton(
              label: limit == null
                  ? 'Ver menos'
                  : 'Ver los ${indexes.length} elementos',
              variant: AppButtonVariant.outline,
              expand: true,
              height: 44,
              onPressed: onToggleAll,
            ),
        ],
      ),
    );
  }
}

/// Botón de campo en celular: "✓ Value" marcado, "Value" sin marcar.
class _FieldChip extends StatelessWidget {
  const _FieldChip({
    super.key,
    required this.label,
    required this.state,
    required this.recording,
    required this.onTap,
  });

  final String label;
  final bool? state;
  final bool recording;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final on = state != false;
    final accent = recording ? AppColors.stop : AppColors.primary;
    return Semantics(
      button: true,
      checked: state == true,
      mixed: state == null,
      label: 'Grabar $label',
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Container(
          height: 36,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: on ? accent : AppColors.white,
            borderRadius: BorderRadius.circular(999),
            border: Border.all(color: on ? accent : AppColors.line),
          ),
          child: Text(
            on ? (state == true ? '✓ $label' : '– $label') : label,
            style: AppText.sans(
              size: 12.5,
              weight: on ? FontWeight.w600 : FontWeight.w500,
              color: on ? Colors.white : AppColors.inkMuted,
            ),
          ),
        ),
      ),
    );
  }
}

class _ElementCard extends StatelessWidget {
  const _ElementCard({
    required this.index,
    required this.fields,
    required this.values,
    required this.lastAt,
    required this.stale,
  });

  final int index;
  final List<String> fields;
  final Map<String, LiveTag> values;
  final DateTime? lastAt;
  final bool stale;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        border: Border.all(color: AppColors.line),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Text(
                '[$index]',
                style: AppText.mono(size: 12.5, weight: FontWeight.w600),
              ),
              const Spacer(),
              Text(
                _timeAt(lastAt, stale: stale),
                style: AppText.mono(size: 11, color: AppColors.inkMuted),
              ),
            ],
          ),
          const SizedBox(height: 8),
          LayoutBuilder(
            builder: (context, c) {
              const gap = 10.0;
              final w = (c.maxWidth - gap * 2) / 3;
              return Wrap(
                spacing: gap,
                runSpacing: 8,
                children: [
                  for (final f in fields)
                    SizedBox(
                      // Los textos (p. ej. el de una alarma) van a todo el
                      // ancho para que se lean completos.
                      width: values[f] != null &&
                              tagKindOf(values[f]!) == TagKind.text
                          ? c.maxWidth
                          : w,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            f.toUpperCase(),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: AppText.overline(size: 10),
                          ),
                          const SizedBox(height: 2),
                          values[f] == null
                              ? Text(
                                  '—',
                                  style: AppText.mono(
                                    size: 13,
                                    color: AppColors.inkFaint,
                                  ),
                                )
                              : _Value(
                                  values[f]!,
                                  size: 13.5,
                                  stale: stale,
                                  alignEnd: false,
                                  maxLines: 2,
                                ),
                        ],
                      ),
                    ),
                ],
              );
            },
          ),
        ],
      ),
    );
  }
}

class _Empty extends StatelessWidget {
  const _Empty({required this.plc});

  final PlcInfo plc;

  @override
  Widget build(BuildContext context) {
    final s7 = plc.transport == PlcTransport.s7comm;
    final enip = plc.transport == PlcTransport.ethernetip;
    final (icon, title, sub) = switch (plc.status) {
      PlcStatus.connected => (
        LucideIcons.listX,
        'El PLC está conectado pero no hay variables',
        enip
            ? 'Revise la lista de variables del bloque (Editar).'
            : s7
            ? 'Revise la lista s7_tags (Editar) y que el DB no tenga acceso optimizado.'
            : 'Revise que los DB tengan "Accesible desde HMI/OPC UA" marcado en TIA.',
      ),
      PlcStatus.connecting => (
        LucideIcons.loaderCircle,
        'Esperando datos del PLC…',
        s7 || enip
            ? 'Al conectar se leen las variables de la lista.'
            : 'Al conectar, el servidor descubre solo los DB y sus variables.',
      ),
      _ => (
        LucideIcons.unplug,
        'Sin datos: el PLC no está conectado',
        'Use "Reconectar" o revise la IP y la red.',
      ),
    };
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 28, horizontal: 16),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Column(
        children: [
          Icon(icon, size: 22, color: AppColors.inkFaint),
          const SizedBox(height: 8),
          Text(
            title,
            textAlign: TextAlign.center,
            style: AppText.sans(size: 13.5, weight: FontWeight.w600),
          ),
          const SizedBox(height: 4),
          Text(
            sub,
            textAlign: TextAlign.center,
            style: AppText.sans(size: 12.5, color: AppColors.inkMuted),
          ),
        ],
      ),
    );
  }
}

class _Message extends StatelessWidget {
  const _Message(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 24),
    child: Text(
      text,
      textAlign: TextAlign.center,
      style: AppText.sans(size: 13, color: AppColors.inkMuted),
    ),
  );
}

class _Tappable extends StatelessWidget {
  const _Tappable({required this.child, this.onTap});

  final Widget child;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => onTap == null
      ? child
      : Semantics(
          button: true,
          child: MouseRegion(
            cursor: SystemMouseCursors.click,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: onTap,
              child: child,
            ),
          ),
        );
}

class _Value extends StatelessWidget {
  const _Value(
    this.tag, {
    this.size = 13,
    this.stale = false,
    this.alignEnd = true,
    this.maxLines = 1,
  });

  final LiveTag tag;
  final double size;

  /// true = último valor conocido (PLC sin conexión): se muestra en gris.
  final bool stale;

  /// false = alineado a la izquierda (tarjetas del celular).
  final bool alignEnd;

  /// Textos largos (STRING) en las tarjetas: hasta 2 líneas.
  final int maxLines;

  @override
  Widget build(BuildContext context) {
    final v = tag.value;
    if (v is bool) {
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 1),
        decoration: BoxDecoration(
          color: v && !stale ? AppColors.runSoft : AppColors.offlineSoft,
          borderRadius: BorderRadius.circular(999),
        ),
        child: Text(
          v ? 'ON' : 'OFF',
          style: AppText.mono(
            size: size - 1.5,
            weight: FontWeight.w600,
            color: stale
                ? AppColors.inkMuted
                : (v ? AppColors.runStrong : AppColors.offlineStrong),
          ),
        ),
      );
    }
    return Text(
      formatTagValue(v, type: tag.type),
      maxLines: maxLines,
      overflow: TextOverflow.ellipsis,
      textAlign: alignEnd ? TextAlign.right : TextAlign.left,
      style: AppText.mono(
        size: size,
        weight: FontWeight.w600,
        color: v == null
            ? AppColors.inkFaint
            : (stale ? AppColors.inkMuted : AppColors.ink),
      ),
    );
  }
}

/// Hora de la lectura. En vivo solo la hora (como antes); si es un último
/// valor (PLC sin conexión) se agrega la fecha cuando no es de hoy.
String _time(LiveTag t, {bool stale = false}) => t.timestamp == null
    ? '—'
    : (stale ? formatTagTime(t.timestamp!) : formatClock(t.timestamp!));

/// Aviso arriba de la tabla cuando el PLC no está conectado.
class _StaleBanner extends StatelessWidget {
  const _StaleBanner({required this.status, required this.lastAt});

  final PlcStatus status;
  final DateTime? lastAt;

  @override
  Widget build(BuildContext context) {
    final what = status == PlcStatus.connecting
        ? 'Reconectando'
        : 'PLC desconectado';
    final when = lastAt == null ? '' : ' (${formatTagTime(lastAt!)})';
    return Semantics(
      liveRegion: true,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: AppColors.offlineSoft,
          borderRadius: BorderRadius.circular(6),
          border: Border.all(color: AppColors.line),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Padding(
              padding: EdgeInsets.only(top: 1),
              child: Icon(
                LucideIcons.history,
                size: 16,
                color: AppColors.offlineStrong,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '$what · mostrando últimos valores$when',
                    style: AppText.sans(
                      size: 12.5,
                      weight: FontWeight.w600,
                      color: AppColors.offlineStrong,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    'Se actualizan solos cuando vuelva la conexión.',
                    style: AppText.sans(size: 12, color: AppColors.inkMuted),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

