import AppKit
import Charts
import Combine
import SwiftUI

/// Janela "Roteador": seletor de dispositivo SNMP no topo, cabeçalho do
/// dispositivo selecionado, gráficos de tráfego em tempo real (janela em
/// memória do poller) e histórico agregado por minuto (SQLite, filtrado por
/// dispositivo), com seletor de interface e cartões de erros/descartes.
struct RouterView: View {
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

    @Environment(\.openSettings) private var openSettings

    @State private var selectedDeviceID: UUID?
    @State private var selectedInterface = ""
    @State private var historyPeriod: HistoryPeriod = .lastHour
    @State private var history: [RouterMetric] = []
    @State private var historyError: String?

    /// Recarrega o histórico quando um novo minuto agregado pode ter sido gravado.
    private let refreshTimer = Timer.publish(every: 60, on: .main, in: .common).autoconnect()

    private var devices: [SNMPDevice] {
        state.snmpDevices
    }

    private var selectedDevice: SNMPDevice? {
        devices.first { $0.id == selectedDeviceID }
    }

    private var deviceState: RouterDeviceState? {
        selectedDeviceID.flatMap { state.routerStates[$0] }
    }

    private var activeInterfaces: [RouterInterfaceStatus] {
        (deviceState?.interfaces ?? []).filter(\.isUp)
    }

    private var liveSamples: [RouterRateSample] {
        (deviceState?.liveSamples ?? []).filter { $0.interfaceName == selectedInterface }
    }

    private var selectedStatus: RouterInterfaceStatus? {
        deviceState?.interfaces.first { $0.name == selectedInterface }
    }

    var body: some View {
        Group {
            if devices.isEmpty {
                notConfigured
            } else {
                dashboard
            }
        }
        .frame(minWidth: 720, minHeight: 600)
        .onAppear {
            syncDeviceSelection()
            syncInterfaceSelection()
        }
        .onChange(of: devices) { _, _ in syncDeviceSelection() }
        .onChange(of: deviceState?.interfaces ?? []) { _, _ in syncInterfaceSelection() }
        .task(id: "\(historyPeriod.rawValue)|\(selectedDeviceID?.uuidString ?? "")|\(selectedInterface)") {
            await loadHistory()
        }
        .onReceive(refreshTimer) { _ in
            Task { await loadHistory() }
        }
    }

    // MARK: - Estado "não configurado"

    private var notConfigured: some View {
        ContentUnavailableView {
            Label("Nenhum dispositivo SNMP configurado", systemImage: "wifi.router")
        } description: {
            Text("Adicione os roteadores, modems e o switch da sua rede na aba Dispositivos SNMP das Configurações, com as credenciais SNMPv3 de cada um.")
        } actions: {
            Button("Abrir Configurações…") {
                openSettings()
                NSApp.activate(ignoringOtherApps: true)
            }
        }
    }

    // MARK: - Painel

    private var dashboard: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                devicePicker

                if let device = selectedDevice, !device.enabled {
                    infoBanner("O monitoramento deste dispositivo está desabilitado. Habilite-o na aba Dispositivos SNMP das Configurações.")
                }

                header

                if let error = deviceState?.error {
                    errorBanner(error)
                }

