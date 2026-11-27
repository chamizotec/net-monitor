import Foundation

/// Execução do net-snmp do macOS (`/usr/bin/snmpget`, `/usr/bin/snmpbulkwalk`)
/// via subprocesso, no mesmo padrão do speedtest CLI.
///
/// Segurança: as credenciais nunca vão na linha de comando (seriam visíveis
/// em `ps`). Elas são escritas em um `snmp.conf` temporário com permissão
/// 0600, apontado pela variável de ambiente `SNMPCONFPATH` e removido
/// logo após o uso.
enum SNMPClient {
    enum ClientError: Error, LocalizedError {
        case toolNotFound(String)
        case timeout(host: String)
        case credentials(String)
        case processFailed(String)
        case invalidOutput

        var errorDescription: String? {
            switch self {
            case .toolNotFound(let tool):
                return "Ferramenta SNMP não encontrada: \(tool)"
            case .timeout(let host):
                return "Sem resposta SNMP de \(host) (timeout). Verifique se o SNMP está habilitado no roteador, se o endereço é o gateway da rede e se o MacMonitor tem permissão de Rede Local (Ajustes do Sistema > Privacidade e Segurança)."
            case .credentials(let message):
                return message
            case .processFailed(let message):
                return message.isEmpty ? "Falha na consulta SNMP" : "SNMP: \(message)"
            case .invalidOutput:
                return "Resposta SNMP não pôde ser interpretada"
            }
        }
    }

    /// Traduz o stderr do net-snmp em erros distintos, para a UI diferenciar
    /// "roteador não respondeu" de "credenciais recusadas".
    private static func classify(stderr message: String, host: String) -> ClientError {
        let lower = message.lowercased()
        if lower.contains("timeout") {
            return .timeout(host: host)
        }
        if lower.contains("unknown user name") {
            return .credentials("Usuário SNMPv3 desconhecido pelo roteador (o agente respondeu; confira o nome do usuário).")
        }
        if lower.contains("authentication failure") {
            return .credentials("Autenticação recusada: senha ou protocolo de autenticação (SHA/MD5) incorretos.")
        }
        if lower.contains("decryption") || lower.contains("privacy") {
            return .credentials("Privacidade recusada: senha ou protocolo de privacidade (AES/DES) incorretos.")
        }
        if lower.contains("unsupported security level") {
            return .credentials("Nível de segurança não aceito pelo roteador; confira o nível configurado (noAuthNoPriv/authNoPriv/authPriv).")
        }
        return .processFailed(message)
    }

    // MARK: - OIDs (MIB-II / IF-MIB)

    private enum OID {
        static let sysDescr = ".1.3.6.1.2.1.1.1.0"
        static let sysUpTime = ".1.3.6.1.2.1.1.3.0"
        static let sysName = ".1.3.6.1.2.1.1.5.0"

        // Subárvores percorridas com snmpbulkwalk.
        static let ifTable = ".1.3.6.1.2.1.2.2.1"
        static let ifXTable = ".1.3.6.1.2.1.31.1.1.1"

        // Colunas (prefixo + "." + índice da interface).
        static let ifDescr = ".1.3.6.1.2.1.2.2.1.2."
        static let ifOperStatus = ".1.3.6.1.2.1.2.2.1.8."
        static let ifInDiscards = ".1.3.6.1.2.1.2.2.1.13."
        static let ifInErrors = ".1.3.6.1.2.1.2.2.1.14."
        static let ifOutDiscards = ".1.3.6.1.2.1.2.2.1.19."
        static let ifOutErrors = ".1.3.6.1.2.1.2.2.1.20."
        static let ifName = ".1.3.6.1.2.1.31.1.1.1.1."
        static let ifHCInOctets = ".1.3.6.1.2.1.31.1.1.1.6."
        static let ifHCOutOctets = ".1.3.6.1.2.1.31.1.1.1.10."
        static let ifHighSpeed = ".1.3.6.1.2.1.31.1.1.1.15."
    }

