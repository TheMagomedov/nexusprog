import Foundation
import SQLite3

// Only the NXH1 helper block is inserted from the reviewed production file.
// These SQLite wrappers are test support, not alternative capture logic.
private let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
private struct SqliteValueBoxTable { let table: ValueBoxTable }
private struct ValueBoxFullTextTable { let id: Int32 }
private struct SQLiteCheckFailure: Error { let reason: String }
private func sqliteExpect(_ value: @autoclosure () throws -> Bool, _ reason: String) throws {
    if try !value() { throw SQLiteCheckFailure(reason: reason) }
}
private extension ValueBoxKey {
    func getInt64(_ offset: Int) -> Int64 { Int64(bigEndian: memory.advanced(by: offset).loadUnaligned(as: Int64.self)) }
}
private struct SqlitePreparedStatement {
    let statement: OpaquePointer?
    func bind(_ index: Int, data: UnsafeRawPointer, length: Int) { sqlite3_bind_blob(statement, Int32(index), data, Int32(length), transient) }
    func bindText(_ index: Int, data: UnsafeRawPointer, length: Int) { sqlite3_bind_text(statement, Int32(index), data.assumingMemoryBound(to: CChar.self), Int32(length), transient) }
    func bind(_ index: Int, number: Int64) { sqlite3_bind_int64(statement, Int32(index), number) }
    func destroy() { sqlite3_finalize(statement) }
    func int64At(_ index: Int) -> Int64 { sqlite3_column_int64(statement, Int32(index)) }
    func valueAt(_ index: Int) -> ReadBuffer {
        let count = Int(sqlite3_column_bytes(statement, Int32(index)))
        return ReadBuffer(data: count == 0 ? Data() : Data(bytes: sqlite3_column_blob(statement, Int32(index))!, count: count))
    }
    func keyAt(_ index: Int) -> ValueBoxKey {
        let data = valueAt(index).makeData(), key = ValueBoxKey(length: Int(sqlite3_column_bytes(statement, Int32(index))))
        data.withUnsafeBytes { if let base = $0.baseAddress { memcpy(key.memory, base, data.count) } }
        return key
    }
    func int64KeyAt(_ index: Int) -> ValueBoxKey { let key = ValueBoxKey(length: 8); key.setInt64(0, value: int64At(index)); return key }
}
private final class SQLiteDatabase {
    var handle: OpaquePointer?
    init() { precondition(sqlite3_open(":memory:", &handle) == SQLITE_OK) }
    deinit { sqlite3_close(handle) }
    func execute(_ sql: String) throws {
        guard sqlite3_exec(handle, sql, nil, nil, nil) == SQLITE_OK else { throw SQLiteCheckFailure(reason: "SQLite test setup failed") }
    }
}
private final class SqliteValueBox {
    let database = SQLiteDatabase()
    var tables: [Int32: SqliteValueBoxTable] = [:]
    var fullTextTables: [Int32: ValueBoxFullTextTable] = [:]
    func get(_ table: ValueBoxTable, key: ValueBoxKey) -> ReadBuffer? {
        var raw: OpaquePointer?
        guard sqlite3_prepare_v2(database.handle, "SELECT value FROM t\(table.id) WHERE key = ?", -1, &raw, nil) == SQLITE_OK else { return nil }
        let statement = SqlitePreparedStatement(statement: raw)
        defer { statement.destroy() }
        if table.keyType == .binary { statement.bind(1, data: key.memory, length: key.length) }
        else { statement.bind(1, number: key.getInt64(0)) }
        return sqlite3_step(raw) == SQLITE_ROW ? statement.valueAt(0) : nil
    }
// PRODUCTION_HELPER
}

private extension SqliteValueBox {
    func probeRows(_ table: ValueBoxTable, range: (ValueBoxKey, ValueBoxKey)? = nil) {
        nexusHistoryWillMutateRows(table, range: range)
    }
    func probeFTS(_ item: String, emit: (Data, Data) throws -> Void) throws {
        try nexusHistoryRawScan("ft41", itemID: item, emit: emit)
    }
}

