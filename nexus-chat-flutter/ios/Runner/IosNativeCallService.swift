import AVFoundation
import CallKit
import Flutter
import Foundation
import PushKit
import UIKit
import WebRTC

/// Owns PushKit, CallKit, and the durable native-to-Dart call-action bridge.
///
/// `call_id` is always the server identifier. CallKit's UUID is an internal
/// implementation detail and is never used as a replacement for `call_id`.
final class IosNativeCallService: NSObject, PKPushRegistryDelegate, CXProviderDelegate {
  static let protocolVersion = 2

  var onRequiresFlutterRuntime: (() -> Void)?

  private struct DurableCallAction: Codable {
    let eventId: String
    let callId: String
    let action: String
    var payload: [String: String]
    let createdAtMilliseconds: Int64
    var nativeCompleted: Bool
    var completionSucceeded: Bool?
    var errorCode: String?
    var errorMessage: String?

    var flutterPayload: [String: String] {
      var value = payload
      value["event_id"] = eventId
      value["native_event_id"] = eventId
      value["call_id"] = callId
      value["call_action"] = action
      value["native_protocol_version"] = String(IosNativeCallService.protocolVersion)
      value["native_created_at_ms"] = String(createdAtMilliseconds)
      value["native_completed"] = nativeCompleted ? "true" : "false"
      if let completionSucceeded {
        value["native_completion_success"] = completionSucceeded ? "true" : "false"
      }
      if let errorCode, !errorCode.isEmpty {
        value["native_error_code"] = errorCode
      }
      if let errorMessage, !errorMessage.isEmpty {
        value["native_error_message"] = errorMessage
      }
      return value
    }
  }

  private struct StoredCall: Codable {
    let callId: String
    let uuidString: String
    var payload: [String: String]
    var accepted: Bool
    let createdAtMilliseconds: Int64
  }

  private enum StorageKey {
    static let actions = "com.nexus.nexus_chat.callkit.actions.v2"
    static let calls = "com.nexus.nexus_chat.callkit.calls.v2"
    static let voipToken = "com.nexus.nexus_chat.callkit.voip_token"
  }

  private let defaults: UserDefaults
  private var provider: CXProvider?
  private var voipRegistry: PKPushRegistry?
  private var isStarted = false

  private var durableActions: [DurableCallAction] = []
  private var callsById: [String: StoredCall] = [:]
  private var callIdByUUID: [UUID: String] = [:]
  private var currentVoipToken: String?

  private weak var activeFlutterChannel: FlutterMethodChannel?
  private var dartHandlerReady = false
  private var readyGeneration = 0
  private var deliveredGenerationByEventId: [String: Int] = [:]

  private var pendingAnswerActions: [String: CXAnswerCallAction] = [:]
  private var pendingAnswerTimeouts: [String: DispatchWorkItem] = [:]

  init(defaults: UserDefaults = .standard) {
    self.defaults = defaults
    super.init()
    restorePersistentState()
  }

  var isDartHandlerReady: Bool {
    dartHandlerReady && activeFlutterChannel != nil
  }

  func start() {
    dispatchPrecondition(condition: .onQueue(DispatchQueue.main))
    guard !isStarted else { return }
    isStarted = true
    configureCallKit()
    configurePushKit()
  }

  func attach(channel _: FlutterMethodChannel) {
    dispatchPrecondition(condition: .onQueue(DispatchQueue.main))
    // Merely creating a second engine/channel must not interrupt a ready
    // handler that may already be completing a CallKit answer. The new
    // channel becomes active only after its own protocol-v2 handshake.
  }

