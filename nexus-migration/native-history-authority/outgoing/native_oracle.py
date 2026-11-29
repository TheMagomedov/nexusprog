"""Compile selected production Swift object-coding and message-rendering methods on macOS."""
from pathlib import Path
import subprocess
import sys


def between(source, begin, end):
    start = source.index(begin)
    return source[start:source.index(end, start)]


def method(source, declaration):
    start = source.index(declaration)
    end = source.index("\n    }", start) + len("\n    }")
    return source[start:end] + "\n"


def build(work, native):
    postbox = native / "submodules/Postbox/Sources"
    core = native / "submodules/TelegramCore/Sources/SyncCore"
    murmur = native / "submodules/MurMurHash32"
    header = murmur / "PublicHeaders/MurMurHash32/MurMurHash32.h"
    obj = work / "murmur.o"
    subprocess.run(["xcrun", "clang", "-fobjc-arc", "-I", header.parents[1], "-c",
                    murmur / "Sources/MurMurHash32.m", "-o", obj], check=True)
    coding = (postbox / "Coding.swift").read_text()
    # Keep registry, buffers, wire tags, key searches and the exact methods used
    # by the concrete attribute class. Unrelated modules need no host-side build.
    parts = [
        coding[:coding.index("enum ObjectDataValueType")].replace("import MurMurHash32", ""),
        """
func mdb_cmp_memn(_ a: UnsafeRawPointer, _ ac: Int, _ b: UnsafeRawPointer, _ bc: Int) -> Int32 {
    return memcmp(a, b, min(ac, bc))
}
public protocol MessageAttribute: AnyObject, PostboxCoding {}
""",
        between(coding, "public final class PostboxEncoder {", "    public func encodeInt32Array("),
        method(coding, "    public func encodeData(_ data: Data, forKey key: String)"), "}\n",
        between(coding, "public final class PostboxDecoder {", "    private class func positionOnStringKey("),
    ]
    for declaration in ("decodeInt32ForKey", "decodeOptionalInt32ForKey", "decodeInt64ForKey",
                        "decodeOptionalInt64ForKey", "decodeDataForKey", "decodeRootObject()",
                        "decodeObjectForKey(_ key: String) -> PostboxCoding?", "decodeAnyObjectForKey",
                        "decodeObjectForKey(_ key: String, decoder:"):
        parts.append(method(coding, "    public func " + declaration))
    parts.append("}\n")
    parts.append(between((postbox / "ItemCollection.swift").read_text(),
                         "public struct ItemCollectionId", "public protocol ItemCollectionInfo:"))
    # savedGif has no associated reference payload. Its production enum branch and
    # discriminator run verbatim; the unused associated types satisfy the compiler.
    parts.append("""
public struct UnusedReference: Equatable, PostboxCoding {
    public init(decoder: PostboxDecoder) {}
    public func encode(_ encoder: PostboxEncoder) {}
}
public typealias MessageReference = UnusedReference
public typealias WebpageReference = UnusedReference
public typealias StickerPackReference = UnusedReference
public typealias PeerReference = UnusedReference
""")
    parts.append(between((core / "SyncCore_MediaReference.swift").read_text(),
                         "public enum PartialMediaReference:", "    public func mediaReference("))
    parts.append("}\n")
    parts.append((core / "SyncCore_OutgoingMessageInfoAttribute.swift").read_text().replace("import Postbox", ""))
    parts.append(between((postbox / "NexusHistoryAuthority.swift").read_text(),
                         "public struct NexusOutgoingMessageInfo:", "/// The layout"))
    parts.append(between((postbox / "IntermediateMessage.swift").read_text(),
                         "struct NexusProjectedOutgoingAttribute {", "class IntermediateMessage {"))
    parts.append("""
struct IntermediateMessage {
    let attributesData: ReadBuffer
    let projectedOutgoing: NexusProjectedOutgoingAttribute?
}
struct Table {
""")
    parts.append(between((postbox / "MessageHistoryTable.swift").read_text(),
                         "    static func renderMessageAttributes(", "    func renderMessageMedia("))
    parts.append("}\n")
    factory = between((core / "SyncCore_StandaloneAccountTransaction.swift").read_text(),
                      "        makeOutgoingMessageAttribute: {", "        mergeMessageAttributes: {")
    closure = factory.split(": ", 1)[1].strip().removesuffix(",")
    parts.append("let make: (NexusOutgoingMessageInfo) -> MessageAttribute = " + closure)
    parts.append(Path(__file__).with_name("Checks.swift").read_text())
    swift = work / "main.swift"
    swift.write_text("\n".join(parts))
    subprocess.run(["xcrun", "swiftc", "-import-objc-header", header, swift, obj, "-o", work / "oracle"], check=True)


if __name__ == "__main__":
    build(Path(sys.argv[1]), Path(sys.argv[2]))
