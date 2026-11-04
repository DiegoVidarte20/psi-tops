import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import '../../../../core/responsive/breakpoints.dart';
import '../../../../core/state/plc_controller.dart';
import '../../../../core/state/recording_controller.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_text.dart';
import '../../../../core/utils/format.dart';
import '../../../../data/api/api_exception.dart';
import '../../../../data/api/plc_api.dart';
import '../../../../data/models/plc_api_models.dart';
import '../../../widgets/app_button.dart';
import '../../../widgets/app_card.dart';
import '../../../widgets/app_data_table.dart';
import '../../../widgets/select_field.dart';
import '../../../widgets/text_input_field.dart';

/// Pestaña "Variables por máquina": las variables que hay guardadas en
/// Plc_VR para cada máquina, con su tag, tipo, último valor y lecturas.
/// - `GET /plc-vr/maquinas` (selector)
/// - `GET /plc-vr/variables?maquina=` (lecturas, primera, última)
/// - `GET /plc-vr/ultimos?maquina=` (último valor, tag_plc, tipo)
/// - ¿Grabando? = tags del historizador (RecordingController).
class MachineVariablesTab extends StatefulWidget {
  const MachineVariablesTab({super.key, required this.onOpen});

  /// Abrir la pestaña Base de datos filtrada por esa máquina y variable.
  final void Function(String machine, String variable) onOpen;

  @override
  State<MachineVariablesTab> createState() => _MachineVariablesTabState();
}

class _MachineVariablesTabState extends State<MachineVariablesTab> {
  late final PlcApi _api = PlcScope.read(context).api;

  List<String> _machines = const [];
  String? _machine;
  List<VariableStat> _vars = const [];
  Map<String, PlcVrRecord> _latest = const {};
  bool _loading = true;
  String? _error;

  /// Buscar por nombre de variable o tag.
  final _search = TextEditingController();
  String _q = '';

