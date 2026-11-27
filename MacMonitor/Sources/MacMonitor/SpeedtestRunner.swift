import Foundation

/// Executa o speedtest CLI em loop assíncrono, persiste o resultado e
/// atualiza o `AppState`. O intervalo é relido das configurações a cada
/// ciclo, então mudanças aplicam sem reiniciar o app.
@MainActor
final class SpeedtestRunner {
    enum RunnerError: Error, LocalizedError {
        case binaryNotFound
        case processFailed(code: Int32, stderr: String)
        case invalidOutput

        var errorDescription: String? {
            switch self {
            case .binaryNotFound:
                return "speedtest CLI não encontrado. Instale com: brew tap teamookla/speedtest && brew install speedtest"
            case .processFailed(let code, let stderr):
                let detail = stderr.trimmingCharacters(in: .whitespacesAndNewlines)
                return "speedtest terminou com código \(code)" + (detail.isEmpty ? "" : ": \(detail)")
            case .invalidOutput:
                return "Saída do speedtest não pôde ser interpretada"
            }
        }
    }

    private let state: AppState
    private let store: MeasurementStore?
    private var loopTask: Task<Void, Never>?
    private var sleepTask: Task<Void, Never>?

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
            let data = try await Self.executeSpeedtest()
            let result = try Self.parseResult(from: data)
            guard var measurement = result.asMeasurement() else {
                throw RunnerError.invalidOutput
            }

            if let store {
                if let saved = try? await store.insert(measurement) {
                    measurement = saved
                }
                try? await store.purge(olderThanDays: SettingsStore.retentionDays)
            }

            state.lastMeasurement = measurement
            state.lastError = nil
        } catch {
            state.lastError = error.localizedDescription
        }
    }

    // MARK: - Execução do processo

    /// Caminhos candidatos do binário (Apple Silicon e Intel).
    private nonisolated static let candidateBinaries = [
        "/opt/homebrew/bin/speedtest",
        "/usr/local/bin/speedtest",
    ]

    private nonisolated static func locateBinary() -> String? {
        candidateBinaries.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    /// Roda `speedtest -f json --accept-license --accept-gdpr` e devolve o stdout.
    private nonisolated static func executeSpeedtest() async throws -> Data {
        guard let binary = locateBinary() else {
            throw RunnerError.binaryNotFound
        }

        return try await withCheckedThrowingContinuation { continuation in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: binary)
            process.arguments = ["-f", "json", "--accept-license", "--accept-gdpr"]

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
                    let errorText = String(data: errorData, encoding: .utf8)
                        ?? String(data: outputData, encoding: .utf8)
                        ?? ""
                    continuation.resume(throwing: RunnerError.processFailed(
                        code: finished.terminationStatus,
                        stderr: errorText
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

    /// Interpreta o stdout. O CLI pode emitir múltiplas linhas JSON
    /// (logs e resultado); procura da última para a primeira a linha
    /// com `"type": "result"`.
    private static func parseResult(from data: Data) throws -> SpeedtestResult {
        let decoder = JSONDecoder()
        if let result = try? decoder.decode(SpeedtestResult.self, from: data), result.type == "result" {
            return result
        }

        guard let text = String(data: data, encoding: .utf8) else {
            throw RunnerError.invalidOutput
        }
        for line in text.split(separator: "\n").reversed() {
            guard let lineData = line.data(using: .utf8),
                  let result = try? decoder.decode(SpeedtestResult.self, from: lineData),
                  result.type == "result" else {
                continue
            }
            return result
        }
        throw RunnerError.invalidOutput
    }
}
