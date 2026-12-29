import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../theme.dart';
import '../../utils/format.dart';
import '../../widgets/common.dart';

Future<bool> showAdminConfirmDialog(
  BuildContext context, {
  required String title,
  required String message,
  String confirmLabel = '确定',
  bool destructive = false,
}) async {
  final result = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(title),
      content: Text(message),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: const Text('取消'),
        ),
        FilledButton(
          style: destructive
              ? FilledButton.styleFrom(
                  backgroundColor: context.appColors.clay,
                  foregroundColor: readableOnColor(context.appColors.clay),
                )
              : null,
          onPressed: () => Navigator.of(context).pop(true),
          child: Text(confirmLabel),
        ),
      ],
    ),
  );
  return result == true;
}

Future<void> showAdminTextDialog(
  BuildContext context, {
  required String title,
  required String text,
  String? subtitle,
}) async {
  await showDialog<void>(
    context: context,
    builder: (dialogContext) {
      return AlertDialog(
        title: Text(title),
        content: SizedBox(
          width: 680,
          height: 460,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              if (subtitle != null && subtitle.isNotEmpty) ...<Widget>[
                Text(
                  subtitle,
                  style: TextStyle(
                    fontSize: 12,
                    color: context.appColors.muted,
                    height: 1.4,
                  ),
                ),
                const SizedBox(height: 10),
              ],
              Expanded(
                child: Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: context.appColors.fog,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: context.appColors.line),
                  ),
                  child: SingleChildScrollView(
                    child: SelectableText(
                      text,
                      style: TextStyle(
                        fontFamily: 'monospace',
                        fontSize: 11.5,
                        height: 1.45,
                        color: context.appColors.inkSoft,
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Text(
                '共 ${text.length} 个字符 · ${formatBytes(text.length)}',
                style: TextStyle(
                  fontSize: 11,
                  color: context.appColors.mutedLight,
                ),
              ),
            ],
          ),
        ),
        actions: <Widget>[
          TextButton.icon(
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: text));
              if (dialogContext.mounted) {
                ScaffoldMessenger.maybeOf(
                  dialogContext,
                )?.showSnackBar(const SnackBar(content: Text('已复制到剪贴板')));
              }
            },
            icon: const Icon(Icons.copy_rounded, size: 17),
            label: const Text('复制内容'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('关闭'),
          ),
        ],
      );
    },
  );
}

Future<void> copyTextWithToast(
  BuildContext context,
  String text, {
  String message = '已复制到剪贴板',
}) async {
  await Clipboard.setData(ClipboardData(text: text));
  if (!context.mounted) return;
  ScaffoldMessenger.maybeOf(
    context,
  )?.showSnackBar(SnackBar(content: Text(message)));
}

class AdminSubHeader extends StatelessWidget {
  const AdminSubHeader({
    super.key,
    required this.title,
    this.subtitle,
    this.trailing,
  });

  final String title;
  final String? subtitle;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: <Widget>[
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(
                title,
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w800,
                  color: context.appColors.ink,
                ),
              ),
              if (subtitle != null && subtitle!.isNotEmpty) ...<Widget>[
                const SizedBox(height: 2),
                Text(
                  subtitle!,
                  style: TextStyle(
                    fontSize: 12,
                    color: context.appColors.muted,
                    height: 1.4,
                  ),
                ),
              ],
            ],
          ),
        ),
        if (trailing != null) ...<Widget>[const SizedBox(width: 10), trailing!],
      ],
    );
  }
}

class AdminEmptyHint extends StatelessWidget {
  const AdminEmptyHint({super.key, required this.message, this.icon});

