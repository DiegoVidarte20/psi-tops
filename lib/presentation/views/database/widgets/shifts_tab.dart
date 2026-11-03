import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import '../../../../core/config/api_config.dart';
import '../../../../core/responsive/breakpoints.dart';
import '../../../../core/state/plc_controller.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_text.dart';
import '../../../../data/api/api_exception.dart';
import '../../../../data/api/plc_api.dart';
import '../../../../data/models/plc_api_models.dart';
import '../../../widgets/app_button.dart';
import '../../../widgets/app_card.dart';
import '../../../widgets/app_data_table.dart';
import '../../../widgets/app_toast.dart';
import '../../../widgets/field_label.dart';
import '../../../widgets/select_field.dart';
import '../../connection/widgets/add_plc_sheet.dart' show FormInput;
import '../../connection/widgets/plc_detail.dart' show confirmDialog;

/// Pestaña "Turnos": los turnos de la tabla `Turnos` (GET /turnos) con
/// Crear, Editar y Eliminar. Al grabar se elige uno de los activos.
class ShiftsTab extends StatefulWidget {
  const ShiftsTab({super.key});

  @override
  State<ShiftsTab> createState() => _ShiftsTabState();
}

class _ShiftsTabState extends State<ShiftsTab> {
  late final PlcApi _api = PlcScope.read(context).api;
  List<ShiftInfo> _shifts = const [];
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final list = await _api.shifts();
      if (!mounted) return;
      setState(() {
        _shifts = list..sort((a, b) => a.label.compareTo(b.label));
        _error = null;
      });
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _edit([ShiftInfo? s]) async {
    final saved = await showShiftForm(context, api: _api, edit: s);
    if (saved && mounted) await _load();
  }

  Future<void> _delete(ShiftInfo s) async {
    final yes = await confirmDialog(
      context,
      title: 'Eliminar ${s.label}',
      message:
          'Se borra el turno de la base de datos. Si ya tiene lecturas grabadas, puede que el servidor no lo permita.',
      confirm: 'Eliminar',
      danger: true,
    );
    if (!yes || !mounted) return;
    try {
      await _api.deleteShift(s.id);
      if (!mounted) return;
      AppToast.success(context, 'Turno eliminado', description: s.label);
      await _load();
    } on ApiException catch (e) {
      if (!mounted) return;
      if (_hasReadings(e.message)) {
        AppToast.error(
          context,
          '${s.label} tiene lecturas grabadas',
          description:
              'No se puede eliminar porque sus registros están en la base de datos. Márquelo como Inactivo con ✏️ Editar: deja de salir al grabar y sus lecturas se conservan.',
        );
      } else {
        AppToast.error(context, 'No se pudo eliminar', description: e.message);
      }
    }
  }

  /// SQL Server 547 / FK_PlcVR_Turnos: el turno tiene filas en Plc_VR.
  static bool _hasReadings(String msg) {
    final m = msg.toUpperCase();
    return m.contains('547') ||
        m.contains('REFERENCE CONSTRAINT') ||
        m.contains('FK_PLCVR_TURNOS');
  }

