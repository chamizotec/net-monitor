# Monitor de Rede para macOS (speedtest CLI + app nativo Swift)

App nativo macOS em Swift/SwiftUI, instalado em `/Applications`, que roda o speedtest CLI em loop, exibe velocidade em tempo real na Barra de Menus (MenuBarExtra), persiste histórico em SQLite com expiração configurável e oferece janelas nativas de histórico (Swift Charts) e configurações. Inclui também o monitoramento de **múltiplos dispositivos da rede local** (roteadores, modems, switch) via SNMP — **v3 ou v2c, configurável por dispositivo** (tráfego por interface, uptime, erros/descartes) — usando o net-snmp embutido no macOS. Sem telas no navegador: toda a interface é nativa.

## Arquitetura

```mermaid
flowchart LR
    runner[SpeedtestRunner em loop async] -->|"speedtest -f json"| cli[speedtest CLI]
    runner --> store[(SQLite com retencao)]
    runner --> menubar[MenuBarExtra na Barra de Menus]
    menubar -->|abre| history[Janela Historico SwiftUI plus Swift Charts]
    menubar -->|abre| settings[Janela Configuracoes SwiftUI]
    menubar -->|abre| routerView[Janela Roteador SwiftUI plus Swift Charts]
    poller[RouterPoller em loop async] -->|"snmpbulkwalk / snmpget SNMP v2c/v3 em paralelo"| devices["Dispositivos SNMP (roteadores, modems, switch)"]
    poller --> live[Janela em memoria ~15 min por dispositivo]
    poller -->|media por minuto com device_id| store
    live --> routerView
    routerView --> store
    history --> store
    settings -->|edita| config[UserDefaults]
    settings -->|senhas SNMPv3 e communities v2c| keychain[(Keychain)]
    config --> runner
    config --> poller
    keychain --> poller
    config --> store
```

## Estrutura do projeto

```
monitoring-network/
├── install.sh                    # instalação completa (speedtest + build + /Applications)
├── README.md
├── .cursor/
│   └── rules/
│       └── context-docs.mdc      # regra: ler plano e ADRs antes de alterar o sistema
├── docs/
│   ├── plano.md                  # este documento (fonte de verdade do projeto)
│   └── adrs/
│       ├── 0001-stack-swift-nativo.md
│       ├── 0002-persistencia-sqlite-retencao.md
│       ├── 0003-telas-nativas-swiftui.md
│       ├── 0004-brew-trust-tap-speedtest.md
│       ├── 0005-monitoramento-snmpv3-net-snmp.md
│       ├── 0006-permissao-rede-local-tcc.md
│       ├── 0007-multiplos-dispositivos-snmp.md
│       └── 0008-suporte-snmpv2c.md
└── NetMonitor/
    ├── Package.swift             # executável SwiftPM (macOS 14+)
    ├── Resources/
    │   ├── Info.plist            # LSUIElement=true; NSLocalNetworkUsageDescription (SNMP)
    │   ├── AppIcon.icns          # ícone do app (gerado a partir do AppIcon.png)
    │   └── AppIcon.png           # arte fonte do ícone (1024×1024)
    └── Sources/NetMonitor/
        ├── NetMonitorApp.swift   # @main, MenuBarExtra + Window scenes, migrações na inicialização
        ├── AppState.swift        # estado observável compartilhado (inclui estado por dispositivo SNMP)
        ├── SpeedtestRunner.swift # loop async do speedtest CLI
        ├── SNMPClient.swift      # execução do net-snmp via Process (SNMP v2c/v3)
        ├── SNMPDevice.swift      # modelo de dispositivo SNMP (UUID, host, versão, credenciais)
        ├── RouterModels.swift    # enums/structs SNMP (config, contadores, métricas)
        ├── RouterPoller.swift    # loop de polling dos dispositivos SNMP + agregação
        ├── Measurement.swift     # modelo da medição
        ├── MeasurementStore.swift# SQLite (SQLite3 C API) + migrações + purge por retenção
        ├── SettingsStore.swift   # UserDefaults (intervalo, retenção, lista de dispositivos SNMP)
        ├── KeychainStore.swift   # senhas SNMPv3 no Keychain (contas por dispositivo)
        └── Views/
            ├── MenuView.swift    # conteúdo do menu da Barra de Menus
            ├── HistoryView.swift # janela de histórico com Swift Charts
            ├── RouterView.swift  # janela de monitoramento (seletor de dispositivo)
            └── SettingsView.swift# janela de configurações
```

