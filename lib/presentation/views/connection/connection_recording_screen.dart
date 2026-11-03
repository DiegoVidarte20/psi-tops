import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import '../../../core/responsive/breakpoints.dart';
import '../../../core/state/plc_controller.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_text.dart';
import '../../../core/utils/format.dart';
import '../../../core/utils/time.dart';
import '../../../data/api/api_exception.dart';
import '../../layout/app_shell.dart';
import '../../widgets/app_button.dart';
import '../../widgets/app_card.dart';
import '../../widgets/app_toast.dart';
import '../../widgets/kpi_card.dart';
import '../../widgets/responsive_grid.dart';
import 'widgets/add_plc_sheet.dart';
import 'widgets/plc_detail.dart';
import 'widgets/plc_list.dart';
import 'widgets/recording_card.dart';

/// Conexión con los PLC Siemens a través de la API (FastAPI + WebSocket) y
/// grabado de variables (por ahora en duro, ver RecordingController).
class ConnectionRecordingScreen extends StatelessWidget {
  const ConnectionRecordingScreen({super.key});

  @override
  Widget build(BuildContext context) =>
      const AppShell(child: _ConnectionBody());
}

class _ConnectionBody extends StatefulWidget {
  const _ConnectionBody();

  @override
  State<_ConnectionBody> createState() => _ConnectionBodyState();
}

class _ConnectionBodyState extends State<_ConnectionBody> {
  String? _selectedId;
  bool _scanning = false;
  final _detailKey = GlobalKey();

