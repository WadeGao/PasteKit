//
//  HistoryStore.swift
//  PasteKit
//
//  SQLite 持久化。所有语句都预编译并复用，单条写入在微秒级。
//

import Foundation
import CryptoKit

final class HistoryStore {

    let database: SQLiteDatabase
    let blobStore: BlobStore
    let directory: URL

    private let lock = NSRecursiveLock()

    private var insertStatement: SQLiteStatement?
    private var touchStatement: SQLiteStatement?
    private var fingerprintStatement: SQLiteStatement?

    init(directory: URL) throws {
        self.directory = directory
        let fm = FileManager.default
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        self.blobStore = BlobStore(root: directory)
        self.database = try SQLiteDatabase(path: directory.appendingPathComponent("history.sqlite").path)
        try Self.migrate(database)
    }

    deinit {
        // 先释放缓存的预编译语句，否则 database 关闭时 sqlite3_close 会报
        // "unable to close due to unfinalized statements"
        insertStatement = nil
        touchStatement = nil
        fingerprintStatement = nil
    }

    private static func migrate(_ db: SQLiteDatabase) throws {
        try db.execute("""
        CREATE TABLE IF NOT EXISTS items (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            kind INTEGER NOT NULL,
            body TEXT NOT NULL DEFAULT '',
            raw_body TEXT,
            image_file TEXT,
            thumb_file TEXT,
            source_app TEXT,
            source_bundle TEXT,
            created_at REAL NOT NULL,
            updated_at REAL NOT NULL,
            pinned INTEGER NOT NULL DEFAULT 0,
            use_count INTEGER NOT NULL DEFAULT 0,
            byte_size INTEGER NOT NULL DEFAULT 0,
            sanitized INTEGER NOT NULL DEFAULT 0,
            fingerprint TEXT NOT NULL
        );
        """)
        try db.execute("CREATE UNIQUE INDEX IF NOT EXISTS idx_items_fingerprint ON items(fingerprint);")
        try db.execute("CREATE INDEX IF NOT EXISTS idx_items_updated ON items(updated_at DESC);")
        try db.execute("CREATE INDEX IF NOT EXISTS idx_items_pinned ON items(pinned DESC, updated_at DESC);")
    }

    // MARK: - 写入

    @discardableResult
    func insert(_ payload: CapturedPayload) -> ClipboardItem? {
        lock.lock(); defer { lock.unlock() }

        var imageFile: String?
        var thumbFile: String?
        var byteSize = payload.body.utf8.count

        if let data = payload.imagePNG {
            guard let stored = blobStore.storeImage(data: data, fingerprint: payload.fingerprint) else { return nil }
            imageFile = stored.file
            thumbFile = stored.thumb
            byteSize = stored.byteSize
        }

        let now = Date()
        if let existing = item(matchingFingerprint: payload.fingerprint) {
            try? touch(id: existing.id, date: now)
            return existing
        }

        do {
            let stmt = try preparedInsert()
            stmt.reset()
            stmt.bind(1, payload.kind.rawValue)
            stmt.bind(2, payload.body)
            if let raw = payload.rawBody { stmt.bind(3, raw) } else { stmt.bindNull(3) }
            if let imageFile { stmt.bind(4, imageFile) } else { stmt.bindNull(4) }
            if let thumbFile { stmt.bind(5, thumbFile) } else { stmt.bindNull(5) }
            if let app = payload.sourceApp { stmt.bind(6, app) } else { stmt.bindNull(6) }
            if let bundle = payload.sourceBundle { stmt.bind(7, bundle) } else { stmt.bindNull(7) }
            stmt.bind(8, now.timeIntervalSince1970)
            stmt.bind(9, now.timeIntervalSince1970)
            stmt.bind(10, Int64(0))
            stmt.bind(11, Int64(0))
            stmt.bind(12, byteSize)
            stmt.bind(13, payload.isSanitized ? 1 : 0)
            stmt.bind(14, payload.fingerprint)
            try stmt.step()

            return ClipboardItem(
                id: database.lastInsertRowID(),
                kind: payload.kind,
                body: payload.body,
                rawBody: payload.rawBody,
                imageFile: imageFile,
                thumbFile: thumbFile,
                sourceApp: payload.sourceApp,
                sourceBundle: payload.sourceBundle,
                createdAt: now,
                updatedAt: now,
                isPinned: false,
                useCount: 0,
                byteSize: byteSize,
                isSanitized: payload.isSanitized,
                fingerprint: payload.fingerprint
            )
        } catch {
            NSLog("PasteKit 写入失败: \(error)")
            return nil
        }
    }

