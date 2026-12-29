# SYSPro

[![Read in English](https://img.shields.io/badge/Read%20in-English-blue)](README.md)

Libera espaço e conserta o Windows em uma janela simples. É um único script PowerShell que usa só o que o Windows já tem: sem instalação, sem programas de terceiros, nada é enviado para fora.

## Como usar

1. Baixe o repositório (Code > Download ZIP) e extraia.
2. Dê dois cliques em `Abrir SYSPro.bat` e aceite o pedido de administrador.

Para só medir o que dá para liberar, sem apagar nada:

```powershell
powershell -ExecutionPolicy Bypass -File .\SYSPro.ps1 -SoAnalisar
```

## Liberar espaço

Primeiro analise, marque o que quiser e limpe: temporários, sobras do Windows Update, cache dos navegadores (Chrome, Edge, Firefox), miniaturas, cache de vídeo, relatórios de erro, registros antigos do Windows, cache do pip e npm e a Lixeira. Também lista arquivos acima de 200 MB sem apagar.

## Reparar

Diagnóstico completo, reparo completo (ponto de restauração, CHKDSK, DISM, SFC), saúde do disco, erros recentes, aparelhos com problema, internet, Windows Update, fila da impressora, som, Microsoft Store, ícones, relógio, busca rápida do Defender, teste de memória, versões antigas do Windows, hibernação e relatório da bateria.

## IAs

A aba IAs lista as IAs e os modelos instalados, mostra se funcionam ou deixam o computador lento e quais projetos usam ou citam cada um, e desinstala o que você marcar.

## Pendrive

A aba Pendrive grava o SYSPro, os drivers do Windows e a lista de programas em uma pasta nova do pendrive, sem formatar nem apagar nada, e reinstala depois. Também abre a tela de restauração do Windows. Não guarda seus documentos e não é um pendrive de inicialização.

## Internet

A aba Internet mostra a rede atual e as redes Wi-Fi guardadas, mostra uma senha quando você pede, esquece uma rede, mede a velocidade, testa e conserta a conexão, abre a página do roteador e o ponto de acesso do Windows. A medição de velocidade troca dados de teste com os servidores públicos da Cloudflare.

## Ferramentas

Raio-X do PC (nota de saúde com conselhos), verificação de segurança, relatório do PC, pastas e programas que mais ocupam, arquivos repetidos (só lista), IAs instaladas e modelos locais (com os projetos onde foram usadas, desinstalação com as pastas, que vão para a Lixeira, e aviso de lentidão), o que abre com o Windows, programas desatualizados e atualizar todos (winget), teste de internet, cópia dos drivers, limpeza do Windows e Restauração do Sistema.

## Segurança

- Nada é apagado sem confirmação. **O que é apagado não volta.**
- Atalhos de pasta (junções) nunca são seguidos.
- Arquivos em uso são deixados.
- Crie um ponto de restauração antes dos reparos.
- Fornecido como está, sem garantia (MIT).

Windows 10 e 11.