  void _select(String id) {
    setState(() => _selectedId = id);
    // En móvil/tablet el detalle está debajo: baja hasta él.
    if (!context.isLg) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final ctx = _detailKey.currentContext;
        if (ctx != null) {
          Scrollable.ensureVisible(
            ctx,
            duration: const Duration(milliseconds: 300),
            curve: Curves.easeOut,
          );
        }
      });
    }
  }

  Future<void> _add() async {
    final id = await showPlcForm(context);
    if (id != null && mounted) _select(id);
  }

  Future<void> _scan() async {
    final ctrl = PlcScope.read(context);
    final yes = await confirmDialog(
      context,
      title: 'Escanear la red',
      message:
          'El servidor busca equipos OPC UA (puerto 4840) en su subred y agrega solos los que encuentre. Puede tardar varios segundos. Los S7-1200 sin OPC UA no aparecen: agréguelos con "Agregar PLC".',
      confirm: 'Escanear',
    );
    if (!yes || !mounted) return;
    setState(() => _scanning = true);
    final before = ctrl.total;
    try {
      final r = await ctrl.discover();
      await ctrl.refresh();
      if (!mounted) return;
      final added = ctrl.total - before;
      AppToast.success(
        context,
        added > 0
            ? '$added PLC nuevo${added == 1 ? '' : 's'}'
            : 'Escaneo terminado',
        description:
            (r['mensaje'] as String?) ??
            (added > 0 ? 'Conectando…' : 'No se encontraron PLC nuevos.'),
      );
    } on ApiException catch (e) {
      if (mounted) {
        AppToast.error(context, 'No se pudo escanear', description: e.message);
      }
    } finally {
      if (mounted) setState(() => _scanning = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = PlcScope.of(context);
    final plcs = ctrl.plcs;
    final selected = plcs.any((p) => p.id == _selectedId)
        ? _selectedId
        : (plcs.isEmpty ? null : plcs.first.id);

    final header = _Header(
      apiBase: ctrl.apiBase,
      scanning: _scanning,
      onAdd: _add,
      onScan: _scan,
    );

    final online = ctrl.socketConnected;
    final last = ctrl.lastValueAt;
    final cards = <Widget>[
      KpiCard(
        label: 'PLC conectados',
        value: '${ctrl.connectedCount}',
        unit: '/ ${ctrl.total}',
        valueColor: ctrl.connectedCount > 0 ? AppColors.run : AppColors.ink,
        sub: ctrl.total == 0
            ? 'Ningún PLC agregado'
            : ctrl.errorCount > 0
            ? '${ctrl.errorCount} sin conexión · revisar red'
            : ctrl.connectingCount > 0
            ? '${ctrl.connectingCount} conectando…'
            : 'Todos en línea',
        subColor: ctrl.errorCount > 0 ? AppColors.stop : AppColors.inkMuted,
      ),
      KpiCard(
        label: 'Tags en vivo',
        value: formatNumber(ctrl.totalTags),
        sub: last == null
            ? 'Sin valores todavía'
            : 'Último valor ${formatClock(last)}',
      ),
      KpiCard(
        label: 'Servidor',
        value: online ? 'En línea' : (ctrl.loaded ? 'Sin conexión' : '…'),
        valueSize: 24,
        valueColor: online ? AppColors.run : AppColors.stop,
        sub: online
            ? 'WebSocket conectado · datos en vivo'
            : 'Reintentando · se actualiza cada 5 s',
      ),
      KpiCard(
        label: 'Clientes conectados',
        value: '${ctrl.clients}',
        sub: 'Pantallas viendo el servidor',
      ),
    ];
    // La tarjeta de grabado es el control (no hay barra aparte).
    // Web ancha: 5 en fila. Tablet: 2×2 + grabado a la derecha.
    // Celular: 2×2 + grabado a todo el ancho debajo.
    final Widget kpis;
    if (context.isXl) {
      kpis = ResponsiveGrid(
        columns: 5,
        gap: 12,
        children: [...cards, const RecordingCard()],
      );
    } else if (context.isMd) {
      kpis = IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: ResponsiveGrid(columns: 2, gap: 12, children: cards),
            ),
            const SizedBox(width: 12),
            const SizedBox(width: 300, child: RecordingCard()),
          ],
        ),
      );
    } else {
      kpis = ResponsiveGrid(
        columns: 2,
        gap: 12,
        span: (i) => i == 4 ? 2 : 1,
        children: [...cards, const RecordingCard()],
      );
    }

    final Widget content;
    // Con datos guardados en el dispositivo se muestran sin esperar a la API.
    if (!ctrl.loaded && plcs.isEmpty) {
      content = const _Loading();
    } else if (plcs.isEmpty) {
      content = _EmptyState(onAdd: _add);
    } else {
      final list = PlcList(selectedId: selected, onSelect: _select);
      final detail = KeyedSubtree(
        key: _detailKey,
        child: PlcDetail(key: ValueKey(selected), plcId: selected!),
      );
      content = context.isLg
          ? Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(width: 360, child: list),
                const SizedBox(width: 20),
                Expanded(child: detail),
              ],
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [list, const SizedBox(height: 20), detail],
            );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        header,
        if (ctrl.apiError != null) ...[
          const SizedBox(height: 16),
          _ApiErrorBanner(message: ctrl.apiError!, onRetry: ctrl.refresh),
        ],
        const SizedBox(height: 20),
        kpis,
        const SizedBox(height: 20),
        content,
      ],
    );
  }
}

class _Header extends StatelessWidget {
  const _Header({
    required this.apiBase,
    required this.scanning,
    required this.onAdd,
    required this.onScan,
  });

  final String apiBase;
  final bool scanning;
  final VoidCallback onAdd;
  final VoidCallback onScan;

