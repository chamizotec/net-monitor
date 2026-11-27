# ADR 0001 — Stack nativa Swift/SwiftUI para o NetMonitor

- **Data:** 2026-06-12
- **Status:** Aceito (a escolha do executor do teste foi ampliada pelos ADRs 0009 e 0010: Ookla como fonte principal e librespeed-cli como fallback)

## Contexto

O NetMonitor é um monitor de velocidade de internet para macOS que executa o speedtest CLI da Ookla em loop, exibe os resultados em tempo real na Barra de Menus e oferece histórico e configurações ao usuário.

No início do projeto, a stack escolhida foi Python com a biblioteca `rumps` para o ícone na Barra de Menus, complementada por um dashboard web para visualização do histórico. Essa abordagem trazia problemas: dependência de um runtime Python instalado e gerenciado fora do app, integração limitada do `rumps` com recursos modernos do macOS, dificuldade de distribuir como um aplicativo único em `/Applications` e a necessidade de abrir o navegador para qualquer visualização rica — algo que o usuário rejeitou explicitamente.

O ambiente de desenvolvimento já possui Xcode 26 / Swift 6.3, o que viabiliza uma solução totalmente nativa sem custo adicional de setup.

## Decisão

O NetMonitor será um aplicativo 100% nativo macOS, escrito em Swift com SwiftUI:

- **`MenuBarExtra`** (SwiftUI, macOS 14+) para o ícone e o menu na Barra de Menus, com título dinâmico mostrando download/upload em tempo real.
- **SwiftPM** como sistema de build (executável empacotado como bundle `.app` e instalado em `/Applications`).
- **`LSUIElement = true`**: o app roda apenas na Barra de Menus, sem ícone no Dock.
- Loop de medição com **Swift Concurrency** (Task async) executando `speedtest -f json` via `Process`.
- Janelas de histórico e configurações como cenas SwiftUI nativas (ver ADR 0003).

Esta decisão **supera a escolha anterior de Python + rumps + dashboard web** feita no início do projeto; aquela stack fica descontinuada.

## Alternativas consideradas

1. **Python + rumps + dashboard web (escolha original):** rápido de prototipar, mas depende de runtime externo, tem UI limitada na Barra de Menus e obriga o uso do navegador para o histórico — vetado pelo usuário.
2. **Electron/Tauri:** multiplataforma, porém pesado (Electron) ou com camada web embutida (ambos), contrariando o requisito de interface nativa; consumo de memória desproporcional para um utilitário de Barra de Menus.
3. **Objective-C/AppKit puro:** nativo, mas com muito mais código boilerplate; SwiftUI com `MenuBarExtra` e Swift Charts cobre todas as necessidades com menos código e melhor manutenção.

## Consequências

- O app passa a exigir **macOS 14+ (Sonoma)** por causa do `MenuBarExtra` estável e do Swift Charts.
- Distribuição simples: binário único dentro de `NetMonitor.app`, sem dependências de runtime (apenas o speedtest CLI via Homebrew).
- Todo o código anterior em Python/rumps é descartado; a base de código passa a ser exclusivamente Swift.
- O build exige Xcode/Swift toolchain na máquina de desenvolvimento (já disponível no ambiente).
- Integração nativa com recursos do sistema (ex.: "Iniciar no login" via `SMAppService`) fica direta, sem workarounds.
