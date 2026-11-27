import AppKit
import ServiceManagement
import SwiftUI

/// Painel aberto ao clicar no item da Barra de Menus (estilo janela, que
/// atualiza ao vivo enquanto aberto — ADR 0013). Mostra sempre todas as
/// informações atuais (internet, máquina e roteadores), independentemente do
/// que a Barra de Menus exibe, e os atalhos para históricos e configurações.
struct MenuView: View {
    let state: AppState
    let runner: SpeedtestRunner

    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            internetSection
            Divider()
            machineSection
            if state.routerMonitoringActive {
                Divider()
                routerSection
            }
            Divider()
            actions
        }
        .padding(14)
        .frame(width: 340)
    }

    // MARK: - Internet

    private var internetSection: some View {
        VStack(alignment: .leading, spacing: 4) {
            sectionHeader("Internet", systemImage: "wifi")

            if let measurement = state.lastMeasurement {
                HStack {
                    Text(String(format: "↓ %.1f Mbps", measurement.downloadMbps))
                    Spacer()
                    Text(String(format: "↑ %.1f Mbps", measurement.uploadMbps))
                }
                .font(.title3.weight(.semibold))
                .monospacedDigit()

                Text(String(
                    format: "Ping %.1f ms · Jitter %.1f ms",
                    measurement.pingMs,
                    measurement.jitterMs
                ))
                .font(.callout)
                .foregroundStyle(.secondary)

                if !measurement.serverName.isEmpty {
                    detailLine("Servidor: \(measurement.serverName)")
                }
                if !measurement.isp.isEmpty {
                    detailLine("ISP: \(measurement.isp)")
                }
                detailLine("Medido: \(measurement.timestamp.formatted(date: .abbreviated, time: .shortened))")
                if let note = state.fallbackNote {
                    detailLine(note)
                }
            } else if !state.isTesting {
                detailLine("Nenhuma medição ainda")
            }

            if state.isTesting {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text("Medindo velocidade…")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }

            if let error = state.lastError {
                Text("Erro: \(error)")
                    .font(.footnote)
                    .foregroundStyle(.orange)
                    .lineLimit(4)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: - Máquina

    private var machineSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionHeader("Máquina", systemImage: "cpu")

            if let sample = state.systemSample {
                MetricRow(
                    title: "CPU",
                    value: Format.percent(sample.cpuPercent),
                    progress: sample.cpuPercent / 100,
                    tint: usageColor(sample.cpuPercent),
                    detail: String(
                        format: "Usuário %.0f%% · Sistema %.0f%%",
                        sample.cpuUserPercent,
                        sample.cpuSystemPercent
                    )
                )
                MetricRow(
                    title: "Memória",
                    value: Format.percent(sample.memoryUsedPercent),
                    progress: sample.memoryUsedPercent / 100,
                    tint: sample.memoryPressure.color,
                    detail: "\(Format.memoryBytes(sample.memoryUsedBytes)) de \(Format.memoryBytes(sample.memoryTotalBytes))"
                        + " · pressão \(sample.memoryPressure.label)"
                        + " · swap \(Format.memoryBytes(sample.swapUsedBytes))"
                )
                MetricRow(
                    title: "Disco",
                    value: Format.percent(sample.diskUsedPercent),
                    progress: sample.diskUsedPercent / 100,
                    tint: usageColor(sample.diskUsedPercent),
                    detail: "\(Format.fileBytes(sample.diskUsedBytes)) de \(Format.fileBytes(sample.diskTotalBytes)) usados"
                )
                HStack {
                    Text("E/S de disco")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text("Leitura \(Format.rate(sample.diskReadBytesPerSecond)) · Escrita \(Format.rate(sample.diskWriteBytesPerSecond))")
                        .font(.footnote)
                        .monospacedDigit()
                }
            } else {
                detailLine("Coletando…")
            }
        }
    }

    // MARK: - Roteadores

    private var routerSection: some View {
        VStack(alignment: .leading, spacing: 4) {
            sectionHeader("Roteadores", systemImage: "wifi.router")

            ForEach(state.snmpDevices.filter(\.enabled)) { device in
                let summary = routerSummary(for: device)
                HStack(spacing: 6) {
                    Circle()
                        .fill(summary.isError ? Color.red : Color.green)
                        .frame(width: 8, height: 8)
                    Text(device.displayName)
                        .font(.callout)
                        .lineLimit(1)
                    Spacer()
                    Text(summary.text)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
            }
        }
    }

    /// Resumo do dispositivo: taxa atual da interface mais ativa, ou o estado.
    private func routerSummary(for device: SNMPDevice) -> (text: String, isError: Bool) {
        guard let deviceState = state.routerStates[device.id] else {
            return ("aguardando…", false)
        }
        if deviceState.error != nil {
            return ("sem resposta", true)
        }
        guard let latestTime = deviceState.liveSamples.last?.timestamp else {
            return ("aguardando…", false)
        }
        let latest = deviceState.liveSamples.filter { $0.timestamp == latestTime }
        guard let busiest = latest.max(by: { $0.inMbps + $0.outMbps < $1.inMbps + $1.outMbps }) else {
            return ("aguardando…", false)
        }
        return (String(format: "↓ %.1f ↑ %.1f Mbps", busiest.inMbps, busiest.outMbps), false)
    }

    // MARK: - Ações

    private var actions: some View {
        VStack(alignment: .leading, spacing: 2) {
            Button {
                runner.testNow()
            } label: {
                Label(state.isTesting ? "Testando…" : "Testar internet agora", systemImage: "arrow.clockwise")
            }
            .buttonStyle(RowButtonStyle())
            .disabled(state.isTesting)

            Button {
                openWindow(id: MacMonitorApp.historyWindowID)
                NSApp.activate(ignoringOtherApps: true)
            } label: {
                Label("Histórico de internet…", systemImage: "chart.xyaxis.line")
            }
            .buttonStyle(RowButtonStyle())

            Button {
                openWindow(id: MacMonitorApp.systemWindowID)
                NSApp.activate(ignoringOtherApps: true)
            } label: {
                Label("Máquina: tempo real e histórico…", systemImage: "cpu")
            }
            .buttonStyle(RowButtonStyle())

            Button {
                openWindow(id: MacMonitorApp.routerWindowID)
                NSApp.activate(ignoringOtherApps: true)
            } label: {
                Label("Roteador…", systemImage: "wifi.router")
            }
            .buttonStyle(RowButtonStyle())

            Button {
                openSettings()
                NSApp.activate(ignoringOtherApps: true)
            } label: {
                Label("Configurações…", systemImage: "gearshape")
            }
            .buttonStyle(RowButtonStyle())

            Toggle("Iniciar no login", isOn: launchAtLoginBinding)
                .toggleStyle(.checkbox)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)

            Divider().padding(.vertical, 2)

            Button {
                NSApp.terminate(nil)
            } label: {
                Label("Sair", systemImage: "power")
            }
            .buttonStyle(RowButtonStyle())
        }
    }

    // MARK: - Auxiliares

    private func sectionHeader(_ title: String, systemImage: String) -> some View {
        Label(title, systemImage: systemImage)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.secondary)
            .textCase(.uppercase)
    }

    private func detailLine(_ text: String) -> some View {
        Text(text)
            .font(.footnote)
            .foregroundStyle(.secondary)
            .lineLimit(2)
            .fixedSize(horizontal: false, vertical: true)
    }

    /// Liga/desliga o login item via SMAppService. Só funciona quando o app
    /// roda a partir de um bundle instalado; em desenvolvimento a chamada
    /// falha silenciosamente e o estado volta a refletir a realidade.
    private var launchAtLoginBinding: Binding<Bool> {
        Binding(
            get: { SMAppService.mainApp.status == .enabled },
            set: { enable in
                do {
                    if enable {
                        try SMAppService.mainApp.register()
                    } else {
                        try SMAppService.mainApp.unregister()
                    }
                } catch {
                    NSLog("MacMonitor: falha ao alterar 'Iniciar no login': \(error)")
                }
            }
        )
    }
}

/// Estilo de botão em linha cheia com destaque ao passar o mouse, como um
/// item de menu, para o painel em estilo janela.
private struct RowButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        RowBody(configuration: configuration)
    }

    private struct RowBody: View {
        let configuration: ButtonStyle.Configuration

        @State private var hovering = false
        @Environment(\.isEnabled) private var isEnabled

        var body: some View {
            configuration.label
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(
                    RoundedRectangle(cornerRadius: 6)
                        .fill(highlight)
                )
                .opacity(isEnabled ? 1 : 0.5)
                .contentShape(Rectangle())
                .onHover { hovering = $0 }
        }

        private var highlight: Color {
            guard isEnabled else { return .clear }
            if configuration.isPressed { return Color.accentColor.opacity(0.3) }
            return hovering ? Color.accentColor.opacity(0.18) : .clear
        }
    }
}