  @override
  Widget build(BuildContext context) {
    final title = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Conexión y grabado',
          style: AppText.sans(
            size: context.isSm ? 27 : 24,
            weight: FontWeight.w700,
            height: 1.25,
          ),
        ),
        const SizedBox(height: 4),
        Text.rich(
          TextSpan(
            style: AppText.sans(size: 13.5, color: AppColors.inkMuted),
            children: [
              const TextSpan(
                text: 'PLC Siemens (OPC UA / S7comm) conectados por la API · ',
              ),
              TextSpan(
                text: apiBase.replaceFirst(RegExp(r'^https?://'), ''),
                style: AppText.mono(size: 12.5, color: AppColors.inkMuted),
              ),
            ],
          ),
        ),
      ],
    );

    final actions = Wrap(
      spacing: 10,
      runSpacing: 10,
      children: [
        AppButton(
          label: scanning ? 'Escaneando…' : 'Escanear red',
          variant: AppButtonVariant.outline,
          icon: scanning
              ? const SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: AppColors.ink,
                  ),
                )
              : const Icon(LucideIcons.radar),
          onPressed: scanning ? null : onScan,
        ),
        AppButton(
          label: 'Agregar PLC',
          icon: const Icon(LucideIcons.plus),
          onPressed: onAdd,
        ),
      ],
    );

    if (context.isMd) {
      return Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(child: title),
          const SizedBox(width: 16),
          actions,
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [title, const SizedBox(height: 16), actions],
    );
  }
}

class _ApiErrorBanner extends StatelessWidget {
  const _ApiErrorBanner({required this.message, required this.onRetry});

  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(14),
    decoration: BoxDecoration(
      color: AppColors.stopSoft,
      border: Border.all(color: AppColors.stop.withValues(alpha: 0.3)),
      borderRadius: BorderRadius.circular(8),
    ),
    child: Wrap(
      crossAxisAlignment: WrapCrossAlignment.center,
      alignment: WrapAlignment.spaceBetween,
      spacing: 12,
      runSpacing: 10,
      children: [
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(LucideIcons.serverOff, size: 18, color: AppColors.stop),
            const SizedBox(width: 10),
            Flexible(
              child: Text(
                message,
                style: AppText.sans(size: 13, color: AppColors.stopStrong),
              ),
            ),
          ],
        ),
        AppButton(
          label: 'Reintentar',
          size: AppButtonSize.sm,
          variant: AppButtonVariant.outlineDanger,
          onPressed: onRetry,
        ),
      ],
    ),
  );
}

class _Loading extends StatelessWidget {
  const _Loading();

  @override
  Widget build(BuildContext context) => AppCard(
    padding: const EdgeInsets.symmetric(vertical: 48),
    child: Column(
      children: [
        const SizedBox(
          width: 22,
          height: 22,
          child: CircularProgressIndicator(
            strokeWidth: 2.5,
            color: AppColors.primary,
          ),
        ),
        const SizedBox(height: 12),
        Text(
          'Conectando con la API…',
          style: AppText.sans(size: 13.5, color: AppColors.inkMuted),
        ),
      ],
    ),
  );
}

class _EmptyState extends StatelessWidget {
  const _EmptyState({required this.onAdd});

  final VoidCallback onAdd;

  @override
  Widget build(BuildContext context) => AppCard(
    padding: EdgeInsets.symmetric(
      vertical: 48,
      horizontal: context.isSm ? 32 : 20,
    ),
    child: Column(
      children: [
        Container(
          width: 48,
          height: 48,
          decoration: const BoxDecoration(
            color: AppColors.primarySoft,
            shape: BoxShape.circle,
          ),
          child: const Icon(
            LucideIcons.cpu,
            size: 22,
            color: AppColors.primary,
          ),
        ),
        const SizedBox(height: 14),
        Text(
          'Todavía no hay PLC',
          style: AppText.sans(size: 17, weight: FontWeight.w700),
        ),
        const SizedBox(height: 6),
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 440),
          child: Text(
            'Agregue un S7-1500 por OPC UA (sus variables se descubren solas) o un S7-1200 por S7comm (copiando las variables desde TIA).',
            textAlign: TextAlign.center,
            style: AppText.sans(
              size: 13.5,
              color: AppColors.inkMuted,
              height: 1.45,
            ),
          ),
        ),
        const SizedBox(height: 18),
        AppButton(
          label: 'Agregar el primer PLC',
          icon: const Icon(LucideIcons.plus),
          onPressed: onAdd,
        ),
      ],
    ),
  );
}
