#!/usr/bin/env python3
"""Validate the complete migration ledger and render its truthful status map."""
from __future__ import annotations
import argparse
from collections import Counter
import hashlib
import json
from pathlib import Path

HERE = Path(__file__).resolve().parent
STATUSES = {
    'feed_core_integrated': 'Частично: Rust-ядро ленты подключено',
    'draft_committed_reads_partial': 'Частично: committed-чтение черновиков Rust; native ingress и codecs сохранены',
    'draft_journal_live_partial': 'Частично: журнал черновиков проверен в local preview; writer остаётся native',
    'messaging_store_isolated_partial': 'Частично: изолированное Rust-хранилище; приложение не переключено',
    'draft_slice_in_progress': 'Rust-хранилище черновиков; подключение к приложению впереди',
    'not_yet_independent': 'Независимая замена ещё не подтверждена',
    'preserve_disabled': 'Сохранить намеренное отключение',
    'historical_only': 'Исторический модуль, не активировать автоматически',
}
BACKENDS = {
    'required_unconnected': 'Нужен сервер; не подключён',
    'preserve_disabled': 'Ограничение сохраняется',
    'separate_qualification': 'Отдельная проверка контракта/устройства',
    'local_acceptance': 'Текущий локальный сценарий',
}
OWN = {
    'rust_feed_partial': 'Rust Feed + прежняя платформа',
    'rust_committed_draft_reads_partial': 'Rust snapshot + durable ACK; native transactional ingress',
    'native_draft_journal_partial': 'Native-журнал → Rust; текущий writer сохранён',
    'rich_messaging_isolated': 'Rich draft/history/outbox; изолированная квалификация',
    'rich_draft_additive': 'Rich draft и хранение на Rust; приложение не переключено',
    'retained_swift_unqualified': 'Swift-код есть; provenance/parity не закрыты',
    'replacement_not_proven': 'Собственная замена не доказана',
}

def require(ok, message):
    if not ok:
        raise ValueError(message)

