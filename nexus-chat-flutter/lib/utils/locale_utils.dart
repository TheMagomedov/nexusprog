import 'package:flutter/widgets.dart';

bool isRuLocale(BuildContext context) =>
    Localizations.localeOf(context).languageCode == 'ru';

String tr(BuildContext context, String ru, String en) =>
    isRuLocale(context) ? ru : en;
