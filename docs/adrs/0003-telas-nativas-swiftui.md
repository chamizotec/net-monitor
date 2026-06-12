# ADR 0003 — Telas nativas SwiftUI em vez de dashboard no navegador

- **Data:** 2026-06-12
- **Status:** Aceito

## Contexto

Além da Barra de Menus, o NetMonitor precisa de duas interfaces mais ricas: uma janela de **histórico** (gráficos de download/upload/ping ao longo do tempo, seletor de período e tabela das últimas medições) e uma janela de **configurações** (intervalo entre testes e dias de retenção).

A concepção original do projeto previa um dashboard web servido localmente e aberto no navegador. O usuário rejeitou explicitamente essa abordagem: **requisito explícito de que não haja nenhuma tela no navegador** — toda a interface deve ser nativa.

Com a stack Swift/SwiftUI já decidida no ADR 0001, o framework **Swift Charts** (macOS 13+) cobre a necessidade de gráficos sem nenhuma dependência externa.

## Decisão

- Todas as telas do NetMonitor serão **janelas nativas SwiftUI**:
  - **Histórico** (`HistoryView`): cena `Window` com gráficos em **Swift Charts**, seletor de período (24h, 7 dias, 30 dias) e tabela das últimas medições.
  - **Configurações** (`SettingsView`): cena `Settings` nativa do SwiftUI, persistindo em `UserDefaults`.
- Nenhum servidor HTTP local, nenhum HTML/JS embutido, nenhuma chamada ao navegador.

## Alternativas consideradas

1. **Dashboard web local (concepção original):** servidor HTTP local + página com biblioteca de gráficos JS. Vetado pelo requisito explícito do usuário; além disso, adicionaria um servidor rodando em background e uma stack web inteira a manter.
2. **WKWebView embutida no app:** tecnicamente "dentro do app", mas continua sendo uma tela web (HTML/JS), contrariando o espírito do requisito e somando complexidade de ponte nativa↔web.
3. **AppKit + bibliotecas de gráficos de terceiros (ex.: DGCharts):** nativo, mas adiciona dependência externa e mais código; Swift Charts é da própria Apple, integra direto com SwiftUI e atende todos os gráficos necessários.

## Consequências

- Experiência consistente com o macOS: janelas, atalhos, modo escuro e acessibilidade funcionam de graça.
- Swift Charts reforça o requisito de **macOS 14+** já estabelecido pelo ADR 0001 (o framework existe desde o 13, mas o alvo do app é 14+).
- Nenhuma superfície de rede local exposta (sem servidor HTTP), reduzindo superfície de ataque e consumo de recursos.
- Os gráficos ficam limitados ao que o Swift Charts oferece; para o caso de uso (séries temporais de velocidade/ping) isso é mais que suficiente.
- A janela de histórico lê diretamente do `MeasurementStore` (SQLite, ADR 0002), sem camada intermediária de API.
