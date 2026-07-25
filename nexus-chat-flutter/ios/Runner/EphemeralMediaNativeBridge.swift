import CryptoKit
import Flutter
import Foundation
import Security

/// Native security boundary for disappearing media.
///
/// The Flutter layer never receives a raw content key when encrypting a new
/// draft. The key is stored with `WhenUnlockedThisDeviceOnly` accessibility and
/// can optionally be wrapped for a backend-provided P-256 public key. Encrypted
/// files use independently authenticated chunks, so a large video is never
/// loaded into memory in full.
final class EphemeralMediaNativeBridge {
  static let channelName = "com.nexus/ephemeral_media"

  private static var bridges: [ObjectIdentifier: EphemeralMediaNativeBridge] = [:]
  private static let launchCleanupLock = NSLock()
  private static var didScheduleLaunchCleanup = false

  static func register(with registry: FlutterPluginRegistry) {
    guard let registrar = registry.registrar(forPlugin: "NexusEphemeralMediaBridge") else {
      return
    }
    let messenger = registrar.messenger()
    let identifier = ObjectIdentifier(messenger as AnyObject)
    guard bridges[identifier] == nil else { return }
    let bridge = EphemeralMediaNativeBridge(messenger: messenger)
    bridges[identifier] = bridge
    bridge.scheduleLaunchResidueCleanupOnce()
  }

  private enum Constants {
    static let magic = Data("NXEPH001".utf8)
    static let version: UInt8 = 1
    static let contentEncryptionAlgorithm = "nexus-chunked-aes-gcm"
    static let keyWrapAlgorithm = "P256-HKDF-SHA256+A256GCM"
    static let chunkSize = 1_048_576
    static let maximumChunkSize = 8_388_608
    static let keychainService = "com.nexuscorp.chat.ephemeral-media"
    static let leaseAgreementKeychainService =
      "com.nexuscorp.chat.ephemeral-media.lease-agreement"
    static let directoryName = "NexusEphemeralMedia"
    static let encryptedExtension = "nxephemeral"
    static let wrappingSalt = Data("Nexus.Ephemeral.KeyWrap.v1".utf8)
    static let leaseEnvelopeMagic = Data("NXKW".utf8)
    static let leaseEnvelopeVersion: UInt8 = 1
    static let leaseWrappingSalt = Data("Nexus.OneTime.LeaseKey.Salt.v1".utf8)
    static let leaseKeyAgreementAlgorithm = "P256-HKDF-SHA256+A256GCM"
  }

  private enum BridgeError: LocalizedError {
    case invalidArguments(String)
    case invalidPath
    case invalidContainer
    case invalidFormat
    case unsupportedVersion
    case missingKey
    case missingLeaseAgreementKey
    case invalidLeaseEnvelope
    case keychain(OSStatus)
    case integrityFailure
    case protectedWriteUnavailable
    case protectedWriteNotOpen
    case protectedWriteTooLarge

    var errorDescription: String? {
      switch self {
      case .invalidArguments(let name):
        return "Missing or invalid argument: \(name)"
      case .invalidPath:
        return "The requested file path is invalid"
      case .invalidContainer:
        return "The requested file is outside the application container"
      case .invalidFormat:
        return "The encrypted media container is malformed"
      case .unsupportedVersion:
        return "The encrypted media container version is unsupported"
      case .missingKey:
        return "The content key is unavailable"
      case .missingLeaseAgreementKey:
        return "The lease key agreement is unavailable"
      case .invalidLeaseEnvelope:
        return "The wrapped lease key envelope is invalid"
      case .keychain(let status):
        return "Keychain operation failed (\(status))"
      case .integrityFailure:
        return "Encrypted media integrity validation failed"
      case .protectedWriteUnavailable:
        return "The protected write is unavailable"
      case .protectedWriteNotOpen:
        return "The protected write is not open"
      case .protectedWriteTooLarge:
        return "The protected write exceeds its byte limit"
      }
    }
  }

  private enum ProtectedWriteLimits {
    static let maximumTotalBytes: Int64 = 1_073_741_824
    static let maximumAppendBytes = 1_048_576
    static let retainedTerminalSessions = 512
  }

  private final class ProtectedDownloadWriteSession {
    enum State: Equatable {
      case open
      case committed
      case rolledBack
    }

    let id: String
    let resourceID: String
    let url: URL
    let maxBytes: Int64
    let maxAppendBytes: Int
    var handle: FileHandle?
    var byteCount: Int64 = 0
    var state: State = .open

    init(
      id: String,
      resourceID: String,
      url: URL,
      maxBytes: Int64,
      maxAppendBytes: Int,
      handle: FileHandle
    ) {
      self.id = id
      self.resourceID = resourceID
      self.url = url
      self.maxBytes = maxBytes
      self.maxAppendBytes = maxAppendBytes
      self.handle = handle
    }
  }

  private let channel: FlutterMethodChannel
  private let fileManager: FileManager
  private let queue = DispatchQueue(
    label: "com.nexus.ephemeral-media.crypto",
    qos: .userInitiated
  )
  // Access is confined to `queue`; no filesystem path is ever used as a
  // capability. Terminal entries are retained for bounded idempotency.
  private var protectedDownloadWrites: [String: ProtectedDownloadWriteSession] = [:]
  private var protectedDownloadTerminalOrder: [String] = []

  private init(
    messenger: FlutterBinaryMessenger,
    fileManager: FileManager = .default
  ) {
    channel = FlutterMethodChannel(
      name: Self.channelName,
      binaryMessenger: messenger
    )
    self.fileManager = fileManager
    channel.setMethodCallHandler { [weak self] call, result in
      self?.handle(call, result: result)
    }
  }

