import Foundation

/// Faz polling SNMPv3 dos dispositivos configurados em um único loop
/// assíncrono (mesmo padrão do `SpeedtestRunner`). A cada ciclo, consulta
/// todos os dispositivos habilitados em paralelo (TaskGroup); a falha de um
/// dispositivo vira erro só no estado dele, sem afetar os demais nem o
/// speedtest.
///
/// Por dispositivo: calcula taxas pelo delta dos contadores de 64 bits,
/// mantém janela em memória (~15 min) para os gráficos em tempo real e
/// grava médias agregadas por minuto na tabela `router_metrics`
/// (coluna `device_id`).
@MainActor
final class RouterPoller {
    /// Duração da janela de amostras em memória (gráfico em tempo real).
    private static let liveWindow: TimeInterval = 15 * 60

    private let state: AppState
    private let store: MeasurementStore?
    private var loopTask: Task<Void, Never>?

    /// Acumulador da agregação por minuto, por nome de interface.
    private struct MinuteBucket {
        var sumInMbps = 0.0
        var sumOutMbps = 0.0
        var sampleCount = 0
        var inErrors: Int64 = 0
        var outErrors: Int64 = 0
        var inDiscards: Int64 = 0
        var outDiscards: Int64 = 0
    }

    /// Estado interno de cálculo de um dispositivo (base dos deltas e
    /// agregação por minuto em andamento).
    private struct DeviceContext {
        /// Última leitura por índice de interface, base para os deltas.
        var previous: [Int: (counters: RouterInterfaceCounters, date: Date)] = [:]
        var minuteStart: Date?
        var minuteBuckets: [String: MinuteBucket] = [:]
    }

    private var contexts: [UUID: DeviceContext] = [:]

    init(state: AppState, store: MeasurementStore?) {
        self.state = state
        self.store = store
    }

    /// Inicia o loop (idempotente). A lista de dispositivos e o intervalo
    /// são relidos a cada ciclo, então mudanças aplicam sem reiniciar.
    func start() {
        guard loopTask == nil else { return }
        loopTask = Task { [weak self] in
            while let self, !Task.isCancelled {
                await self.tick()
                try? await Task.sleep(for: .seconds(max(SettingsStore.snmpPollSeconds, 2)))
            }
        }
    }

    private func tick() async {
        let devices = SettingsStore.snmpDevices
        state.snmpDevices = devices

        // Descarta estado de dispositivos removidos da lista.
        let knownIDs = Set(devices.map(\.id))
        contexts = contexts.filter { knownIDs.contains($0.key) }
        state.routerStates = state.routerStates.filter { knownIDs.contains($0.key) }

        // Dispositivos efetivamente consultáveis neste ciclo.
        // A leitura do Keychain roda fora da thread principal: se o macOS
        // exibir o diálogo de autorização, só este poller espera, sem
        // congelar a Barra de Menus nem o monitoramento da máquina.
        let enabledDevices = devices.filter(\.enabled)
        let configs = await Task.detached {
            enabledDevices.map { (device: $0, config: $0.connectionConfig()) }
        }.value

        var active: [(device: SNMPDevice, config: RouterSNMPConfig)] = []
        for (device, config) in configs {
            if config.isConfigured {
                active.append((device, config))
            } else {
                // Reinicia a base de deltas; ao reconfigurar, começa do zero.
                contexts[device.id] = nil
            }
        }
        for device in devices where !device.enabled {
            contexts[device.id] = nil
        }

        state.routerMonitoringActive = !active.isEmpty
        guard !active.isEmpty else { return }

        // Coleta em paralelo; cada resultado é isolado por dispositivo.
        typealias PollResult = Result<(RouterDeviceInfo, [RouterInterfaceCounters]), Error>
        let results = await withTaskGroup(
            of: (UUID, PollResult).self,
            returning: [UUID: PollResult].self
        ) { group in
            for (device, config) in active {
                group.addTask {
                    do {
                        let info = try await SNMPClient.systemInfo(config: config)
                        let counters = try await SNMPClient.interfaceCounters(config: config)
                        return (device.id, .success((info, counters)))
                    } catch {
                        return (device.id, .failure(error))
                    }
                }
            }
            var collected: [UUID: PollResult] = [:]
            for await (id, result) in group {
                collected[id] = result
            }
            return collected
        }

        let now = Date()
        for (device, _) in active {
            guard let result = results[device.id] else { continue }
            var deviceState = state.routerStates[device.id] ?? RouterDeviceState()
            switch result {
            case .success(let (info, counters)):
                deviceState.info = info
                process(counters: counters, device: device, deviceState: &deviceState, at: now)
                deviceState.lastPoll = now
                deviceState.error = nil
            case .failure(let error):
                deviceState.error = error.localizedDescription
            }
            state.routerStates[device.id] = deviceState
        }
    }

