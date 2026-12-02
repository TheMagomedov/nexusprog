import NexusDesignSystem
import SwiftUI

struct FeedLibraryView: View {
    @Environment(\.locale) private var locale
    private func copy(_ russian: String, _ english: String) -> String {
        locale.language.languageCode?.identifier == "ru" ? russian : english
    }
    @Environment(\.dismiss) private var dismiss
    @Bindable var store: NexusFeedStore
    let onShare: @MainActor (String) -> Void
    @State private var collectionID: String?
    @State private var savedPosts: [FeedPost] = []
    @State private var loading = false
    @State private var sheet: FeedSheetRoute?
    @State private var showsCreate = false
    @State private var collectionName = ""
    @State private var renaming: FeedCollection?
    @State private var deleting: FeedCollection?
    @State private var window = NexusFeedStore.PostWindow()
    private var server: Bool { store.storageMode == .serverReadOnly }
    private var query: FeedQuery { FeedQuery(savedOnly: true, collectionID: server ? collectionID : nil) }
    private var isLoading: Bool { server ? window.isLoading : loading }
    @ScaledMetric(relativeTo: .subheadline) private var collectionTitleLineHeight = 21.0
    @ScaledMetric(relativeTo: .caption) private var collectionCountLineHeight = 17.0

    private var posts: [FeedPost] {
        if server { return window.posts(in: store, query: query) }
        let current = savedPosts.compactMap { store.visiblePost(id: $0.id) }
        guard let collectionID else { return current }
        guard let collection = store.collections.first(where: { $0.id == collectionID }) else { return [] }
        let included = Set(collection.postIDs)
        return current.filter { included.contains($0.id) }
    }

