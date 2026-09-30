import Testing
@testable import NexusChatList

@Suite("Chat-list notice presentation")
struct ChatListNoticePresentationTests {
    private let sensitiveCandidate =
        "https://internal.nexus.test/profile?token=secret"

    @Test("Inline load failures never expose arbitrary error payloads")
    func inlineLoadFailureIsSanitized() {
        let notice = ChatListNoticePresentationPolicy.inlineLoadFailure(
            candidate: sensitiveCandidate
        )

        #expect(
            notice.message
                == "Не удалось обновить список чатов. Повторите попытку."
        )
        #expect(notice.tone == .warning)
        #expect(notice.accessibilityIdentifier == "chat-list-inline-error")
        expectNoSensitivePayload(in: notice.message)
    }

    @Test("Search failures distinguish cached fallback without leaking details")
    func searchFailureIsSanitized() {
        let unavailable = ChatListNoticePresentationPolicy.searchFailure(
            candidate: sensitiveCandidate,
            hasCachedResults: false
        )
        let cached = ChatListNoticePresentationPolicy.searchFailure(
            candidate: sensitiveCandidate,
            hasCachedResults: true
        )

        #expect(
            unavailable.message
                == "Поиск временно недоступен. Повторите попытку."
        )
        #expect(unavailable.systemImage == "wifi.slash")
        #expect(unavailable.tone == .warning)
        #expect(
            cached.message
                == "Не удалось обновить поиск. Показаны сохранённые результаты."
        )
        #expect(cached.systemImage == "clock.arrow.circlepath")
        #expect(cached.tone == .warning)
        #expect(
            cached.accessibilityIdentifier == "chat-list-search-error"
        )
        expectNoSensitivePayload(in: unavailable.message)
        expectNoSensitivePayload(in: cached.message)
    }

    @Test("Search selection uses a stable safe presentation")
    func searchSelectionFailureIsStable() {
        let notice = ChatListNoticePresentationPolicy.searchSelectionFailure

        #expect(notice.message == "Не удалось открыть результат. Обновите поиск.")
        #expect(notice.tone == .warning)
        #expect(
            notice.accessibilityIdentifier
                == "chat-list-search-selection-error"
        )
    }

    @Test("Search shows one notice and the direct selection failure wins")
    func searchNoticeHasSinglePriority() {
        let notice = ChatListNoticePresentationPolicy.currentSearchNotice(
            selectionFailed: true,
            remoteFailureCandidate: sensitiveCandidate,
            hasCachedResults: true
        )

        #expect(
            notice == ChatListNoticePresentationPolicy.searchSelectionFailure
        )
        #expect(
            ChatListNoticePresentationPolicy.currentSearchNotice(
                selectionFailed: false,
                remoteFailureCandidate: nil,
                hasCachedResults: false
            ) == nil
        )
    }

    @Test("Management success admits only controlled messages")
    func managementSuccessUsesWhitelist() {
        let known = ChatListNoticePresentationPolicy.managementSuccess(
            candidate: "Чат скрыт"
        )
        let unknown = ChatListNoticePresentationPolicy.managementSuccess(
            candidate: sensitiveCandidate
        )

        #expect(known.message == "Чат скрыт")
        #expect(known.tone == .success)
        #expect(unknown.message == "Изменение сохранено")
        #expect(unknown.tone == .success)
        #expect(
            unknown.accessibilityIdentifier
                == "chat-list-management-success"
        )
        expectNoSensitivePayload(in: unknown.message)
    }

    @Test("Management failure admits only the controlled cache warning")
    func managementFailureUsesSafeCopy() {
        let cacheWarning =
            "Чат изменён на сервере, но локальное хранилище требует повторной синхронизации."
        let known = ChatListNoticePresentationPolicy.managementFailure(
            candidate: cacheWarning
        )
        let unknown = ChatListNoticePresentationPolicy.managementFailure(
            candidate: sensitiveCandidate
        )

        #expect(known.message == cacheWarning)
        #expect(known.tone == .warning)
        #expect(known.systemImage == "arrow.triangle.2.circlepath")
        #expect(
            known.accessibilityIdentifier
                == "chat-list-management-warning"
        )
        #expect(
            unknown.message
                == "Не удалось изменить чат. Повторите попытку."
        )
        #expect(unknown.tone == .critical)
        #expect(
            unknown.accessibilityIdentifier
                == "chat-list-management-error"
        )
        expectNoSensitivePayload(in: unknown.message)
    }

    @Test("Management shows one notice and failure takes priority over success")
    func managementNoticeHasSinglePriority() {
        let cacheWarning =
            "Чат изменён на сервере, но локальное хранилище требует повторной синхронизации."
        let notice = ChatListNoticePresentationPolicy.currentManagementNotice(
            successCandidate: "Чат скрыт",
            failureCandidate: cacheWarning
        )

        #expect(notice?.message == cacheWarning)
        #expect(notice?.tone == .warning)
        #expect(
            ChatListNoticePresentationPolicy.currentManagementNotice(
                successCandidate: nil,
                failureCandidate: nil
            ) == nil
        )
    }

    @Test("Hidden-chat load failure is safe and uses the shared warning style")
    func hiddenLoadFailureIsSanitized() {
        let notice = ChatListNoticePresentationPolicy.hiddenLoadFailure(
            candidate: sensitiveCandidate
        )

        #expect(
            notice.message
                == "Не удалось загрузить скрытые чаты. Повторите попытку."
        )
        #expect(notice.systemImage == "wifi.slash")
        #expect(notice.tone == .warning)
        #expect(notice.accessibilityIdentifier == "hidden-chats-load-error")
        expectNoSensitivePayload(in: notice.message)
    }

    @Test("Hidden chats select exactly one failure-priority notice")
    func hiddenChatsNoticeHasSinglePriority() {
        let cacheWarning =
            "Чат изменён на сервере, но локальное хранилище требует повторной синхронизации."
        let managementFailure = ChatListNoticePresentationPolicy
            .currentHiddenChatsNotice(
                successCandidate: "Чат скрыт",
                managementFailureCandidate: cacheWarning,
                loadFailureCandidate: sensitiveCandidate
            )
        let loadFailure = ChatListNoticePresentationPolicy
            .currentHiddenChatsNotice(
                successCandidate: "Чат скрыт",
                managementFailureCandidate: nil,
                loadFailureCandidate: sensitiveCandidate
            )
        let success = ChatListNoticePresentationPolicy
            .currentHiddenChatsNotice(
                successCandidate: "Чат скрыт",
                managementFailureCandidate: nil,
                loadFailureCandidate: nil
            )

        #expect(managementFailure?.message == cacheWarning)
        #expect(managementFailure?.tone == .warning)
        #expect(
            managementFailure?.accessibilityIdentifier
                == "chat-list-management-warning"
        )
        #expect(
            loadFailure?.message
                == "Не удалось загрузить скрытые чаты. Повторите попытку."
        )
        #expect(loadFailure?.tone == .warning)
        #expect(success?.message == "Чат скрыт")
        #expect(success?.tone == .success)
    }

    private func expectNoSensitivePayload(in message: String) {
        #expect(!message.contains("internal"))
        #expect(!message.contains("secret"))
        #expect(!message.contains("token="))
    }
}
