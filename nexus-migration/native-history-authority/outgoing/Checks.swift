final class OtherMessageInfo: MessageAttribute {
  let id: Int64
  init(_ id: Int64) { self.id = id }
  init(decoder: PostboxDecoder) { id = decoder.decodeInt64ForKey("id", orElse: 0) }
  func encode(_ encoder: PostboxEncoder) { encoder.encodeInt64(id, forKey: "id") }
}
declareEncodable(
  OutgoingMessageInfoAttribute.self, f: { OutgoingMessageInfoAttribute(decoder: $0) })
declareEncodable(OtherMessageInfo.self, f: { OtherMessageInfo(decoder: $0) })
func encode(_ attr: MessageAttribute) -> Data {
  let e = PostboxEncoder()
  e.encodeRootObject(attr)
  return e.makeData()
}
func attrsFrame(_ objects: [Data]) -> Data {
  var out = Data()
  func length(_ n: Int) {
    var w = Int32(n).littleEndian
    withUnsafeBytes(of: &w) { out.append(contentsOf: $0) }
  }
  length(objects.count)
  for o in objects {
    length(o.count)
    out.append(o)
  }
  return out
}
if CommandLine.arguments.contains("generate") {
  let native = OutgoingMessageInfoAttribute(
    uniqueId: Int64.min, flags: OutgoingMessageInfoFlags(rawValue: Int32.min), acknowledged: true,
    correlationId: Int64.max,
    bubbleUpEmojiOrStickersets: [
      ItemCollectionId(namespace: Int32.min, id: Int64.max),
      ItemCollectionId(namespace: -1, id: Int64.min),
    ], partialReference: nil)
  let nested = OutgoingMessageInfoAttribute(
    uniqueId: -23, flags: [], acknowledged: false, correlationId: nil,
    bubbleUpEmojiOrStickersets: [], partialReference: .savedGif)
  let other = encode(OtherMessageInfo(99))
  let result = [
    "mixed": attrsFrame([other, encode(native), other, encode(native)]),
    "nested": attrsFrame([encode(nested), other]), "signed": attrsFrame([encode(native)]),
  ]
  print(
    String(
      data: try! JSONSerialization.data(
        withJSONObject: result.mapValues { $0.base64EncodedString() }), encoding: .utf8)!)
} else {
  struct Input: Decodable {
    let frame: String
    let outgoing: NexusOutgoingMessageInfo?
  }
  while let line = readLine() {
    let input = try! JSONDecoder().decode(Input.self, from: Data(line.utf8))
    let raw = Data(base64Encoded: input.frame)!
    let baseline = Table.renderMessageAttributes(
      IntermediateMessage(attributesData: ReadBuffer(data: raw), projectedOutgoing: nil))
    var called = 0
    let projected = input.outgoing.map {
      NexusProjectedOutgoingAttribute(
        info: $0,
        make: { info in
          called += 1
          return make(info)
        })
    }
    let original = ReadBuffer(data: raw)
    let migrated = Table.renderMessageAttributes(
      IntermediateMessage(attributesData: original, projectedOutgoing: projected))
    precondition(raw == original.makeData() && baseline.map(encode) == migrated.map(encode))
    print(
      "{\"typed\":\(called),\"orderedRenderedCount\":\(baseline.count),\"renderedNativelyReencodedBytesEqual\":true,\"rawUnchanged\":true}"
    )
    fflush(stdout)
  }
}