    private static let snmpgetPath = "/usr/bin/snmpget"
    private static let snmpbulkwalkPath = "/usr/bin/snmpbulkwalk"

    // MARK: - API

    /// sysName, sysDescr e sysUpTime do dispositivo.
    static func systemInfo(config: RouterSNMPConfig) async throws -> RouterDeviceInfo {
        let output = try await run(
            tool: snmpgetPath,
            oids: [OID.sysName, OID.sysDescr, OID.sysUpTime],
            config: config
        )
        let values = parse(output: output)
        guard let uptimeText = values[OID.sysUpTime], let ticks = Double(uptimeText) else {
            throw ClientError.invalidOutput
        }
        return RouterDeviceInfo(
            sysName: values[OID.sysName] ?? "",
            sysDescr: values[OID.sysDescr] ?? "",
            uptime: ticks / 100, // TimeTicks = centésimos de segundo
            collectedAt: Date()
        )
    }

    /// Testa a conexão com um `snmpget` de sysName; devolve o nome do dispositivo.
    static func testConnection(config: RouterSNMPConfig) async throws -> String {
        let output = try await run(tool: snmpgetPath, oids: [OID.sysName], config: config)
        guard let name = parse(output: output)[OID.sysName], !name.isEmpty else {
            throw ClientError.invalidOutput
        }
        return name
    }

    /// Contadores de todas as interfaces (ifTable + ifXTable), mesclados por índice.
    static func interfaceCounters(config: RouterSNMPConfig) async throws -> [RouterInterfaceCounters] {
        async let ifTableOutput = run(tool: snmpbulkwalkPath, oids: [OID.ifTable], config: config)
        async let ifXTableOutput = run(tool: snmpbulkwalkPath, oids: [OID.ifXTable], config: config)

        var values = parse(output: try await ifTableOutput)
        values.merge(parse(output: try await ifXTableOutput)) { _, new in new }

        func column(_ prefix: String) -> [Int: String] {
            var result: [Int: String] = [:]
            for (oid, value) in values where oid.hasPrefix(prefix) {
                if let index = Int(oid.dropFirst(prefix.count)) {
                    result[index] = value
                }
            }
            return result
        }

        let names = column(OID.ifName)
        let descrs = column(OID.ifDescr)
        let statuses = column(OID.ifOperStatus)
        let speeds = column(OID.ifHighSpeed)
        let inOctets = column(OID.ifHCInOctets)
        let outOctets = column(OID.ifHCOutOctets)
        let inErrors = column(OID.ifInErrors)
        let outErrors = column(OID.ifOutErrors)
        let inDiscards = column(OID.ifInDiscards)
        let outDiscards = column(OID.ifOutDiscards)

        let indexes = Set(descrs.keys).union(names.keys)
        return indexes.sorted().map { index in
            RouterInterfaceCounters(
                index: index,
                name: names[index]?.trimmingCharacters(in: .whitespaces) ?? "",
                descr: descrs[index]?.trimmingCharacters(in: .whitespaces) ?? "",
                operStatus: Int(statuses[index] ?? "") ?? 2,
                highSpeedMbps: Int(speeds[index] ?? "") ?? 0,
                inOctets: UInt64(inOctets[index] ?? "") ?? 0,
                outOctets: UInt64(outOctets[index] ?? "") ?? 0,
                inErrors: UInt64(inErrors[index] ?? "") ?? 0,
                outErrors: UInt64(outErrors[index] ?? "") ?? 0,
                inDiscards: UInt64(inDiscards[index] ?? "") ?? 0,
                outDiscards: UInt64(outDiscards[index] ?? "") ?? 0
            )
        }
    }

    // MARK: - Parsing

