import 'package:flutter/material.dart';

class PrivacyPolicyScreen extends StatelessWidget {
  const PrivacyPolicyScreen({super.key});

  static const String _effectiveDate = '29 апреля 2026 г.';
  static const String _appName = 'Nexus Chat';
  static const String _contactEmail = 'nexuschatcorp@gmail.com';

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bg = isDark ? const Color(0xFF0C0C14) : const Color(0xFFF6F7FB);

    return Scaffold(
      backgroundColor: bg,
      appBar: AppBar(
        title: const Text(
          'Политика конфиденциальности',
          style: TextStyle(fontSize: 17, fontWeight: FontWeight.w600),
        ),
        elevation: 0,
        backgroundColor: bg,
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
        children: [
          _Header(isDark: isDark),
          const SizedBox(height: 18),
          ..._sections.map((s) => _SectionCard(section: s, isDark: isDark)),
          const SizedBox(height: 24),
          _Footer(isDark: isDark),
        ],
      ),
    );
  }
}

class _Header extends StatelessWidget {
  final bool isDark;
  const _Header({required this.isDark});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(20, 22, 20, 22),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF1E88E5), Color(0xFF7C4DFF)],
        ),
        borderRadius: BorderRadius.circular(20),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: isDark ? 0.4 : 0.12),
            blurRadius: 18,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.18),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: const Icon(
                  Icons.privacy_tip_rounded,
                  color: Colors.white,
                  size: 24,
                ),
              ),
              const SizedBox(width: 14),
              const Expanded(
                child: Text(
                  '${PrivacyPolicyScreen._appName} — политика конфиденциальности',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                    height: 1.25,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Text(
            'Действует с ${PrivacyPolicyScreen._effectiveDate}',
            style: TextStyle(
              color: Colors.white.withValues(alpha: 0.85),
              fontSize: 13,
            ),
          ),
          const SizedBox(height: 4),
          const Text(
            'Документ объясняет, какие данные мы обрабатываем, на каких '
            'основаниях, как защищаем и какие у вас есть права. '
            'Пожалуйста, ознакомьтесь полностью.',
            style: TextStyle(color: Colors.white, fontSize: 13.5, height: 1.45),
          ),
        ],
      ),
    );
  }
}

class _Footer extends StatelessWidget {
  final bool isDark;
  const _Footer({required this.isDark});

  @override
  Widget build(BuildContext context) {
    final muted = isDark ? Colors.white54 : Colors.black54;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Версия документа: 1.0',
          style: TextStyle(fontSize: 12.5, color: muted),
        ),
        const SizedBox(height: 4),
        Text(
          'Контакт по вопросам обработки данных: '
          '${PrivacyPolicyScreen._contactEmail}',
          style: TextStyle(fontSize: 12.5, color: muted),
        ),
      ],
    );
  }
}

class _SectionCard extends StatelessWidget {
  final _PolicySection section;
  final bool isDark;
  const _SectionCard({required this.section, required this.isDark});