  private func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "prepareProtectedDirectory":
      perform(result: result) { [self] in
        ["path": try protectedDirectory().path]
      }
    case "encryptFile":
      perform(result: result) { [self] in
        try encryptFile(arguments: call.arguments)
      }
    case "decryptFile":
      perform(result: result) { [self] in
        try decryptFile(arguments: call.arguments)
      }
    case "beginEncryptedDownloadWrite":
      performSensitive(result: result) { [self] in
        try beginEncryptedDownloadWrite(arguments: call.arguments)
      }
    case "appendEncryptedDownloadWrite":
      performSensitive(result: result) { [self] in
        try appendEncryptedDownloadWrite(arguments: call.arguments)
      }
    case "commitEncryptedDownloadWrite":
      performSensitive(result: result) { [self] in
        try commitEncryptedDownloadWrite(arguments: call.arguments)
      }
    case "rollbackEncryptedDownloadWrite":
      performSensitive(result: result) { [self] in
        try rollbackEncryptedDownloadWrite(arguments: call.arguments)
      }
    case "deleteKey":
      perform(result: result) { [self] in
        let arguments = try dictionary(call.arguments)
        let keyID = try requiredString(arguments, "keyId")
        try deleteKey(id: keyID)
        return ["deleted": true]
      }
    case "deleteAllKeys":
      perform(result: result) { [self] in
        try deleteAllKeys()
        return ["deleted": true]
      }
    case "bootstrapLeaseKeyAgreement":
      perform(result: result) { [self] in
        try bootstrapLeaseKeyAgreement(arguments: call.arguments)
      }
    case "unwrapLeaseKey":
      perform(result: result) { [self] in
        try unwrapLeaseKey(arguments: call.arguments)
      }
    case "purgeLeaseKeyAgreement":
      perform(result: result) { [self] in
        try purgeLeaseKeyAgreement(arguments: call.arguments)
        return ["purged": true]
      }
    case "secureDeleteFile":
      perform(result: result) { [self] in
        let arguments = try dictionary(call.arguments)
        let path = try requiredString(arguments, "path")
        let fileURL = URL(fileURLWithPath: path)
        let resourceID = optionalString(arguments["resourceId"])
        rollbackProtectedDownloadWrites(
          resourceID: resourceID,
          expectedURL: fileURL
        )
        if let resourceID {
          NexusProtectedMediaResourceRegistry.shared.unregister(
            resourceID: resourceID,
            expectedURL: fileURL
          )
        }
        try deleteAppContainerFile(at: fileURL)
        return ["deleted": true]
      }
    case "cleanupOrphans":
      perform(result: result) { [self] in
        try cleanupOrphans(arguments: call.arguments)
      }
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private func perform(
    result: @escaping FlutterResult,
    operation: @escaping () throws -> [String: Any]
  ) {
    queue.async {
      do {
        let value = try operation()
        DispatchQueue.main.async { result(value) }
      } catch {
        // Never bridge NSError.localizedDescription across this boundary.
        // Cocoa file/key errors commonly include the protected container path
        // or a Keychain account label. Dart only needs a stable error code;
        // diagnostics stay in the native process and must remain secret-free.
        let bridgeError = FlutterError(
          code: "ephemeral_media_native_error",
          message: "Ephemeral media operation failed",
          details: ["type": String(describing: type(of: error))]
        )
        DispatchQueue.main.async { result(bridgeError) }
      }
    }
  }

  /// Streaming download failures are intentionally redacted. Cocoa file
  /// errors can otherwise embed the private protected-directory path.
  private func performSensitive(
    result: @escaping FlutterResult,
    operation: @escaping () throws -> [String: Any]
  ) {
    queue.async {
      do {
        let value = try operation()
        DispatchQueue.main.async { result(value) }
      } catch {
        let bridgeError = FlutterError(
          code: "ephemeral_media_native_error",
          message: "Protected media operation failed",
          details: ["type": String(describing: type(of: error))]
        )
        DispatchQueue.main.async { result(bridgeError) }
      }
    }
  }

  // MARK: - Protected directory

  private func protectedDirectory() throws -> URL {
    let base = try fileManager.url(
      for: .applicationSupportDirectory,
      in: .userDomainMask,
      appropriateFor: nil,
      create: true
    )
    let directory = base.appendingPathComponent(Constants.directoryName, isDirectory: true)
    if !fileManager.fileExists(atPath: directory.path) {
      try fileManager.createDirectory(
        at: directory,
        withIntermediateDirectories: true,
        attributes: [.protectionKey: FileProtectionType.complete]
      )
    }
    try fileManager.setAttributes(
      [.protectionKey: FileProtectionType.complete],
      ofItemAtPath: directory.path
    )
    var resourceValues = URLResourceValues()
    resourceValues.isExcludedFromBackup = true
    var mutableDirectory = directory
    try mutableDirectory.setResourceValues(resourceValues)
    return directory
  }

  // MARK: - Protected ciphertext download streaming

  private func beginEncryptedDownloadWrite(
    arguments rawArguments: Any?
  ) throws -> [String: Any] {
    let arguments = try dictionary(rawArguments)
    let destinationPath = try requiredString(arguments, "destinationPath")
    let resourceID = try requiredString(arguments, "resourceId")
    guard isOpaqueIdentifier(resourceID) else {
      throw BridgeError.invalidArguments("resourceId")
    }
    let maxBytes = try requiredPositiveInt64(
      arguments,
      key: "maxEncryptedBytes",
      maximum: ProtectedWriteLimits.maximumTotalBytes
    )
    let maxAppendBytes = Int(
      try requiredPositiveInt64(
        arguments,
        key: "maxAppendBytes",
        maximum: Int64(ProtectedWriteLimits.maximumAppendBytes)
      )
    )
    let destinationURL = URL(fileURLWithPath: destinationPath).standardizedFileURL
    let directory = try protectedDirectory().standardizedFileURL
    guard destinationURL.deletingLastPathComponent() == directory,
          !fileManager.fileExists(atPath: destinationURL.path),
          !protectedDownloadWrites.values.contains(where: {
            $0.resourceID == resourceID && $0.state != .rolledBack
          }) else {
      throw BridgeError.invalidPath
    }

    guard fileManager.createFile(
      atPath: destinationURL.path,
      contents: nil,
      attributes: [.protectionKey: FileProtectionType.complete]
    ) else {
      throw BridgeError.invalidPath
    }
    do {
      try applyFileProtection(to: destinationURL)
      let handle = try FileHandle(forWritingTo: destinationURL)
      let writeID = UUID().uuidString.lowercased()
      protectedDownloadWrites[writeID] = ProtectedDownloadWriteSession(
        id: writeID,
        resourceID: resourceID,
        url: destinationURL,
        maxBytes: maxBytes,
        maxAppendBytes: maxAppendBytes,
        handle: handle
      )
      return ["writeId": writeID]
    } catch {
      try? fileManager.removeItem(at: destinationURL)
      throw error
    }
  }

