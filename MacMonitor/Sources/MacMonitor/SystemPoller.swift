import Foundation

/// Amostra CPU, memória e disco da máquina em um loop assíncrono (mesmo
/// padrão do `RouterPoller`). O intervalo (mínimo 1 s) é relido a cada ciclo,
/// então mudanças aplicam sem reiniciar o app.
///
/// A cada amostra atualiza o `AppState` (valor atual e janela em memória de
/// ~15 min para os gráficos em tempo real). A cada minuto fechado grava a
/// média agregada na tabela `system_metrics` e aplica a retenção. A amostragem
/// roda sempre, independentemente do que a Barra de Menus exibe (ADR 0013).
@MainActor
final class SystemPoller {
    /// Duração da janela de amostras em memória (gráfico em tempo real).
    private static let liveWindow: TimeInterval = 15 * 60

    private let state: AppState
    private let store: MeasurementStore?
    private let sampler = SystemSampler()
    private var loopTask: Task<Void, Never>?

    /// Acumulador da agregação por minuto.
    private struct MinuteBucket {
        var count = 0
        var sumCPU = 0.0
        var maxCPU = 0.0
        var sumMemoryPercent = 0.0
        var sumMemoryBytes = 0.0
        var sumSwapBytes = 0.0
        var sumReadBytesPerSecond = 0.0
        var sumWriteBytesPerSecond = 0.0
        var lastDiskPercent = 0.0
    }

    private var minuteStart: Date?
    private var bucket = MinuteBucket()

    init(state: AppState, store: MeasurementStore?) {
        self.state = state
        self.store = store
    }

    /// Inicia o loop (idempotente).
    func start() {
        guard loopTask == nil else { return }
        loopTask = Task { [weak self] in
            guard let self else { return }
            // A primeira leitura só cria a base dos deltas (CPU e disco);
            // a seguinte, 1 s depois, já traz valores reais.
            _ = await self.sampler.sample()
            try? await Task.sleep(for: .seconds(1))

            while !Task.isCancelled {
                await self.tick()
                try? await Task.sleep(for: .seconds(max(SettingsStore.systemPollSeconds, 1)))
            }
        }
    }

    private func tick() async {
        let sample = await sampler.sample()
        state.systemSample = sample
        state.systemLive.append(sample)

        let cutoff = sample.timestamp.addingTimeInterval(-Self.liveWindow)
        if let firstValid = state.systemLive.firstIndex(where: { $0.timestamp >= cutoff }), firstValid > 0 {
            state.systemLive.removeFirst(firstValid)
        }

        accumulate(sample)
    }

    // MARK: - Agregação por minuto

    private func accumulate(_ sample: SystemSample) {
        let start = Self.minuteFloor(sample.timestamp)
        if let current = minuteStart, current != start {
            flushMinute(startingAt: current)
            bucket = MinuteBucket()
        }
        minuteStart = start

        bucket.count += 1
        bucket.sumCPU += sample.cpuPercent
        bucket.maxCPU = max(bucket.maxCPU, sample.cpuPercent)
        bucket.sumMemoryPercent += sample.memoryUsedPercent
        bucket.sumMemoryBytes += Double(sample.memoryUsedBytes)
        bucket.sumSwapBytes += Double(sample.swapUsedBytes)
        bucket.sumReadBytesPerSecond += sample.diskReadBytesPerSecond
        bucket.sumWriteBytesPerSecond += sample.diskWriteBytesPerSecond
        bucket.lastDiskPercent = sample.diskUsedPercent
    }

    /// Grava a média do minuto fechado no SQLite e aplica a retenção.
    private func flushMinute(startingAt start: Date) {
        guard bucket.count > 0, let store else { return }
        let count = Double(bucket.count)
        let metric = SystemMetric(
            id: 0,
            timestamp: start,
            cpuAvg: bucket.sumCPU / count,
            cpuMax: bucket.maxCPU,
            memoryUsedPercentAvg: bucket.sumMemoryPercent / count,
            memoryUsedBytesAvg: bucket.sumMemoryBytes / count,
            swapUsedBytesAvg: bucket.sumSwapBytes / count,
            diskUsedPercent: bucket.lastDiskPercent,
            diskReadMBsAvg: bucket.sumReadBytesPerSecond / count / 1_000_000,
            diskWriteMBsAvg: bucket.sumWriteBytesPerSecond / count / 1_000_000
        )
        Task {
            try? await store.insertSystemMetric(metric)
            try? await store.purgeSystemMetrics(olderThanDays: SettingsStore.retentionDays)
        }
    }

    private static func minuteFloor(_ date: Date) -> Date {
        Date(timeIntervalSince1970: (date.timeIntervalSince1970 / 60).rounded(.down) * 60)
    }
}
