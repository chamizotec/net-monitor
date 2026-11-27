import Charts
import Combine
import SwiftUI

/// Janela "Máquina": valores atuais de CPU, memória e disco, gráficos em
/// tempo real (janela em memória do `SystemPoller`, ~15 min na resolução de
/// amostragem) e histórico agregado por minuto (SQLite, tabela
/// `system_metrics`) com seletor de período.
struct SystemView: View {
    enum HistoryPeriod: String, CaseIterable, Identifiable {
        case lastHour = "1h"
        case last24h = "24h"
        case last7d = "7 dias"

        var id: String { rawValue }

        var startDate: Date {
            let seconds: TimeInterval
            switch self {
            case .lastHour: seconds = 3_600
            case .last24h: seconds = 86_400
            case .last7d: seconds = 7 * 86_400
            }
            return Date().addingTimeInterval(-seconds)
        }
    }

    let state: AppState
    let store: MeasurementStore?

    @State private var historyPeriod: HistoryPeriod = .lastHour
    @State private var history: [SystemMetric] = []
    @State private var historyError: String?

    /// Recarrega o histórico quando um novo minuto agregado pode ter sido gravado.
    private let refreshTimer = Timer.publish(every: 60, on: .main, in: .common).autoconnect()

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                summaryCards
                realTimeSection
                historySection
            }
            .padding()
        }
        .frame(minWidth: 720, minHeight: 600)
        .task(id: historyPeriod.rawValue) {
            await loadHistory()
        }
        .onReceive(refreshTimer) { _ in
            Task { await loadHistory() }
        }
    }

    // MARK: - Cartões com os valores atuais

    private var summaryCards: some View {
        Group {
            if let sample = state.systemSample {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
                    card {
                        MetricRow(
                            title: "CPU",
                            value: Format.percent(sample.cpuPercent),
                            progress: sample.cpuPercent / 100,
                            tint: usageColor(sample.cpuPercent),
                            detail: String(
                                format: "Usuário %.0f%% · Sistema %.0f%% · %d núcleos",
                                sample.cpuUserPercent,
                                sample.cpuSystemPercent,
                                sample.perCorePercent.count
                            )
                        )
                    }
                    card {
                        MetricRow(
                            title: "Memória",
                            value: Format.percent(sample.memoryUsedPercent),
                            progress: sample.memoryUsedPercent / 100,
                            tint: sample.memoryPressure.color,
                            detail: "\(Format.memoryBytes(sample.memoryUsedBytes)) de \(Format.memoryBytes(sample.memoryTotalBytes))"
                                + " · apps \(Format.memoryBytes(sample.memoryAppBytes))"
                                + " · wired \(Format.memoryBytes(sample.memoryWiredBytes))"
                                + " · comprimida \(Format.memoryBytes(sample.memoryCompressedBytes))"
                                + " · swap \(Format.memoryBytes(sample.swapUsedBytes))"
                                + " · pressão \(sample.memoryPressure.label)"
                        )
                    }
                    card {
                        MetricRow(
                            title: "Disco (volume de inicialização)",
                            value: Format.percent(sample.diskUsedPercent),
                            progress: sample.diskUsedPercent / 100,
                            tint: usageColor(sample.diskUsedPercent),
                            detail: "\(Format.fileBytes(sample.diskUsedBytes)) de \(Format.fileBytes(sample.diskTotalBytes)) usados"
                                + " · \(Format.fileBytes(sample.diskTotalBytes &- sample.diskUsedBytes)) livres"
                        )
                    }
                    card {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("E/S de disco (todos os discos)")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                            Label(Format.rate(sample.diskReadBytesPerSecond), systemImage: "arrow.down.circle")
                                .font(.callout.weight(.semibold))
                                .monospacedDigit()
                            Label(Format.rate(sample.diskWriteBytesPerSecond), systemImage: "arrow.up.circle")
                                .font(.callout.weight(.semibold))
                                .monospacedDigit()
                            Text("Leitura e escrita desde a amostra anterior")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            } else {
                placeholder("Coletando amostras da máquina…")
            }
        }
    }

    private func card<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        content()
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 10))
    }

    // MARK: - Tempo real

    private var realTimeSection: some View {
        let live = state.systemLive
        return VStack(alignment: .leading, spacing: 12) {
            Text("Tempo real (últimos 15 min · atualização a cada \(SettingsStore.systemPollSeconds) s)")
                .font(.headline)

            if live.count < 2 {
                placeholder("Coletando amostras…")
            } else {
                chartBlock("CPU (%)") {
                    lineChart(
                        [ChartSeries(name: "CPU", color: .blue, points: live.map { ChartPoint(date: $0.timestamp, value: $0.cpuPercent) })],
                        yLabel: "%", yMax: 100
                    )
                }

                if let cores = live.last?.perCorePercent, !cores.isEmpty {
                    chartBlock("Uso por núcleo (%)") {
                        coreChart(cores.enumerated().map { CoreLoad(index: $0.offset + 1, value: $0.element) })
                    }
                }

                chartBlock("Memória usada (%)") {
                    lineChart(
                        [ChartSeries(name: "Memória", color: .purple, points: live.map { ChartPoint(date: $0.timestamp, value: $0.memoryUsedPercent) })],
                        yLabel: "%", yMax: 100
                    )
                }

                chartBlock("E/S de disco (MB/s)") {
                    lineChart(
                        [
                            ChartSeries(name: "Leitura", color: .blue, points: live.map { ChartPoint(date: $0.timestamp, value: $0.diskReadBytesPerSecond / 1_000_000) }),
                            ChartSeries(name: "Escrita", color: .orange, points: live.map { ChartPoint(date: $0.timestamp, value: $0.diskWriteBytesPerSecond / 1_000_000) }),
                        ],
                        yLabel: "MB/s", yMax: nil
                    )
                }
            }
        }
    }

    // MARK: - Histórico

    private var historySection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Histórico (média por minuto)")
                    .font(.headline)
                Spacer()
                Picker("Período", selection: $historyPeriod) {
                    ForEach(HistoryPeriod.allCases) { period in
                        Text(period.rawValue).tag(period)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 220)
            }

            if let historyError {
                placeholder("Erro ao carregar o histórico: \(historyError)")
            } else if history.count < 2 {
                placeholder("Ainda não há histórico agregado no período. Os dados são gravados a cada minuto.")
            } else {
                let rows = Self.downsampled(history)

                chartBlock("CPU (%)") {
                    lineChart(
                        [
                            ChartSeries(name: "Média", color: .blue, points: rows.map { ChartPoint(date: $0.timestamp, value: $0.cpuAvg) }),
                            ChartSeries(name: "Pico", color: .orange, points: rows.map { ChartPoint(date: $0.timestamp, value: $0.cpuMax) }),
                        ],
                        yLabel: "%", yMax: 100
                    )
                }

                chartBlock("Memória usada (%)") {
                    lineChart(
                        [ChartSeries(name: "Memória", color: .purple, points: rows.map { ChartPoint(date: $0.timestamp, value: $0.memoryUsedPercentAvg) })],
                        yLabel: "%", yMax: 100
                    )
                }

                chartBlock("E/S de disco (MB/s)") {
                    lineChart(
                        [
                            ChartSeries(name: "Leitura", color: .blue, points: rows.map { ChartPoint(date: $0.timestamp, value: $0.diskReadMBsAvg) }),
                            ChartSeries(name: "Escrita", color: .orange, points: rows.map { ChartPoint(date: $0.timestamp, value: $0.diskWriteMBsAvg) }),
                        ],
                        yLabel: "MB/s", yMax: nil
                    )
                }
            }
        }
    }

    // MARK: - Gráficos

    private struct ChartPoint: Identifiable {
        let date: Date
        let value: Double
        var id: Date { date }
    }

    private struct ChartSeries: Identifiable {
        let name: String
        let color: Color
        let points: [ChartPoint]
        var id: String { name }
    }

    private struct CoreLoad: Identifiable {
        let index: Int
        let value: Double
        var id: Int { index }
    }

    private func chartBlock<Content: View>(_ title: String, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
            content()
        }
    }

    /// Gráfico de linhas. `yMax` fixo (ex.: 100 para percentuais) ou `nil`
    /// para ajustar ao maior valor da série.
    private func lineChart(_ series: [ChartSeries], yLabel: String, yMax: Double?) -> some View {
        let observedMax = series.flatMap(\.points).map(\.value).max() ?? 1
        let upper = yMax ?? max(1, observedMax * 1.15)
        return Chart {
            ForEach(series) { item in
                ForEach(item.points) { point in
                    LineMark(
                        x: .value("Hora", point.date),
                        y: .value(yLabel, point.value),
                        series: .value("Série", item.name)
                    )
                    .foregroundStyle(by: .value("Série", item.name))
                }
            }
        }
        .chartForegroundStyleScale(domain: series.map(\.name), range: series.map(\.color))
        .chartYScale(domain: 0...upper)
        .chartYAxisLabel(yLabel)
        .chartLegend(series.count > 1 ? .visible : .hidden)
        .frame(height: 160)
    }

    private func coreChart(_ cores: [CoreLoad]) -> some View {
        Chart(cores) { core in
            BarMark(
                x: .value("Núcleo", "\(core.index)"),
                y: .value("%", core.value)
            )
            .foregroundStyle(usageColor(core.value))
        }
        .chartYScale(domain: 0...100)
        .chartYAxisLabel("%")
        .frame(height: 110)
    }

    private func placeholder(_ message: String) -> some View {
        Text(message)
            .font(.callout)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, minHeight: 100)
            .background(.quaternary.opacity(0.3), in: RoundedRectangle(cornerRadius: 10))
    }

    // MARK: - Dados

    private func loadHistory() async {
        guard let store else {
            history = []
            return
        }
        do {
            history = try await store.fetchSystemMetrics(since: historyPeriod.startDate)
            historyError = nil
        } catch {
            historyError = error.localizedDescription
        }
    }

    /// Reduz séries longas (24h = 1440 pontos, 7 dias = 10080) a no máximo
    /// ~`maxPoints` pontos, agrupando minutos consecutivos (média; pico = máximo).
    private static func downsampled(_ metrics: [SystemMetric], maxPoints: Int = 500) -> [SystemMetric] {
        guard metrics.count > maxPoints else { return metrics }
        let chunk = Int((Double(metrics.count) / Double(maxPoints)).rounded(.up))
        return stride(from: 0, to: metrics.count, by: chunk).map { start in
            let slice = Array(metrics[start..<min(start + chunk, metrics.count)])
            let count = Double(slice.count)
            func average(_ keyPath: KeyPath<SystemMetric, Double>) -> Double {
                slice.map { $0[keyPath: keyPath] }.reduce(0, +) / count
            }
            return SystemMetric(
                id: slice[0].id,
                timestamp: slice[0].timestamp,
                cpuAvg: average(\.cpuAvg),
                cpuMax: slice.map(\.cpuMax).max() ?? 0,
                memoryUsedPercentAvg: average(\.memoryUsedPercentAvg),
                memoryUsedBytesAvg: average(\.memoryUsedBytesAvg),
                swapUsedBytesAvg: average(\.swapUsedBytesAvg),
                diskUsedPercent: slice.last?.diskUsedPercent ?? 0,
                diskReadMBsAvg: average(\.diskReadMBsAvg),
                diskWriteMBsAvg: average(\.diskWriteMBsAvg)
            )
        }
    }
}