def load():
    ledger = json.loads((HERE / 'independence-status.json').read_text())
    require(ledger['schemaVersion'] == 1 and ledger['featureCount'] == 239, 'Unexpected ledger version/count')
    require(ledger['checkpoint'] == '6be731031c329239e2e420a1b40bb7d6c4597a04', 'Unexpected integration checkpoint')
    require(ledger['independentApplicationComplete'] is False and ledger['nativeSourceRetirementAllowed'] is False,
            'P12 cannot claim full independence or authorize native source removal')
    catalogue = {}
    for name, digest in ledger['catalogueSHA256'].items():
        path = HERE / 'catalogue' / name
        require(path.name == name and name in {'experience.json', 'messaging.json', 'platform.json'}, 'Invalid catalogue path')
        require(hashlib.sha256(path.read_bytes()).hexdigest() == digest, 'Catalogue changed; reconcile every affected ID explicitly')
        for feature in json.loads(path.read_text())['features']:
            require(feature['id'] not in catalogue, 'Duplicate catalogue ID')
            catalogue[feature['id']] = feature
    require(set(ledger['catalogueSHA256']) == {'experience.json', 'messaging.json', 'platform.json'}, 'Incomplete catalogue coverage')
    rows = ledger['features']
    ids = [row['id'] for row in rows]
    require(len(ids) == len(set(ids)) == ledger['featureCount'] and set(ids) == set(catalogue), 'Missing, duplicate or invented feature ID')
    for row in rows:
        feature = catalogue[row['id']]
        require(set(row) == {'id', 'name', 'baselineStatus', 'migrationStatus', 'ownCodeState', 'backendState', 'evidence'}, 'Unexpected feature fields')
        require(row['name'] == feature['name'] and row['baselineStatus'] == feature['status'], 'Baseline capability was rewritten as migration progress')
        require(row['migrationStatus'] in STATUSES and row['ownCodeState'] in OWN and row['backendState'] in BACKENDS, 'Unknown migration state')
        if row['baselineStatus'] == 'disabled_by_design':
            require(row['migrationStatus'] == 'preserve_disabled' and row['backendState'] == 'preserve_disabled', 'Disabled baseline capability cannot be activated by the ledger')
        if row['baselineStatus'] == 'historical_only':
            require(row['migrationStatus'] == 'historical_only', 'Historical source is not active migration evidence')
        prefix = row['id'].split('-')[0]
        require(prefix in ledger['areaDependencies'], 'Missing area dependencies')
        if row['migrationStatus'] == 'feed_core_integrated':
            require(prefix == 'FEED' and row['ownCodeState'] == 'rust_feed_partial', 'Feed result cannot qualify another subsystem')
        if row['migrationStatus'] == 'draft_slice_in_progress':
            require(row['id'] in {'CHAT-018', 'COMPOSER-012'} and row['ownCodeState'] == 'rich_draft_additive', 'P5 draft scope expanded')
        if row['migrationStatus'] == 'messaging_store_isolated_partial':
            require(row['id'] in {'CHAT-002', 'CHAT-018', 'COMPOSER-012', 'PLATFORM-001', 'PLATFORM-002', 'PLATFORM-014'} and
                    row['ownCodeState'] == 'rich_messaging_isolated', 'P6 isolated store result cannot qualify unrelated features')
            require({'nexus-migration/PHASE6_VERIFICATION.md', 'nexus-core/tests/storage_messaging.rs',
                     'nexus-migration/swift-bridge/MessagingStoreParity.swift'} <= set(row['evidence']),
                    'P6 isolated status requires explicit qualification evidence')
        if row['migrationStatus'] == 'draft_journal_live_partial':
            require(row['id'] in {'CHAT-018', 'COMPOSER-012'} and
                    row['ownCodeState'] == 'native_draft_journal_partial', 'P7 draft journal cannot qualify other features')
            require({'nexus-migration/PHASE7_VERIFICATION.md', 'nexus-core/tests/storage_native_journal.rs',
                     'nexus-migration/swift-bridge/NativeJournalParity.swift'} <= set(row['evidence']),
                    'P7 journal status requires explicit qualification evidence')
        if row['migrationStatus'] == 'draft_committed_reads_partial':
            require(row['id'] in {'CHAT-018', 'COMPOSER-012'} and
                    row['ownCodeState'] == 'rust_committed_draft_reads_partial', 'P8 committed reads cannot qualify other features')
            require({'nexus-migration/PHASE8_VERIFICATION.md', 'nexus-core/tests/storage_native_journal.rs',
                     'nexus-migration/swift-bridge/NativeJournalParity.swift',
                     'nexus-migration/native-draft-authority/NativeDraftAuthorityChecks.swift'} <= set(row['evidence']),
                    'P8 committed-read status requires explicit qualification evidence')
        require(row['evidence'] and all(isinstance(p, str) for p in row['evidence']), 'Missing status evidence')
        for name in row['evidence']:
            path = Path(name)
            require(not path.is_absolute() and '..' not in path.parts and (HERE.parent / path).is_file(), 'Unsafe/missing status evidence')
    require(set(ledger['areaDependencies']) == {row['id'].split('-')[0] for row in rows}, 'Missing or extra migration area')
    for area in ledger['areaDependencies'].values():
        require(set(area) == {'native', 'own', 'platform', 'backend'} and
                all(isinstance(value, str) and value.strip() for value in area.values()), 'Incomplete area dependencies')
    return ledger

def cell(value):
    return value.replace('|', '\\|').replace('\n', ' ')