  @discardableResult
  func handle(
    _ call: FlutterMethodCall,
    from channel: FlutterMethodChannel,
    result: @escaping FlutterResult
  ) -> Bool {
    dispatchPrecondition(condition: .onQueue(DispatchQueue.main))

    switch call.method {
    case "setCallActionHandlerReady":
      result(setCallActionHandlerReady(call.arguments, channel: channel))
    case "drainPendingCallActions":
      result(durableActions.map(\.flutterPayload))
    case "consumeInitialCallAction":
      // Legacy compatibility: this is deliberately a peek. Only
      // markCallActionHandled may remove a durable event.
      result(durableActions.first?.flutterPayload)
    case "completeCallAction":
      result(completeCallAction(call.arguments))
    case "markCallActionHandled":
      result(markCallActionHandled(call.arguments))
    case "consumePendingVoipToken":
      result(currentVoipToken)
    case "showSystemIncomingCall":
      showIncomingCall(from: call.arguments) { shown in
        result(shown)
      }
    case "dismissSystemIncomingCall":
      dismissIncomingCall(from: call.arguments)
      result(true)
    case "endSystemCall":
      endSystemCall(from: call.arguments)
      result(true)
    default:
      return false
    }
    return true
  }

  func requestPendingDelivery() {
    dispatchPrecondition(condition: .onQueue(DispatchQueue.main))
    guard isDartHandlerReady else {
      onRequiresFlutterRuntime?()
      return
    }
    deliverPendingActions()
  }

  // MARK: - Dart bridge protocol

  private func setCallActionHandlerReady(
    _ arguments: Any?,
    channel: FlutterMethodChannel
  ) -> Bool {
    let payload = anyPayload(from: arguments)
    let ready = boolValue(payload["ready"])
    let version = intValue(payload["protocol_version"])

    guard ready, version == Self.protocolVersion else {
      if activeFlutterChannel === channel {
        dartHandlerReady = false
      }
      debugPrint(
        "Call bridge readiness rejected protocol=\(version) ready=\(ready) expected=\(Self.protocolVersion)"
      )
      return false
    }

    activeFlutterChannel = channel
    dartHandlerReady = true
    readyGeneration += 1
    let generation = readyGeneration

    // Delivery is asynchronous so the handshake result reaches Dart before
    // any queued method calls. Dart should still call drainPendingCallActions;
    // duplicate event_ids are intentional at-least-once delivery.
    DispatchQueue.main.async { [weak self] in
      guard let self, self.readyGeneration == generation else { return }
      self.deliverPendingActions()
    }

    return true
  }

  private func completeCallAction(_ arguments: Any?) -> Bool {
    let payload = anyPayload(from: arguments)
    let eventId = cleanString(payload["event_id"] ?? payload["native_event_id"])
    let callId = cleanString(payload["call_id"] ?? payload["callId"])
    let action = normalizedAction(cleanString(payload["action"] ?? payload["call_action"]))
    let success = boolValue(payload["success"])
    let errorCode = cleanString(payload["error_code"])
    let errorMessage = cleanString(payload["error_message"])

    guard !eventId.isEmpty, !callId.isEmpty, !action.isEmpty else {
      debugPrint(
        "Call bridge completion rejected: missing identity " +
          "event_id=\(eventId) call_id=\(callId) action=\(action)"
      )
      return false
    }
    guard let index = exactActionIndex(eventId: eventId, callId: callId, action: action) else {
      debugPrint(
        "Call bridge completion rejected: event_not_found " +
          "event_id=\(eventId) call_id=\(callId) action=\(action)"
      )
      return false
    }

    if action == "answer" {
      return completeAnswerAction(
        index: index,
        success: success,
        errorCode: errorCode,
        errorMessage: errorMessage
      )
    }

    durableActions[index].completionSucceeded = success
    durableActions[index].errorCode = errorCode.isEmpty ? nil : errorCode
    durableActions[index].errorMessage = errorMessage.isEmpty ? nil : errorMessage
    // delivered/reject/hangup are already final on the native side. A Dart
    // failure leaves the event durable so Dart can retry before marking it.
    if success {
      durableActions[index].nativeCompleted = true
    }
    persistActions()

    return true
  }

