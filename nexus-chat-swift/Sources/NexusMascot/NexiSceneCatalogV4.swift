import Foundation

/// Stable semantic identities for the animation-ready Nexi V4 storyboard.
///
/// These are deliberately independent from concrete Core Animation clips. A
/// renderer can progressively map each identity to the best rig performance it
/// supports while the autonomous director keeps using stable semantic IDs.
enum NexiV4SceneID: String, CaseIterable, Codable, Hashable, Sendable {
  // Universal performances.
  case earRadar = "universal.earRadar"
  case doubleSniff = "universal.doubleSniff"
  case pawGroom = "universal.pawGroom"
  case stretchAndShake = "universal.stretchAndShake"
  case tailAmbush = "universal.tailAmbush"

  // Empty inbox.
  case foldFirstPlane = "emptyInbox.foldFirstPlane"
  case emptyInboxPeek = "emptyInbox.emptyInboxPeek"
  case messageRehearsal = "emptyInbox.messageRehearsal"
  case boomerangPlane = "emptyInbox.boomerangPlane"

  // Empty archive.
  case dustyBox = "emptyArchive.dustyBox"
  case fileItNeatly = "emptyArchive.fileItNeatly"
  case tailPillowNap = "emptyArchive.tailPillowNap"
  case forgottenStar = "emptyArchive.forgottenStar"

  // Empty search.
  case lensSweep = "emptySearch.lensSweep"
  case disappearingClues = "emptySearch.disappearingClues"
  case questionToIdea = "emptySearch.questionToIdea"
  case telescopeSurprise = "emptySearch.telescopeSurprise"

  // Empty recent search.
  case cleanSlate = "emptyRecentSearch.cleanSlate"
  case memoryBubbles = "emptyRecentSearch.memoryBubbles"
  case oversizedMap = "emptyRecentSearch.oversizedMap"
  case rewindRibbon = "emptyRecentSearch.rewindRibbon"

  // Empty calls.
  case listenBothEars = "emptyCalls.listenBothEars"
  case phantomBuzz = "emptyCalls.phantomBuzz"
  case helloRehearsal = "emptyCalls.helloRehearsal"
  case phoneJuggle = "emptyCalls.phoneJuggle"

  // No missed calls.
  case allCaughtCheck = "noMissedCalls.allCaughtCheck"
  case catchTheRing = "noMissedCalls.catchTheRing"
  case tinyHeroPose = "noMissedCalls.tinyHeroPose"
  case zeroMissedDance = "noMissedCalls.zeroMissedDance"

  // Empty conversation.
  case typingBubble = "emptyConversation.typingBubble"
  case gentleLaunch = "emptyConversation.gentleLaunch"
  case whisperBubble = "emptyConversation.whisperBubble"
  case planeLoop = "emptyConversation.planeLoop"

  // Empty saved messages.
  case carefulBookmark = "emptySavedMessages.carefulBookmark"
  case saveAStar = "emptySavedMessages.saveAStar"
  case noteTidy = "emptySavedMessages.noteTidy"
  case littleSecret = "emptySavedMessages.littleSecret"

  // Empty contacts.
  case wavePractice = "emptyContacts.wavePractice"
  case friendshipTokens = "emptyContacts.friendshipTokens"
  case emptyPhotoFrame = "emptyContacts.emptyPhotoFrame"
  case paperFriendVisit = "emptyContacts.paperFriendVisit"

  // Empty communities.
  case bubbleOrbit = "emptyCommunities.bubbleOrbit"
  case chatSprouts = "emptyCommunities.chatSprouts"
  case bubbleConductor = "emptyCommunities.bubbleConductor"
  case nexusConstellation = "emptyCommunities.nexusConstellation"
}

enum NexiV4SceneContext: Equatable, Codable, Hashable, Sendable {
  case universal
  case emptyState(NexiSceneID)

  var sceneID: NexiSceneID? {
    switch self {
    case .universal:
      nil
    case .emptyState(let scene):
      scene
    }
  }
}

enum NexiV4Prop: String, CaseIterable, Codable, Hashable, Sendable {
  case none
  case sparkle
  case paperSheet
  case paperPlane
  case inboxTray
  case dust
  case archiveBox
  case archiveCard
  case dreamGlyph
  case star
  case magnifier
  case footprints
  case questionMark
  case lightbulb
  case telescope
  case recentCard
  case cloth
  case thoughtBubble
  case map
  case timelineRibbon
  case phone
  case ringWave
  case checkmark
  case speechBubble
  case note
  case bookmark
  case pencil
  case envelope
  case lock
  case pawTokens
  case heart
  case photoFrame
  case paperFriend
  case chatBubbles
  case seed
  case wateringCan
  case musicNote
  case constellation
}

