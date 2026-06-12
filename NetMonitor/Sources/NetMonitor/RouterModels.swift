import Foundation

// MARK: - Configuração SNMP

/// Versão do protocolo SNMP usada para consultar o dispositivo.
/// v2c usa apenas uma community string; v3 usa o modelo USM
/// (usuário, nível de segurança, protocolos e senhas).
enum SNMPVersion: String, CaseIterable, Identifiable, Codable, Sendable {
    case v2c = "2c"
    case v3 = "3"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .v2c: return "v2c (community)"
        case .v3: return "v3 (usuário e senhas)"
        }
    }
}

enum SNMPSecurityLevel: String, CaseIterable, Identifiable, Codable, Sendable {
    case noAuthNoPriv
    case authNoPriv
    case authPriv

    var id: String { rawValue }

    var label: String {
        switch self {
        case .noAuthNoPriv: return "Sem autenticação (noAuthNoPriv)"
        case .authNoPriv: return "Autenticação (authNoPriv)"
        case .authPriv: return "Autenticação e privacidade (authPriv)"
        }
    }
}

enum SNMPAuthProtocol: String, CaseIterable, Identifiable, Codable, Sendable {
    case sha = "SHA"
    case md5 = "MD5"

    var id: String { rawValue }
}

enum SNMPPrivProtocol: String, CaseIterable, Identifiable, Codable, Sendable {
    case aes = "AES"
    case des = "DES"

    var id: String { rawValue }
}

/// Configuração de conexão SNMP de um dispositivo (campos persistidos do
/// `SNMPDevice` + segredos lidos do Keychain). É o que o `SNMPClient` consome.
struct RouterSNMPConfig: Sendable, Equatable {
    var host: String
    var version: SNMPVersion = .v3
    /// Community string (apenas v2c); guardada no Keychain como a senha
    /// de autenticação do dispositivo, nunca em UserDefaults.
    var community: String = ""
    var user: String
    var securityLevel: SNMPSecurityLevel
    var authProtocol: SNMPAuthProtocol
    var authPassword: String
    var privProtocol: SNMPPrivProtocol
    var privPassword: String

    /// `true` quando há informação suficiente para consultar o dispositivo
    /// na versão/nível de segurança escolhidos.
    var isConfigured: Bool {
        guard !host.isEmpty else { return false }
        switch version {
        case .v2c:
            return !community.isEmpty
        case .v3:
            guard !user.isEmpty else { return false }
            switch securityLevel {
            case .noAuthNoPriv:
                return true
            case .authNoPriv:
                return !authPassword.isEmpty
            case .authPriv:
                return !authPassword.isEmpty && !privPassword.isEmpty
            }
        }
    }
}

// MARK: - Dados coletados do roteador

/// Informações do dispositivo (grupo system da MIB-II).
struct RouterDeviceInfo: Sendable, Equatable {
    var sysName: String
    var sysDescr: String
    /// Uptime em segundos no momento da coleta.
    var uptime: TimeInterval
    var collectedAt: Date

    var formattedUptime: String {
        let total = Int(uptime)
        let days = total / 86_400
        let hours = (total % 86_400) / 3_600
        let minutes = (total % 3_600) / 60
        if days > 0 { return "\(days)d \(hours)h \(minutes)min" }
        if hours > 0 { return "\(hours)h \(minutes)min" }
        return "\(minutes)min"
    }
}

/// Leitura bruta dos contadores de uma interface (IF-MIB) em um poll.
struct RouterInterfaceCounters: Sendable {
    var index: Int
    var name: String
    var descr: String
    var operStatus: Int
    var highSpeedMbps: Int
    var inOctets: UInt64
    var outOctets: UInt64
    var inErrors: UInt64
    var outErrors: UInt64
    var inDiscards: UInt64
    var outDiscards: UInt64

    var isUp: Bool { operStatus == 1 }

    var displayName: String {
        if !name.isEmpty { return name }
        if !descr.isEmpty { return descr }
        return "if\(index)"
    }
}

/// Estado resumido de uma interface, exibido na janela do roteador
/// (erros/descartes são os contadores acumulados do dispositivo).
struct RouterInterfaceStatus: Identifiable, Sendable, Equatable {
    var index: Int
    var name: String
    var isUp: Bool
    var highSpeedMbps: Int
    var inErrors: UInt64
    var outErrors: UInt64
    var inDiscards: UInt64
    var outDiscards: UInt64

    var id: Int { index }

    init(counters: RouterInterfaceCounters) {
        index = counters.index
        name = counters.displayName
        isUp = counters.isUp
        highSpeedMbps = counters.highSpeedMbps
        inErrors = counters.inErrors
        outErrors = counters.outErrors
        inDiscards = counters.inDiscards
        outDiscards = counters.outDiscards
    }
}

/// Amostra de taxa calculada por delta entre dois polls
/// (janela em memória para o gráfico em tempo real).
struct RouterRateSample: Identifiable, Sendable {
    let id = UUID()
    var timestamp: Date
    var interfaceName: String
    var inMbps: Double
    var outMbps: Double
}

/// Linha da tabela `router_metrics`: média por minuto de uma interface
/// de um dispositivo (`deviceID` = UUID do `SNMPDevice`, ou "legacy" para
/// dados antigos sem dispositivo identificável).
struct RouterMetric: Identifiable, Sendable {
    var id: Int64
    var timestamp: Date
    var deviceID: String
    var interfaceName: String
    var inMbpsAvg: Double
    var outMbpsAvg: Double
    var inErrors: Int64
    var outErrors: Int64
    var inDiscards: Int64
    var outDiscards: Int64
}
