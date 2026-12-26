import Darwin
import Foundation
import SQLite3

private let pomoTransient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

private struct DatabaseFailure: LocalizedError {
    let code: Int32
    let detail: String

    var errorDescription: String? {
        switch code & 0xff {
        case SQLITE_NOTADB, SQLITE_CORRUPT, SQLITE_FORMAT:
            return "本机数据库损坏，原文件已保留。\(detail)"
        case SQLITE_BUSY, SQLITE_LOCKED:
            return "本机数据库正在使用中，请稍后重试。"
        case SQLITE_READONLY, SQLITE_PERM, SQLITE_AUTH:
            return "无法写入本机数据库，请检查文件权限后重试。"
        case SQLITE_FULL:
            return "磁盘空间不足，请释放空间后重试。"
        default:
            return "无法读取或写入本机数据库。\(detail)"
        }
    }
}

private func databaseError(_ db: OpaquePointer?, code: Int32) -> DatabaseFailure {
    DatabaseFailure(code: code, detail: String(cString: sqlite3_errmsg(db)))
}

private final class Statement {
    let db: OpaquePointer
    let ptr: OpaquePointer

    init(_ db: OpaquePointer, _ sql: String) throws {
        self.db = db
        var result: OpaquePointer?
        let rc = sqlite3_prepare_v2(db, sql, -1, &result, nil)
        guard rc == SQLITE_OK, let result else { throw databaseError(db, code: rc) }
        ptr = result
    }

    deinit { sqlite3_finalize(ptr) }

    private func check(_ rc: Int32) throws {
        guard rc == SQLITE_OK else { throw databaseError(db, code: rc) }
    }

    func bind(_ n: Int32, _ value: Int) throws {
        try check(sqlite3_bind_int64(ptr, n, Int64(value)))
    }

    func bind(_ n: Int32, _ value: Double) throws {
        try check(sqlite3_bind_double(ptr, n, value))
    }

    func bind(_ n: Int32, _ value: String) throws {
        try check(sqlite3_bind_text(ptr, n, value, -1, pomoTransient))
    }

    func bind(_ n: Int32, _ value: Data) throws {
        try value.withUnsafeBytes { bytes in
            try check(sqlite3_bind_blob64(ptr, n, bytes.baseAddress, UInt64(bytes.count), pomoTransient))
        }
    }

    @discardableResult func step() throws -> Bool {
        switch sqlite3_step(ptr) {
        case SQLITE_ROW: return true
        case SQLITE_DONE: return false
        case let rc: throw databaseError(db, code: rc)
        }
    }

    func int(_ i: Int32) -> Int { Int(sqlite3_column_int64(ptr, i)) }
    func string(_ i: Int32) -> String {
        guard let chars = sqlite3_column_text(ptr, i) else { return "" }
        return String(cString: chars)
    }
    func data(_ i: Int32) -> Data {
        guard let bytes = sqlite3_column_blob(ptr, i) else { return Data() }
        return Data(bytes: bytes, count: Int(sqlite3_column_bytes(ptr, i)))
    }
}

final class PomoStore {
    private let db: OpaquePointer
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    convenience init(url: URL) throws {
        if !FileManager.default.fileExists(atPath: url.path) { try Self.publishNewDatabase(at: url) }
        self.init(handle: try Self.open(url, create: false))
        let version = try Statement(db, "PRAGMA user_version")
        guard try version.step(), version.int(0) == 1 else {
            throw PomoFailure("本机数据库版本不兼容，或数据库结构损坏。原文件已保留。")
        }
        let integrity = try Statement(db, "PRAGMA quick_check(1)")
        guard try integrity.step(), integrity.string(0) == "ok" else {
            throw PomoFailure("本机数据库未通过完整性检查，原文件已保留。")
        }
    }

    private init(handle: OpaquePointer) {
        db = handle
        sqlite3_busy_timeout(db, 250)
    }

