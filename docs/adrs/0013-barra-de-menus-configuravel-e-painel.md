# ADR 0013 — Barra de Menus configurável (Internet ou Máquina) e painel completo

- **Data:** 2026-11-26
- **Status:** Aceito
- **Supera parcialmente:** ADR 0003 no que diz respeito ao menu da Barra de Menus. Ele deixa de ser um menu nativo (`.menu`) e passa a ser um painel em janela (`.window`). As janelas nativas de histórico e configurações do ADR 0003 continuam como estão.

## Contexto

Com o monitoramento da máquina (ADR 0012), o texto da Barra de Menus precisa mostrar ou a internet (`↓ 245 ↑ 31 Mbps`) ou a máquina (CPU, memória e disco), e o espaço na barra é pequeno. O requisito do usuário é:

- uma **configuração** para escolher qual dos dois aparece na barra;
- ao clicar na barra, **sempre ver todas as informações atuais**, independentemente da escolha, além dos itens para abrir o histórico.

O estilo de menu nativo do `MenuBarExtra` (`.menu`) tem uma limitação: o conteúdo é congelado enquanto o menu está aberto. Com dados que mudam a cada segundo, o painel ficaria desatualizado.

## Decisão

- **Modo da barra:** nova preferência `menubar_mode` (`internet` ou `machine`, padrão `internet`), enum `MenuBarMode` em `SettingsStore.swift`, editável em Configurações > Geral > "Exibir na Barra de Menus" (seletor segmentado). A mudança vale na hora, via `@AppStorage`.
  - **Internet:** o título de antes (`↓ 245.3 ↑ 31.2 Mbps`; `…` durante o teste, `!` em erro).
  - **Máquina:** `CPU 35% · MEM 82% · DSK 95%`.
  - A construção do título fica em `AppState.menuBarTitle(for:)`.
- **Intervalo da máquina:** preferência `system_poll_seconds` (1 a 60 s, padrão 1) na mesma aba, ADR 0012.
- **Painel em janela:** `MenuBarExtra` com `.menuBarExtraStyle(.window)`, para que os valores atualizem ao vivo enquanto o painel está aberto. Conteúdo (`Views/MenuView.swift`, largura 340):
  1. **Internet:** download, upload, ping, jitter, servidor, ISP, horário da última medição, nota de fallback (ADR 0010), indicador de teste em andamento e erro.
  2. **Máquina:** CPU, memória (com pressão) e disco, com barra e cor por faixa (`MetricRow`), mais a E/S de disco.
  3. **Roteadores:** só quando há monitoramento SNMP ativo; status por dispositivo e a taxa da interface mais ativa.
  4. **Ações:** Testar internet agora, Histórico de internet…, Máquina: tempo real e histórico…, Roteador…, Configurações…, Iniciar no login, Sair.
- **Sempre amostrando:** o `SystemPoller` roda independentemente do modo escolhido (ADR 0012). O modo só decide o texto da barra.

## Alternativas consideradas

1. **Manter o `.menu` e mostrar a máquina como itens do menu:** descartada. O conteúdo não atualiza com o menu aberto, justamente quando o usuário está olhando.
2. **Exibir internet e máquina juntas no título:** descartada. Fica longo demais, ocupa espaço da barra e é cortado em telas com muitos itens de menu. O seletor resolve com uma configuração simples.
3. **Alternar o modo automaticamente (rodízio a cada N segundos):** descartada. O texto mudando sozinho distrai e dificulta a leitura.
4. **Dois itens separados na Barra de Menus (um para cada área):** descartada por ora. Dobra o espaço ocupado, e o painel único já mostra tudo. Pode ser reconsiderada.
5. **Painel apenas quando uma janela é aberta, sem popover:** descartada. O requisito é ver tudo ao clicar na barra.

## Consequências

- O painel passa a ter aparência de popover, não de menu nativo: os itens de ação usam um estilo próprio (`RowButtonStyle`, com destaque ao passar o mouse). Atalhos de teclado e navegação por setas do menu nativo não se aplicam.
- **Ações que abrem janelas** chamam `openWindow` e `NSApp.activate(ignoringOtherApps:)` no próprio `MenuView`, pois o app é `LSUIElement` e a janela não vem para a frente sozinha. O painel não é fechado explicitamente: fica a cargo do comportamento padrão do estilo `.window`, que o dispensa ao perder o foco.
- **Custo do título dinâmico, medido:** no modo Máquina o título muda a cada segundo e o app usou ~0,6% a 3,3% de CPU (~33 MB); no modo Internet, em que o título quase não muda, ~0,3%. Quem quiser reduzir o custo pode aumentar o intervalo da máquina nas Configurações.
- Em modo Máquina, a velocidade da internet só aparece ao abrir o painel.
- A largura do título da barra varia com os valores (por exemplo, `CPU 5%` vs. `CPU 100%`); isso pode deslocar os itens à esquerda dele na Barra de Menus.