  private func markCallActionHandled(_ arguments: Any?) -> Bool {
    let payload = anyPayload(from: arguments)
    let eventId = cleanString(payload["event_id"] ?? payload["native_event_id"])
    let callId = cleanString(payload["call_id"] ?? payload["callId"])
    let action = normalizedAction(cleanString(payload["action"] ?? payload["call_action"]))

    guard !eventId.isEmpty,
          !callId.isEmpty,
          !action.isEmpty,
          let index = exactActionIndex(eventId: eventId, callId: callId, action: action),
          durableActions[index].nativeCompleted else {
      return false
    }

    durableActions.remove(at: index)
    deliveredGenerationByEventId.removeValue(forKey: eventId)
    persistActions()
    return true
  }

  private func completeAnswerAction(
    index: Int,
    success: Bool,
    errorCode: String,
    errorMessage: String
  ) -> Bool {
    let event = durableActions[index]
    let eventId = event.eventId
    let callId = event.callId

    guard let callKitAction = pendingAnswerActions.removeValue(forKey: eventId) else {
      durableActions[index].nativeCompleted = true
      durableActions[index].completionSucceeded = false
      durableActions[index].errorCode = "answer_action_missing"
      durableActions[index].errorMessage =
        "CallKit answer action is no longer available; it may have timed out or the process restarted."
      persistActions()
      failAndEndCall(callId: callId, reason: .failed)
      debugPrint(
        "Call bridge answer completion rejected: answer_action_missing " +
          "event_id=\(eventId) call_id=\(callId)"
      )
      return true
    }

    pendingAnswerTimeouts.removeValue(forKey: eventId)?.cancel()
    durableActions[index].nativeCompleted = true
    durableActions[index].completionSucceeded = success
    durableActions[index].errorCode = errorCode.isEmpty ? nil : errorCode
    durableActions[index].errorMessage = errorMessage.isEmpty ? nil : errorMessage

    if success {
      if var storedCall = callsById[callId] {
        storedCall.accepted = true
        callsById[callId] = storedCall
        persistCalls()
      }
      callKitAction.fulfill()
    } else {
      callKitAction.fail()
      failAndEndCall(callId: callId, reason: .failed)
    }
    persistActions()

    return true
  }

  private func exactActionIndex(eventId: String, callId: String, action: String) -> Int? {
    durableActions.firstIndex {
      $0.eventId == eventId && $0.callId == callId && $0.action == action
    }
  }

  private func deliverPendingActions() {
    guard dartHandlerReady, let channel = activeFlutterChannel else {
      onRequiresFlutterRuntime?()
      return
    }

    let generation = readyGeneration
    for event in durableActions {
      if deliveredGenerationByEventId[event.eventId] == generation {
        continue
      }
      deliveredGenerationByEventId[event.eventId] = generation
      channel.invokeMethod("callAction", arguments: event.flutterPayload) { result in
        if let error = result as? FlutterError {
          debugPrint(
            "Call bridge delivery failed event_id=\(event.eventId): \(error.message ?? error.code)"
          )
        }
      }
    }
  }

  @discardableResult
  private func enqueueAction(
    callId: String,
    action: String,
    payload: [String: String],
    nativeCompleted: Bool,
    shouldDeliver: Bool = true
  ) -> DurableCallAction {
    let normalized = normalizedAction(action)
    if let index = durableActions.firstIndex(where: {
      $0.callId == callId &&
        $0.action == normalized &&
        (normalized != "answer" || !$0.nativeCompleted)
    }) {
      durableActions[index].payload.merge(payload) { _, new in new }
      persistActions()
      if shouldDeliver {
        deliverPendingActions()
      }
      return durableActions[index]
    }

    let event = DurableCallAction(
      eventId: UUID().uuidString.lowercased(),
      callId: callId,
      action: normalized,
      payload: payload,
      createdAtMilliseconds: Self.nowMilliseconds,
      nativeCompleted: nativeCompleted,
      completionSucceeded: nativeCompleted ? true : nil,
      errorCode: nil,
      errorMessage: nil
    )
    durableActions.append(event)
    persistActions()

    if !shouldDeliver {
      return event
    }
    if isDartHandlerReady {
      deliverPendingActions()
    } else {
      onRequiresFlutterRuntime?()
    }
    return event
  }

