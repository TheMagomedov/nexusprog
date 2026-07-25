import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import '../models/user_entitlements.dart';
import '../services/entitlements_service.dart';
import '../services/subscription_service.dart';
import '../utils/locale_utils.dart';
import '../widgets/native_liquid_glass_controls.dart';
import '../widgets/settings_material.dart';

class SubscriptionScreen extends StatefulWidget {
  const SubscriptionScreen({super.key});

  @override
  State<SubscriptionScreen> createState() => _SubscriptionScreenState();
}

class _SubscriptionScreenState extends State<SubscriptionScreen>
    with WidgetsBindingObserver {
  final _subscriptions = SubscriptionService.instance;
  final _entitlements = EntitlementsService.instance;
  bool _openedPaymentSite = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _subscriptions.addListener(_onChanged);
    _entitlements.addListener(_onChanged);
    unawaited(_entitlements.refresh());
    unawaited(_subscriptions.loadProducts());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _subscriptions.removeListener(_onChanged);
    _entitlements.removeListener(_onChanged);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed || !_openedPaymentSite) return;
    _openedPaymentSite = false;
    unawaited(_entitlements.refresh());
  }

  void _onChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _openPaymentSite(SubscriptionPlanKind plan) async {
    _openedPaymentSite = true;
    final ok = await _subscriptions.openPaymentSite(plan: plan);
    if (!mounted) return;
    if (!ok) {
      _openedPaymentSite = false;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            isRuLocale(context)
                ? 'Не удалось открыть оплату на сайте'
                : 'Could not open payment page',
          ),
        ),
      );
    }
  }

  Future<void> _refreshSubscriptionState() async {
    await Future.wait([
      _subscriptions.loadProducts(force: true),
      _entitlements.refresh(),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final entitlements = _entitlements.current;
    final ru = isRuLocale(context);
    return Scaffold(
      backgroundColor: isDark
          ? const Color(0xFF050506)
          : const Color(0xFFF2F3F7),
      appBar: SettingsPageAppBar(
        title: ru ? 'Подписки Nexus' : 'Nexus subscriptions',
      ),
      body: RefreshIndicator(
        onRefresh: _refreshSubscriptionState,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
          children: [
            _ActivePlanCard(entitlements: entitlements),
            const SizedBox(height: 12),
            _InfoBanner(
              text: ru
                  ? 'Оплата подписки проходит на сайте. Приложение открывает функции только после подтверждения прав backend.'
                  : 'Subscriptions are paid on the website. The app unlocks features only after backend entitlements confirm access.',
            ),
            if (_subscriptions.lastError != null)
              _InfoBanner(text: '${_subscriptions.lastError}', error: true),
            _PlanCard(
              title: 'Nexus Plus',
              subtitle: ru
                  ? 'Файлы до 2 ГБ, bio до 500 символов, бейдж Nexus Plus, анимированный аватар, скрытые чаты и блокировка отдельных чатов.'
                  : 'Files up to 2 GB, bio up to 500 characters, Nexus Plus badge, animated avatar, hidden chats and individual chat locks.',
              active: entitlements.hasPlus,
              features: [
                _FeatureState(
                  ru ? 'Лимит файлов' : 'File limit',
                  ru ? '2 ГБ' : '2 GB',
                ),
                _FeatureState(ru ? 'Bio' : 'Bio', '500'),
                _FeatureState.boolean(
                  ru ? 'Анимированный аватар' : 'Animated avatar',
                  ru: ru,
                ),
                _FeatureState.boolean(
                  ru ? 'Скрытые чаты' : 'Hidden chats',
                  ru: ru,
                ),
                _FeatureState.boolean(
                  ru ? 'Блокировка чатов' : 'Chat locks',
                  ru: ru,
                ),
                _FeatureState.boolean(
                  ru ? 'Бейдж Nexus Plus' : 'Nexus Plus badge',
                  ru: ru,
                ),
              ],
              onOpenPayment: () => _openPaymentSite(SubscriptionPlanKind.plus),
              opening: _subscriptions.opening,
            ),
            const SizedBox(height: 14),
            _PlanCard(
              title: 'Business/Creator',
              subtitle: ru
                  ? 'Включает Nexus Plus, публичные страницы каналов, статистику, платные каналы, рассылки, роли, бренд и аналитику.'
                  : 'Includes Nexus Plus, public channel pages, stats, paid channels, broadcasts, roles, branding and analytics.',
              active: entitlements.hasBusinessCreator,
              features: [
                _FeatureState(
                  ru ? 'Лимит файлов' : 'File limit',
                  ru ? '4 ГБ' : '4 GB',
                ),
                _FeatureState.boolean(
                  ru ? 'Публичная страница' : 'Public page',
                  ru: ru,
                ),
                _FeatureState.boolean(
                  ru ? 'Статистика подписчиков' : 'Subscriber stats',
                  ru: ru,
                ),
                _FeatureState.boolean(
                  ru ? 'Платные приватные каналы' : 'Paid private channels',
                  ru: ru,
                ),
                _FeatureState.boolean(ru ? 'Рассылки' : 'Broadcasts', ru: ru),
                _FeatureState.boolean(
                  ru ? 'Расширенная аналитика' : 'Advanced analytics',
                  ru: ru,
                ),
                _FeatureState.boolean(
                  ru ? 'Командные роли' : 'Team roles',
                  ru: ru,
                ),
                _FeatureState.boolean(
                  ru ? 'Брендированный профиль' : 'Branded profile',
                  ru: ru,
                ),
                _FeatureState.boolean(
                  ru ? 'Отложенные посты' : 'Scheduled posts',
                  ru: ru,
                ),
                _FeatureState.boolean(
                  ru ? 'Автопостинг' : 'Autoposting',
                  ru: ru,
                ),
                _FeatureState.boolean(
                  ru ? 'Кастомная ссылка канала' : 'Custom channel link',
                  ru: ru,
                ),
              ],
              onOpenPayment: () =>
                  _openPaymentSite(SubscriptionPlanKind.businessCreator),
              opening: _subscriptions.opening,
            ),
            const SizedBox(height: 18),
            NativeLiquidGlassIconButton(
              symbol: 'arrow.clockwise',
              fallbackIcon: CupertinoIcons.refresh,
              tooltip: ru
                  ? 'Обновить статус подписки'
                  : 'Refresh subscription status',
              label: ru
                  ? 'Обновить статус подписки'
                  : 'Refresh subscription status',
              onPressed: _entitlements.loading
                  ? null
                  : () => unawaited(_refreshSubscriptionState()),
              size: 48,
              width: double.infinity,
              tintColor: const Color(0xFF0A84FF),
            ),
            if (_subscriptions.opening || _entitlements.loading)
              Padding(
                padding: const EdgeInsets.only(top: 14),
                child: LinearProgressIndicator(
                  color: const Color(0xFF1E88E5),
                  backgroundColor: isDark ? Colors.white12 : Colors.black12,
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _ActivePlanCard extends StatelessWidget {
  final UserEntitlements entitlements;

  const _ActivePlanCard({required this.entitlements});

  @override
  Widget build(BuildContext context) {
    final ru = isRuLocale(context);
    final title = switch (entitlements.plan) {
      UserPlan.businessCreator => 'Business/Creator',
      UserPlan.plus => 'Nexus Plus',
      UserPlan.free => ru ? 'Базовый аккаунт' : 'Basic account',
    };
    return DeepSettingsMaterial(
      borderRadius: BorderRadius.circular(22),
      child: ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 5),
        leading: const SettingsIconBadge(
          icon: CupertinoIcons.checkmark_shield_fill,
          color: Color(0xFF0A84FF),
        ),
        title: Text(ru ? 'Текущий тариф: $title' : 'Current plan: $title'),
        subtitle: Text(
          ru
              ? 'Права и ограничения берутся с backend'
              : 'Features and limits are provided by backend',
        ),
      ),
    );
  }
}

class _PlanCard extends StatelessWidget {
  final String title;
  final String subtitle;
  final bool active;
  final List<_FeatureState> features;
  final Future<void> Function() onOpenPayment;
  final bool opening;

  const _PlanCard({
    required this.title,
    required this.subtitle,
    required this.active,
    required this.features,
    required this.onOpenPayment,
    required this.opening,
  });

  @override
  Widget build(BuildContext context) {
    final ru = isRuLocale(context);
    return DeepSettingsMaterial(
      borderRadius: BorderRadius.circular(24),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    title,
                    style: const TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
                if (active)
                  const Icon(Icons.check_circle_rounded, color: Colors.green),
              ],
            ),
            const SizedBox(height: 8),
            Text(subtitle),
            const SizedBox(height: 12),
            for (final feature in features)
              Padding(
                padding: const EdgeInsets.only(bottom: 7),
                child: Row(
                  children: [
                    const Icon(
                      Icons.check_circle_outline_rounded,
                      color: Color(0xFF1E88E5),
                      size: 18,
                    ),
                    const SizedBox(width: 8),
                    Expanded(child: Text(feature.label)),
                    Text(
                      feature.value,
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                  ],
                ),
              ),
            const SizedBox(height: 10),
            NativeLiquidGlassIconButton(
              symbol: 'arrow.up.forward.square',
              fallbackIcon: CupertinoIcons.arrow_up_right_square,
              tooltip: active
                  ? (ru ? 'Управлять на сайте' : 'Manage on website')
                  : (ru ? 'Оплатить на сайте' : 'Pay on website'),
              label: active
                  ? (ru ? 'Управлять на сайте' : 'Manage on website')
                  : (ru ? 'Оплатить на сайте' : 'Pay on website'),
              onPressed: opening ? null : () => unawaited(onOpenPayment()),
              size: 48,
              width: double.infinity,
              tintColor: const Color(0xFF0A84FF),
            ),
          ],
        ),
      ),
    );
  }
}

class _FeatureState {
  final String label;
  final String value;

  const _FeatureState(this.label, this.value);

  factory _FeatureState.boolean(String label, {required bool ru}) {
    return _FeatureState(label, ru ? 'Да' : 'Yes');
  }
}

class _InfoBanner extends StatelessWidget {
  final String text;
  final bool error;

  const _InfoBanner({required this.text, this.error = false});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: DeepSettingsMaterial(
        borderRadius: BorderRadius.circular(18),
        padding: const EdgeInsets.all(13),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(
              error
                  ? CupertinoIcons.exclamationmark_triangle_fill
                  : CupertinoIcons.info_circle_fill,
              size: 18,
              color: error ? Colors.redAccent : const Color(0xFF0A84FF),
            ),
            const SizedBox(width: 10),
            Expanded(child: Text(text, style: const TextStyle(height: 1.35))),
          ],
        ),
      ),
    );
  }
}
