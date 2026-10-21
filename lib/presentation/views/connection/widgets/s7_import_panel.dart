import 'dart:async';
import 'dart:convert';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_text.dart';
import '../../../../data/api/api_exception.dart';
import '../../../../data/api/plc_api.dart';
import '../../../../data/models/plc_api_models.dart';
import '../../../widgets/app_checkbox.dart';
import '../../../widgets/field_label.dart';
import '../../../widgets/text_link.dart';
import 'add_plc_sheet.dart';

/// Resultado del panel: la lista `s7_tags` lista para `POST /plcs`.
class S7Selection {
  const S7Selection(this.s7Tags, this.count, this.problem);

  final String s7Tags;
  final int count;

  /// Qué falta (null = lista válida).
  final String? problem;

  bool get ready => problem == null && count > 0;

  static const empty = S7Selection(
    '',
    0,
    'Pegue las variables de TIA o suba los ficheros .db',
  );

  /// Edición sin tocar las variables: se conserva la lista del servidor.
  static const keep = S7Selection('', 0, null);
}

/// Variables de un PLC S7comm. Un S7-1200 no expone los nombres de sus
/// variables, así que se sacan del proyecto de TIA:
/// - pegando las filas del editor del DB, o
/// - subiendo los .db/.udt/.scl de «Generate source from blocks», o
/// - escribiendo la lista `nombre;DB;offset;TIPO` a mano.
/// `POST /siemens/importar` calcula los offsets (y, con la IP, el nº de DB).
class S7ImportPanel extends StatefulWidget {
  const S7ImportPanel({
    super.key,
    required this.api,
    required this.host,
    required this.rack,
    required this.slot,
    required this.onChanged,
    this.optional = false,
  });

  final PlcApi api;
  final String Function() host;
  final int Function() rack;
  final int Function() slot;
  final ValueChanged<S7Selection> onChanged;

  /// Edición: dejarlo vacío conserva la lista actual.
  final bool optional;

  @override
  State<S7ImportPanel> createState() => _S7ImportPanelState();
}

class _S7ImportPanelState extends State<S7ImportPanel> {
  bool _manual = false;

  // --- Desde TIA
  final _paste = TextEditingController();
  final List<TiaSource> _files = [];
  Timer? _debounce;
  int _request = 0;
  bool _importing = false;
  String? _importError;
  ImportResult? _result;
  final Map<int, Set<int>> _selected = {};
  final Map<int, TextEditingController> _dbs = {};

  // --- A mano
  final _manualText = TextEditingController();
  bool _validating = false;
  TagValidation? _validation;
  String? _validateError;

  @override
  void dispose() {
    _debounce?.cancel();
    _paste.dispose();
    _manualText.dispose();
    for (final c in _dbs.values) {
      c.dispose();
    }
    super.dispose();
  }

  // ------------------------------------------------------------ Resultado

  void _emit() => widget.onChanged(_compute());

  S7Selection _compute() {
    if (_manual) {
      final lines = _manualText.text
          .split('\n')
          .map((l) => l.trim())
          .where((l) => l.isNotEmpty && !l.startsWith('#'))
          .toList();
      if (lines.isEmpty) {
        return widget.optional ? S7Selection.keep : S7Selection.empty;
      }
      String? problem;
      if (_validating) {
        problem = 'Validando la lista…';
      } else if (_validation != null && !_validation!.ok) {
        problem = _validation!.errors.isNotEmpty
            ? _validation!.errors.first
            : 'La lista tiene errores';
      }
      return S7Selection(lines.join('\n'), lines.length, problem);
    }

    final r = _result;
    if (r == null || r.blocks.isEmpty) {
      if (_importing) return const S7Selection('', 0, 'Calculando…');
      return widget.optional ? S7Selection.keep : S7Selection.empty;
    }
    final lines = <String>[];
    String? problem;
    for (var i = 0; i < r.blocks.length; i++) {
      final b = r.blocks[i];
      final sel = (_selected[i] ?? const <int>{}).toList()..sort();
      if (sel.isEmpty) continue;
      if (b.optimized) {
        problem ??=
            '«${b.name}» tiene acceso optimizado: S7comm no puede leerlo';
      }
      final db = int.tryParse(_dbs[i]?.text.trim() ?? '');
      if (db == null || db <= 0) {
        problem ??= 'Falta el número de DB de «${b.name}»';
        continue;
      }
      for (final j in sel) {
        lines.add(b.tags[j].lineFor(db));
      }
    }
    if (lines.isEmpty && problem == null) {
      problem = 'Marque al menos una variable';
    }
    return S7Selection(lines.join('\n'), lines.length, problem);
  }

