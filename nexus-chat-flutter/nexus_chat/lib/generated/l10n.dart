import 'package:flutter/material.dart';

class S {
  final Locale locale;
  S(this.locale);

  // ✅ Безопасный of — не падает если delegate не зарегистрирован
  static S of(BuildContext context) {
    return Localizations.of<S>(context, S) ?? S(const Locale('ru'));
  }

  static const LocalizationsDelegate<S> delegate = _SDelegate();
  static const List<Locale> supportedLocales = [Locale('en'), Locale('ru')];

  String get appTitle =>
      locale.languageCode == 'ru' ? 'Nexus Chat' : 'Nexus Chat';
  String get selectLanguage =>
      locale.languageCode == 'ru' ? 'Выберите язык' : 'Select language';
  String get chooseLanguage =>
      locale.languageCode == 'ru' ? 'Выберите язык' : 'Choose language';
  String get enterPhoneNumber => locale.languageCode == 'ru'
      ? 'Введите номер телефона'
      : 'Enter phone number';
  String get checkCountryCode => locale.languageCode == 'ru'
      ? 'Проверьте код страны и введите номер'
      : 'Check the country code and enter your number';
  String get saveContacts =>
      locale.languageCode == 'ru' ? 'Сохранить контакты' : 'Save contacts';
  String get next => locale.languageCode == 'ru' ? 'Далее' : 'Next';
  String get whatShouldWeCallYou => locale.languageCode == 'ru'
      ? 'Как вас называть?'
      : 'What should we call you?';
  String get enterDisplayName => locale.languageCode == 'ru'
      ? 'Введите ваше отображаемое имя'
      : 'Enter your display name';
  String get yourName => locale.languageCode == 'ru' ? 'Ваше имя' : 'Your name';
  String get continueAction =>
      locale.languageCode == 'ru' ? 'Продолжить' : 'Continue';
  String get nameRequired =>
      locale.languageCode == 'ru' ? 'Введите имя' : 'Please enter your name';
  String get nameMinLength => locale.languageCode == 'ru'
      ? 'Имя должно содержать минимум 2 символа'
      : 'Name must be at least 2 characters';
  String get chats => locale.languageCode == 'ru' ? 'Чаты' : 'Chats';
  String get contacts => locale.languageCode == 'ru' ? 'Контакты' : 'Contacts';
  String get calls => locale.languageCode == 'ru' ? 'Звонки' : 'Calls';
  String get profile => locale.languageCode == 'ru' ? 'Профиль' : 'Profile';
  String get settings => locale.languageCode == 'ru' ? 'Настройки' : 'Settings';
  String get displayName =>
      locale.languageCode == 'ru' ? 'Отображаемое имя' : 'Display name';
  String get phoneNumber =>
      locale.languageCode == 'ru' ? 'Номер телефона' : 'Phone number';
  String get notifications =>
      locale.languageCode == 'ru' ? 'Уведомления' : 'Notifications';
  String get privacy =>
      locale.languageCode == 'ru' ? 'Конфиденциальность' : 'Privacy';
  String get dataAndStorage =>
      locale.languageCode == 'ru' ? 'Данные и память' : 'Data and storage';
  String get autoDownloadMedia => locale.languageCode == 'ru'
      ? 'Автозагрузка медиа'
      : 'Auto-download media';
  String get appearance =>
      locale.languageCode == 'ru' ? 'Оформление' : 'Appearance';
  String get powerSaving =>
      locale.languageCode == 'ru' ? 'Энергосбережение' : 'Power saving';
  String get language => locale.languageCode == 'ru' ? 'Язык' : 'Language';
  String get help => locale.languageCode == 'ru' ? 'Помощь' : 'Help';
  String get about => locale.languageCode == 'ru' ? 'О приложении' : 'About';
  String get logout => locale.languageCode == 'ru' ? 'Выйти' : 'Log out';
  String get darkTheme => locale.languageCode == 'ru' ? 'Тёмная' : 'Dark';
  String get lightTheme => locale.languageCode == 'ru' ? 'Светлая' : 'Light';
  String get on => locale.languageCode == 'ru' ? 'Вкл.' : 'On';
  String get off => locale.languageCode == 'ru' ? 'Выкл.' : 'Off';
  String get everyone => locale.languageCode == 'ru' ? 'Все' : 'Everyone';
  String get myContacts =>
      locale.languageCode == 'ru' ? 'Мои контакты' : 'My contacts';
  String get nobody => locale.languageCode == 'ru' ? 'Никто' : 'Nobody';
  String get avatarSaved =>
      locale.languageCode == 'ru' ? 'Аватарка сохранена' : 'Avatar saved';
  String get nameSaved =>
      locale.languageCode == 'ru' ? 'Имя сохранено' : 'Name saved';
  String get logoutConfirmTitle =>
      locale.languageCode == 'ru' ? 'Выход из аккаунта' : 'Log out';
  String get logoutConfirmContent => locale.languageCode == 'ru'
      ? 'Вы уверены, что хотите выйти?'
      : 'Are you sure you want to log out?';
  String get cancel => locale.languageCode == 'ru' ? 'Отмена' : 'Cancel';
  String get exit => locale.languageCode == 'ru' ? 'Выйти' : 'Exit';
  String get version => locale.languageCode == 'ru' ? 'Версия' : 'Version';
  String get aboutText => locale.languageCode == 'ru'
      ? 'Быстрый и безопасный мессенджер нового поколения'
      : 'Fast and secure next-generation messenger';
  String get powerSavingDesc => locale.languageCode == 'ru'
      ? 'Отключает анимации и снижает нагрузку на батарею'
      : 'Disables animations and reduces battery usage';
  String get account => locale.languageCode == 'ru' ? 'Аккаунт' : 'Account';
  String get general => locale.languageCode == 'ru' ? 'Основные' : 'General';
  String get other => locale.languageCode == 'ru' ? 'Прочее' : 'Other';
  String get edit => locale.languageCode == 'ru' ? 'Изменить' : 'Edit';
  String get save => locale.languageCode == 'ru' ? 'Сохранить' : 'Save';
  String get close => locale.languageCode == 'ru' ? 'Закрыть' : 'Close';
  String get dataManagement =>
      locale.languageCode == 'ru' ? 'Управление данными' : 'Data management';
  String get faq =>
      locale.languageCode == 'ru' ? 'Часто задаваемые вопросы' : 'FAQ';
}

class _SDelegate extends LocalizationsDelegate<S> {
  const _SDelegate();

  @override
  bool isSupported(Locale locale) => ['en', 'ru'].contains(locale.languageCode);

  @override
  Future<S> load(Locale locale) async => S(locale);

  @override
  bool shouldReload(_SDelegate old) => false;
}