  // MARK: - PushKit

  private func configurePushKit() {
    guard voipRegistry == nil else { return }
    let registry = PKPushRegistry(queue: .main)
    registry.delegate = self
    registry.desiredPushTypes = [.voIP]
    voipRegistry = registry
  }

  func pushRegistry(
    _ registry: PKPushRegistry,
    didUpdate pushCredentials: PKPushCredentials,
    for type: PKPushType
  ) {
    guard type == .voIP else { return }
    let token = pushCredentials.token.map { String(format: "%02x", $0) }.joined()
    currentVoipToken = token
    defaults.set(token, forKey: StorageKey.voipToken)
    activeFlutterChannel?.invokeMethod("voipTokenUpdated", arguments: ["token": token])
  }

  func pushRegistry(
    _ registry: PKPushRegistry,
    didInvalidatePushTokenFor type: PKPushType
  ) {
    guard type == .voIP else { return }
    currentVoipToken = nil
    defaults.removeObject(forKey: StorageKey.voipToken)
  }

  func pushRegistry(
    _ registry: PKPushRegistry,
    didReceiveIncomingPushWith payload: PKPushPayload,
    for type: PKPushType,
    completion: @escaping () -> Void
  ) {
    guard type == .voIP else {
      completion()
      return
    }
    showIncomingCall(from: payload.dictionaryPayload) { _ in
      completion()
    }
  }

  // MARK: - CallKit lifecycle

  private func configureCallKit() {
    guard provider == nil else { return }
    let configuration = CXProviderConfiguration(localizedName: "Nexus Chat")
    configuration.supportsVideo = true
    configuration.maximumCallsPerCallGroup = 1
    configuration.maximumCallGroups = 1
    configuration.supportedHandleTypes = [.generic]
    configuration.includesCallsInRecents = false
    let callProvider = CXProvider(configuration: configuration)
    callProvider.setDelegate(self, queue: .main)
    provider = callProvider
  }

  private func showIncomingCall(
    from arguments: Any?,
    completion: @escaping (Bool) -> Void
  ) {
    configureCallKit()
    var payload = stringPayload(from: arguments)
    payload["event"] = "incoming_call"
    payload["type"] = "incoming_call"

    let callId = firstPayloadValue(payload, keys: ["call_id", "callId", "id"])
    guard !callId.isEmpty else {
      // A CXCallUUID is intentionally not promoted to a server call_id.
      debugPrint("CallKit incoming call rejected: missing server call_id")
      completion(false)
      return
    }
    payload["call_id"] = callId

    if callsById[callId] != nil {
      completion(true)
      return
    }

    let uuid = UUID()
    let callerName = firstPayloadValue(
      payload,
      keys: [
        "caller_name",
        "from_display_name",
        "from_name",
        "display_name",
        "title",
        "body"
      ]
    )
    let displayName = callerName.isEmpty ? "Nexus Chat" : callerName
    let callType = firstPayloadValue(payload, keys: ["call_type", "callType"])
      .lowercased()
    let isVideo = callType == "video" || payload["video"] == "true"

    let update = CXCallUpdate()
    update.remoteHandle = CXHandle(type: .generic, value: displayName)
    update.localizedCallerName = displayName
    update.hasVideo = isVideo

    let storedCall = StoredCall(
      callId: callId,
      uuidString: uuid.uuidString,
      payload: payload,
      accepted: false,
      createdAtMilliseconds: Self.nowMilliseconds
    )
    callsById[callId] = storedCall
    callIdByUUID[uuid] = callId
    persistCalls()

    provider?.reportNewIncomingCall(with: uuid, update: update) { [weak self] error in
      DispatchQueue.main.async {
        guard let self else {
          completion(false)
          return
        }
        if let error {
          debugPrint("CallKit incoming call failed: \(error)")
          self.removeCall(callId: callId)
          completion(false)
          return
        }

        var deliveredPayload = payload
        deliveredPayload["native_delivery"] = "callkit"
        self.enqueueAction(
          callId: callId,
          action: "delivered",
          payload: deliveredPayload,
          nativeCompleted: true
        )
        completion(true)
      }
    }
  }