                if activeInterfaces.isEmpty {
                    ContentUnavailableView(
                        "Aguardando dados do dispositivo",
                        systemImage: "antenna.radiowaves.left.and.right",
                        description: Text("As interfaces ativas aparecem aqui após o primeiro poll bem-sucedido.")
                    )
                    .frame(maxWidth: .infinity)
                } else {
                    interfacePicker
                    realTimeSection
                    historySection
                    countersSection
                }
            }
            .padding()
        }
    }

    // MARK: - Seletor de dispositivo

    private var devicePicker: some View {
        Picker("Dispositivo", selection: $selectedDeviceID) {
            ForEach(devices) { device in
                Text(deviceLabel(device)).tag(Optional(device.id))
            }
        }
        .pickerStyle(.menu)
        .frame(maxWidth: 360, alignment: .leading)
    }

    private func deviceLabel(_ device: SNMPDevice) -> String {
        let base = device.name.isEmpty ? device.host : "\(device.name) — \(device.host)"
        return device.enabled ? base : "\(base) (desabilitado)"
    }

    // MARK: - Cabeçalho do dispositivo

    private var header: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "wifi.router")
                .font(.system(size: 32))
                .foregroundStyle(.tint)

            VStack(alignment: .leading, spacing: 4) {
                if let info = deviceState?.info {
                    Text(info.sysName.isEmpty ? (selectedDevice?.displayName ?? "Dispositivo") : info.sysName)
                        .font(.title2.bold())
                    if !info.sysDescr.isEmpty {
                        Text(info.sysDescr)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                            .help(info.sysDescr)
                    }
                    Text("Uptime: \(info.formattedUptime)")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                } else {
                    Text("Conectando a \(selectedDevice?.displayName ?? "dispositivo")…")
                        .font(.title2.bold())
                    Text(selectedDevice?.host ?? "")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }

            Spacer()

            VStack(alignment: .trailing, spacing: 4) {
                HStack(spacing: 6) {
                    Circle()
                        .fill(deviceState?.error == nil ? Color.green : Color.red)
                        .frame(width: 9, height: 9)
                    Text(deviceState?.error == nil ? "Conectado" : "Erro de conexão")
                        .font(.callout)
                }
                if let lastPoll = deviceState?.lastPoll {
                    Text("Última coleta: \(lastPoll.formatted(date: .omitted, time: .standard))")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding()
        .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 10))
    }

    private func errorBanner(_ message: String) -> some View {
        Label(message, systemImage: "exclamationmark.triangle.fill")
            .font(.callout)
            .foregroundStyle(.orange)
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
    }

    private func infoBanner(_ message: String) -> some View {
        Label(message, systemImage: "pause.circle.fill")
            .font(.callout)
            .foregroundStyle(.secondary)
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 8))
    }

    // MARK: - Seletor de interface (apenas ativas)

    private var interfacePicker: some View {
        Picker("Interface", selection: $selectedInterface) {
            ForEach(activeInterfaces) { interface in
                Text(interfaceLabel(interface)).tag(interface.name)
            }
        }
        .pickerStyle(.menu)
        .frame(maxWidth: 320, alignment: .leading)
    }

    private func interfaceLabel(_ interface: RouterInterfaceStatus) -> String {
        interface.highSpeedMbps > 0
            ? "\(interface.name) — \(interface.highSpeedMbps) Mbps"
            : interface.name
    }

    // MARK: - Tempo real

    private var realTimeSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Tráfego em tempo real (últimos 15 min)")
                .font(.headline)

            if liveSamples.count < 2 {
                placeholder("Coletando amostras…")
            } else {
                trafficChart(
                    points: liveSamples.map {
                        TrafficPoint(timestamp: $0.timestamp, inMbps: $0.inMbps, outMbps: $0.outMbps)
                    }
                )
            }
        }
    }

    // MARK: - Histórico

    private var historySection: some View {
        VStack(alignment: .leading, spacing: 6) {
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
                placeholder("Ainda não há histórico agregado para esta interface no período.")
            } else {
                trafficChart(
                    points: history.map {
                        TrafficPoint(timestamp: $0.timestamp, inMbps: $0.inMbpsAvg, outMbps: $0.outMbpsAvg)
                    }
                )
            }
        }
    }

    // MARK: - Cartões de erros/descartes

    private var countersSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Erros e descartes acumulados — \(selectedInterface)")
                .font(.headline)

            if let status = selectedStatus {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 4), spacing: 12) {
                    statCard(title: "Erros RX", value: status.inErrors, icon: "arrow.down.circle")
                    statCard(title: "Erros TX", value: status.outErrors, icon: "arrow.up.circle")
                    statCard(title: "Descartes RX", value: status.inDiscards, icon: "trash.circle")
                    statCard(title: "Descartes TX", value: status.outDiscards, icon: "trash.circle.fill")
                }
            }
        }
    }

    private func statCard(title: String, value: UInt64, icon: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(title, systemImage: icon)
                .font(.callout)
                .foregroundStyle(.secondary)
            Text("\(value)")
                .font(.title2.bold())
                .monospacedDigit()
                .foregroundStyle(value == 0 ? Color.primary : Color.orange)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 10))
    }

    // MARK: - Gráfico de tráfego (compartilhado entre tempo real e histórico)

    private struct TrafficPoint: Identifiable {
        let id = UUID()
        var timestamp: Date
        var inMbps: Double
        var outMbps: Double
    }

    private func trafficChart(points: [TrafficPoint]) -> some View {
        Chart(points) { point in
            LineMark(
                x: .value("Hora", point.timestamp),
                y: .value("Mbps", point.inMbps),
                series: .value("Tipo", "Download")
            )
            .foregroundStyle(by: .value("Tipo", "Download"))

            LineMark(
                x: .value("Hora", point.timestamp),
                y: .value("Mbps", point.outMbps),
                series: .value("Tipo", "Upload")
            )
            .foregroundStyle(by: .value("Tipo", "Upload"))
        }
        .chartForegroundStyleScale([
            "Download": Color.blue,
            "Upload": Color.green,
        ])
        .chartYAxisLabel("Mbps")
        .frame(height: 200)
    }

    private func placeholder(_ message: String) -> some View {
        Text(message)
            .font(.callout)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, minHeight: 120)
            .background(.quaternary.opacity(0.3), in: RoundedRectangle(cornerRadius: 10))
    }

    // MARK: - Dados

    /// Mantém um dispositivo selecionado conforme a lista muda
    /// (prefere os habilitados).
    private func syncDeviceSelection() {
        guard !devices.contains(where: { $0.id == selectedDeviceID }) else { return }
        selectedDeviceID = (devices.first(where: \.enabled) ?? devices.first)?.id
    }

    /// Mantém uma interface ativa selecionada conforme a lista muda.
    private func syncInterfaceSelection() {
        let active = activeInterfaces
        guard !active.contains(where: { $0.name == selectedInterface }) else { return }
        selectedInterface = active.first?.name ?? ""
    }

    private func loadHistory() async {
        guard let store, let device = selectedDevice, !selectedInterface.isEmpty else {
            history = []
            return
        }
        do {
            history = try await store.fetchRouterMetrics(
                since: historyPeriod.startDate,
                deviceID: device.metricsID,
                interface: selectedInterface
            )
            historyError = nil
        } catch {
            historyError = error.localizedDescription
        }
    }
}