## Componentes

### 1. App e Barra de Menus (`NetMonitorApp.swift`, `MenuView.swift`)

- `MenuBarExtra` com título dinâmico: `↓ 245.3 ↑ 31.2 Mbps` (mostra `…` durante o teste, `!` em erro).
- `LSUIElement = true`: app roda só na Barra de Menus, sem ícone no Dock.
- Menu: última medição (ping, jitter, servidor, horário), "Testar agora", "Histórico…", "Roteador…", "Configurações…", "Iniciar no login" (via `SMAppService`), "Sair".

### 2. Loop do speedtest (`SpeedtestRunner.swift`)

- Task async em loop: executa `speedtest -f json --accept-license --accept-gdpr` via `Process`, parseia o JSON (`Codable`), grava no banco e atualiza o `AppState`.
- Intervalo lido das configurações a cada ciclo (mudança aplica sem reiniciar).
- Falhas (sem rede, timeout, binário ausente) mostram estado de erro no ícone sem derrubar o app.
- Localiza o binário em `/opt/homebrew/bin/speedtest` ou `/usr/local/bin/speedtest`.

### 3. Persistência (`MeasurementStore.swift`)

- SQLite em `~/Library/Application Support/NetMonitor/history.db` (via API C SQLite3, sem dependências externas).
- Tabela `measurements`: timestamp, download_mbps, upload_mbps, ping_ms, jitter_ms, packet_loss, servidor, ISP.
- Tabela `router_metrics` (médias por minuto dos dispositivos SNMP): timestamp, **device_id** (UUID do dispositivo; `'legacy'` para dados antigos sem origem identificável), interface, in_mbps_avg, out_mbps_avg, in_errors, out_errors, in_discards, out_discards. Índice composto `(device_id, timestamp)`; consultas de histórico sempre filtram por dispositivo.
- Migração de schema na inicialização: bancos criados antes do suporte a múltiplos dispositivos recebem a coluna `device_id` via `ALTER TABLE`, e as linhas antigas são atribuídas ao dispositivo migrado da configuração antiga (ADR 0007).
- Purge automático após cada gravação: apaga registros mais antigos que `retention_days` (vale para as duas tabelas, todos os dispositivos).

### 4. Janela de Histórico (`HistoryView.swift`)

- Janela nativa SwiftUI com Swift Charts: gráficos de download/upload/ping ao longo do tempo.
- Seletor de período (24h, 7 dias, 30 dias) e tabela das últimas medições.

### 5. Janela de Configurações (`SettingsView.swift`, `SettingsStore.swift`)

- Settings scene nativa com:
  - Aba **Geral**: intervalo entre testes em minutos (default 15) e dias de retenção dos dados (default 30 — expiração de 1 mês).
  - Aba **Dispositivos SNMP**: intervalo de polling global em segundos (default 10) e **lista de dispositivos** com adicionar/remover/editar e toggle de habilitado por dispositivo. O editor (sheet) tem nome amigável, host (default `192.168.1.1` em dispositivo novo), **versão SNMP (v2c / v3, default v3)** e os campos correspondentes — em v2c apenas a community de leitura; em v3 usuário, nível de segurança (noAuthNoPriv / authNoPriv / authPriv), protocolo de autenticação (SHA / MD5), protocolo de privacidade (AES / DES) e senhas — além do botão "Testar conexão" (roda um `snmpget` de `sysName` com os valores do formulário).
