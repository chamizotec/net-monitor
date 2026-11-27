import Foundation
import SQLite3

/// Persistência do histórico em SQLite (API C, sem dependências externas).
/// Banco em `~/Library/Application Support/MacMonitor/history.db`
/// (migrado da pasta `NetMonitor` na primeira execução — ver `LegacyMigration`).
actor MeasurementStore {
    enum StoreError: Error, LocalizedError {
        case openFailed(String)
        case sqlError(String)

        var errorDescription: String? {
            switch self {
            case .openFailed(let message): return "Falha ao abrir o banco: \(message)"
            case .sqlError(let message): return "Erro SQLite: \(message)"
            }
        }
    }

    private let db: OpaquePointer

    /// Destructor que faz o SQLite copiar strings passadas em bind (SQLITE_TRANSIENT).
    private static let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    /// `legacyDeviceID`: UUID do dispositivo criado pela migração da
    /// configuração antiga de host único; métricas gravadas antes da coluna
    /// `device_id` existir são atribuídas a ele (ou ficam como "legacy").
    init(databaseURL: URL? = nil, legacyDeviceID: String? = nil) throws {
        let url: URL
        if let databaseURL {
            url = databaseURL
        } else {
            let supportDir = FileManager.default
                .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("MacMonitor", isDirectory: true)
            try FileManager.default.createDirectory(at: supportDir, withIntermediateDirectories: true)
            url = supportDir.appendingPathComponent("history.db")
        }

        var handle: OpaquePointer?
        guard sqlite3_open(url.path, &handle) == SQLITE_OK, let handle else {
            let message = handle.map { String(cString: sqlite3_errmsg($0)) } ?? "sqlite3_open falhou"
            if let handle { sqlite3_close(handle) }
            throw StoreError.openFailed(message)
        }
        db = handle

        let schema = """
        CREATE TABLE IF NOT EXISTS measurements (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            timestamp REAL NOT NULL,
            download_mbps REAL NOT NULL,
            upload_mbps REAL NOT NULL,
            ping_ms REAL NOT NULL,
            jitter_ms REAL NOT NULL,
            packet_loss REAL NOT NULL,
            server TEXT NOT NULL,
            isp TEXT NOT NULL
        );
        CREATE INDEX IF NOT EXISTS idx_measurements_timestamp ON measurements(timestamp);
        CREATE TABLE IF NOT EXISTS router_metrics (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            timestamp REAL NOT NULL,
            device_id TEXT NOT NULL DEFAULT 'legacy',
            interface TEXT NOT NULL,
            in_mbps_avg REAL NOT NULL,
            out_mbps_avg REAL NOT NULL,
            in_errors INTEGER NOT NULL,
            out_errors INTEGER NOT NULL,
            in_discards INTEGER NOT NULL,
            out_discards INTEGER NOT NULL
        );
        CREATE INDEX IF NOT EXISTS idx_router_metrics_timestamp ON router_metrics(timestamp);
        CREATE TABLE IF NOT EXISTS system_metrics (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            timestamp REAL NOT NULL,
            cpu_avg REAL NOT NULL,
            cpu_max REAL NOT NULL,
            mem_used_pct_avg REAL NOT NULL,
            mem_used_bytes_avg REAL NOT NULL,
            swap_used_bytes_avg REAL NOT NULL,
            disk_used_pct REAL NOT NULL,
            disk_read_mbs_avg REAL NOT NULL,
            disk_write_mbs_avg REAL NOT NULL
        );
        CREATE INDEX IF NOT EXISTS idx_system_metrics_timestamp ON system_metrics(timestamp);
        """
        if sqlite3_exec(db, schema, nil, nil, nil) != SQLITE_OK {
            let message = String(cString: sqlite3_errmsg(db))
            sqlite3_close(db)
            throw StoreError.openFailed(message)
        }

        do {
            try Self.migrateRouterMetricsSchema(db: db, legacyDeviceID: legacyDeviceID)
        } catch {
            sqlite3_close(db)
            throw error
        }
    }

    /// Migração de schema para múltiplos dispositivos: bancos criados antes
    /// não têm a coluna `device_id`. Adiciona via ALTER TABLE (linhas antigas
    /// recebem o default 'legacy') e reatribui essas linhas ao dispositivo
    /// migrado da configuração antiga, quando conhecido.
    private static func migrateRouterMetricsSchema(db: OpaquePointer, legacyDeviceID: String?) throws {
        var hasDeviceColumn = false
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, "PRAGMA table_info(router_metrics);", -1, &statement, nil) == SQLITE_OK else {
            throw StoreError.openFailed(String(cString: sqlite3_errmsg(db)))
        }
        while sqlite3_step(statement) == SQLITE_ROW {
            if let name = sqlite3_column_text(statement, 1), String(cString: name) == "device_id" {
                hasDeviceColumn = true
            }
        }
        sqlite3_finalize(statement)

        if !hasDeviceColumn {
            let alter = "ALTER TABLE router_metrics ADD COLUMN device_id TEXT NOT NULL DEFAULT 'legacy';"
            guard sqlite3_exec(db, alter, nil, nil, nil) == SQLITE_OK else {
                throw StoreError.openFailed(String(cString: sqlite3_errmsg(db)))
            }
        }

        guard sqlite3_exec(
            db,
            "CREATE INDEX IF NOT EXISTS idx_router_metrics_device ON router_metrics(device_id, timestamp);",
            nil, nil, nil
        ) == SQLITE_OK else {
            throw StoreError.openFailed(String(cString: sqlite3_errmsg(db)))
        }

        if let legacyDeviceID, !legacyDeviceID.isEmpty {
            var update: OpaquePointer?
            guard sqlite3_prepare_v2(
                db,
                "UPDATE router_metrics SET device_id = ? WHERE device_id = 'legacy';",
                -1, &update, nil
            ) == SQLITE_OK else {
                throw StoreError.openFailed(String(cString: sqlite3_errmsg(db)))
            }
            defer { sqlite3_finalize(update) }
            sqlite3_bind_text(update, 1, legacyDeviceID, -1, transient)
            guard sqlite3_step(update) == SQLITE_DONE else {
                throw StoreError.openFailed(String(cString: sqlite3_errmsg(db)))
            }
        }
    }

    deinit {
        sqlite3_close(db)
    }

    /// Insere uma medição e devolve a cópia com o id atribuído pelo banco.
    @discardableResult
    func insert(_ measurement: Measurement) throws -> Measurement {
        let sql = """
        INSERT INTO measurements
            (timestamp, download_mbps, upload_mbps, ping_ms, jitter_ms, packet_loss, server, isp)
        VALUES (?, ?, ?, ?, ?, ?, ?, ?);
        """
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else {
            throw StoreError.sqlError(String(cString: sqlite3_errmsg(db)))
        }
        defer { sqlite3_finalize(statement) }

        sqlite3_bind_double(statement, 1, measurement.timestamp.timeIntervalSince1970)
        sqlite3_bind_double(statement, 2, measurement.downloadMbps)
        sqlite3_bind_double(statement, 3, measurement.uploadMbps)
        sqlite3_bind_double(statement, 4, measurement.pingMs)
        sqlite3_bind_double(statement, 5, measurement.jitterMs)
        sqlite3_bind_double(statement, 6, measurement.packetLoss)
        sqlite3_bind_text(statement, 7, measurement.serverName, -1, Self.transient)
        sqlite3_bind_text(statement, 8, measurement.isp, -1, Self.transient)

        guard sqlite3_step(statement) == SQLITE_DONE else {
            throw StoreError.sqlError(String(cString: sqlite3_errmsg(db)))
        }

        var saved = measurement
        saved.id = sqlite3_last_insert_rowid(db)
        return saved
    }

    /// Remove medições mais antigas que `retentionDays` dias.
    func purge(olderThanDays retentionDays: Int) throws {
        let cutoff = Date().addingTimeInterval(-Double(max(retentionDays, 1)) * 86_400)
        let sql = "DELETE FROM measurements WHERE timestamp < ?;"
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else {
            throw StoreError.sqlError(String(cString: sqlite3_errmsg(db)))
        }
        defer { sqlite3_finalize(statement) }

        sqlite3_bind_double(statement, 1, cutoff.timeIntervalSince1970)
        guard sqlite3_step(statement) == SQLITE_DONE else {
            throw StoreError.sqlError(String(cString: sqlite3_errmsg(db)))
        }
    }

    /// Medições a partir de `since`, em ordem cronológica crescente.
    func fetch(since: Date) throws -> [Measurement] {
        let sql = """
        SELECT id, timestamp, download_mbps, upload_mbps, ping_ms, jitter_ms, packet_loss, server, isp
        FROM measurements
        WHERE timestamp >= ?
        ORDER BY timestamp ASC;
        """
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else {
            throw StoreError.sqlError(String(cString: sqlite3_errmsg(db)))
        }
        defer { sqlite3_finalize(statement) }

        sqlite3_bind_double(statement, 1, since.timeIntervalSince1970)

        var results: [Measurement] = []
        while sqlite3_step(statement) == SQLITE_ROW {
            results.append(Measurement(
                id: sqlite3_column_int64(statement, 0),
                timestamp: Date(timeIntervalSince1970: sqlite3_column_double(statement, 1)),
                downloadMbps: sqlite3_column_double(statement, 2),
                uploadMbps: sqlite3_column_double(statement, 3),
                pingMs: sqlite3_column_double(statement, 4),
                jitterMs: sqlite3_column_double(statement, 5),
                packetLoss: sqlite3_column_double(statement, 6),
                serverName: sqlite3_column_text(statement, 7).map { String(cString: $0) } ?? "",
                isp: sqlite3_column_text(statement, 8).map { String(cString: $0) } ?? ""
            ))
        }
        return results
    }

    /// Última medição registrada (para restaurar o estado ao iniciar o app).
    func latest() throws -> Measurement? {
        try fetchLimited(sql: """
        SELECT id, timestamp, download_mbps, upload_mbps, ping_ms, jitter_ms, packet_loss, server, isp
        FROM measurements
        ORDER BY timestamp DESC
        LIMIT 1;
        """).first
    }

    // MARK: - Métricas do roteador (router_metrics)

    /// Insere de uma vez as médias por minuto de um conjunto de interfaces.
    func insertRouterMetrics(_ metrics: [RouterMetric]) throws {
        guard !metrics.isEmpty else { return }
        let sql = """
        INSERT INTO router_metrics
            (timestamp, device_id, interface, in_mbps_avg, out_mbps_avg, in_errors, out_errors, in_discards, out_discards)
        VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?);
        """
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else {
            throw StoreError.sqlError(String(cString: sqlite3_errmsg(db)))
        }
        defer { sqlite3_finalize(statement) }

        for metric in metrics {
            sqlite3_bind_double(statement, 1, metric.timestamp.timeIntervalSince1970)
            sqlite3_bind_text(statement, 2, metric.deviceID, -1, Self.transient)
            sqlite3_bind_text(statement, 3, metric.interfaceName, -1, Self.transient)
            sqlite3_bind_double(statement, 4, metric.inMbpsAvg)
            sqlite3_bind_double(statement, 5, metric.outMbpsAvg)
            sqlite3_bind_int64(statement, 6, metric.inErrors)
            sqlite3_bind_int64(statement, 7, metric.outErrors)
            sqlite3_bind_int64(statement, 8, metric.inDiscards)
            sqlite3_bind_int64(statement, 9, metric.outDiscards)

            guard sqlite3_step(statement) == SQLITE_DONE else {
                throw StoreError.sqlError(String(cString: sqlite3_errmsg(db)))
            }
            sqlite3_reset(statement)
            sqlite3_clear_bindings(statement)
        }
    }

    /// Remove métricas do roteador mais antigas que `retentionDays` dias.
    func purgeRouterMetrics(olderThanDays retentionDays: Int) throws {
        let cutoff = Date().addingTimeInterval(-Double(max(retentionDays, 1)) * 86_400)
        let sql = "DELETE FROM router_metrics WHERE timestamp < ?;"
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else {
            throw StoreError.sqlError(String(cString: sqlite3_errmsg(db)))
        }
        defer { sqlite3_finalize(statement) }

        sqlite3_bind_double(statement, 1, cutoff.timeIntervalSince1970)
        guard sqlite3_step(statement) == SQLITE_DONE else {
            throw StoreError.sqlError(String(cString: sqlite3_errmsg(db)))
        }
    }

    /// Métricas de uma interface de um dispositivo a partir de `since`,
    /// em ordem cronológica.
    func fetchRouterMetrics(since: Date, deviceID: String, interface: String) throws -> [RouterMetric] {
        let sql = """
        SELECT id, timestamp, device_id, interface, in_mbps_avg, out_mbps_avg, in_errors, out_errors, in_discards, out_discards
        FROM router_metrics
        WHERE timestamp >= ? AND device_id = ? AND interface = ?
        ORDER BY timestamp ASC;
        """
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else {
            throw StoreError.sqlError(String(cString: sqlite3_errmsg(db)))
        }
        defer { sqlite3_finalize(statement) }

        sqlite3_bind_double(statement, 1, since.timeIntervalSince1970)
        sqlite3_bind_text(statement, 2, deviceID, -1, Self.transient)
        sqlite3_bind_text(statement, 3, interface, -1, Self.transient)

        var results: [RouterMetric] = []
        while sqlite3_step(statement) == SQLITE_ROW {
            results.append(RouterMetric(
                id: sqlite3_column_int64(statement, 0),
                timestamp: Date(timeIntervalSince1970: sqlite3_column_double(statement, 1)),
                deviceID: sqlite3_column_text(statement, 2).map { String(cString: $0) } ?? "",
                interfaceName: sqlite3_column_text(statement, 3).map { String(cString: $0) } ?? "",
                inMbpsAvg: sqlite3_column_double(statement, 4),
                outMbpsAvg: sqlite3_column_double(statement, 5),
                inErrors: sqlite3_column_int64(statement, 6),
                outErrors: sqlite3_column_int64(statement, 7),
                inDiscards: sqlite3_column_int64(statement, 8),
                outDiscards: sqlite3_column_int64(statement, 9)
            ))
        }
        return results
    }

    // MARK: - Métricas da máquina (system_metrics)

    /// Insere a média de um minuto de amostras da máquina.
    func insertSystemMetric(_ metric: SystemMetric) throws {
        let sql = """
        INSERT INTO system_metrics
            (timestamp, cpu_avg, cpu_max, mem_used_pct_avg, mem_used_bytes_avg, swap_used_bytes_avg,
             disk_used_pct, disk_read_mbs_avg, disk_write_mbs_avg)
        VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?);
        """
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else {
            throw StoreError.sqlError(String(cString: sqlite3_errmsg(db)))
        }
        defer { sqlite3_finalize(statement) }

        sqlite3_bind_double(statement, 1, metric.timestamp.timeIntervalSince1970)
        sqlite3_bind_double(statement, 2, metric.cpuAvg)
        sqlite3_bind_double(statement, 3, metric.cpuMax)
        sqlite3_bind_double(statement, 4, metric.memoryUsedPercentAvg)
        sqlite3_bind_double(statement, 5, metric.memoryUsedBytesAvg)
        sqlite3_bind_double(statement, 6, metric.swapUsedBytesAvg)
        sqlite3_bind_double(statement, 7, metric.diskUsedPercent)
        sqlite3_bind_double(statement, 8, metric.diskReadMBsAvg)
        sqlite3_bind_double(statement, 9, metric.diskWriteMBsAvg)

        guard sqlite3_step(statement) == SQLITE_DONE else {
            throw StoreError.sqlError(String(cString: sqlite3_errmsg(db)))
        }
    }

    /// Remove métricas da máquina mais antigas que `retentionDays` dias.
    func purgeSystemMetrics(olderThanDays retentionDays: Int) throws {
        let cutoff = Date().addingTimeInterval(-Double(max(retentionDays, 1)) * 86_400)
        let sql = "DELETE FROM system_metrics WHERE timestamp < ?;"
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else {
            throw StoreError.sqlError(String(cString: sqlite3_errmsg(db)))
        }
        defer { sqlite3_finalize(statement) }

        sqlite3_bind_double(statement, 1, cutoff.timeIntervalSince1970)
        guard sqlite3_step(statement) == SQLITE_DONE else {
            throw StoreError.sqlError(String(cString: sqlite3_errmsg(db)))
        }
    }

    /// Métricas da máquina a partir de `since`, em ordem cronológica.
    func fetchSystemMetrics(since: Date) throws -> [SystemMetric] {
        let sql = """
        SELECT id, timestamp, cpu_avg, cpu_max, mem_used_pct_avg, mem_used_bytes_avg, swap_used_bytes_avg,
               disk_used_pct, disk_read_mbs_avg, disk_write_mbs_avg
        FROM system_metrics
        WHERE timestamp >= ?
        ORDER BY timestamp ASC;
        """
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else {
            throw StoreError.sqlError(String(cString: sqlite3_errmsg(db)))
        }
        defer { sqlite3_finalize(statement) }

        sqlite3_bind_double(statement, 1, since.timeIntervalSince1970)

        var results: [SystemMetric] = []
        while sqlite3_step(statement) == SQLITE_ROW {
            results.append(SystemMetric(
                id: sqlite3_column_int64(statement, 0),
                timestamp: Date(timeIntervalSince1970: sqlite3_column_double(statement, 1)),
                cpuAvg: sqlite3_column_double(statement, 2),
                cpuMax: sqlite3_column_double(statement, 3),
                memoryUsedPercentAvg: sqlite3_column_double(statement, 4),
                memoryUsedBytesAvg: sqlite3_column_double(statement, 5),
                swapUsedBytesAvg: sqlite3_column_double(statement, 6),
                diskUsedPercent: sqlite3_column_double(statement, 7),
                diskReadMBsAvg: sqlite3_column_double(statement, 8),
                diskWriteMBsAvg: sqlite3_column_double(statement, 9)
            ))
        }
        return results
    }

    private func fetchLimited(sql: String) throws -> [Measurement] {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else {
            throw StoreError.sqlError(String(cString: sqlite3_errmsg(db)))
        }
        defer { sqlite3_finalize(statement) }

        var results: [Measurement] = []
        while sqlite3_step(statement) == SQLITE_ROW {
            results.append(Measurement(
                id: sqlite3_column_int64(statement, 0),
                timestamp: Date(timeIntervalSince1970: sqlite3_column_double(statement, 1)),
                downloadMbps: sqlite3_column_double(statement, 2),
                uploadMbps: sqlite3_column_double(statement, 3),
                pingMs: sqlite3_column_double(statement, 4),
                jitterMs: sqlite3_column_double(statement, 5),
                packetLoss: sqlite3_column_double(statement, 6),
                serverName: sqlite3_column_text(statement, 7).map { String(cString: $0) } ?? "",
                isp: sqlite3_column_text(statement, 8).map { String(cString: $0) } ?? ""
            ))
        }
        return results
    }
}