  private func appendEncryptedDownloadWrite(
    arguments rawArguments: Any?
  ) throws -> [String: Any] {
    let arguments = try dictionary(rawArguments)
    let writeID = try requiredString(arguments, "writeId")
    guard let session = protectedDownloadWrites[writeID] else {
      throw BridgeError.protectedWriteUnavailable
    }
    guard session.state == .open, let handle = session.handle else {
      throw BridgeError.protectedWriteNotOpen
    }
    let bytes = try requiredData(arguments["bytes"], name: "bytes")
    guard !bytes.isEmpty, bytes.count <= session.maxAppendBytes else {
      throw BridgeError.invalidArguments("bytes")
    }
    let appendCount = Int64(bytes.count)
    guard session.byteCount <= session.maxBytes - appendCount else {
      throw BridgeError.protectedWriteTooLarge
    }
    if #available(iOS 13.4, *) {
      try handle.write(contentsOf: bytes)
    } else {
      handle.write(bytes)
    }
    session.byteCount += appendCount
    return ["acceptedBytes": bytes.count]
  }

  private func commitEncryptedDownloadWrite(
    arguments rawArguments: Any?
  ) throws -> [String: Any] {
    let arguments = try dictionary(rawArguments)
    let writeID = try requiredString(arguments, "writeId")
    guard let session = protectedDownloadWrites[writeID] else {
      throw BridgeError.protectedWriteUnavailable
    }
    switch session.state {
    case .committed:
      return ["committed": true, "byteCount": session.byteCount]
    case .rolledBack:
      throw BridgeError.protectedWriteNotOpen
    case .open:
      break
    }
    guard session.byteCount > 0, let handle = session.handle else {
      throw BridgeError.invalidFormat
    }

    try handle.synchronize()
    try handle.close()
    session.handle = nil
    do {
      try applyFileProtection(to: session.url)
      try NexusProtectedMediaResourceRegistry.shared.register(
        resourceID: session.resourceID,
        url: session.url,
        kind: .encryptedAsset
      )
      session.state = .committed
      return ["committed": true, "byteCount": session.byteCount]
    } catch {
      try? rollbackProtectedDownloadWriteSession(session)
      throw error
    }
  }

  private func rollbackEncryptedDownloadWrite(
    arguments rawArguments: Any?
  ) throws -> [String: Any] {
    let arguments = try dictionary(rawArguments)
    let writeID = try requiredString(arguments, "writeId")
    // Rollback is a cleanup primitive and therefore intentionally idempotent,
    // including after a bounded terminal tombstone has been pruned.
    guard let session = protectedDownloadWrites[writeID] else {
      return ["rolledBack": true]
    }
    try rollbackProtectedDownloadWriteSession(session)
    return ["rolledBack": true]
  }

  private func rollbackProtectedDownloadWriteSession(
    _ session: ProtectedDownloadWriteSession
  ) throws {
    if session.state == .rolledBack { return }
    if let handle = session.handle { try? handle.close() }
    session.handle = nil
    NexusProtectedMediaResourceRegistry.shared.unregister(
      resourceID: session.resourceID,
      expectedURL: session.url
    )
    if fileManager.fileExists(atPath: session.url.path) {
      try fileManager.removeItem(at: session.url)
    }
    session.state = .rolledBack
    protectedDownloadTerminalOrder.removeAll { $0 == session.id }
    protectedDownloadTerminalOrder.append(session.id)
    pruneProtectedDownloadWriteTombstones()
  }

  private func rollbackProtectedDownloadWrites(
    resourceID: String? = nil,
    expectedURL: URL
  ) {
    let normalizedURL = expectedURL.standardizedFileURL
    let matches = protectedDownloadWrites.values.filter { session in
      session.url == normalizedURL &&
        (resourceID == nil || session.resourceID == resourceID)
    }
    for session in matches {
      try? rollbackProtectedDownloadWriteSession(session)
    }
  }

  private func pruneProtectedDownloadWriteTombstones() {
    while protectedDownloadTerminalOrder.count >
      ProtectedWriteLimits.retainedTerminalSessions {
      let oldest = protectedDownloadTerminalOrder.removeFirst()
      if protectedDownloadWrites[oldest]?.state == .rolledBack {
        protectedDownloadWrites.removeValue(forKey: oldest)
      }
    }
  }

  // MARK: - Encryption

  private func encryptFile(arguments rawArguments: Any?) throws -> [String: Any] {
    let arguments = try dictionary(rawArguments)
    let sourcePath = try requiredString(arguments, "sourcePath")
    let messageID = try requiredString(arguments, "messageId")
    let resourceID = try requiredString(arguments, "resourceId")
    let sourceURL = URL(fileURLWithPath: sourcePath).standardizedFileURL
    try validateReadableAppContainerFile(sourceURL)

    let keyID = "ephemeral.\(messageID).\(UUID().uuidString.lowercased())"
    let key = SymmetricKey(size: .bits256)
    var keyData = key.withUnsafeBytes { Data($0) }
    defer { keyData.resetBytes(in: 0..<keyData.count) }
    try storeKey(keyData, id: keyID)

    let destination = try protectedDirectory()
      .appendingPathComponent(UUID().uuidString.lowercased())
      .appendingPathExtension(Constants.encryptedExtension)
    do {
      try encryptContainer(source: sourceURL, destination: destination, key: key)
      try applyFileProtection(to: destination)
      try NexusProtectedMediaResourceRegistry.shared.register(
        resourceID: resourceID,
        url: destination,
        kind: .encryptedAsset
      )

      var response: [String: Any] = [
        "encryptedPath": destination.path,
        "keyId": keyID,
        // `algorithm` always describes the encrypted media container. Keep
        // `format` as a backwards-compatible alias, but never reuse either
        // field for recipient-key wrapping metadata.
        "algorithm": Constants.contentEncryptionAlgorithm,
        "format": Constants.contentEncryptionAlgorithm,
        "formatVersion": Int(Constants.version),
      ]
      if let publicKey = optionalString(arguments["recipientPublicKey"]) {
        response.merge(
          try wrapContentKey(
            keyData,
            recipientPublicKeyBase64: publicKey,
            context: messageID
          ),
          uniquingKeysWith: { _, new in new }
        )
      }
      if bool(arguments["deleteSource"]) {
        try deleteAppContainerFile(at: sourceURL)
      }
      return response
    } catch {
      NexusProtectedMediaResourceRegistry.shared.unregister(
        resourceID: resourceID,
        expectedURL: destination
      )
      try? deleteKey(id: keyID)
      try? fileManager.removeItem(at: destination)
      throw error
    }
  }

  private func encryptContainer(
    source: URL,
    destination: URL,
    key: SymmetricKey
  ) throws {
    guard fileManager.createFile(
      atPath: destination.path,
      contents: nil,
      attributes: [.protectionKey: FileProtectionType.complete]
    ) else {
      throw BridgeError.invalidPath
    }
    let input = try FileHandle(forReadingFrom: source)
    let output = try FileHandle(forWritingTo: destination)
    defer {
      input.closeFile()
      output.closeFile()
    }

    output.write(Constants.magic)
    output.write(Data([Constants.version]))
    output.write(UInt32(Constants.chunkSize).bigEndianData)

    var chunkIndex: UInt64 = 0
    while true {
      let plaintext = input.readData(ofLength: Constants.chunkSize)
      guard !plaintext.isEmpty else {
        output.write(UInt32(0).bigEndianData)
        break
      }
      let nonce = AES.GCM.Nonce()
      let aad = authenticatedData(index: chunkIndex, plaintextLength: plaintext.count)
      let sealed = try AES.GCM.seal(
        plaintext,
        using: key,
        nonce: nonce,
        authenticating: aad
      )
      let nonceData = Data(sealed.nonce)
      guard nonceData.count == 12, sealed.tag.count == 16 else {
        throw BridgeError.invalidFormat
      }
      output.write(UInt32(plaintext.count).bigEndianData)
      output.write(nonceData)
      output.write(sealed.ciphertext)
      output.write(sealed.tag)
      chunkIndex &+= 1
    }
    output.synchronizeFile()
  }

  // MARK: - Decryption

  private func decryptFile(arguments rawArguments: Any?) throws -> [String: Any] {
    let arguments = try dictionary(rawArguments)
    let encryptedPath = try requiredString(arguments, "encryptedPath")
    let destinationPath = try requiredString(arguments, "destinationPath")
    let resourceID = try requiredString(arguments, "resourceId")
    let encryptedURL = URL(fileURLWithPath: encryptedPath).standardizedFileURL
    let destinationURL = URL(fileURLWithPath: destinationPath).standardizedFileURL
    try validateReadableAppContainerFile(encryptedURL)
    try validateWritableAppContainerPath(destinationURL)

    var keyData: Data
    if let keyID = optionalString(arguments["keyId"]) {
      keyData = try loadKey(id: keyID)
    } else if let encoded = optionalString(arguments["contentKeyBase64"]),
              let decoded = Data(base64Encoded: encoded),
              decoded.count == 32 {
      keyData = decoded
    } else {
      throw BridgeError.missingKey
    }
    defer { keyData.resetBytes(in: 0..<keyData.count) }
    let key = SymmetricKey(data: keyData)

    do {
      try decryptContainer(
        source: encryptedURL,
        destination: destinationURL,
        key: key
      )
      try applyFileProtection(to: destinationURL)
      try NexusProtectedMediaResourceRegistry.shared.register(
        resourceID: resourceID,
        url: destinationURL,
        kind: .decryptedOneTimeMedia
      )
      return ["decrypted": true, "resourceId": resourceID]
    } catch {
      NexusProtectedMediaResourceRegistry.shared.unregister(
        resourceID: resourceID,
        expectedURL: destinationURL
      )
      try? fileManager.removeItem(at: destinationURL)
      if error is CryptoKitError {
        throw BridgeError.integrityFailure
      }
      throw error
    }
  }

  private func decryptContainer(
    source: URL,
    destination: URL,
    key: SymmetricKey
  ) throws {
    guard fileManager.createFile(
      atPath: destination.path,
      contents: nil,
      attributes: [.protectionKey: FileProtectionType.complete]
    ) else {
      throw BridgeError.invalidPath
    }
    let input = try FileHandle(forReadingFrom: source)
    let output = try FileHandle(forWritingTo: destination)
    defer {
      input.closeFile()
      output.closeFile()
    }

    guard try readExactly(Constants.magic.count, from: input) == Constants.magic else {
      throw BridgeError.invalidFormat
    }
    guard let version = try readExactly(1, from: input).first,
          version == Constants.version else {
      throw BridgeError.unsupportedVersion
    }
    let chunkSize = Int(try UInt32(bigEndianData: readExactly(4, from: input)))
    guard chunkSize > 0, chunkSize <= Constants.maximumChunkSize else {
      throw BridgeError.invalidFormat
    }

    var chunkIndex: UInt64 = 0
    while true {
      let plaintextLength = Int(
        try UInt32(bigEndianData: readExactly(4, from: input))
      )
      if plaintextLength == 0 { break }
      guard plaintextLength <= chunkSize else { throw BridgeError.invalidFormat }
      let nonceData = try readExactly(12, from: input)
      let ciphertext = try readExactly(plaintextLength, from: input)
      let tag = try readExactly(16, from: input)
      let nonce = try AES.GCM.Nonce(data: nonceData)
      let sealed = try AES.GCM.SealedBox(
        nonce: nonce,
        ciphertext: ciphertext,
        tag: tag
      )
      let aad = authenticatedData(index: chunkIndex, plaintextLength: plaintextLength)
      let plaintext = try AES.GCM.open(
        sealed,
        using: key,
        authenticating: aad
      )
      output.write(plaintext)
      chunkIndex &+= 1
    }
    output.synchronizeFile()
  }

  private func authenticatedData(index: UInt64, plaintextLength: Int) -> Data {
    var data = Constants.magic
    data.append(Constants.version)
    data.append(contentsOf: index.bigEndianData)
    data.append(contentsOf: UInt32(plaintextLength).bigEndianData)
    return data
  }

  private func readExactly(_ count: Int, from handle: FileHandle) throws -> Data {
    guard count >= 0 else { throw BridgeError.invalidFormat }
    let data = handle.readData(ofLength: count)
    guard data.count == count else {
      throw BridgeError.invalidFormat
    }
    return data
  }

  // MARK: - Key wrapping / Keychain

  private enum LeaseAgreementProtection: String, Codable {
    case secureEnclave = "secure_enclave"
    case keychainThisDeviceOnly = "keychain_this_device_only"
  }

  private struct LeaseAgreementRecord: Codable {
    let storageVersion: Int
    let registrationID: String
    let protection: LeaseAgreementProtection
    let privateKeyRepresentation: Data
  }

  private enum LeaseAgreementPrivateKey {
    case secureEnclave(SecureEnclave.P256.KeyAgreement.PrivateKey)
    case software(P256.KeyAgreement.PrivateKey)

    var publicKey: P256.KeyAgreement.PublicKey {
      switch self {
      case .secureEnclave(let key): return key.publicKey
      case .software(let key): return key.publicKey
      }
    }

    func sharedSecret(
      with publicKey: P256.KeyAgreement.PublicKey
    ) throws -> SharedSecret {
      switch self {
      case .secureEnclave(let key):
        return try key.sharedSecretFromKeyAgreement(with: publicKey)
      case .software(let key):
        return try key.sharedSecretFromKeyAgreement(with: publicKey)
      }
    }
  }

  private struct LeaseWrappedKeyEnvelope {
    let ephemeralPublicKey: Data
    let nonce: Data
    let ciphertext: Data
    let tag: Data
  }

  /// Creates or loads a device/account scoped P-256 agreement key. This method
  /// is deliberately called only by the explicit Dart bootstrap API; message
  /// opening never registers or silently rotates a key.
  private func bootstrapLeaseKeyAgreement(
    arguments rawArguments: Any?
  ) throws -> [String: Any] {
    let arguments = try dictionary(rawArguments)
    let accountScope = try validatedSecurityIdentifier(
      requiredString(arguments, "accountScope"),
      name: "accountScope"
    )
    let accountToken = leaseAccountToken(accountScope)
    let record: LeaseAgreementRecord
    let privateKey: LeaseAgreementPrivateKey
    if let existing = try loadLeaseAgreementRecord(accountToken: accountToken) {
      record = existing
      privateKey = try restoreLeaseAgreementPrivateKey(from: existing)
    } else {
      (record, privateKey) = try createLeaseAgreementKey()
      try storeLeaseAgreementRecord(record, accountToken: accountToken)
    }
    return [
      "registrationId": record.registrationID,
      "publicKeyX963Base64": privateKey.publicKey.x963Representation.base64EncodedString(),
      "keyAgreementAlgorithm": Constants.leaseKeyAgreementAlgorithm,
      "wrappedKeyEnvelopeVersion": Int(Constants.leaseEnvelopeVersion),
      "protection": record.protection.rawValue,
    ]
  }

  /// Unwraps a versioned backend lease envelope and installs the 256-bit
  /// content key into the native content-key Keychain. Only the opaque key id
  /// is returned to Flutter.
  private func unwrapLeaseKey(
    arguments rawArguments: Any?
  ) throws -> [String: Any] {
    let arguments = try dictionary(rawArguments)
    let accountScope = try validatedSecurityIdentifier(
      requiredString(arguments, "accountScope"),
      name: "accountScope"
    )
    let messageID = try validatedSecurityIdentifier(
      requiredString(arguments, "messageId"),
      name: "messageId"
    )
    let leaseID = try validatedSecurityIdentifier(
      requiredString(arguments, "leaseId"),
      name: "leaseId"
    )
    guard let leaseVersionNumber = number(arguments["leaseVersion"]),
          leaseVersionNumber.doubleValue.isFinite,
          leaseVersionNumber.int64Value > 0,
          leaseVersionNumber.doubleValue == Double(leaseVersionNumber.int64Value) else {
      throw BridgeError.invalidArguments("leaseVersion")
    }
    let leaseVersion = UInt64(leaseVersionNumber.int64Value)
    let wrappedKeyBase64 = try requiredString(arguments, "wrappedKeyBase64")
    guard wrappedKeyBase64.utf8.count <= 16_384,
          let wrappedKey = Data(base64Encoded: wrappedKeyBase64) else {
      throw BridgeError.invalidArguments("wrappedKeyBase64")
    }

    let accountToken = leaseAccountToken(accountScope)
    guard let record = try loadLeaseAgreementRecord(accountToken: accountToken) else {
      throw BridgeError.missingLeaseAgreementKey
    }
    let privateKey = try restoreLeaseAgreementPrivateKey(from: record)
    let envelope = try parseLeaseWrappedKeyEnvelope(wrappedKey)
    let ephemeralPublicKey: P256.KeyAgreement.PublicKey
    do {
      ephemeralPublicKey = try P256.KeyAgreement.PublicKey(
        x963Representation: envelope.ephemeralPublicKey
      )
    } catch {
      throw BridgeError.invalidLeaseEnvelope
    }

    let binding = leaseKeyBindingContext(
      accountScope: accountScope,
      messageID: messageID,
      leaseID: leaseID,
      leaseVersion: leaseVersion
    )
    let sharedSecret = try privateKey.sharedSecret(with: ephemeralPublicKey)
    var hkdfInfo = Data("Nexus.OneTime.LeaseKey.HKDF.v1".utf8)
    hkdfInfo.append(binding)
    let wrappingKey = sharedSecret.hkdfDerivedSymmetricKey(
      using: SHA256.self,
      salt: Constants.leaseWrappingSalt,
      sharedInfo: hkdfInfo,
      outputByteCount: 32
    )
    let nonce: AES.GCM.Nonce
    let sealedBox: AES.GCM.SealedBox
    do {
      nonce = try AES.GCM.Nonce(data: envelope.nonce)
      sealedBox = try AES.GCM.SealedBox(
        nonce: nonce,
        ciphertext: envelope.ciphertext,
        tag: envelope.tag
      )
    } catch {
      throw BridgeError.invalidLeaseEnvelope
    }
    var aad = Data("Nexus.OneTime.LeaseKey.AAD.v1".utf8)
    aad.append(binding)
    var contentKey: Data
    do {
      contentKey = try AES.GCM.open(
        sealedBox,
        using: wrappingKey,
        authenticating: aad
      )
    } catch {
      throw BridgeError.integrityFailure
    }
    defer { contentKey.resetBytes(in: 0..<contentKey.count) }
    guard contentKey.count == 32 else { throw BridgeError.invalidLeaseEnvelope }

    let keyID = "lease.\(UUID().uuidString.lowercased())"
    try storeKey(contentKey, id: keyID, scopeTag: accountToken)
    return ["keyId": keyID]
  }

  private func purgeLeaseKeyAgreement(arguments rawArguments: Any?) throws {
    let arguments = try dictionary(rawArguments)
    let accountScope = try validatedSecurityIdentifier(
      requiredString(arguments, "accountScope"),
      name: "accountScope"
    )
    let accountToken = leaseAccountToken(accountScope)

    // Delete installed per-lease content keys even if the long-lived private
    // agreement record was already absent. Both operations are idempotent.
    let contentQuery: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: Constants.keychainService,
      kSecAttrGeneric as String: accountToken,
    ]
    let contentStatus = SecItemDelete(contentQuery as CFDictionary)
    guard contentStatus == errSecSuccess || contentStatus == errSecItemNotFound else {
      throw BridgeError.keychain(contentStatus)
    }

    let agreementQuery: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: Constants.leaseAgreementKeychainService,
      kSecAttrAccount as String: accountToken.hexString,
    ]
    let agreementStatus = SecItemDelete(agreementQuery as CFDictionary)
    guard agreementStatus == errSecSuccess || agreementStatus == errSecItemNotFound else {
      throw BridgeError.keychain(agreementStatus)
    }
  }

  private func createLeaseAgreementKey() throws -> (
    LeaseAgreementRecord,
    LeaseAgreementPrivateKey
  ) {
    let registrationID = UUID().uuidString.lowercased()
    if SecureEnclave.isAvailable {
      var accessError: Unmanaged<CFError>?
      if let accessControl = SecAccessControlCreateWithFlags(
        nil,
        kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
        .privateKeyUsage,
        &accessError
      ) {
        do {
          let key = try SecureEnclave.P256.KeyAgreement.PrivateKey(
            compactRepresentable: false,
            accessControl: accessControl,
            authenticationContext: nil
          )
          return (
            LeaseAgreementRecord(
              storageVersion: 1,
              registrationID: registrationID,
              protection: .secureEnclave,
              privateKeyRepresentation: key.dataRepresentation
            ),
            .secureEnclave(key)
          )
        } catch {
          // A device may report Secure Enclave availability while policy or
          // entitlement prevents key creation. The ThisDeviceOnly software
          // key remains a secure, non-exported-to-Dart production boundary.
        }
      }
    }

    let key = P256.KeyAgreement.PrivateKey(compactRepresentable: false)
    return (
      LeaseAgreementRecord(
        storageVersion: 1,
        registrationID: registrationID,
        protection: .keychainThisDeviceOnly,
        privateKeyRepresentation: key.rawRepresentation
      ),
      .software(key)
    )
  }

  private func restoreLeaseAgreementPrivateKey(
    from record: LeaseAgreementRecord
  ) throws -> LeaseAgreementPrivateKey {
    guard record.storageVersion == 1,
          !record.registrationID.isEmpty else {
      throw BridgeError.unsupportedVersion
    }
    do {
      switch record.protection {
      case .secureEnclave:
        return .secureEnclave(
          try SecureEnclave.P256.KeyAgreement.PrivateKey(
            dataRepresentation: record.privateKeyRepresentation,
            authenticationContext: nil
          )
        )
      case .keychainThisDeviceOnly:
        return .software(
          try P256.KeyAgreement.PrivateKey(
            rawRepresentation: record.privateKeyRepresentation
          )
        )
      }
    } catch {
      // Never rotate here: the backend still targets the registered public
      // key, so replacement would make a lease look decryptable when it is not.
      throw BridgeError.missingLeaseAgreementKey
    }
  }

  private func storeLeaseAgreementRecord(
    _ record: LeaseAgreementRecord,
    accountToken: Data
  ) throws {
    let encoded = try JSONEncoder().encode(record)
    let query: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: Constants.leaseAgreementKeychainService,
      kSecAttrAccount as String: accountToken.hexString,
      kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
      kSecValueData as String: encoded,
    ]
    let status = SecItemAdd(query as CFDictionary, nil)
    guard status == errSecSuccess else { throw BridgeError.keychain(status) }
  }

  private func loadLeaseAgreementRecord(
    accountToken: Data
  ) throws -> LeaseAgreementRecord? {
    let query: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: Constants.leaseAgreementKeychainService,
      kSecAttrAccount as String: accountToken.hexString,
      kSecReturnData as String: true,
      kSecMatchLimit as String: kSecMatchLimitOne,
    ]
    var result: CFTypeRef?
    let status = SecItemCopyMatching(query as CFDictionary, &result)
    if status == errSecItemNotFound { return nil }
    guard status == errSecSuccess, let encoded = result as? Data else {
      throw BridgeError.keychain(status)
    }
    do {
      return try JSONDecoder().decode(LeaseAgreementRecord.self, from: encoded)
    } catch {
      throw BridgeError.invalidFormat
    }
  }

  private func parseLeaseWrappedKeyEnvelope(
    _ data: Data
  ) throws -> LeaseWrappedKeyEnvelope {
    // NXKW | version:u8 | ephemeralLen:u16 | nonceLen:u8 |
    // ciphertextLen:u16 | tagLen:u8 | fields...
    guard data.count >= 11 else { throw BridgeError.invalidLeaseEnvelope }
    var offset = 0
    func consume(_ count: Int) throws -> Data {
      guard count >= 0, offset <= data.count - count else {
        throw BridgeError.invalidLeaseEnvelope
      }
      let value = data.subdata(in: offset..<(offset + count))
      offset += count
      return value
    }
    guard try consume(Constants.leaseEnvelopeMagic.count) == Constants.leaseEnvelopeMagic,
          try consume(1).first == Constants.leaseEnvelopeVersion else {
      throw BridgeError.invalidLeaseEnvelope
    }
    let ephemeralLength = Int(
      try UInt16(bigEndianData: consume(2))
    )
    let nonceLength = Int(try consume(1).first ?? 0)
    let ciphertextLength = Int(
      try UInt16(bigEndianData: consume(2))
    )
    let tagLength = Int(try consume(1).first ?? 0)
    guard ephemeralLength == 65,
          nonceLength == 12,
          ciphertextLength == 32,
          tagLength == 16,
          data.count == offset + ephemeralLength + nonceLength +
            ciphertextLength + tagLength else {
      throw BridgeError.invalidLeaseEnvelope
    }
    let ephemeral = try consume(ephemeralLength)
    let nonce = try consume(nonceLength)
    let ciphertext = try consume(ciphertextLength)
    let tag = try consume(tagLength)
    guard offset == data.count else { throw BridgeError.invalidLeaseEnvelope }
    return LeaseWrappedKeyEnvelope(
      ephemeralPublicKey: ephemeral,
      nonce: nonce,
      ciphertext: ciphertext,
      tag: tag
    )
  }

  private func leaseKeyBindingContext(
    accountScope: String,
    messageID: String,
    leaseID: String,
    leaseVersion: UInt64
  ) -> Data {
    var data = Data("Nexus.OneTime.LeaseKey.Binding.v1".utf8)
    data.append(lengthPrefixedUTF8(accountScope))
    data.append(lengthPrefixedUTF8(messageID))
    data.append(lengthPrefixedUTF8(leaseID))
    data.append(leaseVersion.bigEndianData)
    return data
  }

  private func lengthPrefixedUTF8(_ value: String) -> Data {
    let encoded = Data(value.utf8)
    var result = UInt32(encoded.count).bigEndianData
    result.append(encoded)
    return result
  }

  private func leaseAccountToken(_ accountScope: String) -> Data {
    Data(SHA256.hash(data: Data(accountScope.utf8)))
  }

  private func validatedSecurityIdentifier(
    _ value: String,
    name: String
  ) throws -> String {
    guard !value.contains("\0"), value.utf8.count <= 512 else {
      throw BridgeError.invalidArguments(name)
    }
    return value
  }

  private func wrapContentKey(
    _ contentKey: Data,
    recipientPublicKeyBase64: String,
    context: String
  ) throws -> [String: Any] {
    guard let publicKeyData = Data(base64Encoded: recipientPublicKeyBase64) else {
      throw BridgeError.invalidArguments("recipientPublicKey")
    }
    let recipientKey = try P256.KeyAgreement.PublicKey(
      x963Representation: publicKeyData
    )
    let ephemeralKey = P256.KeyAgreement.PrivateKey()
    let sharedSecret = try ephemeralKey.sharedSecretFromKeyAgreement(with: recipientKey)
    let wrappingKey = sharedSecret.hkdfDerivedSymmetricKey(
      using: SHA256.self,
      salt: Constants.wrappingSalt,
      sharedInfo: Data(context.utf8),
      outputByteCount: 32
    )
    let sealed = try AES.GCM.seal(contentKey, using: wrappingKey)
    guard let combined = sealed.combined else { throw BridgeError.invalidFormat }
    return [
      "wrappedKey": combined.base64EncodedString(),
      "ephemeralPublicKey": ephemeralKey.publicKey.x963Representation.base64EncodedString(),
      "keyWrapAlgorithm": Constants.keyWrapAlgorithm,
    ]
  }

  private func storeKey(
    _ key: Data,
    id: String,
    scopeTag: Data? = nil
  ) throws {
    try? deleteKey(id: id)
    var query: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: Constants.keychainService,
      kSecAttrAccount as String: id,
      kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
      kSecValueData as String: key,
    ]
    if let scopeTag { query[kSecAttrGeneric as String] = scopeTag }
    let status = SecItemAdd(query as CFDictionary, nil)
    guard status == errSecSuccess else { throw BridgeError.keychain(status) }
  }

  private func loadKey(id: String) throws -> Data {
    let query: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: Constants.keychainService,
      kSecAttrAccount as String: id,
      kSecReturnData as String: true,
      kSecMatchLimit as String: kSecMatchLimitOne,
    ]
    var result: CFTypeRef?
    let status = SecItemCopyMatching(query as CFDictionary, &result)
    if status == errSecItemNotFound { throw BridgeError.missingKey }
    guard status == errSecSuccess, let data = result as? Data else {
      throw BridgeError.keychain(status)
    }
    return data
  }

  private func deleteKey(id: String) throws {
    let query: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: Constants.keychainService,
      kSecAttrAccount as String: id,
    ]
    let status = SecItemDelete(query as CFDictionary)
    guard status == errSecSuccess || status == errSecItemNotFound else {
      throw BridgeError.keychain(status)
    }
  }

  private func deleteAllKeys() throws {
    let query: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: Constants.keychainService,
    ]
    let status = SecItemDelete(query as CFDictionary)
    guard status == errSecSuccess || status == errSecItemNotFound else {
      throw BridgeError.keychain(status)
    }
  }

  // MARK: - Cleanup

  /// Runs once for the whole iOS process, before any Dart one-time session can
  /// be restored. A Flutter engine may be registered more than once; the
  /// static guard prevents a secondary engine from erasing active media.
  private func scheduleLaunchResidueCleanupOnce() {
    Self.launchCleanupLock.lock()
    let shouldSchedule = !Self.didScheduleLaunchCleanup
    Self.didScheduleLaunchCleanup = true
    Self.launchCleanupLock.unlock()
    guard shouldSchedule else { return }

    queue.async { [weak self] in
      guard let self else { return }
      // Key deletion is the security boundary on APFS/flash storage. File
      // removal is still attempted independently even if Keychain is locked.
      try? self.deleteAllKeys()
      guard let directory = try? self.protectedDirectory(),
            let files = try? self.fileManager.contentsOfDirectory(
              at: directory,
              includingPropertiesForKeys: nil,
              options: [.skipsHiddenFiles]
            ) else { return }
      for file in files {
        try? self.fileManager.removeItem(at: file)
        NexusProtectedMediaResourceRegistry.shared.unregister(url: file)
      }
    }
  }

  private func cleanupOrphans(arguments rawArguments: Any?) throws -> [String: Any] {
    let arguments = try dictionary(rawArguments)
    let cutoffSeconds = number(arguments["olderThanEpochSeconds"])?.doubleValue
      ?? Date().addingTimeInterval(-86_400).timeIntervalSince1970
    let cutoff = Date(timeIntervalSince1970: cutoffSeconds)
    let directory = try protectedDirectory()
    let resources: Set<URLResourceKey> = [
      .isRegularFileKey,
      .contentModificationDateKey,
    ]
    let files = try fileManager.contentsOfDirectory(
      at: directory,
      includingPropertiesForKeys: Array(resources),
      options: [.skipsHiddenFiles]
    )
    var deleted = 0
    for file in files {
      let values = try file.resourceValues(forKeys: resources)
      guard values.isRegularFile == true,
            let modified = values.contentModificationDate,
            modified < cutoff else { continue }
      rollbackProtectedDownloadWrites(expectedURL: file)
      if fileManager.fileExists(atPath: file.path) {
        try fileManager.removeItem(at: file)
      }
      NexusProtectedMediaResourceRegistry.shared.unregister(url: file)
      deleted += 1
    }
    return ["deletedCount": deleted]
  }

  private func deleteAppContainerFile(at url: URL) throws {
    try validateWritableAppContainerPath(url)
    if fileManager.fileExists(atPath: url.path) {
      // APFS/flash storage cannot promise physical overwrite. Security comes
      // from per-message key revocation; this removes the remaining pathname.
      try fileManager.removeItem(at: url)
    }
  }

  private func applyFileProtection(to url: URL) throws {
    try fileManager.setAttributes(
      [.protectionKey: FileProtectionType.complete],
      ofItemAtPath: url.path
    )
    var values = URLResourceValues()
    values.isExcludedFromBackup = true
    var mutableURL = url
    try mutableURL.setResourceValues(values)
  }

  // MARK: - Validation

  private func validateReadableAppContainerFile(_ url: URL) throws {
    try validateWritableAppContainerPath(url)
    var isDirectory: ObjCBool = false
    guard fileManager.fileExists(atPath: url.path, isDirectory: &isDirectory),
          !isDirectory.boolValue,
          fileManager.isReadableFile(atPath: url.path) else {
      throw BridgeError.invalidPath
    }
  }

  private func validateWritableAppContainerPath(_ url: URL) throws {
    let standardized = url.standardizedFileURL
    let home = URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
      .standardizedFileURL
    guard standardized.path == home.path ||
            standardized.path.hasPrefix(home.path + "/") else {
      throw BridgeError.invalidContainer
    }
    let parent = standardized.deletingLastPathComponent()
    if !fileManager.fileExists(atPath: parent.path) {
      try fileManager.createDirectory(
        at: parent,
        withIntermediateDirectories: true,
        attributes: [.protectionKey: FileProtectionType.complete]
      )
    }
  }

  private func dictionary(_ value: Any?) throws -> [String: Any] {
    guard let dictionary = value as? [String: Any] else {
      throw BridgeError.invalidArguments("arguments")
    }
    return dictionary
  }

  private func requiredString(
    _ dictionary: [String: Any],
    _ key: String
  ) throws -> String {
    guard let value = optionalString(dictionary[key]) else {
      throw BridgeError.invalidArguments(key)
    }
    return value
  }

  private func requiredData(_ value: Any?, name: String) throws -> Data {
    if let typedData = value as? FlutterStandardTypedData {
      return typedData.data
    }
    if let data = value as? Data { return data }
    throw BridgeError.invalidArguments(name)
  }

  private func requiredPositiveInt64(
    _ dictionary: [String: Any],
    key: String,
    maximum: Int64
  ) throws -> Int64 {
    guard let rawValue = dictionary[key] as? NSNumber else {
      throw BridgeError.invalidArguments(key)
    }
    let doubleValue = rawValue.doubleValue
    guard doubleValue.isFinite,
          doubleValue > 0,
          doubleValue <= Double(maximum),
          doubleValue.rounded(.towardZero) == doubleValue else {
      throw BridgeError.invalidArguments(key)
    }
    return Int64(doubleValue)
  }

  private func isOpaqueIdentifier(_ value: String) -> Bool {
    guard value.count >= 8, value.count <= 200 else { return false }
    return value.unicodeScalars.allSatisfy { scalar in
      CharacterSet.alphanumerics.contains(scalar) || scalar == "-" || scalar == "_"
    }
  }

  private func optionalString(_ value: Any?) -> String? {
    let string = (value as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
    return string?.isEmpty == false ? string : nil
  }

  private func bool(_ value: Any?) -> Bool {
    if let value = value as? Bool { return value }
    if let value = value as? NSNumber { return value.boolValue }
    return ["true", "1", "yes"].contains(
      String(describing: value ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    )
  }

  private func number(_ value: Any?) -> NSNumber? {
    if let value = value as? NSNumber { return value }
    if let value = value as? String, let double = Double(value) {
      return NSNumber(value: double)
    }
    return nil
  }
}

private extension UInt32 {
  var bigEndianData: Data {
    var value = bigEndian
    return Data(bytes: &value, count: MemoryLayout<UInt32>.size)
  }

  init(bigEndianData data: Data) throws {
    guard data.count == MemoryLayout<UInt32>.size else {
      throw CocoaError(.fileReadCorruptFile)
    }
    self = data.withUnsafeBytes { rawBuffer in
      rawBuffer.loadUnaligned(as: UInt32.self).bigEndian
    }
  }
}

private extension UInt16 {
  init(bigEndianData data: Data) throws {
    guard data.count == MemoryLayout<UInt16>.size else {
      throw CocoaError(.fileReadCorruptFile)
    }
    self = data.withUnsafeBytes { rawBuffer in
      rawBuffer.loadUnaligned(as: UInt16.self).bigEndian
    }
  }
}

private extension UInt64 {
  var bigEndianData: Data {
    var value = bigEndian
    return Data(bytes: &value, count: MemoryLayout<UInt64>.size)
  }
}

private extension Data {
  var hexString: String {
    map { String(format: "%02x", $0) }.joined()
  }
}
