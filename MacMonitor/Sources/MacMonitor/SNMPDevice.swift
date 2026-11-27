import Foundation

/// Dispositivo SNMP monitorado (roteador, modem, switch...).
///
/// A lista de dispositivos é persistida como JSON em UserDefaults
/// (`SettingsStore.snmpDevices`), sem as senhas: estas ficam no Keychain,
/// em contas derivadas do id estável do dispositivo
/// (`auth-<uuid>` / `priv-<uuid>` — ver `KeychainStore`).
struct SNMPDevice: Identifiable, Codable, Equatable, Sendable {
    var id: UUID
    /// Nome amigável (ex.: "Roteador Xiaomi", "Switch").
    var name: String
    var host: String
    /// Dispositivos desabilitados permanecem na lista mas não são consultados.
    var enabled: Bool
    /// Versão do protocolo (v2c ou v3). Listas persistidas antes deste campo
    /// existirem decodificam como v3 (comportamento original).
    var version: SNMPVersion
    var user: String
    var securityLevel: SNMPSecurityLevel
    var authProtocol: SNMPAuthProtocol
    var privProtocol: SNMPPrivProtocol

    init(
        id: UUID = UUID(),
        name: String = "",
        host: String = SettingsStore.defaultSNMPHost,
        enabled: Bool = true,
        version: SNMPVersion = .v3,
        user: String = "",
        securityLevel: SNMPSecurityLevel = .authPriv,
        authProtocol: SNMPAuthProtocol = .sha,
        privProtocol: SNMPPrivProtocol = .aes
    ) {
        self.id = id
        self.name = name
        self.host = host
        self.enabled = enabled
        self.version = version
        self.user = user
        self.securityLevel = securityLevel
        self.authProtocol = authProtocol
        self.privProtocol = privProtocol
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        name = try container.decode(String.self, forKey: .name)
        host = try container.decode(String.self, forKey: .host)
        enabled = try container.decode(Bool.self, forKey: .enabled)
        // Campo adicionado depois (ADR 0008): default v3 para listas antigas.
        version = try container.decodeIfPresent(SNMPVersion.self, forKey: .version) ?? .v3
        user = try container.decode(String.self, forKey: .user)
        securityLevel = try container.decode(SNMPSecurityLevel.self, forKey: .securityLevel)
        authProtocol = try container.decode(SNMPAuthProtocol.self, forKey: .authProtocol)
        privProtocol = try container.decode(SNMPPrivProtocol.self, forKey: .privProtocol)
    }

    var displayName: String {
        name.isEmpty ? host : name
    }

    /// Identificador usado na coluna `device_id` da tabela `router_metrics`.
    var metricsID: String { id.uuidString }

    /// Monta a configuração de conexão completa, lendo os segredos do Keychain.
    /// Em v2c, a community string é guardada na mesma conta Keychain da senha
    /// de autenticação (`auth-<uuid>`).
    func connectionConfig() -> RouterSNMPConfig {
        let authSecret = KeychainStore.password(account: KeychainStore.authAccount(for: id))
        return RouterSNMPConfig(
            host: host,
            version: version,
            community: version == .v2c ? authSecret : "",
            user: user,
            securityLevel: securityLevel,
            authProtocol: authProtocol,
            authPassword: version == .v3 ? authSecret : "",
            privProtocol: privProtocol,
            privPassword: KeychainStore.password(account: KeychainStore.privAccount(for: id))
        )
    }
}
