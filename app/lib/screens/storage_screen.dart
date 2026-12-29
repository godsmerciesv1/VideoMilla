import 'package:flutter/widgets.dart';
import 'package:videomilla/app_scope.dart';
import 'package:videomilla/core/theme/app_theme.dart';
import 'package:videomilla/core/tokens/icons.dart';
import 'package:videomilla/l10n/app_localizations.dart';
import 'package:videomilla/screens/home_screen.dart';
import 'package:videomilla/screens/screen_scaffold.dart';
import 'package:videomilla/utils/formatters.dart';
import 'package:videomilla/widgets/app_dialog.dart';
import 'package:videomilla/widgets/app_row.dart';
import 'package:videomilla/widgets/empty_state.dart';

/// What each video takes up, and delete (blueprint F218).
class StorageScreen extends StatefulWidget {
  const StorageScreen({super.key});

  @override
  State<StorageScreen> createState() => _StorageScreenState();
}

class _StorageScreenState extends State<StorageScreen> {
  bool _loaded = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_loaded) return;
    _loaded = true;
    AppScope.of(context).projects.load();
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final l = AppLocalizations.of(context);
    final t = AppTheme.of(context);
    return ListenableBuilder(
      listenable: app.projects.view,
      builder: (context, _) {
        final v = app.projects.view.value;
        final total = v.sizes.values.fold<int>(0, (a, b) => a + b);
        return ScreenScaffold(
          title: l.storageTitle,
          body: v.projects.isEmpty
              ? EmptyState(icon: AppIconAlias.download, title: l.homeEmptyTitle)
              : ScreenList(children: <Widget>[
                  Text(formatFileSize(total), style: t.text.title1),
                  for (final p in v.projects)
                    AppRow(
                      label: HomeScreen.titleOf(p, l),
                      value: formatFileSize(v.sizes[p.id] ?? 0),
                      leading: AppIconAlias.delete,
                      chevron: false,
                      onTap: () async {
                        if (await showAppConfirm(context, title: l.actionDelete, message: l.storageDeleteBody, confirmLabel: l.actionDelete, cancelLabel: l.actionCancel, destructive: true)) {
                          await app.projects.delete(p.id);
                        }
                      },
                    ),
                ]),
        );
      },
    );
  }
}