  @override
  Widget build(BuildContext context) {
    final card = isDark ? const Color(0xFF1B1B27) : Colors.white;
    final textColor = isDark
        ? Colors.white.withValues(alpha: 0.87)
        : Colors.black87;
    final mutedColor = isDark ? Colors.white60 : Colors.black54;

    return Container(
      margin: const EdgeInsets.only(bottom: 14),
      decoration: BoxDecoration(
        color: card,
        borderRadius: BorderRadius.circular(18),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: isDark ? 0.25 : 0.05),
            blurRadius: 12,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(18, 16, 18, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  width: 36,
                  height: 36,
                  decoration: BoxDecoration(
                    color: section.color.withValues(alpha: 0.15),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Icon(section.icon, color: section.color, size: 19),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    section.title,
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                      color: textColor,
                      height: 1.3,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            ...section.body.map(
              (block) => Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: _renderBlock(block, textColor, mutedColor),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _renderBlock(_Block block, Color textColor, Color mutedColor) {
    if (block is _Paragraph) {
      return Text(
        block.text,
        style: TextStyle(fontSize: 14, height: 1.55, color: textColor),
      );
    }
    if (block is _BulletList) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: block.items
            .map(
              (item) => Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(
                        top: 7,
                        right: 10,
                        left: 2,
                      ),
                      child: Container(
                        width: 5,
                        height: 5,
                        decoration: BoxDecoration(
                          color: section.color,
                          borderRadius: BorderRadius.circular(3),
                        ),
                      ),
                    ),
                    Expanded(
                      child: Text(
                        item,
                        style: TextStyle(
                          fontSize: 14,
                          height: 1.55,
                          color: textColor,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            )
            .toList(),
      );
    }
    if (block is _Subheading) {
      return Padding(
        padding: const EdgeInsets.only(top: 4, bottom: 4),
        child: Text(
          block.text,
          style: TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.w700,
            color: textColor,
          ),
        ),
      );
    }
    return const SizedBox.shrink();
  }
}

// ─────────────────────────────────────────────────────────────────
// Модель блоков
// ─────────────────────────────────────────────────────────────────

class _PolicySection {
  final String title;
  final IconData icon;
  final Color color;
  final List<_Block> body;
  const _PolicySection({
    required this.title,
    required this.icon,
    required this.color,
    required this.body,
  });
}

abstract class _Block {
  const _Block();
}

class _Paragraph extends _Block {
  final String text;
  const _Paragraph(this.text);
}

class _BulletList extends _Block {
  final List<String> items;
  const _BulletList(this.items);
}

class _Subheading extends _Block {
  final String text;
  const _Subheading(this.text);
}

// ─────────────────────────────────────────────────────────────────
// Содержимое политики
// ─────────────────────────────────────────────────────────────────

const List<_PolicySection> _sections = [
  _PolicySection(
    title: '1. Общие положения',
    icon: Icons.menu_book_rounded,
    color: Colors.blue,
    body: [
      _Paragraph(
        'Настоящая Политика конфиденциальности (далее — «Политика») описывает, '
        'как приложение Nexus Chat (далее — «Сервис», «мы») обрабатывает '
        'персональные данные пользователей. Используя Сервис, вы '
        'подтверждаете, что прочитали Политику и согласны с условиями '
        'обработки ваших данных, описанными ниже.',
      ),
      _Paragraph(
        'Политика составлена в соответствии с применимыми требованиями '
        'законодательства о защите персональных данных, включая Федеральный '
        'закон № 152-ФЗ «О персональных данных», Регламент (ЕС) 2016/679 '
        '(GDPR), а также применимое законодательство о связи и охране '
        'тайны переписки.',
      ),
      _Paragraph(
        'Если вы не согласны с какими-либо положениями Политики, прекратите '
        'использование Сервиса и удалите ваш аккаунт.',
      ),
    ],
  ),
  _PolicySection(
    title: '2. Кто является оператором данных',
    icon: Icons.business_center_rounded,
    color: Colors.indigo,
    body: [
      _Paragraph(
        'Оператором, осуществляющим обработку персональных данных, является '
        'команда разработки Nexus Chat. Контакт по вопросам обработки '
        'персональных данных — nexuschatcorp@gmail.com.',
      ),
    ],
  ),
  _PolicySection(
    title: '3. Какие данные мы обрабатываем',
    icon: Icons.dataset_rounded,
    color: Colors.teal,
    body: [
      _Paragraph(
        'Мы стремимся к минимизации данных и собираем только то, что нужно '
        'для предоставления Сервиса.',
      ),
      _Subheading('3.1. Данные, которые вы предоставляете явно'),
      _BulletList([
        'Имя (отображаемое имя), имя пользователя (username), '
            'фотография профиля, статус и краткая биография.',
        'Адрес электронной почты и/или номер телефона — для '
            'регистрации, входа и восстановления доступа.',
        'Содержимое сообщений и медиафайлов, которыми вы обмениваетесь '
            'с другими пользователями, включая текст, фото, видео, '
            'голосовые сообщения, документы, реакции и стикеры.',
        'Контент, который вы публикуете в каналах и группах '
            '(если являетесь их участником/администратором).',
      ]),
      _Subheading('3.2. Данные, которые собираются автоматически'),
      _BulletList([
        'Технические идентификаторы устройства: модель, операционная '
            'система, версия приложения, язык интерфейса.',
        'IP-адрес и приблизительный регион (определяется по IP) — для '
            'безопасности, защиты от спама и злоупотреблений.',
        'Журналы доступа: дата и время входа, идентификаторы сессий и '
            'push-токены — для аутентификации, доставки уведомлений и '
            'обнаружения подозрительной активности.',
        'Метаданные сообщений: отправитель, получатель, идентификатор '
            'чата, время отправки, статус доставки и прочтения.',
      ]),
      _Subheading('3.3. Данные, которые мы НЕ собираем'),
      _BulletList([
        'Мы не собираем точную геолокацию устройства.',
        'Мы не используем рекламные идентификаторы и не показываем '
            'таргетированную рекламу.',
        'Мы не продаём ваши данные третьим лицам.',
      ]),
    ],
  ),
  _PolicySection(
    title: '4. Цели и правовые основания обработки',
    icon: Icons.checklist_rtl_rounded,
    color: Colors.green,
    body: [
      _Paragraph(
        'Мы обрабатываем ваши данные исключительно для перечисленных целей '
        'и только при наличии правового основания.',
      ),
      _BulletList([
        'Предоставление функциональности Сервиса (отправка и доставка '
            'сообщений, звонки, синхронизация чатов) — основание: '
            'исполнение договора (пользовательского соглашения).',
        'Аутентификация и обеспечение безопасности учётной записи '
            '(вход, восстановление пароля, обнаружение подозрительной '
            'активности) — основание: законный интерес и исполнение '
            'договора.',
        'Соблюдение требований применимого законодательства, включая '
            'ответы на законные запросы уполномоченных органов — '
            'основание: исполнение юридической обязанности.',
        'Уведомления (push-уведомления о новых сообщениях, звонках, '
            'событиях аккаунта) — основание: законный интерес или '
            'согласие, которое вы можете отозвать в настройках '
            'приложения и операционной системы.',
        'Аналитика, направленная на стабильность и улучшение Сервиса '
            '(анализ сбоев и метрик производительности в '
            'агрегированном/обезличенном виде) — основание: законный '
            'интерес.',
      ]),
    ],
  ),
  _PolicySection(
    title: '5. Шифрование и защита переписки',
    icon: Icons.shield_rounded,
    color: Colors.deepPurple,
    body: [
      _Paragraph(
        'Связь между приложением и нашими серверами защищена протоколом '
        'TLS. Пароли учётных записей хранятся в виде криптографических '
        'хэшей (соль + современная функция хэширования), мы не имеем '
        'доступа к вашему паролю в открытом виде.',
      ),
      _Paragraph(
        'Для секретных чатов и обмена ключами применяются криптографические '
        'примитивы на основе протоколов double ratchet/X3DH-подобных '
        'схем (prekeys). Содержимое таких сообщений шифруется на '
        'устройстве отправителя и расшифровывается на устройстве '
        'получателя; сервер передаёт зашифрованный пакет, не имея '
        'доступа к открытому тексту.',
      ),
      _Paragraph(
        'Для обычных чатов сервер технически имеет доступ к содержимому '
        'для целей доставки, синхронизации между устройствами и '
        'предоставления функций (поиск, бэкап). Доступ персонала к '
        'таким данным ограничен и предоставляется исключительно '
        'обоснованно — например, для устранения сбоев или по '
        'законному запросу.',
      ),
    ],
  ),
  _PolicySection(
    title: '6. Передача данных третьим лицам',
    icon: Icons.share_rounded,
    color: Colors.orange,
    body: [
      _Paragraph(
        'Мы не передаём ваши персональные данные третьим лицам — '
        'ни на коммерческой, ни на безвозмездной основе. Мы не продаём '
        'данные, не делимся ими с рекламными сетями, аналитическими '
        'агентствами и другими внешними организациями для их собственных '
        'целей.',
      ),
      _Paragraph(
        'Ваша переписка, профиль и метаданные используются исключительно '
        'для работы Сервиса и не покидают нашу инфраструктуру.',
      ),
    ],
  ),
  _PolicySection(
    title: '7. Сроки хранения',
    icon: Icons.schedule_rounded,
    color: Colors.brown,
    body: [
      _BulletList([
        'Профиль и метаданные аккаунта — пока ваш аккаунт активен.',
        'Сообщения хранятся, пока вы или ваш собеседник не удалите их. '
            'При выборе «удалить у всех» в личных чатах сообщения и '
            'связанная с ними переписка помечаются как удалённые '
            'для обоих участников и затем физически удаляются в '
            'плановом порядке.',
        'Журналы безопасности (логи входа, IP-адреса) хранятся в '
            'течение разумного периода, необходимого для расследования '
            'инцидентов и защиты Сервиса от злоупотреблений (как '
            'правило — не более 12 месяцев), после чего удаляются '
            'или обезличиваются.',
        'Резервные копии могут содержать ваши данные ещё некоторое '
            'время после удаления аккаунта, но не дольше периода '
            'ротации резервных копий.',
        'После удаления аккаунта мы можем сохранять минимально '
            'необходимый набор данных, требуемый законом '
            '(например, для целей бухгалтерского учёта или ответа на '
            'обоснованные запросы правоохранительных органов).',
      ]),
    ],
  ),
  _PolicySection(
    title: '8. Ваши права',
    icon: Icons.verified_user_rounded,
    color: Colors.blueGrey,
    body: [
      _Paragraph(
        'В отношении ваших персональных данных вы имеете следующие права. '
        'Большая часть из них реализована прямо в приложении; в остальных '
        'случаях достаточно написать нам на ${PrivacyPolicyScreen._contactEmail}.',
      ),
      _BulletList([
        'Право на доступ — узнать, какие данные мы обрабатываем.',
        'Право на исправление — изменить неточные или неполные данные '
            'через настройки профиля.',
        'Право на удаление («право быть забытым») — удалить аккаунт '
            'и связанные с ним данные через настройки.',
        'Право на ограничение обработки — попросить нас приостановить '
            'обработку, если вы оспариваете её правомерность.',
        'Право на возражение против обработки на основании законного '
            'интереса.',
        'Право на переносимость данных — получить машиночитаемую '
            'выгрузку ваших данных.',
        'Право отозвать ранее данное согласие в любой момент — это '
            'не повлияет на правомерность обработки, проведённой '
            'до отзыва.',
        'Право подать жалобу в надзорный орган по защите данных в '
            'вашей юрисдикции.',
      ]),
    ],
  ),
  _PolicySection(
    title: '9. Международная передача данных',
    icon: Icons.public_rounded,
    color: Colors.cyan,
    body: [
      _Paragraph(
        'Серверы и поставщики Сервиса могут располагаться за пределами '
        'страны вашего проживания. При передаче данных за пределы '
        'ЕЭЗ/Великобритании мы используем правовые механизмы, '
        'предусмотренные применимым законодательством (например, '
        'стандартные договорные положения Европейской Комиссии).',
      ),
    ],
  ),
  _PolicySection(
    title: '10. Cookies и аналогичные технологии',
    icon: Icons.cookie_outlined,
    color: Colors.amber,
    body: [
      _Paragraph(
        'Мобильное приложение Nexus Chat не использует cookies в '
        'привычном для веб-сайтов смысле. На устройстве могут '
        'храниться технические токены аутентификации, локальный кэш '
        'сообщений и медиафайлов, а также настройки приложения. '
        'Эти данные хранятся локально и удаляются при удалении '
        'приложения или очистке его данных в настройках операционной '
        'системы.',
      ),
    ],
  ),
  _PolicySection(
    title: '11. Изменения политики',
    icon: Icons.update_rounded,
    color: Colors.deepOrange,
    body: [
      _Paragraph(
        'Мы можем обновлять Политику. О существенных изменениях мы '
        'уведомим вас в приложении не позднее чем за 14 дней до их '
        'вступления в силу. Продолжая пользоваться Сервисом после '
        'вступления изменений в силу, вы соглашаетесь с обновлённой '
        'редакцией. Если вы не согласны — прекратите использование '
        'Сервиса и удалите аккаунт до даты вступления изменений в силу.',
      ),
    ],
  ),
  _PolicySection(
    title: '12. Контакты',
    icon: Icons.alternate_email_rounded,
    color: Colors.red,
    body: [
      _Paragraph(
        'По любым вопросам, связанным с обработкой ваших персональных '
        'данных, реализацией прав субъекта данных или этой Политикой, '
        'пишите на ${PrivacyPolicyScreen._contactEmail}. Мы постараемся '
        'ответить в разумный срок, как правило — в течение 30 дней.',
      ),
    ],
  ),
];