  private func dismissIncomingCall(from arguments: Any?) {
    let payload = stringPayload(from: arguments)
    let callId = firstPayloadValue(payload, keys: ["callId", "call_id", "id"])
    guard !callId.isEmpty,
          let storedCall = callsById[callId],
          let uuid = UUID(uuidString: storedCall.uuidString) else {
      return
    }
    failPendingAnswer(
      callId: callId,
      errorCode: "answered_elsewhere",
      errorMessage: "Call ended before the local answer handoff completed.",
      reportCallEnded: false
    )
    provider?.reportCall(with: uuid, endedAt: Date(), reason: .answeredElsewhere)
    removeCall(callId: callId)
  }

  private func endSystemCall(from arguments: Any?) {
    let payload = stringPayload(from: arguments)
    let callId = firstPayloadValue(payload, keys: ["callId", "call_id", "id"])
    guard !callId.isEmpty,
          let storedCall = callsById[callId],
          let uuid = UUID(uuidString: storedCall.uuidString) else {
      return
    }

    let rawReason = firstPayloadValue(payload, keys: ["reason"]).lowercased()
    let reason: CXCallEndedReason
    switch rawReason {
    case "failed":
      reason = .failed
    case "declined", "rejected":
      reason = .declinedElsewhere
    case "unanswered", "missed":
      reason = .unanswered
    case "answered_elsewhere":
      reason = .answeredElsewhere
    default:
      reason = .remoteEnded
    }

    failPendingAnswer(
      callId: callId,
      errorCode: "call_ended",
      errorMessage: "Call ended before the WebRTC handoff completed.",
      reportCallEnded: false
    )
    provider?.reportCall(with: uuid, endedAt: Date(), reason: reason)
    removeCall(callId: callId)
  }

  func providerDidReset(_ provider: CXProvider) {
    for callId in Array(callsById.keys) {
      failPendingAnswer(
        callId: callId,
        errorCode: "provider_reset",
        errorMessage: "CallKit provider reset before handoff completed.",
        reportCallEnded: false
      )
    }
    callsById.removeAll()
    callIdByUUID.removeAll()
    persistCalls()
  }

  func provider(_ provider: CXProvider, perform action: CXAnswerCallAction) {
    guard let callId = callIdByUUID[action.callUUID],
          let storedCall = callsById[callId] else {
      action.fail()
      return
    }

    var payload = storedCall.payload
    payload["event"] = "incoming_call"
    payload["type"] = "incoming_call"
    let event = enqueueAction(
      callId: callId,
      action: "answer",
      payload: payload,
      nativeCompleted: false,
      shouldDeliver: false
    )

    if pendingAnswerActions[event.eventId] != nil {
      action.fail()
      return
    }
    pendingAnswerActions[event.eventId] = action
    scheduleAnswerTimeout(eventId: event.eventId, action: action)
    requestPendingDelivery()
  }

  func provider(_ provider: CXProvider, perform action: CXEndCallAction) {
    guard let callId = callIdByUUID[action.callUUID],
          let storedCall = callsById[callId] else {
      action.fail()
      return
    }

    let callAction = storedCall.accepted ? "hangup" : "reject"
    var payload = storedCall.payload
    payload["event"] = "incoming_call"
    payload["type"] = "incoming_call"
    enqueueAction(
      callId: callId,
      action: callAction,
      payload: payload,
      nativeCompleted: true
    )

    failPendingAnswer(
      callId: callId,
      errorCode: "ended_before_handoff",
      errorMessage: "The user ended the call before WebRTC handoff completed.",
      reportCallEnded: false
    )
    removeCall(callId: callId)
    action.fulfill()
  }

