# ADR 0012 — Monitoramento de CPU, memória e disco da máquina

- **Data:** 2026-11-26
- **Status:** Aceito
- **Complementa:** ADR 0002 (persistência SQLite e retenção): nova tabela e mesma retenção. Segue o padrão de loop assíncrono do ADR 0005 (`RouterPoller`).

## Contexto

O escopo do projeto passou a incluir a própria máquina (ADR 0011). Os requisitos são: CPU, memória e disco **em tempo real, com intervalo mínimo de 1 segundo**, mais histórico consultável. O app não pode pesar no sistema que está medindo, então o custo da amostragem a cada segundo importa.

## Decisão

### Coleta (`SystemMetrics.swift`, `actor SystemSampler`)

Tudo é lido por APIs do sistema, sem subprocessos (`top`, `vm_stat`, `iostat`), que seriam caros a cada segundo.

| Métrica | API | Observações |
|---|---|---|
| CPU | `host_processor_info` (`PROCESSOR_CPU_LOAD_INFO`) | Uso total, usuário e sistema, e carga por núcleo, calculados pelo delta de ticks entre duas leituras. A subtração é com wrapping (os contadores são de 32 bits). |
| Memória | `host_statistics64` (`HOST_VM_INFO64`) | "Usada" = (internal − purgeable) + wired + comprimida, em páginas, a definição do Monitor de Atividade. Detalha App, Wired e Comprimida. |
| Swap | `sysctl vm.swapusage` | Bytes em uso. |
| Pressão de memória | `sysctl kern.memorystatus_vm_pressure_level` | 1 = normal, 2 = atenção, 4 = crítica. |
| Disco (uso) | `URLResourceValues` do volume `/` | Total (`volumeTotalCapacity`) e livre (`volumeAvailableCapacityForImportantUsage`), com cache de 10 s, pois muda devagar. Reflete o contêiner APFS, não o volume de sistema selado que `df /` mostra. |
| Disco (E/S) | IOKit, `IOBlockStorageDriver`, propriedade `Statistics` | Soma de bytes lidos e escritos de todos os discos; a taxa em bytes/s vem do delta dividido pelo tempo (`systemUptime`). |

A primeira leitura só cria a base dos deltas (CPU e E/S ficam em 0); a seguinte, 1 s depois, já traz valores reais.

### Loop (`SystemPoller.swift`)

- Task assíncrona única na `@MainActor`, mesmo padrão do `RouterPoller`. O intervalo vem de `system_poll_seconds` (**padrão 1 s, mínimo 1 s**) e é relido a cada ciclo, então aplica sem reiniciar.
- A amostragem **roda sempre**, independentemente do que a Barra de Menus exibe (ADR 0013), para que o painel e o histórico estejam sempre atualizados.
- Cada amostra atualiza `AppState.systemSample` (valor atual) e `AppState.systemLive`, uma janela em memória de ~15 min usada pelos gráficos em tempo real.

### Persistência

- Nova tabela `system_metrics` em `history.db`, com **uma linha por minuto**, média das amostras do minuto: `timestamp`, `cpu_avg`, `cpu_max`, `mem_used_pct_avg`, `mem_used_bytes_avg`, `swap_used_bytes_avg`, `disk_used_pct` (último valor do minuto), `disk_read_mbs_avg`, `disk_write_mbs_avg`. Índice em `timestamp`.
- A tabela é criada por `CREATE TABLE IF NOT EXISTS` na inicialização; bancos existentes só ganham a tabela nova, sem alterar as demais.
- **Retenção:** o mesmo `retention_days` das outras tabelas, aplicado a cada minuto gravado (`purgeSystemMetrics(olderThanDays:)`).
- Volume de dados: 1.440 linhas por dia, ~43 mil em 30 dias. Desprezível diante dos 154 mil registros de `router_metrics`.

### Interface

- Nova janela **"Máquina — MacMonitor"** (`Views/SystemView.swift`): cartões de resumo (CPU, memória, disco, E/S), gráficos em tempo real (CPU, carga por núcleo, memória, E/S de disco) e histórico de 1 h, 24 h ou 7 dias lido de `system_metrics`, reduzido a ~500 pontos para o gráfico.
- As faixas de cor (verde < 60%, laranja < 85%, vermelho acima) ficam em `Views/MetricComponents.swift`.

## Alternativas consideradas

1. **Executar `top -l`, `vm_stat` e `iostat` periodicamente:** descartada. Um processo por segundo e por métrica custa mais que a própria medição, e exige parsing de texto.
2. **Gravar todas as amostras de 1 s no SQLite:** descartada. Seriam 86.400 linhas por dia sem ganho prático para o histórico; a média por minuto (com o máximo de CPU) basta. O tempo real fica só em memória.
3. **Tempo real só quando o painel estiver aberto:** descartada. Com a Barra de Menus em modo Máquina (ADR 0013) a amostragem é necessária o tempo todo, e o histórico precisaria de lacunas.
4. **Uso do disco por `df` ou `statfs("/")`:** descartada. No macOS moderno o volume `/` é o de sistema, selado e pequeno, e dá um percentual que não bate com o espaço realmente usado do contêiner APFS.
5. **Métricas por processo (top consumidores):** fora do escopo desta versão. Pode ser uma evolução, mas exige permissões e custo de amostragem maiores.
6. **Temperatura, bateria e GPU:** fora do escopo desta versão; dependem de SMC/IOKit privados ou de `powermetrics` (root).

## Consequências

- **Custo medido:** com amostragem de 1 s, o app ficou em ~0,3% de CPU com a Barra de Menus em modo Internet e em ~0,6% a 3,3% em modo Máquina (o título é redesenhado a cada segundo; ADR 0013). A memória residente ficou em ~33 MB.
- A definição de memória "usada" segue o Monitor de Atividade, mas o número pode diferir ligeiramente do dele, pois a leitura é feita em momentos distintos.
- O histórico da máquina só existe a partir da instalação desta versão; não há dados retroativos.
- **Granularidade do histórico:** picos de CPU menores que um minuto aparecem só no máximo do minuto (`cpu_max`). Picos de memória e E/S não são preservados individualmente.
- Se o app estiver fechado, não há amostragem: o histórico terá lacunas (o mesmo vale para as demais tabelas).
- A E/S de disco é o total de todos os discos físicos, não só do volume de boot.
