# MacMonitor — monitor de rede e da máquina para macOS (app nativo Swift)

App nativo macOS em Swift/SwiftUI, instalado em `/Applications`, que monitora **a internet** (speedtest CLI da Ookla em loop, com fallback para o librespeed-cli quando a Ookla falha) e **a própria máquina** (CPU, memória e disco em tempo real, com intervalo mínimo de 1 s). A Barra de Menus (MenuBarExtra) mostra, à escolha do usuário, a internet ou a máquina; ao clicar nela, um painel mostra sempre todas as informações atuais e os atalhos para o histórico. O histórico fica em SQLite com expiração configurável, com janelas nativas (Swift Charts) e configurações. O projeto se chamava NetMonitor até o ADR 0011. Inclui também o monitoramento de **múltiplos dispositivos da rede local** (roteadores, modems, switch) via SNMP — **v3 ou v2c, configurável por dispositivo** (tráfego por interface, uptime, erros/descartes) — usando o net-snmp embutido no macOS. Sem telas no navegador: toda a interface é nativa.

## Arquitetura

```mermaid
flowchart LR
    runner[SpeedtestRunner em loop async] -->|"speedtest -f json (principal)"| cli[speedtest CLI Ookla]
    runner -.->|"librespeed-cli --json --concurrent 16 (fallback)"| fallbackCli[librespeed-cli]
    runner --> store[(SQLite com retencao)]
    runner --> menubar[MenuBarExtra: titulo Internet ou Maquina + painel completo]
    sysPoller[SystemPoller em loop async 1 s] -->|"host_processor_info, host_statistics64, sysctl, IOKit"| machine["CPU, memoria e disco da maquina"]
    sysPoller --> sysLive[Janela em memoria ~15 min]
    sysPoller -->|media por minuto| store
    sysLive --> menubar
    sysLive --> systemView[Janela Maquina SwiftUI plus Swift Charts]
    systemView --> store
    menubar -->|abre| history[Janela Historico SwiftUI plus Swift Charts]
    menubar -->|abre| systemView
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
    config --> sysPoller
    keychain --> poller
    config --> store
```

## Estrutura do projeto

```
monitoring-network/
├── install.sh                    # instalação completa (speedtest + librespeed-cli + build + /Applications; remove o NetMonitor antigo)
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
│       ├── 0008-suporte-snmpv2c.md
│       ├── 0009-librespeed-cli-substitui-ookla.md
│       ├── 0010-ookla-principal-librespeed-fallback.md
│       ├── 0011-renomeia-para-macmonitor.md
│       ├── 0012-monitoramento-da-maquina.md
│       └── 0013-barra-de-menus-configuravel-e-painel.md
└── MacMonitor/
    ├── Package.swift             # executável SwiftPM (macOS 14+)
    ├── Resources/
    │   ├── Info.plist            # LSUIElement=true; NSLocalNetworkUsageDescription (SNMP)
    │   ├── AppIcon.icns          # ícone do app (gerado a partir do AppIcon.png)
    │   └── AppIcon.png           # arte fonte do ícone (1024×1024)
    └── Sources/MacMonitor/
        ├── MacMonitorApp.swift   # @main, MenuBarExtra (.window) + Window scenes, migrações na inicialização
        ├── LegacyMigration.swift # migra preferências e banco do NetMonitor (ADR 0011)
        ├── AppState.swift        # estado observável compartilhado (inclui estado por dispositivo SNMP)
        ├── SpeedtestRunner.swift # loop async do speedtest CLI
        ├── SNMPClient.swift      # execução do net-snmp via Process (SNMP v2c/v3)
        ├── SNMPDevice.swift      # modelo de dispositivo SNMP (UUID, host, versão, credenciais)
        ├── RouterModels.swift    # enums/structs SNMP (config, contadores, métricas)
        ├── RouterPoller.swift    # loop de polling dos dispositivos SNMP + agregação
        ├── SystemMetrics.swift   # modelos (SystemSample, SystemMetric) e SystemSampler (APIs Mach/sysctl/IOKit)
        ├── SystemPoller.swift    # loop de amostragem da máquina + janela em memória + agregação por minuto
        ├── Measurement.swift     # modelo da medição
        ├── MeasurementStore.swift# SQLite (SQLite3 C API) + migrações + purge por retenção
        ├── SettingsStore.swift   # UserDefaults (modo da barra, intervalos, retenção, lista de dispositivos SNMP)
        ├── KeychainStore.swift   # senhas SNMPv3 no Keychain (contas por dispositivo)
        └── Views/
            ├── MenuView.swift    # painel (estilo janela) da Barra de Menus: internet, máquina, roteadores, ações
            ├── MetricComponents.swift # formatação, faixas de cor e MetricRow
            ├── HistoryView.swift # janela de histórico de internet com Swift Charts
            ├── SystemView.swift  # janela "Máquina": tempo real e histórico de CPU/memória/disco
            ├── RouterView.swift  # janela de monitoramento (seletor de dispositivo)
            └── SettingsView.swift# janela de configurações
```

