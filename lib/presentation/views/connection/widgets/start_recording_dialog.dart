import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import '../../../../core/responsive/breakpoints.dart';
import '../../../../core/state/plc_controller.dart';
import '../../../../core/state/recording_controller.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_text.dart';
import '../../../../core/utils/format.dart';
import '../../../../data/api/api_exception.dart';
import '../../../../data/models/plc.dart';
import '../../../../data/models/plc_api_models.dart';
import '../../../widgets/select_field.dart';
import '../../../widgets/app_button.dart';
import '../../../widgets/app_toast.dart';
import '../../../widgets/field_label.dart';
import '../../../widgets/text_link.dart';
import '../logic/tag_groups.dart';
import 'add_plc_sheet.dart';

/// "Iniciar grabado": resumen, muestreo, nombre opcional y QUÉ se va a
/// grabar de cada PLC (se puede quitar por grupo). Ventana centrada en web
/// y en celular; se cierra con la X o tocando fuera.
Future<void> showStartRecordingDialog(BuildContext context) {
  final phone = !context.isSm;
  return showDialog<void>(
    context: context,
    builder: (dialogContext) => Dialog(
      backgroundColor: AppColors.white,
      surfaceTintColor: Colors.transparent,
      insetPadding: phone
          ? const EdgeInsets.symmetric(horizontal: 14, vertical: 20)
          : const EdgeInsets.all(24),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      clipBehavior: Clip.antiAlias,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: 620,
          maxHeight:
              MediaQuery.sizeOf(dialogContext).height * (phone ? 0.88 : 0.92),
        ),
        child: const _StartRecordingForm(),
      ),
    ),
  );
}

class _StartRecordingForm extends StatefulWidget {
  const _StartRecordingForm();

  @override
  State<_StartRecordingForm> createState() => _StartRecordingFormState();
}

