import AppKit
import SwiftUI

/// Dependências compartilhadas do app, criadas uma única vez.
@MainActor
final class AppShared {
    static let shared = AppShared()

    let state: AppState
    let store: MeasurementStore?
    let runner: SpeedtestRunner
    let routerPoller: RouterPoller
    let systemPoller: SystemPoller

    private init() {
        // Primeiro: traz dados e preferências do NetMonitor (nome anterior).
        LegacyMigration.migrateIfNeeded()
        // A migração da config antiga roda antes de registerDefaults para
        // detectar apenas valores realmente persistidos pelo modelo antigo.
        SettingsStore.migrateLegacySNMPConfigIfNeeded()
        SettingsStore.registerDefaults()
        state = AppState()
        state.snmpDevices = SettingsStore.snmpDevices
        store = try? MeasurementStore(legacyDeviceID: SettingsStore.snmpLegacyDeviceID)
        runner = SpeedtestRunner(state: state, store: store)
        routerPoller = RouterPoller(state: state, store: store)
        systemPoller = SystemPoller(state: state, store: store)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        // Garante comportamento de app de Barra de Menus mesmo quando
        // executado fora do bundle (ex.: swift run em desenvolvimento).
        if NSApp.activationPolicy() != .accessory {
            NSApp.setActivationPolicy(.accessory)
        }
    }
}

@main
struct MacMonitorApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    private let state: AppState
    private let runner: SpeedtestRunner
    private let store: MeasurementStore?

    /// Modo da Barra de Menus (Internet ou Máquina), escolhido nas Configurações.
    @AppStorage(SettingsStore.menuBarModeKey) private var menuBarMode: MenuBarMode = .internet

    static let historyWindowID = "history"
    static let routerWindowID = "router"
    static let systemWindowID = "system"

    init() {
        let shared = AppShared.shared
        state = shared.state
        runner = shared.runner
        store = shared.store
        runner.start()
        shared.routerPoller.start()
        shared.systemPoller.start()
    }

    var body: some Scene {
        MenuBarExtra {
            MenuView(state: state, runner: runner)
        } label: {
            Text(state.menuBarTitle(for: menuBarMode))
        }
        // Estilo janela: o painel atualiza ao vivo enquanto aberto (o estilo
        // menu congela o conteúdo). Ver ADR 0013.
        .menuBarExtraStyle(.window)

        Window("Histórico de internet — MacMonitor", id: Self.historyWindowID) {
            HistoryView(store: store)
        }
        .defaultSize(width: 780, height: 640)

        Window("Máquina — MacMonitor", id: Self.systemWindowID) {
            SystemView(state: state, store: store)
        }
        .defaultSize(width: 820, height: 780)

        Window("Roteador — MacMonitor", id: Self.routerWindowID) {
            RouterView(state: state, store: store)
        }
        .defaultSize(width: 800, height: 700)

        Settings {
            SettingsView()
        }
    }
}