## Componentes

### 1. App e Barra de Menus (`MacMonitorApp.swift`, `MenuView.swift`)

- `MenuBarExtra` com **título configurável** (ADR 0013), escolhido em Configurações > Geral (`menubar_mode`):
  - **Internet** (padrão): `↓ 245.3 ↑ 31.2 Mbps` (mostra `…` durante o teste, `!` em erro).
  - **Máquina:** `CPU 35% · MEM 82% · DSK 95%`.
- `.menuBarExtraStyle(.window)`: o clique abre um painel que **atualiza ao vivo** (o estilo menu congelaria o conteúdo). O painel mostra sempre tudo, qualquer que seja o modo da barra: Internet (velocidades, ping, jitter, servidor, ISP, horário, nota de fallback), Máquina (CPU, memória com pressão, disco e E/S), Roteadores (quando há SNMP ativo) e as ações: "Testar internet agora", "Histórico de internet…", "Máquina: tempo real e histórico…", "Roteador…", "Configurações…", "Iniciar no login" (via `SMAppService`), "Sair".
- `LSUIElement = true`: app roda só na Barra de Menus, sem ícone no Dock.
- Na inicialização (`AppShared`), `LegacyMigration.migrateIfNeeded()` roda antes de qualquer leitura de configuração (ADR 0011).

### 2. Loop do speedtest (`SpeedtestRunner.swift`)

- Task async em loop com **fonte principal e fallback** (ADR 0010):
  - **Principal (Ookla):** executa `speedtest -f json --accept-license --accept-gdpr` via `Process` e parseia o JSON (`OoklaResult`, em `Measurement.swift`).
  - **Fallback (LibreSpeed):** se a Ookla falhar por qualquer motivo, o mesmo ciclo executa `librespeed-cli --json --concurrent 16` e parseia o array JSON (`LibreSpeedResult`, primeiro resultado). Download e upload vêm em Mbps; perda de pacotes não é medida (grava 0); o ISP pode vir vazio (ADR 0009). O valor 16 vem da calibração do ADR 0010.
  - **Pausa da Ookla:** se o erro for de limite de requisições ("Limit reached" / "Too many requests"), a Ookla não é tentada por 1 hora (`ooklaCooldown`, em memória).
  - Se as duas falharem, o erro mostra as duas mensagens. Medições do fallback exibem uma nota no menu (`AppState.fallbackNote`).
  - Em ambos os casos grava no banco e atualiza o `AppState`.
- Intervalo lido das configurações a cada ciclo (mudança aplica sem reiniciar).
- Falhas (sem rede, timeout, binário ausente) mostram estado de erro no ícone sem derrubar o app.
- Localiza cada binário em `/opt/homebrew/bin/<nome>` ou `/usr/local/bin/<nome>` (`speedtest` e `librespeed-cli`).

