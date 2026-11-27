import Charts
import SwiftUI

/// Janela de histórico: gráficos (Swift Charts) e tabela das medições.
struct HistoryView: View {
    enum Period: String, CaseIterable, Identifiable {
        case last24h = "24h"
        case last7d = "7 dias"
        case last30d = "30 dias"

        var id: String { rawValue }

        var startDate: Date {
            let days: Double
            switch self {
            case .last24h: days = 1
            case .last7d: days = 7
            case .last30d: days = 30
            }
            return Date().addingTimeInterval(-days * 86_400)
        }
    }

    let store: MeasurementStore?

    @State private var period: Period = .last24h
    @State private var measurements: [Measurement] = []
    @State private var loadError: String?

    var body: some View {
        VStack(spacing: 12) {
            Picker("Período", selection: $period) {
                ForEach(Period.allCases) { period in
                    Text(period.rawValue).tag(period)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding(.horizontal)
            .padding(.top, 12)

            if let loadError {
                ContentUnavailableView(
                    "Erro ao carregar o histórico",
                    systemImage: "exclamationmark.triangle",
                    description: Text(loadError)
                )
            } else if measurements.isEmpty {
                ContentUnavailableView(
                    "Sem medições no período",
                    systemImage: "chart.xyaxis.line",
                    description: Text("As medições aparecem aqui conforme o NetMonitor executa os testes.")
                )
            } else {
                content
            }
        }
        .toolbar {
            Button {
                Task { await load() }
            } label: {
                Label("Atualizar", systemImage: "arrow.clockwise")
            }
        }
        .task(id: period) {
            await load()
        }
        .frame(minWidth: 640, minHeight: 480)
    }

    private var content: some View {
        VSplitView {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    chartSection(title: "Velocidade (Mbps)") {
                        Chart(measurements) { measurement in
                            LineMark(
                                x: .value("Hora", measurement.timestamp),
                                y: .value("Mbps", measurement.downloadMbps),
                                series: .value("Tipo", "Download")
                            )
                            .foregroundStyle(by: .value("Tipo", "Download"))

                            LineMark(
                                x: .value("Hora", measurement.timestamp),
                                y: .value("Mbps", measurement.uploadMbps),
                                series: .value("Tipo", "Upload")
                            )
                            .foregroundStyle(by: .value("Tipo", "Upload"))
                        }
                        .chartForegroundStyleScale([
                            "Download": Color.blue,
                            "Upload": Color.green,
                        ])
                    }

                    chartSection(title: "Ping (ms)") {
                        Chart(measurements) { measurement in
                            LineMark(
                                x: .value("Hora", measurement.timestamp),
                                y: .value("ms", measurement.pingMs)
                            )
                            .foregroundStyle(.orange)
                        }
                    }
                }
                .padding()
            }
            .frame(minHeight: 300)

            measurementTable
                .frame(minHeight: 140)
        }
    }

    private func chartSection(title: String, @ViewBuilder chart: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.headline)
            chart()
                .frame(height: 180)
        }
    }

    /// Tabela com as medições mais recentes primeiro.
    private var measurementTable: some View {
        Table(Array(measurements.reversed())) {
            TableColumn("Data") { measurement in
                Text(measurement.timestamp.formatted(date: .abbreviated, time: .shortened))
            }
            TableColumn("Download (Mbps)") { measurement in
                Text(String(format: "%.1f", measurement.downloadMbps))
            }
            TableColumn("Upload (Mbps)") { measurement in
                Text(String(format: "%.1f", measurement.uploadMbps))
            }
            TableColumn("Ping (ms)") { measurement in
                Text(String(format: "%.1f", measurement.pingMs))
            }
            TableColumn("Jitter (ms)") { measurement in
                Text(String(format: "%.1f", measurement.jitterMs))
            }
            TableColumn("Perda (%)") { measurement in
                Text(String(format: "%.1f", measurement.packetLoss))
            }
            TableColumn("Servidor") { measurement in
                Text(measurement.serverName)
            }
            TableColumn("ISP") { measurement in
                Text(measurement.isp)
            }
        }
    }

    private func load() async {
        guard let store else {
            loadError = "Banco de dados indisponível"
            return
        }
        do {
            measurements = try await store.fetch(since: period.startDate)
            loadError = nil
        } catch {
            loadError = error.localizedDescription
        }
    }
}
