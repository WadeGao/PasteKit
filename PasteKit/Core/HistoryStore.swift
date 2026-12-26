//
//  HistoryStore.swift
//  PasteKit
//
//  SQLite 持久化。所有语句都预编译并复用，单条写入在微秒级。
//

import Foundation
import CryptoKit
import CoreGraphics
import ImageIO

/// 所有可变状态都由 `lock` 保护，可以在后台队列访问。
final class HistoryStore: @unchecked Sendable {

    let database: SQLiteDatabase
    let blobStore: BlobStore
    let directory: URL

    /// 与 SQLiteDatabase 共用同一把递归锁（历史原因两处都加锁，现在只保留这一把）
    var lock: NSRecursiveLock { database.lock }

    /// 预编译语句缓存。所有访问都在持有 `lock` 时进行，复用同一条语句。
    private var statementCache: [String: SQLiteStatement] = [:]

    /// 正在写盘、尚未入库的 blob 文件名及引用计数。GC 扫描时把它们也算作已引用。
    private var pendingBlobNames: [String: Int] = [:]
    /// 每次删除 blob 时递增；写盘期间发现它变了就重写一次，避免刚写的文件被删掉。
    private var blobEpoch: UInt64 = 0

    init(directory: URL) {
        self.directory = directory
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        } catch {
            DebugLog.write("store: 创建数据目录失败 \(directory.path): \(error)")
        }
        self.blobStore = BlobStore(root: directory)
        self.database = SQLiteDatabase(path: directory.appendingPathComponent("history.sqlite").path)
        do {
            try Self.migrate(database)
        } catch {
            NSLog("PasteKit 初始化数据库失败: \(error)")
        }
    }

    deinit {
        // 先释放缓存的预编译语句，否则 database 关闭时 sqlite3_close 会报
        // "unable to close due to unfinalized statements"
        statementCache.removeAll()
    }

    /// 取出（或预编译并缓存）固定 SQL 的语句。调用方必须持有 `lock`，使用前先 `reset()`。
    func statement(_ sql: String) throws -> SQLiteStatement {
        if let cached = statementCache[sql] { return cached }
        let stmt = try database.prepare(sql)
        statementCache[sql] = stmt
        return stmt
    }

    // MARK: - 建表与迁移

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

        // v2：OCR 文字索引 + 富文本原始数据
        try addColumnIfNeeded(db, table: "items", column: "ocr_text", definition: "TEXT")
        try addColumnIfNeeded(db, table: "items", column: "rich_file", definition: "TEXT")
        try addColumnIfNeeded(db, table: "items", column: "rich_type", definition: "TEXT")

        // 常用片段独立成表，不受历史条数上限裁剪
        try db.execute("""
        CREATE TABLE IF NOT EXISTS snippets (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            title TEXT NOT NULL DEFAULT '',
            body TEXT NOT NULL DEFAULT '',
            group_name TEXT NOT NULL DEFAULT '',
            use_count INTEGER NOT NULL DEFAULT 0,
            created_at REAL NOT NULL,
            updated_at REAL NOT NULL
        );
        """)
        try db.execute("CREATE INDEX IF NOT EXISTS idx_snippets_group ON snippets(group_name, updated_at DESC);")

        // v3：片段多标签（JSON 数组字符串）
        try addColumnIfNeeded(db, table: "snippets", column: "tags", definition: "TEXT")
    }

    /// SQLite 没有 `ADD COLUMN IF NOT EXISTS`，只能先查 PRAGMA。
    private static func addColumnIfNeeded(
        _ db: SQLiteDatabase,
        table: String,
        column: String,
        definition: String
    ) throws {
        let stmt = try db.prepare("PRAGMA table_info(\(table));")
        var exists = false
        while try stmt.step() {
            // 第 1 列是列名
            if stmt.text(1) == column { exists = true; break }
        }
        guard !exists else { return }
        try db.execute("ALTER TABLE \(table) ADD COLUMN \(column) \(definition);")
    }

    // MARK: - 写入

    @discardableResult
    func insert(_ payload: CapturedPayload) -> ClipboardItem? {
        var payload = payload
        if payload.fingerprint.isEmpty, let data = payload.imagePNG {
            payload.fingerprint = Fingerprint.make(kind: .image, body: "", imageData: data)
        }
        return insertResolved(payload, imageSource: nil)
    }

    /// 图片专用入口（在后台队列调用）：一次打开 CGImageSource，算指纹、查重、落盘共用。
    @discardableResult
    func insertImage(_ payload: CapturedPayload) -> ClipboardItem? {
        guard let data = payload.imagePNG,
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              CGImageSourceGetCount(source) > 0 else { return nil }
        var payload = payload
        payload.fingerprint = Fingerprint.make(kind: .image, body: "", imageSource: source, fallbackData: data)
        return insertResolved(payload, imageSource: source)
    }

    private func insertResolved(_ payload: CapturedPayload, imageSource: CGImageSource?) -> ClipboardItem? {
        let now = Date()
        let richKind = payload.richData != nil ? payload.richType : nil
        let hasBlobs = payload.imagePNG != nil || richKind != nil

        if !hasBlobs {
            lock.lock(); defer { lock.unlock() }
            if let existing = duplicateResult(for: payload, now: now) { return existing }
            return insertRowLocked(payload, blobs: StoredBlobs(), byteSize: payload.body.utf8.count, now: now)
        }

        let names = blobStore.blobNames(fingerprint: payload.fingerprint, richKind: richKind)
        // 大图解码与写盘不持数据库锁，避免阻塞主线程的列表读取
        for _ in 0..<3 {
            lock.lock()
            if let existing = duplicateResult(for: payload, now: now) {
                lock.unlock()
                return existing
            }
            let epoch = blobEpoch
            reserveBlobNames(names)
            lock.unlock()

            var stored: BlobStore.StoredImage?
            if let data = payload.imagePNG {
                if let imageSource {
                    stored = blobStore.storeImage(source: imageSource, originalData: data, fingerprint: payload.fingerprint)
                } else {
                    stored = blobStore.storeImage(data: data, fingerprint: payload.fingerprint)
                }
                guard stored != nil else {
                    lock.lock()
                    releaseBlobNames(names)
                    lock.unlock()
                    return nil
                }
            }
            var richFile: String?
            if let richData = payload.richData, let richKind {
                richFile = blobStore.storeRichText(data: richData, fingerprint: payload.fingerprint, kind: richKind)
            }

            lock.lock()
            releaseBlobNames(names)
            if blobEpoch != epoch {
                // 写盘期间有删除操作（清空 / 裁剪 / 单条删除），重写一次以免文件被清掉
                lock.unlock()
                continue
            }
            if let existing = duplicateResult(for: payload, now: now) {
                lock.unlock()
                return existing
            }
            let blobs = StoredBlobs(imageFile: stored?.file, thumbFile: stored?.thumb, richFile: richFile)
            let byteSize = stored?.byteSize ?? payload.body.utf8.count
            let item = insertRowLocked(payload, blobs: blobs, byteSize: byteSize, now: now)
            lock.unlock()
            return item
        }
        return nil
    }

    /// 写盘前登记待写文件名；引用计数支持同一指纹的并发写入。调用方必须已持有 `lock`。
    private func reserveBlobNames(_ names: Set<String>) {
        for name in names {
            pendingBlobNames[name, default: 0] += 1
        }
    }

    private func releaseBlobNames(_ names: Set<String>) {
        for name in names {
            guard let count = pendingBlobNames[name] else { continue }
            if count <= 1 {
                pendingBlobNames.removeValue(forKey: name)
            } else {
                pendingBlobNames[name] = count - 1
            }
        }
    }

    /// 查重并在命中时顶置。调用方必须已持有 `lock`。
    private func duplicateResult(for payload: CapturedPayload, now: Date) -> ClipboardItem? {
        guard let existing = item(matchingFingerprint: payload.fingerprint) else { return nil }
        do {
            try bumpDuplicate(id: existing.id, date: now, sourceApp: payload.sourceApp, sourceBundle: payload.sourceBundle)
        } catch {
            NSLog("PasteKit 更新重复条目失败: \(error)")
        }
        var updated = existing
        updated.updatedAt = now
        updated.useCount += 1
        if let sourceApp = payload.sourceApp { updated.sourceApp = sourceApp }
        if let sourceBundle = payload.sourceBundle { updated.sourceBundle = sourceBundle }
        return updated
    }

    private struct StoredBlobs {
        var imageFile: String? = nil
        var thumbFile: String? = nil
        var richFile: String? = nil
    }

    /// 插入新行。调用方必须已持有 `lock`。
    private func insertRowLocked(
        _ payload: CapturedPayload,
        blobs: StoredBlobs,
        byteSize: Int,
        now: Date
    ) -> ClipboardItem? {
        do {
            let stmt = try preparedInsert()
            bindInsert(stmt, payload: payload, blobs: blobs, byteSize: byteSize, now: now)
            try stmt.step()
            return makeItem(payload: payload, blobs: blobs, byteSize: byteSize, now: now)
        } catch {
            NSLog("PasteKit 写入失败: \(error)")
            return nil
        }
    }

    private func bindInsert(
        _ stmt: SQLiteStatement,
        payload: CapturedPayload,
        blobs: StoredBlobs,
        byteSize: Int,
        now: Date
    ) {
        stmt.reset()
        stmt.bind(1, payload.kind.rawValue)
        stmt.bind(2, payload.body)
        stmt.bind(3, payload.rawBody)
        stmt.bind(4, blobs.imageFile)
        stmt.bind(5, blobs.thumbFile)
        stmt.bind(6, payload.sourceApp)
        stmt.bind(7, payload.sourceBundle)
        stmt.bind(8, now.timeIntervalSince1970)
        stmt.bind(9, now.timeIntervalSince1970)
        stmt.bind(10, Int64(0))
        stmt.bind(11, Int64(0))
        stmt.bind(12, byteSize)
        stmt.bind(13, payload.isSanitized ? 1 : 0)
        stmt.bind(14, payload.fingerprint)
        stmt.bind(15, blobs.richFile)
        stmt.bind(16, payload.richType?.rawValue)
    }

    private func makeItem(
        payload: CapturedPayload,
        blobs: StoredBlobs,
        byteSize: Int,
        now: Date
    ) -> ClipboardItem {
        ClipboardItem(
            id: database.lastInsertRowID(),
            kind: payload.kind,
            body: payload.body,
            rawBody: payload.rawBody,
            imageFile: blobs.imageFile,
            thumbFile: blobs.thumbFile,
            sourceApp: payload.sourceApp,
            sourceBundle: payload.sourceBundle,
            createdAt: now,
            updatedAt: now,
            isPinned: false,
            useCount: 0,
            byteSize: byteSize,
            isSanitized: payload.isSanitized,
            fingerprint: payload.fingerprint,
            ocrText: nil,
            richFile: blobs.richFile,
            richType: payload.richType
        )
    }

    private func preparedInsert() throws -> SQLiteStatement {
        try statement("""
        INSERT INTO items (kind, body, raw_body, image_file, thumb_file, source_app, source_bundle, created_at, updated_at, pinned, use_count, byte_size, sanitized, fingerprint, rich_file, rich_type)
        VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?);
        """)
    }

    private func touch(id: Int64, date: Date) throws {
        let stmt = try statement("UPDATE items SET updated_at = ?, use_count = use_count + 1 WHERE id = ?;")
        stmt.reset()
        stmt.bind(1, date.timeIntervalSince1970)
        stmt.bind(2, id)
        try stmt.step()
    }

    /// 重复复制：顶到最前面并刷新来源应用（内容相同就不新增行）
    private func bumpDuplicate(id: Int64, date: Date, sourceApp: String?, sourceBundle: String?) throws {
        let stmt = try statement("""
        UPDATE items SET updated_at = ?, use_count = use_count + 1,
            source_app = coalesce(?, source_app),
            source_bundle = coalesce(?, source_bundle)
        WHERE id = ?;
        """)
        stmt.reset()
        stmt.bind(1, date.timeIntervalSince1970)
        stmt.bind(2, sourceApp)
        stmt.bind(3, sourceBundle)
        stmt.bind(4, id)
        try stmt.step()
    }

    private func item(matchingFingerprint fingerprint: String) -> ClipboardItem? {
        do {
            let stmt = try statement("SELECT \(Self.columns) FROM items WHERE fingerprint = ? LIMIT 1;")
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

    private static let columns = "id, kind, substr(body, 1, \(previewLength)) AS body, raw_body, image_file, thumb_file, source_app, source_bundle, created_at, updated_at, pinned, use_count, byte_size, sanitized, fingerprint, ocr_text, rich_file, rich_type"

    /// 完整正文（列表里拿到的是预览片段）
    func fullBody(id: Int64) -> String? {
        lock.lock(); defer { lock.unlock() }
        do {
            let stmt = try statement("SELECT body FROM items WHERE id = ? LIMIT 1;")
            stmt.reset()
            stmt.bind(1, id)
            if try stmt.step() { return stmt.text(0) }
        } catch {
            NSLog("PasteKit 读取正文失败: \(error)")
        }
        return nil
    }

    /// 是否被截断成了预览
    func isTruncated(_ item: ClipboardItem) -> Bool {
        item.byteSize > Self.previewLength && item.isTextLike
    }

    func recent(limit: Int = 200) -> [ClipboardItem] {
        lock.lock(); defer { lock.unlock() }
        var result: [ClipboardItem] = []
        do {
            let stmt = try statement("SELECT \(Self.columns) FROM items ORDER BY pinned DESC, updated_at DESC LIMIT ?;")
            stmt.reset()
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
            // 正文、来源应用、OCR 文字都参与匹配
            if !trimmed.isEmpty {
                sql += " AND (instr(lower(body), lower(?)) > 0"
                sql += " OR instr(lower(ifnull(source_app, '')), lower(?)) > 0"
                sql += " OR instr(lower(ifnull(ocr_text, '')), lower(?)) > 0)"
            }
            if kind != nil { sql += " AND kind = ?" }
            sql += " ORDER BY pinned DESC, updated_at DESC LIMIT ?;"
            let stmt = try statement(sql)
            stmt.reset()
            var index: Int32 = 1
            if !trimmed.isEmpty {
                for _ in 0..<3 {
                    stmt.bind(index, trimmed)
                    index += 1
                }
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
            let stmt = try statement("SELECT \(Self.columns) FROM items WHERE id = ? LIMIT 1;")
            stmt.reset()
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
            let sql = kind == nil ? "SELECT COUNT(*) FROM items;" : "SELECT COUNT(*) FROM items WHERE kind = ?;"
            let stmt = try statement(sql)
            stmt.reset()
            if let kind { stmt.bind(1, kind.rawValue) }
            if try stmt.step() { return stmt.int(0) }
        } catch { }
        return 0
    }

    // MARK: - OCR 索引

    /// 把识别出的文字写回条目，供之后搜索命中。
    func setOCRText(_ text: String?, for id: Int64) {
        lock.lock(); defer { lock.unlock() }
        do {
            let stmt = try statement("UPDATE items SET ocr_text = ? WHERE id = ?;")
            stmt.reset()
            stmt.bind(1, text?.isEmpty == false ? text : nil)
            stmt.bind(2, id)
            try stmt.step()
        } catch {
            NSLog("PasteKit 写入 OCR 失败: \(error)")
        }
    }

    /// 还没跑过 OCR 的图片条目（用于启动时补索引）
    func imagesMissingOCR(limit: Int = 12) -> [ClipboardItem] {
        lock.lock(); defer { lock.unlock() }
        var result: [ClipboardItem] = []
        do {
            let stmt = try statement("""
            SELECT \(Self.columns) FROM items
            WHERE kind = \(ClipboardKind.image.rawValue) AND ocr_text IS NULL
            ORDER BY updated_at DESC LIMIT ?;
            """)
            stmt.reset()
            stmt.bind(1, limit)
            while try stmt.step() { result.append(Self.decode(stmt)) }
        } catch {
            NSLog("PasteKit 查询待 OCR 条目失败: \(error)")
        }
        return result
    }

    // MARK: - 修改

    func touch(id: Int64) {
        lock.lock(); defer { lock.unlock() }
        do {
            try touch(id: id, date: Date())
        } catch {
            NSLog("PasteKit 更新使用次数失败: \(error)")
        }
    }

    func setPinned(_ id: Int64, pinned: Bool) {
        lock.lock(); defer { lock.unlock() }
        do {
            let stmt = try statement("UPDATE items SET pinned = ? WHERE id = ?;")
            stmt.reset()
            stmt.bind(1, pinned ? 1 : 0)
            stmt.bind(2, id)
            try stmt.step()
        } catch {
            NSLog("PasteKit 置顶失败: \(error)")
        }
    }

    func delete(id: Int64) {
        lock.lock(); defer { lock.unlock() }
        if let item = item(id: id) {
            if item.imageFile != nil || item.thumbFile != nil || item.richFile != nil {
                blobEpoch &+= 1
            }
            blobStore.removeBlobs(for: item)
        }
        do {
            let stmt = try statement("DELETE FROM items WHERE id = ?;")
            stmt.reset()
            stmt.bind(1, id)
            try stmt.step()
        } catch {
            NSLog("PasteKit 删除失败: \(error)")
        }
    }

    func deleteAll(keepPinned: Bool) {
        lock.lock(); defer { lock.unlock() }
        blobEpoch &+= 1
        do {
            if keepPinned {
                // 先记下要删的条目引用了哪些文件，删完行再清理磁盘
                let names = blobNames(sql: "SELECT image_file, thumb_file, rich_file FROM items WHERE pinned = 0;")
                try database.execute("DELETE FROM items WHERE pinned = 0;")
                blobStore.removeBlobs(named: names)
            } else {
                try database.execute("DELETE FROM items;")
                blobStore.removeAllBlobs()
            }
            try database.execute("VACUUM;")
            database.checkpoint()
        } catch {
            NSLog("PasteKit 清空失败: \(error)")
        }
    }

    /// 按条数与天数裁剪。置顶项永不裁剪。
    /// 删完行立刻把对应的图片 / 缩略图 / 富文本文件一并删掉，
    /// 否则这些文件要等到下次启动清理时才消失。
    func prune(limit: Int, retentionDays: Int) {
        lock.lock(); defer { lock.unlock() }
        var removed = Set<String>()
        do {
            if limit > 0 {
                let overflow = """
                pinned = 0 AND id NOT IN (
                    SELECT id FROM items WHERE pinned = 0 ORDER BY updated_at DESC LIMIT ?
                )
                """
                try deleteRows(matching: overflow, bind: { $0.bind(1, limit) }, removed: &removed)
            }
            if retentionDays > 0 {
                let cutoff = Date().addingTimeInterval(-Double(retentionDays) * 86_400).timeIntervalSince1970
                try deleteRows(matching: "pinned = 0 AND updated_at < ?", bind: { $0.bind(1, cutoff) }, removed: &removed)
            }
        } catch {
            NSLog("PasteKit 裁剪失败: \(error)")
        }
        if !removed.isEmpty {
            blobEpoch &+= 1
            blobStore.removeBlobs(named: removed)
            // 删过大块内容后顺手截断 WAL，别让 -wal 文件一直占着地方
            database.checkpoint()
        }
    }

    /// 先收集要删条目引用的文件，再删行。调用方必须已持有 `lock`。
    private func deleteRows(
        matching predicate: String,
        bind: (SQLiteStatement) -> Void,
        removed: inout Set<String>
    ) throws {
        removed.formUnion(blobNames(
            sql: "SELECT image_file, thumb_file, rich_file FROM items WHERE \(predicate);",
            bind: bind
        ))
        let stmt = try statement("DELETE FROM items WHERE \(predicate);")
        stmt.reset()
        bind(stmt)
        try stmt.step()
    }

    /// 满足条件的条目引用了哪些磁盘文件
    private func blobNames(sql: String, bind: (SQLiteStatement) -> Void = { _ in }) -> Set<String> {
        var names = Set<String>()
        do {
            let stmt = try statement(sql)
            stmt.reset()
            bind(stmt)
            try Self.collectBlobNames(from: stmt, into: &names)
        } catch {
            NSLog("PasteKit 查询待删文件失败: \(error)")
        }
        return names
    }

    /// 把结果行的前三个文件列收集进集合
    private static func collectBlobNames(from stmt: SQLiteStatement, into names: inout Set<String>) throws {
        while try stmt.step() {
            for column: Int32 in 0..<3 {
                if let name = stmt.text(column) { names.insert(name) }
            }
        }
    }

    /// 清理没有被数据库引用的图片文件
    func collectGarbage() {
        lock.lock(); defer { lock.unlock() }
        var referenced = Set<String>()
        do {
            let stmt = try statement("SELECT image_file, thumb_file, rich_file FROM items;")
            stmt.reset()
            try Self.collectBlobNames(from: stmt, into: &referenced)
        } catch { return }
        // 正在写盘、还没入库的文件不能被当成孤儿删掉
        referenced.formUnion(pendingBlobNames.keys)
        blobStore.collectGarbage(referenced: referenced)
    }

    /// 把 WAL 合并回主库并截断，让磁盘占用和实际数据量对得上
    func compact() {
        lock.lock(); defer { lock.unlock() }
        database.checkpoint()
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
            fingerprint: stmt.text(14) ?? "",
            ocrText: stmt.text(15),
            richFile: stmt.text(16),
            richType: stmt.text(17).flatMap(RichTextKind.init(rawValue:))
        )
    }
}

// MARK: - 指纹

enum Fingerprint {

    static func make(kind: ClipboardKind, body: String, imageData: Data?) -> String {
        guard let imageData else {
            return hash(kind: kind, payload: Data(body.utf8))
        }
        let source = CGImageSourceCreateWithData(imageData as CFData, nil)
        return make(kind: kind, body: body, imageSource: source, fallbackData: imageData)
    }

    /// 复用已经打开的 CGImageSource，避免为算指纹再解析一次图片容器。
    /// 解码失败时退回原始数据哈希，保证和按 Data 计算的结果一致。
    static func make(kind: ClipboardKind, body: String, imageSource: CGImageSource?, fallbackData: Data? = nil) -> String {
        if let imageSource, let pixels = normalizedPixels(from: imageSource) {
            // 图片按像素算指纹。同一张图经不同 App 复制时容器字节常常不一样
            // （PNG 重新编码、TIFF 带不同的元数据），按字节比就会变成两条记录。
            return hash(kind: kind, payload: pixels)
        }
        return hash(kind: kind, payload: fallbackData ?? Data(body.utf8))
    }

    private static func hash(kind: ClipboardKind, payload: Data) -> String {
        var hasher = SHA256()
        hasher.update(data: Data([UInt8(kind.rawValue)]))
        hasher.update(data: payload)
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    /// 缩到固定小图后取出 RGBA 字节：尺寸归一、抗锯齿也一致，
    /// 于是「同一张图」无论用什么格式复制过来都会得到同一串字节。
    private static func normalizedPixels(from source: CGImageSource, side: Int = 64) -> Data? {
        guard let image = ImageDownsampling.thumbnail(from: source, maxPixel: CGFloat(side)) else { return nil }

        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(
                data: buffer.baseAddress,
                width: side,
                height: side,
                bitsPerComponent: 8,
                bytesPerRow: side * 4,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return false }
            context.interpolationQuality = .high
            context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
            return true
        }
        return drawn ? Data(pixels) : nil
    }
}