    var body: some View {
        NavigationStack {
            ZStack {
                FeedFormBackground()
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 12) {
                        if store.storageMode == .local {
                            FeedSectionHeading(title: copy("То, к чему хочется вернуться", "Worth coming back to"), subtitle: copy("Сохраняйте публикации и собирайте свои подборки.", "Save posts and organize your own collections."))
                        }
                        collectionSelector
                        if let collection = store.collections.first(where: { $0.id == collectionID }) {
                            HStack {
                                Text(collection.name).font(.headline)
                                Spacer()
                                if store.storageMode == .local {
                                Menu {
                                    Button(copy("Переименовать", "Rename"), systemImage: "pencil") {
                                        collectionName = collection.name; renaming = collection
                                    }
                                    Button(copy("Удалить подборку", "Delete collection"), systemImage: "trash", role: .destructive) { deleting = collection }
                                } label: { Image(systemName: "ellipsis").font(.system(size: 20, weight: .semibold)).frame(width: 48, height: 48) }
                                .accessibilityLabel(copy("Настройки подборки", "Collection settings"))
                                }
                            }
                        }
                        if isLoading && (!server || posts.isEmpty) { ProgressView().frame(maxWidth: .infinity).padding(28) }
                        if !isLoading && posts.isEmpty && (!server || window.finished(in: store, query: query)) {
                            FeedEmptyView(title: copy("Здесь пока пусто", "Nothing here yet"), message: store.storageMode == .serverReadOnly ? copy("Нет доступных сохранённых публикаций.", "No saved posts are available.") : copy("Нажмите закладку под публикацией или добавьте её в подборку через меню.", "Tap the bookmark below a post or add it to a collection from its menu."), symbol: "bookmark")
                                .accessibilityIdentifier("feed-library-empty")
                        }
                        ForEach(posts) { post in
                            FeedPostCardView(store: store, post: post, isTimeline: true,
                                             open: { sheet = .post(post.id) }, author: { sheet = .author(post) }, share: onShare,
                                             report: { sheet = .report(post) }, collect: { sheet = .collect(post) },
                                             edit: { sheet = .edit(post) })
                            if store.storageMode == .local, let collectionID {
                                Button(copy("Убрать из подборки", "Remove from collection"), systemImage: "folder.badge.minus") {
                                    Task {
                                        await store.perform(.setCollectionPost(collectionID: collectionID, postID: post.id, included: false))
                                    }
                                }.font(.subheadline).frame(minHeight: 48)
                            }
                        }
                        if server { FeedPostPageControl(window: window, store: store, query: query) }
                        if let error = store.errorMessage {
                            NexusStatusNotice(message: FeedInterfaceCopy.systemMessage(error, locale: locale), tone: .critical, accessibilityIdentifier: "feed-library-error")
                        }
                    }.frame(maxWidth: 680).frame(maxWidth: .infinity).padding(16)
                        .accessibilityElement(children: .contain)
                        .accessibilityIdentifier("feed-library-content")
                }
            }
            .feedPostWindowRefresh(window, store: store, query: query)
            .navigationTitle(copy("Сохранённое", "Saved")).feedInlineTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(copy("Закрыть", "Close")) { dismiss() }.accessibilityIdentifier("feed-library-close")
                }
                if store.storageMode == .local {
                ToolbarItem(placement: .primaryAction) {
                    Button { collectionName = ""; showsCreate = true } label: { Image(systemName: "folder.badge.plus") }
                        .accessibilityLabel(copy("Создать подборку", "Create collection"))
                        .accessibilityIdentifier("feed-library-create")
                }
                }
            }
            .onDisappear { window.pause(in: store, query: query) }
            .task(id: FeedPostListTaskKey(store, query: query)) {
                if server { await window.open(in: store, query: query); return }
                loading = true
                // A single saved catalogue supplies both collection covers and
                // the selected timeline; changing folders never starts N queries.
                let loaded = await store.collectionPosts(nil)
                guard !Task.isCancelled else { return }
                savedPosts = loaded; loading = false
                if let collectionID, !store.collections.contains(where: { $0.id == collectionID }) {
                    self.collectionID = nil
                }
            }
            .onChange(of: store.isRevoked) { _, revoked in
                if revoked { savedPosts = []; collectionID = nil; loading = false }
            }
            .alert(copy("Новая подборка", "New collection"), isPresented: $showsCreate) {
                TextField(copy("Название", "Name"), text: $collectionName)
                Button(copy("Отмена", "Cancel"), role: .cancel) {}
                Button(copy("Создать", "Create")) { Task { await store.perform(.createCollection(name: collectionName)) } }
                    .disabled(collectionName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || collectionName.count > 60)
            }
            .alert(copy("Переименовать подборку", "Rename collection"), isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
                TextField(copy("Название", "Name"), text: $collectionName)
                Button(copy("Отмена", "Cancel"), role: .cancel) { renaming = nil }
                Button(copy("Сохранить", "Save")) {
                    guard let value = renaming else { return }
                    Task { await store.perform(.renameCollection(id: value.id, name: collectionName)); renaming = nil }
                }.disabled(collectionName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || collectionName.count > 60)
            }
            .confirmationDialog(copy("Удалить подборку? Сами публикации останутся в сохранённом.", "Delete this collection? The posts will remain in Saved."),
                                isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), titleVisibility: .visible) {
                Button(copy("Удалить", "Delete"), role: .destructive) {
                    guard let value = deleting else { return }
                    Task {
                        await store.perform(.deleteCollection(id: value.id))
                        if store.errorMessage == nil { collectionID = nil }
                        deleting = nil
                    }
                }
                Button(copy("Отмена", "Cancel"), role: .cancel) { deleting = nil }
            }
            .sheet(item: $sheet) { route in FeedSheetView(route: route, store: store, onShare: onShare) }
        }
    }

    private var collectionSelector: some View {
        let loaded = server ? posts : savedPosts
        let savedByID = Dictionary(uniqueKeysWithValues: loaded.map { ($0.id, $0) })
        return ScrollView(.horizontal) {
            LazyHStack(alignment: .top, spacing: 12) {
                collectionButton(id: nil, name: copy("Все сохранённые", "All saved posts"),
                                 count: loaded.count, cover: loaded.first)
                ForEach(store.collections) { collection in
                    let visible = collection.postIDs.reversed().compactMap { savedByID[$0] }
                    collectionButton(id: collection.id, name: collection.name,
                                     count: visible.count, cover: visible.first)
                }
            }.padding(.vertical, 2)
        }
        .frame(height: 90 + collectionTitleLineHeight * 2 + collectionCountLineHeight + 18)
        .scrollIndicators(.hidden)
        .accessibilityIdentifier("feed-library-collections")
    }

    private func collectionButton(id: String?, name: String, count: Int, cover: FeedPost?) -> some View {
        let selected = collectionID == id
        return Button { collectionID = id } label: {
            VStack(alignment: .leading, spacing: 7) {
                collectionCover(cover)
                    .frame(width: 148, height: 90).clipped()
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                    .overlay {
                        RoundedRectangle(cornerRadius: 12)
                            .strokeBorder(selected ? NexusColor.electricBlue : Color.primary.opacity(0.07), lineWidth: selected ? 2 : 0.5)
                    }
                Text(name).font(.subheadline.weight(selected ? .semibold : .medium))
                    .lineLimit(2).frame(maxWidth: .infinity, alignment: .leading)
                if store.storageMode == .local {
                    Text(copy("Публикаций: \(count)", "Posts: \(count)")).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }
            }
            .frame(width: 148, alignment: .topLeading).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(name)
        .accessibilityValue(store.storageMode == .local ? copy("Публикаций: \(count)", "Posts: \(count)") : "")
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier(id.map { "feed-library-collection-" + $0 } ?? "feed-library-all")
    }

    @ViewBuilder
    private func collectionCover(_ post: FeedPost?) -> some View {
        if let photo = post?.media.first(where: { $0.kind == .photo }) {
            // The tile resolves only a validated file owned by this account.
            FeedMediaTileView(store: store, media: photo, maximumPixelSize: 480)
        } else {
            ZStack(alignment: .topLeading) {
                Color.primary.opacity(0.045)
                if let post {
                    let excerpt = !post.title.isEmpty ? post.title : !post.body.isEmpty ? post.body : post.poll?.question ?? ""
                    VStack(alignment: .leading, spacing: 6) {
                        if let media = post.media.first {
                            Image(systemName: media.kind == .video ? "play.rectangle" : "waveform")
                                .font(.title3).foregroundStyle(.secondary)
                        } else if post.poll != nil {
                            Image(systemName: "chart.bar.xaxis").font(.title3).foregroundStyle(.secondary)
                        }
                        if !excerpt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            FeedFormattedText(text: excerpt).font(.caption).lineLimit(3).foregroundStyle(.secondary)
                        } else if post.media.isEmpty && post.poll == nil {
                            Image(systemName: "folder").font(.title2).foregroundStyle(.secondary)
                        }
                    }.padding(12)
                } else {
                    Image(systemName: "folder").font(.title2).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
    }

}

struct FeedCollectionPickerView: View {
    @Environment(\.locale) private var locale
    private func copy(_ russian: String, _ english: String) -> String {
        locale.language.languageCode?.identifier == "ru" ? russian : english
    }
    @Environment(\.dismiss) private var dismiss
    @Bindable var store: NexusFeedStore
    let post: FeedPost
    @State private var name = ""

    var body: some View {
        NavigationStack {
            Form {
                if !store.collections.isEmpty {
                    Section {
                        ForEach(store.collections) { collection in
                            let included = collection.postIDs.contains(post.id)
                            Button {
                                Task { await store.perform(.setCollectionPost(collectionID: collection.id, postID: post.id, included: !included)) }
                            } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: "folder").foregroundStyle(.secondary)
                                    Text(collection.name).foregroundStyle(.primary).frame(maxWidth: .infinity, alignment: .leading)
                                    Image(systemName: included ? "checkmark.circle.fill" : "circle")
                                        .font(.system(size: 22)).foregroundStyle(included ? Color.primary : .secondary)
                                        .accessibilityHidden(true)
                                }.frame(minHeight: 36).contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(included ? .isSelected : [])
                            .disabled(store.isWorking)
                            .accessibilityIdentifier("feed-collection-row-\(collection.id)")
                        }
                    } footer: {
                        Text(post.title.isEmpty ? String(post.body.prefix(100)) : post.title)
                    }
                }
                Section {
                    TextField(copy("Название новой подборки", "New collection name"), text: $name).frame(minHeight: 32)
                        .accessibilityIdentifier("feed-collection-name")
                    Button {
                        let submitted = name
                        Task {
                            await store.perform(.createCollection(name: submitted))
                            if store.errorMessage == nil && name == submitted { name = "" }
                        }
                    } label: {
                        Label(copy("Создать подборку", "Create collection"), systemImage: "plus")
                            .frame(minHeight: 32)
                    }
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || name.count > 60 || store.isWorking)
                    .accessibilityIdentifier("feed-collection-create")
                }
                if let error = store.errorMessage {
                    Section {
                        NexusStatusNotice(message: FeedInterfaceCopy.systemMessage(error, locale: locale), tone: .critical, accessibilityIdentifier: "feed-collection-error")
                    }
                }
            }
            .feedFormStyle()
            .navigationTitle(copy("Подборки", "Collections")).feedInlineTitle()
            .toolbar { ToolbarItem(placement: .cancellationAction) {
                Button(copy("Готово", "Done")) { dismiss() }.accessibilityIdentifier("feed-collection-done")
            } }
            .accessibilityIdentifier("feed-collection-picker")
        }
    }
}
