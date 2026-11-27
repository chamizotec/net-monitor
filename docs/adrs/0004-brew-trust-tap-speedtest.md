# ADR 0004 — Confiança explícita no tap teamookla/speedtest no install.sh

- **Data:** 2026-06-12
- **Status:** Aceito (o tap `teamookla/speedtest` continua em uso; o mesmo mecanismo de confiança passou a valer também para o tap `librespeed/tap` — ADRs 0009 e 0010)

## Contexto

A partir do Homebrew 5.1, fórmulas de taps de terceiros não são mais carregadas automaticamente: o Homebrew recusa qualquer operação (`brew install`, `brew upgrade`, `brew outdated`) sobre fórmulas de um tap não confiável, exigindo que o usuário execute `brew trust <tap>` uma vez. O speedtest CLI da Ookla vem do tap de terceiros `teamookla/speedtest`, então o `install.sh` passou a falhar em máquinas com Homebrew >= 5.1 com o erro "Refusing to load formula ... from untrusted tap".

## Decisão

O `install.sh` passa a registrar confiança no tap automaticamente antes de qualquer operação com a fórmula:

- Uma função `trust_speedtest_tap` executa `brew trust teamookla/speedtest`, que é não interativo e idempotente (repetir o comando é inofensivo).
- A função só roda se o subcomando `trust` existir (`brew commands --quiet | grep -qx trust`), mantendo compatibilidade com versões do Homebrew anteriores à 5.1, que não têm o comando.
- Ela é chamada nos dois caminhos: instalação nova (logo após `brew tap`) e verificação/atualização de uma instalação existente (antes de `brew outdated`/`brew upgrade`).

## Alternativas consideradas

1. **Instruir o usuário a rodar `brew trust` manualmente:** quebraria a proposta do `install.sh` de instalação completa em um comando.
2. **`brew trust --formula teamookla/speedtest/speedtest` (confiar só na fórmula):** funciona, mas o tap contém apenas o speedtest; confiar no tap inteiro é equivalente na prática e cobre renomeações futuras da fórmula.
3. **Baixar o binário do speedtest direto do site da Ookla:** elimina a dependência do tap, mas perde a gestão de versões/atualizações do Homebrew e adiciona lógica de download/verificação ao script.

## Consequências

- O `install.sh` volta a funcionar sem interação em Homebrew >= 5.1 e continua compatível com versões anteriores.
- O script passa a registrar uma decisão de confiança em nome do usuário (tap oficial da Ookla, mesmo origem da fórmula que já seria instalada — risco inalterado na prática).
- Se o Homebrew mudar novamente o mecanismo de confiança, apenas a função `trust_speedtest_tap` precisa ser ajustada.