    private static func open(_ url: URL, create: Bool) throws -> OpaquePointer {
        var handle: OpaquePointer?
        let flags = SQLITE_OPEN_READWRITE | (create ? SQLITE_OPEN_CREATE : 0) | SQLITE_OPEN_FULLMUTEX
        let rc = sqlite3_open_v2(url.path, &handle, flags, nil)
        guard rc == SQLITE_OK, let handle else {
            let failure = databaseError(handle, code: rc)
            sqlite3_close(handle)
            throw failure
        }
        return handle
    }

    private static func setupFailure(_ code: Int32) -> PomoFailure {
        PomoFailure("无法完成本机数据库初始化，请检查可用空间和目录权限后重试。\(String(cString: strerror(code)))")
    }

    private static func publishNewDatabase(at url: URL) throws {
        let folder = url.deletingLastPathComponent()
        let descriptor = Darwin.open(folder.path, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        guard descriptor >= 0 else { throw setupFailure(errno) }
        defer { Darwin.close(descriptor) }

        // The directory lock protects the private staging name, including cleanup after a crash.
        // Existing user databases never use this staging area or acquire this lock.
        var result: Int32
        repeat { result = flock(descriptor, LOCK_EX) } while result != 0 && errno == EINTR
        guard result == 0 else { throw setupFailure(errno) }
        guard !FileManager.default.fileExists(atPath: url.path) else { return }

        let staging = folder.appendingPathComponent("." + url.lastPathComponent + ".initializing")
        try clearStaging(staging)
        defer { try? clearStaging(staging) }
        try createSchemaFile(at: staging)
        // Even a file created independently of the directory lock wins. Never replace it.
        if renamex_np(staging.path, url.path, UInt32(RENAME_EXCL)) != 0 {
            let code = errno
            if code != EEXIST { throw setupFailure(code) }
        }
    }

    private static func clearStaging(_ staging: URL) throws {
        // Only these SQLite files can be left by the empty-schema builder.
        // unlink cannot recursively remove a directory.
        for suffix in ["-journal", "-wal", "-shm", ""] {
            if unlink(staging.path + suffix) != 0 {
                let code = errno
                if code != ENOENT { throw setupFailure(code) }
            }
        }
    }

    private static func createSchemaFile(at url: URL) throws {
        let store = PomoStore(handle: try open(url, create: true))
        try store.transaction {
            try store.execute("""
                CREATE TABLE snapshot (
                    singleton INTEGER PRIMARY KEY CHECK(singleton=1),
                    revision INTEGER NOT NULL,
                    payload BLOB NOT NULL
                );
                CREATE TABLE records (
                    id TEXT PRIMARY KEY,
                    started REAL NOT NULL,
                    day TEXT NOT NULL,
                    completed INTEGER NOT NULL,
                    base INTEGER NOT NULL,
                    extra INTEGER NOT NULL,
                    payload BLOB NOT NULL
                );
                CREATE INDEX history_time ON records(started DESC, id DESC);
                CREATE INDEX history_day ON records(day);
                PRAGMA user_version=1;
                """)
            let insert = try Statement(store.db, "INSERT INTO snapshot VALUES(1,0,?)")
            try insert.bind(1, store.encoder.encode(PomoState()))
            try insert.step()
        }
        // All statements and this connection close before the caller publishes the file.
    }

    deinit { sqlite3_close(db) }

    private func execute(_ sql: String) throws {
        let rc = sqlite3_exec(db, sql, nil, nil, nil)
        guard rc == SQLITE_OK else { throw databaseError(db, code: rc) }
    }

    private func transaction(_ work: () throws -> Void) throws {
        try execute("BEGIN IMMEDIATE")
        do {
            try work()
            try execute("COMMIT")
        } catch {
            try? execute("ROLLBACK")
            throw error
        }
    }

    func load() throws -> (PomoState, Int) {
        let query = try Statement(db, "SELECT payload, revision FROM snapshot WHERE singleton=1")
        guard try query.step() else { throw PomoFailure("当前计时快照缺失，原数据库已保留。") }
        guard let state = try? decoder.decode(PomoState.self, from: query.data(0)),
              (0...4).contains(state.groupCount),
              state.phase.isRunning == (state.active != nil),
              state.phase.isWaiting == (state.reminderSegmentID != nil),
              (state.phase == .focus || state.phase == .extending || state.phase == .awaitRest)
                == (state.recordID != nil),
              state.active.map({
                  (60...10800).contains($0.plannedSeconds) && $0.token == state.token &&
                  $0.maximumRemaining > 0 && $0.maximumRemaining <= Double($0.plannedSeconds)
              }) ?? true
        else { throw PomoFailure("当前计时快照损坏，原数据库及历史已保留。") }
        return (state, query.int(1))
    }

    private func decodeRecord(_ data: Data) throws -> PomoRecord {
        guard let record = try? decoder.decode(PomoRecord.self, from: data),
              let first = record.segments.first, !first.isExtension,
              record.segments.dropFirst().allSatisfy(\.isExtension),
              record.segments.allSatisfy({ (60...10800).contains($0.plannedSeconds)
                    && (0...$0.plannedSeconds).contains($0.seconds) }),
              record.segments.dropLast().allSatisfy({ $0.ended != nil })
        else { throw PomoFailure("一条学习记录损坏，原数据库及其他历史已保留。") }
        return record
    }

    func record(_ id: UUID) throws -> PomoRecord {
        let q = try Statement(db, "SELECT payload FROM records WHERE id=?")
        try q.bind(1, id.uuidString)
        guard try q.step() else { throw PomoFailure("当前学习记录缺失，原数据库已保留。") }
        let record = try decodeRecord(q.data(0))
        guard record.id == id else { throw PomoFailure("当前学习记录标识损坏，原数据库已保留。") }
        return record
    }

    func save(_ state: PomoState, revision: Int, record: PomoRecord?) throws {
        try transaction {
            let snapshot = try Statement(db, "UPDATE snapshot SET payload=?, revision=revision+1 WHERE singleton=1 AND revision=?")
            try snapshot.bind(1, encoder.encode(state))
            try snapshot.bind(2, revision)
            try snapshot.step()
            guard sqlite3_changes(db) == 1 else {
                throw PomoFailure("当前计时已被另一进程更新，请重新打开应用读取最新状态。")
            }
            if let record {
                let q = try Statement(db, """
                    INSERT INTO records(id,started,day,completed,base,extra,payload)
                    VALUES(?,?,?,?,?,?,?) ON CONFLICT(id) DO UPDATE SET
                        completed=excluded.completed,base=excluded.base,extra=excluded.extra,payload=excluded.payload
                    """)
                try q.bind(1, record.id.uuidString)
                try q.bind(2, record.started.timeIntervalSince1970)
                try q.bind(3, record.localDay)
                try q.bind(4, record.baseCompleted ? 1 : 0)
                try q.bind(5, record.baseSeconds)
                try q.bind(6, record.extraSeconds)
                try q.bind(7, encoder.encode(record))
                try q.step()
            }
        }
    }

    func summary(day: String) throws -> PomoSummary {
        let q = try Statement(db, "SELECT SUM(completed), SUM(base), SUM(extra) FROM records WHERE day=?")
        try q.bind(1, day)
        try q.step()
        return PomoSummary(completed: q.int(0), baseSeconds: q.int(1), extraSeconds: q.int(2))
    }

    func dailyTotals() throws -> [String: PomoSummary] {
        // A skipped or newly started run may be the only entry for a day.
        // Aggregate the indexed dates without decoding the individual records.
        let q = try Statement(db, """
            SELECT day, SUM(completed), SUM(base), SUM(extra)
            FROM records WHERE base > 0 OR extra > 0 GROUP BY day
            """)
        var days: [String: PomoSummary] = [:]
        while try q.step() {
            days[q.string(0)] = PomoSummary(completed: q.int(1), baseSeconds: q.int(2), extraSeconds: q.int(3))
        }
        return days
    }

    func history(limit: Int, offset: Int) throws -> [PomoRecord] {
        let q = try Statement(db, "SELECT payload FROM records ORDER BY started DESC,id DESC LIMIT ? OFFSET ?")
        try q.bind(1, max(0, limit))
        try q.bind(2, max(0, offset))
        var rows: [PomoRecord] = []
        while try q.step() { rows.append(try decodeRecord(q.data(0))) }
        return rows
    }
}