enum NexiV4Face: String, CaseIterable, Codable, Hashable, Sendable {
  case neutral
  case curious
  case pleased
  case focused
  case sleepy
  case surprised
  case bashful
  case mischievous
  case proud
  case hopeful
  case cautious
  case warm
  case puzzled
  case amused
  case relieved
  case starry
  case heroic
  case joyful
}

enum NexiV4BeatMarker: String, CaseIterable, Codable, Hashable, Sendable {
  case attention
  case anticipation
  case action
  case reaction
  case settle

  static let standardOrder: [Self] = [
    .attention, .anticipation, .action, .reaction, .settle,
  ]
}

struct NexiV4Beat: Equatable, Codable, Hashable, Sendable {
  let marker: NexiV4BeatMarker
  let cue: String
}

/// Pure storyboard metadata. It contains no layer, view, callback or input
/// event and is therefore safe to own in previews, tests and directors.
struct NexiV4SceneDefinition: Equatable, Codable, Sendable {
  let id: NexiV4SceneID
  let context: NexiV4SceneContext
  let tier: NexiBehaviorEventClass
  let duration: TimeInterval
  let props: Set<NexiV4Prop>
  let faceSequence: [NexiV4Face]
  let beats: [NexiV4Beat]

  var behaviorID: NexiBehaviorID {
    NexiBehaviorID(rawValue: id.rawValue)
  }

  var validationIssues: [String] {
    var issues: [String] = []
    let label = id.rawValue
    if !duration.isFinite || duration <= 0 {
      issues.append("\(label) has an invalid duration")
    }
    if props.isEmpty {
      issues.append("\(label) needs at least one prop marker")
    }
    if props.contains(.none), props.count > 1 {
      issues.append("\(label) combines none with a concrete prop")
    }
    if faceSequence.isEmpty {
      issues.append("\(label) needs at least one facial state")
    }
    if beats.map(\.marker) != NexiV4BeatMarker.standardOrder {
      issues.append("\(label) must contain the five story beats in order")
    }
    if beats.contains(where: {
      $0.cue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }) {
      issues.append("\(label) contains an empty beat cue")
    }
    if !Self.durationRange(for: tier).contains(duration) {
      issues.append("\(label) duration does not match its tier")
    }
    return issues
  }

  private static func durationRange(
    for tier: NexiBehaviorEventClass
  ) -> ClosedRange<TimeInterval> {
    switch tier {
    case .micro:
      0.6...2.0
    case .behavior:
      2.2...4.2
    case .hero:
      3.0...4.6
    case .rare:
      4.5...6.5
    }
  }
}

