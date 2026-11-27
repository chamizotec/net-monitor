# ADR 0011 — Renomeia o projeto de NetMonitor para MacMonitor

- **Data:** 2026-11-26
- **Status:** Aceito
- **Supera parcialmente:** nenhum ADR é revogado. Os ADRs 0001 a 0010 continuam válidos; onde citam "NetMonitor", leia "MacMonitor". O escopo do projeto passa de "monitor de rede" para "monitor do Mac" (rede + máquina), detalhado nos ADRs 0012 e 0013.

## Contexto

Até aqui o app só monitorava rede (speedtest e dispositivos SNMP). O projeto passa a monitorar também CPU, memória e disco da própria máquina (ADR 0012). O nome "NetMonitor" deixou de descrever o escopo.

A troca de nome tem efeitos práticos em um app que já tem dados do usuário:

- O **bundle identifier** muda (`dev.hchamizo.NetMonitor` → `dev.hchamizo.MacMonitor`), então o macOS passa a tratar o app como outro: outro domínio de `UserDefaults`, outra entrada de permissões (Rede Local, ADR 0006), outro item de login e outra identidade para o Keychain.
- O histórico (`history.db`, mais de 150 mil linhas de `router_metrics` e centenas de medições) fica em `~/Library/Application Support/NetMonitor/`.
- As senhas SNMP estão no Keychain sob o serviço `NetMonitor SNMPv3`.

## Decisão

- **Nomes:** pacote SwiftPM, target e executável `MacMonitor` (pasta `MacMonitor/`, fontes em `MacMonitor/Sources/MacMonitor/`); bundle `MacMonitor.app`; bundle id `dev.hchamizo.MacMonitor`; versão 2.0.0.
- **Migração automática na primeira execução** (`LegacyMigration.migrateIfNeeded()`, executada antes de qualquer leitura de configuração):
  - **Preferências:** copia as chaves do domínio antigo `dev.hchamizo.NetMonitor` (`persistentDomain(forName:)`) que ainda não existam no novo, e grava o marcador `migrated_from_netmonitor`. Isso traz intervalo, retenção, lista de dispositivos SNMP e posição das janelas.
  - **Banco:** move `~/Library/Application Support/NetMonitor/history.db` (e arquivos auxiliares, se houver) para `~/Library/Application Support/MacMonitor/history.db` e remove a pasta antiga se ficar vazia. Se o novo banco já existir, nada é movido.
- **Keychain:** o nome do serviço `NetMonitor SNMPv3` **foi mantido de propósito**. Mudá-lo exigiria ler e regravar todas as senhas e communities, o que não traz benefício ao usuário. O valor é um identificador interno, não aparece na interface. Há um comentário em `KeychainStore.swift` explicando isso.
- **`install.sh`:** passa a usar `MacMonitor/` e `MacMonitor.app`. Encerra o processo `NetMonitor` e remove `/Applications/NetMonitor.app` antes de instalar o novo app, para que o banco não esteja em uso quando a migração rodar.
- **Textos:** títulos de janelas, mensagens e descrição de permissão (`NSLocalNetworkUsageDescription`) passam a dizer "MacMonitor".

## Alternativas consideradas

1. **Manter o bundle id antigo e mudar só o nome exibido:** evitaria a migração, as permissões e o diálogo do Keychain. Descartada porque deixaria o identificador interno incoerente com o nome do produto, e esse custo cresce com o tempo.
2. **Não migrar, começar do zero:** descartada. O usuário perderia semanas de histórico e a lista de dispositivos SNMP.
3. **Copiar o banco em vez de movê-lo:** descartada. O banco tem dezenas de MB e duas cópias divergiriam. O `rename` na mesma volume é atômico e instantâneo. (Na instalação feita em 2026-11-26 foi guardado um backup manual em `/tmp` apenas por precaução.)
4. **Renomear o serviço do Keychain:** descartada, pelo motivo acima.

## Consequências

- **Ações únicas do usuário após a primeira instalação:**
  - **Reativar "Iniciar no login"** no menu do MacMonitor, e remover o item antigo do NetMonitor em Ajustes do Sistema > Geral > Itens de Login.
  - **Permissão de Rede Local:** o macOS pode pedir de novo, pois a identidade do app mudou (ADR 0006).
  - **Diálogo do Keychain:** o macOS pede autorização para o novo app ler os itens `NetMonitor SNMPv3`. É preciso escolher "Sempre Permitir". Como o app é assinado de forma ad-hoc, o pedido pode reaparecer após uma reinstalação que mude o binário.
- **O diálogo do Keychain não pode congelar o app.** Na primeira instalação, a leitura do Keychain feita pelo `RouterPoller` na thread principal ficou bloqueada esperando o diálogo e travou a Barra de Menus inteira. A leitura passou a rodar fora da thread principal (`Task.detached` em `RouterPoller.tick()`): enquanto o diálogo estiver aberto, só o monitoramento SNMP espera.
- A migração é idempotente: o marcador `migrated_from_netmonitor` e a checagem de existência do novo banco impedem repetição.
- O `.cursor/rules/context-docs.mdc`, o `README.md` e o `docs/plano.md` foram atualizados com o novo nome.
