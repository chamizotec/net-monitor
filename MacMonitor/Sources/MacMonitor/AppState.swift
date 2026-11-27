import Foundation
import Observation

/// Estado observável compartilhado entre o runner e as telas.
@MainActor
@Observable
final class AppState {
    /// Última medição concluída com sucesso (restaurada do banco ao iniciar).
    var lastMeasurement: Measurement?
    /// Indica que um teste está em andamento.
    var isTesting = false
    /// Mensagem do último erro; `nil` quando o último ciclo foi bem-sucedido.
    var lastError: String?
    /// Aviso de que a última medição veio do fallback (librespeed-cli) por
    /// indisponibilidade da Ookla; `nil` quando veio da fonte principal.
    var fallbackNote: String?

    // MARK: - Monitoramento SNMP (múltiplos dispositivos)

    /// Espelho da lista de dispositivos configurados (`SettingsStore.snmpDevices`),
    /// atualizado pelas Configurações e pelo poller para as telas observarem.
    var snmpDevices: [SNMPDevice] = []
    /// Estado de monitoramento por dispositivo (chave = `SNMPDevice.id`).
    var routerStates: [UUID: RouterDeviceState] = [:]
    /// `true` quando há ao menos um dispositivo habilitado e com credenciais
    /// configuradas (o poller está efetivamente coletando).
    var routerMonitoringActive = false

    // MARK: - Monitoramento da máquina (CPU, memória, disco)

    /// Amostra mais recente da máquina; `nil` até a primeira leitura.
    var systemSample: SystemSample?
    /// Janela em memória (~15 min) das amostras, para os gráficos em tempo real.
    var systemLive: [SystemSample] = []

    // MARK: - Título da Barra de Menus

    /// Título exibido na Barra de Menus, conforme o modo escolhido nas
    /// Configurações (ADR 0013).
    func menuBarTitle(for mode: MenuBarMode) -> String {
        switch mode {
        case .internet: return internetTitle
        case .machine: return machineTitle
        }
    }

    /// Formato: "↓ 245.3 ↑ 31.2 Mbps"; "…" durante o teste; "!" anexado em erro.
    private var internetTitle: String {
        if isTesting {
            return "…"
        }
        if let measurement = lastMeasurement {
            let base = String(
                format: "↓ %.1f ↑ %.1f Mbps",
                measurement.downloadMbps,
                measurement.uploadMbps
            )
            return lastError == nil ? base : base + " !"
        }
        return lastError == nil ? "MacMonitor" : "MacMonitor !"
    }

    /// Formato: "CPU 23% · MEM 61% · DSK 95%" (DSK = espaço usado do volume).
    private var machineTitle: String {
        guard let sample = systemSample else { return "MacMonitor" }
        return String(
            format: "CPU %.0f%% · MEM %.0f%% · DSK %.0f%%",
            sample.cpuPercent,
            sample.memoryUsedPercent,
            sample.diskUsedPercent
        )
    }
}

/// Estado de monitoramento de um dispositivo SNMP (alimentado pelo poller).
struct RouterDeviceState: Sendable {
    /// Informações do dispositivo (sysName, sysDescr, uptime).
    var info: RouterDeviceInfo?
    /// Estado mais recente de todas as interfaces (status, erros, descartes).
    var interfaces: [RouterInterfaceStatus] = []
    /// Janela em memória (~15 min) de amostras de taxa para o gráfico em tempo real.
    var liveSamples: [RouterRateSample] = []
    /// Horário do último poll bem-sucedido.
    var lastPoll: Date?
    /// Erro do último poll SNMP; `nil` quando bem-sucedido.
    var error: String?
}
