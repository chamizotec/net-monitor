import SwiftUI

/// Janela de configurações (Settings scene nativa) com abas:
/// "Geral" (Barra de Menus, internet, máquina e histórico) e "Dispositivos SNMP"
/// (monitoramento SNMP de múltiplos dispositivos: roteadores, modems, switch...).
struct SettingsView: View {
    var body: some View {
        TabView {
            GeneralSettingsTab()
                .tabItem { Label("Geral", systemImage: "speedometer") }
            SNMPDevicesTab()
                .tabItem { Label("Dispositivos SNMP", systemImage: "wifi.router") }
        }
        .frame(width: 520)
    }
}

// MARK: - Aba Geral (Barra de Menus, internet, máquina e histórico)

private struct GeneralSettingsTab: View {
    @AppStorage(SettingsStore.menuBarModeKey)
    private var menuBarMode: MenuBarMode = .internet

    @AppStorage(SettingsStore.systemPollSecondsKey)
    private var systemPollSeconds = SettingsStore.defaultSystemPollSeconds

    @AppStorage(SettingsStore.intervalMinutesKey)
    private var intervalMinutes = SettingsStore.defaultIntervalMinutes

    @AppStorage(SettingsStore.retentionDaysKey)
    private var retentionDays = SettingsStore.defaultRetentionDays