enum NexiSceneCatalogV4 {
  static let standard: [NexiV4SceneDefinition] = [
    // MARK: Universal

    entry(
      .earRadar, .universal, .micro, 1.3, [.none],
      [.neutral, .curious, .neutral],
      "Дальнее шуршание привлекает внимание",
      "Корпус замирает, взгляд фиксируется",
      "Уши поворачиваются по очереди, глаза делают две саккады",
      "Одна бровь слегка приподнимается",
      "Голова возвращается, хвост догоняет с запаздыванием"
    ),
    entry(
      .doubleSniff, .universal, .micro, 1.6, [.sparkle],
      [.neutral, .curious, .pleased],
      "Nexi замечает маленькую искру",
      "Тянет морду вперёд и набирает воздух",
      "Делает два разных вдоха носом",
      "Коротко моргает и улыбается",
      "Выдыхает всем корпусом"
    ),
    entry(
      .pawGroom, .universal, .behavior, 2.8, [.none],
      [.neutral, .focused, .bashful],
      "Nexi замечает шерстинку на лапе",
      "Поднимает лапу и наклоняет голову",
      "Приглаживает лапу и щёку",
      "Смущённо отводит взгляд",
      "Поправляет осанку и возвращает лапу"
    ),
    entry(
      .stretchAndShake, .universal, .behavior, 3.3, [.none],
      [.sleepy, .focused, .pleased],
      "Плечи слегка опускаются от усталости",
      "Nexi приседает и собирает корпус",
      "Вытягивается от стоп до ушей и коротко встряхивается",
      "Довольно щурится",
      "Переносит вес на одну ногу, хвост успокаивается последним"
    ),
    entry(
      .tailAmbush, .universal, .rare, 4.8, [.none],
      [.mischievous, .focused, .surprised, .proud],
      "Nexi боковым зрением замечает свой хвост",
      "Крадучись переносит вес",
      "Пытается поймать убегающий кончик хвоста",
      "Хвост касается носа, Nexi удивлённо замирает",
      "Делает вид, что всё было задумано"
    ),

    // MARK: Empty inbox

    entry(
      .foldFirstPlane, .emptyState(.emptyInbox), .hero, 3.7,
      [.paperSheet, .paperPlane], [.hopeful, .focused, .pleased],
      "Nexi замечает чистый лист",
      "Подбирает его и выравнивает края",
      "Складывает самолётик двумя лапами и запускает",
      "Провожает полёт с надеждой",
      "Мягко машет самолётику вслед"
    ),
    entry(
      .emptyInboxPeek, .emptyState(.emptyInbox), .behavior, 3.0,
      [.inboxTray, .dust], [.curious, .focused, .surprised, .amused],
      "Nexi смотрит на пустой лоток",
      "Привстаёт на носки и наклоняется",
      "Заглядывает внутрь, встряхивает и прислушивается",
      "Вылетевшая пылинка вызывает мягкий чих",
      "Nexi улыбается и ставит лоток ровно"
    ),
    entry(
      .messageRehearsal, .emptyState(.emptyInbox), .behavior, 3.4,
      [.none], [.hopeful, .focused, .bashful, .warm],
      "Nexi представляет нового собеседника",
      "Набирает воздух и поднимает лапу",
      "Репетирует три разных приветственных взмаха",
      "Слишком широкий взмах загибает ухо",
      "Поправляет ухо и выбирает простой тёплый жест"
    ),
    entry(
      .boomerangPlane, .emptyState(.emptyInbox), .rare, 5.2,
      [.paperPlane], [.focused, .surprised, .proud],
      "Nexi оценивает траекторию самолётика",
      "Сильно замахивается всем корпусом",
      "Самолёт делает круг за головой, Nexi пригибается",
      "Хвост неожиданно ловит самолёт",
      "Nexi смотрит на хвост и победно кивает"
    ),

    // MARK: Empty archive

    entry(
      .dustyBox, .emptyState(.emptyArchive), .behavior, 3.1,
      [.archiveBox, .dust], [.cautious, .focused, .surprised, .pleased],
      "Nexi замечает архивную коробку",
      "Осторожно берётся за крышку",
      "Приподнимает её, выпуская облачко пыли",
      "Нос дрожит, следует мягкий чих",
      "Закрывает коробку и приглаживает шерсть"
    ),
    entry(
      .fileItNeatly, .emptyState(.emptyArchive), .behavior, 3.3,
      [.archiveBox, .archiveCard], [.focused, .pleased, .proud],
      "Nexi замечает одинокую карточку",
      "Выравнивает её по краям",
      "Кладёт карточку в коробку и похлопывает крышку",
      "Крышка подпрыгивает обратно",
      "Прижимает её хвостом и довольно кивает"
    ),
    entry(
      .tailPillowNap, .emptyState(.emptyArchive), .hero, 4.3,
      [.dreamGlyph], [.sleepy, .pleased, .surprised, .sleepy],
      "Nexi начинает клевать носом",
      "Сворачивает хвост под щекой",
      "Ненадолго засыпает, над головой поднимается один Z",
      "Ухо щекочет нос и будит Nexi",
      "Сонно улыбается и медленно выпрямляется"
    ),
    entry(
      .forgottenStar, .emptyState(.emptyArchive), .rare, 5.4,
      [.archiveBox, .star], [.curious, .focused, .starry, .warm],
      "Из коробки идёт слабое свечение",
      "Nexi наклоняется и готовится искать",
      "Роется внутри и достаёт старую звезду",
      "Глаза загораются, находка прижимается к груди",
      "Звезда бережно возвращается в коробку"
    ),

    // MARK: Empty search

    entry(
      .lensSweep, .emptyState(.emptySearch), .behavior, 3.0,
      [.magnifier], [.curious, .focused, .amused],
      "Nexi замечает возможный след",
      "Достаёт лупу и ставит устойчивую стойку",
      "Сканирует пространство, линза увеличивает один глаз",
      "Переводит взгляд с пустоты на саму линзу",
      "Убирает её с доброй полуулыбкой"
    ),
    entry(
      .disappearingClues, .emptyState(.emptySearch), .behavior, 3.7,
      [.footprints], [.curious, .focused, .puzzled],
      "Перед Nexi появляется маленький отпечаток",
      "Nexi пригибается и готовится красться",
      "Следует за цепочкой исчезающих следов",
      "Последний след пропадает под поднятой стопой",
      "Nexi чешет затылок и спокойно ставит ногу"
    ),
    entry(
      .questionToIdea, .emptyState(.emptySearch), .hero, 3.9,
      [.questionMark, .lightbulb], [.puzzled, .focused, .joyful, .amused],
      "Над ухом появляется вопросительный знак",
      "Nexi наклоняет голову и собирается с мыслями",
      "Перекатывает знак между лапами, превращая в лампочку",
      "Лампочка загорается и сразу мягко гаснет",
      "Nexi пожимает плечами и улыбается"
    ),
    entry(
      .telescopeSurprise, .emptyState(.emptySearch), .rare, 5.2,
      [.telescope, .star], [.curious, .focused, .surprised, .starry],
      "Nexi замечает далёкую искру",
      "Раскладывает телескоп и упирается стопами",
      "Телескоп вытягивается, увлекая корпус вперёд",
      "Звезда в окуляре заставляет Nexi восхищённо отскочить",
      "Телескоп складывается, Nexi ещё раз смотрит без него"
    ),

    // MARK: Empty recent search

    entry(
      .cleanSlate, .emptyState(.emptyRecentSearch), .behavior, 2.6,
      [.recentCard, .cloth], [.focused, .surprised, .bashful],
      "Nexi замечает пустую карточку",
      "Берёт салфетку и прищуривается",
      "Тщательно протирает уже чистую поверхность",
      "В карточке неожиданно отражается мордочка",
      "Nexi приглаживает чёлку и ставит карточку на место"
    ),
    entry(
      .memoryBubbles, .emptyState(.emptyRecentSearch), .behavior, 3.5,
      [.thoughtBubble], [.puzzled, .focused, .amused],
      "Nexi пытается что-то вспомнить",
      "Закрывает глаза и касается виска",
      "Три облачка мыслей появляются и лопаются по очереди",
      "Nexi пытается поймать последнее",
      "Спокойно разводит лапами и возвращается в idle"
    ),
    entry(
      .oversizedMap, .emptyState(.emptyRecentSearch), .hero, 4.0,
      [.map], [.curious, .focused, .surprised, .amused],
      "Nexi находит сложенную карту",
      "Осторожно раскрывает первый сгиб",
      "Карта полностью разворачивается и скрывает корпус",
      "Из-за карты показываются только уши и глаза",
      "Nexi быстро складывает её и довольно улыбается"
    ),
    entry(
      .rewindRibbon, .emptyState(.emptyRecentSearch), .rare, 4.8,
      [.timelineRibbon], [.curious, .focused, .surprised, .relieved],
      "Рядом появляется лента недавних запросов",
      "Nexi берётся за край, пытаясь прочитать",
      "Лента сама перематывается и разворачивает Nexi на месте",
      "Nexi отпускает её и слегка пошатывается",
      "Ловит равновесие хвостом и садится ровно"
    ),

    // MARK: Empty calls

    entry(
      .listenBothEars, .emptyState(.emptyCalls), .behavior, 3.3,
      [.phone], [.curious, .focused, .amused],
      "Nexi замечает телефон",
      "Поднимает его к одному уху",
      "Ждёт и быстро перекладывает ко второму",
      "Оба уха вопросительно поднимаются",
      "Nexi мягко улыбается и кладёт телефон"
    ),
    entry(
      .phantomBuzz, .emptyState(.emptyCalls), .behavior, 3.4,
      [.phone, .ringWave], [.curious, .focused, .surprised, .bashful],
      "Nexi слышит тихую вибрацию",
      "Проверяет телефон и обе стороны корпуса",
      "Вибрация повторяется, пока Nexi ищет источник",
      "Оказывается, хвост постукивал по телефону",
      "Nexi отодвигает хвост и смущённо улыбается"
    ),
    entry(
      .helloRehearsal, .emptyState(.emptyCalls), .hero, 3.6,
      [.phone], [.focused, .puzzled, .pleased],
      "Nexi решает потренироваться перед звонком",
      "Прочищает горло и подносит телефон",
      "Без звука произносит три варианта приветствия",
      "Оценивает последний вариант поднятой бровью",
      "Одобрительно кивает и опускает телефон"
    ),
    entry(
      .phoneJuggle, .emptyState(.emptyCalls), .rare, 4.9,
      [.phone], [.focused, .surprised, .relieved],
      "Телефон начинает выскальзывать",
      "Nexi резко собирает корпус",
      "Перебрасывает телефон между лапами и хвостом",
      "Ловит его у самого пола с широко раскрытыми глазами",
      "Прижимает к груди, выдыхает и ставит безопасно"
    ),

    // MARK: No missed calls

    entry(
      .allCaughtCheck, .emptyState(.noMissedCalls), .behavior, 2.7,
      [.phone, .checkmark], [.focused, .warm, .proud],
      "Nexi смотрит на телефон",
      "Подносит экран ближе к глазам",
      "На экране появляется аккуратная галочка",
      "Nexi показывает короткий thumbs-up",
      "Возвращает лапу и довольно виляет хвостом"
    ),
    entry(
      .catchTheRing, .emptyState(.noMissedCalls), .behavior, 3.5,
      [.ringWave, .checkmark], [.curious, .focused, .surprised, .proud],
      "Nexi замечает летящую звуковую волну",
      "Ставит лапы как мягкую ловушку",
      "Ловит волну и сжимает её в галочку",
      "Удивляется собственной ловкости",
      "Кладёт галочку на экран и кивает"
    ),
    entry(
      .tinyHeroPose, .emptyState(.noMissedCalls), .hero, 3.7,
      [.phone], [.focused, .heroic, .bashful],
      "Nexi проверяет спокойный экран",
      "Выпрямляет грудь и устойчиво ставит стопы",
      "Хвост развевается, Nexi принимает геройскую позу",
      "Понимает, что немного переиграл",
      "Смущённо опускает плечи и улыбается"
    ),
    entry(
      .zeroMissedDance, .emptyState(.noMissedCalls), .rare, 5.0,
      [.phone, .checkmark], [.joyful, .focused, .surprised, .proud],
      "Три галочки возникают в ритме",
      "Nexi готовится попасть в такт",
      "Исполняет короткую трёхдольную пляску с телефоном",
      "На последнем шаге почти роняет телефон и ловит",
      "Кланяется и спокойно возвращается в стойку"
    ),

    // MARK: Empty conversation

    entry(
      .typingBubble, .emptyState(.emptyConversation), .behavior, 3.0,
      [.speechBubble], [.curious, .focused, .amused],
      "Nexi замечает пустой речевой пузырь",
      "Поднимает лапы над тремя точками",
      "Отбивает ритм, постепенно раздувая пузырь",
      "Пузырь неожиданно складывается в улыбку",
      "Nexi отвечает улыбкой и отпускает его"
    ),
    entry(
      .gentleLaunch, .emptyState(.emptyConversation), .behavior, 3.5,
      [.paperPlane], [.focused, .hopeful, .pleased],
      "Nexi подбирает готовый самолётик",
      "Проверяет направление воображаемого ветра",
      "Мягко запускает самолёт снизу вверх",
      "Глаза и уши следуют за дугой",
      "Nexi прикладывает лапу ко лбу и смотрит вслед"
    ),
    entry(
      .whisperBubble, .emptyState(.emptyConversation), .hero, 3.6,
      [.speechBubble, .sparkle], [.curious, .focused, .surprised, .joyful],
      "Nexi замечает маленький пузырь у лапы",
      "Наклоняется и набирает воздух",
      "Шепчет в пузырь, постепенно увеличивая его",
      "Пузырь щекочет ухо и лопается",
      "Nexi вздрагивает, затем беззвучно смеётся"
    ),
    entry(
      .planeLoop, .emptyState(.emptyConversation), .rare, 5.1,
      [.paperPlane], [.focused, .surprised, .proud],
      "Самолётик лежит рядом с Nexi",
      "Nexi примеряется и делает точный замах",
      "Самолёт облетает голову, проходит под хвостом и возвращается",
      "Nexi ловит его не глядя и сам удивляется",
      "Делает маленький поклон"
    ),

    // MARK: Empty saved messages

    entry(
      .carefulBookmark, .emptyState(.emptySavedMessages), .behavior, 3.1,
      [.note, .bookmark], [.focused, .pleased, .surprised, .focused],
      "Nexi открывает заметку",
      "Пробегает глазами условные строки",
      "Вставляет бирюзовую закладку и разглаживает страницу",
      "Угол страницы снова загибается",
      "Nexi аккуратно поправляет и прижимает его лапой"
    ),
    entry(
      .saveAStar, .emptyState(.emptySavedMessages), .behavior, 3.5,
      [.star, .note], [.curious, .surprised, .warm],
      "Nexi замечает падающую искру",
      "Складывает лапы чашечкой",
      "Ловит звезду и переносит её на страницу",
      "Заметка на секунду тепло светится",
      "Nexi закрывает её и прижимает к груди"
    ),
    entry(
      .noteTidy, .emptyState(.emptySavedMessages), .hero, 3.8,
      [.note], [.focused, .surprised, .pleased],
      "Три карточки начинают падать вразнобой",
      "Nexi расставляет лапы для ловли",
      "Сортирует карточки, последнюю подталкивает хвостом",
      "Готовая стопка опасно кренится",
      "Nexi выравнивает её носом и кивает"
    ),
    entry(
      .littleSecret, .emptyState(.emptySavedMessages), .rare, 5.0,
      [.pencil, .note, .envelope, .lock], [.cautious, .focused, .proud, .warm],
      "Nexi внимательно смотрит по сторонам",
      "Подтягивает заметку и карандаш",
      "Пишет, складывает лист в конверт и закрывает замком",
      "Проверяет замочек и делает жест тишины самому себе",
      "Убирает конверт и расслабляется"
    ),

    // MARK: Empty contacts

    entry(
      .wavePractice, .emptyState(.emptyContacts), .behavior, 3.3,
      [.none], [.hopeful, .focused, .bashful, .warm],
      "Nexi представляет нового знакомого",
      "Поднимает лапу перед собой",
      "Пробует официальный и слишком быстрый жесты",
      "Понимает их нелепость и смущённо улыбается",
      "Выбирает простой тёплый взмах"
    ),
    entry(
      .friendshipTokens, .emptyState(.emptyContacts), .behavior, 3.4,
      [.pawTokens, .heart], [.curious, .focused, .warm, .hopeful],
      "Nexi находит два жетона-лапки",
      "Поднимает их на уровень глаз",
      "Соединяет жетоны, создавая маленькое сердце",
      "Замечает свободное место рядом",
      "Оставляет жетоны ждать нового друга"
    ),
    entry(
      .emptyPhotoFrame, .emptyState(.emptyContacts), .hero, 3.7,
      [.photoFrame], [.curious, .focused, .surprised, .amused],
      "Nexi поднимает пустую рамку",
      "Примеряется к ней и выравнивает",
      "Сначала в рамку попадает ухо, затем только хвост",
      "Nexi отодвигает её и наконец помещается целиком",
      "Одобрительно кивает и ставит рамку рядом"
    ),
    entry(
      .paperFriendVisit, .emptyState(.emptyContacts), .rare, 5.2,
      [.paperFriend, .speechBubble], [.curious, .cautious, .surprised, .warm],
      "Из пузыря выглядывает бумажный зверёк",
      "Nexi осторожно протягивает лапу",
      "Зверёк запрыгивает на плечо и трётся об ухо",
      "Nexi тепло удивляется",
      "Зверёк машет и складывается обратно в пузырь"
    ),

    // MARK: Empty communities

    entry(
      .bubbleOrbit, .emptyState(.emptyCommunities), .behavior, 3.4,
      [.chatBubbles], [.curious, .focused, .pleased],
      "Nexi замечает три разрозненных пузыря",
      "Разводит лапы и следит за каждым",
      "Запускает пузыри по орбитам и сближает",
      "Пузыри складываются в устойчивое кольцо",
      "Nexi отпускает кольцо вверх и провожает хвостом"
    ),
    entry(
      .chatSprouts, .emptyState(.emptyCommunities), .behavior, 4.0,
      [.seed, .wateringCan, .chatBubbles], [.curious, .focused, .surprised, .proud],
      "Nexi находит маленькое семя-пузырь",
      "Сажает его и готовит лейку",
      "Поливает, выращивая три пузыря-листочка",
      "От неожиданности мягко садится на хвост",
      "Встаёт и гордо поправляет росток"
    ),
    entry(
      .bubbleConductor, .emptyState(.emptyCommunities), .hero, 4.1,
      [.chatBubbles, .musicNote], [.focused, .joyful, .surprised, .proud],
      "Nexi замечает внутренний ритм пузырей",
      "Поднимает хвост как дирижёрскую палочку",
      "Управляет тремя пузырями-нотами",
      "Один сбивается, Nexi ловит его лапой",
      "Возвращает пузырь в строй и кланяется"
    ),
    entry(
      .nexusConstellation, .emptyState(.emptyCommunities), .rare, 5.6,
      [.constellation], [.curious, .focused, .starry, .warm],
      "Вокруг загораются отдельные точки",
      "Nexi поднимает кончик хвоста",
      "Соединяет точки бирюзовыми линиями в созвездие N",
      "Созвездие оживает и мягко пульсирует",
      "Nexi любуется и отпускает точки в фон"
    ),
  ]