  func provider(_ provider: CXProvider, timedOutPerforming action: CXAction) {
    guard let answer = action as? CXAnswerCallAction,
          let callId = callIdByUUID[answer.callUUID] else {
      return
    }
    failPendingAnswer(
      callId: callId,
      errorCode: "callkit_action_timeout",
      errorMessage: "CallKit timed out while waiting for the WebRTC handoff.",
      reportCallEnded: true
    )
  }

  func provider(_ provider: CXProvider, didActivate audioSession: AVAudioSession) {
    let rtcAudioSession = RTCAudioSession.sharedInstance()
    rtcAudioSession.audioSessionDidActivate(audioSession)
    rtcAudioSession.isAudioEnabled = true
  }

  func provider(_ provider: CXProvider, didDeactivate audioSession: AVAudioSession) {
    RTCAudioSession.sharedInstance().audioSessionDidDeactivate(audioSession)
  }

  private func scheduleAnswerTimeout(eventId: String, action: CXAnswerCallAction) {
    pendingAnswerTimeouts.removeValue(forKey: eventId)?.cancel()
    let timeout = max(1, min(20, action.timeoutDate.timeIntervalSinceNow - 1))
    let work = DispatchWorkItem { [weak self] in
      guard let self,
            let event = self.durableActions.first(where: { $0.eventId == eventId }) else {
        return
      }
      self.failPendingAnswer(
        callId: event.callId,
        errorCode: "dart_handoff_timeout",
        errorMessage: "Dart did not confirm a successful WebRTC handoff before timeout.",
        reportCallEnded: true
      )
    }
    pendingAnswerTimeouts[eventId] = work
    DispatchQueue.main.asyncAfter(deadline: .now() + timeout, execute: work)
  }

  private func failPendingAnswer(
    callId: String,
    errorCode: String,
    errorMessage: String,
    reportCallEnded: Bool
  ) {
    guard let index = durableActions.firstIndex(where: {
      $0.callId == callId && $0.action == "answer" && !$0.nativeCompleted
    }) else {
      return
    }

    let eventId = durableActions[index].eventId
    pendingAnswerTimeouts.removeValue(forKey: eventId)?.cancel()
    pendingAnswerActions.removeValue(forKey: eventId)?.fail()
    durableActions[index].nativeCompleted = true
    durableActions[index].completionSucceeded = false
    durableActions[index].errorCode = errorCode
    durableActions[index].errorMessage = errorMessage
    persistActions()

    if reportCallEnded {
      failAndEndCall(callId: callId, reason: .failed)
    }
  }

  private func failAndEndCall(callId: String, reason: CXCallEndedReason) {
    guard let storedCall = callsById[callId],
          let uuid = UUID(uuidString: storedCall.uuidString) else {
      return
    }
    provider?.reportCall(with: uuid, endedAt: Date(), reason: reason)
    removeCall(callId: callId)
  }

  private func removeCall(callId: String) {
    guard let storedCall = callsById.removeValue(forKey: callId) else { return }
    if let uuid = UUID(uuidString: storedCall.uuidString) {
      callIdByUUID.removeValue(forKey: uuid)
    }
    persistCalls()
  }

  // MARK: - Persistence

  private func restorePersistentState() {
    let decoder = JSONDecoder()
    if let data = defaults.data(forKey: StorageKey.actions),
       let stored = try? decoder.decode([DurableCallAction].self, from: data) {
      durableActions = stored
    }
    if let data = defaults.data(forKey: StorageKey.calls),
       let stored = try? decoder.decode([StoredCall].self, from: data) {
      for call in stored {
        guard let uuid = UUID(uuidString: call.uuidString) else { continue }
        callsById[call.callId] = call
        callIdByUUID[uuid] = call.callId
      }
    }
    currentVoipToken = defaults.string(forKey: StorageKey.voipToken)
  }

