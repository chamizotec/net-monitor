import Foundation

/// Migração dos dados do NetMonitor (nome anterior do app) para o
/// MacMonitor (ADR 0011). Deve rodar antes de qualquer leitura de
/// configuração e antes de abrir o banco. É idempotente.
///
/// O que migra:
/// - **UserDefaults:** o domínio antigo (`dev.hchamizo.NetMonitor`) é copiado
///   para o novo, sem sobrescrever chaves que o MacMonitor já tenha.
/// - **Banco:** `~/Library/Application Support/NetMonitor/history.db` é movido
///   para `.../MacMonitor/history.db`.
///
/// O que não precisa migrar: as senhas SNMP ficam no Keychain sob o serviço
/// `"NetMonitor SNMPv3"`, que foi mantido de propósito (`KeychainStore`).
enum LegacyMigration {
    static let oldBundleID = "dev.hchamizo.NetMonitor"
    static let migratedKey = "migrated_from_netmonitor"

    static func migrateIfNeeded() {
        migrateDefaults()
        migrateDatabase()
    }

    private static func migrateDefaults() {
        let defaults = UserDefaults.standard
        guard !defaults.bool(forKey: migratedKey) else { return }

        if let old = defaults.persistentDomain(forName: oldBundleID) {
            for (key, value) in old where defaults.object(forKey: key) == nil {
                defaults.set(value, forKey: key)
            }
        }
        defaults.set(true, forKey: migratedKey)
    }

    private static func migrateDatabase() {
        let fileManager = FileManager.default
        let base = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let oldDirectory = base.appendingPathComponent("NetMonitor", isDirectory: true)
        let newDirectory = base.appendingPathComponent("MacMonitor", isDirectory: true)
        let oldDatabase = oldDirectory.appendingPathComponent("history.db")
        let newDatabase = newDirectory.appendingPathComponent("history.db")

        guard fileManager.fileExists(atPath: oldDatabase.path),
              !fileManager.fileExists(atPath: newDatabase.path) else { return }

        do {
            try fileManager.createDirectory(at: newDirectory, withIntermediateDirectories: true)
            try fileManager.moveItem(at: oldDatabase, to: newDatabase)
            // Remove a pasta antiga só se ficou vazia.
            if (try? fileManager.contentsOfDirectory(atPath: oldDirectory.path))?.isEmpty == true {
                try? fileManager.removeItem(at: oldDirectory)
            }
        } catch {
            NSLog("MacMonitor: falha ao migrar o banco do NetMonitor: \(error)")
        }
    }
}