class _StartRecordingFormState extends State<_StartRecordingForm> {
  /// Turnos activos (Base de datos → Turnos); null = cargando.
  List<ShiftInfo>? _shifts;
  String? _shiftsError;
  int? _shiftId;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _loadShifts());
  }

  Future<void> _loadShifts() async {
    final rec = RecordingScope.read(context);
    try {
      final all = await PlcScope.read(context).api.shifts();
      final active = all.where((s) => s.active).toList()
        ..sort((a, b) => a.label.compareTo(b.label));
      if (!mounted) return;
      setState(() {
        _shifts = active;
        _shiftsError = null;
        _shiftId = active.any((s) => s.id == rec.chosenShiftId)
            ? rec.chosenShiftId
            : (active.isEmpty ? null : active.first.id);
      });
    } on ApiException catch (e) {
      if (mounted) {
        setState(() {
          _shifts = const [];
          _shiftsError = e.message;
        });
      }
    }
  }

  ShiftInfo? get _shift =>
      _shifts?.where((s) => s.id == _shiftId).firstOrNull;

  Future<void> _start(RecordingController rec) async {
    final shift = _shift;
    if (shift == null) return;
    try {
      await rec.start(shiftId: shift.id, shiftName: shift.label);
    } on ApiException catch (e) {
      if (mounted) {
        AppToast.error(context, 'No se pudo iniciar', description: e.message);
      }
      return;
    }
    if (!mounted) return;
    Navigator.of(context).pop();
    AppToast.successGlobal(
      'Grabado iniciado',
      description:
          '${shift.label} · ${formatNumber(rec.total)} variables · ${rec.interval.label.toLowerCase()}',
    );
  }

  /// Desplegable de turnos (o el aviso de que no hay ninguno).
  Widget _shiftField() {
    final shifts = _shifts;
    if (shifts == null) {
      return Text(
        'Cargando turnos…',
        style: AppText.sans(size: 13, color: AppColors.inkMuted),
      );
    }
    if (shifts.isEmpty) {
      return Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: AppColors.pauseSoft,
          borderRadius: BorderRadius.circular(8),
        ),
        child: Text(
          _shiftsError != null
              ? 'No se pudieron leer los turnos: $_shiftsError'
              : 'No hay turnos activos. Cree uno en Base de datos → Turnos (p. ej. Turno 1, 06:00 – 14:00).',
          style: AppText.sans(size: 12.5, color: AppColors.pauseStrong),
        ),
      );
    }
    return SelectField<int>(
      key: const ValueKey('rec-shift'),
      label: 'Turno',
      value: _shiftId ?? shifts.first.id,
      options: {for (final s in shifts) s.id: '${s.label} · ${s.hours}'},
      onChanged: (v) => setState(() => _shiftId = v),
    );
  }

  @override
  Widget build(BuildContext context) {
    final rec = RecordingScope.of(context);
    final plcs = PlcScope.of(context);
    final pad = context.isSm ? 24.0 : 16.0;
    final n = rec.total;
    final perHour = rec.perHour;

    final header = Padding(
      padding: EdgeInsets.fromLTRB(pad, 18, 12, 14),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Iniciar grabado',
                  style: AppText.sans(size: 19, weight: FontWeight.w700),
                ),
                const SizedBox(height: 2),
                Text(
                  'Revise qué se va a guardar antes de empezar',
                  style: AppText.sans(size: 12.5, color: AppColors.inkMuted),
                ),
              ],
            ),
          ),
          IconButton(
            tooltip: 'Cerrar',
            onPressed: () => Navigator.of(context).pop(),
            icon: const Icon(LucideIcons.x, size: 20, color: AppColors.ink),
          ),
        ],
      ),
    );

    final tiles = Row(
      children: [
        _Tile(label: 'Variables', value: formatNumber(n)),
        const SizedBox(width: 10),
        _Tile(label: 'PLC', value: '${rec.plcCount}'),
        const SizedBox(width: 10),
        _Tile(
          label: context.isSm ? 'Registros / hora' : 'Reg. / hora',
          value: perHour == null ? 'Según cambios' : '≈ ${formatNumber(perHour)}',
          small: perHour == null,
        ),
      ],
    );

    final sampling = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const FieldLabel('Muestreo'),
        Container(
          padding: const EdgeInsets.all(4),
          decoration: BoxDecoration(
            color: AppColors.surface,
            border: Border.all(color: AppColors.line),
            borderRadius: BorderRadius.circular(8),
          ),
          // Una fila compacta con los 5 del mismo ancho; en celular
          // "Solo cambios" baja a su propia fila.
          child: LayoutBuilder(
            builder: (context, c) {
              Widget seg(RecordInterval i) => _Segment(
                label: i.short,
                active: rec.interval == i,
                onTap: () => rec.setInterval(i),
              );
              const timed = [
                RecordInterval.s1,
                RecordInterval.s5,
                RecordInterval.s10,
                RecordInterval.m1,
              ];
              final row = Row(
                children: [
                  for (var k = 0; k < timed.length; k++) ...[
                    if (k > 0) const SizedBox(width: 4),
                    Expanded(child: seg(timed[k])),
                  ],
                  if (c.maxWidth >= 420) ...[
                    const SizedBox(width: 4),
                    Expanded(flex: 2, child: seg(RecordInterval.changes)),
                  ],
                ],
              );
              if (c.maxWidth >= 420) return row;
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  row,
                  const SizedBox(height: 4),
                  seg(RecordInterval.changes),
                ],
              );
            },
          ),
        ),
        const SizedBox(height: 6),
        Text(
          rec.interval.seconds == null
              ? 'Se guarda una variable solo cuando cambia su valor.'
              : 'Cada ${rec.interval.short} se guarda el valor de las ${formatNumber(n)} variables, aunque no cambien.',
          style: AppText.sans(size: 12, color: AppColors.inkMuted),
        ),
      ],
    );

    final what = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.baseline,
          textBaseline: TextBaseline.alphabetic,
          children: [
            const Expanded(child: FieldLabel('Qué se va a grabar', bottom: 0)),
            TextLink(
              label: 'Cambiar selección',
              size: 12.5,
              onTap: () => Navigator.of(context).pop(),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Container(
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
            border: Border.all(color: AppColors.line),
            borderRadius: BorderRadius.circular(8),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final p in plcs.plcs) ..._plcRows(p, plcs, rec),
            ],
          ),
        ),
      ],
    );

    final body = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!rec.dbReady) ...[
          _DbWarning(message: rec.db!.problem),
          const SizedBox(height: 14),
        ],
        tiles,
        const SizedBox(height: 18),
        sampling,
        const SizedBox(height: 18),
        _shiftField(),
        const SizedBox(height: 18),
        what,
      ],
    );

    final footer = Padding(
      padding: EdgeInsets.fromLTRB(pad, 12, pad, 16),
      child: Wrap(
        alignment: WrapAlignment.end,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 10,
        runSpacing: 10,
        children: [
          if (context.isSm)
            Text(
              'Se guarda hasta que pulse Detener.',
              style: AppText.sans(size: 12, color: AppColors.inkMuted),
            ),
          AppButton(
            label: 'Cancelar',
            variant: AppButtonVariant.outline,
            height: 44,
            onPressed: () => Navigator.of(context).pop(),
          ),
          AppButton(
            key: const ValueKey('rec-confirm'),
            label: rec.busy ? 'Iniciando…' : 'Iniciar grabado',
            icon: const Icon(LucideIcons.circle, size: 12),
            height: 44,
            onPressed: n == 0 || rec.busy || !rec.dbReady || _shift == null
                ? null
                : () => _start(rec),
          ),
        ],
      ),
    );

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        header,
        Container(height: 1, color: AppColors.line),
        Flexible(
          child: SingleChildScrollView(
            padding: EdgeInsets.fromLTRB(pad, 18, pad, 18),
            child: body,
          ),
        ),
        Container(height: 1, color: AppColors.line),
        footer,
      ],
    );
  }

  /// Cabecera del PLC + un renglón por grupo marcado (sueltas, estructuras,
  /// arrays con sus campos).
  List<Widget> _plcRows(
    PlcInfo p,
    PlcController plcs,
    RecordingController rec,
  ) {
    final sel = rec.selectedOf(p.id);
    final dot = Container(
      width: 8,
      height: 8,
      decoration: BoxDecoration(
        color: p.status == PlcStatus.connected
            ? AppColors.run
            : AppColors.pause,
        shape: BoxShape.circle,
      ),
    );
    if (sel.isEmpty) {
      return [
        Container(
          color: AppColors.surface,
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          child: Row(
            children: [
              dot,
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  '${p.displayName} · sin variables marcadas, no se graba',
                  style: AppText.sans(size: 12.5, color: AppColors.inkMuted),
                ),
              ),
            ],
          ),
        ),
      ];
    }
    final tags = plcs.tagsOf(p.id).where((t) => sel.contains(t.name)).toList();
    final rows = <Widget>[
      Container(
        color: AppColors.primarySoft,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        child: Row(
          children: [
            dot,
            const SizedBox(width: 10),
            Flexible(
              child: Text(
                p.displayName,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppText.sans(size: 13.5, weight: FontWeight.w600),
              ),
            ),
            if (p.model != null && context.isSm) ...[
              const SizedBox(width: 8),
              Text(
                p.model!,
                style: AppText.mono(size: 12, color: AppColors.inkMuted),
              ),
            ],
            const Spacer(),
            Text(
              formatNumber(sel.length),
              style: AppText.mono(
                size: 12,
                weight: FontWeight.w600,
                color: AppColors.primaryStrong,
              ),
            ),
          ],
        ),
      ),
      if (p.status != PlcStatus.connected)
        _Note('${p.status.label}: se grabará cuando vuelva la conexión.'),
    ];
    void remove(Iterable<LiveTag> ts) =>
        rec.setMany(p.id, ts.map((t) => t.name), false);
    for (final b in groupTags(tags)) {
      for (final s in b.sections) {
        rows.add(
          _GroupLine(
            name: s.name.isEmpty
                ? _short(s.tags.map((t) => t.leafName))
                : s.name,
            detail: s.name.isEmpty
                ? 'sueltas'
                : _short(s.tags.map((t) => t.leafName)),
            count: s.tags.length,
            onRemove: () => remove(s.tags),
          ),
        );
      }
      for (final a in b.arrays) {
        rows.add(
          _GroupLine(
            name: a.name,
            detail: '${a.fields.join(', ')} · [${a.first}..${a.last}]',
            count: a.count,
            onRemove: () => remove(a.elements.values.expand((e) => e.values)),
          ),
        );
      }
    }
    // Marcadas que el PLC no informa ahora (p. ej. sin conexión y sin caché).
    final missing = sel.length - tags.length;
    if (missing > 0) {
      rows.add(_Note('$missing variables sin datos ahora mismo'));
    }
    return rows;
  }

  static String _short(Iterable<String> names) {
    final list = names.toList();
    if (list.length <= 3) return list.join(', ');
    return '${list.take(3).join(', ')} y ${list.length - 3} más';
  }
}

