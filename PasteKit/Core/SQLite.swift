//
//  SQLite.swift
//  PasteKit
//
//  一层很薄的 sqlite3 封装。不引第三方库，编译期链接系统 libsqlite3。
//

import Foundation
import SQLite3

private let sqliteTransient = unsafeBitCast(OpaquePointer(bitPattern: -1), to: sqlite3_destructor_type.self)

enum SQLiteError: Error, CustomStringConvertible {
    case open(String)
    case prepare(String, sql: String)
    case step(String, sql: String)
    case bind(String)

    var description: String {
        switch self {
        case .open(let m): "SQLite 打开失败：\(m)"
        case .prepare(let m, let sql): "SQLite 预编译失败：\(m) —— \(sql)"
        case .step(let m, let sql): "SQLite 执行失败：\(m) —— \(sql)"
        case .bind(let m): "SQLite 参数绑定失败：\(m)"
        }
    }
}

final class SQLiteDatabase {

    private var handle: OpaquePointer?
    /// 全库唯一一把递归锁：HistoryStore 与 SQLiteDatabase 共用它，
    /// SQLite 连接用 NOMUTEX 打开，不再叠加内部互斥锁。
    let lock = NSRecursiveLock()

    /// 打开数据库。路径不可用时回退到内存库，保证调用方不需要处理崩溃或可选值。
    init(path: String) {
        let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_NOMUTEX
        if let db = Self.open(path: path, flags: flags) {
            handle = db
            configure(db)
        } else if let memory = Self.open(path: ":memory:", flags: flags) {
            handle = memory
            NSLog("PasteKit 数据库打开失败，回退到内存数据库: \(path)")
            configure(memory)
        } else {
            NSLog("PasteKit 无法打开数据库（含内存回退）: \(path)")
        }
    }

    private static func open(path: String, flags: Int32) -> OpaquePointer? {
        var db: OpaquePointer?
        let status = sqlite3_open_v2(path, &db, flags, nil)
        guard status == SQLITE_OK, let db else {
            if let db { sqlite3_close(db) }
            NSLog("PasteKit 打开数据库失败 \(path): code \(status)")
            return nil
        }
        return db
    }

    private func configure(_ db: OpaquePointer) {
        sqlite3_busy_timeout(db, 2000)
        do {
            try execute("PRAGMA journal_mode = WAL;")
            try execute("PRAGMA synchronous = NORMAL;")
            try execute("PRAGMA temp_store = MEMORY;")
            try execute("PRAGMA cache_size = -2000;")
        } catch {
            DebugLog.write("sqlite: 初始化 PRAGMA 失败: \(error)")
        }
    }

    deinit {
        if let handle { sqlite3_close(handle) }
    }

    func execute(_ sql: String) throws {
        lock.lock(); defer { lock.unlock() }
        guard let handle else { throw SQLiteError.open("数据库已关闭") }
        var errorPointer: UnsafeMutablePointer<CChar>?
        if sqlite3_exec(handle, sql, nil, nil, &errorPointer) != SQLITE_OK {
            let message = errorPointer.map { String(cString: $0) } ?? "unknown"
            if let errorPointer { sqlite3_free(errorPointer) }
            throw SQLiteError.step(message, sql: sql)
        }
    }

    func prepare(_ sql: String) throws -> SQLiteStatement {
        lock.lock(); defer { lock.unlock() }
        guard let handle else { throw SQLiteError.open("数据库已关闭") }
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(handle, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            throw SQLiteError.prepare(String(cString: sqlite3_errmsg(handle)), sql: sql)
        }
        return SQLiteStatement(stmt: stmt, database: self)
    }

    func lastInsertRowID() -> Int64 {
        lock.lock(); defer { lock.unlock() }
        guard let handle else { return 0 }
        return sqlite3_last_insert_rowid(handle)
    }

    var changes: Int32 {
        lock.lock(); defer { lock.unlock() }
        guard let handle else { return 0 }
        return sqlite3_changes(handle)
    }

    /// 把 WAL 里的内容合并回主库并截断它。
    /// 不主动截断的话 `-wal` 会随着删除操作只增不减，磁盘占用看着像「清空了还占地方」。
    /// 有别的连接正在用这个库时 SQLite 会拒绝截断，这里记一笔，不当作错误。
    func checkpoint() {
        lock.lock(); defer { lock.unlock() }
        guard let handle else { return }
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(handle, "PRAGMA wal_checkpoint(TRUNCATE);", -1, &stmt, nil) == SQLITE_OK,
              let stmt else { return }
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_step(stmt) == SQLITE_ROW else { return }
        if sqlite3_column_int(stmt, 0) != 0 {
            DebugLog.write("checkpoint: 数据库正被其它连接占用，跳过截断")
        }
    }

    func transaction(_ body: () throws -> Void) throws {
        lock.lock(); defer { lock.unlock() }
        try execute("BEGIN IMMEDIATE;")
        do {
            try body()
            try execute("COMMIT;")
        } catch {
            do {
                try execute("ROLLBACK;")
            } catch let rollbackError {
                // 回滚失败时原始错误更重要，保留它继续抛
                DebugLog.write("sqlite: 回滚失败: \(rollbackError)")
            }
            throw error
        }
    }

    fileprivate func errorMessage() -> String {
        guard let handle else { return "closed" }
        return String(cString: sqlite3_errmsg(handle))
    }
}

final class SQLiteStatement {

    private let stmt: OpaquePointer
    private unowned let database: SQLiteDatabase

    fileprivate init(stmt: OpaquePointer, database: SQLiteDatabase) {
        self.stmt = stmt
        self.database = database
    }

    deinit {
        sqlite3_finalize(stmt)
    }

    func bind(_ index: Int32, _ value: String?) {
        if let value {
            sqlite3_bind_text(stmt, index, value, -1, sqliteTransient)
        } else {
            sqlite3_bind_null(stmt, index)
        }
    }

    func bind(_ index: Int32, _ value: Int64) {
        sqlite3_bind_int64(stmt, index, value)
    }

    func bind(_ index: Int32, _ value: Int) {
        sqlite3_bind_int64(stmt, index, Int64(value))
    }

    func bind(_ index: Int32, _ value: Double) {
        sqlite3_bind_double(stmt, index, value)
    }

    /// 推进一行；还有数据返回 true，执行完毕返回 false。
    @discardableResult
    func step() throws -> Bool {
        let status = sqlite3_step(stmt)
        switch status {
        case SQLITE_ROW: return true
        case SQLITE_DONE: return false
        default:
            throw SQLiteError.step(database.errorMessage(), sql: "step")
        }
    }

    func reset() {
        sqlite3_reset(stmt)
        sqlite3_clear_bindings(stmt)
    }

    func text(_ index: Int32) -> String? {
        guard let pointer = sqlite3_column_text(stmt, index) else { return nil }
        return String(cString: pointer)
    }

    func int64(_ index: Int32) -> Int64 {
        sqlite3_column_int64(stmt, index)
    }

    func int(_ index: Int32) -> Int {
        Int(sqlite3_column_int64(stmt, index))
    }

    func double(_ index: Int32) -> Double {
        sqlite3_column_double(stmt, index)
    }

    func bool(_ index: Int32) -> Bool {
        sqlite3_column_int64(stmt, index) != 0
    }
}