  private func persistActions() {
    if let data = try? JSONEncoder().encode(durableActions) {
      defaults.set(data, forKey: StorageKey.actions)
    }
  }

  private func persistCalls() {
    if let data = try? JSONEncoder().encode(Array(callsById.values)) {
      defaults.set(data, forKey: StorageKey.calls)
    }
  }

  // MARK: - Payload parsing

  private func stringPayload(from arguments: Any?) -> [String: String] {
    if let payload = arguments as? [String: String] {
      return payload
    }
    if let payload = arguments as? [String: Any] {
      return stringPayload(fromStringAny: payload)
    }
    if let payload = arguments as? [AnyHashable: Any] {
      return stringPayload(fromAnyHashable: payload)
    }
    return [:]
  }

  private func stringPayload(fromStringAny payload: [String: Any]) -> [String: String] {
    var result: [String: String] = [:]
    for (key, value) in payload {
      if key == "aps" { continue }
      if let nested = value as? [String: Any],
         key == "data" || key == "payload" || key == "call" {
        result.merge(stringPayload(fromStringAny: nested)) { current, _ in current }
        continue
      }
      result[key] = stringValue(value)
    }
    return result
  }

  private func stringPayload(fromAnyHashable payload: [AnyHashable: Any]) -> [String: String] {
    var result: [String: String] = [:]
    for (rawKey, value) in payload {
      let key = String(describing: rawKey)
      if key == "aps" { continue }
      if let nested = value as? [AnyHashable: Any],
         key == "data" || key == "payload" || key == "call" {
        result.merge(stringPayload(fromAnyHashable: nested)) { current, _ in current }
        continue
      }
      result[key] = stringValue(value)
    }
    return result
  }

  private func anyPayload(from arguments: Any?) -> [String: Any] {
    if let payload = arguments as? [String: Any] {
      return payload
    }
    if let payload = arguments as? [String: String] {
      return payload.reduce(into: [String: Any]()) { result, entry in
        result[entry.key] = entry.value
      }
    }
    if let payload = arguments as? [AnyHashable: Any] {
      return payload.reduce(into: [String: Any]()) { result, entry in
        result[String(describing: entry.key)] = entry.value
      }
    }
    return [:]
  }

  private func stringValue(_ value: Any) -> String {
    if let value = value as? String { return value }
    if let value = value as? Bool { return value ? "true" : "false" }
    if let value = value as? NSNumber { return value.stringValue }
    return String(describing: value)
  }

  private func cleanString(_ value: Any?) -> String {
    guard let value else { return "" }
    return stringValue(value).trimmingCharacters(in: .whitespacesAndNewlines)
  }

  private func boolValue(_ value: Any?) -> Bool {
    if let value = value as? Bool { return value }
    if let value = value as? NSNumber { return value.boolValue }
    let text = cleanString(value).lowercased()
    return text == "true" || text == "1" || text == "yes"
  }

  private func intValue(_ value: Any?) -> Int {
    if let value = value as? NSNumber { return value.intValue }
    return Int(cleanString(value)) ?? 0
  }

  private func firstPayloadValue(_ payload: [String: String], keys: [String]) -> String {
    for key in keys {
      let value = payload[key]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
      if !value.isEmpty { return value }
    }
    return ""
  }

  private func normalizedAction(_ value: String) -> String {
    let action = value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    switch action {
    case "native-delivered", "native_delivered", "open":
      return "delivered"
    case "decline", "declined":
      return "reject"
    case "end", "ended":
      return "hangup"
    default:
      return action
    }
  }

  private static var nowMilliseconds: Int64 {
    Int64((Date().timeIntervalSince1970 * 1_000).rounded())
  }
}
