import NexusDesignSystem
import SwiftUI

public struct CallHistoryView: View {
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.locale) private var locale
  @Environment(\.dynamicTypeSize) private var dynamicTypeSize
  @State private var searchText = ""
  private let onCloseSearch: (() -> Void)?
  @Bindable private var store: CallHistoryStore
  @State private var confirmsClear = false
  @State private var selectedCallRecord: CallHistoryRecord?
  @State private var startingCallID: CallID?
  @State private var callErrorMessage: String?
  private let startCall: (@MainActor (CallHistoryRecord, Bool) async throws -> Void)?

  public init(
    store: CallHistoryStore,
    onCloseSearch: (() -> Void)? = nil,
    startCall: (@MainActor (CallHistoryRecord, Bool) async throws -> Void)? = nil
  ) {
    self.store = store
    self.onCloseSearch = onCloseSearch
    self.startCall = startCall
  }

  public var body: some View {
    List {
      Section {
        historyFilter
      }
      .listRowBackground(Color.clear)
      .listRowSeparator(.hidden)

      Section {
        content
      } header: {
        if !visibleRecords.isEmpty {
          Text(store.filter == .missed ? copy("Пропущенные звонки", "Missed calls") : copy("Недавние звонки", "Recent calls"))
            .textCase(nil)
        }
      }
    }
    #if os(iOS)
    .listStyle(.insetGrouped)
    #else
    .listStyle(.inset)
    #endif
    .scrollContentBackground(.hidden)
    .background { NexusFormBackground() }
    .nexusSoftScrollEdges()
    .animation(
      NexusMotion.resolved(.standard, reduceMotion: reduceMotion),
      value: visibleRecords.map(\.id)
    )
    .safeAreaInset(edge: .top, spacing: 0) {
      if let onCloseSearch {
        NexusScopedSearchHeader(title: copy("Поиск звонков", "Search Calls"),
          prompt: copy("Имя собеседника", "Name"), query: $searchText,
          identifier: "calls-scoped-search", close: onCloseSearch)
      }
    }
    .scrollDismissesKeyboard(.interactively)
    .navigationTitle(onCloseSearch == nil ? copy("Звонки", "Calls") : "")
    #if os(iOS)
      .navigationBarTitleDisplayMode(.inline)
    #endif
    .toolbar {
      ToolbarItem(placement: .primaryAction) {
        Menu {
          Button(role: .destructive) {
            confirmsClear = true
          } label: {
            Label(copy("Очистить историю", "Clear history"), systemImage: "trash")
          }
          .disabled(store.records.isEmpty || store.isClearing)
        } label: {
          ZStack {
            if store.isClearing {
              ProgressView().tint(NexusColor.loadingIndicator)
                .controlSize(.small)
                .tint(NexusColor.loadingIndicator)
                .transition(.opacity)
            } else {
              Image(systemName: "ellipsis")
                .font(.system(size: 20, weight: .medium))
                .transition(
                  reduceMotion
                    ? .opacity
                    : .scale(scale: 0.82).combined(with: .opacity)
                )
            }
          }
          .frame(
            width: NexusControlMetric.minimumTouch,
            height: NexusControlMetric.minimumTouch
          )
          .animation(
            NexusLiquidMotion.morph(reduceMotion: reduceMotion),
            value: store.isClearing
          )
        }
        .accessibilityLabel(copy("Действия с историей звонков", "Call history actions"))
        .buttonStyle(NexusLiquidPressStyle())
      }
    }
    .confirmationDialog(
      copy("Очистить историю звонков?", "Clear call history?"),
      isPresented: $confirmsClear,
      titleVisibility: .visible
    ) {
      Button(copy("Очистить", "Clear"), role: .destructive) { store.clear() }
      Button(copy("Отмена", "Cancel"), role: .cancel) {}
    } message: {
      Text(copy("История будет удалена только для вас.", "History will only be removed for you."))
    }
    .confirmationDialog(
      copy("Позвонить \(selectedCallRecord?.peerName ?? "")?", "Call \(selectedCallRecord?.peerName ?? "")?"),
      isPresented: Binding(
        get: { selectedCallRecord != nil },
        set: { if !$0 { selectedCallRecord = nil } }
      ),
      titleVisibility: .visible
    ) {
      if let record = selectedCallRecord {
        Button(copy("Аудиозвонок", "Voice call"), systemImage: "phone.fill") {
          beginCall(record, video: false)
        }
        Button(copy("Видеозвонок", "Video call"), systemImage: "video.fill") {
          beginCall(record, video: true)
        }
      }
      Button(copy("Отмена", "Cancel"), role: .cancel) { selectedCallRecord = nil }
    }
    .alert(
      copy("Не удалось начать звонок", "Could not start call"),
      isPresented: Binding(
        get: { callErrorMessage != nil },
        set: { if !$0 { callErrorMessage = nil } }
      )
    ) {
      Button(copy("Понятно", "OK"), role: .cancel) { callErrorMessage = nil }
    } message: {
      Text(callErrorMessage ?? "")
    }
    .task {
      store.start()
      await store.waitForCurrentOperation()
    }
  }

  private var historyFilter: some View {
    let layout = dynamicTypeSize.isAccessibilitySize
      ? AnyLayout(VStackLayout(spacing: 4)) : AnyLayout(HStackLayout(spacing: 4))
    return layout {
      ForEach(CallHistoryStore.Filter.allCases) { filter in
        Button { filterSelection.wrappedValue = filter } label: {
          Text(filter == .all ? copy("Все", "All") : copy("Пропущенные", "Missed"))
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(store.filter == filter ? NexusColor.electricBlue : NexusColor.textSecondary)
            .frame(maxWidth: .infinity, minHeight: 44)
            .padding(.horizontal, 10)
            .background {
              if store.filter == filter {
                RoundedRectangle(cornerRadius: 18).fill(NexusColor.electricBlue.opacity(0.10))
              }
            }
            .contentShape(RoundedRectangle(cornerRadius: 18))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(store.filter == filter ? .isSelected : [])
        .accessibilityIdentifier(filter == .all ? "calls-filter-all" : "calls-filter-missed")
      }
    }
    .padding(4)
    .accessibilityElement(children: .contain)
    .accessibilityLabel(copy("Фильтр истории звонков", "Call history filter"))
    .accessibilityIdentifier("calls-history-filter")
  }

  @ViewBuilder
  private var content: some View {
    if store.isLoading, store.records.isEmpty {
      ProgressView(copy("Загружаем историю", "Loading history")).tint(NexusColor.loadingIndicator)
        .tint(NexusColor.loadingIndicator)
        .padding(.vertical, 56)
        .callHistoryStateRow()
        .id("loading")
        .nexusEntrance(offset: 10)
        .transition(
          NexusMotion.presentationTransition(reduceMotion: reduceMotion)
        )
    } else if let error = store.errorMessage, store.records.isEmpty {
      ContentUnavailableView {
        Label(copy("История недоступна", "History unavailable"), systemImage: "phone.down.fill")
      } description: {
        Text(error)
      } actions: {
        Button(copy("Повторить", "Retry"), action: store.refresh)
          .buttonStyle(.borderedProminent)
          .buttonBorderShape(.capsule)
      }
      .callHistoryStateRow()
      .id("error")
      .accessibilityIdentifier("call-history-error")
      .nexusEntrance(offset: 12)
      .transition(
        NexusMotion.presentationTransition(reduceMotion: reduceMotion)
      )
    } else if visibleRecords.isEmpty, !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
      ContentUnavailableView(copy("Ничего не найдено", "No calls found"), systemImage: "magnifyingglass",
        description: Text(copy("Попробуйте другое имя. Поиск работает по загруженной истории звонков.",
                               "Try another name. Search covers the loaded call history.")))
        .callHistoryStateRow().accessibilityIdentifier("calls-search-empty")
    } else if visibleRecords.isEmpty {
      ContentUnavailableView {
        Label(
          store.filter == .missed ? copy("Нет пропущенных", "No missed calls") : copy("История пуста", "No calls yet"),
          systemImage: store.filter == .missed
            ? "phone.badge.checkmark" : "phone"
        )
      } description: {
        Text(store.filter == .missed
          ? copy("Вы не пропустили ни одного звонка", "You have no missed calls")
          : copy("Звонки появятся здесь после синхронизации", "Calls will appear here after syncing"))
      }
      .callHistoryStateRow()
      .id("empty-\(store.filter.rawValue)")
      .accessibilityIdentifier("call-history-empty")
      .nexusEntrance(offset: 12)
      .transition(
        NexusMotion.presentationTransition(reduceMotion: reduceMotion)
      )
    } else {
      ForEach(
        Array(visibleRecords.enumerated()),
        id: \.element.id
      ) { index, record in
        historyRow(record)
          .contentShape(Rectangle())
          .nexusStaggeredEntrance(index: index, offset: 8)
          .opacity(startingCallID == record.callID ? 0.55 : 1)
          .scaleEffect(
            startingCallID == record.callID && !reduceMotion ? 0.985 : 1
          )
          .animation(
            NexusLiquidMotion.press(reduceMotion: reduceMotion),
            value: startingCallID == record.callID
          )
          .contextMenu {
            if startCall != nil {
              Button {
                beginCall(record, video: false)
              } label: {
                Label(copy("Аудиозвонок", "Voice call"), systemImage: "phone.fill")
              }
              Button {
                beginCall(record, video: true)
              } label: {
                Label(copy("Видеозвонок", "Video call"), systemImage: "video.fill")
              }
            }
          }
          .listRowInsets(
            EdgeInsets(
              top: 6,
              leading: 14,
              bottom: 6,
              trailing: 14
            )
          )
          .listRowSeparatorTint(callHistorySeparatorColor)
      }
    }
  }

  private var visibleRecords: [CallHistoryRecord] {
    CallHistorySearchPolicy.filter(store.visibleRecords, query: searchText, locale: locale)
  }

  private func copy(_ ru: String, _ en: String) -> String {
    locale.language.languageCode?.identifier == "en" ? en : ru
  }

  private var filterSelection: Binding<CallHistoryStore.Filter> {
    Binding(
      get: { store.filter },
      set: { filter in
        guard filter != store.filter else { return }
        withAnimation(
          NexusMotion.resolved(.standard, reduceMotion: reduceMotion)
        ) {
          store.filter = filter
        }
      }
    )
  }

  @ViewBuilder
  private func historyRow(_ record: CallHistoryRecord) -> some View {
    if startCall != nil {
      Button {
        guard startingCallID == nil else { return }
        selectedCallRecord = record
      } label: {
        CallHistoryRow(record: record, isInteractive: true)
      }
      .buttonStyle(NexusLiquidPressStyle())
    } else {
      CallHistoryRow(record: record, isInteractive: false)
    }
  }

  private func beginCall(_ record: CallHistoryRecord, video: Bool) {
    guard let startCall, startingCallID == nil else { return }
    selectedCallRecord = nil
    startingCallID = record.callID
    Task { @MainActor in
      defer { startingCallID = nil }
      do {
        try await startCall(record, video)
      } catch {
        callErrorMessage =
          copy("Проверьте соединение, разрешения и доступность собеседника.", "Check your connection, permissions and contact availability.")
      }
    }
  }
}

