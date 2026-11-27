# ADR 0009 — Troca do speedtest CLI da Ookla pelo librespeed-cli

- **Data:** 2026-11-26
- **Status:** Aceito (parcialmente superado pelo ADR 0010: a Ookla volta a ser a fonte principal e o librespeed-cli passa a ser o fallback)
- **Supera parcialmente:**
  - ADR 0001: o executor do teste deixa de ser o speedtest CLI da Ookla. A stack Swift/SwiftUI continua valendo.
  - ADR 0004: o tap de confiança passa a ser `librespeed/tap` (em vez de `teamookla/speedtest`). O mecanismo de `brew trust` continua valendo.

## Contexto

O app executava `speedtest -f json --accept-license --accept-gdpr` (CLI da Ookla) a cada 15 minutos. A partir de 2026-11-26 o CLI passou a recusar as execuções com `UnknownException` e a mensagem "Too many requests". A própria Ookla restringe o uso do CLI a **uso pessoal, não comercial, em um único computador**, e aplica limites de requisição por IP. Como o app roda em loop, o bloqueio tende a se repetir.

O [librespeed-cli](https://github.com/librespeed/speedtest-cli) é um cliente de linha de comando, em Go e com licença LGPL-3.0, para os servidores públicos do projeto [LibreSpeed](https://librespeed.org). Ele roda o mesmo tipo de teste (ping, jitter, download e upload) e aceita `--json`.

## Decisão

- **Executor:** `librespeed-cli --json`, instalado pela fórmula `librespeed/tap/librespeed-cli` (Homebrew). O binário é procurado em `/opt/homebrew/bin/librespeed-cli` ou `/usr/local/bin/librespeed-cli`.
- **Formato de saída:** o `--json` emite um **array** com um objeto por teste. O `SpeedtestRunner` usa o primeiro. O modelo é `LibreSpeedResult` (substitui `SpeedtestResult`).
- **Unidades:** `download` e `upload` vêm em **Mbps** (a documentação do projeto diz bit/s, mas o valor confere com o volume transferido e a duração do teste). `ping` e `jitter` vêm em ms.
- **Campos:** `server.name` vira o servidor exibido; `client.org` vira o ISP; `packetLoss` não existe no LibreSpeed e é gravado como `0`.
- **Schema do SQLite inalterado** (ADR 0002). A coluna `packet_loss` continua existindo, com 0 para as medições novas.
- **`install.sh`:** instala com `brew tap librespeed/tap`, confia no tap com `brew trust librespeed/tap` (mesmo padrão do ADR 0004) e atualiza apenas quando `brew outdated --quiet` retorna algo. A checagem anterior dependia do código de saída de `brew outdated`, que é sempre 0.

## Alternativas consideradas

1. **Manter o CLI da Ookla e aguardar o bloqueio passar:** o bloqueio já se repetiu e tende a voltar com o intervalo de 15 minutos. A licença também não cobre o uso que o app faz.
2. **Usar o projeto web [librespeed/speedtest](https://github.com/librespeed/speedtest):** é um frontend para navegador com backend em PHP ou Go, não um CLI. Exigiria um navegador headless, o que contraria a stack nativa do ADR 0001.
3. **Implementar um cliente próprio de teste (HTTP de download e upload):** mais controle, mas muito mais código e risco de resultados pouco confiáveis, sem ganho que justifique.

## Consequências

- **Medições antigas e novas não são comparáveis diretamente.** Os servidores e os algoritmos de teste são diferentes. Os gráficos do histórico vão mostrar uma quebra de série na data da troca.
- **Perda de pacotes deixa de ser medida.** A tabela e o gráfico de histórico mostram `0.0` para as medições novas.
- **ISP pode vir vazio.** O campo `client.org` não veio preenchido no teste de referência.
- **Servidores são voluntários.** A lista pública tem cerca de 20 servidores, sem nenhum no Brasil. O app escolhe o servidor automaticamente pelo ping, e o ping observado foi de 144 ms até Atlanta. Isso pode subestimar a velocidade em relação ao CLI da Ookla, que escolhia servidores mais próximos.
- **A fórmula não tem bottle pré-compilado.** O Homebrew compila a partir do código-fonte com Go, o que exige Command Line Tools compatíveis com a versão atual do Homebrew.
- **A versão do Homebrew pode diferir do binário testado.** A validação de formato e de unidades foi feita com o binário oficial v1.0.15 do GitHub, enquanto a fórmula do Homebrew estava na 1.0.12. Se o formato mudar em uma atualização, o `LibreSpeedResult` precisa ser ajustado.
- **Dependência de tap de terceiros mantida**, com a mesma confiança explícita já aceita no ADR 0004.
- **O CLI da Ookla não é mais usado.** Pode ser removido com `brew uninstall speedtest`. O `install.sh` não o remove automaticamente.
