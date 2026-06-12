# ADR 0007 — Suporte a múltiplos dispositivos SNMP

- **Data:** 2026-06-12
- **Status:** Aceito

## Contexto

O monitoramento SNMPv3 (ADR 0005) foi implementado para um único dispositivo: as configurações (host, usuário, nível de segurança, protocolos) ficavam em chaves soltas do UserDefaults (`snmp_host`, `snmp_user`, ...), as duas senhas em contas fixas do Keychain, e a tabela `router_metrics` não identificava de qual dispositivo eram as métricas.

A rede do usuário tem mais de um equipamento a monitorar ao mesmo tempo: o roteador Xiaomi (gateway `192.168.31.1`), dois modems/roteadores (`192.168.1.1` e `192.168.15.1`) e um switch que vai centralizar o SNMP. Isso exige uma lista de dispositivos, cada um com host e credenciais SNMPv3 próprios, polling independente e métricas separadas por dispositivo — uma mudança estrutural no formato de configuração e no schema do banco.

## Decisão

- **Modelo de configuração:** a lista de dispositivos (`SNMPDevice`) é persistida como **JSON em UserDefaults** (chave `snmp_devices`), sem senhas. Cada dispositivo tem **id estável (UUID)**, nome amigável, host, toggle de habilitado e credenciais SNMPv3 próprias (usuário, nível de segurança, protocolos auth/priv). O **intervalo de polling continua global** (`snmp_poll_seconds`), aplicado a todos os dispositivos.
- **Senhas no Keychain por dispositivo:** contas derivadas do UUID — `auth-<uuid>` e `priv-<uuid>` — no mesmo serviço "NetMonitor SNMPv3". Remover um dispositivo remove suas senhas.
- **Migração da configuração antiga:** na inicialização, se a chave `snmp_devices` não existe e há configuração persistida do modelo antigo, ela é convertida automaticamente no primeiro dispositivo da lista (nome "Roteador"), as senhas são movidas das contas antigas (`snmpv3-auth-password`/`snmpv3-priv-password`) para as contas por dispositivo, e as chaves antigas do UserDefaults são removidas. O UUID do dispositivo migrado fica registrado em `snmp_legacy_device_id`.
- **Schema do banco:** a tabela `router_metrics` ganha a coluna **`device_id TEXT NOT NULL DEFAULT 'legacy'`** (UUID do dispositivo) e o índice `idx_router_metrics_device (device_id, timestamp)`. Em bancos existentes a coluna é adicionada via **`ALTER TABLE ... ADD COLUMN`**; as linhas antigas recebem o default `'legacy'` e em seguida são reatribuídas ao dispositivo migrado (`snmp_legacy_device_id`), quando existir. As consultas de histórico filtram por `device_id`; o purge por `retention_days` continua valendo para a tabela inteira.
- **Polling:** o `RouterPoller` mantém **um único loop** assíncrono que, a cada ciclo, consulta **todos os dispositivos habilitados em paralelo** (`withTaskGroup`). O resultado (ou erro) de cada dispositivo é isolado no estado dele (`AppState.routerStates[id]`); a falha de um dispositivo não afeta os demais nem o speedtest. A base de deltas e a agregação por minuto são mantidas por dispositivo.
- **UI:** a aba de configurações vira **"Dispositivos SNMP"**, com lista (adicionar/remover/editar em sheet), toggle de habilitado por dispositivo e botão "Testar conexão" por dispositivo (host default de dispositivo novo: `192.168.1.1`). A janela "Roteador" ganha um **seletor de dispositivo** no topo, mantendo gráficos, info e erros/descartes por dispositivo selecionado.

## Alternativas consideradas

1. **Uma task de polling por dispositivo:** loops independentes dariam intervalos por dispositivo, mas exigiriam gerenciar ciclo de vida de N tasks (criação/cancelamento ao editar a lista). Como o intervalo é global, um único loop com `TaskGroup` por ciclo é mais simples e dá o mesmo isolamento de falhas.
2. **Tabela nova por dispositivo ou tabela de dispositivos relacional:** normalizar (tabela `devices` + FK) é desnecessário para o volume e o padrão de consulta (sempre filtrado por um dispositivo); uma coluna `device_id` com o UUID resolve com migração trivial via `ALTER TABLE`.
3. **Senhas serializadas junto com a lista (criptografadas):** manteria tudo em um lugar, mas reimplementaria o que o Keychain já faz; contas por UUID preservam o padrão do ADR 0005.
4. **Recriar a tabela `router_metrics` na migração (CREATE + INSERT SELECT + DROP):** mais arriscado e sem benefício — `ALTER TABLE ADD COLUMN` com default atende e preserva os dados antigos in place.

## Consequências

- O usuário pode monitorar roteadores, modems e switch simultaneamente, cada um com credenciais próprias e histórico separado.
- A configuração antiga de host único deixa de existir: as chaves soltas são removidas na migração e o código de leitura delas permanece apenas no migrador. Dados históricos gravados antes da coluna `device_id` ficam atribuídos ao dispositivo migrado (ou a `'legacy'` se a origem não for identificável).
- O formato JSON da lista em UserDefaults passa a ser um contrato interno: campos novos no `SNMPDevice` precisam ser opcionais ou ter default na decodificação para não invalidar listas existentes.
- Um ciclo de polling agora dispara consultas SNMP em paralelo a vários hosts; o custo é pequeno (subprocessos net-snmp leves), mas dispositivos lentos podem alongar o ciclo até o timeout de 5s + 1 retentativa de cada um (em paralelo, não somado).
- Este ADR complementa o ADR 0005 (mecanismo de coleta inalterado: net-snmp via subprocesso, snmp.conf temporário) e altera o schema registrado nele.
