import AppKit
import ServiceManagement
import SwiftUI

/// Conteúdo do menu da Barra de Menus.
struct MenuView: View {
    let state: AppState
    let runner: SpeedtestRunner

    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        Group {
            if let measurement = state.lastMeasurement {
                Text(String(
                    format: "↓ %.1f Mbps   ↑ %.1f Mbps",
                    measurement.downloadMbps,
                    measurement.uploadMbps
                ))
                Text(String(
                    format: "Ping %.1f ms · Jitter %.1f ms",
                    measurement.pingMs,
                    measurement.jitterMs
                ))
                if !measurement.serverName.isEmpty {
                    Text("Servidor: \(measurement.serverName)")
                }
                if !measurement.isp.isEmpty {
                    Text("ISP: \(measurement.isp)")
                }
                Text("Medido: \(measurement.timestamp.formatted(date: .abbreviated, time: .shortened))")
            } else if state.isTesting {
                Text("Medindo velocidade…")
            } else {
                Text("Nenhuma medição ainda")
            }

            if let error = state.lastError {
                Divider()
                Text("Erro: \(error)")
            }
        }

        Divider()

        Button(state.isTesting ? "Testando…" : "Testar agora") {
            runner.testNow()
        }
        .disabled(state.isTesting)

        Divider()

        Button("Histórico…") {
            openWindow(id: NetMonitorApp.historyWindowID)
            NSApp.activate(ignoringOtherApps: true)
        }

        Button("Roteador…") {
            openWindow(id: NetMonitorApp.routerWindowID)
            NSApp.activate(ignoringOtherApps: true)
        }

        Button("Configurações…") {
            openSettings()
            NSApp.activate(ignoringOtherApps: true)
        }

        Toggle("Iniciar no login", isOn: launchAtLoginBinding)

        Divider()

        Button("Sair") {
            NSApp.terminate(nil)
        }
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
                    NSLog("NetMonitor: falha ao alterar 'Iniciar no login': \(error)")
                }
            }
        )
    }
}
