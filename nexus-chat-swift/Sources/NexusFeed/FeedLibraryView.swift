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
    @State private var posts: [FeedPost] = []
    @State private var loading = false
    @State private var sheet: FeedSheetRoute?
    @State private var showsCreate = false
    @State private var collectionName = ""
    @State private var renaming: FeedCollection?
    @State private var deleting: FeedCollection?
    @State private var loadID = UUID()

    var body: some View {
        NavigationStack {
            ZStack {
                NexusFormBackground()
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 18) {
                        FeedSectionHeading(title: copy("То, к чему хочется вернуться", "Worth coming back to"), subtitle: copy("Сохраняйте публикации и собирайте свои подборки.", "Save posts and organize your own collections."))
                        collectionSelector
                        if let collection = store.collections.first(where: { $0.id == collectionID }) {
                            HStack {
                                Text(collection.name).font(.headline)
                                Spacer()
                                Menu {
                                    Button(copy("Переименовать", "Rename"), systemImage: "pencil") {
                                        collectionName = collection.name; renaming = collection
                                    }
                                    Button(copy("Удалить подборку", "Delete collection"), systemImage: "trash", role: .destructive) { deleting = collection }
                                } label: { Image(systemName: "ellipsis").font(.system(size: 20, weight: .semibold)).frame(width: 48, height: 48) }
                                .accessibilityLabel(copy("Настройки подборки", "Collection settings"))
                            }
                        }
                        if loading { ProgressView().frame(maxWidth: .infinity).padding(28) }
                        if !loading && posts.isEmpty {
                            FeedEmptyView(title: copy("Здесь пока пусто", "Nothing here yet"), message: copy("Нажмите закладку под публикацией или добавьте её в подборку через меню.", "Tap the bookmark below a post or add it to a collection from its menu."), symbol: "bookmark")
                                .accessibilityIdentifier("feed-library-empty")
                        }
                        ForEach(posts) { post in
                            FeedPostCardView(store: store, post: store.post(id: post.id) ?? post,
                                             open: { sheet = .post(post.id) }, author: { sheet = .author(post) }, share: onShare,
                                             report: { sheet = .report(post) }, collect: { sheet = .collect(post) },
                                             edit: { sheet = .edit(post) })
                            if let collectionID {
                                Button(copy("Убрать из подборки", "Remove from collection"), systemImage: "folder.badge.minus") {
                                    Task {
                                        await store.perform(.setCollectionPost(collectionID: collectionID, postID: post.id, included: false))
                                        loadID = UUID()
                                    }
                                }.font(.subheadline).frame(minHeight: 48)
                            }
                        }
                        if let error = store.errorMessage {
                            NexusStatusNotice(message: FeedInterfaceCopy.systemMessage(error, locale: locale), tone: .critical, accessibilityIdentifier: "feed-library-error")
                        }
                    }.frame(maxWidth: 680).frame(maxWidth: .infinity).padding(16)
                        .accessibilityElement(children: .contain)
                        .accessibilityIdentifier("feed-library-content")
                }
            }
            .navigationTitle(copy("Сохранённое", "Saved")).feedInlineTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(copy("Закрыть", "Close")) { dismiss() }.accessibilityIdentifier("feed-library-close")
                }
                ToolbarItem(placement: .primaryAction) {
                    Button { collectionName = ""; showsCreate = true } label: { Image(systemName: "folder.badge.plus") }
                        .accessibilityLabel(copy("Создать подборку", "Create collection"))
                        .accessibilityIdentifier("feed-library-create")
                }
            }
            .task(id: loadID) {
                loading = true
                let loaded = await store.collectionPosts(collectionID)
                guard !Task.isCancelled else { return }
                posts = loaded; loading = false
            }
            .onChange(of: store.contentRevision) { _, _ in loadID = UUID() }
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
                        if store.errorMessage == nil { collectionID = nil; loadID = UUID() }
                        deleting = nil
                    }
                }
                Button(copy("Отмена", "Cancel"), role: .cancel) { deleting = nil }
            }
            .sheet(item: $sheet) { route in FeedSheetView(route: route, store: store, onShare: onShare) }
        }
    }

    private var collectionSelector: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                FeedPillButton(title: copy("Все сохранённые", "All saved posts"), symbol: "bookmark", isSelected: collectionID == nil) {
                    collectionID = nil; loadID = UUID()
                }
                ForEach(store.collections) { collection in
                    FeedPillButton(title: collection.name, symbol: "folder", isSelected: collectionID == collection.id) {
                        collectionID = collection.id; loadID = UUID()
                    }
                }
            }
        }.scrollIndicators(.hidden)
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
            ZStack {
                NexusFormBackground()
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        FeedSectionHeading(title: copy("Сохранить в подборку", "Save to collection"), subtitle: post.title.isEmpty ? String(post.body.prefix(100)) : post.title)
                        ForEach(store.collections) { collection in
                            let included = collection.postIDs.contains(post.id)
                            Button {
                                Task { await store.perform(.setCollectionPost(collectionID: collection.id, postID: post.id, included: !included)) }
                            } label: {
                                NexusLiquidPanel(cornerRadius: 20) {
                                    HStack(spacing: 12) {
                                        Image(systemName: "folder").foregroundStyle(NexusColor.electricBlue)
                                        Text(collection.name).frame(maxWidth: .infinity, alignment: .leading)
                                        Image(systemName: included ? "checkmark.circle.fill" : "circle")
                                            .foregroundStyle(included ? NexusColor.electricBlue : Color.secondary)
                                    }.padding(16).frame(minHeight: 56).contentShape(Rectangle())
                                }
                            }
                            .buttonStyle(NexusLiquidPressStyle())
                            .accessibilityAddTraits(included ? .isSelected : [])
                            .disabled(store.isWorking)
                            .accessibilityIdentifier("feed-collection-row-\(collection.id)")
                        }
                        NexusLiquidPanel(cornerRadius: 20) {
                            VStack(alignment: .leading, spacing: 8) {
                                TextField(copy("Название новой подборки", "New collection name"), text: $name).frame(minHeight: 48)
                                    .accessibilityIdentifier("feed-collection-name")
                                FeedPillButton(title: copy("Создать подборку", "Create collection"), symbol: "plus", identifier: "feed-collection-create") {
                                    let submitted = name
                                    Task {
                                        await store.perform(.createCollection(name: submitted))
                                        if store.errorMessage == nil && name == submitted { name = "" }
                                    }
                                }.disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || name.count > 60 || store.isWorking)
                            }.padding(16)
                        }
                        if let error = store.errorMessage {
                            NexusStatusNotice(message: FeedInterfaceCopy.systemMessage(error, locale: locale), tone: .critical, accessibilityIdentifier: "feed-collection-error")
                        }
                    }.frame(maxWidth: 640).frame(maxWidth: .infinity).padding(16)
                }.scrollDismissesKeyboard(.interactively)
            }
            .navigationTitle(copy("Подборки", "Collections")).feedInlineTitle()
            .toolbar { ToolbarItem(placement: .cancellationAction) {
                Button(copy("Готово", "Done")) { dismiss() }.accessibilityIdentifier("feed-collection-done")
            } }
            .accessibilityIdentifier("feed-collection-picker")
        }
    }
}
