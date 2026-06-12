# ADR 0005 — Monitoramento do roteador via SNMPv3 com o net-snmp embutido no macOS

- **Data:** 2026-06-12
- **Status:** Aceito

## Contexto

O NetMonitor passou a monitorar também o roteador da rede local (default `192.168.1.1`) via SNMPv3: tráfego em tempo real por interface, uptime, informações do dispositivo e contadores de erros/descartes. Isso exige falar o protocolo SNMPv3 (com autenticação e privacidade do modelo USM), coletar OIDs da IF-MIB periodicamente, calcular taxas a partir de contadores e persistir histórico — tudo mantendo a filosofia do projeto de não adicionar dependências externas (ver ADR 0001 e ADR 0002).

O macOS já traz o net-snmp 5.6.2 embutido (`/usr/bin/snmpget`, `/usr/bin/snmpbulkwalk`), e o app já tem um padrão estabelecido de executar ferramentas de linha de comando via subprocesso (`SpeedtestRunner` com o speedtest CLI). Há ainda uma restrição de segurança importante: as senhas SNMPv3 não podem aparecer na linha de comando, pois argumentos de processos são visíveis a qualquer usuário via `ps`.

## Decisão

- **Cliente SNMP por subprocesso:** usar o net-snmp 5.6.2 embutido no macOS (`/usr/bin/snmpget` e `/usr/bin/snmpbulkwalk`) executado via `Process` (`SNMPClient.swift`), sem nenhuma biblioteca SNMP adicional.
- **Senhas fora da linha de comando:** para cada execução, gerar um `snmp.conf` temporário com permissão `0600` contendo as credenciais (`defSecurityName`, `defAuthType`, `defPrivType`, `defAuthPassphrase`, `defPrivPassphrase`, `defSecurityLevel`), apontado pela variável de ambiente `SNMPCONFPATH` e removido logo após o uso. Os comandos recebem apenas host, versão e OIDs.
- **Armazenamento das credenciais:** senhas SNMPv3 (autenticação e privacidade) guardadas no **Keychain** (framework Security); os demais campos de configuração (host, usuário, nível de segurança, protocolos, intervalo de polling) em **UserDefaults**, como as demais preferências do app.
- **Cálculo de taxas:** taxas de tráfego (Mbps) por interface calculadas pelo **delta dos contadores de 64 bits** da IF-MIB (`ifHCInOctets`/`ifHCOutOctets`) dividido pelo tempo decorrido entre polls; deltas de erros/descartes calculados por ciclo da mesma forma.
- **Tempo real vs. histórico:** o `RouterPoller` mantém uma **janela em memória de ~15 minutos** de amostras para os gráficos em tempo real; a cada minuto fechado grava a **média agregada por minuto e por interface** na tabela `router_metrics` do mesmo SQLite (`history.db`), reutilizando o purge por `retention_days` já existente (ADR 0002).

## Alternativas consideradas

1. **Biblioteca SNMP nativa em Swift:** não existe opção madura no ecossistema com suporte a SNMPv3/USM (autenticação e privacidade); as bibliotecas disponíveis cobrem no máximo v1/v2c ou estão abandonadas, e adicionariam dependência externa contrariando o padrão do projeto.
2. **Implementação própria do protocolo SNMPv3:** implementar USM (descoberta de engine ID, localização de chaves, HMAC, criptografia DES/AES) tem complexidade desproporcional ao benefício, com alta superfície para erros de segurança.
3. **Gravar amostras brutas no SQLite (cada poll):** com polling default de 10s seriam ~8.640 linhas/dia por interface — volume alto sem ganho real para os gráficos históricos. A média agregada por minuto reduz o volume em ~6× e é suficiente para as visualizações de 1h/24h/7d.

## Consequências

- Zero dependências novas: o app continua compilando apenas com o SDK do sistema e usando binários já presentes no macOS.
- As senhas nunca aparecem em `ps` nem em logs de shell; o ponto sensível passa a ser o arquivo `snmp.conf` temporário, mitigado pela permissão `0600` e remoção imediata após o uso.
- **Limitação de protocolos:** o net-snmp 5.6.2 do macOS suporta apenas **MD5/SHA-1** (autenticação) e **DES/AES-128** (privacidade). Roteadores configurados com SHA-256/AES-256 exigiriam um net-snmp mais novo (ex.: via Homebrew) ou ajuste da configuração do roteador para SHA-1/AES-128.
- A tabela `router_metrics` é uma mudança de schema do banco — registrada por este ADR, conforme a regra de governança; mudanças futuras nesse schema exigem novo ADR.
- A dependência do formato de saída do net-snmp (`-On -Oq`) cria acoplamento ao parsing textual; uma atualização do binário pelo sistema poderia exigir ajustes no `SNMPClient.swift`.
- A janela em memória de ~15 minutos se perde ao reiniciar o app; apenas as médias por minuto persistidas sobrevivem.
