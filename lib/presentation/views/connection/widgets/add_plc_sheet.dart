import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import '../../../../core/responsive/breakpoints.dart';
import '../../../../core/state/plc_controller.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_text.dart';
import '../../../../data/api/api_exception.dart';
import '../../../../data/models/plc_api_models.dart';
import '../../../widgets/app_button.dart';
import '../../../widgets/app_toast.dart';
import '../../../widgets/field_label.dart';
import '../../../widgets/text_link.dart';
import 'enip_panel.dart';
import 's7_import_panel.dart';

/// Abre el formulario "Agregar PLC" (o "Editar PLC" con [edit]) como ventana
/// centrada: 600 px en web, a lo ancho con márgenes en celular. Se cierra con
/// la X o haciendo clic fuera.
/// Devuelve el `plc_id` agregado/editado, o null si se canceló.
Future<String?> showPlcForm(BuildContext context, {PlcInfo? edit}) {
  final ctrl = PlcScope.read(context);
  final phone = !context.isSm;
  return showDialog<String>(
    context: context,
    barrierDismissible: true,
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
          maxWidth: 600,
          maxHeight: MediaQuery.sizeOf(dialogContext).height * (phone ? 0.88 : 0.92),
        ),
        child: PlcForm(controller: ctrl, edit: edit),
      ),
    ),
  );
}

/// Formulario para agregar o editar un PLC Siemens.
///
/// Flujo: IP -> Identificar (sugiere OPC UA o S7comm) -> datos del transporte
/// -> Agregar (`POST /plcs`) o Guardar (`PUT /plcs/{id}`).
///
/// Con EtherNet/IP (S7-300 por PROFIBUS detrás de un gateway) la IP es la
/// del gateway, Identificar le pregunta a él, y si se elige un PLC del
/// modelo de planta el alta va por `/planta/plcs` para que quede enlazado
/// con sus máquinas.
class PlcForm extends StatefulWidget {
  const PlcForm({super.key, required this.controller, this.edit});

  final PlcController controller;
  final PlcInfo? edit;

  @override
  State<PlcForm> createState() => _PlcFormState();
}

class _PlcFormState extends State<PlcForm> {
  late final _host = TextEditingController(text: widget.edit?.host ?? '');
  late final _name = TextEditingController(
    text: widget.edit?.name ?? '',
  );
  late final _port = TextEditingController(
    text: '${widget.edit?.port ?? 4840}',
  );
  final _user = TextEditingController();
  final _pass = TextEditingController();
  late final _rack = TextEditingController(text: '${widget.edit?.rack ?? 0}');
  late final _slot = TextEditingController(text: '${widget.edit?.slot ?? 1}');

  late PlcTransport _transport = widget.edit?.transport ?? PlcTransport.opcua;
  bool _advanced = false;

  bool _identifying = false;
  IdentifyResult? _ident;
  String? _identError;

  /// Respuesta del gateway EtherNet/IP a "Identificar".
  Map<String, dynamic>? _enipIdent;
  EnipSelection _enip = EnipSelection.empty;

  late S7Selection _s7 = widget.edit != null
      ? S7Selection.keep
      : S7Selection.empty;

  bool _saving = false;
  String? _error;

  bool get _editing => widget.edit != null;
  bool get _isS7 => _transport == PlcTransport.s7comm;
  bool get _isEnip => _transport == PlcTransport.ethernetip;

  @override
  void dispose() {
    for (final c in [_host, _name, _port, _user, _pass, _rack, _slot]) {
      c.dispose();
    }
    super.dispose();
  }

  int? _intOf(TextEditingController c) => int.tryParse(c.text.trim());

  /// Qué falta para poder guardar (null = listo).
  String? get _missing {
    final host = _host.text.trim();
    if (host.isEmpty) {
      return _isEnip
          ? 'Escriba la dirección IP del gateway'
          : 'Escriba la dirección IP del PLC';
    }
    if (host.contains(' ')) return 'La dirección no puede tener espacios';
    if (_isEnip) return _enip.problem;
    if (_isS7) {
      final rack = _intOf(_rack);
      final slot = _intOf(_slot);
      if (rack == null || rack < 0 || rack > 7) return 'Rack entre 0 y 7';
      if (slot == null || slot < 0 || slot > 31) return 'Slot entre 0 y 31';
      if (_editing && _s7.s7Tags.isEmpty && _s7.problem == null) return null;
      return _s7.problem ?? (_s7.count == 0 ? 'Agregue variables' : null);
    }
    final port = _intOf(_port);
    if (port == null || port < 1 || port > 65535) {
      return 'Puerto OPC UA inválido';
    }
    return null;
  }

