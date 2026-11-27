import Foundation

/// Executa o teste de velocidade em loop assíncrono, persiste o resultado e
/// atualiza o `AppState`. O intervalo é relido das configurações a cada
/// ciclo, então mudanças aplicam sem reiniciar o app.
///
/// Fonte principal: speedtest CLI da Ookla. Se ela falhar (limite de
/// requisições, binário ausente, saída inválida), o mesmo ciclo tenta o
/// librespeed-cli como fallback (ADR 0010). Quando a Ookla responde com
/// limite de requisições, ela fica em pausa por `ooklaCooldown` para não
/// insistir a cada ciclo.
@MainActor
final class SpeedtestRunner {
    enum RunnerError: Error, LocalizedError {
        case binaryNotFound(tool: String, installHint: String)
        case processFailed(tool: String, code: Int32, output: String)
        case invalidOutput(tool: String)
        case allSourcesFailed(primary: String, fallback: String)

        /// `true` quando a Ookla recusou por excesso de requisições
        /// ("Limit reached" / "Too many requests").
        var isRateLimit: Bool {
            guard case .processFailed(_, _, let output) = self else { return false }
            let text = output.lowercased()
            return text.contains("limit reached") || text.contains("too many requests")
        }

        var errorDescription: String? {
            switch self {
            case .binaryNotFound(let tool, let installHint):
                return "\(tool) não encontrado. Instale com: \(installHint)"
            case .processFailed(let tool, let code, let output):
                if isRateLimit {
                    return "\(tool) recusou: limite de requisições atingido"
                }
                let firstLine = output
                    .split(separator: "\n")
                    .map { $0.trimmingCharacters(in: .whitespaces) }
                    .first { !$0.isEmpty } ?? ""
                return "\(tool) terminou com código \(code)" + (firstLine.isEmpty ? "" : ": \(firstLine)")
            case .invalidOutput(let tool):
                return "Saída do \(tool) não pôde ser interpretada"
            case .allSourcesFailed(let primary, let fallback):
                return "Todas as fontes falharam. Ookla: \(primary). LibreSpeed: \(fallback)"
            }
        }
    }

    /// Ferramentas de medição, em ordem de prioridade.
    private enum Source: Sendable {
        case ookla
        case libreSpeed

        var displayName: String {
            switch self {
            case .ookla: return "speedtest (Ookla)"
            case .libreSpeed: return "librespeed-cli"
            }
        }

        var binaryName: String {
            switch self {
            case .ookla: return "speedtest"
            case .libreSpeed: return "librespeed-cli"
            }
        }

        var installHint: String {
            switch self {
            case .ookla: return "brew tap teamookla/speedtest && brew install speedtest"
            case .libreSpeed: return "brew tap librespeed/tap && brew install librespeed-cli"
            }
        }

        /// O librespeed-cli usa 16 conexões paralelas: o padrão (3) subestima
        /// muito a velocidade em servidores distantes (ver ADR 0010).
        var arguments: [String] {
            switch self {
            case .ookla: return ["-f", "json", "--accept-license", "--accept-gdpr"]
            case .libreSpeed: return ["--json", "--concurrent", "16"]
            }
        }

        /// Caminhos candidatos do binário (Apple Silicon e Intel).
        var candidateBinaries: [String] {
            ["/opt/homebrew/bin/\(binaryName)", "/usr/local/bin/\(binaryName)"]
        }
    }

    /// Resultado de um ciclo: a medição e, se veio do fallback, o aviso.
    private struct Outcome {
        let measurement: Measurement
        let fallbackNote: String?
    }

    /// Tempo sem tentar a Ookla depois de um bloqueio por excesso de requisições.
    private nonisolated static let ooklaCooldown: TimeInterval = 3600

    private let state: AppState
    private let store: MeasurementStore?
    private var loopTask: Task<Void, Never>?
    private var sleepTask: Task<Void, Never>?
    /// Enquanto no futuro, a Ookla não é tentada (só em memória).
    private var ooklaPausedUntil: Date?

    init(state: AppState, store: MeasurementStore?) {
        self.state = state
        self.store = store
    }

    /// Inicia o loop (idempotente). Restaura a última medição do banco e
    /// roda o primeiro teste imediatamente.
    func start() {
        guard loopTask == nil else { return }
        loopTask = Task { [weak self] in
            if let store = self?.store, let latest = try? await store.latest() {
                // Só preenche se o primeiro teste ainda não terminou.
                if let self, self.state.lastMeasurement == nil {
                    self.state.lastMeasurement = latest
                }
            }
            while let self, !Task.isCancelled {
                await self.performMeasurement()

                let interval = Duration.seconds(SettingsStore.intervalMinutes * 60)
                let sleep = Task { _ = try? await Task.sleep(for: interval) }
                self.sleepTask = sleep
                await sleep.value
                self.sleepTask = nil
            }
        }
    }

    /// Dispara um teste imediato: acorda o loop cancelando a espera atual.
    func testNow() {
        guard !state.isTesting else { return }
        sleepTask?.cancel()
    }

