import 'package:flutter/widgets.dart';

import 'language/language_en.dart';
import 'language/languages.dart';

const supportedLocales = [Locale('en')];

class AppLocalizationsDelegate extends LocalizationsDelegate<Languages> {
  const AppLocalizationsDelegate();

  @override
  bool isSupported(Locale locale) => supportedLocales.any((l) => l.languageCode == locale.languageCode);

  @override
  Future<Languages> load(Locale locale) async => LanguageEn();

  @override
  bool shouldReload(LocalizationsDelegate<Languages> old) => false;
}