  // --------------------------------------------------------------- Importar

  List<TiaSource> get _sources => [
    if (_paste.text.trim().isNotEmpty) TiaSource('Pegado', _paste.text),
    ..._files,
  ];

  void _scheduleImport() {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 700), _import);
  }

  Future<void> _import() async {
    _debounce?.cancel();
    final sources = _sources;
    final id = ++_request;
    if (sources.isEmpty) {
      setState(() {
        _result = null;
        _importError = null;
        _importing = false;
      });
      _emit();
      return;
    }
    setState(() {
      _importing = true;
      _importError = null;
    });
    _emit();
    try {
      final r = await widget.api.importTia(
        sources,
        host: widget.host(),
        rack: widget.rack(),
        slot: widget.slot(),
      );
      if (!mounted || id != _request) return;
      // Conserva el nº de DB que el usuario ya escribió para un bloque.
      final typed = <String, String>{
        if (_result != null)
          for (var i = 0; i < _result!.blocks.length; i++)
            if ((_dbs[i]?.text.trim() ?? '').isNotEmpty)
              _result!.blocks[i].name: _dbs[i]!.text.trim(),
      };
      for (final c in _dbs.values) {
        c.dispose();
      }
      _dbs.clear();
      _selected.clear();
      for (var i = 0; i < r.blocks.length; i++) {
        final b = r.blocks[i];
        _dbs[i] = TextEditingController(
          text: b.db?.toString() ?? typed[b.name] ?? '',
        );
        _selected[i] = {for (var j = 0; j < b.tags.length; j++) j};
      }
      setState(() => _result = r);
    } on ApiException catch (e) {
      if (!mounted || id != _request) return;
      setState(() => _importError = e.message);
    } finally {
      if (mounted && id == _request) setState(() => _importing = false);
    }
    _emit();
  }

  Future<void> _pickFiles() async {
    final List<PlatformFile> files;
    try {
      files = await FilePicker.pickFiles(type: FileType.any);
    } catch (_) {
      setState(() => _importError = 'No se pudo abrir el selector de archivos.');
      return;
    }
    if (files.isEmpty) return;
    for (final f in files) {
      final bytes = await f.readAsBytes();
      var text = utf8.decode(bytes, allowMalformed: true);
      if (text.startsWith('﻿')) text = text.substring(1);
      _files.removeWhere((s) => s.name == f.name);
      _files.add(TiaSource(f.name, text));
    }
    if (!mounted) return;
    setState(() {});
    await _import();
  }

  // ------------------------------------------------------------- A mano

  void _scheduleValidate() {
    _debounce?.cancel();
    setState(() {
      _validation = null;
      _validateError = null;
    });
    _debounce = Timer(const Duration(milliseconds: 700), _validate);
    _emit();
  }

  Future<void> _validate() async {
    final text = _manualText.text.trim();
    final id = ++_request;
    if (text.isEmpty) {
      _emit();
      return;
    }
    setState(() => _validating = true);
    _emit();
    try {
      final v = await widget.api.validateTags(text);
      if (!mounted || id != _request) return;
      setState(() => _validation = v);
    } on ApiException catch (e) {
      // Si no se puede validar, POST /plcs lo validará igual.
      if (!mounted || id != _request) return;
      setState(() => _validateError = e.message);
    } finally {
      if (mounted && id == _request) setState(() => _validating = false);
    }
    _emit();
  }

  void _toggleMode() {
    _debounce?.cancel();
    _request++;
    setState(() {
      _manual = !_manual;
      _importing = false;
      _validating = false;
      // Al pasar a mano, se parte de lo que ya se calculó desde TIA.
      if (_manual && _manualText.text.trim().isEmpty) {
        final current = _tiaLinesText();
        if (current.isNotEmpty) _manualText.text = current;
      }
    });
    if (_manual && _manualText.text.trim().isNotEmpty) {
      _validate();
    } else {
      _emit();
    }
  }

  String _tiaLinesText() {
    final wasManual = _manual;
    _manual = false;
    final s = _compute().s7Tags;
    _manual = wasManual;
    return s;
  }

  // ---------------------------------------------------------------- UI

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.baseline,
          textBaseline: TextBaseline.alphabetic,
          children: [
            const Expanded(child: FieldLabel('Variables del PLC', bottom: 0)),
            TextLink(
              label: _manual ? 'Copiar desde TIA' : 'Escribir la lista a mano',
              size: 12.5,
              onTap: _toggleMode,
            ),
          ],
        ),
        const SizedBox(height: 8),
        if (widget.optional) ...[
          Text(
            'Déjelo vacío para conservar las variables que ya tiene el PLC.',
            style: AppText.sans(size: 12, color: AppColors.inkMuted),
          ),
          const SizedBox(height: 8),
        ],
        if (_manual) ..._manualUi() else ..._tiaUi(),
      ],
    );
  }

  List<Widget> _tiaUi() => [
    Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppColors.surface,
        border: Border.all(color: AppColors.line),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Copie las variables desde TIA Portal',
            style: AppText.sans(size: 13, weight: FontWeight.w600),
          ),
          const SizedBox(height: 6),
          for (final (i, step) in const [
            'Abra el DB en TIA (doble clic en «DB_Datos»).',
            'Clic en la primera variable, Ctrl+A y Ctrl+C.',
            'Péguelo aquí con Ctrl+V: la app saca nombres, tipos y direcciones.',
          ].indexed)
            Padding(
              padding: const EdgeInsets.only(top: 3),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: 18,
                    child: Text(
                      '${i + 1}.',
                      style: AppText.mono(size: 12.5, color: AppColors.primary),
                    ),
                  ),
                  Expanded(
                    child: Text(
                      step,
                      style: AppText.sans(size: 12.5, height: 1.35),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    ),
    const SizedBox(height: 10),
    FormInput(
      controller: _paste,
      hint: 'Pegue aquí las filas copiadas del DB…',
      mono: true,
      fontSize: 12.5,
      minLines: 4,
      maxLines: 8,
      onChanged: (_) => _scheduleImport(),
    ),
    const SizedBox(height: 10),
    _UploadBox(onTap: _pickFiles),
    if (_files.isNotEmpty) ...[
      const SizedBox(height: 8),
      Wrap(
        spacing: 6,
        runSpacing: 6,
        children: [
          for (final f in _files)
            InputChip(
              label: Text(f.name, style: AppText.mono(size: 12)),
              avatar: const Icon(LucideIcons.fileText, size: 14),
              backgroundColor: AppColors.surface,
              side: const BorderSide(color: AppColors.line),
              deleteIcon: const Icon(LucideIcons.x, size: 14),
              onDeleted: () {
                setState(() => _files.remove(f));
                _import();
              },
            ),
        ],
      ),
    ],
    const SizedBox(height: 8),
    Text(
      'Un S7-1200 no puede decir los nombres de sus variables por S7comm: están en el proyecto de TIA. Por eso se copian de allí; después el servidor lee los valores solo.',
      style: AppText.sans(size: 12, color: AppColors.inkMuted, height: 1.4),
    ),
    if (_importing) ...[
      const SizedBox(height: 12),
      const _Busy('Calculando direcciones…'),
    ],
    if (_importError != null) ...[
      const SizedBox(height: 12),
      _Notice(_importError!, error: true, onRetry: _import),
    ],
    if (_result != null) ...[
      for (final w in _result!.warnings) ...[
        const SizedBox(height: 10),
        _Notice(w),
      ],
      for (var i = 0; i < _result!.blocks.length; i++) ...[
        const SizedBox(height: 12),
        _BlockCard(
          block: _result!.blocks[i],
          db: _dbs[i]!,
          selected: _selected[i]!,
          onDbChanged: () {
            setState(() {});
            _emit();
          },
          onToggle: (j) {
            final s = _selected[i]!;
            setState(() => s.contains(j) ? s.remove(j) : s.add(j));
            _emit();
          },
          onAll: (all) {
            setState(() {
              _selected[i] = all
                  ? {for (var j = 0; j < _result!.blocks[i].tags.length; j++) j}
                  : <int>{};
            });
            _emit();
          },
        ),
      ],
      if (_result!.blocks.isNotEmpty &&
          widget.host().isNotEmpty &&
          _result!.blocks.any((b) => b.db == null)) ...[
        const SizedBox(height: 8),
        Align(
          alignment: Alignment.centerLeft,
          child: TextLink(
            label: 'Buscar el nº de DB en el PLC (${widget.host()})',
            size: 12.5,
            onTap: _import,
          ),
        ),
      ],
    ],
  ];

  List<Widget> _manualUi() => [
    Text(
      'Una variable por línea:  nombre;DB;offset;TIPO',
      style: AppText.sans(size: 12.5, color: AppColors.inkMuted),
    ),
    const SizedBox(height: 8),
    FormInput(
      controller: _manualText,
      hint:
          'Temperatura;DB1;0;REAL\nMotor_1;DB1;30.0;BOOL\nContador;DB1;32;DINT\nTexto;DB1;36;STRING[20]',
      mono: true,
      fontSize: 12.5,
      minLines: 6,
      maxLines: 12,
      onChanged: (_) => _scheduleValidate(),
    ),
    const SizedBox(height: 8),
    if (_validating)
      const _Busy('Validando la lista…')
    else if (_validateError != null)
      _Notice('No se pudo validar ahora ($_validateError). Se validará al agregar.')
    else if (_validation != null)
      _validation!.ok
          ? Row(
              children: [
                const Icon(
                  LucideIcons.circleCheck,
                  size: 15,
                  color: AppColors.run,
                ),
                const SizedBox(width: 6),
                Text(
                  '${_validation!.count ?? _compute().count} variables válidas',
                  style: AppText.sans(size: 12.5, color: AppColors.runStrong),
                ),
              ],
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final e in _validation!.errors.take(8))
                  Padding(
                    padding: const EdgeInsets.only(bottom: 4),
                    child: _Notice(e, error: true),
                  ),
                if (_validation!.errors.isEmpty)
                  const _Notice('La lista tiene errores.', error: true),
              ],
            ),
  ];
}

