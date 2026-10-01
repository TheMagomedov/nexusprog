import NexusDesignSystem
import SwiftUI

struct FeedLibraryView: View {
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
                        FeedSectionHeading(title: "То, к чему хочется вернуться", subtitle: "Сохраняйте публикации и собирайте свои подборки.")
                        collectionSelector
                        if let collection = store.collections.first(where: { $0.id == collectionID }) {
                            HStack {
                                Text(collection.name).font(.headline)
                                Spacer()
                                Menu {
                                    Button("Переименовать", systemImage: "pencil") {
                                        collectionName = collection.name; renaming = collection
                                    }
                                    Button("Удалить подборку", systemImage: "trash", role: .destructive) { deleting = collection }
                                } label: { Image(systemName: "ellipsis").font(.system(size: 20, weight: .semibold)).frame(width: 48, height: 48) }
                                .accessibilityLabel("Настройки подборки")
                            }
                        }
                        if loading { ProgressView().frame(maxWidth: .infinity).padding(28) }
                        if !loading && posts.isEmpty {
                            FeedEmptyView(title: "Здесь пока пусто", message: "Нажмите закладку под публикацией или добавьте её в подборку через меню.", symbol: "bookmark")
                                .accessibilityIdentifier("feed-library-empty")
                        }
                        ForEach(posts) { post in
                            FeedPostCardView(store: store, post: store.post(id: post.id) ?? post,
                                             open: { sheet = .post(post.id) }, author: { sheet = .author(post) }, share: onShare,
                                             report: { sheet = .report(post) }, collect: { sheet = .collect(post) },
                                             edit: { sheet = .edit(post) })
                            if let collectionID {
                                Button("Убрать из подборки", systemImage: "folder.badge.minus") {
                                    Task {
                                        await store.perform(.setCollectionPost(collectionID: collectionID, postID: post.id, included: false))
                                        loadID = UUID()
                                    }
                                }.font(.subheadline).frame(minHeight: 48)
                            }
                        }
                        if let error = store.errorMessage {
                            NexusStatusNotice(message: error, tone: .critical, accessibilityIdentifier: "feed-library-error")
                        }
                    }.frame(maxWidth: 680).frame(maxWidth: .infinity).padding(16)
                        .accessibilityElement(children: .contain)
                        .accessibilityIdentifier("feed-library-content")
                }
            }
            .navigationTitle("Сохранённое").feedInlineTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Закрыть") { dismiss() }.accessibilityIdentifier("feed-library-close")
                }
                ToolbarItem(placement: .primaryAction) {
                    Button { collectionName = ""; showsCreate = true } label: { Image(systemName: "folder.badge.plus") }
                        .accessibilityLabel("Создать подборку")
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
            .alert("Новая подборка", isPresented: $showsCreate) {
                TextField("Название", text: $collectionName)
                Button("Отмена", role: .cancel) {}
                Button("Создать") { Task { await store.perform(.createCollection(name: collectionName)) } }
                    .disabled(collectionName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || collectionName.count > 60)
            }
            .alert("Переименовать подборку", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
                TextField("Название", text: $collectionName)
                Button("Отмена", role: .cancel) { renaming = nil }
                Button("Сохранить") {
                    guard let value = renaming else { return }
                    Task { await store.perform(.renameCollection(id: value.id, name: collectionName)); renaming = nil }
                }.disabled(collectionName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || collectionName.count > 60)
            }
            .confirmationDialog("Удалить подборку? Сами публикации останутся в сохранённом.",
                                isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), titleVisibility: .visible) {
                Button("Удалить", role: .destructive) {
                    guard let value = deleting else { return }
                    Task {
                        await store.perform(.deleteCollection(id: value.id))
                        if store.errorMessage == nil { collectionID = nil; loadID = UUID() }
                        deleting = nil
                    }
                }
                Button("Отмена", role: .cancel) { deleting = nil }
            }
            .sheet(item: $sheet) { route in FeedSheetView(route: route, store: store, onShare: onShare) }
        }
    }

    private var collectionSelector: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                FeedPillButton(title: "Все сохранённые", symbol: "bookmark", isSelected: collectionID == nil) {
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
                        FeedSectionHeading(title: "Сохранить в подборку", subtitle: post.title.isEmpty ? String(post.body.prefix(100)) : post.title)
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
                                TextField("Название новой подборки", text: $name).frame(minHeight: 48)
                                    .accessibilityIdentifier("feed-collection-name")
                                FeedPillButton(title: "Создать подборку", symbol: "plus", identifier: "feed-collection-create") {
                                    let submitted = name
                                    Task {
                                        await store.perform(.createCollection(name: submitted))
                                        if store.errorMessage == nil && name == submitted { name = "" }
                                    }
                                }.disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || name.count > 60 || store.isWorking)
                            }.padding(16)
                        }
                        if let error = store.errorMessage {
                            NexusStatusNotice(message: error, tone: .critical, accessibilityIdentifier: "feed-collection-error")
                        }
                    }.frame(maxWidth: 640).frame(maxWidth: .infinity).padding(16)
                }.scrollDismissesKeyboard(.interactively)
            }
            .navigationTitle("Подборки").feedInlineTitle()
            .toolbar { ToolbarItem(placement: .cancellationAction) {
                Button("Готово") { dismiss() }.accessibilityIdentifier("feed-collection-done")
            } }
            .accessibilityIdentifier("feed-collection-picker")
        }
    }
}