  Future<void> _identify() async {
    final host = _host.text.trim();
    if (host.isEmpty) {
      setState(() => _identError = 'Escriba primero la IP del PLC.');
      return;
    }
    setState(() {
      _identifying = true;
      _identError = null;
      _ident = null;
      _enipIdent = null;
    });
    try {
      if (_isEnip) {
        // El que responde es el gateway, no la CPU.
        final r = await widget.controller.api.enipIdentify(host);
        if (mounted) setState(() => _enipIdent = r);
        return;
      }
      final r = await widget.controller.api.identify(
        host,
        rack: _intOf(_rack) ?? 0,
      );
      if (!mounted) return;
      setState(() {
        _ident = r;
        if (r.suggested != null) _transport = r.suggested!;
        if (r.rack != null) _rack.text = '${r.rack}';
        if (r.slot != null) _slot.text = '${r.slot}';
      });
    } on ApiException catch (e) {
      if (mounted) setState(() => _identError = e.message);
    } finally {
      if (mounted) setState(() => _identifying = false);
    }
  }

  Future<void> _save() async {
    if (_missing != null || _saving) return;
    final req = PlcRequest(
      host: _host.text,
      transport: _transport,
      port: _intOf(_port),
      name: _name.text,
      rack: _intOf(_rack),
      slot: _intOf(_slot),
      s7Tags: _isS7 ? _s7.s7Tags : '',
      user: _user.text,
      password: _pass.text,
      enipTags: _isEnip ? _enip.tags : '',
      enip: _isEnip ? _enip.options : const {},
    );
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final String id;
      if (_editing) {
        id = widget.edit!.id;
        await widget.controller.updatePlc(id, req);
        AppToast.successGlobal(
          'Cambios guardados',
          description: '${widget.edit!.displayName} · reconectando…',
        );
      } else {
        // Un PLC del modelo de planta se da de alta por el modelo, para
        // que quede enlazado con sus máquinas.
        final r = _isEnip && _enip.plantPlc.isNotEmpty
            ? await widget.controller.addPlantPlc(_enip.plantPlc, req)
            : await widget.controller.addPlc(req);
        id = r.plcId;
        AppToast.successGlobal(
          'PLC agregado',
          description: r.message ?? '$id · conectando…',
        );
      }
      if (mounted) Navigator.of(context).pop(id);
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final missing = _missing;
    final pad = context.isSm ? 24.0 : 16.0;

    final header = Padding(
      padding: EdgeInsets.fromLTRB(pad, 18, 12, 14),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  _editing ? 'Editar PLC' : 'Agregar PLC',
                  style: AppText.sans(size: 19, weight: FontWeight.w700),
                ),
                const SizedBox(height: 2),
                Text(
                  _editing
                      ? widget.edit!.displayName
                      : 'Siemens S7-1500 · S7-1200 · S7-300/400 · OPC UA, S7comm o EtherNet/IP',
                  style: AppText.sans(size: 12.5, color: AppColors.inkMuted),
                ),
              ],
            ),
          ),
          IconButton(
            tooltip: 'Cerrar',
            onPressed: _saving ? null : () => Navigator.of(context).pop(),
            icon: const Icon(LucideIcons.x, size: 20, color: AppColors.ink),
          ),
        ],
      ),
    );

    final hostRow = _IdentifyRow(
      host: _host,
      busy: _identifying,
      gateway: _isEnip,
      onChanged: () => setState(() {
        _ident = null;
        _enipIdent = null;
        _identError = null;
      }),
      onIdentify: _identify,
    );

    final body = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        hostRow,
        if (_ident != null && !_isEnip) ...[
          const SizedBox(height: 10),
          _IdentifyCard(result: _ident!),
        ],
        if (_enipIdent != null && _isEnip) ...[
          const SizedBox(height: 10),
          _GatewayCard(_enipIdent!),
        ],
        if (_identError != null) ...[
          const SizedBox(height: 8),
          _ErrorText(_identError!),
        ],
        const SizedBox(height: 18),
        const FieldLabel('Cómo conectar'),
        TransportToggle(
          value: _transport,
          onChanged: (t) => setState(() => _transport = t),
        ),
        const SizedBox(height: 6),
        Text(
          _isEnip
              ? 'S7-300 por PROFIBUS detrás de un gateway PROFIBUS DP ↔ EtherNet/IP. Por ahí no llegan variables con nombre sino el bloque de bytes que el PLC intercambia con el gateway: lo que no esté en ese bloque no se puede leer.'
              : _isS7
              ? 'S7-1200 sin OPC UA, S7-300/400. En TIA: "Permitir acceso PUT/GET" en la CPU y DB sin "Acceso optimizado". Puerto 102 fijo.'
              : 'S7-1500, o S7-1200 con FW ≥ 4.4 y servidor OPC UA activado. El servidor descubre los DB y sus variables solo.',
          style: AppText.sans(size: 12, color: AppColors.inkMuted, height: 1.4),
        ),
        const SizedBox(height: 16),
        FormInput(
          label: 'Nombre (opcional)',
          controller: _name,
          hint: 'Ej. Linea1 · si lo pone, se usa como id',
          onChanged: (_) => setState(() {}),
        ),
        const SizedBox(height: 16),
        if (_isEnip)
          EnipPanel(
            api: widget.controller.api,
            host: () => _host.text.trim(),
            initialTags: widget.edit?.enipTags ?? '',
            initialOptions: widget.edit?.enip ?? const {},
            linkable: !_editing,
            onChanged: (s) => setState(() => _enip = s),
          )
        else if (_isS7) ...[
          Row(
            children: [
              Expanded(
                child: FormInput(
                  label: 'Rack',
                  controller: _rack,
                  digits: true,
                  mono: true,
                  onChanged: (_) => setState(() {}),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: FormInput(
                  label: 'Slot',
                  controller: _slot,
                  digits: true,
                  mono: true,
                  onChanged: (_) => setState(() {}),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            'Slot 1 en S7-1200/1500 · 2 en S7-300.',
            style: AppText.sans(size: 12, color: AppColors.inkMuted),
          ),
          const SizedBox(height: 16),
        ] else ...[
          Align(
            alignment: Alignment.centerLeft,
            child: TextLink(
              label: _advanced
                  ? 'Ocultar opciones avanzadas'
                  : 'Opciones avanzadas (puerto, usuario)',
              size: 13,
              onTap: () => setState(() => _advanced = !_advanced),
            ),
          ),
          if (_advanced) ...[
            const SizedBox(height: 12),
            FormInput(
              label: 'Puerto OPC UA',
              controller: _port,
              digits: true,
              mono: true,
              onChanged: (_) => setState(() {}),
            ),
            const SizedBox(height: 6),
            Text(
              '4840 es el de Siemens por defecto; solo cámbielo si lo modificó en TIA.',
              style: AppText.sans(size: 12, color: AppColors.inkMuted),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: FormInput(
                    label: 'Usuario',
                    controller: _user,
                    hint: 'Opcional',
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: FormInput(
                    label: 'Contraseña',
                    controller: _pass,
                    hint: _editing ? 'Sin cambios' : 'Opcional',
                    obscure: true,
                  ),
                ),
              ],
            ),
          ],
        ],
        Visibility(
          visible: _isS7,
          maintainState: true,
          child: S7ImportPanel(
            api: widget.controller.api,
            host: () => _host.text.trim(),
            rack: () => _intOf(_rack) ?? 0,
            slot: () => _intOf(_slot) ?? 1,
            optional: _editing,
            onChanged: (s) => setState(() => _s7 = s),
          ),
        ),
      ],
    );

    final footer = Padding(
      padding: EdgeInsets.fromLTRB(pad, 12, pad, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_error != null) ...[_ErrorText(_error!), const SizedBox(height: 10)],
          if (missing != null && _error == null) ...[
            Text(
              missing,
              textAlign: TextAlign.center,
              style: AppText.sans(size: 12, color: AppColors.inkMuted),
            ),
            const SizedBox(height: 8),
          ],
          AppButton(
            label: _saving
                ? (_editing ? 'Guardando…' : 'Agregando…')
                : (_editing ? 'Guardar cambios' : 'Agregar PLC'),
            icon: _saving
                ? const _Spinner(color: Colors.white)
                : Icon(_editing ? LucideIcons.check : LucideIcons.plus),
            expand: true,
            height: 44,
            onPressed: missing == null && !_saving ? _save : null,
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
}

// ---------------------------------------------------------------------------
// Piezas
// ---------------------------------------------------------------------------

class _IdentifyRow extends StatelessWidget {
  const _IdentifyRow({
    required this.host,
    required this.busy,
    required this.onChanged,
    required this.onIdentify,
    this.gateway = false,
  });

  final TextEditingController host;
  final bool busy;

  /// EtherNet/IP: la IP es la del gateway y es él quien responde.
  final bool gateway;
  final VoidCallback onChanged;
  final VoidCallback onIdentify;

  @override
  Widget build(BuildContext context) {
    final field = FormInput(
      controller: host,
      hint: '192.168.0.1',
      mono: true,
      keyboardType: const TextInputType.numberWithOptions(decimal: true),
      onChanged: (_) => onChanged(),
      onSubmitted: (_) => onIdentify(),
    );
    final button = AppButton(
      label: busy ? 'Identificando…' : 'Identificar',
      variant: AppButtonVariant.outlinePrimary,
      icon: busy ? const _Spinner() : const Icon(LucideIcons.search),
      expand: !context.isSm,
      onPressed: busy ? null : onIdentify,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        FieldLabel(gateway ? 'Dirección IP del gateway' : 'Dirección IP del PLC'),
        if (context.isSm)
          Row(
            children: [
              Expanded(child: field),
              const SizedBox(width: 10),
              button,
            ],
          )
        else ...[
          field,
          const SizedBox(height: 8),
          button,
        ],
        const SizedBox(height: 6),
        Text(
          gateway
              ? 'Identificar pregunta al gateway qué equipo es (puerto 44818).'
              : 'Identificar pregunta a la CPU qué modelo es y por dónde conectarse.',
          style: AppText.sans(size: 12, color: AppColors.inkMuted),
        ),
      ],
    );
  }
}

class _IdentifyCard extends StatelessWidget {
  const _IdentifyCard({required this.result});

  final IdentifyResult result;

  @override
  Widget build(BuildContext context) {
    Widget flag(String label, bool ok) => Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(
          ok ? LucideIcons.circleCheck : LucideIcons.circleX,
          size: 14,
          color: ok ? AppColors.run : AppColors.inkFaint,
        ),
        const SizedBox(width: 4),
        Text(
          label,
          style: AppText.sans(
            size: 12.5,
            color: ok ? AppColors.ink : AppColors.inkMuted,
          ),
        ),
      ],
    );
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppColors.primarySoft,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: AppColors.primary.withValues(alpha: 0.25)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              const Icon(LucideIcons.cpu, size: 16, color: AppColors.primary),
              Text(
                result.model ?? 'CPU Siemens',
                style: AppText.sans(size: 14, weight: FontWeight.w600),
              ),
              if (result.family != null)
                Text(
                  result.family!,
                  style: AppText.mono(size: 12, color: AppColors.inkMuted),
                ),
              if (result.state != null)
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 1,
                  ),
                  decoration: BoxDecoration(
                    color: result.isRunning
                        ? AppColors.runSoft
                        : AppColors.pauseSoft,
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    result.state!.toUpperCase(),
                    style: AppText.mono(
                      size: 11,
                      weight: FontWeight.w600,
                      color: result.isRunning
                          ? AppColors.runStrong
                          : AppColors.pauseStrong,
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 16,
            runSpacing: 4,
            children: [
              flag('OPC UA (4840)', result.opcua),
              flag('S7comm (102)', result.s7comm),
              if (result.name != null)
                Text(
                  'Nombre en TIA: ${result.name}',
                  style: AppText.sans(size: 12.5, color: AppColors.inkMuted),
                ),
            ],
          ),
          if (result.message != null) ...[
            const SizedBox(height: 6),
            Text(
              result.message!,
              style: AppText.sans(size: 12, color: AppColors.inkMuted),
            ),
          ],
        ],
      ),
    );
  }
}