    private func preparedInsert() throws -> SQLiteStatement {
        if let insertStatement { return insertStatement }
        let stmt = try database.prepare("""
        INSERT INTO items (kind, body, raw_body, image_file, thumb_file, source_app, source_bundle, created_at, updated_at, pinned, use_count, byte_size, sanitized, fingerprint)
        VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?);
        """)
        insertStatement = stmt
        return stmt
    }

    private func touch(id: Int64, date: Date) throws {
        if touchStatement == nil {
            touchStatement = try database.prepare("UPDATE items SET updated_at = ?, use_count = use_count + 1 WHERE id = ?;")
        }
        guard let stmt = touchStatement else { return }
        stmt.reset()
        stmt.bind(1, date.timeIntervalSince1970)
        stmt.bind(2, id)
        try stmt.step()
    }

    private func item(matchingFingerprint fingerprint: String) -> ClipboardItem? {
        do {
            if fingerprintStatement == nil {
                fingerprintStatement = try database.prepare("SELECT \(Self.columns) FROM items WHERE fingerprint = ? LIMIT 1;")
            }
            guard let stmt = fingerprintStatement else { return nil }
            stmt.reset()
            stmt.bind(1, fingerprint)
            if try stmt.step() { return Self.decode(stmt) }
        } catch {
            NSLog("PasteKit 查询失败: \(error)")
        }
        return nil
    }

    // MARK: - 读取

    /// 列表只取正文前 8KB：600 条历史常驻内存也只有几 MB。
    /// 真正粘贴时再用 fullBody(id:) 把完整内容读回来。
    private static let previewLength = 8192

    private static var columns: String {
        "id, kind, substr(body, 1, \(previewLength)) AS body, raw_body, image_file, thumb_file, source_app, source_bundle, created_at, updated_at, pinned, use_count, byte_size, sanitized, fingerprint"
    }

    /// 完整正文（列表里拿到的是预览片段）
    func fullBody(id: Int64) -> String? {
        lock.lock(); defer { lock.unlock() }
        do {
            let stmt = try database.prepare("SELECT body FROM items WHERE id = ? LIMIT 1;")
            stmt.bind(1, id)
            if try stmt.step() { return stmt.text(0) }
        } catch {
            NSLog("PasteKit 读取正文失败: \(error)")
        }
        return nil
    }

    /// 是否被截断成了预览
    func isTruncated(_ item: ClipboardItem) -> Bool {
        item.byteSize > Self.previewLength && (item.kind == .text || item.kind == .link)
    }

    func recent(limit: Int = 200) -> [ClipboardItem] {
        lock.lock(); defer { lock.unlock() }
        var result: [ClipboardItem] = []
        do {
            let stmt = try database.prepare("SELECT \(Self.columns) FROM items ORDER BY pinned DESC, updated_at DESC LIMIT ?;")
            stmt.bind(1, limit)
            while try stmt.step() { result.append(Self.decode(stmt)) }
        } catch {
            NSLog("PasteKit 读取失败: \(error)")
        }
        return result
    }

