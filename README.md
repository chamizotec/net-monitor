# MacMonitor

Monitor de rede **e da máquina** para macOS, 100% nativo (antes chamado NetMonitor). Na internet, o app roda o [speedtest CLI da Ookla](https://www.speedtest.net/apps/cli) em loop e, quando ele falha (por exemplo, por limite de requisições), usa o [librespeed-cli](https://github.com/librespeed/speedtest-cli) como fallback, e guarda o histórico das medições em SQLite. Na máquina, mostra **CPU, memória e disco em tempo real** (atualização de até 1 s). A **Barra de Menus** exibe, à sua escolha, a velocidade da internet ou as informações da máquina, e o clique nela abre um painel com tudo ao mesmo tempo. Há janelas nativas de histórico (gráficos com Swift Charts) e configurações. Também monitora **múltiplos dispositivos da rede local** (roteadores, modems, switch) via **SNMP — v3 ou v2c, por dispositivo** (tráfego por interface, uptime, erros/descartes), sem nenhuma dependência extra — usa o net-snmp já embutido no macOS.

> **Atenção ao consumo de dados:** cada execução do teste consome **centenas de MB de dados reais** da sua conexão (medido: ~440 MB com a Ookla a ~250/93 Mbps e ~490 MB com o fallback), e o consumo cresce com a velocidade da conexão. O intervalo padrão de 15 minutos equilibra frequência e consumo, e pode ser ajustado nas configurações.

## Requisitos

- **macOS 14 (Sonoma) ou superior** — necessário para `MenuBarExtra` estável e Swift Charts.
- **[Homebrew](https://brew.sh)** — usado para instalar/atualizar o speedtest CLI da Ookla e o librespeed-cli (fallback). A fórmula do librespeed-cli não tem bottle pré-compilado, então o Homebrew a compila: as Command Line Tools precisam estar atualizadas. Se essa instalação falhar, o `install.sh` avisa e o app funciona só com a Ookla.
- **Xcode ou Swift toolchain** (Command Line Tools) — usado para compilar o app com SwiftPM.

## Instalação

```bash
./install.sh
```

O script faz tudo:

1. Verifica se o Homebrew está instalado (aborta com instruções se não estiver).
2. Verifica as ferramentas de medição, instalando se ausentes ou atualizando se houver versão mais nova. Em Homebrew 5.1+, registra automaticamente a confiança nos taps (`brew trust`), exigida para fórmulas de terceiros:
   - **speedtest CLI da Ookla** (fonte principal, obrigatória): `brew tap teamookla/speedtest && brew install speedtest`.
   - **librespeed-cli** (fallback, opcional): `brew tap librespeed/tap && brew install librespeed-cli`. Se falhar, o script avisa e continua.
3. Compila o app em modo release (`swift build -c release`).
4. Monta o bundle `MacMonitor.app` (binário + `Info.plist`) e assina com **codesign ad-hoc**.
5. Encerra e remove o **NetMonitor** antigo (`/Applications/NetMonitor.app`), se existir; copia o novo para `/Applications` (substituindo versão anterior) e abre o app.

> **Vindo do NetMonitor?** O histórico (`history.db`) e as configurações são migrados automaticamente na primeira execução. Faça três coisas uma vez: **reative "Iniciar no login"** no menu (e remova o item antigo em Ajustes do Sistema > Geral > Itens de Login); aceite de novo a permissão de **Rede Local**, se o macOS pedir; e, se houver dispositivos SNMP, escolha **"Sempre Permitir"** no diálogo do **Keychain** que pede acesso às senhas (itens `NetMonitor SNMPv3`).

## Uso

Após a instalação, o MacMonitor aparece na **Barra de Menus** (não há ícone no Dock). O que ele mostra na barra é uma configuração (**Configurações > Geral > Exibir na Barra de Menus**):

- **Internet** (padrão): a última medição, no formato `↓ 245.3 ↑ 31.2 Mbps` — durante um teste é mostrado `…`, e `!` em caso de erro.
- **Máquina:** `CPU 35% · MEM 82% · DSK 95%`, atualizado a cada segundo.

Um teste de internet é disparado automaticamente na inicialização e depois repetido no intervalo configurado. A máquina é amostrada o tempo todo, qualquer que seja o modo escolhido.

Clicando na barra, abre-se um painel que **atualiza ao vivo** e mostra sempre todas as informações atuais, mais os atalhos:

- **Internet** — download, upload, ping, jitter, servidor, ISP e horário do último teste. Se a medição veio do fallback (librespeed-cli), o painel mostra uma nota com o motivo. Medições do fallback não são comparáveis com as da Ookla (servidores nos EUA, download ~50% a ~70% do valor da Ookla; perda de pacotes sempre 0).
- **Máquina** — CPU, memória (com pressão de memória) e disco, com barra e cor por faixa de uso (verde, laranja, vermelho), e a leitura/escrita do disco.
- **Roteadores** — status e tráfego de cada dispositivo SNMP (aparece quando o monitoramento está ativo).
- **Testar internet agora** — dispara um speedtest imediatamente.
- **Histórico de internet…** — janela nativa com gráficos (download, upload e ping), seletor de período (24h, 7 dias, 30 dias) e tabela das últimas medições.
- **Máquina: tempo real e histórico…** — janela com gráficos em tempo real (CPU, carga por núcleo, memória, E/S de disco) e histórico de 1 h, 24 h ou 7 dias.
- **Roteador…** — janela de monitoramento dos dispositivos SNMP (veja a seção abaixo).
- **Configurações…** — janela de preferências (veja abaixo).
- **Iniciar no login** — registra o app para abrir automaticamente no login (via `SMAppService`).
- **Sair**.

## Configurações

| Configuração | Padrão | Descrição |
|---|---|---|
| Exibir na Barra de Menus | Internet | **Internet** (velocidade) ou **Máquina** (CPU, memória e disco). O painel ao clicar mostra tudo em ambos os casos. |
| Intervalo de atualização da máquina | 1 segundo | De 1 a 60 s. Aplica sem reiniciar. Intervalos menores deixam o tempo real mais fluido, com um pequeno custo de CPU (~0,3% a ~3%). |
| Intervalo entre testes | 15 minutos | Frequência com que o speedtest é executado. Mudanças se aplicam sem reiniciar o app. |
| Retenção dos dados | 30 dias | Medições, métricas da máquina e dos dispositivos mais antigas que esse prazo são apagadas automaticamente após cada gravação. |

As preferências são persistidas em `UserDefaults`.

## Monitoramento de dispositivos (SNMP v2c/v3)

O MacMonitor pode monitorar **vários dispositivos da rede local ao mesmo tempo** (roteadores, modems, switch) via SNMP, usando o net-snmp embutido no macOS (`/usr/bin/snmpget`, `/usr/bin/snmpbulkwalk`) — nada extra para instalar. A **versão do protocolo é escolhida por dispositivo**: **v3** (usuário, nível de segurança e senhas — default) ou **v2c** (community de leitura), útil para equipamentos cujo agente v3 não responde, como o TP-Link ER605 consultado de outra subnet.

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
~/Library/Application Support/MacMonitor/history.db
```

A tabela `measurements` guarda timestamp, download/upload (Mbps), ping e jitter (ms), perda de pacotes, servidor e ISP de cada teste. A tabela `router_metrics` guarda as médias por minuto dos dispositivos SNMP (dispositivo, interface, tráfego in/out em Mbps, erros e descartes). A tabela `system_metrics` guarda as médias por minuto da máquina (CPU média e máxima, memória usada, swap, uso do disco e leitura/escrita em MB/s). Só há histórico da máquina a partir da versão 2.0. Para inspecionar manualmente:

```bash
sqlite3 "$HOME/Library/Application Support/MacMonitor/history.db" \
  "SELECT datetime(timestamp, 'unixepoch', 'localtime'), download_mbps, upload_mbps, ping_ms FROM measurements ORDER BY timestamp DESC LIMIT 10;"

sqlite3 "$HOME/Library/Application Support/MacMonitor/history.db" \
  "SELECT datetime(timestamp, 'unixepoch', 'localtime'), round(cpu_avg,1), round(mem_used_pct_avg,1), round(disk_used_pct,1) FROM system_metrics ORDER BY timestamp DESC LIMIT 10;"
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
│   ├── plano.md                  # fonte de verdade da arquitetura
│   └── adrs/                     # registros de decisão de arquitetura (ADRs)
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
    │   ├── Info.plist            # LSUIElement=true (sem ícone no Dock)
    │   ├── AppIcon.icns          # ícone do app (gerado a partir do AppIcon.png)
    │   └── AppIcon.png           # arte fonte do ícone (1024×1024)
    └── Sources/MacMonitor/
        ├── MacMonitorApp.swift   # @main, MenuBarExtra (.window) + Window scenes
        ├── LegacyMigration.swift # migra preferências e banco do NetMonitor
        ├── AppState.swift        # estado observável compartilhado
        ├── SpeedtestRunner.swift # loop async: Ookla (principal) + librespeed-cli (fallback)
        ├── SNMPClient.swift      # execução do net-snmp via Process (SNMP v2c/v3)
        ├── SNMPDevice.swift      # modelo de dispositivo SNMP (UUID, host, versão, credenciais)
        ├── RouterModels.swift    # enums/structs SNMP (config, contadores, métricas)
        ├── RouterPoller.swift    # loop de polling dos dispositivos SNMP + agregação
        ├── SystemMetrics.swift   # modelos e SystemSampler (CPU, memória, disco)
        ├── SystemPoller.swift    # loop de amostragem da máquina + agregação por minuto
        ├── Measurement.swift     # modelo da medição
        ├── MeasurementStore.swift# SQLite (API C SQLite3) + migrações + purge por retenção
        ├── SettingsStore.swift   # UserDefaults (modo da barra, intervalos, retenção, dispositivos SNMP)
        ├── KeychainStore.swift   # senhas SNMPv3 no Keychain (contas por dispositivo)
        └── Views/
            ├── MenuView.swift    # painel da Barra de Menus (internet, máquina, roteadores, ações)
            ├── MetricComponents.swift # formatação, faixas de cor e linha de métrica
            ├── HistoryView.swift # janela de histórico de internet com Swift Charts
            ├── SystemView.swift  # janela da máquina: tempo real e histórico
            ├── RouterView.swift  # janela de monitoramento (seletor de dispositivo)
            └── SettingsView.swift# janela de configurações
```

## Documentação de arquitetura

- **[`docs/plano.md`](docs/plano.md)** — fonte de verdade da arquitetura do MacMonitor (componentes, diagrama, estrutura). Leia antes de qualquer alteração no sistema.
- **[`docs/adrs/`](docs/adrs/)** — decisões de arquitetura registradas (ADRs). Alterações estruturais exigem um novo ADR numerado, no mesmo formato dos existentes.
