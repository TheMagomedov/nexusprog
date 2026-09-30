import NexusDesignSystem
import SwiftUI

public struct CallHistoryView: View {
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Bindable private var store: CallHistoryStore
  @State private var confirmsClear = false
  @State private var selectedCallRecord: CallHistoryRecord?
  @State private var startingCallID: CallID?
  @State private var callErrorMessage: String?
  private let startCall: (@MainActor (CallHistoryRecord, Bool) async throws -> Void)?

  public init(
    store: CallHistoryStore,
    startCall: (@MainActor (CallHistoryRecord, Bool) async throws -> Void)? = nil
  ) {
    self.store = store
    self.startCall = startCall
  }

  public var body: some View {
    List {
      Section {
        Picker("История", selection: filterSelection) {
          ForEach(CallHistoryStore.Filter.allCases) { filter in
            Text(filter.title).tag(filter)
          }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .nexusEntrance(offset: 8)
        .accessibilityLabel("Фильтр истории звонков")
      }
      .listRowBackground(Color.clear)
      .listRowSeparator(.hidden)

      Section {
        content
      }
    }
    .listStyle(.plain)
    .nexusSoftScrollEdges()
    .animation(
      NexusMotion.resolved(.standard, reduceMotion: reduceMotion),
      value: store.visibleRecords.map(\.id)
    )
    .navigationTitle("Звонки")
    #if os(iOS)
      .navigationBarTitleDisplayMode(.inline)
    #endif
    .toolbar {
      ToolbarItem(placement: .primaryAction) {
        Menu {
          Button(role: .destructive) {
            confirmsClear = true
          } label: {
            Label("Очистить историю", systemImage: "trash")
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
              Image(systemName: "ellipsis.circle")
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
        .accessibilityLabel("Действия с историей звонков")
        .buttonStyle(NexusLiquidPressStyle())
      }
    }
    .confirmationDialog(
      "Очистить историю звонков?",
      isPresented: $confirmsClear,
      titleVisibility: .visible
    ) {
      Button("Очистить", role: .destructive) { store.clear() }
      Button("Отмена", role: .cancel) {}
    } message: {
      Text("История будет удалена только для вас.")
    }
    .confirmationDialog(
      "Позвонить \(selectedCallRecord?.peerName ?? "")?",
      isPresented: Binding(
        get: { selectedCallRecord != nil },
        set: { if !$0 { selectedCallRecord = nil } }
      ),
      titleVisibility: .visible
    ) {
      if let record = selectedCallRecord {
        Button("Аудиозвонок", systemImage: "phone.fill") {
          beginCall(record, video: false)
        }
        Button("Видеозвонок", systemImage: "video.fill") {
          beginCall(record, video: true)
        }
      }
      Button("Отмена", role: .cancel) { selectedCallRecord = nil }
    }
    .alert(
      "Не удалось начать звонок",
      isPresented: Binding(
        get: { callErrorMessage != nil },
        set: { if !$0 { callErrorMessage = nil } }
      )
    ) {
      Button("Понятно", role: .cancel) { callErrorMessage = nil }
    } message: {
      Text(callErrorMessage ?? "")
    }
    .task {
      store.start()
      await store.waitForCurrentOperation()
    }
  }

  @ViewBuilder
  private var content: some View {
    if store.isLoading, store.records.isEmpty {
      ProgressView("Загружаем историю").tint(NexusColor.loadingIndicator)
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
        Label("История недоступна", systemImage: "phone.down.fill")
      } description: {
        Text(error)
      } actions: {
        Button("Повторить", action: store.refresh)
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
    } else if store.visibleRecords.isEmpty {
      ContentUnavailableView {
        Label(
          store.filter == .missed ? "Нет пропущенных" : "История пуста",
          systemImage: store.filter == .missed
            ? "phone.badge.checkmark" : "phone"
        )
      } description: {
        Text(store.filter == .missed
          ? "Вы не пропустили ни одного звонка"
          : "Звонки появятся здесь после синхронизации")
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
        Array(store.visibleRecords.enumerated()),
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
                Label("Аудиозвонок", systemImage: "phone.fill")
              }
              Button {
                beginCall(record, video: true)
              } label: {
                Label("Видеозвонок", systemImage: "video.fill")
              }
            }
          }
          .listRowInsets(
            EdgeInsets(
              top: 0,
              leading: 12,
              bottom: 0,
              trailing: 12
            )
          )
          .listRowSeparatorTint(callHistorySeparatorColor)
      }
    }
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
          "Проверьте соединение, разрешения и доступность собеседника."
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
        .font(.body.weight(.medium))
        .foregroundStyle(NexusColor.electricBlue)
        .frame(
          width: NexusControlMetric.minimumTouch,
          height: NexusControlMetric.minimumTouch
        )
        .accessibilityHidden(true)
    }
    .frame(minHeight: 54)
    .accessibilityElement(children: .combine)
    .accessibilityLabel(accessibilityLabel)
    .accessibilityHint(
      isInteractive ? "Открывает выбор повторного звонка" : ""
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

  private var statusText: String {
    switch record.status.lowercased() {
    case "missed": "Пропущенный"
    case "declined", "rejected": "Отклонён"
    case "canceled", "cancelled": "Отменён"
    case "completed": record.direction == .incoming ? "Входящий" : "Исходящий"
    case "active": "Активный"
    default: record.direction == .incoming ? "Входящий" : "Исходящий"
    }
  }

  private func durationText(_ seconds: Int) -> String {
    String(format: "%d:%02d", seconds / 60, seconds % 60)
  }

  private func callDateText(_ date: Date) -> String {
    if Calendar.current.isDateInToday(date) {
      return date.formatted(date: .omitted, time: .shortened)
    }
    if Calendar.current.isDateInYesterday(date) { return "Вчера" }
    return date.formatted(.dateTime.day().month(.abbreviated))
  }

  private var accessibilityLabel: String {
    var values = [record.peerName, statusText]
    if record.media == .video { values.append("видеозвонок") }
    if let seconds = record.durationSeconds, seconds > 0 {
      values.append("длительность \(durationText(seconds))")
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
