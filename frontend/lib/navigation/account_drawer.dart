import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../constants/app_colors.dart';
import '../localization/app_localizations.dart';
import '../patient/patients_list_page.dart';
import '../providers/login_provider.dart';
import '../widgets/custom_bottom_nav_bar.dart';

/// Uses the same retained destinations as the bottom bar. The directory is
/// a pushed page so Back returns to the previous tab, including draft forms.
class AccountDrawer extends StatelessWidget {
  const AccountDrawer({
    super.key,
    required this.currentIndex,
    required this.onSelectTab,
  });

  final int currentIndex;
  final ValueChanged<int> onSelectTab;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final l10n = context.l10n;
    final scaffold = Scaffold.of(context);
    const destinations = CustomBottomNavBar.options;

    Widget tab(int index) {
      final (key, icon, activeIcon) = destinations[index];
      final selected = index == currentIndex;
      return ListTile(
        key: ValueKey('drawer-tab-$index'),
        selected: selected,
        selectedTileColor: colors.primaryContainer,
        selectedColor: colors.onPrimaryContainer,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        leading: Icon(selected ? activeIcon : icon),
        trailing: selected ? const Icon(Icons.check_rounded, size: 20) : null,
        title: Text(
          l10n.tr(key),
          style: TextStyle(
            fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
          ),
        ),
        onTap: () {
          scaffold.closeDrawer();
          onSelectTab(index);
        },
      );
    }

    return Drawer(
      backgroundColor: AppColors.surface(context),
      surfaceTintColor: Colors.transparent,
      width: (MediaQuery.sizeOf(context).width - 48).clamp(0.0, 340.0),
      child: SafeArea(
        child: CustomScrollView(
          slivers: [
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(14, 14, 14, 8),
              sliver: SliverList.list(
                children: [
                  Padding(
                    padding: const EdgeInsets.only(left: 8, bottom: 24),
                    child: Row(
                      children: [
                        DecoratedBox(
                          decoration: BoxDecoration(
                            color: colors.primary,
                            borderRadius: BorderRadius.circular(14),
                          ),
                          child: Padding(
                            padding: const EdgeInsets.all(11),
                            child: Icon(
                              Icons.monitor_heart_outlined,
                              color: colors.onPrimary,
                            ),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Semantics(
                            header: true,
                            child: Text(
                              l10n.tr('app.name'),
                              style: const TextStyle(
                                fontSize: 22,
                                fontWeight: FontWeight.w800,
                                letterSpacing: -.5,
                              ),
                            ),
                          ),
                        ),
                        IconButton(
                          tooltip: MaterialLocalizations.of(
                            context,
                          ).closeButtonTooltip,
                          onPressed: scaffold.closeDrawer,
                          icon: const Icon(Icons.close_rounded),
                        ),
                      ],
                    ),
                  ),
                  tab(0),
                  ListTile(
                    key: const Key('drawer-patients'),
                    leading: const Icon(Icons.badge_outlined),
                    title: Text(l10n.tr('patients.title')),
                    trailing: const Icon(Icons.chevron_right_rounded, size: 20),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(16),
                    ),
                    onTap: () {
                      scaffold.closeDrawer();
                      Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => const PatientsListPage(),
                        ),
                      );
                    },
                  ),
                  for (var i = 1; i < destinations.length; i++) tab(i),
                ],
              ),
            ),
            SliverFillRemaining(
              hasScrollBody: false,
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Align(
                  alignment: Alignment.bottomCenter,
                  child: OutlinedButton.icon(
                    key: const Key('drawer-logout'),
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size.fromHeight(52),
                      foregroundColor: colors.error,
                      side: BorderSide(
                        color: colors.error.withValues(alpha: .45),
                      ),
                    ),
                    icon: const Icon(Icons.logout_rounded, size: 21),
                    label: Text(l10n.tr('drawer.logout')),
                    onPressed: () => showDialog<void>(
                      context: context,
                      builder: (_) => const _LogoutDialog(),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _LogoutDialog extends ConsumerStatefulWidget {
  const _LogoutDialog();

  @override
  ConsumerState<_LogoutDialog> createState() => _LogoutDialogState();
}

class _LogoutDialogState extends ConsumerState<_LogoutDialog> {
  bool _busy = false;
  bool _failed = false;

  Future<void> _submit() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _failed = false;
    });
    try {
      await ref.read(loginProvider.notifier).logout();
    } catch (_) {
      if (mounted) {
        setState(() {
          _busy = false;
          _failed = true;
        });
      }
      return;
    }
    if (!mounted) return;
    Navigator.of(context).pushNamedAndRemoveUntil('/login', (_) => false);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final colors = Theme.of(context).colorScheme;
    return PopScope(
      canPop: !_busy,
      child: AlertDialog(
        scrollable: true,
        icon: Icon(Icons.logout_rounded, color: colors.error),
        title: Text(l10n.tr('drawer.confirmLogout')),
        content: Semantics(
          liveRegion: true,
          child: Text(
            l10n.tr(_failed ? 'drawer.logoutFailed' : 'drawer.logoutHint'),
            textAlign: TextAlign.center,
            style: TextStyle(
              color: _failed ? colors.error : colors.onSurfaceVariant,
            ),
          ),
        ),
        actions: [
          TextButton(
            style: TextButton.styleFrom(foregroundColor: colors.primary),
            onPressed: _busy ? null : () => Navigator.pop(context),
            child: Text(l10n.tr('common.cancel')),
          ),
          FilledButton(
            key: const Key('confirm-logout'),
            style: FilledButton.styleFrom(
              backgroundColor: colors.error,
              foregroundColor: colors.onError,
            ),
            onPressed: _busy ? null : _submit,
            child: _busy
                ? SizedBox.square(
                    dimension: 20,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      semanticsLabel: l10n.tr('drawer.logout'),
                    ),
                  )
                : Text(l10n.tr('drawer.logout')),
          ),
        ],
      ),
    );
  }
}
