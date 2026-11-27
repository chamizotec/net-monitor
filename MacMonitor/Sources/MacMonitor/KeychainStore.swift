import Foundation
import Security

/// Armazena as senhas SNMPv3 no Keychain (kSecClassGenericPassword), com
/// uma conta por dispositivo derivada do UUID estável do `SNMPDevice`.
/// As demais configurações dos dispositivos ficam em UserDefaults (`SettingsStore`).
enum KeychainStore {
    // Contas do modelo antigo de host único (usadas apenas na migração).
    static let legacyAuthPasswordAccount = "snmpv3-auth-password"
    static let legacyPrivPasswordAccount = "snmpv3-priv-password"

    /// Nome do serviço no Keychain. Mantido como "NetMonitor SNMPv3" (nome
    /// anterior do app) para preservar as senhas já gravadas sem reescrevê-las
    /// (ADR 0011). É um identificador interno, não aparece para o usuário.
    private static let service = "NetMonitor SNMPv3"

    /// Conta da senha de autenticação do dispositivo: `auth-<uuid>`.
    static func authAccount(for deviceID: UUID) -> String {
        "auth-\(deviceID.uuidString)"
    }

    /// Conta da senha de privacidade do dispositivo: `priv-<uuid>`.
    static func privAccount(for deviceID: UUID) -> String {
        "priv-\(deviceID.uuidString)"
    }

    /// Remove as duas senhas de um dispositivo (ao excluí-lo da lista).
    static func deletePasswords(for deviceID: UUID) {
        setPassword("", account: authAccount(for: deviceID))
        setPassword("", account: privAccount(for: deviceID))
    }

    /// Lê a senha do Keychain; devolve string vazia se ausente.
    static func password(account: String) -> String {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        guard status == errSecSuccess,
              let data = item as? Data,
              let password = String(data: data, encoding: .utf8) else {
            return ""
        }
        return password
    }

    /// Grava (ou remove, se vazia) a senha no Keychain.
    static func setPassword(_ password: String, account: String) {
        let base: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]

        if password.isEmpty {
            SecItemDelete(base as CFDictionary)
            return
        }

        let data = Data(password.utf8)
        let update: [String: Any] = [kSecValueData as String: data]
        let status = SecItemUpdate(base as CFDictionary, update as CFDictionary)
        if status == errSecItemNotFound {
            var add = base
            add[kSecValueData as String] = data
            add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
            SecItemAdd(add as CFDictionary, nil)
        }
    }
}
