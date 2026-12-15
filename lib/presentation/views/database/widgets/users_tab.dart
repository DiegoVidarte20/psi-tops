import 'package:flutter/material.dart';
import '../../../../core/state/plc_controller.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_text.dart';
import '../../../../data/api/api_exception.dart';
import '../../../../data/api/plc_api.dart';
import '../../../../data/models/plc_api_models.dart';
import '../../../widgets/app_card.dart';
import '../../../widgets/app_data_table.dart';

/// Pestaña "Usuarios": los de la tabla `Usuarios` de la base (GET /usuarios).
class UsersTab extends StatefulWidget {
  const UsersTab({super.key});

  @override
  State<UsersTab> createState() => _UsersTabState();
}

class _UsersTabState extends State<UsersTab> {
  late final PlcApi _api = PlcScope.read(context).api;
  List<UserInfo> _users = const [];
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  Future<void> _load() async {
    try {
      final list = await _api.users();
      if (!mounted) return;
      setState(() {
        _users = list;
        _error = null;
      });
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  static String _two(int v) => v.toString().padLeft(2, '0');

  static String _when(DateTime? d) => d == null
      ? '—'
      : '${_two(d.day)}/${_two(d.month)}/${d.year} ${_two(d.hour)}:${_two(d.minute)}';

  @override
  Widget build(BuildContext context) {
    final cell = AppText.sans(size: 13);
    final bold = cell.copyWith(fontWeight: FontWeight.w600);
    final muted = cell.copyWith(color: AppColors.inkMuted);
    final mono = AppText.mono(size: 12, color: AppColors.inkMuted);
    Widget t(String s, TextStyle st) => Text(s, softWrap: false, style: st);

    return AppCard(
      clip: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.all(16),
            child: Text(
              'Usuarios con acceso',
              style: AppText.sans(size: 14, weight: FontWeight.w700),
            ),
          ),
          AppDataTable(
            minWidth: 620,
            columns: const [
              AppTableColumn('Nombre'),
              AppTableColumn('Correo', flex: true),
              AppTableColumn('Rol'),
              AppTableColumn('Último acceso'),
              AppTableColumn('Estado'),
            ],
            rows: [
              for (final u in _users)
                AppTableRow([
                  t(u.name, bold),
                  t(u.email, muted),
                  t(u.role.isEmpty ? '—' : u.role, cell),
                  t(_when(u.lastAccess), mono),
                  u.active
                      ? const TablePill('Activo')
                      : const TablePill(
                          'Inactivo',
                          bg: AppColors.offlineSoft,
                          fg: AppColors.offlineStrong,
                        ),
                ]),
            ],
            emptyMessage: _error != null
                ? 'No se pudieron leer los usuarios: $_error'
                : (_loading
                      ? 'Cargando usuarios…'
                      : 'Todavía no hay usuarios en la base de datos.'),
          ),
        ],
      ),
    );
  }
}