// ---------------------------------------------------------------------------
// Piezas
// ---------------------------------------------------------------------------

class _UploadBox extends StatelessWidget {
  const _UploadBox({required this.onTap});
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    child: MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
          decoration: BoxDecoration(
            border: Border.all(color: AppColors.lineStrong),
            borderRadius: BorderRadius.circular(6),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              const Icon(LucideIcons.upload, size: 16, color: AppColors.inkMuted),
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  'O suba ficheros .db / .udt / .scl de TIA («Generate source from blocks»)',
                  textAlign: TextAlign.center,
                  style: AppText.sans(size: 12.5, color: AppColors.inkMuted),
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

class _BlockCard extends StatelessWidget {
  const _BlockCard({
    required this.block,
    required this.db,
    required this.selected,
    required this.onDbChanged,
    required this.onToggle,
    required this.onAll,
  });

  final ImportBlock block;
  final TextEditingController db;
  final Set<int> selected;
  final VoidCallback onDbChanged;
  final ValueChanged<int> onToggle;
  final ValueChanged<bool> onAll;

  @override
  Widget build(BuildContext context) {
    final missingDb = (int.tryParse(db.text.trim()) ?? 0) <= 0;
    final all = selected.length == block.tags.length;
    return Container(
      decoration: BoxDecoration(
        border: Border.all(color: AppColors.line),
        borderRadius: BorderRadius.circular(8),
      ),
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  block.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppText.sans(size: 14, weight: FontWeight.w700),
                ),
              ),
              if (block.size != null) ...[
                Text(
                  '${block.size} B',
                  style: AppText.mono(size: 12, color: AppColors.inkMuted),
                ),
                const SizedBox(width: 10),
              ],
              Text(
                'DB nº',
                style: AppText.sans(size: 12, color: AppColors.inkMuted),
              ),
              const SizedBox(width: 6),
              SizedBox(
                width: 64,
                height: 32,
                child: TextField(
                  controller: db,
                  textAlign: TextAlign.center,
                  keyboardType: TextInputType.number,
                  inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                  onChanged: (_) => onDbChanged(),
                  style: AppText.mono(size: 13, weight: FontWeight.w600),
                  decoration: InputDecoration(
                    isDense: true,
                    hintText: '?',
                    contentPadding: const EdgeInsets.symmetric(vertical: 8),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(6),
                      borderSide: BorderSide(
                        color: missingDb ? AppColors.stop : AppColors.lineStrong,
                      ),
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(6),
                      borderSide: BorderSide(
                        color: missingDb ? AppColors.stop : AppColors.primary,
                        width: 1.5,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
          if (missingDb) ...[
            const SizedBox(height: 6),
            Text(
              'Escriba el número del DB (en TIA: «DB_Datos [DB1]» → 1).',
              style: AppText.sans(size: 12, color: AppColors.stop),
            ),
          ],
          if (block.optimized) ...[
            const SizedBox(height: 8),
            const _Notice(
              'Este DB tiene «Acceso optimizado al bloque»: S7comm no puede leerlo. En TIA: Propiedades del DB → Atributos → desmarque la opción y vuelva a cargar el PLC.',
              error: true,
            ),
          ],
          for (final w in block.warnings) ...[
            const SizedBox(height: 6),
            _Notice(w),
          ],
          const SizedBox(height: 8),
          Row(
            children: [
              Text(
                '${selected.length}/${block.tags.length}',
                style: AppText.mono(size: 12, color: AppColors.inkMuted),
              ),
              const Spacer(),
              if (block.tags.isNotEmpty)
                TextLink(
                  label: all ? 'Quitar todas' : 'Marcar todas',
                  size: 12.5,
                  onTap: () => onAll(!all),
                ),
            ],
          ),
          const SizedBox(height: 6),
          if (block.tags.isEmpty)
            Text(
              'No se encontraron variables en este bloque.',
              style: AppText.sans(size: 12.5, color: AppColors.inkMuted),
            )
          else
            Container(
              constraints: const BoxConstraints(maxHeight: 260),
              decoration: BoxDecoration(
                color: AppColors.surface,
                borderRadius: BorderRadius.circular(6),
              ),
              child: ListView.builder(
                shrinkWrap: true,
                padding: const EdgeInsets.symmetric(vertical: 4),
                itemCount: block.tags.length,
                itemBuilder: (context, j) {
                  final t = block.tags[j];
                  final on = selected.contains(j);
                  return InkWell(
                    onTap: () => onToggle(j),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 2,
                      ),
                      child: Row(
                        children: [
                          AppCheckbox(
                            checked: on,
                            onChanged: () => onToggle(j),
                            semanticLabel: t.name,
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              t.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: AppText.mono(
                                size: 12.5,
                                color: on ? AppColors.ink : AppColors.inkFaint,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Text(
                            t.typeLabel,
                            style: AppText.mono(
                              size: 11.5,
                              color: AppColors.inkMuted,
                            ),
                          ),
                          SizedBox(
                            width: 52,
                            child: Text(
                              t.address,
                              textAlign: TextAlign.right,
                              style: AppText.mono(size: 12),
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
        ],
      ),
    );
  }
}

class _Busy extends StatelessWidget {
  const _Busy(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      const SizedBox(
        width: 14,
        height: 14,
        child: CircularProgressIndicator(
          strokeWidth: 2,
          color: AppColors.primary,
        ),
      ),
      const SizedBox(width: 8),
      Text(text, style: AppText.sans(size: 12.5, color: AppColors.inkMuted)),
    ],
  );
}

class _Notice extends StatelessWidget {
  const _Notice(this.text, {this.error = false, this.onRetry});

  final String text;
  final bool error;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(10),
    decoration: BoxDecoration(
      color: error ? AppColors.stopSoft : AppColors.pauseSoft,
      borderRadius: BorderRadius.circular(6),
    ),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(
          error ? LucideIcons.triangleAlert : LucideIcons.info,
          size: 15,
          color: error ? AppColors.stop : AppColors.pauseStrong,
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            text,
            style: AppText.sans(
              size: 12.5,
              color: error ? AppColors.stopStrong : AppColors.pauseStrong,
            ),
          ),
        ),
        if (onRetry != null) ...[
          const SizedBox(width: 8),
          TextLink(label: 'Reintentar', size: 12.5, onTap: onRetry!),
        ],
      ],
    ),
  );
}