    private func performMeasurement() async {
        state.isTesting = true
        defer { state.isTesting = false }

        do {
            let outcome = try await measureWithFallback()
            var measurement = outcome.measurement

            if let store {
                if let saved = try? await store.insert(measurement) {
                    measurement = saved
                }
                try? await store.purge(olderThanDays: SettingsStore.retentionDays)
            }

            state.lastMeasurement = measurement
            state.fallbackNote = outcome.fallbackNote
            state.lastError = nil
        } catch {
            state.lastError = error.localizedDescription
        }
    }

    // MARK: - Fonte principal e fallback

    /// Tenta a Ookla; se falhar (ou estiver em pausa), tenta o librespeed-cli.
    private func measureWithFallback() async throws -> Outcome {
        let ooklaFailure: String
        let ooklaReason: String

        if let until = ooklaPausedUntil, until > Date() {
            ooklaFailure = "em pausa por limite de requisições até \(until.formatted(date: .omitted, time: .shortened))"
            ooklaReason = "Ookla em pausa por limite de requisições"
        } else {
            do {
                let measurement = try await measure(with: .ookla)
                ooklaPausedUntil = nil
                return Outcome(measurement: measurement, fallbackNote: nil)
            } catch {
                let isRateLimit = (error as? RunnerError)?.isRateLimit == true
                if isRateLimit {
                    ooklaPausedUntil = Date().addingTimeInterval(Self.ooklaCooldown)
                }
                ooklaFailure = error.localizedDescription
                ooklaReason = isRateLimit ? "Ookla recusou por limite de requisições" : "Ookla indisponível"
            }
        }

        do {
            let measurement = try await measure(with: .libreSpeed)
            return Outcome(
                measurement: measurement,
                fallbackNote: "Fonte: librespeed-cli (fallback: \(ooklaReason))"
            )
        } catch {
            throw RunnerError.allSourcesFailed(primary: ooklaFailure, fallback: error.localizedDescription)
        }
    }

    private func measure(with source: Source) async throws -> Measurement {
        let data = try await Self.execute(source)
        let measurement: Measurement?
        switch source {
        case .ookla:
            measurement = try Self.parseOokla(from: data, tool: source.displayName).asMeasurement()
        case .libreSpeed:
            measurement = try Self.parseLibreSpeed(from: data, tool: source.displayName).asMeasurement()
        }
        guard let measurement else {
            throw RunnerError.invalidOutput(tool: source.displayName)
        }
        return measurement
    }

    // MARK: - Execução do processo

    private nonisolated static func locateBinary(for source: Source) -> String? {
        source.candidateBinaries.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    /// Roda o CLI da fonte com os argumentos dela e devolve o stdout.
    private nonisolated static func execute(_ source: Source) async throws -> Data {
        guard let binary = locateBinary(for: source) else {
            throw RunnerError.binaryNotFound(tool: source.displayName, installHint: source.installHint)
        }

        return try await withCheckedThrowingContinuation { continuation in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: binary)
            process.arguments = source.arguments

            let stdout = Pipe()
            let stderr = Pipe()
            process.standardOutput = stdout
            process.standardError = stderr

            process.terminationHandler = { finished in
                let outputData = stdout.fileHandleForReading.readDataToEndOfFile()
                if finished.terminationStatus == 0 {
                    continuation.resume(returning: outputData)
                } else {
                    let errorData = stderr.fileHandleForReading.readDataToEndOfFile()
                    // Junta stderr e stdout: a Ookla pode reportar o erro em qualquer um.
                    let errorText = [errorData, outputData]
                        .compactMap { String(data: $0, encoding: .utf8) }
                        .joined(separator: "\n")
                    continuation.resume(throwing: RunnerError.processFailed(
                        tool: source.displayName,
                        code: finished.terminationStatus,
                        output: errorText
                    ))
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

    // MARK: - Parsing

    /// Interpreta o stdout da Ookla. O CLI pode emitir múltiplas linhas JSON
    /// (logs e resultado); procura da última para a primeira a linha
    /// com `"type": "result"`.
    private static func parseOokla(from data: Data, tool: String) throws -> OoklaResult {
        let decoder = JSONDecoder()
        if let result = try? decoder.decode(OoklaResult.self, from: data), result.type == "result" {
            return result
        }

        guard let text = String(data: data, encoding: .utf8) else {
            throw RunnerError.invalidOutput(tool: tool)
        }
        for line in text.split(separator: "\n").reversed() {
            guard let lineData = line.data(using: .utf8),
                  let result = try? decoder.decode(OoklaResult.self, from: lineData),
                  result.type == "result" else {
                continue
            }
            return result
        }
        throw RunnerError.invalidOutput(tool: tool)
    }

    /// Interpreta o stdout do `librespeed-cli --json`: um array com um objeto
    /// por teste; usa o primeiro. Aceita também um objeto único, por robustez.
    private static func parseLibreSpeed(from data: Data, tool: String) throws -> LibreSpeedResult {
        let decoder = JSONDecoder()
        if let results = try? decoder.decode([LibreSpeedResult].self, from: data),
           let first = results.first {
            return first
        }
        if let single = try? decoder.decode(LibreSpeedResult.self, from: data) {
            return single
        }
        throw RunnerError.invalidOutput(tool: tool)
    }
}