    /// Calcula taxas e deltas de um dispositivo, atualiza o estado dele e
    /// alimenta a agregação por minuto.
    private func process(
        counters: [RouterInterfaceCounters],
        device: SNMPDevice,
        deviceState: inout RouterDeviceState,
        at now: Date
    ) {
        var context = contexts[device.id] ?? DeviceContext()

        // Fecha o minuto anterior antes de acumular amostras do minuto atual.
        let bucketStart = Self.minuteFloor(now)
        if let minuteStart = context.minuteStart, minuteStart != bucketStart {
            flushMinute(buckets: context.minuteBuckets, startingAt: minuteStart, deviceID: device.metricsID)
            context.minuteBuckets = [:]
        }
        context.minuteStart = bucketStart

        var statuses: [RouterInterfaceStatus] = []
        var newSamples: [RouterRateSample] = []

        for counter in counters.sorted(by: { $0.index < $1.index }) {
            statuses.append(RouterInterfaceStatus(counters: counter))
            defer { context.previous[counter.index] = (counter, now) }

            guard counter.isUp, let (old, oldDate) = context.previous[counter.index] else { continue }
            let elapsed = now.timeIntervalSince(oldDate)
            // Delta negativo indica reinício do dispositivo (contadores zerados);
            // descarta a amostra e usa a leitura atual como nova base.
            guard elapsed > 0.5,
                  counter.inOctets >= old.inOctets,
                  counter.outOctets >= old.outOctets else { continue }

            let inMbps = Double(counter.inOctets - old.inOctets) * 8 / elapsed / 1_000_000
            let outMbps = Double(counter.outOctets - old.outOctets) * 8 / elapsed / 1_000_000
            newSamples.append(RouterRateSample(
                timestamp: now,
                interfaceName: counter.displayName,
                inMbps: inMbps,
                outMbps: outMbps
            ))

            var bucket = context.minuteBuckets[counter.displayName] ?? MinuteBucket()
            bucket.sumInMbps += inMbps
            bucket.sumOutMbps += outMbps
            bucket.sampleCount += 1
            bucket.inErrors += Self.delta(counter.inErrors, old.inErrors)
            bucket.outErrors += Self.delta(counter.outErrors, old.outErrors)
            bucket.inDiscards += Self.delta(counter.inDiscards, old.inDiscards)
            bucket.outDiscards += Self.delta(counter.outDiscards, old.outDiscards)
            context.minuteBuckets[counter.displayName] = bucket
        }

        contexts[device.id] = context
        deviceState.interfaces = statuses

        var samples = deviceState.liveSamples
        samples.append(contentsOf: newSamples)
        let cutoff = now.addingTimeInterval(-Self.liveWindow)
        samples.removeAll { $0.timestamp < cutoff }
        deviceState.liveSamples = samples
    }

    /// Grava as médias do minuto fechado de um dispositivo no SQLite e
    /// aplica a retenção.
    private func flushMinute(buckets: [String: MinuteBucket], startingAt start: Date, deviceID: String) {
        let rows = buckets.compactMap { name, bucket -> RouterMetric? in
            guard bucket.sampleCount > 0 else { return nil }
            return RouterMetric(
                id: 0,
                timestamp: start,
                deviceID: deviceID,
                interfaceName: name,
                inMbpsAvg: bucket.sumInMbps / Double(bucket.sampleCount),
                outMbpsAvg: bucket.sumOutMbps / Double(bucket.sampleCount),
                inErrors: bucket.inErrors,
                outErrors: bucket.outErrors,
                inDiscards: bucket.inDiscards,
                outDiscards: bucket.outDiscards
            )
        }

        guard !rows.isEmpty, let store else { return }
        Task {
            try? await store.insertRouterMetrics(rows)
            try? await store.purgeRouterMetrics(olderThanDays: SettingsStore.retentionDays)
        }
    }

    private static func minuteFloor(_ date: Date) -> Date {
        Date(timeIntervalSince1970: (date.timeIntervalSince1970 / 60).rounded(.down) * 60)
    }

    /// Delta de contadores acumulados, protegido contra reset (vira 0).
    private static func delta(_ new: UInt64, _ old: UInt64) -> Int64 {
        guard new >= old else { return 0 }
        return Int64(clamping: new - old)
    }
}
