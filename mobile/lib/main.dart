import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import 'api.dart';
import 'common.dart';
import 'reminders.dart';
import 'screens/auth.dart';
import 'screens/bank.dart';
import 'screens/goals.dart';
import 'screens/monthly.dart';
import 'screens/prediction.dart';
import 'screens/profile.dart';
import 'screens/summary.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  session.addListener(syncReminders); // açılışta, girişte ve çıkışta
  await loadSession();
  runApp(const FinansApp());
}

ThemeData _theme(Brightness brightness) => ThemeData(
      colorSchemeSeed: brandColor,
      brightness: brightness,
      inputDecorationTheme: const InputDecorationThemeData(border: OutlineInputBorder()),
    );

class FinansApp extends StatelessWidget {
  const FinansApp({super.key});

  @override
  Widget build(BuildContext context) => MaterialApp(
        title: 'Finans',
        debugShowCheckedModeBanner: false,
        theme: _theme(Brightness.light),
        darkTheme: _theme(Brightness.dark),
        locale: const Locale('tr'),
        supportedLocales: const [Locale('tr')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: ValueListenableBuilder(
          valueListenable: session,
          builder: (_, token, _) => token == null ? const AuthScreen() : const HomeShell(),
        ),
      );
}

class HomeShell extends StatefulWidget {
  const HomeShell({super.key});

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  int _tab = 0;
  static const _titles = ['Özet', 'Aylık', 'Tahmin', 'Bankacılık', 'Profil'];

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text(_titles[_tab]), actions: [
          if (_tab == 0)
            IconButton(
              tooltip: 'Birikim hedefleri',
              icon: const Icon(Icons.flag_outlined),
              onPressed: () =>
                  Navigator.push(context, MaterialPageRoute<void>(builder: (_) => const GoalsScreen())),
            ),
        ]),
        // Sekme her açıldığında yeniden kurulur, böylece veriler güncel gelir.
        body: const [SummaryScreen(), MonthlyScreen(), PredictionScreen(), BankScreen(), ProfileScreen()][_tab],
        bottomNavigationBar: NavigationBar(
          selectedIndex: _tab,
          onDestinationSelected: (i) => setState(() => _tab = i),
          destinations: [
            for (final (i, icon) in const [
              Icons.account_balance_wallet,
              Icons.calendar_month,
              Icons.insights,
              Icons.credit_card,
              Icons.person,
            ].indexed)
              NavigationDestination(icon: Icon(icon), label: _titles[i]),
          ],
        ),
      );
}