  @override
  void dispose() {
    _search.dispose();
    _scroll.dispose();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _loadMachines());
  }

  Future<void> _loadMachines() async {
    setState(() => _loading = true);
    try {
      final list = (await _api.readingMachines())..sort();
      if (!mounted) return;
      _machines = list;
      _machine = list.contains(_machine)
          ? _machine
          : (list.isEmpty ? null : list.first);
      await _loadVars();
    } on ApiException catch (e) {
      if (mounted) {
        setState(() {
          _error = e.message;
          _loading = false;
        });
      }
    }
  }

  Future<void> _loadVars() async {
    final m = _machine;
    if (m == null) {
      setState(() {
        _vars = const [];
        _latest = const {};
        _loading = false;
        _error = null;
      });
      return;
    }
    setState(() => _loading = true);
    try {
      final r = await Future.wait([
        _api.variableStats(machine: m),
        _api.latestReadings(machine: m),
      ]);
      if (!mounted) return;
      setState(() {
        _vars = (r[0] as List<VariableStat>)
          ..sort((a, b) => a.variable.compareTo(b.variable));
        _latest = {
          for (final x in r[1] as List<PlcVrRecord>) x.variable: x,
        };
        _error = null;
      });
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  static String _two(int v) => v.toString().padLeft(2, '0');
  static String _dt(DateTime? d) => d == null
      ? '—'
      : '${_two(d.day)}/${_two(d.month)} ${_two(d.hour)}:${_two(d.minute)}';

  static String _value(PlcVrRecord? r) {
    final v = r?.value;
    if (v == null) return '—';
    final s = v == v.roundToDouble()
        ? formatNumber(v)
        : formatNumber(v, 3).replaceAll(RegExp(r',?0+$'), '');
    final u = r?.unit;
    return u == null || u.isEmpty ? s : '$s $u';
  }

  @override
  Widget build(BuildContext context) {
    // Tags que el historizador está guardando ahora mismo.
    final rec = RecordingScope.of(context);
    final recording = rec.state == RecordState.recording;
    bool isRecording(PlcVrRecord? r) {
      final tag = r?.tagPlc;
      if (!recording || tag == null) return false;
      return rec.plcIds.any((p) => rec.isSelected(p, tag));
    }

    final cell = AppText.sans(size: 13);
    final bold = cell.copyWith(fontWeight: FontWeight.w600);
    final mono = AppText.mono(size: 12.5);
    final muted = mono.copyWith(color: AppColors.inkMuted);

    final header = Wrap(
      alignment: WrapAlignment.spaceBetween,
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 12,
      runSpacing: 12,
      children: [
        Text(
          'Variables guardadas por máquina',
          style: AppText.sans(size: 14, weight: FontWeight.w700),
        ),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            SizedBox(
              width: 200,
              child: _machines.isEmpty
                  ? const SizedBox.shrink()
                  : SelectField<String>(
                      key: const ValueKey('vars-machine'),
                      compact: true,
                      value: _machine ?? _machines.first,
                      options: {for (final m in _machines) m: m},
                      onChanged: (v) {
                        setState(() => _machine = v);
                        _loadVars();
                      },
                    ),
            ),
            AppButton(
              label: _loading ? 'Actualizando…' : 'Actualizar',
              size: AppButtonSize.sm,
              height: 36,
              variant: AppButtonVariant.outline,
              icon: const Icon(LucideIcons.refreshCw, size: 14),
              onPressed: _loading ? null : _loadMachines,
            ),
          ],
        ),
      ],
    );

    final q = _q.trim().toLowerCase();
    final shown = q.isEmpty
        ? _vars
        : _vars
              .where(
                (v) =>
                    '${v.variable} ${_latest[v.variable]?.tagPlc ?? ''}'
                        .toLowerCase()
                        .contains(q),
              )
              .toList();

    final tools = Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
      child: Wrap(
        spacing: 12,
        runSpacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          SizedBox(
            width: context.isSm ? 280 : double.infinity,
            child: TextInputField(
              controller: _search,
              hint: 'Buscar variable o tag…',
              prefixIcon: LucideIcons.search,
              height: 36,
              fontSize: 13,
              onChanged: (v) => setState(() => _q = v),
            ),
          ),
          Text(
            q.isEmpty
                ? '${formatNumber(_vars.length)} variables'
                : '${formatNumber(shown.length)} de ${formatNumber(_vars.length)} variables',
            style: AppText.sans(size: 12, color: AppColors.inkMuted),
          ),
        ],
      ),
    );

    final table = AppDataTable(
            minWidth: 0,
            columns: const [
              AppTableColumn('Variable'),
              AppTableColumn('Tag PLC', flex: true),
              AppTableColumn('Tipo'),
              AppTableColumn('Último valor', alignRight: true),
              AppTableColumn('Lecturas', alignRight: true),
              AppTableColumn('Primera – Última'),
              AppTableColumn('Grabando'),
              AppTableColumn(''),
            ],
            rows: [
              for (final v in shown)
                () {
                  final l = _latest[v.variable];
                  final on = isRecording(l);
                  return AppTableRow([
                    Text(v.variable, softWrap: false, style: bold),
                    Text(l?.tagPlc ?? '—', softWrap: false, style: muted),
                    Text(l?.type ?? '—', softWrap: false, style: mono),
                    Text(
                      _value(l),
                      softWrap: false,
                      style: mono.copyWith(fontWeight: FontWeight.w600),
                    ),
                    Text(
                      formatNumber(v.readings),
                      softWrap: false,
                      style: mono,
                    ),
                    Text(
                      '${_dt(v.first)} – ${_dt(v.last)}',
                      softWrap: false,
                      style: muted,
                    ),
                    on
                        ? const TablePill(
                            '● Grabando',
                            bg: AppColors.stopSoft,
                            fg: AppColors.stopStrong,
                          )
                        : Text('—', style: muted),
                    IconButton(
                      key: ValueKey('vars-open|${v.variable}'),
                      tooltip: 'Ver lecturas de ${v.variable}',
                      onPressed: () => widget.onOpen(v.machine, v.variable),
                      icon: const Icon(
                        LucideIcons.arrowRight,
                        size: 16,
                        color: AppColors.primary,
                      ),
                    ),
                  ]);
                }(),
            ],
            emptyMessage: _error != null
                ? 'No se pudo leer la base: $_error'
                : (_loading
                      ? 'Cargando variables…'
                      : (_machines.isEmpty
                            ? 'Todavía no hay lecturas guardadas. Grabe desde Conexión y grabado.'
                            : (q.isNotEmpty
                                  ? 'Ninguna variable coincide con «${_q.trim()}».'
                                  : 'Esta máquina no tiene variables guardadas.'))),
          );

    // Web/tablet: la tabla tiene su propio scroll (60 % de la ventana) para
    // ver todas las variables sin bajar la página. Celular: sin scroll
    // interno (atraparía el dedo), se baja con la página.
    final boxed = context.isMd
        ? ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: (MediaQuery.sizeOf(context).height * 0.6).clamp(
                320.0,
                640.0,
              ),
            ),
            child: Scrollbar(
              controller: _scroll,
              thumbVisibility: true,
              child: SingleChildScrollView(
                controller: _scroll,
                child: table,
              ),
            ),
          )
        : table;

    return AppCard(
      clip: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(padding: const EdgeInsets.all(16), child: header),
          tools,
          boxed,
        ],
      ),
    );
  }

  final _scroll = ScrollController();
}