class _Tile extends StatelessWidget {
  const _Tile({required this.label, required this.value, this.small = false});

  final String label;
  final String value;
  final bool small;

  @override
  Widget build(BuildContext context) => Expanded(
    child: Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label.toUpperCase(),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: AppText.overline(size: 10.5),
          ),
          const SizedBox(height: 4),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              value,
              style: AppText.mono(
                size: small ? 15 : (context.isSm ? 22 : 18),
                weight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    ),
  );
}

class _Segment extends StatelessWidget {
  const _Segment({
    required this.label,
    required this.active,
    required this.onTap,
  });

  final String label;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    selected: active,
    child: MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          height: 38,
          padding: const EdgeInsets.symmetric(horizontal: 14),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: active
                ? AppColors.primary
                : AppColors.primary.withValues(alpha: 0),
            borderRadius: BorderRadius.circular(6),
          ),
          child: Text(
            label,
            style: AppText.sans(
              size: 13,
              weight: FontWeight.w600,
              color: active ? Colors.white : AppColors.inkMuted,
            ),
          ),
        ),
      ),
    ),
  );
}

class _GroupLine extends StatelessWidget {
  const _GroupLine({
    required this.name,
    required this.detail,
    required this.count,
    required this.onRemove,
  });

  final String name;
  final String detail;
  final int count;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) => Container(
    decoration: const BoxDecoration(
      border: Border(top: BorderSide(color: AppColors.lineSoft)),
    ),
    padding: const EdgeInsets.fromLTRB(14, 6, 6, 6),
    child: Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppText.mono(size: 13, weight: FontWeight.w600),
              ),
              Text(
                detail,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppText.sans(size: 12, color: AppColors.inkMuted),
              ),
            ],
          ),
        ),
        Text(
          formatNumber(count),
          style: AppText.mono(size: 12, color: AppColors.inkMuted),
        ),
        IconButton(
          tooltip: 'Quitar del grabado',
          onPressed: onRemove,
          icon: const Icon(LucideIcons.x, size: 16, color: AppColors.inkMuted),
        ),
      ],
    ),
  );
}

class _Note extends StatelessWidget {
  const _Note(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Container(
    color: AppColors.pauseSoft,
    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
    child: Text(
      text,
      style: AppText.sans(size: 12, color: AppColors.pauseStrong),
    ),
  );
}

/// Aviso arriba del diálogo cuando la base de datos no está conectada.
class _DbWarning extends StatelessWidget {
  const _DbWarning({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(12),
    decoration: BoxDecoration(
      color: AppColors.stopSoft,
      border: Border.all(color: AppColors.stop.withValues(alpha: 0.3)),
      borderRadius: BorderRadius.circular(8),
    ),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Icon(LucideIcons.databaseZap, size: 16, color: AppColors.stop),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            'No se puede grabar: $message',
            style: AppText.sans(size: 12.5, color: AppColors.stopStrong),
          ),
        ),
      ],
    ),
  );
}