enum NexusCallMotionPolicy {
  static func showsHalo(
    for phase: NexusCallPresentationPhase
  ) -> Bool {
    phase == .ringing || phase == .connecting
  }

  static func activityBarScale(
    index: Int,
    phase: Int
  ) -> CGFloat {
    let safeIndex = min(3, max(0, index))
    let normalizedPhase = ((phase % 4) + 4) % 4
    let distance = abs(safeIndex - normalizedPhase)
    switch distance {
    case 0:
      return 1
    case 1:
      return 0.72
    default:
      return 0.46
    }
  }

  static func endDismissDelayMilliseconds(
    reduceMotion: Bool
  ) -> Int64 {
    reduceMotion ? 0 : 220
  }
}

private struct CallHistoryRow: View {
  @Environment(\.locale) private var locale
  @Environment(\.dynamicTypeSize) private var dynamicTypeSize
  let record: CallHistoryRecord
  let isInteractive: Bool

  var body: some View {
    HStack(alignment: dynamicTypeSize.isAccessibilitySize ? .top : .center, spacing: 11) {
      avatar
      VStack(alignment: .leading, spacing: 3) {
        if dynamicTypeSize.isAccessibilitySize {
          peerName
            .fixedSize(horizontal: false, vertical: true)
          callDate
            .fixedSize(horizontal: false, vertical: true)
          callStatus
          if let duration = record.durationSeconds, duration > 0 {
            Text(durationText(duration))
              .font(.caption.monospacedDigit())
              .foregroundStyle(NexusColor.textSecondary)
          }
        } else {
          HStack {
            peerName.lineLimit(1)
            Spacer()
            callDate
              .fixedSize(horizontal: true, vertical: false)
          }
          HStack(spacing: 6) {
            callStatus
            if let duration = record.durationSeconds, duration > 0 {
              Text("· \(durationText(duration))")
            }
          }
          .font(.caption)
          .foregroundStyle(record.isMissed ? NexusColor.danger : NexusColor.textSecondary)
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      Image(systemName: record.media == .video ? "video.fill" : "phone.fill")
        .font(.system(size: 19, weight: .medium))
        .foregroundStyle(NexusColor.electricBlue)
        .frame(
          width: NexusControlMetric.minimumTouch,
          height: NexusControlMetric.minimumTouch
        )
        .accessibilityHidden(true)
    }
    .frame(minHeight: 60)
    .accessibilityElement(children: .combine)
    .accessibilityLabel(accessibilityLabel)
    .accessibilityHint(
      isInteractive ? copy("Открывает выбор повторного звонка", "Choose a return call") : ""
    )
  }

  private var peerName: some View {
    Text(record.peerName)
      .font(.body.weight(.semibold))
      .foregroundStyle(record.isMissed ? NexusColor.danger : .primary)
  }

  @ViewBuilder
  private var callDate: some View {
    if let startedAt = record.startedAt {
      Text(callDateText(startedAt))
        .font(.subheadline)
        .foregroundStyle(NexusColor.textSecondary)
    }
  }

  private var callStatus: some View {
    HStack(alignment: .firstTextBaseline, spacing: 6) {
      Image(systemName: record.direction == .incoming ? "arrow.down.left" : "arrow.up.right")
        .accessibilityHidden(true)
      Text(statusText)
        .fixedSize(horizontal: false, vertical: true)
    }
    .font(.caption)
    .foregroundStyle(record.isMissed ? NexusColor.danger : NexusColor.textSecondary)
  }

  private var avatar: some View {
    Group {
      if let url = record.peerAvatarURL {
        NexusRemoteImage(
          url: url,
          targetSize: CGSize(width: 44, height: 44)
        ) { phase in
          if case .success(let image) = phase {
            image.resizable().scaledToFill()
          } else {
            fallbackAvatar
          }
        }
      } else {
        fallbackAvatar
      }
    }
    .frame(width: 44, height: 44)
    .clipShape(Circle())
  }

  private var fallbackAvatar: some View {
    ZStack {
      LinearGradient(
        colors: [NexusColor.electricBlue, NexusColor.violet],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
      )
      Text(record.peerName.prefix(1).uppercased())
        .font(.headline.bold())
        .foregroundStyle(.white)
    }
  }

  private func copy(_ ru: String, _ en: String) -> String {
    locale.language.languageCode?.identifier == "en" ? en : ru
  }

  private var statusText: String {
    switch record.status.lowercased() {
    case "missed": copy("Пропущенный", "Missed")
    case "declined", "rejected": copy("Отклонён", "Declined")
    case "canceled", "cancelled": copy("Отменён", "Cancelled")
    case "completed": record.direction == .incoming ? copy("Входящий", "Incoming") : copy("Исходящий", "Outgoing")
    case "active": copy("Активный", "Active")
    default: record.direction == .incoming ? copy("Входящий", "Incoming") : copy("Исходящий", "Outgoing")
    }
  }

  private func durationText(_ seconds: Int) -> String {
    String(format: "%d:%02d", seconds / 60, seconds % 60)
  }

  private func callDateText(_ date: Date) -> String {
    if Calendar.current.isDateInToday(date) {
      return date.formatted(.dateTime.hour().minute().locale(locale))
    }
    if Calendar.current.isDateInYesterday(date) { return copy("Вчера", "Yesterday") }
    return date.formatted(.dateTime.day().month(.abbreviated).locale(locale))
  }

  private var accessibilityLabel: String {
    var values = [record.peerName, statusText]
    if record.media == .video { values.append(copy("видеозвонок", "Video call")) }
    if let seconds = record.durationSeconds, seconds > 0 {
      values.append(copy("длительность", "duration") + " " + durationText(seconds))
    }
    if let date = record.startedAt { values.append(callDateText(date)) }
    return values.joined(separator: ", ")
  }
}

private extension View {
  /// Keeps the system list separator tied to the available row width rather
  /// than the intrinsic width of ContentUnavailableView.
  func callHistoryStateRow() -> some View {
    frame(maxWidth: .infinity)
      .listRowInsets(EdgeInsets())
      .listRowBackground(Color.clear)
      .listRowSeparator(.visible, edges: .bottom)
      .listRowSeparatorTint(callHistorySeparatorColor)
      .alignmentGuide(.listRowSeparatorLeading) { _ in 0 }
      .alignmentGuide(.listRowSeparatorTrailing) { dimensions in
        dimensions.width
      }
  }
}

private var callHistorySeparatorColor: Color {
  #if os(iOS)
    Color(uiColor: .separator)
  #elseif os(macOS)
    Color(nsColor: .separatorColor)
  #else
    Color.secondary.opacity(0.30)
  #endif
}