    /// Interpreta a saída com `-Onqet` (OIDs numéricos, formato "OID valor",
    /// enums e timeticks numéricos). Linhas que não começam com "." são
    /// continuação de um valor multilinha (ex.: sysDescr).
    private static func parse(output: String) -> [String: String] {
        var result: [String: String] = [:]
        var currentOID: String?
        for line in output.split(separator: "\n", omittingEmptySubsequences: false) {
            if line.hasPrefix(".") {
                if let space = line.firstIndex(of: " ") {
                    let oid = String(line[..<space])
                    result[oid] = String(line[line.index(after: space)...])
                    currentOID = oid
                } else {
                    result[String(line)] = ""
                    currentOID = String(line)
                }
            } else if let oid = currentOID, !line.isEmpty {
                result[oid, default: ""] += "\n" + line
            }
        }
        return result
    }

    // MARK: - Execução

    private static func run(tool: String, oids: [String], config: RouterSNMPConfig) async throws -> String {
        guard FileManager.default.isExecutableFile(atPath: tool) else {
            throw ClientError.toolNotFound(tool)
        }

        let confDir = try makeTemporaryConfDirectory(config: config)
        defer { try? FileManager.default.removeItem(at: confDir) }

        // -Le evita o aviso "No log handling enabled" no stderr.
        // -t 5 -r 1: timeout de 5s com 1 retentativa (pior caso ~10s) —
        // roteadores domésticos podem demorar a responder bulkwalks da IF-MIB.
        let arguments = ["-v\(config.version.rawValue)", "-Le", "-Onqet", "-t", "5", "-r", "1", config.host] + oids

        return try await withCheckedThrowingContinuation { continuation in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: tool)
            process.arguments = arguments

            var environment = ProcessInfo.processInfo.environment
            environment["SNMPCONFPATH"] = confDir.path
            // Entrada e saída são 100% numéricas; pular o carregamento das
            // MIBs evita warnings no stderr e torna a saída determinística.
            environment["MIBS"] = ""
            process.environment = environment

            let stdout = Pipe()
            let stderr = Pipe()
            process.standardOutput = stdout
            process.standardError = stderr

            process.terminationHandler = { finished in
                let outputData = stdout.fileHandleForReading.readDataToEndOfFile()
                let errorData = stderr.fileHandleForReading.readDataToEndOfFile()
                if finished.terminationStatus == 0 {
                    continuation.resume(returning: String(data: outputData, encoding: .utf8) ?? "")
                } else {
                    let message = String(data: errorData, encoding: .utf8)?
                        .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                    continuation.resume(throwing: classify(stderr: message, host: config.host))
                }
            }

            do {
                try process.run()
            } catch {
                process.terminationHandler = nil
                continuation.resume(throwing: error)
            }
        }
    }

    /// Cria um diretório temporário contendo um `snmp.conf` (0600) com as
    /// credenciais. O diretório é apontado via `SNMPCONFPATH`, o que também
    /// impede a leitura de configurações do usuário em `~/.snmp`.
    private static func makeTemporaryConfDirectory(config: RouterSNMPConfig) throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("netmonitor-snmp-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(
            at: dir,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )

        var lines = ["defVersion \(config.version.rawValue)"]
        switch config.version {
        case .v2c:
            lines.append("defCommunity \(config.community)")
        case .v3:
            lines.append("defSecurityName \(config.user)")
            lines.append("defSecurityLevel \(config.securityLevel.rawValue)")
            if config.securityLevel != .noAuthNoPriv {
                lines.append("defAuthType \(config.authProtocol.rawValue)")
                lines.append("defAuthPassphrase \(config.authPassword)")
            }
            if config.securityLevel == .authPriv {
                lines.append("defPrivType \(config.privProtocol.rawValue)")
                lines.append("defPrivPassphrase \(config.privPassword)")
            }
        }

        let file = dir.appendingPathComponent("snmp.conf")
        let created = FileManager.default.createFile(
            atPath: file.path,
            contents: Data((lines.joined(separator: "\n") + "\n").utf8),
            attributes: [.posixPermissions: 0o600]
        )
        guard created else {
            throw ClientError.processFailed("não foi possível criar o snmp.conf temporário")
        }
        return dir
    }
}
