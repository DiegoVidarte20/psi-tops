import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import '../../core/responsive/breakpoints.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_text.dart';
import 'field_label.dart';

/// Como [SelectField] pero para listas largas (p. ej. 500 variables): al
/// tocarlo abre una ventana (web) u hoja desde abajo (celular) con un
/// buscador y la lista con alto limitado y scroll.
/// La primera opción (p. ej. "Todas las variables") siempre queda arriba.
class SearchSelectField<T> extends StatelessWidget {
  const SearchSelectField({
    super.key,
    this.label,
    required this.value,
    required this.options,
    required this.onChanged,
    this.searchHint = 'Buscar…',
    this.title,
    this.compact = false,
  });

  final String? label;
  final T value;
  final Map<T, String> options;
  final ValueChanged<T> onChanged;
  final String searchHint;

  /// Título de la ventana (por defecto, [label]).
  final String? title;
  final bool compact;

  Future<void> _open(BuildContext context) async {
    final phone = !context.isSm;
    final picker = _Picker<T>(
      title: title ?? label ?? 'Elegir',
      value: value,
      options: options,
      searchHint: searchHint,
    );
    final T? r = phone
        ? await showModalBottomSheet<T>(
            context: context,
            isScrollControlled: true,
            useSafeArea: true,
            backgroundColor: AppColors.white,
            shape: const RoundedRectangleBorder(
              borderRadius: BorderRadius.vertical(top: Radius.circular(14)),
            ),
            builder: (c) => ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: MediaQuery.sizeOf(c).height * 0.8,
              ),
              child: picker,
            ),
          )
        : await showDialog<T>(
            context: context,
            builder: (c) => Dialog(
              backgroundColor: AppColors.white,
              surfaceTintColor: Colors.transparent,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  maxWidth: 440,
                  maxHeight: MediaQuery.sizeOf(c).height * 0.7,
                ),
                child: picker,
              ),
            ),
          );
    if (r != null && r != value) onChanged(r);
  }

  @override
  Widget build(BuildContext context) {
    final style = AppText.sans(size: compact ? 13 : 14, color: AppColors.ink);
    final box = Semantics(
      button: true,
      label: label,
      value: options[value],
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => _open(context),
          child: Container(
            height: compact ? 32 : 40,
            padding: const EdgeInsets.only(left: 12, right: 10),
            decoration: BoxDecoration(
              color: AppColors.white,
              border: Border.all(color: AppColors.lineStrong),
              borderRadius: BorderRadius.circular(6),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    options[value] ?? '',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: style,
                  ),
                ),
                const SizedBox(width: 8),
                const Icon(
                  LucideIcons.chevronDown,
                  size: 16,
                  color: AppColors.ink,
                ),
              ],
            ),
          ),
        ),
      ),
    );
    if (label == null) return box;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [FieldLabel(label!), box],
    );
  }
}

class _Picker<T> extends StatefulWidget {
  const _Picker({
    required this.title,
    required this.value,
    required this.options,
    required this.searchHint,
  });

  final String title;
  final T value;
  final Map<T, String> options;
  final String searchHint;

  @override
  State<_Picker<T>> createState() => _PickerState<T>();
}

class _PickerState<T> extends State<_Picker<T>> {
  final _q = TextEditingController();

  @override
  void dispose() {
    _q.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final all = widget.options.entries.toList();
    final first = all.isEmpty ? null : all.first; // "Todas…"
    final q = _q.text.trim().toLowerCase();
    final rest = all.skip(1).where(
      (e) => q.isEmpty || e.value.toLowerCase().contains(q),
    );
    final shown = [?first, ...rest];

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 8, 6),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  widget.title,
                  style: AppText.sans(size: 16, weight: FontWeight.w700),
                ),
              ),
              Text(
                q.isEmpty
                    ? '${all.length - 1}'
                    : '${rest.length} de ${all.length - 1}',
                style: AppText.mono(size: 12, color: AppColors.inkMuted),
              ),
              IconButton(
                tooltip: 'Cerrar',
                onPressed: () => Navigator.of(context).pop(),
                icon: const Icon(LucideIcons.x, size: 18),
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
          child: TextField(
            key: const ValueKey('search-select-q'),
            controller: _q,
            autofocus: context.isSm, // en celular no abre el teclado solo
            onChanged: (_) => setState(() {}),
            style: AppText.sans(size: 14),
            decoration: InputDecoration(
              isDense: true,
              hintText: widget.searchHint,
              hintStyle: AppText.sans(size: 14, color: AppColors.inkFaint),
              prefixIcon: const Icon(LucideIcons.search, size: 16),
              contentPadding: const EdgeInsets.symmetric(vertical: 10),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(6),
                borderSide: const BorderSide(color: AppColors.lineStrong),
              ),
            ),
          ),
        ),
        const Divider(height: 1, color: AppColors.line),
        Flexible(
          child: shown.length <= 1 && q.isNotEmpty
              ? Padding(
                  padding: const EdgeInsets.all(24),
                  child: Text(
                    'Nada coincide con «${_q.text.trim()}».',
                    textAlign: TextAlign.center,
                    style: AppText.sans(size: 13, color: AppColors.inkMuted),
                  ),
                )
              : ListView.builder(
                  shrinkWrap: true,
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  itemCount: shown.length,
                  itemBuilder: (c, i) {
                    final e = shown[i];
                    final on = e.key == widget.value;
                    return InkWell(
                      onTap: () => Navigator.of(context).pop(e.key),
                      child: Container(
                        constraints: const BoxConstraints(minHeight: 44),
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                        color: on ? AppColors.primarySoft : null,
                        alignment: Alignment.centerLeft,
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(
                                e.value,
                                style: AppText.sans(
                                  size: 14,
                                  weight: on ? FontWeight.w600 : FontWeight.w400,
                                  color: on
                                      ? AppColors.primaryStrong
                                      : AppColors.ink,
                                ),
                              ),
                            ),
                            if (on)
                              const Icon(
                                LucideIcons.check,
                                size: 16,
                                color: AppColors.primary,
                              ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }
}