- Persistência em `UserDefaults` (a lista de dispositivos como JSON na chave `snmp_devices`, sem segredos); runner, poller e purge releem a cada ciclo. As senhas SNMPv3 e as communities v2c ficam no **Keychain** (framework Security), em contas por dispositivo (`auth-<uuid>` / `priv-<uuid>`; em v2c a community ocupa a conta `auth-<uuid>` — ADR 0008), nunca em `UserDefaults`.
- Migração automática na inicialização: a configuração antiga de host único (chaves soltas `snmp_host`, `snmp_user`, ...) vira o primeiro dispositivo da lista, preservando as senhas do Keychain (ADR 0007).

### 6. Monitoramento de dispositivos via SNMP v2c/v3 (`SNMPDevice.swift`, `SNMPClient.swift`, `RouterPoller.swift`, `Views/RouterView.swift`)

- **`SNMPDevice.swift` — modelo de dispositivo:** cada dispositivo SNMP (roteador, modem, switch) tem id estável (UUID), nome amigável, host, toggle de habilitado, **versão SNMP (v2c ou v3; default v3, inclusive na decodificação de listas antigas — ADR 0008)** e credenciais próprias (community em v2c; usuário/nível/protocolos em v3). A lista é persistida como JSON em UserDefaults (sem segredos); senhas e communities ficam no Keychain em contas `auth-<uuid>` / `priv-<uuid>` (ADRs 0007 e 0008).
- **`SNMPClient.swift` — cliente SNMP:** executa `/usr/bin/snmpbulkwalk` e `/usr/bin/snmpget` (net-snmp 5.6.2 embutido no macOS) via `Process`, com `-v2c` ou `-v3` conforme o dispositivo, saída parseável (`-On -Oq`) e timeout de 5s com 1 retentativa (`-t 5 -r 1`). O stderr do net-snmp é classificado em erros distintos para a UI (timeout vs. credenciais recusadas — ver ADR 0006). Os segredos nunca vão na linha de comando: um `snmp.conf` temporário (permissão 0600, removido após o uso) é apontado via env `SNMPCONFPATH` — com `defVersion 2c` + `defCommunity` em v2c, ou as diretivas USM em v3. OIDs coletados: `sysName`, `sysDescr`, `sysUpTime` e, da IF-MIB, `ifDescr`/`ifName`, `ifOperStatus`, `ifHighSpeed`, `ifHCInOctets`, `ifHCOutOctets`, `ifInErrors`, `ifOutErrors`, `ifInDiscards`, `ifOutDiscards`.
- **`RouterPoller.swift` — loop de polling:** task async única (mesmo padrão do `SpeedtestRunner`) que, a cada `snmp_poll_seconds` (default 10s, global), consulta **todos os dispositivos habilitados em paralelo** (`withTaskGroup`). Por dispositivo: calcula a taxa Mbps por interface pelo delta dos contadores de 64 bits dividido pelo tempo decorrido; deltas de erros/descartes por ciclo; janela em memória (~15 min) para os gráficos em tempo real; a cada minuto fechado, grava a média agregada por interface na tabela `router_metrics` com o `device_id`. Falhas (timeout, credenciais erradas) viram erro só no estado do dispositivo afetado (`AppState.routerStates`), sem afetar os demais nem o speedtest.
- **`Views/RouterView.swift` — janela "Roteador":** seletor de dispositivo no topo (lista configurada; desabilitados marcados); cabeçalho com sysName, modelo (sysDescr), uptime e status da conexão SNMP do dispositivo selecionado; gráficos Swift Charts de tráfego down/up em tempo real (janela em memória) e histórico agregado (1h/24h/7d via SQLite, filtrado por dispositivo), com seletor de interface (somente ativas); cartões de erros/descartes por interface. Estado vazio orienta a cadastrar dispositivos nas Configurações.
- **Limitação:** o net-snmp 5.6.2 do macOS suporta MD5/SHA-1 e DES/AES-128; SHA-256/AES-256 exigiria um net-snmp mais novo (Homebrew). Ver ADR 0005.
- **Permissão de Rede Local (TCC):** o tráfego SNMP dos subprocessos é atribuído ao app; o `Info.plist` declara `NSLocalNetworkUsageDescription` e a primeira consulta dispara o prompt do macOS, que o usuário precisa aceitar (ver ADR 0006).