### 3. Persistência (`MeasurementStore.swift`)

- SQLite em `~/Library/Application Support/MacMonitor/history.db` (via API C SQLite3, sem dependências externas). Bancos do NetMonitor são movidos para cá na primeira execução (ADR 0011).
- Tabela `measurements`: timestamp, download_mbps, upload_mbps, ping_ms, jitter_ms, packet_loss, servidor, ISP.
- Tabela `router_metrics` (médias por minuto dos dispositivos SNMP): timestamp, **device_id** (UUID do dispositivo; `'legacy'` para dados antigos sem origem identificável), interface, in_mbps_avg, out_mbps_avg, in_errors, out_errors, in_discards, out_discards. Índice composto `(device_id, timestamp)`; consultas de histórico sempre filtram por dispositivo.
- Tabela `system_metrics` (médias por minuto da máquina, ADR 0012): timestamp, cpu_avg, cpu_max, mem_used_pct_avg, mem_used_bytes_avg, swap_used_bytes_avg, disk_used_pct, disk_read_mbs_avg, disk_write_mbs_avg. Índice em `timestamp`.
- Migração de schema na inicialização: bancos criados antes do suporte a múltiplos dispositivos recebem a coluna `device_id` via `ALTER TABLE`, e as linhas antigas são atribuídas ao dispositivo migrado da configuração antiga (ADR 0007).
- Purge automático após cada gravação: apaga registros mais antigos que `retention_days` (vale para as três tabelas, todos os dispositivos).

### 4. Janela de Histórico de internet (`HistoryView.swift`)

- Janela nativa SwiftUI com Swift Charts: gráficos de download/upload/ping ao longo do tempo.
- Seletor de período (24h, 7 dias, 30 dias) e tabela das últimas medições.

### 5. Janela de Configurações (`SettingsView.swift`, `SettingsStore.swift`)

- Settings scene nativa com:
  - Aba **Geral**: **o que a Barra de Menus exibe** (Internet ou Máquina; default Internet), **intervalo de atualização da máquina** em segundos (1 a 60; default 1), intervalo entre testes de internet em minutos (default 15) e dias de retenção dos dados (default 30 — expiração de 1 mês, vale para todas as tabelas).
  - Aba **Dispositivos SNMP**: intervalo de polling global em segundos (default 10) e **lista de dispositivos** com adicionar/remover/editar e toggle de habilitado por dispositivo. O editor (sheet) tem nome amigável, host (default `192.168.1.1` em dispositivo novo), **versão SNMP (v2c / v3, default v3)** e os campos correspondentes — em v2c apenas a community de leitura; em v3 usuário, nível de segurança (noAuthNoPriv / authNoPriv / authPriv), protocolo de autenticação (SHA / MD5), protocolo de privacidade (AES / DES) e senhas — além do botão "Testar conexão" (roda um `snmpget` de `sysName` com os valores do formulário).
- Persistência em `UserDefaults` (a lista de dispositivos como JSON na chave `snmp_devices`, sem segredos); runner, poller e purge releem a cada ciclo. As senhas SNMPv3 e as communities v2c ficam no **Keychain** (framework Security), em contas por dispositivo (`auth-<uuid>` / `priv-<uuid>`; em v2c a community ocupa a conta `auth-<uuid>` — ADR 0008), nunca em `UserDefaults`.
- Migração automática na inicialização: a configuração antiga de host único (chaves soltas `snmp_host`, `snmp_user`, ...) vira o primeiro dispositivo da lista, preservando as senhas do Keychain (ADR 0007).

### 6. Monitoramento de dispositivos via SNMP v2c/v3 (`SNMPDevice.swift`, `SNMPClient.swift`, `RouterPoller.swift`, `Views/RouterView.swift`)