  final String message;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 16),
      decoration: BoxDecoration(
        color: context.appColors.fog,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: <Widget>[
          Icon(
            icon ?? Icons.info_outline_rounded,
            size: 19,
            color: context.appColors.mutedLight,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              message,
              style: TextStyle(
                fontSize: 12.5,
                color: context.appColors.muted,
                height: 1.45,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class AdminStatusPill extends StatelessWidget {
  const AdminStatusPill({
    super.key,
    required this.label,
    this.tone = AdminTone.neutral,
  });

  final String label;
  final AdminTone tone;

  @override
  Widget build(BuildContext context) {
    final (Color fg, Color bg) = switch (tone) {
      AdminTone.success => (context.appColors.jade, context.appColors.jadeSoft),
      AdminTone.warning => (context.appColors.amberDeep, context.appColors.amberSoft),
      AdminTone.error => (context.appColors.clay, context.appColors.claySoft),
      AdminTone.neutral => (context.appColors.muted, context.appColors.fogDeep),
    };
    return PillBadge(
      label: label,
      foreground: fg,
      background: bg,
      compact: true,
    );
  }
}

enum AdminTone { neutral, success, warning, error }

class AdminInfoNote extends StatelessWidget {
  const AdminInfoNote({super.key, required this.message, this.icon});

  final String message;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.only(top: 1),
          child: Icon(
            icon ?? Icons.info_outline_rounded,
            size: 15,
            color: context.appColors.mutedLight,
          ),
        ),
        const SizedBox(width: 7),
        Expanded(
          child: Text(
            message,
            style: TextStyle(
              fontSize: 11.5,
              color: context.appColors.muted,
              height: 1.45,
            ),
          ),
        ),
      ],
    );
  }
}

/// Web `.field` label/hint wrapper.
class AdminField extends StatelessWidget {
  const AdminField({
    super.key,
    required this.label,
    required this.child,
    this.hint,
    this.labelTrailing,
  });

  final String label;
  final Widget child;
  final String? hint;
  final Widget? labelTrailing;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Row(
          children: <Widget>[
            Expanded(
              child: Text(
                label,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  color: context.appColors.inkSoft,
                  height: 1.35,
                ),
              ),
            ),
            if (labelTrailing != null) ...<Widget>[
              const SizedBox(width: 8),
              labelTrailing!,
            ],
          ],
        ),
        const SizedBox(height: 7),
        child,
        if (hint != null && hint!.trim().isNotEmpty) ...<Widget>[
          const SizedBox(height: 6),
          AdminHintText(hint!),
        ],
      ],
    );
  }
}

class AdminHintText extends StatelessWidget {
  const AdminHintText(this.text, {super.key, this.style});

  final String text;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) {
    return Text(
      text,
      style:
          style ??
          TextStyle(fontSize: 11.5, color: context.appColors.muted, height: 1.55),
    );
  }
}

/// Responsive two-column grid matching the web `.form-grid`.
class AdminFormGrid extends StatelessWidget {
  const AdminFormGrid({
    super.key,
    required this.children,
    this.columnWidth = 560,
    this.spacing = 18,
    this.runSpacing = 16,
  });

  final List<Widget> children;
  final double columnWidth;
  final double spacing;
  final double runSpacing;

  @override
  Widget build(BuildContext context) {
    if (children.isEmpty) return const SizedBox.shrink();
    return LayoutBuilder(
      builder: (context, constraints) {
        final wide = constraints.maxWidth >= columnWidth;
        final itemWidth = wide
            ? (constraints.maxWidth - spacing) / 2
            : constraints.maxWidth;
        return Wrap(
          spacing: spacing,
          runSpacing: runSpacing,
          children: <Widget>[
            for (final child in children)
              SizedBox(width: itemWidth, child: child),
          ],
        );
      },
    );
  }
}

class AdminTabItem<T> {
  const AdminTabItem({required this.value, required this.label});

  final T value;
  final String label;
}

/// Web `.voice-plugin-tabs` (pills with a bottom rule) and
/// `.voice-plugin-subtabs` (fog container with rounded pills).
class AdminPillTabs<T> extends StatelessWidget {
  const AdminPillTabs({
    super.key,
    required this.items,
    required this.value,
    required this.onChanged,
    this.subtabs = false,
    this.padding,
  });

  final List<AdminTabItem<T>> items;
  final T value;
  final ValueChanged<T> onChanged;
  final bool subtabs;
  final EdgeInsetsGeometry? padding;

  @override
  Widget build(BuildContext context) {
    final pills = Wrap(
      spacing: subtabs ? 4 : 6,
      runSpacing: subtabs ? 4 : 6,
      children: <Widget>[
        for (final item in items)
          _AdminPillTab(
            label: item.label,
            selected: item.value == value,
            subtab: subtabs,
            onTap: () => onChanged(item.value),
          ),
      ],
    );
    if (subtabs) {
      return Container(
        padding: padding ?? const EdgeInsets.all(4),
        decoration: BoxDecoration(
          color: context.appColors.fog,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: context.appColors.line),
        ),
        child: pills,
      );
    }
    return Container(
      padding: padding ?? const EdgeInsets.only(bottom: 12),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: context.appColors.line)),
      ),
      child: pills,
    );
  }
}

