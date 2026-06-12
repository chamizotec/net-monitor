# ADR 0006 — Permissão de Rede Local (TCC) declarada no Info.plist

- **Data:** 2026-06-12
- **Status:** Aceito

## Contexto

O monitoramento do roteador (ADR 0005) envia pacotes SNMP em UDP/161 para um endereço da rede local, por meio de subprocessos (`/usr/bin/snmpget`, `/usr/bin/snmpbulkwalk`) spawnados pelo app. Nas versões recentes do macOS (Sequoia+), qualquer acesso de um app à rede local — inclusive o tráfego gerado por processos filhos, que é atribuído ao app responsável — está sujeito à permissão de privacidade **Rede Local** (Local Network, framework TCC/NetworkExtension). Sem a permissão concedida, o tráfego UDP é descartado silenciosamente e a consulta SNMP falha como **timeout**, indistinguível de um roteador sem agente SNMP.

Durante o diagnóstico de um timeout reportado pelo usuário, constatou-se que o `Info.plist` do app não declarava `NSLocalNetworkUsageDescription` e que o registro do NetMonitor no banco de regras do sistema (`com.apple.networkextension.plist`) estava no estado default não-concedido. Mesmo que a causa imediata daquele timeout fosse outra (agente SNMP não respondendo no roteador), a ausência da declaração é um defeito latente que impediria o app de funcionar com o SNMP do roteador habilitado.

## Decisão

- Declarar **`NSLocalNetworkUsageDescription`** no `NetMonitor/Resources/Info.plist`, com texto explicando o uso (consulta SNMP ao roteador da rede local). O bundle montado pelo `install.sh` passa a carregar essa chave; nenhuma mudança no fluxo de instalação foi necessária, pois o script já copia o `Info.plist` para o bundle.
- O **prompt de permissão é disparado pelo próprio polling**: a primeira consulta SNMP (botão "Testar conexão" ou ciclo do `RouterPoller`) gera o tráfego de rede local que faz o sistema exibir o diálogo. Não foi adicionado código extra de "pré-aquecimento" da permissão.
- Aproveitando o mesmo diagnóstico (não estrutural, registrado aqui por completude): o `SNMPClient` passou a usar timeout de **5s com 1 retentativa** (`-t 5 -r 1`, antes `-t 2 -r 1`) e a **classificar o stderr do net-snmp** em erros distintos — timeout (roteador não respondeu / sem permissão de rede local) versus credenciais recusadas (usuário desconhecido, falha de autenticação, falha de privacidade, nível de segurança não aceito) — para a UI orientar melhor o usuário.

## Alternativas consideradas

1. **Não declarar a chave e confiar no prompt automático:** em macOS recentes o sistema pode negar silenciosamente o acesso de apps sem a usage description (ou exibir um prompt sem justificativa ao usuário). Declarar a chave é o caminho documentado pela Apple e custo zero.
2. **Pedir a permissão via API dedicada (pré-flight):** não existe API pública estável de pré-solicitação para Local Network em apps AppKit/SwiftUI; o padrão aceito é gerar tráfego real e deixar o sistema exibir o prompt, o que o polling já faz.
3. **Instruir o usuário a conceder manualmente em Ajustes do Sistema:** continua sendo o fallback documentado (o app aparece em Privacidade e Segurança > Rede Local após a primeira tentativa), mas não substitui a declaração no Info.plist.

## Consequências

- Na primeira consulta SNMP após a instalação, o macOS exibe o diálogo "NetMonitor gostaria de encontrar e conectar-se a dispositivos na sua rede local"; o usuário precisa **aceitar** para o monitoramento funcionar. Recusar resulta em timeouts até a permissão ser concedida em Ajustes do Sistema > Privacidade e Segurança > Rede Local.
- Reinstalações via `install.sh` (codesign ad-hoc) podem renovar a identidade do app e fazer o sistema perguntar novamente.
- Mensagens de erro da UI agora distinguem "roteador não respondeu (timeout)" de "credenciais SNMPv3 recusadas", reduzindo o tempo de diagnóstico de problemas de configuração.