@main
private enum NativeHistorySQLiteChecks {
    static func key(_ value: Int64) -> ValueBoxKey { let key = ValueBoxKey(length: 8); key.setInt64(0, value: value); return key }
    static func binary(_ value: UInt8) -> ValueBoxKey { let key = ValueBoxKey(length: 1); key.setUInt8(0, value: value); return key }
    static func main() throws {
        let box = SqliteValueBox()
        let binaryTable = ValueBoxTable(id: 7, keyType: .binary, compactValuesOnCreation: false)
        let integerTable = ValueBoxTable(id: 2, keyType: .int64, compactValuesOnCreation: false)
        box.tables[7] = SqliteValueBoxTable(table: binaryTable)
        box.tables[2] = SqliteValueBoxTable(table: integerTable)
        box.fullTextTables[41] = ValueBoxFullTextTable(id: 41)
        try box.database.execute("CREATE TABLE t7(key BLOB PRIMARY KEY,value BLOB); INSERT INTO t7 VALUES(x'00',x'00'),(x'01',x'ff'),(x'02',NULL),(x'03',x'03')")
        try box.database.execute("CREATE TABLE t2(key INTEGER PRIMARY KEY,value BLOB); INSERT INTO t2 VALUES(-3,x'fd'),(-2,x'fe'),(-1,x'ff'),(0,NULL),(1,x'01'),(2,x'02')")
        try box.database.execute("CREATE VIRTUAL TABLE ft41 USING fts5(collectionId,itemId,contents,tags); INSERT INTO ft41 VALUES('c','dup','text',''),('c','dup',NULL,''),('c','other','привет','tag')")
        var captured: [(String, Data, Data?)] = []
        box.nexusHistoryMutationObserver = { captured.append(($0, $1, $2)) }
        var failed = false
        box.nexusHistoryMutationFailure = { failed = true }
        // Disabled observer never enumerates or copies rows.
        box.probeRows(binaryTable)
        try sqliteExpect(captured.isEmpty, "disabled observer remains inert")
        box.nexusHistoryCaptureActive = true
        box.probeRows(binaryTable, range: (binary(1), binary(2)))
        try sqliteExpect(captured.map { $0.1 } == [Data([1]), Data([2])], "inclusive binary endpoints")
        try sqliteExpect(captured[1].2 == Data(), "native empty value differs from absent row")
        captured.removeAll()
        box.probeRows(binaryTable, range: (binary(2), binary(2)))
        try sqliteExpect(captured.count == 1 && captured[0].1 == Data([2]), "single-key inclusive range")
        captured.removeAll()
        // removeRange normalizes binary bounds before invoking this helper.
        let reversed = [binary(3), binary(1)].sorted { $0.bytes.lexicographicallyPrecedes($1.bytes) }
        box.probeRows(binaryTable, range: (reversed[0], reversed[1]))
        try sqliteExpect(captured.map { $0.1 } == [Data([1]), Data([2]), Data([3])], "reversed binary range captures all boundaries")
        captured.removeAll()
        box.probeRows(integerTable, range: (key(-2), key(1)))
        try sqliteExpect(captured.map { $0.1 } == [-2, -1, 0, 1].map { key(Int64($0)).bytes }, "integer SQL ordering and signed BE64 codec")
        captured.removeAll()
        box.probeRows(integerTable, range: (key(-1), key(-1)))
        try sqliteExpect(captured.count == 1 && captured[0].1 == key(-1).bytes, "integer single-key boundary")
        captured.removeAll()
        box.probeRows(integerTable)
        try sqliteExpect(captured.count == 6, "bulk removal enumerates full integer source")
        var fts: [(Data, Data)] = []
        try box.probeFTS("dup") { fts.append(($0, $1)) }
        try sqliteExpect(fts.count == 2 && fts[0].0 != fts[1].0, "duplicate FTS itemIDs preserve rowid identity")
        try sqliteExpect(fts[0].1 == Data("1:c3:dup4:text0:".utf8) && fts[1].1 == Data("1:c3:dup-1:0:".utf8), "FTS raw NULL/empty framing")
        try sqliteExpect(try box.nexusHistoryRead("ft41", key: fts[1].0) == fts[1].1, "FTS after-read agrees with scan")
        try sqliteExpect(try box.nexusHistoryRead("t2", key: key(-2).bytes) == Data([254]), "signed integer after-read")
        try sqliteExpect(try box.nexusHistoryRead("t7", key: Data([99])) == nil, "deletion after-read is nil")
        try sqliteExpect(!failed, "no observer failure")
        print("PASS: 8 NXH1 actual SQLite helper groups; inclusive/equal/reversed bounds, signed keys, bulk rows, FTS duplicates/nulls")
    }
}