  static let byID: [NexiV4SceneID: NexiV4SceneDefinition] =
    standard.reduce(into: [:]) { result, definition in
      result[definition.id] = definition
    }

  static let byBehaviorID: [NexiBehaviorID: NexiV4SceneDefinition] =
    standard.reduce(into: [:]) { result, definition in
      result[definition.behaviorID] = definition
    }

  static func definition(
    for id: NexiV4SceneID
  ) -> NexiV4SceneDefinition? {
    byID[id]
  }

  static func definition(
    for behaviorID: NexiBehaviorID
  ) -> NexiV4SceneDefinition? {
    byBehaviorID[behaviorID]
  }

  /// Returns the four authored context stories and, by default, the five
  /// universal performances that are also eligible in that empty state.
  static func definitions(
    for context: NexiSceneID,
    includingUniversal: Bool = true
  ) -> [NexiV4SceneDefinition] {
    standard.filter { definition in
      switch definition.context {
      case .universal:
        includingUniversal
      case .emptyState(let scene):
        scene == context
      }
    }
  }

  static var validationIssues: [String] {
    var issues = standard.flatMap(\.validationIssues)
    let ids = standard.map(\.id)
    if standard.count != 45 {
      issues.append("V4 catalog must contain exactly 45 scenes")
    }
    if Set(ids).count != ids.count {
      issues.append("V4 scene identifiers must be unique")
    }
    if Set(ids) != Set(NexiV4SceneID.allCases) {
      issues.append("V4 catalog and NexiV4SceneID are out of sync")
    }

    let universal = standard.filter { $0.context == .universal }
    if universal.count != 5 {
      issues.append("V4 catalog must contain five universal scenes")
    }
    let expectedUniversalTiers: Set<NexiBehaviorEventClass> = [
      .micro, .behavior, .rare,
    ]
    if Set(universal.map(\.tier)) != expectedUniversalTiers {
      issues.append("Universal scenes must cover micro, behavior and rare")
    }

    for context in NexiSceneID.allCases {
      let scoped = standard.filter {
        $0.context == .emptyState(context)
      }
      if scoped.count != 4 {
        issues.append("\(context.rawValue) must contain four scoped scenes")
      }
      let requiredTiers: Set<NexiBehaviorEventClass> = [
        .behavior, .hero, .rare,
      ]
      if !requiredTiers.isSubset(of: Set(scoped.map(\.tier))) {
        issues.append("\(context.rawValue) misses a required story tier")
      }
    }
    return issues
  }

  private static func entry(
    _ id: NexiV4SceneID,
    _ context: NexiV4SceneContext,
    _ tier: NexiBehaviorEventClass,
    _ duration: TimeInterval,
    _ props: Set<NexiV4Prop>,
    _ faces: [NexiV4Face],
    _ attention: String,
    _ anticipation: String,
    _ action: String,
    _ reaction: String,
    _ settle: String
  ) -> NexiV4SceneDefinition {
    NexiV4SceneDefinition(
      id: id,
      context: context,
      tier: tier,
      duration: duration,
      props: props,
      faceSequence: faces,
      beats: [
        NexiV4Beat(marker: .attention, cue: attention),
        NexiV4Beat(marker: .anticipation, cue: anticipation),
        NexiV4Beat(marker: .action, cue: action),
        NexiV4Beat(marker: .reaction, cue: reaction),
        NexiV4Beat(marker: .settle, cue: settle),
      ]
    )
  }
}
