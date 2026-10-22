import Foundation

// Compile with the exact production PreferencesView.swift. These doubles model
// a retained native projection and a newer verified authority snapshot; the
// production replay/refresh methods themselves are not copied into this test.
public protocol PostboxView: AnyObject {}
protocol MutablePostboxView: AnyObject {
    func replay(postbox: PostboxImpl, transaction: PostboxTransaction) -> Bool
    func refreshDueToExternalTransaction(postbox: PostboxImpl) -> Bool
    func immutableView() -> PostboxView
}
public struct ValueBoxKey: Hashable {
    let prefix: Int32
    let id: Int64?
    func isPrefix(to key: ValueBoxKey) -> Bool { prefix == key.prefix && (id == nil || id == key.id) }
}
public final class PreferencesEntry: Equatable {
    let data: Data
    init(_ text: String) { data = Data(text.utf8) }
    public static func == (lhs: PreferencesEntry, rhs: PreferencesEntry) -> Bool { lhs.data == rhs.data }
}
enum PreferencesOperation { case update(ValueBoxKey, PreferencesEntry?) }
struct PostboxTransaction { let currentPreferencesOperations: [PreferencesOperation] }
final class TestAuthority {
    let prefix: Int32
    let values: [ValueBoxKey: PreferencesEntry]
    init(prefix: Int32, values: [ValueBoxKey: PreferencesEntry]) { self.prefix = prefix; self.values = values }
    func containsPreference(_ key: ValueBoxKey) -> Bool { key.prefix == prefix && key.id != nil }
}
final class TestPreferencesTable {
    var native: [ValueBoxKey: PreferencesEntry] = [:]
    var nexusAuthority: TestAuthority?
    func get(key: ValueBoxKey) -> PreferencesEntry? {
        if let authority = nexusAuthority, authority.containsPreference(key) { return authority.values[key] }
        return native[key]
    }
    func getKeysWithPrefix(keyPrefix: ValueBoxKey) -> [ValueBoxKey] {
        var keys = Set(native.keys.filter { nexusAuthority?.containsPreference($0) != true })
        if let authority = nexusAuthority { keys.formUnion(authority.values.keys) }
        return keys.filter { keyPrefix.isPrefix(to: $0) }
    }
}
final class PostboxImpl { let preferencesTable = TestPreferencesTable() }
private struct Failure: Error { let reason: String }
private func expect(_ condition: Bool, _ reason: String) throws {
    if !condition { throw Failure(reason: reason) }
}

@main
private enum NativeDraftPreferenceViewChecks {
    static func main() throws {
        let postbox = PostboxImpl()
        let a = ValueBoxKey(prefix: 45, id: 1)
        let b = ValueBoxKey(prefix: 45, id: Int64.max)
        let c = ValueBoxKey(prefix: 45, id: Int64.min)
        let foreign = ValueBoxKey(prefix: 46, id: 1)
        let prefix = ValueBoxKey(prefix: 45, id: nil)
        let old = PreferencesEntry("old pending draft")
        let newer = PreferencesEntry("new external draft🙂")
        let added = PreferencesEntry("new external scoped key")
        let foreignOld = PreferencesEntry("legacy preference")
        postbox.preferencesTable.native = [a: old, b: old, foreign: foreignOld]
        let fixed = MutablePreferencesView(postbox: postbox, keys: [a, b, c, foreign])
        let grouped = MutablePreferencesPrefixView(postbox: postbox, keyPrefix: prefix)
        // Source mutation committed, then external draft changes while Rust is
        // retried. Once caught up, the snapshot contains the newer final values.
        postbox.preferencesTable.nexusAuthority = TestAuthority(prefix: 45, values: [a: newer, c: added])
        postbox.preferencesTable.native[foreign] = PreferencesEntry("unrelated external preference")
        let delayed = PostboxTransaction(currentPreferencesOperations: [.update(a, old), .update(b, old)])
        try expect(fixed.replay(postbox: postbox, transaction: delayed), "fixed-key replay updates")
        try expect(grouped.replay(postbox: postbox, transaction: delayed), "prefix replay updates")
        let firstFixed = fixed.immutableView() as! PreferencesView
        let firstGrouped = grouped.immutableView() as! PreferencesPrefixView
        try expect(firstFixed.values[a] == newer && firstFixed.values[b] == nil, "first publication must use latest Rust value/tombstone, never captured stale values")
        try expect(firstGrouped.values[a] == newer && firstGrouped.values[b] == nil, "prefix first publication must use latest Rust value/tombstone")
        try expect(firstFixed.values[foreign] == foreignOld, "unrelated preference refresh policy unchanged")
        try expect(fixed.nexusRefreshDraftAuthority(postbox: postbox), "external new scoped key refreshes fixed view")
        try expect(grouped.nexusRefreshDraftAuthority(postbox: postbox), "external new scoped key refreshes prefix view")
        try expect((fixed.immutableView() as! PreferencesView).values[c] == added, "fixed scoped addition visible")
        try expect((grouped.immutableView() as! PreferencesPrefixView).values[c] == added, "prefix scoped addition visible")
        try expect(!fixed.nexusRefreshDraftAuthority(postbox: postbox) && !grouped.nexusRefreshDraftAuthority(postbox: postbox), "unchanged refresh is idempotent")
        postbox.preferencesTable.nexusAuthority = TestAuthority(prefix: 45, values: [:])
        _ = fixed.replay(postbox: postbox, transaction: delayed)
        _ = grouped.replay(postbox: postbox, transaction: delayed)
        _ = fixed.nexusRefreshDraftAuthority(postbox: postbox)
        _ = grouped.nexusRefreshDraftAuthority(postbox: postbox)
        try expect((fixed.immutableView() as! PreferencesView).values[a] == nil && (fixed.immutableView() as! PreferencesView).values[c] == nil, "clear cannot resurrect through delayed update")
        try expect((grouped.immutableView() as! PreferencesPrefixView).values.isEmpty, "prefix removals enumerate prior keys too")
        let foreignNext = PreferencesEntry("captured unrelated update")
        _ = fixed.replay(postbox: postbox, transaction: PostboxTransaction(currentPreferencesOperations: [.update(foreign, foreignNext)]))
        try expect((fixed.immutableView() as! PreferencesView).values[foreign] == foreignNext, "unscoped operation retains native behavior")

        let legacy = PostboxImpl()
        legacy.preferencesTable.native[a] = newer
        let legacyView = MutablePreferencesView(postbox: legacy, keys: [a])
        _ = legacyView.replay(postbox: legacy, transaction: PostboxTransaction(currentPreferencesOperations: [.update(a, old)]))
        try expect((legacyView.immutableView() as! PreferencesView).values[a] == old, "non-promoted replay remains unchanged")
        try expect(!legacyView.nexusRefreshDraftAuthority(postbox: legacy), "non-promoted scoped refresh is disabled")
        print("PASS exact production preference views: stale deferred operations publish current Rust values; external additions/tombstones refresh fixed/prefix scopes; no transient stale draft; legacy and unrelated preferences unchanged")
    }
}