  @override
  Widget build(BuildContext context) {
    final cell = AppText.sans(size: 13);
    final bold = cell.copyWith(fontWeight: FontWeight.w600);
    final mono = AppText.mono(size: 13);
    String hm(DateTime? d) => d == null
        ? '--:--'
        : '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';

    final header = Wrap(
      alignment: WrapAlignment.spaceBetween,
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 12,
      runSpacing: 12,
      children: [
        Text(
          'Turnos de producción',
          style: AppText.sans(size: 14, weight: FontWeight.w700),
        ),
        AppButton(
          key: const ValueKey('shift-new'),
          label: 'Crear turno',
          size: AppButtonSize.sm,
          height: 36,
          icon: const Icon(LucideIcons.plus, size: 14),
          onPressed: () => _edit(),
        ),
      ],
    );

    return AppCard(
      clip: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(padding: const EdgeInsets.all(16), child: header),
          AppDataTable(
            minWidth: 560,
            columns: const [
              AppTableColumn('Turno', flex: true),
              AppTableColumn('Inicio'),
              AppTableColumn('Fin'),
              AppTableColumn('Estado'),
              AppTableColumn('', alignRight: true),
            ],
            rows: [
              for (final s in _shifts)
                AppTableRow([
                  Text(s.label, softWrap: false, style: bold),
                  Text(hm(s.start), softWrap: false, style: mono),
                  Text(hm(s.end), softWrap: false, style: mono),
                  s.active
                      ? const TablePill('Activo')
                      : const TablePill(
                          'Inactivo',
                          bg: AppColors.offlineSoft,
                          fg: AppColors.offlineStrong,
                        ),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconButton(
                        key: ValueKey('shift-edit|${s.id}'),
                        tooltip: 'Editar ${s.label}',
                        onPressed: () => _edit(s),
                        icon: const Icon(
                          LucideIcons.pencil,
                          size: 16,
                          color: AppColors.ink,
                        ),
                      ),
                      IconButton(
                        key: ValueKey('shift-del|${s.id}'),
                        tooltip: 'Eliminar ${s.label}',
                        onPressed: () => _delete(s),
                        icon: const Icon(
                          LucideIcons.trash2,
                          size: 16,
                          color: AppColors.stop,
                        ),
                      ),
                    ],
                  ),
                ]),
            ],
            emptyMessage: _error != null
                ? 'No se pudieron leer los turnos: $_error'
                : (_loading
                      ? 'Cargando turnos…'
                      : 'Todavía no hay turnos. Cree el primero con «Crear turno».'),
          ),
        ],
      ),
    );
  }
}

/// Crear / editar un turno: nombre, hora de inicio, hora de fin y estado.
/// Devuelve true si se guardó.
Future<bool> showShiftForm(
  BuildContext context, {
  required PlcApi api,
  ShiftInfo? edit,
}) async {
  final phone = !context.isSm;
  final r = await showDialog<bool>(
    context: context,
    builder: (_) => Dialog(
      backgroundColor: AppColors.white,
      surfaceTintColor: Colors.transparent,
      insetPadding: phone
          ? const EdgeInsets.symmetric(horizontal: 14, vertical: 20)
          : const EdgeInsets.all(24),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 440),
        child: _ShiftForm(api: api, edit: edit),
      ),
    ),
  );
  return r ?? false;
}

class _ShiftForm extends StatefulWidget {
  const _ShiftForm({required this.api, this.edit});

  final PlcApi api;
  final ShiftInfo? edit;

  @override
  State<_ShiftForm> createState() => _ShiftFormState();
}

class _ShiftFormState extends State<_ShiftForm> {
  late final _name = TextEditingController(text: widget.edit?.name ?? '');
  late TimeOfDay _start = _tod(widget.edit?.start, 6);
  late TimeOfDay _end = _tod(widget.edit?.end, 14);
  late bool _active = widget.edit?.active ?? true;
  bool _saving = false;
  String? _error;

  static TimeOfDay _tod(DateTime? d, int fallbackHour) =>
      d == null ? TimeOfDay(hour: fallbackHour, minute: 0) : TimeOfDay.fromDateTime(d);

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  /// La API guarda fecha y hora: hoy con la hora elegida; si el fin es antes
  /// que el inicio (22:00 -> 06:00) el fin es al día siguiente.
  (DateTime, DateTime) _dates() {
    final n = DateTime.now();
    final s = DateTime(n.year, n.month, n.day, _start.hour, _start.minute);
    var e = DateTime(n.year, n.month, n.day, _end.hour, _end.minute);
    if (!e.isAfter(s)) e = e.add(const Duration(days: 1));
    return (s, e);
  }

