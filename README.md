# NetMonitor

Monitor de velocidade de internet para macOS, 100% nativo. O app roda o [speedtest CLI da Ookla](https://www.speedtest.net/apps/cli) em loop, mostra a velocidade atual de download/upload na Barra de Menus e guarda o histórico das medições em SQLite, com janelas nativas de histórico (gráficos com Swift Charts) e configurações. Também monitora **múltiplos dispositivos da rede local** (roteadores, modems, switch) via **SNMP — v3 ou v2c, por dispositivo** (tráfego por interface, uptime, erros/descartes), sem nenhuma dependência extra — usa o net-snmp já embutido no macOS.

> **Atenção ao consumo de dados:** cada execução do speedtest consome **~100–200 MB de dados reais** da sua conexão. O intervalo padrão de 15 minutos equilibra frequência e consumo, e pode ser ajustado nas configurações.

## Requisitos

- **macOS 14 (Sonoma) ou superior** — necessário para `MenuBarExtra` estável e Swift Charts.
- **[Homebrew](https://brew.sh)** — usado para instalar/atualizar o speedtest CLI.
- **Xcode ou Swift toolchain** (Command Line Tools) — usado para compilar o app com SwiftPM.

## Instalação

```bash
./install.sh
```

O script faz tudo:

1. Verifica se o Homebrew está instalado (aborta com instruções se não estiver).
2. Verifica o **speedtest CLI da Ookla**: instala via `brew tap teamookla/speedtest && brew install speedtest` se ausente, ou atualiza (`brew upgrade speedtest`) se houver versão mais nova. Em Homebrew 5.1+, registra automaticamente a confiança no tap (`brew trust teamookla/speedtest`), exigida para fórmulas de terceiros.
3. Compila o app em modo release (`swift build -c release`).
4. Monta o bundle `NetMonitor.app` (binário + `Info.plist`) e assina com **codesign ad-hoc**.
5. Copia para `/Applications` (substituindo versão anterior, se houver) e abre o app.

## Uso

Após a instalação, o NetMonitor aparece na **Barra de Menus** (não há ícone no Dock) exibindo a última medição no formato `↓ 245.3 ↑ 31.2 Mbps` — durante um teste é mostrado `…`, e `!` em caso de erro. Um teste é disparado automaticamente na inicialização e depois repetido no intervalo configurado.

Clicando no ícone, o menu oferece:

- **Última medição** — ping, jitter, servidor e horário do último teste.
- **Testar agora** — dispara um speedtest imediatamente.
- **Histórico…** — janela nativa com gráficos (download, upload e ping ao longo do tempo), seletor de período (24h, 7 dias, 30 dias) e tabela das últimas medições.
- **Roteador…** — janela de monitoramento dos dispositivos SNMP (veja a seção abaixo).
- **Configurações…** — janela de preferências (veja abaixo).
- **Iniciar no login** — registra o app para abrir automaticamente no login (via `SMAppService`).
- **Sair**.

## Configurações

| Configuração | Padrão | Descrição |
|---|---|---|
| Intervalo entre testes | 15 minutos | Frequência com que o speedtest é executado. Mudanças se aplicam sem reiniciar o app. |
| Retenção dos dados | 30 dias | Medições mais antigas que esse prazo são apagadas automaticamente após cada gravação. |

As preferências são persistidas em `UserDefaults`.

## Monitoramento de dispositivos (SNMP v2c/v3)

O NetMonitor pode monitorar **vários dispositivos da rede local ao mesmo tempo** (roteadores, modems, switch) via SNMP, usando o net-snmp embutido no macOS (`/usr/bin/snmpget`, `/usr/bin/snmpbulkwalk`) — nada extra para instalar. A **versão do protocolo é escolhida por dispositivo**: **v3** (usuário, nível de segurança e senhas — default) ou **v2c** (community de leitura), útil para equipamentos cujo agente v3 não responde, como o TP-Link ER605 consultado de outra subnet.

**Requisito:** cada dispositivo precisa ter **SNMP habilitado** — em v3, um usuário configurado (nível de segurança, protocolos e senhas); em v2c, uma community de leitura (e Trusted Host liberando o IP do Mac, se o equipamento tiver esse filtro).

### Como configurar

Na aba **Dispositivos SNMP** das **Configurações**, mantenha a lista de dispositivos com **Adicionar dispositivo** (e os botões de editar/remover em cada linha). Cada dispositivo tem um toggle próprio para habilitar/desabilitar o monitoramento, e o **intervalo de polling** (default 10 s) é global, válido para todos. Campos do dispositivo:

| Campo | Padrão | Descrição |
|---|---|---|
| Nome | — | Nome amigável (ex.: "Roteador Xiaomi", "Switch"). |
| Endereço (host) | `192.168.1.1` | Endereço IP do dispositivo. |
| Versão | v3 | v2c (community) ou v3 (usuário e senhas). |
| Community (somente v2c) | — | Community de leitura; guardada no **Keychain**, como as senhas. |
| Usuário SNMPv3 (somente v3) | — | Usuário configurado no dispositivo. |
| Nível de segurança (v3) | authPriv | noAuthNoPriv, authNoPriv ou authPriv. |
| Protocolo de autenticação (v3) | SHA | SHA ou MD5. |
| Protocolo de privacidade (v3) | AES | AES ou DES. |
| Senhas (v3, autenticação/privacidade) | — | Guardadas no **Keychain** do macOS, por dispositivo, nunca em texto plano. |

O botão **Testar conexão** do editor consulta o `sysName` do dispositivo e mostra o resultado na hora.

> **Migração:** quem usava a configuração antiga de roteador único não precisa fazer nada — ela é convertida automaticamente no primeiro dispositivo da lista, preservando as senhas já guardadas no Keychain.

> **Limitação de protocolos:** o net-snmp 5.6.2 que vem no macOS suporta apenas **MD5/SHA-1** (autenticação) e **DES/AES-128** (privacidade) em SNMPv3. Se o dispositivo estiver configurado com SHA-256/AES-256, configure-o para SHA-1/AES-128, use v2c ou instale um net-snmp mais novo via Homebrew.

### O que a janela Roteador mostra

- **Seletor de dispositivo** no topo, entre os dispositivos configurados.
- **Tráfego em tempo real** de download/upload por interface (janela de ~15 minutos em memória), com seletor de interface (somente as ativas).
- **Informações do dispositivo:** nome (sysName), modelo (sysDescr) e uptime, além do status da conexão SNMP.
- **Erros e descartes** acumulados por interface.
- **Histórico agregado** (1h, 24h, 7 dias) a partir das médias por minuto persistidas no SQLite, separado por dispositivo.

A falha de um dispositivo (timeout, credenciais erradas) aparece só no estado dele, sem afetar o monitoramento dos demais nem o speedtest.

### Onde ficam os dados dos dispositivos

As médias por minuto vão para a tabela `router_metrics` do mesmo `history.db` (veja abaixo), identificadas pela coluna `device_id` (UUID do dispositivo), com a mesma retenção configurável (default 30 dias). As senhas SNMPv3 e as communities v2c ficam no **Keychain** (contas `auth-<uuid>`/`priv-<uuid>`); a lista de dispositivos, como JSON em `UserDefaults` (sem segredos).

## Onde ficam os dados

O histórico das medições fica em um banco SQLite local:

```
~/Library/Application Support/NetMonitor/history.db
```

A tabela `measurements` guarda timestamp, download/upload (Mbps), ping e jitter (ms), perda de pacotes, servidor e ISP de cada teste. A tabela `router_metrics` guarda as médias por minuto dos dispositivos SNMP (dispositivo, interface, tráfego in/out em Mbps, erros e descartes). Para inspecionar manualmente:

```bash
sqlite3 "$HOME/Library/Application Support/NetMonitor/history.db" \
  "SELECT datetime(timestamp, 'unixepoch', 'localtime'), download_mbps, upload_mbps, ping_ms FROM measurements ORDER BY timestamp DESC LIMIT 10;"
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
│   ├── plano.md                  # fonte de verdade da arquitetura
│   └── adrs/                     # registros de decisão de arquitetura (ADRs)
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
    │   ├── Info.plist            # LSUIElement=true (sem ícone no Dock)
    │   ├── AppIcon.icns          # ícone do app (gerado a partir do AppIcon.png)
    │   └── AppIcon.png           # arte fonte do ícone (1024×1024)
    └── Sources/NetMonitor/
        ├── NetMonitorApp.swift   # @main, MenuBarExtra + Window scenes
        ├── AppState.swift        # estado observável compartilhado
        ├── SpeedtestRunner.swift # loop async do speedtest CLI
        ├── SNMPClient.swift      # execução do net-snmp via Process (SNMP v2c/v3)
        ├── SNMPDevice.swift      # modelo de dispositivo SNMP (UUID, host, versão, credenciais)
        ├── RouterModels.swift    # enums/structs SNMP (config, contadores, métricas)
        ├── RouterPoller.swift    # loop de polling dos dispositivos SNMP + agregação
        ├── Measurement.swift     # modelo da medição
        ├── MeasurementStore.swift# SQLite (API C SQLite3) + migrações + purge por retenção
        ├── SettingsStore.swift   # UserDefaults (intervalo, retenção, dispositivos SNMP)
        ├── KeychainStore.swift   # senhas SNMPv3 no Keychain (contas por dispositivo)
        └── Views/
            ├── MenuView.swift    # conteúdo do menu da Barra de Menus
            ├── HistoryView.swift # janela de histórico com Swift Charts
            ├── RouterView.swift  # janela de monitoramento (seletor de dispositivo)
            └── SettingsView.swift# janela de configurações
```

## Documentação de arquitetura

- **[`docs/plano.md`](docs/plano.md)** — fonte de verdade da arquitetura do NetMonitor (componentes, diagrama, estrutura). Leia antes de qualquer alteração no sistema.
- **[`docs/adrs/`](docs/adrs/)** — decisões de arquitetura registradas (ADRs). Alterações estruturais exigem um novo ADR numerado, no mesmo formato dos existentes.
