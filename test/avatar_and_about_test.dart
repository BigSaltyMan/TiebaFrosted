import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tieba_frosted/data/models.dart';
import 'package:tieba_frosted/data/settings.dart';
import 'package:tieba_frosted/data/updater.dart';
import 'package:tieba_frosted/ui/localizations.dart';
import 'package:tieba_frosted/ui/pages/about_page.dart';
import 'package:tieba_frosted/ui/pages/edit_profile_page.dart';
import 'package:tieba_frosted/ui/theme.dart';
import 'package:tieba_frosted/ui/widgets/common.dart';

Widget _host(FrostedSettings settings, Widget child) {
  return ChangeNotifierProvider<FrostedSettings>.value(
    value: settings,
    child: Consumer<FrostedSettings>(
      builder: (context, s, _) => PrismApp(
        theme: frostedTheme(
          brightness: Brightness.light,
          accentArgb: defaultAccent.toARGB32(),
          style: s.colorStyle,
        ),
        liquidGlass: null,
        localizationsDelegates: FrostedUiLocalizations.delegates,
        supportedLocales: const [Locale('zh', 'CN')],
        locale: const Locale('zh', 'CN'),
        builder: (context, inner) => ViewScope(
          size: MediaQuery.sizeOf(context),
          isMobile: true,
          child: inner ?? const SizedBox.shrink(),
        ),
        home: child,
      ),
    ),
  );
}

Future<FrostedSettings> _settings() async {
  SharedPreferences.setMockInitialValues({});
  return FrostedSettings(await SharedPreferences.getInstance());
}

void main() {
  testWidgets('编辑资料页给头像一个入口，说明可拖动缩放取景', (tester) async {
    final settings = await _settings();
    await tester.pumpWidget(
      _host(
        settings,
        const EditProfilePage(
          user: TiebaUser(id: 1, name: 'alice', portrait: 'tb.1.test'),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('头像'), findsOneWidget);
    expect(find.text('更换头像'), findsOneWidget);
    expect(find.text('从相册选图，可拖动缩放取景'), findsOneWidget);
    // 昵称 / 简介 / 性别仍在同一页，头像只是新增的一节。
    expect(find.text('昵称'), findsOneWidget);
    expect(find.text('简介'), findsOneWidget);
    expect(find.text('性别'), findsOneWidget);
  });

  testWidgets('关于页分别提供当前仓库和上游工程入口', (tester) async {
    final settings = await _settings();
    await tester.pumpWidget(_host(settings, const AboutPage()));
    await tester.pumpAndSettle();

    for (final title in ['当前仓库 TiebaFrosted', '上游工程 TiebaFrosted']) {
      expect(find.text(title), findsOneWidget);
      final row = tester.widget<FrostedListRow>(
        find.ancestor(
          of: find.text(title),
          matching: find.byType(FrostedListRow),
        ),
      );
      expect(row.onPressed, isNotNull);
    }
    expect(find.textContaining('ashshay/TiebaFrosted'), findsOneWidget);
    expect(find.textContaining('BigSaltyMan/TiebaFrosted'), findsOneWidget);
    expect(FrostedUpdater.repoUrl, 'https://github.com/BigSaltyMan/TiebaFrosted');
  });
}
