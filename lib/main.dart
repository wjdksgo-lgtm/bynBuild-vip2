import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'brand.dart';
import 'home_page.dart';
import 'i18n.dart';
import 'theme.dart';

void main() => runApp(const ForgeApp());

class ForgeApp extends StatelessWidget {
  const ForgeApp({super.key});

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<String>(
        valueListenable: lang,
        builder: (_, code, __) => MaterialApp(
          title: appName,
          debugShowCheckedModeBanner: false,
          locale: Locale(code),
          supportedLocales: const [Locale('ar'), Locale('en')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          theme: appTheme(),
          home: const HomePage(),
        ),
      );
}