  Future<void> _save() async {
    final name = _name.text.trim();
    if (name.isEmpty) {
      setState(() => _error = 'Escriba el nombre del turno (p. ej. Turno 1).');
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    final (start, end) = _dates();
    try {
      final e = widget.edit;
      if (e == null) {
        await widget.api.createShift(
          userId: ApiConfig.userId,
          name: name,
          start: start,
          end: end,
          active: _active,
        );
      } else {
        await widget.api.updateShift(
          e.id,
          name: name,
          start: start,
          end: end,
          active: _active,
        );
      }
      if (!mounted) return;
      Navigator.of(context).pop(true);
      AppToast.successGlobal(
        e == null ? 'Turno creado' : 'Turno actualizado',
        description: '$name · ${_fmt(_start)} – ${_fmt(_end)}',
      );
    } on ApiException catch (e) {
      if (mounted) {
        setState(() {
          _saving = false;
          _error = e.message;
        });
      }
    }
  }

  static String _fmt(TimeOfDay t) =>
      '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

  Future<void> _pick(bool start) async {
    final t = await showTimePicker(
      context: context,
      initialTime: start ? _start : _end,
      builder: (c, child) => MediaQuery(
        data: MediaQuery.of(c).copyWith(alwaysUse24HourFormat: true),
        child: child!,
      ),
    );
    if (t != null) setState(() => start ? _start = t : _end = t);
  }

  @override
  Widget build(BuildContext context) {
    final edit = widget.edit;
    Widget timeField(String label, TimeOfDay v, bool start) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        FieldLabel(label),
        MouseRegion(
          cursor: SystemMouseCursors.click,
          child: GestureDetector(
            key: ValueKey(start ? 'shift-start' : 'shift-end'),
            onTap: () => _pick(start),
            child: Container(
              height: 40,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              decoration: BoxDecoration(
                border: Border.all(color: AppColors.lineStrong),
                borderRadius: BorderRadius.circular(6),
              ),
              child: Row(
                children: [
                  Expanded(child: Text(_fmt(v), style: AppText.mono(size: 14))),
                  const Icon(
                    LucideIcons.clock,
                    size: 16,
                    color: AppColors.inkMuted,
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );

    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 18, 20, 18),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  edit == null ? 'Crear turno' : 'Editar ${edit.label}',
                  style: AppText.sans(size: 18, weight: FontWeight.w700),
                ),
              ),
              IconButton(
                tooltip: 'Cerrar',
                onPressed: () => Navigator.of(context).pop(false),
                icon: const Icon(LucideIcons.x, size: 20),
              ),
            ],
          ),
          const SizedBox(height: 12),
          FormInput(
            label: 'Nombre del turno',
            controller: _name,
            hint: 'Ej. Turno 1',
            error: _error != null && _name.text.trim().isEmpty,
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(child: timeField('Inicio', _start, true)),
              const SizedBox(width: 12),
              Expanded(child: timeField('Fin', _end, false)),
            ],
          ),
          const SizedBox(height: 14),
          SelectField<bool>(
            label: 'Estado',
            value: _active,
            options: const {
              true: 'Activo (se puede elegir al grabar)',
              false: 'Inactivo',
            },
            onChanged: (v) => setState(() => _active = v),
          ),
          if (_error != null) ...[
            const SizedBox(height: 12),
            Text(
              _error!,
              style: AppText.sans(size: 12.5, color: AppColors.stop),
            ),
          ],
          const SizedBox(height: 18),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              AppButton(
                label: 'Cancelar',
                variant: AppButtonVariant.outline,
                onPressed: () => Navigator.of(context).pop(false),
              ),
              const SizedBox(width: 10),
              AppButton(
                key: const ValueKey('shift-save'),
                label: _saving
                    ? 'Guardando…'
                    : (edit == null ? 'Crear turno' : 'Guardar'),
                onPressed: _saving ? null : _save,
              ),
            ],
          ),
        ],
      ),
    );
  }
}
