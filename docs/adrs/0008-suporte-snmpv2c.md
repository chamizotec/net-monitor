# ADR 0008 — Suporte a SNMPv2c por dispositivo (versão v2c/v3)

- **Data:** 2026-06-12
- **Status:** Aceito

## Contexto

O monitoramento SNMP foi implementado exclusivamente com SNMPv3 (ADRs 0005 e 0007). Na rede do usuário, porém, o gateway TP-Link ER605 (Omada, `192.168.1.1`) **não responde a nenhuma consulta SNMPv3** vinda da subnet do Mac (`192.168.31.0/24`, atrás de NAT duplo): todas as combinações de protocolos (authPriv/authNoPriv × SHA/MD5 × AES/DES) terminam em timeout puro — o agente v3 do firmware nem responde à descoberta de engine ID. Já o **SNMPv1&v2c do mesmo equipamento responde normalmente** (community de leitura, Trusted Host `0.0.0.0`), validado com `snmpget` de sysName/sysDescr/sysUpTime e `snmpbulkwalk` da IF-MIB.

Para monitorar esse dispositivo (e outros equipamentos domésticos que só falam v1/v2c), o app precisa suportar SNMPv2c — uma mudança no modelo de configuração (`SNMPDevice`), no formato do `snmp.conf` gerado e na UI do editor de dispositivos.

## Decisão

- **Versão por dispositivo:** o `SNMPDevice` ganha o campo `version` (`SNMPVersion`: `v2c` ou `v3`), com **default `v3` na decodificação** — listas JSON persistidas antes do campo existir continuam válidas e mantêm o comportamento original (contrato do ADR 0007).
- **Community no Keychain, reusando a conta de autenticação:** a community v2c é um segredo e fica **fora do UserDefaults**. Ela é guardada na mesma conta Keychain da senha de autenticação do dispositivo (`auth-<uuid>`), já que os dois campos são mutuamente exclusivos por versão. Nenhuma conta nova, e a remoção do dispositivo (`deletePasswords`) já limpa a community.
- **`SNMPClient`:** o argumento de versão passa a ser derivado do config (`-v2c` ou `-v3`) e o `snmp.conf` temporário (mesmo mecanismo 0600 + `SNMPCONFPATH` do ADR 0005) é gerado por versão: `defVersion 2c` + `defCommunity <community>` para v2c; as linhas USM existentes para v3.
- **UI:** o editor de dispositivo ganha um picker segmentado "Versão" (v2c/v3). Em v2c só aparece o campo "Community (leitura)" (`SecureField`); em v3, os campos USM existentes. O "Testar conexão" usa a versão selecionada.

## Alternativas consideradas

1. **Conta Keychain própria para a community (`community-<uuid>`):** mais explícito, porém exige nova conta, alteração no `deletePasswords` e migração; o reuso de `auth-<uuid>` dá o mesmo nível de proteção sem código novo, e os campos nunca coexistem.
2. **Community em UserDefaults junto com a lista de dispositivos:** mais simples, mas violaria a regra estabelecida no ADR 0005 de nunca persistir segredos SNMP fora do Keychain (a community v2c dá acesso de leitura completo ao equipamento).
3. **Corrigir o SNMPv3 do ER605 em vez de suportar v2c:** o agente v3 do firmware não responde nem à descoberta de engine (timeout sem erro de credencial) a partir de outra subnet; não há ajuste disponível na UI do equipamento que resolva, e a única alternativa seria mover o Mac para a subnet 192.168.1.0/24 — restrição de rede, não do app.
4. **Suportar também SNMPv1:** o net-snmp aceitaria `defVersion 1`, mas v1 não tem os contadores de 64 bits (`ifHC*`) da IF-MIB que o cálculo de taxas usa; v2c é o mínimo necessário.

## Consequências

- Dispositivos que só expõem v1/v2c (caso do ER605 fora da subnet local) passam a ser monitoráveis; o restante do pipeline (polling, deltas, agregação por minuto, `router_metrics`) é idêntico para as duas versões.
- **Segurança rebaixada por escolha do usuário:** v2c trafega a community em texto claro na rede local e não tem privacidade; o app mantém v3 como default e v2c é opt-in por dispositivo.
- O significado da conta Keychain `auth-<uuid>` passa a depender do campo `version` do dispositivo (senha auth em v3, community em v2c); ao alternar a versão de um dispositivo no editor e salvar, o valor da conta é sobrescrito pelo segredo da versão escolhida.
- O campo `version` é decodificado com `decodeIfPresent` + default; campos futuros no `SNMPDevice` devem seguir o mesmo padrão (ADR 0007).
