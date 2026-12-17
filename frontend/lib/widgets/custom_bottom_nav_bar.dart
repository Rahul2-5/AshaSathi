import 'package:flutter/material.dart';
import 'package:frontend/constants/app_colors.dart';
import 'package:frontend/localization/app_localizations.dart';

class CustomBottomNavBar extends StatelessWidget {
  const CustomBottomNavBar({
    super.key,
    required this.currentIndex,
    this.onDestinationSelected,
  });

  final int currentIndex;
  final ValueChanged<int>? onDestinationSelected;

  static const options = <(String, IconData, IconData)>[
    ('nav.dashboard', Icons.home_outlined, Icons.home_rounded),
    ('nav.addPatient', Icons.person_add_alt_1_outlined, Icons.person_add_alt_1),
    ('nav.family', Icons.groups_outlined, Icons.groups_rounded),
    (
      'nav.phcPortal',
      Icons.insert_chart_outlined_rounded,
      Icons.insert_chart_rounded,
    ),
  ];

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final l10n = context.l10n;
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(22),
      side: BorderSide(color: AppColors.border(context)),
    );
    return SafeArea(
      top: false,
      minimum: const EdgeInsets.fromLTRB(8, 4, 8, 6),
      child: Material(
        color: AppColors.surface(context),
        shape: shape,
        clipBehavior: Clip.antiAlias,
        child: Row(
          children: [
            for (var index = 0; index < options.length; index++)
              Expanded(
                child: Builder(
                  builder: (context) {
                    final (key, idleIcon, activeIcon) = options[index];
                    final selected = index == currentIndex;
                    final label = l10n.tr(key);
                    void activate() {
                      if (currentIndex == index) return;
                      if (onDestinationSelected case final select?) {
                        select(index);
                      } else {
                        Navigator.of(
                          context,
                          rootNavigator: true,
                        ).pushNamedAndRemoveUntil(
                          '/main',
                          (_) => false,
                          arguments: index,
                        );
                      }
                    }

                    return Tooltip(
                      message: label,
                      excludeFromSemantics: true,
                      child: Semantics(
                        button: true,
                        selected: selected,
                        label: label,
                        onTap: activate,
                        excludeSemantics: true,
                        child: InkWell(
                          key: ValueKey('nav-$index'),
                          onTap: activate,
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(minHeight: 62),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                vertical: 6,
                                horizontal: 3,
                              ),
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  DecoratedBox(
                                    decoration: ShapeDecoration(
                                      color: selected
                                          ? colors.primaryContainer
                                          : Colors.transparent,
                                      shape: const StadiumBorder(),
                                    ),
                                    child: Padding(
                                      padding: const EdgeInsets.symmetric(
                                        vertical: 3,
                                        horizontal: 10,
                                      ),
                                      child: Icon(
                                        selected ? activeIcon : idleIcon,
                                        size: 22,
                                        color: selected
                                            ? colors.onPrimaryContainer
                                            : colors.onSurfaceVariant,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(height: 3),
                                  Text(
                                    label,
                                    textAlign: TextAlign.center,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 11,
                                      height: 1.15,
                                      fontWeight: selected
                                          ? FontWeight.w800
                                          : FontWeight.w600,
                                      color: selected
                                          ? colors.primary
                                          : colors.onSurfaceVariant,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
          ],
        ),
      ),
    );
  }
}