/// Lo que respondió el gateway EtherNet/IP a "Identificar".
class _GatewayCard extends StatelessWidget {
  const _GatewayCard(this.ident);

  final Map<String, dynamic> ident;

  @override
  Widget build(BuildContext context) {
    final product = '${ident['producto'] ?? ''}'.trim();
    final details = [
      if (ident['revision'] != null) 'revisión ${ident['revision']}',
      if (ident['serie'] != null) 'serie ${ident['serie']}',
    ].join(' · ');
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppColors.primarySoft,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: AppColors.primary.withValues(alpha: 0.25)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Icon(LucideIcons.cpu, size: 16, color: AppColors.primary),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  product.isEmpty ? 'El gateway responde' : product,
                  style: AppText.sans(size: 14, weight: FontWeight.w600),
                ),
                if (details.isNotEmpty)
                  Text(
                    details,
                    style: AppText.sans(size: 12.5, color: AppColors.inkMuted),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Selector OPC UA (4840) / S7comm (102) / EtherNet/IP (44818).
class TransportToggle extends StatelessWidget {
  const TransportToggle({
    super.key,
    required this.value,
    required this.onChanged,
  });

  final PlcTransport value;
  final ValueChanged<PlcTransport> onChanged;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: AppColors.surface,
        border: Border.all(color: AppColors.line),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        children: [
          for (final t in PlcTransport.values) ...[
            if (t != PlcTransport.values.first) const SizedBox(width: 4),
            Expanded(
              child: Semantics(
                button: true,
                selected: t == value,
                child: MouseRegion(
                  cursor: SystemMouseCursors.click,
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => onChanged(t),
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 150),
                      height: 38,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: t == value
                            ? AppColors.primary
                            : AppColors.primary.withValues(alpha: 0),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          '${t.label} (${t.defaultPort})',
                          softWrap: false,
                          style: AppText.sans(
                            size: 13.5,
                            weight: FontWeight.w600,
                            color: t == value
                                ? Colors.white
                                : AppColors.inkMuted,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// Campo de texto del formulario (mismo estilo que TextInputField, con
/// teclado numérico, contraseña y multilínea).
class FormInput extends StatelessWidget {
  const FormInput({
    super.key,
    this.label,
    required this.controller,
    this.hint,
    this.mono = false,
    this.digits = false,
    this.obscure = false,
    this.minLines,
    this.maxLines = 1,
    this.fontSize = 14,
    this.height = 40,
    this.error = false,
    this.keyboardType,
    this.onChanged,
    this.onSubmitted,
  });

  final String? label;
  final TextEditingController controller;
  final String? hint;
  final bool mono;
  final bool digits;
  final bool obscure;
  final int? minLines;
  final int maxLines;
  final double fontSize;
  final double height;
  final bool error;
  final TextInputType? keyboardType;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;

  static OutlineInputBorder _border(Color c, [double w = 1]) =>
      OutlineInputBorder(
        borderRadius: BorderRadius.circular(6),
        borderSide: BorderSide(color: c, width: w),
      );

  @override
  Widget build(BuildContext context) {
    final multi = maxLines > 1;
    final style = mono
        ? AppText.mono(size: fontSize)
        : AppText.sans(size: fontSize);
    final base = error ? AppColors.stop : AppColors.lineStrong;
    final input = TextField(
      controller: controller,
      onChanged: onChanged,
      onSubmitted: onSubmitted,
      style: style,
      obscureText: obscure,
      minLines: multi ? minLines : null,
      maxLines: multi ? maxLines : 1,
      keyboardType:
          keyboardType ??
          (digits
              ? TextInputType.number
              : (multi ? TextInputType.multiline : TextInputType.text)),
      inputFormatters: digits ? [FilteringTextInputFormatter.digitsOnly] : null,
      cursorColor: AppColors.primary,
      decoration: InputDecoration(
        isDense: true,
        filled: true,
        fillColor: AppColors.white,
        hintText: hint,
        hintStyle: style.copyWith(color: AppColors.inkFaint),
        contentPadding: EdgeInsets.symmetric(
          horizontal: 12,
          vertical: multi ? 12 : (height - fontSize * 1.4) / 2,
        ),
        enabledBorder: _border(base),
        border: _border(base),
        focusedBorder: _border(error ? AppColors.stop : AppColors.primary, 1.5),
      ),
    );
    if (label == null) return input;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [FieldLabel(label!), input],
    );
  }
}

class _ErrorText extends StatelessWidget {
  const _ErrorText(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(10),
    decoration: BoxDecoration(
      color: AppColors.stopSoft,
      borderRadius: BorderRadius.circular(6),
    ),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Icon(LucideIcons.triangleAlert, size: 15, color: AppColors.stop),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            text,
            style: AppText.sans(size: 12.5, color: AppColors.stopStrong),
          ),
        ),
      ],
    ),
  );
}

class _Spinner extends StatelessWidget {
  const _Spinner({this.color = AppColors.primary});
  final Color color;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: 14,
    height: 14,
    child: CircularProgressIndicator(strokeWidth: 2, color: color),
  );
}