def render(ledger):
    counts = Counter(row['migrationStatus'] for row in ledger['features'])
    lines = [
        '# Полная карта независимого переноса Nexus', '',
        'Срез P12: допуск первого запуска отправки через Rust, 22 октября 2026. Родительский checkpoint: `' + ledger['checkpoint'] + '`.',
        '**Полный мессенджер ещё не независим; удаление действующего native-исходника не разрешено этим срезом.**', '',
        'Все 239 ID исходного каталога сохранены. Это 239 крупных сценариев, а не доказательство отсутствия',
        'других действий: вложенные меню, ошибки и обнаруженные ветви нужно дописывать в приёмку.',
        'Исходный статус функции отделён от готовности её независимой реализации. Серверные сценарии',
        'остаются отдельной работой; локальная запись не означает доставку, прочтение или работающий звонок.', '',
        '[Граница P12](PHASE12_BOUNDARY.md) · [Проверки P12](PHASE12_VERIFICATION.md) · [Граница P11](PHASE11_BOUNDARY.md) · [Проверки P11](PHASE11_VERIFICATION.md) · [Граница P10](PHASE10_BOUNDARY.md) · [Проверки P10](PHASE10_VERIFICATION.md) · [Серверное задание](NEXUS_BACKEND_HANDOFF_RU.md) · [Граница P9](PHASE9_BOUNDARY.md) · [Проверки P9](PHASE9_VERIFICATION.md) · [Граница P8](PHASE8_BOUNDARY.md) · [Проверки P8](PHASE8_VERIFICATION.md) · [Проверки P7](PHASE7_VERIFICATION.md) · '
        '[Native export](NATIVE_MESSAGING_EXPORT.md) · [Rich draft P5](MESSAGING_DRAFT_CONTRACT.md) · '
        '[Исходная карта](FEATURE_MAP.md) · [Проверки ленты](PHASE4_VERIFICATION.md) · [Происхождение](INDEPENDENCE.md)', '',
        '| Текущий статус переноса | ID |', '| --- | ---: |',
    ]
    lines += [f'| {title} | {counts[status]} |' for status, title in STATUSES.items() if counts[status]]
    lines += ['', '54 пункта ленты обозначают частичный перенос подсистемы: Rust управляет её',
              'локальными данными, но платформа, активный host, пересылка в чаты и происхождение ресурсов',
              'остаются отдельными зависимостями. Четыре пункта history/outbox/storage имеют только',
              'изолированную квалификацию NXM1. Два пункта черновиков имеют частичную квалификацию P8:',
              'committed-чтение из проверенного Rust snapshot после durable ACK, с сохранённым native ingress.',
              'Runtime проверен на обычном текстовом черновике local preview и persistent-значениях;',
              'topic runtime равен нулю, reply/media/IME и все варианты кодеков ещё не квалифицированы.',
              'Проверены два сбоя, отсутствующая база и совместимость P8→P7→P8 на отдельном Simulator.',
              'Это не sole Rust writer и не шесть полностью перенесённых функций.',
              'P9 durable mirror проверен на реальных enqueue/delete с перезапуском и сбоях до/после apply.',
              'Согласованные native/Rust снимки: 488 исходных → 545 сырых записей в 48 таблицах;',
              'исходные 15 строк t7 и 7 media-файлов сохранены. History reads и sender остаются native.',
              'Проверенный экран группы P8/P9 сохранил геометрию, кроме часов; весь UI этим не квалифицирован.',
              'Отсутствующая NXH1 отклонена без создания пустой базы; возврат исходного файла восстановил зеркало.',
              'Финальная пересборка и повторная проверка черновика с Rust-read probe прошли.',
              'P10 реализует actual committed-чтение t4/t7 через полный проверенный Rust snapshot.',
              'Проверены actual enqueue/delete, restart, before/after-apply recovery, missing-store fence и прежний черновик.',
              'Финальный снимок: 625 raw rows, 48 таблиц, sequence 159; все 16 исходных строк и семь media-файлов сохранены.',
              'Native ingress, остальные индексы, codecs, UI и sender сохраняются; полная квалификация отдельна.',
              'Предел снимка 128 MiB decoded key/value и 1 000 000 строк — не RSS-лимит; усечения истории нет.',
              'P11 добавляет committed-чтение t11 и долговечный NXO1 command journal с receipt-barrier.',
              'Версии payload и неопределённые попытки сохраняются; удаление source row не означает доставку.',
              'Native ingress, media ownership и sender остаются; live composer consumption пока не атомарно.',
              'P12 передаёт initial-dispatch admission в Rust с точным payload/ACK и запретом повторного запуска.',
              'Native executor, внутренние повторы, media и producer сохраняются; неизвестный исход требует сверки.',
              'Ни один feature-status или результат строки не повышен.', '',
              'Следующие обязательные шаги: захват несохранённого editor/IME; собственные codecs/media;',
              'связь реальных history/outbox, resend и draft-clear; оба sender-пути; crash-safe rollback.',
              'Messaging transport, подтверждения и синхронизация требуют отдельного сервера.', '',
              '## Зависимости по областям', '',
              'Для каждой строки ниже также действует общий native-host: текущий runtime использует',
              'унаследованный UI и инфраструктуру. Собственная Swift-реализация экранов должна повторить',
              'одобренную геометрию и поведение, затем пройти визуальную проверку. Подключить новый Rust',
              'к прежним экранам недостаточно для завершения независимого клиента.', '',
              '| Область | Native-зависимость | Собственная реализация/следующий шаг | Платформа | Серверная граница |',
              '| --- | --- | --- | --- | --- |']
    for prefix, dep in ledger['areaDependencies'].items():
        lines.append('| ' + ' | '.join(cell(x) for x in [prefix, dep['native'], dep['own'], dep['platform'], dep['backend']]) + ' |')
    lines += ['', '## Все сценарии', '',
              'Для каждого ID native- и платформенные зависимости указаны в таблице его области выше.',
              '«Swift-код есть» означает наличие сохранённой реализации, а не доказанное авторство,',
              'подключение к текущему native-приложению или полноту поведения. Доказательства конкретной',
              'строки перечислены в машинном [реестре](independence-status.json).', '',
              '| ID | Сценарий | Перенос | Собственный код | Backend/проверка |', '| --- | --- | --- | --- | --- |']
    for row in ledger['features']:
        lines.append('| ' + ' | '.join(cell(x) for x in [row['id'], row['name'], STATUSES[row['migrationStatus']], OWN[row['ownCodeState']], BACKENDS[row['backendState']]]) + ' |')
    lines += ['', '## Незакрытые исходники, ресурсы и зависимости', '']
    lines += ['- ' + item for item in ledger['remainingInventory']]
    lines += ['', '## Когда можно считать перенос полным', '']
    lines += [str(i + 1) + '. ' + item for i, item in enumerate(ledger['completionCriteria'])]
    lines += ['', '## Условие удаления старой реализации', '',
              ledger['retirementRule'], '',
              'Dart-архивирование P4 уже выполнено отдельно: 979 файлов, из них 769 Dart. Оно не разрешает',
              'удаление действующих native-модулей, compatibility readers, лицензий или пользовательских данных.', '',
              'Проверка: `python3 nexus-migration/render_independence_status.py --check`.',
              'Файл генерируется из `independence-status.json`; новые результаты должны ссылаться на',
              'проверяемые тесты/артефакты и не переписывать исторические статусы исходного каталога.', '']
    return '\n'.join(lines)

def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--check', action='store_true')
    args = parser.parse_args()
    ledger = load()
    output = render(ledger)
    target = HERE / 'FULL_MIGRATION_STATUS.md'
    if args.check:
        require(target.read_text() == output, 'Full migration status is stale; regenerate it')
    else:
        target.write_text(output)
    print(json.dumps({'result': 'PASS', 'features': len(ledger['features']),
                      'independentApplicationComplete': False, 'nativeSourceRetirementAllowed': False}))

if __name__ == '__main__':
    main()
