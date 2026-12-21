import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';

abstract final class GraninColors {
  static const canvas = Color(0xFFF7F6F0);
  static const card = Color(0xFFFFFEFA);
  static const filter = Color(0xFFE8ECDD);
  static const text = Color(0xFF202D24);
  static const secondary = Color(0xFF566257);
  static const border = Color(0xFFE2E4D9);
  static const forest = Color(0xFF253E31);
  static const lime = Color(0xFFDFEBA9);
  static const icon = Color(0xFF526448);
  static const monogram = Color(0xFFE9EFD5);
  static const completedProjectCard = Color(0xFFF8F9F1);
  static const completedProjectMonogram = Color(0xFFEDF0E3);
  static const completedProjectText = Color(0xFF526054);
  static const completedProjectSubtitle = Color(0xFF626F62);
  static const completedProjectIcon = Color(0xFF697569);
  static const onForest = Color(0xFFCFD9C9);
  static const onForestAction = Color(0xFFDEE8D9);
  static const chartBaseline = Color(0xFF617668);
  static const chartColumn = Color(0xFF93AD8B);
  static const chartLabel = Color(0xFFD8E0D3);
  static const chartActual = Color(0xFF76936D);
  static const weeklyLoadLow = Color(0xFFFFE186);
  static const weeklyLoadBalanced = Color(0xFFB4E2A6);
  static const weeklyLoadElevated = Color(0xFFFFB76D);
  static const weeklyLoadHigh = Color(0xFFFDA7AA);
  static const disabled = Color(0xFFE2E4D9);
  static const danger = Color(0xFFA5312C);
  static const dangerContainer = Color(0xFFF8E8E3);
}

const graninGutter = EdgeInsets.symmetric(horizontal: 24);
const graninBars = SystemUiOverlayStyle(
  statusBarColor: Colors.transparent,
  statusBarIconBrightness: Brightness.dark,
  systemNavigationBarColor: Colors.transparent,
  systemNavigationBarIconBrightness: Brightness.dark,
  systemNavigationBarContrastEnforced: false,
);

ThemeData graninTheme() {
  final base = ThemeData(
    colorScheme: const ColorScheme.light(
      primary: GraninColors.forest,
      onPrimary: GraninColors.lime,
      surface: GraninColors.card,
      onSurface: GraninColors.text,
      error: GraninColors.danger,
    ),
    scaffoldBackgroundColor: GraninColors.canvas,
    fontFamily: 'Noto Sans',
  );
  return base.copyWith(
    textTheme: base.textTheme.apply(
      bodyColor: GraninColors.text,
      displayColor: GraninColors.text,
    ),
  );
}

TextStyle heading(double size, {Color color = GraninColors.text}) => TextStyle(
  fontFamily: 'Montserrat',
  fontSize: size,
  fontWeight: FontWeight.w700,
  letterSpacing: size >= 36 ? -1.7 : -0.5,
  height: 1.15,
  color: color,
);

TextStyle body(
  double size, {
  FontWeight weight = FontWeight.w400,
  Color color = GraninColors.text,
}) => TextStyle(fontSize: size, fontWeight: weight, color: color, height: 1.42);

class GraninPage extends StatelessWidget {
  const GraninPage({
    required this.child,
    this.bottom,
    this.canPop = true,
    super.key,
  });

  final Widget child;
  final Widget? bottom;
  final bool canPop;

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: canPop,
    child: AnnotatedRegion<SystemUiOverlayStyle>(
      value: graninBars,
      child: Scaffold(
        body: SafeArea(bottom: bottom == null, child: child),
        bottomNavigationBar: bottom,
      ),
    ),
  );
}

class ScreenHeader extends StatelessWidget {
  const ScreenHeader(
    this.title, {
    this.trailing,
    this.titleSize = 27,
    this.titleMaxLines = 2,
    super.key,
  });

  final String title;
  final Widget? trailing;
  final double titleSize;
  final int? titleMaxLines;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 8),
    child: ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 48),
      child: LayoutBuilder(
        builder: (context, constraints) => Row(
          children: [
            GraninIconButton(
              label: 'Назад',
              icon: PhosphorIconsRegular.arrowLeft,
              onPressed: () => Navigator.of(context).maybePop(),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Semantics(
                header: true,
                child: Text(
                  title,
                  style: heading(titleSize),
                  maxLines: trailing == null ? titleMaxLines : 1,
                  overflow: trailing == null && titleMaxLines == null
                      ? TextOverflow.clip
                      : TextOverflow.ellipsis,
                ),
              ),
            ),
            if (trailing != null) ...[
              const SizedBox(width: 8),
              ConstrainedBox(
                constraints: BoxConstraints(
                  maxWidth: constraints.maxWidth * 0.5,
                ),
                child: trailing!,
              ),
            ],
          ],
        ),
      ),
    ),
  );
}