- **`SNMPDevice.swift` — modelo de dispositivo:** cada dispositivo SNMP (roteador, modem, switch) tem id estável (UUID), nome amigável, host, toggle de habilitado, **versão SNMP (v2c ou v3; default v3, inclusive na decodificação de listas antigas — ADR 0008)** e credenciais próprias (community em v2c; usuário/nível/protocolos em v3). A lista é persistida como JSON em UserDefaults (sem segredos); senhas e communities ficam no Keychain em contas `auth-<uuid>` / `priv-<uuid>` (ADRs 0007 e 0008).
- **`SNMPClient.swift` — cliente SNMP:** executa `/usr/bin/snmpbulkwalk` e `/usr/bin/snmpget` (net-snmp 5.6.2 embutido no macOS) via `Process`, com `-v2c` ou `-v3` conforme o dispositivo, saída parseável (`-On -Oq`) e timeout de 5s com 1 retentativa (`-t 5 -r 1`). O stderr do net-snmp é classificado em erros distintos para a UI (timeout vs. credenciais recusadas — ver ADR 0006). Os segredos nunca vão na linha de comando: um `snmp.conf` temporário (permissão 0600, removido após o uso) é apontado via env `SNMPCONFPATH` — com `defVersion 2c` + `defCommunity` em v2c, ou as diretivas USM em v3. OIDs coletados: `sysName`, `sysDescr`, `sysUpTime` e, da IF-MIB, `ifDescr`/`ifName`, `ifOperStatus`, `ifHighSpeed`, `ifHCInOctets`, `ifHCOutOctets`, `ifInErrors`, `ifOutErrors`, `ifInDiscards`, `ifOutDiscards`.
- **`RouterPoller.swift` — loop de polling:** task async única (mesmo padrão do `SpeedtestRunner`) que, a cada `snmp_poll_seconds` (default 10s, global), consulta **todos os dispositivos habilitados em paralelo** (`withTaskGroup`). Por dispositivo: calcula a taxa Mbps por interface pelo delta dos contadores de 64 bits dividido pelo tempo decorrido; deltas de erros/descartes por ciclo; janela em memória (~15 min) para os gráficos em tempo real; a cada minuto fechado, grava a média agregada por interface na tabela `router_metrics` com o `device_id`. As credenciais são lidas do Keychain fora da thread principal (`Task.detached`). Falhas (timeout, credenciais erradas) viram erro só no estado do dispositivo afetado (`AppState.routerStates`), sem afetar os demais nem o speedtest.
- **`Views/RouterView.swift` — janela "Roteador":** seletor de dispositivo no topo (lista configurada; desabilitados marcados); cabeçalho com sysName, modelo (sysDescr), uptime e status da conexão SNMP do dispositivo selecionado; gráficos Swift Charts de tráfego down/up em tempo real (janela em memória) e histórico agregado (1h/24h/7d via SQLite, filtrado por dispositivo), com seletor de interface (somente ativas); cartões de erros/descartes por interface. Estado vazio orienta a cadastrar dispositivos nas Configurações.
- **Limitação:** o net-snmp 5.6.2 do macOS suporta MD5/SHA-1 e DES/AES-128; SHA-256/AES-256 exigiria um net-snmp mais novo (Homebrew). Ver ADR 0005.
- **Permissão de Rede Local (TCC):** o tráfego SNMP dos subprocessos é atribuído ao app; o `Info.plist` declara `NSLocalNetworkUsageDescription` e a primeira consulta dispara o prompt do macOS, que o usuário precisa aceitar (ver ADR 0006).

### 7. Monitoramento da máquina (`SystemMetrics.swift`, `SystemPoller.swift`, `Views/SystemView.swift`)