class _AdminPillTab extends StatelessWidget {
  const _AdminPillTab({
    required this.label,
    required this.selected,
    required this.subtab,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final bool subtab;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final radius = subtab ? 8.0 : 999.0;
    return Material(
      color: selected ? context.appColors.jadeSoft : Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(radius),
        side: BorderSide(color: selected ? context.appColors.line : Colors.transparent),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(radius),
        hoverColor: context.appColors.fog,
        onTap: onTap,
        child: Padding(
          padding: EdgeInsets.symmetric(
            horizontal: subtab ? 10 : 12,
            vertical: subtab ? 5 : 7,
          ),
          child: Text(
            label,
            style: TextStyle(
              fontSize: subtab ? 11.5 : 12,
              fontWeight: FontWeight.w600,
              color: selected ? context.appColors.pine700 : context.appColors.muted,
              height: 1.4,
            ),
          ),
        ),
      ),
    );
  }
}

/// Web `.toggle-field`: bordered card with a checkbox and two-line copy.
class AdminToggleField extends StatelessWidget {
  const AdminToggleField({
    super.key,
    required this.title,
    required this.subtitle,
    required this.value,
    required this.onChanged,
  });

  final String title;
  final String subtitle;
  final bool value;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    final enabled = onChanged != null;
    return Material(
      color: context.appColors.paper.withValues(alpha: 0.78),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: context.appColors.line),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onChanged == null ? null : () => onChanged!(!value),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Padding(
                padding: const EdgeInsets.only(top: 1),
                child: SizedBox(
                  width: 22,
                  height: 22,
                  child: Checkbox(
                    value: value,
                    onChanged: onChanged == null
                        ? null
                        : (checked) => onChanged!(checked ?? false),
                    visualDensity: VisualDensity.compact,
                    materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    activeColor: context.appColors.pine700,
                    side: BorderSide(
                      color: enabled ? context.appColors.lineStrong : context.appColors.line,
                      width: 1.5,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Text(
                      title,
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        color: context.appColors.ink,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      subtitle,
                      style: TextStyle(
                        fontSize: 11.5,
                        color: context.appColors.muted,
                        height: 1.6,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class AdminInlineError extends StatelessWidget {
  const AdminInlineError(this.message, {super.key});

  final String message;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Text(
        message,
        style: TextStyle(
          fontSize: 12,
          color: context.appColors.clay,
          height: 1.5,
        ),
      ),
    );
  }
}

class AdminSavedNotice extends StatelessWidget {
  const AdminSavedNotice(this.message, {super.key});

  final String message;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: BoxDecoration(
        color: context.appColors.jadeSoft,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        message,
        style: TextStyle(
          fontSize: 11.5,
          fontWeight: FontWeight.w600,
          color: context.appColors.pine700,
          height: 1.4,
        ),
      ),
    );
  }
}

class AdminSubSectionTitle extends StatelessWidget {
  const AdminSubSectionTitle(this.title, {super.key});

  final String title;

  @override
  Widget build(BuildContext context) {
    return Text(
      title,
      style: TextStyle(
        fontSize: 13,
        fontWeight: FontWeight.w700,
        color: context.appColors.ink,
        height: 1.4,
      ),
    );
  }
}

/// Dashed-looking bordered card used for plugin rows / nested forms, matching
/// the web `.plugin-card` and `.voice-plugin-group-form` surfaces.
class AdminNestedPanel extends StatelessWidget {
  const AdminNestedPanel({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(12),
    this.radius = 12,
    this.dashed = false,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final double radius;
  final bool dashed;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: padding,
      decoration: BoxDecoration(
        color: dashed
            ? context.appColors.paper.withValues(alpha: 0.78)
            : context.appColors.paperStrong,
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(
          color: dashed ? context.appColors.lineStrong : context.appColors.line,
        ),
      ),
      child: child,
    );
  }
}

/// Web `.field-error`-style alert without a heavy banner card.
class AdminFieldErrorText extends StatelessWidget {
  const AdminFieldErrorText(this.message, {super.key, this.padding});

  final String message;
  final EdgeInsetsGeometry? padding;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: padding ?? const EdgeInsets.only(top: 10),
      child: Text(
        message,
        style: TextStyle(
          fontSize: 12,
          color: context.appColors.clay,
          height: 1.55,
        ),
      ),
    );
  }
}