    var body: some View {
        Form {
            Section("Barra de Menus") {
                Picker("Exibir na Barra de Menus", selection: $menuBarMode) {
                    ForEach(MenuBarMode.allCases) { mode in
                        Text(mode.label).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                Text("Internet mostra a velocidade (↓ ↑ Mbps). Máquina mostra CPU, memória e disco. Ao clicar na barra, o painel mostra sempre todas as informações atuais, qualquer que seja a escolha.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            Section("Máquina") {
                Stepper(value: $systemPollSeconds, in: 1...60) {
                    HStack {
                        Text("Intervalo de atualização")
                        Spacer()
                        Text("\(systemPollSeconds) s")
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                }
                Text("CPU, memória e disco são amostrados nesse intervalo (mínimo 1 s) e a média de cada minuto vai para o histórico. Aplicado a partir da próxima amostra, sem reiniciar o app.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            Section("Testes de internet") {
                Stepper(value: $intervalMinutes, in: 1...1440) {
                    HStack {
                        Text("Intervalo entre testes")
                        Spacer()
                        Text("\(intervalMinutes) min")
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                }
                Text("Aplicado a partir do próximo ciclo, sem reiniciar o app. Cada teste consome centenas de MB de dados reais.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            Section("Histórico") {
                Stepper(value: $retentionDays, in: 1...365) {
                    HStack {
                        Text("Retenção dos dados")
                        Spacer()
                        Text("\(retentionDays) dias")
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                }
                Text("Medições de internet, métricas da máquina e dos dispositivos mais antigas que a retenção são removidas automaticamente.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .fixedSize(horizontal: false, vertical: true)
    }
}

// MARK: - Aba Dispositivos SNMP

private struct SNMPDevicesTab: View {
    @AppStorage(SettingsStore.snmpPollSecondsKey)
    private var pollSeconds = SettingsStore.defaultSNMPPollSeconds

    @State private var devices: [SNMPDevice] = []
    @State private var editingDevice: SNMPDevice?
    @State private var editingIsNew = false

    var body: some View {
        Form {
            Section("Monitoramento SNMP") {
                Stepper(value: $pollSeconds, in: 2...300) {
                    HStack {
                        Text("Intervalo de polling (todos os dispositivos)")
                        Spacer()
                        Text("\(pollSeconds) s")
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                }
            }

            Section("Dispositivos") {
                if devices.isEmpty {
                    Text("Nenhum dispositivo configurado. Adicione o roteador, os modems e o switch da sua rede para monitorá-los ao mesmo tempo.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }

                ForEach($devices) { $device in
                    HStack(spacing: 12) {
                        Toggle("", isOn: $device.enabled)
                            .labelsHidden()
                            .toggleStyle(.switch)
                            .controlSize(.small)
                            .help(device.enabled ? "Monitoramento habilitado" : "Monitoramento desabilitado")

                        VStack(alignment: .leading, spacing: 2) {
                            Text(device.displayName)
                            Text(device.version == .v2c
                                ? "\(device.host) · v2c"
                                : "\(device.host) · \(device.user.isEmpty ? "sem usuário" : device.user)")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }

                        Spacer()

                        Button {
                            editingIsNew = false
                            editingDevice = device
                        } label: {
                            Image(systemName: "pencil")
                        }
                        .buttonStyle(.borderless)
                        .help("Editar dispositivo")

                        Button(role: .destructive) {
                            remove(device)
                        } label: {
                            Image(systemName: "trash")
                        }
                        .buttonStyle(.borderless)
                        .help("Remover dispositivo")
                    }
                }

                Button {
                    editingIsNew = true
                    editingDevice = SNMPDevice()
                } label: {
                    Label("Adicionar dispositivo", systemImage: "plus")
                }
            }

            Section {
                Text("Senhas SNMPv3 e communities v2c são guardadas no Keychain do macOS, por dispositivo. O net-snmp do sistema suporta SHA-1/MD5 e AES-128/DES; se o dispositivo usar SHA-256/AES-256, ajuste-o para SHA/AES-128 ou use v2c.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .fixedSize(horizontal: false, vertical: true)
        .onAppear { devices = SettingsStore.snmpDevices }
        .onChange(of: devices) { _, newValue in
            persist(newValue)
        }
        .sheet(item: $editingDevice) { device in
            DeviceEditorSheet(device: device, isNew: editingIsNew) { saved in
                if let index = devices.firstIndex(where: { $0.id == saved.id }) {
                    devices[index] = saved
                } else {
                    devices.append(saved)
                }
            }
        }
    }

    private func remove(_ device: SNMPDevice) {
        devices.removeAll { $0.id == device.id }
        KeychainStore.deletePasswords(for: device.id)
    }

    private func persist(_ devices: [SNMPDevice]) {
        SettingsStore.snmpDevices = devices
        // Propaga imediatamente para as telas (o poller também ressincroniza
        // a cada ciclo).
        AppShared.shared.state.snmpDevices = devices
    }
}

// MARK: - Editor de dispositivo (sheet)

private struct DeviceEditorSheet: View {
    @Environment(\.dismiss) private var dismiss

    let isNew: Bool
    let onSave: (SNMPDevice) -> Void

    @State private var device: SNMPDevice
    // Segredos: nunca em UserDefaults — carregados do Keychain e gravados
    // de volta apenas ao salvar. A community (v2c) usa a mesma conta
    // Keychain da senha de autenticação (auth-<uuid>).
    @State private var community: String
    @State private var authPassword: String
    @State private var privPassword: String

    private enum TestState: Equatable {
        case idle
        case testing
        case success(String)
        case failure(String)
    }

    @State private var testState: TestState = .idle

    init(device: SNMPDevice, isNew: Bool, onSave: @escaping (SNMPDevice) -> Void) {
        self.isNew = isNew
        self.onSave = onSave
        _device = State(initialValue: device)
        let storedAuthSecret = isNew
            ? ""
            : KeychainStore.password(account: KeychainStore.authAccount(for: device.id))
        _community = State(initialValue: device.version == .v2c ? storedAuthSecret : "")
        _authPassword = State(initialValue: device.version == .v3 ? storedAuthSecret : "")
        _privPassword = State(initialValue: isNew
            ? ""
            : KeychainStore.password(account: KeychainStore.privAccount(for: device.id)))
    }

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section(isNew ? "Novo dispositivo" : "Editar dispositivo") {
                    TextField("Nome", text: $device.name, prompt: Text("Ex.: Roteador Xiaomi, Switch"))
                    TextField("Endereço (host)", text: $device.host, prompt: Text(SettingsStore.defaultSNMPHost))
                    Picker("Versão", selection: $device.version) {
                        ForEach(SNMPVersion.allCases) { version in
                            Text(version.label).tag(version)
                        }
                    }
                    .pickerStyle(.segmented)
                }

                if device.version == .v2c {
                    Section("Credenciais SNMPv2c") {
                        SecureField("Community (leitura)", text: $community)
                        Text("A community é guardada no Keychain, como as senhas SNMPv3.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                } else {
                    Section("Credenciais SNMPv3") {
                        TextField("Usuário", text: $device.user)
                        Picker("Nível de segurança", selection: $device.securityLevel) {
                            ForEach(SNMPSecurityLevel.allCases) { level in
                                Text(level.label).tag(level)
                            }
                        }

                        if device.securityLevel != .noAuthNoPriv {
                            Picker("Protocolo de autenticação", selection: $device.authProtocol) {
                                ForEach(SNMPAuthProtocol.allCases) { proto in
                                    Text(proto.rawValue).tag(proto)
                                }
                            }
                            .pickerStyle(.segmented)
                            SecureField("Senha de autenticação", text: $authPassword)
                        }

                        if device.securityLevel == .authPriv {
                            Picker("Protocolo de privacidade", selection: $device.privProtocol) {
                                ForEach(SNMPPrivProtocol.allCases) { proto in
                                    Text(proto.rawValue).tag(proto)
                                }
                            }
                            .pickerStyle(.segmented)
                            SecureField("Senha de privacidade", text: $privPassword)
                        }
                    }
                }

                Section {
                    HStack {
                        Button(testState == .testing ? "Testando…" : "Testar conexão") {
                            runTest()
                        }
                        .disabled(testState == .testing)

                        Spacer()

                        switch testState {
                        case .idle:
                            EmptyView()
                        case .testing:
                            ProgressView()
                                .controlSize(.small)
                        case .success(let name):
                            Label("Conectado: \(name)", systemImage: "checkmark.circle.fill")
                                .foregroundStyle(.green)
                                .lineLimit(1)
                        case .failure(let message):
                            Label(message, systemImage: "xmark.circle.fill")
                                .foregroundStyle(.red)
                                .lineLimit(2)
                                .help(message)
                        }
                    }
                }
            }
            .formStyle(.grouped)

            Divider()

            HStack {
                Button("Cancelar") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Spacer()
                Button("Salvar") { save() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(device.host.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            .padding(12)
        }
        .frame(width: 460)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func save() {
        device.name = device.name.trimmingCharacters(in: .whitespaces)
        device.host = device.host.trimmingCharacters(in: .whitespaces)
        device.user = device.user.trimmingCharacters(in: .whitespaces)
        // Em v2c a community ocupa a conta da senha de autenticação; em v3
        // a senha de privacidade só faz sentido com authPriv (mantida mesmo
        // assim para não perder o valor ao alternar níveis).
        let authSecret = device.version == .v2c ? community : authPassword
        KeychainStore.setPassword(authSecret, account: KeychainStore.authAccount(for: device.id))
        KeychainStore.setPassword(privPassword, account: KeychainStore.privAccount(for: device.id))
        onSave(device)
        dismiss()
    }

    /// Roda um `snmpget` de sysName com os valores atuais do formulário.
    private func runTest() {
        let config = RouterSNMPConfig(
            host: device.host.trimmingCharacters(in: .whitespaces),
            version: device.version,
            community: community,
            user: device.user.trimmingCharacters(in: .whitespaces),
            securityLevel: device.securityLevel,
            authProtocol: device.authProtocol,
            authPassword: authPassword,
            privProtocol: device.privProtocol,
            privPassword: privPassword
        )
        guard config.isConfigured else {
            testState = .failure(device.version == .v2c
                ? "Preencha o endereço e a community."
                : "Preencha o endereço, o usuário e as senhas exigidas pelo nível de segurança.")
            return
        }

        testState = .testing
        Task {
            do {
                let sysName = try await SNMPClient.testConnection(config: config)
                testState = .success(sysName)
            } catch {
                testState = .failure(error.localizedDescription)
            }
        }
    }
}