- **`SystemSampler` (actor):** lê CPU, memória, disco e E/S por APIs do sistema, sem subprocessos (ADR 0012): `host_processor_info` (CPU total, usuário, sistema e por núcleo, por delta de ticks), `host_statistics64` (memória usada pela definição do Monitor de Atividade: app + wired + comprimida), `sysctl vm.swapusage` e `kern.memorystatus_vm_pressure_level` (swap e pressão), `URLResourceValues` do volume `/` (uso do contêiner APFS, cache de 10 s) e IOKit `IOBlockStorageDriver` (bytes lidos/escritos somados; taxa por delta). A primeira leitura só cria a base dos deltas.
- **`SystemPoller`:** task async única (mesmo padrão do `RouterPoller`) a cada `system_poll_seconds` (**default 1 s, mínimo 1 s**, relido a cada ciclo). Roda sempre, independentemente do modo da Barra de Menus. Atualiza `AppState.systemSample` e a janela em memória `systemLive` (~15 min); a cada minuto fechado grava a média na tabela `system_metrics` e aplica a retenção.
- **`Views/SystemView.swift` — janela "Máquina":** cartões de resumo (CPU, memória, disco, E/S), gráficos em tempo real (CPU, carga por núcleo, memória, E/S de disco) e histórico de 1 h / 24 h / 7 dias lido de `system_metrics` (reduzido a ~500 pontos). Faixas de cor (verde < 60%, laranja < 85%, vermelho acima) em `MetricComponents.swift`.
- **Custo medido:** ~0,3% de CPU (modo Internet na barra) a ~0,6–3,3% (modo Máquina, título redesenhado a cada segundo); ~33 MB de memória.

### 8. Instalação (`install.sh`)

1. Verifica Homebrew (aborta com instrução se ausente).
2. Ferramentas de medição, ambas pela função `ensure_tool` (instala se ausente; atualiza se `brew outdated --quiet` indicar versão nova; em Homebrew >= 5.1, `brew trust` no tap antes de qualquer operação — ADRs 0004 e 0009):
   - **speedtest (Ookla, principal, obrigatório):** tap `teamookla/speedtest`.
   - **librespeed-cli (fallback, opcional):** tap `librespeed/tap`. Se a instalação falhar (a fórmula é compilada pelo Homebrew e exige Command Line Tools compatíveis), o script emite um aviso e segue; o app funciona só com a Ookla (ADR 0010).
3. Compila o app: `swift build -c release` e monta o bundle `MacMonitor.app` (binário + Info.plist + ícone).
4. Encerra o `NetMonitor` antigo e remove `/Applications/NetMonitor.app`, se existir (ADR 0011). Copia `MacMonitor.app` para `/Applications` (substituindo versão anterior) e faz codesign ad-hoc.
5. Abre o app ao final e informa como ativar "Iniciar no login" pelo menu.

### 9. Documentação e governança

