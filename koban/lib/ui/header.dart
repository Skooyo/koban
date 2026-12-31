import 'package:material_ui/material_ui.dart';

import '../theme/koban_theme.dart';
import '../theme/tokens.dart';

/// The plain teal header of a screen: the title, a status line and at most one action.
/// A pushed screen starts with Back. A tab sets [back] to false and has a bigger title.
///
/// Put it first in the screen's column or list. It pads itself for the status bar from
/// [MediaQuery.paddingOf], so do not put it in a top [SafeArea]. Screen readers read the
/// title as a header. Content that follows needs its own top gap (16 px).
class KobanHeader extends StatelessWidget {
  const KobanHeader({
    super.key,
    required this.title,
    this.back = true,
    this.leading,
    this.detail,
    this.detailDot,
    this.action,
  });

  final String title;

  /// True shows a back button before the title. It pops as the system Back does.
  final bool back;

  /// Shown before the title when there is no back button, such as the coin on Home.
  final Widget? leading;

  /// A quiet second line, such as "Tracking on".
  final String? detail;

  /// A small status dot before [detail]. The words say the same, so color is not the only sign.
  final Color? detailDot;

  /// The one widget at the end of the row. Use a [SceneIconButton] for an icon.
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    return ColoredBox(
      color: SceneColors.of(context).band,
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          back ? 12 : 20,
          MediaQuery.paddingOf(context).top + (back ? KobanSpace.s8 : 12),
          20,
          back ? KobanSpace.s8 : 12,
        ),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48),
          child: Row(
            children: [
              if (back) ...[
                SceneIconButton(
                  icon: Icons.arrow_back,
                  tooltip: MaterialLocalizations.of(context).backButtonTooltip,
                  onPressed: () => Navigator.maybePop(context),
                ),
                const SizedBox(width: KobanSpace.s8),
              ] else if (leading != null) ...[
                leading!,
                const SizedBox(width: KobanSpace.s12),
              ],
              Expanded(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Semantics(
                      header: true,
                      // The short name of a tab shrinks to fit. A longer title wraps.
                      child: back
                          ? Text(
                              title,
                              style: text.titleLarge!.copyWith(
                                color: scheme.onSurface,
                              ),
                            )
                          : FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text(
                                title,
                                style: text.headlineSmall!.copyWith(
                                  color: scheme.onSurface,
                                ),
                              ),
                            ),
                    ),
                    if (detail != null)
                      Row(
                        children: [
                          if (detailDot != null) ...[
                            Container(
                              width: 8,
                              height: 8,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: detailDot,
                              ),
                            ),
                            const SizedBox(width: 6),
                          ],
                          Flexible(
                            child: Text(
                              detail!,
                              style: text.bodyMedium!.copyWith(
                                color: scheme.onSurfaceVariant,
                              ),
                            ),
                          ),
                        ],
                      ),
                  ],
                ),
              ),
              if (action != null) ...[
                const SizedBox(width: KobanSpace.s12),
                action!,
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// A round icon button for the title row of a [KobanHeader], such as Settings.
/// The target is 48 dp. [tooltip] is the screen reader label too.
class SceneIconButton extends StatelessWidget {
  const SceneIconButton({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onPressed,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return IconButton(
      icon: Icon(icon),
      tooltip: tooltip,
      onPressed: onPressed,
      style: IconButton.styleFrom(
        backgroundColor: scheme.surfaceContainer.withValues(alpha: 0.7),
        foregroundColor: scheme.onSurface,
        minimumSize: const Size(48, 48),
      ),
    );
  }
}
