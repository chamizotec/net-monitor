# ADR 0010 — Ookla como fonte principal e librespeed-cli como fallback

- **Data:** 2026-11-26
- **Status:** Aceito
- **Supera parcialmente:** ADR 0009. A decisão de abandonar a Ookla é revertida: ela volta a ser a fonte principal e o librespeed-cli (ADR 0009) passa a ser o fallback. Os detalhes do librespeed-cli (formato do JSON, unidades, campos, tap `librespeed/tap`) continuam valendo.

## Contexto

O ADR 0009 trocou a Ookla pelo librespeed-cli depois do erro "Too many requests" (`UnknownException`) do CLI da Ookla. Na prática, a troca piorou a qualidade da medição:

- A lista pública do LibreSpeed não tem servidor no Brasil. O app passou a medir contra Atlanta ou Nova York, com ping de ~140 ms, e o download caiu de 175–260 Mbps (Ookla, servidores de São Paulo, ping de ~20 ms) para 35–49 Mbps com o padrão do librespeed-cli (3 conexões).
- O bloqueio da Ookla se mostrou **intermitente**: o erro apareceu às 17:08 e, às 17:44 do mesmo dia, o CLI voltou a funcionar normalmente (download de ~248 Mbps, upload de ~93 Mbps, servidor de São Paulo).

Foi feita uma calibração do número de conexões paralelas (`--concurrent`) do librespeed-cli, que sempre escolheu servidores dos EUA:

| Conexões | Download | Upload | Dados por teste |
|---|---|---|---|
| 3 (padrão) | 15 a 49 Mbps | ~50 Mbps | ~125 MB |
| 8 | 92 Mbps | 57 Mbps | n/d |
| 16 | 130 a 172 Mbps | 62 a 81 Mbps | ~490 MB |
| 32 | 147 Mbps | 67 Mbps | ~570 MB |
| 64 | 133 Mbps | 62 Mbps | ~690 MB |

## Decisão

- **Fonte principal:** `speedtest -f json --accept-license --accept-gdpr` (CLI da Ookla). O parser da Ookla foi restaurado como `OoklaResult` (`Measurement.swift`).
- **Fallback:** quando a Ookla falha por qualquer motivo (limite de requisições, binário ausente, saída inválida, erro do processo), o **mesmo ciclo** tenta `librespeed-cli --json --concurrent 16`. O valor 16 foi escolhido pela calibração acima: o ganho para em torno de 16 conexões e valores maiores só aumentam o consumo de dados.
- **Pausa da Ookla:** se o erro for de limite de requisições (texto "Limit reached" ou "Too many requests" na saída), a Ookla não é tentada de novo por **1 hora** (`ooklaCooldown`, só em memória). Isso evita insistir a cada ciclo de 15 minutos enquanto o bloqueio durar. O estado é perdido ao reiniciar o app, que então tenta a Ookla uma vez.
- **Se as duas falharem:** o erro exibido junta as duas mensagens ("Todas as fontes falharam. Ookla: …. LibreSpeed: …").
- **Indicação na interface:** o `AppState` ganha `fallbackNote`, mostrado no menu quando a medição vem do fallback (por exemplo, "Fonte: librespeed-cli (fallback: Ookla recusou por limite de requisições)"). É `nil` quando a Ookla foi usada.
- **Schema do SQLite inalterado** (ADR 0002). Não há coluna de origem da medição.
- **`install.sh`:** instala as duas ferramentas. A Ookla é obrigatória. O librespeed-cli é opcional: se a instalação falhar (por exemplo, Command Line Tools desatualizadas, já que a fórmula não tem bottle), o script emite um aviso e continua.

## Alternativas consideradas

1. **Só librespeed-cli (ADR 0009):** descartada. Sem servidor no Brasil, mesmo com 16 conexões o resultado fica abaixo do da Ookla e varia bastante entre execuções.
2. **Só Ookla:** descartada. Quando o bloqueio ocorre, o app fica sem medição até ele passar.
3. **Mais de 16 conexões no fallback:** descartada. Com 32 e 64 conexões não houve ganho, e o consumo de dados passou de 570 MB por teste.
4. **Fallback para Cloudflare (`speed.cloudflare.com`) ou M-Lab NDT:** ambos têm servidores em São Paulo e seriam mais precisos que o LibreSpeed. Não foi implementado porque exigiria um novo executor e um novo formato de saída. Fica como evolução possível.
5. **Persistir a pausa da Ookla em `UserDefaults`:** descartada por ora. Uma tentativa extra após reiniciar o app tem custo baixo.

## Consequências

- **Medições do fallback não são comparáveis com as da Ookla.** Na calibração, o download com 16 conexões ficou entre ~50% e ~70% do valor da Ookla (130 a 172 Mbps contra ~248 Mbps medidos pela Ookla no mesmo período). O histórico mistura as duas fontes sem coluna de origem. O nome do servidor (por exemplo, "Atlanta, United States (Clouvider)") é o único indício nos dados, e o menu mostra a nota de fallback para a última medição.
- **Perda de pacotes e ISP:** nas medições do fallback, a perda de pacotes é sempre 0 e o ISP pode vir vazio (ADR 0009).
- **Consumo de dados maior que o documentado antes.** Medido: ~440 MB por teste com a Ookla (a ~250/93 Mbps) e ~490 MB com o fallback a 16 conexões. Com o intervalo padrão de 15 minutos, isso soma dezenas de GB por dia, e o intervalo pode ser aumentado nas configurações.
- **Duas dependências externas** para manter, ambas em taps de terceiros com `brew trust` (ADR 0004).
- **Dependência de build do fallback:** a fórmula do librespeed-cli não tem bottle, então o Homebrew a compila e exige Command Line Tools compatíveis com a versão dele.
- **A pausa da Ookla é de 1 hora, por escolha.** O bloqueio observado durou menos de 40 minutos, mas o usuário relatou bloqueios mais longos em outros dias. Se isso se confirmar, o `ooklaCooldown` pode ser aumentado.
