import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import '../../../../core/responsive/breakpoints.dart';
import '../../../../core/state/plc_controller.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_text.dart';
import '../../../../core/utils/format.dart';
import '../../../../core/utils/time.dart';
import '../../../../data/models/plc.dart';
import '../../../../data/models/plc_api_models.dart';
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

/// Tags de un PLC con su valor en vivo, agrupados por Data Block y, dentro,
/// por estructura ("Data.Real32[0]"), con grupos plegables.
/// Ancho: tabla de 4 columnas. Angosto (celular): filas de 2 líneas.
class LiveTagsTable extends StatefulWidget {
  const LiveTagsTable({super.key, required this.plc});

  final PlcInfo plc;

  @override
  State<LiveTagsTable> createState() => _LiveTagsTableState();
}

class _Section {
  _Section(this.name);
  final String name;
  final List<LiveTag> tags = [];
}

class _Block {
  _Block(this.name);
  final String name;
  final Map<String, _Section> sections = {};
  int get count => sections.values.fold(0, (n, s) => n + s.tags.length);
}

class _LiveTagsTableState extends State<LiveTagsTable> {
  /// Con muchos tags, las estructuras arrancan plegadas.
  static const _expandUpTo = 60;
  String _query = '';

  /// Grupos que el usuario abrió/cerró a mano: clave -> abierto.
  final Map<String, bool> _open = {};

  bool _isOpen(String key, {required bool byDefault}) =>
      _open[key] ?? byDefault;

  void _toggle(String key, bool current) =>
      setState(() => _open[key] = !current);

  @override
  Widget build(BuildContext context) {
    final ctrl = PlcScope.of(context);
    final all = ctrl.tagsOf(widget.plc.id);
    final q = _query.trim().toLowerCase();
    final searching = q.isNotEmpty;
    final visible = !searching
        ? all
        : all
              .where(
                (t) =>
                    t.name.toLowerCase().contains(q) ||
                    (t.type ?? '').toLowerCase().contains(q),
              )
              .toList();

    // DB -> estructura -> tags (en el orden en que los manda la API).
    final blocks = <String, _Block>{};
    for (final t in visible) {
      blocks
          .putIfAbsent(t.group, () => _Block(t.group))
          .sections
          .putIfAbsent(t.section, () => _Section(t.section))
          .tags
          .add(t);
    }
    final blockList = blocks.values.toList()
      ..sort((a, b) => a.name.compareTo(b.name));
    final collapseSections = !searching && all.length > _expandUpTo;

    // PLC sin conexión pero con datos: se muestran los últimos valores.
    final stale = widget.plc.status != PlcStatus.connected && all.isNotEmpty;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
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
            if (collapseSections)
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextLink(
                    label: 'Abrir todo',
                    size: 12.5,
                    onTap: () => setState(() {
                      for (final b in blockList) {
                        _open['db|${b.name}'] = true;
                        for (final s in b.sections.keys) {
                          _open['sec|${b.name}|$s'] = true;
                        }
                      }
                    }),
                  ),
                  const SizedBox(width: 12),
                  TextLink(
                    label: 'Cerrar todo',
                    size: 12.5,
                    onTap: () => setState(() {
                      for (final b in blockList) {
                        for (final s in b.sections.keys) {
                          _open['sec|${b.name}|$s'] = false;
                        }
                      }
                    }),
                  ),
                ],
              ),
            if (all.isNotEmpty)
              SizedBox(
                width: context.isSm ? 240 : 220,
                child: TextInputField(
                  hint: 'Buscar variable o tipo…',
                  prefixIcon: LucideIcons.search,
                  height: 36,
                  fontSize: 13,
                  onChanged: (v) => setState(() => _query = v),
                ),
              ),
          ],
        ),
        const SizedBox(height: 12),
        if (stale) ...[
          _StaleBanner(
            status: widget.plc.status,
            lastAt: ctrl.lastValueOf(widget.plc.id),
          ),
          const SizedBox(height: 12),
        ],
        if (all.isEmpty)
          _Empty(plc: widget.plc)
        else if (visible.isEmpty)
          const _Message('Ninguna variable coincide con la búsqueda.')
        else
          LayoutBuilder(
            builder: (context, c) {
              final wide = c.maxWidth >= 560;
              final rows = <Widget>[if (wide) const _HeaderRow()];
              for (final b in blockList) {
                final dbKey = 'db|${b.name}';
                final dbOpen = searching || _isOpen(dbKey, byDefault: true);
                rows.add(
                  _GroupRow(
                    name: b.name,
                    count: b.count,
                    open: dbOpen,
                    onTap: searching ? null : () => _toggle(dbKey, dbOpen),
                  ),
                );
                if (!dbOpen) continue;
                // Primero los tags sueltos del DB, luego las estructuras.
                final sections = b.sections.values.toList()
                  ..sort((x, y) {
                    if (x.name.isEmpty) return -1;
                    if (y.name.isEmpty) return 1;
                    return 0;
                  });
                for (final s in sections) {
                  var secOpen = true;
                  if (s.name.isNotEmpty) {
                    final key = 'sec|${b.name}|${s.name}';
                    secOpen =
                        searching || _isOpen(key, byDefault: !collapseSections);
                    final open = secOpen;
                    rows.add(
                      _SectionRow(
                        name: s.name,
                        count: s.tags.length,
                        open: open,
                        onTap: searching ? null : () => _toggle(key, open),
                      ),
                    );
                  }
                  if (!secOpen) continue;
                  for (final t in s.tags) {
                    rows.add(
                      wide
                          ? _WideRow(tag: t, stale: stale)
                          : _NarrowRow(tag: t, stale: stale),
                    );
                  }
                }
              }
              return Container(
                clipBehavior: Clip.antiAlias,
                decoration: BoxDecoration(
                  border: Border.all(color: AppColors.line),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: rows,
                ),
              );
            },
          ),
      ],
    );
  }
}