- **`docs/plano.md`**: este documento, mantido como fonte de verdade da arquitetura. Deve ser atualizado quando a arquitetura mudar.
- **ADRs em `docs/adrs/`**: toda alteração estrutural do sistema deve gerar um ADR numerado (`NNNN-titulo.md`) com Contexto, Decisão, Alternativas consideradas, Consequências. ADRs:
  - `0001-stack-swift-nativo.md` — app nativo Swift/SwiftUI em vez de Python/web (supera a escolha anterior de Python + rumps)
  - `0002-persistencia-sqlite-retencao.md` — SQLite local com retenção configurável (default 30 dias)
  - `0003-telas-nativas-swiftui.md` — janelas nativas (Swift Charts) em vez de dashboard no navegador
  - `0004-brew-trust-tap-speedtest.md` — confiança explícita no tap do speedtest no install.sh (Homebrew >= 5.1); o mesmo mecanismo vale para o tap do librespeed-cli (ADR 0009)
  - `0005-monitoramento-snmpv3-net-snmp.md` — monitoramento do roteador via SNMPv3 com o net-snmp embutido no macOS (subprocesso, snmp.conf temporário, senhas no Keychain, agregação por minuto em `router_metrics`)
  - `0006-permissao-rede-local-tcc.md` — declaração de `NSLocalNetworkUsageDescription` no Info.plist para a permissão de Rede Local (TCC) exigida pelo tráfego SNMP; timeout `-t 5 -r 1` e classificação de erros do net-snmp
  - `0007-multiplos-dispositivos-snmp.md` — suporte a múltiplos dispositivos SNMP: lista de dispositivos em JSON no UserDefaults, senhas no Keychain por UUID, coluna `device_id` em `router_metrics` (ALTER TABLE) e migração automática da configuração antiga de host único
  - `0008-suporte-snmpv2c.md` — versão SNMP por dispositivo (v2c/v3): campo `version` no `SNMPDevice` (default v3 na decodificação), community v2c no Keychain reusando a conta `auth-<uuid>`, `snmp.conf` com `defVersion 2c` + `defCommunity` (motivado pelo TP-Link ER605, cujo agente v3 não responde fora da subnet local)
  - `0009-librespeed-cli-substitui-ookla.md` — adoção do librespeed-cli (`--json`, array de resultados, unidades em Mbps, tap `librespeed/tap`) após o bloqueio "Too many requests" do CLI da Ookla; a decisão de abandonar a Ookla foi superada pelo ADR 0010, mas os detalhes do librespeed-cli seguem valendo
  - `0010-ookla-principal-librespeed-fallback.md` — Ookla como fonte principal e librespeed-cli (`--concurrent 16`, calibrado) como fallback no mesmo ciclo, com pausa de 1 h da Ookla em caso de limite de requisições, nota de fallback no menu e instalação opcional do fallback no install.sh
  - `0011-renomeia-para-macmonitor.md` — projeto passa de NetMonitor para MacMonitor (escopo: rede + máquina); novo bundle id, migração automática de preferências e banco, serviço do Keychain mantido, leitura do Keychain fora da thread principal
  - `0012-monitoramento-da-maquina.md` — CPU, memória e disco em tempo real (mín. 1 s) por APIs do sistema; tabela `system_metrics` com média por minuto e a mesma retenção
  - `0013-barra-de-menus-configuravel-e-painel.md` — Barra de Menus mostra Internet ou Máquina (configurável) e o clique abre um painel em janela (`.window`) com todas as informações; supera parcialmente o ADR 0003 quanto ao menu
- **Regra do Cursor** (`.cursor/rules/context-docs.mdc`, `alwaysApply: true`): ler `docs/plano.md` e os ADRs em `docs/adrs/` antes de iniciar qualquer alteração no sistema, e criar um novo ADR sempre que a alteração for estrutural (mudança de stack, schema do banco, arquitetura de processos, formato de configuração, etc.).

## Observações

- Cada teste consome dados reais a cada execução: medido ~440 MB com a Ookla (a ~250/93 Mbps) e ~490 MB com o librespeed-cli a 16 conexões. O consumo cresce com a velocidade da conexão; o default de 15 min soma dezenas de GB por dia e o intervalo é ajustável nas configurações.
- Medições do fallback (librespeed-cli) não são comparáveis com as da Ookla (~50% a ~70% do download no mesmo período, servidores nos EUA) e o histórico não tem coluna de origem (ADR 0010).
- Requisito de macOS 14+ (Sonoma) para `MenuBarExtra` estável e Swift Charts.
- Após a renomeação (ADR 0011): reativar "Iniciar no login", aceitar de novo a permissão de Rede Local se pedida e, no diálogo do Keychain, escolher "Sempre Permitir" para os itens `NetMonitor SNMPv3`. A leitura do Keychain roda fora da thread principal, então o diálogo pendente não congela a Barra de Menus.
- O histórico da máquina (`system_metrics`) só existe a partir da instalação da versão 2.0; não há dados retroativos.
- O ambiente de desenvolvimento tem Xcode 27.2 e Homebrew 7 instalados. A instalação da fórmula `librespeed-cli` (fallback) via Homebrew exige Command Line Tools compatíveis (compilação a partir do código-fonte, sem bottle).