class GraninIconButton extends StatelessWidget {
  const GraninIconButton({
    required this.label,
    required this.icon,
    required this.onPressed,
    this.filled = false,
    super.key,
  });

  final String label;
  final IconData icon;
  final VoidCallback? onPressed;
  final bool filled;

  @override
  Widget build(BuildContext context) => IconButton(
    onPressed: onPressed,
    tooltip: label,
    icon: Icon(icon, size: 21),
    style: IconButton.styleFrom(
      minimumSize: const Size.square(48),
      fixedSize: const Size.square(48),
      foregroundColor: filled ? GraninColors.lime : GraninColors.text,
      backgroundColor: filled ? GraninColors.forest : GraninColors.card,
      disabledForegroundColor: GraninColors.secondary,
      disabledBackgroundColor: GraninColors.disabled,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      side: BorderSide(
        color: filled ? Colors.transparent : GraninColors.border,
      ),
    ),
  );
}

/// Labeled pill from the mockup: a header action or a project status mark.
class GraninPill extends StatelessWidget {
  const GraninPill({
    required this.label,
    required this.icon,
    this.onPressed,
    this.compact = false,
    super.key,
  });

  final String label;
  final IconData icon;
  final VoidCallback? onPressed;

  /// Status size (12 px label, 31 dp tall) instead of the 48 dp action.
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final color = compact ? GraninColors.secondary : GraninColors.text;
    final pill = Material(
      color: compact ? GraninColors.filter : GraninColors.card,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(compact ? 15 : 16),
        side: compact
            ? BorderSide.none
            : const BorderSide(color: GraninColors.border),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onPressed,
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: compact ? 31 : 48),
          child: Padding(
            padding: EdgeInsets.symmetric(horizontal: compact ? 10 : 12),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, size: 14, color: color),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: body(
                      compact ? 12 : 15,
                      weight: FontWeight.w700,
                      color: color,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    if (onPressed == null) {
      return Semantics(container: true, label: label, child: pill);
    }
    return Semantics(
      button: true,
      label: label,
      onTap: onPressed,
      excludeSemantics: true,
      child: pill,
    );
  }
}

class GraninCard extends StatelessWidget {
  const GraninCard({
    required this.child,
    this.onTap,
    this.padding = const EdgeInsets.all(16),
    this.radius = 18,
    this.color = GraninColors.card,
    this.borderColor,
    super.key,
  });

  final Widget child;
  final VoidCallback? onTap;
  final EdgeInsetsGeometry padding;
  final double radius;
  final Color color;
  final Color? borderColor;

  @override
  Widget build(BuildContext context) => Material(
    color: color,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(radius),
      side: BorderSide(
        color:
            borderColor ??
            (color == GraninColors.card
                ? GraninColors.border
                : Colors.transparent),
      ),
    ),
    clipBehavior: Clip.antiAlias,
    child: InkWell(
      onTap: onTap,
      child: Padding(padding: padding, child: child),
    ),
  );
}

class GraninButton extends StatelessWidget {
  const GraninButton(
    this.label, {
    required this.onPressed,
    this.icon,
    this.isDestructive = false,
    this.secondary = false,
    this.compact = false,
    super.key,
  });

  final String label;
  final VoidCallback? onPressed;
  final IconData? icon;
  final bool isDestructive;
  final bool secondary;
  final bool compact;

  @override
  Widget build(BuildContext context) => FilledButton(
    onPressed: onPressed,
    style: FilledButton.styleFrom(
      minimumSize: Size(0, compact || secondary || isDestructive ? 48 : 56),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      backgroundColor: isDestructive
          ? GraninColors.danger
          : secondary
          ? GraninColors.card
          : GraninColors.forest,
      foregroundColor: isDestructive
          ? Colors.white
          : secondary
          ? GraninColors.text
          : GraninColors.lime,
      disabledBackgroundColor: GraninColors.disabled,
      disabledForegroundColor: GraninColors.secondary,
      side: secondary ? const BorderSide(color: GraninColors.border) : null,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(compact ? 15 : 18),
      ),
      textStyle: body(compact ? 14 : 16, weight: FontWeight.w700).copyWith(
        letterSpacing: compact ? 0 : null,
        height: compact ? 1.5 : null,
      ),
    ),
    child: icon == null
        ? Text(label, textAlign: TextAlign.center)
        : Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 20),
              const SizedBox(width: 10),
              Flexible(child: Text(label, textAlign: TextAlign.center)),
            ],
          ),
  );
}

void showSaveError(BuildContext context, String message) {
  ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
}