    func search(_ query: String, kind: ClipboardKind?, limit: Int = 200) -> [ClipboardItem] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty || kind != nil else { return recent(limit: limit) }
        lock.lock(); defer { lock.unlock() }
        var result: [ClipboardItem] = []
        do {
            var sql = "SELECT \(Self.columns) FROM items WHERE 1 = 1"
            if !trimmed.isEmpty { sql += " AND instr(lower(body), lower(?)) > 0" }
            if kind != nil { sql += " AND kind = ?" }
            sql += " ORDER BY pinned DESC, updated_at DESC LIMIT ?;"
            let stmt = try database.prepare(sql)
            var index: Int32 = 1
            if !trimmed.isEmpty {
                stmt.bind(index, trimmed)
                index += 1
            }
            if let kind {
                stmt.bind(index, kind.rawValue)
                index += 1
            }
            stmt.bind(index, limit)
            while try stmt.step() { result.append(Self.decode(stmt)) }
        } catch {
            NSLog("PasteKit 搜索失败: \(error)")
        }
        return result
    }

    func item(id: Int64) -> ClipboardItem? {
        lock.lock(); defer { lock.unlock() }
        do {
            let stmt = try database.prepare("SELECT \(Self.columns) FROM items WHERE id = ? LIMIT 1;")
            stmt.bind(1, id)
            if try stmt.step() { return Self.decode(stmt) }
        } catch {
            NSLog("PasteKit 读取单条失败: \(error)")
        }
        return nil
    }

    func count() -> Int {
        count(kind: nil)
    }

    func count(kind: ClipboardKind?) -> Int {
        lock.lock(); defer { lock.unlock() }
        do {
            if let kind {
                let stmt = try database.prepare("SELECT COUNT(*) FROM items WHERE kind = ?;")
                stmt.bind(1, kind.rawValue)
                if try stmt.step() { return stmt.int(0) }
            } else {
                let stmt = try database.prepare("SELECT COUNT(*) FROM items;")
                if try stmt.step() { return stmt.int(0) }
            }
        } catch { }
        return 0
    }

    // MARK: - 修改

    func touch(id: Int64) {
        lock.lock(); defer { lock.unlock() }
        try? touch(id: id, date: Date())
    }

    func setPinned(_ id: Int64, pinned: Bool) {
        lock.lock(); defer { lock.unlock() }
        do {
            let stmt = try database.prepare("UPDATE items SET pinned = ? WHERE id = ?;")
            stmt.bind(1, pinned ? 1 : 0)
            stmt.bind(2, id)
            try stmt.step()
        } catch {
            NSLog("PasteKit 置顶失败: \(error)")
        }
    }

    func delete(id: Int64) {
        lock.lock(); defer { lock.unlock() }
        if let item = item(id: id) { blobStore.removeBlobs(for: item) }
        do {
            let stmt = try database.prepare("DELETE FROM items WHERE id = ?;")
            stmt.bind(1, id)
            try stmt.step()
        } catch {
            NSLog("PasteKit 删除失败: \(error)")
        }
    }

    func deleteAll(keepPinned: Bool) {
        lock.lock(); defer { lock.unlock() }
        do {
            if keepPinned {
                try database.execute("DELETE FROM items WHERE pinned = 0;")
            } else {
                try database.execute("DELETE FROM items;")
                blobStore.removeAllBlobs()
            }
            try database.execute("VACUUM;")
        } catch {
            NSLog("PasteKit 清空失败: \(error)")
        }
    }

    /// 按条数与天数裁剪。置顶项永不裁剪。
    func prune(limit: Int, retentionDays: Int) {
        lock.lock(); defer { lock.unlock() }
        do {
            if limit > 0 {
                try database.execute("""
                DELETE FROM items WHERE pinned = 0 AND id NOT IN (
                    SELECT id FROM items WHERE pinned = 0 ORDER BY updated_at DESC LIMIT \(limit)
                );
                """)
            }
            if retentionDays > 0 {
                let cutoff = Date().addingTimeInterval(-Double(retentionDays) * 86_400).timeIntervalSince1970
                let stmt = try database.prepare("DELETE FROM items WHERE pinned = 0 AND updated_at < ?;")
                stmt.bind(1, cutoff)
                try stmt.step()
            }
        } catch {
            NSLog("PasteKit 裁剪失败: \(error)")
        }
    }

    /// 清理没有被数据库引用的图片文件
    func collectGarbage() {
        lock.lock(); defer { lock.unlock() }
        var referenced = Set<String>()
        do {
            let stmt = try database.prepare("SELECT image_file, thumb_file FROM items;")
            while try stmt.step() {
                if let file = stmt.text(0) { referenced.insert(file) }
                if let thumb = stmt.text(1) { referenced.insert(thumb) }
            }
        } catch { return }
        blobStore.collectGarbage(referenced: referenced)
    }

    // MARK: - 解码

    private static func decode(_ stmt: SQLiteStatement) -> ClipboardItem {
        ClipboardItem(
            id: stmt.int64(0),
            kind: ClipboardKind(rawValue: stmt.int(1)) ?? .text,
            body: stmt.text(2) ?? "",
            rawBody: stmt.text(3),
            imageFile: stmt.text(4),
            thumbFile: stmt.text(5),
            sourceApp: stmt.text(6),
            sourceBundle: stmt.text(7),
            createdAt: Date(timeIntervalSince1970: stmt.double(8)),
            updatedAt: Date(timeIntervalSince1970: stmt.double(9)),
            isPinned: stmt.bool(10),
            useCount: stmt.int(11),
            byteSize: stmt.int(12),
            isSanitized: stmt.bool(13),
            fingerprint: stmt.text(14) ?? ""
        )
    }
}

// MARK: - 指纹

enum Fingerprint {
    static func make(kind: ClipboardKind, body: String, imageData: Data?) -> String {
        var hasher = SHA256()
        hasher.update(data: Data([UInt8(kind.rawValue)]))
        if let imageData {
            hasher.update(data: imageData)
        } else {
            hasher.update(data: Data(body.utf8))
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}