### 7. Instalação (`install.sh`)

1. Verifica Homebrew (aborta com instrução se ausente).
2. speedtest CLI: se ausente, `brew tap teamookla/speedtest && brew install speedtest`; se presente e desatualizado, `brew upgrade speedtest`. Em Homebrew >= 5.1, registra confiança no tap (`brew trust teamookla/speedtest`) antes de qualquer operação com a fórmula (ver ADR 0004).
3. Compila o app: `swift build -c release` e monta o bundle `NetMonitor.app` (binário + Info.plist + ícone).
4. Copia `NetMonitor.app` para `/Applications` (substituindo versão anterior) e faz codesign ad-hoc.
5. Abre o app ao final e informa como ativar "Iniciar no login" pelo menu.

### 8. Documentação e governança

- **`docs/plano.md`**: este documento, mantido como fonte de verdade da arquitetura. Deve ser atualizado quando a arquitetura mudar.
- **ADRs em `docs/adrs/`**: toda alteração estrutural do sistema deve gerar um ADR numerado (`NNNN-titulo.md`) com Contexto, Decisão, Alternativas consideradas, Consequências. ADRs:
  - `0001-stack-swift-nativo.md` — app nativo Swift/SwiftUI em vez de Python/web (supera a escolha anterior de Python + rumps)
  - `0002-persistencia-sqlite-retencao.md` — SQLite local com retenção configurável (default 30 dias)
  - `0003-telas-nativas-swiftui.md` — janelas nativas (Swift Charts) em vez de dashboard no navegador
  - `0004-brew-trust-tap-speedtest.md` — confiança explícita no tap teamookla/speedtest no install.sh (Homebrew >= 5.1)
  - `0005-monitoramento-snmpv3-net-snmp.md` — monitoramento do roteador via SNMPv3 com o net-snmp embutido no macOS (subprocesso, snmp.conf temporário, senhas no Keychain, agregação por minuto em `router_metrics`)
  - `0006-permissao-rede-local-tcc.md` — declaração de `NSLocalNetworkUsageDescription` no Info.plist para a permissão de Rede Local (TCC) exigida pelo tráfego SNMP; timeout `-t 5 -r 1` e classificação de erros do net-snmp
  - `0007-multiplos-dispositivos-snmp.md` — suporte a múltiplos dispositivos SNMP: lista de dispositivos em JSON no UserDefaults, senhas no Keychain por UUID, coluna `device_id` em `router_metrics` (ALTER TABLE) e migração automática da configuração antiga de host único
  - `0008-suporte-snmpv2c.md` — versão SNMP por dispositivo (v2c/v3): campo `version` no `SNMPDevice` (default v3 na decodificação), community v2c no Keychain reusando a conta `auth-<uuid>`, `snmp.conf` com `defVersion 2c` + `defCommunity` (motivado pelo TP-Link ER605, cujo agente v3 não responde fora da subnet local)
- **Regra do Cursor** (`.cursor/rules/context-docs.mdc`, `alwaysApply: true`): ler `docs/plano.md` e os ADRs em `docs/adrs/` antes de iniciar qualquer alteração no sistema, e criar um novo ADR sempre que a alteração for estrutural (mudança de stack, schema do banco, arquitetura de processos, formato de configuração, etc.).

## Observações

- O speedtest da Ookla consome dados reais a cada execução (~100-200 MB por teste); o default de 15 min equilibra isso e o intervalo é ajustável nas configurações.
- Requisito de macOS 14+ (Sonoma) para `MenuBarExtra` estável e Swift Charts.
- O ambiente de desenvolvimento já tem Xcode 26 / Swift 6.3, speedtest 1.2.0 e Homebrew instalados.
