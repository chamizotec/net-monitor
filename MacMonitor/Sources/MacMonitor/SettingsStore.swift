import Foundation

/// O que a Barra de Menus exibe. O painel aberto ao clicar mostra sempre
/// todas as informações, independentemente desta escolha (ADR 0013).
enum MenuBarMode: String, CaseIterable, Identifiable {
    case internet
    case machine

    var id: String { rawValue }

    var label: String {
        switch self {
        case .internet: return "Internet"
        case .machine: return "Máquina"
        }
    }
}

/// Configurações persistidas em UserDefaults.
/// O runner e o purge releem os valores a cada ciclo, então mudanças
/// aplicam sem reiniciar o app.
enum SettingsStore {
    static let intervalMinutesKey = "interval_minutes"
    static let retentionDaysKey = "retention_days"
    static let menuBarModeKey = "menubar_mode"
    static let systemPollSecondsKey = "system_poll_seconds"

    static let snmpDevicesKey = "snmp_devices"
    static let snmpPollSecondsKey = "snmp_poll_seconds"
    static let snmpLegacyDeviceIDKey = "snmp_legacy_device_id"

    // Chaves do modelo antigo de host único (usadas apenas na migração).
    static let legacySNMPEnabledKey = "snmp_enabled"
    static let legacySNMPHostKey = "snmp_host"
    static let legacySNMPUserKey = "snmp_user"
    static let legacySNMPSecurityLevelKey = "snmp_security_level"
    static let legacySNMPAuthProtocolKey = "snmp_auth_protocol"
    static let legacySNMPPrivProtocolKey = "snmp_priv_protocol"

    static let defaultIntervalMinutes = 15
    static let defaultRetentionDays = 30
    static let defaultSystemPollSeconds = 1

    static let defaultSNMPHost = "192.168.1.1"
    static let defaultSNMPPollSeconds = 10

    static func registerDefaults() {
        UserDefaults.standard.register(defaults: [
            intervalMinutesKey: defaultIntervalMinutes,
            retentionDaysKey: defaultRetentionDays,
            snmpPollSecondsKey: defaultSNMPPollSeconds,
            systemPollSecondsKey: defaultSystemPollSeconds,
            menuBarModeKey: MenuBarMode.internet.rawValue,
        ])
    }

    /// Intervalo de amostragem da máquina (CPU, memória, disco), em
    /// segundos (mínimo 1).
    static var systemPollSeconds: Int {
        get { max(UserDefaults.standard.integer(forKey: systemPollSecondsKey), 1) }
        set { UserDefaults.standard.set(max(newValue, 1), forKey: systemPollSecondsKey) }
    }

    /// Intervalo entre testes, em minutos (mínimo 1).
    static var intervalMinutes: Int {
        get { max(UserDefaults.standard.integer(forKey: intervalMinutesKey), 1) }
        set { UserDefaults.standard.set(max(newValue, 1), forKey: intervalMinutesKey) }
    }

    /// Dias de retenção do histórico (mínimo 1).
    static var retentionDays: Int {
        get { max(UserDefaults.standard.integer(forKey: retentionDaysKey), 1) }
        set { UserDefaults.standard.set(max(newValue, 1), forKey: retentionDaysKey) }
    }

    // MARK: - Monitoramento SNMP (múltiplos dispositivos)
    // As senhas ficam no Keychain (`KeychainStore`), nunca em UserDefaults.

    /// Lista de dispositivos SNMP, persistida como JSON (sem senhas).
    static var snmpDevices: [SNMPDevice] {
        get {
            guard let data = UserDefaults.standard.data(forKey: snmpDevicesKey),
                  let devices = try? JSONDecoder().decode([SNMPDevice].self, from: data) else {
                return []
            }
            return devices
        }
        set {
            guard let data = try? JSONEncoder().encode(newValue) else { return }
            UserDefaults.standard.set(data, forKey: snmpDevicesKey)
        }
    }

    /// Intervalo de polling SNMP global, em segundos (mínimo 2).
    static var snmpPollSeconds: Int {
        get { max(UserDefaults.standard.integer(forKey: snmpPollSecondsKey), 2) }
        set { UserDefaults.standard.set(max(newValue, 2), forKey: snmpPollSecondsKey) }
    }

    /// UUID do dispositivo criado pela migração da configuração antiga de
    /// host único; usado para atribuir a ele as métricas históricas do banco.
    static var snmpLegacyDeviceID: String? {
        UserDefaults.standard.string(forKey: snmpLegacyDeviceIDKey)
    }

    /// Migração do modelo antigo (host único em chaves soltas) para a lista
    /// de dispositivos. Deve rodar antes de `registerDefaults()` para que a
    /// detecção considere apenas valores realmente persistidos. Idempotente:
    /// só roda se a lista ainda não existe e há configuração antiga gravada.
    static func migrateLegacySNMPConfigIfNeeded() {
        let defaults = UserDefaults.standard
        guard defaults.object(forKey: snmpDevicesKey) == nil else { return }

        let oldUser = defaults.string(forKey: legacySNMPUserKey) ?? ""
        let hadOldConfig = !oldUser.isEmpty
            || defaults.object(forKey: legacySNMPHostKey) != nil
            || defaults.bool(forKey: legacySNMPEnabledKey)
        guard hadOldConfig else { return }

        let device = SNMPDevice(
            name: "Roteador",
            host: defaults.string(forKey: legacySNMPHostKey) ?? defaultSNMPHost,
            enabled: defaults.bool(forKey: legacySNMPEnabledKey),
            user: oldUser,
            securityLevel: SNMPSecurityLevel(
                rawValue: defaults.string(forKey: legacySNMPSecurityLevelKey) ?? ""
            ) ?? .authPriv,
            authProtocol: SNMPAuthProtocol(
                rawValue: defaults.string(forKey: legacySNMPAuthProtocolKey) ?? ""
            ) ?? .sha,
            privProtocol: SNMPPrivProtocol(
                rawValue: defaults.string(forKey: legacySNMPPrivProtocolKey) ?? ""
            ) ?? .aes
        )

        // Move as senhas das contas antigas para as contas por dispositivo.
        let authPassword = KeychainStore.password(account: KeychainStore.legacyAuthPasswordAccount)
        let privPassword = KeychainStore.password(account: KeychainStore.legacyPrivPasswordAccount)
        KeychainStore.setPassword(authPassword, account: KeychainStore.authAccount(for: device.id))
        KeychainStore.setPassword(privPassword, account: KeychainStore.privAccount(for: device.id))
        KeychainStore.setPassword("", account: KeychainStore.legacyAuthPasswordAccount)
        KeychainStore.setPassword("", account: KeychainStore.legacyPrivPasswordAccount)

        snmpDevices = [device]
        defaults.set(device.metricsID, forKey: snmpLegacyDeviceIDKey)

        for key in [
            legacySNMPEnabledKey, legacySNMPHostKey, legacySNMPUserKey,
            legacySNMPSecurityLevelKey, legacySNMPAuthProtocolKey, legacySNMPPrivProtocolKey,
        ] {
            defaults.removeObject(forKey: key)
        }
    }
}
