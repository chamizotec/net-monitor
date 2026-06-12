# ADR 0002 — Persistência em SQLite local com retenção configurável

- **Data:** 2026-06-12
- **Status:** Aceito

## Contexto

O NetMonitor executa medições de velocidade periodicamente (default a cada 15 minutos) e precisa guardar o histórico para exibição em gráficos e tabelas na janela de histórico. O usuário pediu que os dados expirem automaticamente, com retenção de aproximadamente 1 mês, para que o banco não cresça indefinidamente.

Os dados são simples e estruturados (uma linha por medição: timestamp, download, upload, ping, jitter, perda de pacotes, servidor, ISP), o volume é baixo (cerca de 96 registros/dia no intervalo default) e o acesso é local, por um único processo.

## Decisão

- Persistir as medições em um banco **SQLite local** em `~/Library/Application Support/NetMonitor/history.db`.
- Acessar o SQLite diretamente pela **API C SQLite3** (módulo `SQLite3` do sistema), **sem dependências externas** — sem GRDB, SQLite.swift ou similares.
- Tabela única `measurements` com as colunas: timestamp, download_mbps, upload_mbps, ping_ms, jitter_ms, packet_loss, servidor, ISP.
- **Retenção configurável** nas configurações do app, com **default de 30 dias**.
- **Purge automático após cada gravação:** logo depois de inserir uma medição, apagar todos os registros mais antigos que `retention_days`. O valor é relido a cada ciclo, então mudanças na configuração se aplicam sem reiniciar o app.

## Alternativas consideradas

1. **Core Data / SwiftData:** abstração pesada demais para uma tabela única; SwiftData exigiria versões mais recentes do macOS e adicionaria complexidade de modelagem sem benefício real.
2. **Bibliotecas wrapper (GRDB, SQLite.swift):** API mais ergonômica, mas introduzem dependência externa de terceiros para um caso de uso trivial; a API C do SQLite3 já vem no sistema.
3. **Arquivos JSON/CSV append-only:** simples de escrever, mas tornam consultas por período (24h/7d/30d) e o purge por idade ineficientes e propensos a erro.
4. **Purge agendado em background (timer separado):** mais peças móveis; como cada gravação já roda em loop periódico, purgar imediatamente após cada inserção mantém o banco limpo sem agendamento adicional.

## Consequências

- Zero dependências externas de persistência: o app compila apenas com o SDK do sistema.
- O código de acesso ao banco (`MeasurementStore.swift`) é mais verboso (bind/step/finalize manuais), exigindo cuidado com o gerenciamento de statements e erros do SQLite.
- O tamanho do banco fica naturalmente limitado pela retenção (≈ 2.900 registros com default de 30 dias e intervalo de 15 min) — desempenho nunca será um problema.
- Mudanças no schema da tabela `measurements` são alterações estruturais e devem gerar um novo ADR (conforme regra de governança).
- Os dados ficam restritos à máquina do usuário; não há sincronização ou backup automático além do que o próprio macOS (Time Machine etc.) fizer.
