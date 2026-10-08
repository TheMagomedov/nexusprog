#if DEBUG || NEXUS_LOCAL_PREVIEW
import Foundation

/// Authored examples for the explicitly isolated local preview. They are not
/// fetched posts, real user endorsements, or ordinary Release seed data.
public enum FeedFixtures {
    public static let designCommunity = FeedCommunity(id: "local-design", name: "Дизайн повседневности")
    public static let technologyCommunity = FeedCommunity(id: "local-technology", name: "Технологии рядом")

    public static func posts(now: Date = Date()) -> [FeedPost] {
        let authors = [
            FeedAuthor(id: "local-author-anna", name: "Анна", subtitle: "Иллюстративный автор"),
            FeedAuthor(id: "local-author-lev", name: "Лев", subtitle: "Иллюстративный автор"),
            FeedAuthor(id: "local-author-mira", name: "Мира", subtitle: "Иллюстративный автор"),
        ]
        let notes: [(FeedCategory, String, String, [String])] = [
            (.design, "Меньше решений на одном экране", "Удобный интерфейс помогает закончить одно дело. Для своей заметки я оставила заголовок, текст и одно главное действие. Всё остальное можно открыть по запросу. Как вы решаете, что оставить на экране?", ["интерфейс", "наблюдения"]),
            (.technology, "День без лишних уведомлений", "Небольшой эксперимент: оставить звук только у личных сообщений, а новости читать в отдельное время. В локальной ленте можно подписаться на автора и вернуться к сохранённому позже.", ["привычки", "внимание"]),
            (.life, "Маршрут для короткой прогулки", "Пройти знакомую улицу в обратную сторону, найти три новых детали и записать одну мысль. Хорошая идея не обязательно требует длинного путешествия.", ["город", "прогулки"]),
            (.questions, "Как вы храните полезные заметки?", "Нужна простая система: быстро сохранить, затем найти через месяц. Используете темы, подборки или поиск по словам? Поделитесь подходом в ответах.", ["заметки", "вопрос"]),
            (.design, "Когда пустое место помогает", "Отступы показывают, какие элементы связаны. Если всё прижато друг к другу, читателю приходится разбирать структуру самостоятельно. Попробуйте сначала убрать одну рамку, а затем добавить воздуха.", ["типографика", "детали"]),
            (.technology, "Что происходит без сети", "Хороший локальный сценарий сохраняет работу и честно показывает, где она находится. Эта демонстрационная лента хранит изменения на устройстве; другие люди их не получают.", ["offline", "разработка"]),
            (.life, "Подборка вместо бесконечного списка", "Назовите подборку по делу, которое хотите закончить: «Для поездки» или «Идеи на выходные». Так сохранённое становится понятнее, чем папка «Разное».", ["подборки", "планирование"]),
            (.questions, "Что делает сообщество уютным?", "Понятные правила, внимательные ответы и возможность обжаловать решение — три вещи, с которых стоит начать. Какое правило помогало вам в небольшом сообществе?", ["сообщество", "обсуждение"]),
        ]
        return (0..<24).map { index in
            let note = notes[index % notes.count]
            let id = String(format: "local-post-%03d", index + 1)
            let community: FeedCommunity? = note.0 == .design ? designCommunity
                : note.0 == .technology ? technologyCommunity : nil
            let question = note.0 == .questions
            let comment = FeedComment(id: id + "-answer", postID: id,
                author: authors[(index + 1) % authors.count],
                body: "Я начинаю с небольшого списка и пересматриваю его раз в неделю. Это пример локального ответа.",
                createdAt: now.addingTimeInterval(-Double(index + 1) * 3_600 + 60))
            return FeedPost(id: id, author: authors[index % authors.count], community: community,
                kind: question ? .question : .text, category: note.0,
                title: index < notes.count ? note.1 : note.1 + " · заметка \(index / notes.count + 1)",
                body: note.2, tags: note.3,
                createdAt: now.addingTimeInterval(-Double(index + 1) * 3_600),
                likeCount: 0, comments: question ? [comment] : [],
                isCuratorPick: index == 0 || index == 5, isIllustrative: true)
        }
    }
}
#endif