class _Empty extends StatelessWidget {
  const _Empty({required this.plc});

  final PlcInfo plc;

  @override
  Widget build(BuildContext context) {
    final s7 = plc.transport == PlcTransport.s7comm;
    final (icon, title, sub) = switch (plc.status) {
      PlcStatus.connected => (
        LucideIcons.listX,
        'El PLC está conectado pero no hay variables',
        s7
            ? 'Revise la lista s7_tags (Editar) y que el DB no tenga acceso optimizado.'
            : 'Revise que los DB tengan "Accesible desde HMI/OPC UA" marcado en TIA.',
      ),
      PlcStatus.connecting => (
        LucideIcons.loaderCircle,
        'Esperando datos del PLC…',
        s7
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
          Expanded(flex: 5, child: h('Variable')),
          Expanded(flex: 2, child: h('Tipo')),
          Expanded(flex: 3, child: h('Valor', align: TextAlign.right)),
          Expanded(flex: 2, child: h('Actualizado', align: TextAlign.right)),
        ],
      ),
    );
  }
}

class _GroupRow extends StatelessWidget {
  const _GroupRow({
    required this.name,
    required this.count,
    required this.open,
    this.onTap,
  });

  final String name;
  final int count;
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
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      child: Row(
        children: [
          Icon(
            open ? LucideIcons.chevronDown : LucideIcons.chevronRight,
            size: 14,
            color: AppColors.primary,
          ),
          const SizedBox(width: 4),
          const Icon(LucideIcons.database, size: 13, color: AppColors.primary),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AppText.mono(
                size: 12.5,
                weight: FontWeight.w600,
                color: AppColors.primaryStrong,
              ),
            ),
          ),
          Text(
            '$count',
            style: AppText.mono(size: 12, color: AppColors.primaryStrong),
          ),
        ],
      ),
    ),
  );
}

class _SectionRow extends StatelessWidget {
  const _SectionRow({
    required this.name,
    required this.count,
    required this.open,
    this.onTap,
  });

  final String name;
  final int count;
  final bool open;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => _Tappable(
    onTap: onTap,
    child: Container(
      decoration: const BoxDecoration(
        color: AppColors.surface,
        border: Border(top: BorderSide(color: AppColors.lineSoft)),
      ),
      padding: const EdgeInsets.fromLTRB(26, 7, 12, 7),
      child: Row(
        children: [
          Icon(
            open ? LucideIcons.chevronDown : LucideIcons.chevronRight,
            size: 13,
            color: AppColors.inkMuted,
          ),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AppText.mono(
                size: 12.5,
                weight: FontWeight.w600,
                color: AppColors.inkMuted,
              ),
            ),
          ),
          Text(
            '$count',
            style: AppText.mono(size: 12, color: AppColors.inkMuted),
          ),
        ],
      ),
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
  const _Value(this.tag, {this.size = 13, this.stale = false});

  final LiveTag tag;
  final double size;

  /// true = último valor conocido (PLC sin conexión): se muestra en gris.
  final bool stale;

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
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      textAlign: TextAlign.right,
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

class _WideRow extends StatelessWidget {
  const _WideRow({required this.tag, this.stale = false});

  final LiveTag tag;
  final bool stale;

  @override
  Widget build(BuildContext context) => Container(
    decoration: const BoxDecoration(
      border: Border(top: BorderSide(color: AppColors.lineSoft)),
    ),
    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
    child: Row(
      children: [
        Expanded(
          flex: 5,
          child: Padding(
            // sangría: tag suelto del DB o dentro de una estructura
            padding: EdgeInsets.only(left: tag.section.isEmpty ? 16 : 32),
            child: Text(
              tag.leafName,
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
        Expanded(
          flex: 2,
          child: Text(
            _time(tag, stale: stale),
            textAlign: TextAlign.right,
            style: AppText.mono(size: 12, color: AppColors.inkMuted),
          ),
        ),
      ],
    ),
  );
}

class _NarrowRow extends StatelessWidget {
  const _NarrowRow({required this.tag, this.stale = false});

  final LiveTag tag;
  final bool stale;

  @override
  Widget build(BuildContext context) => Container(
    decoration: const BoxDecoration(
      border: Border(top: BorderSide(color: AppColors.lineSoft)),
    ),
    padding: EdgeInsets.fromLTRB(tag.section.isEmpty ? 16 : 28, 9, 12, 9),
    child: Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                tag.leafName,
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
            Text(
              _time(tag, stale: stale),
              style: AppText.mono(size: 11, color: AppColors.inkFaint),
            ),
          ],
        ),
      ],
    ),
  );
}
