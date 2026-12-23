# Voltar para uma versão anterior e mostrar novidades

## Objetivo

- Se uma versão sair quebrada, o usuário volta para uma anterior sem esperar a correção, e o aviso
  da versão ruim some até sair uma maior.
- Na primeira abertura depois de atualizar, o app pode mostrar as novidades da versão.

O componente entrega os dados em JSON. As telas são do app.

## API

| Método | Retorno |
| ------ | ------- |
| `GetReleasesJSON(ACount = 10)` | Array JSON, da versão maior para a menor. `[]` se vazio; `CheckFailed` indica falha de consulta. |
| `RevertRelease(AVersion)` | Volta para a versão escolhida, que precisa ser menor que a atual. |
| `GetWhatsNewJSON` | Objeto JSON com as novidades da versão aberta, ou `''` se não há o que mostrar. |

Campos da lista: `version`, `tag`, `name`, `date` (AAAA-MM-DD), `notes`, `installed`, `canRevert`.
Campos das novidades: `version`, `name`, `date`, `notes`. No modo clássico, `name` e `date` ficam
vazios e `notes` é o `Log` do ini.

## Regras

**Lista**
- Só no modo Releases. No modo clássico, retorna `[]`.
- Ficam de fora rascunhos, pré-releases e releases sem o asset configurado para o app.
- Consulta 30 releases e devolve até `ACount` depois dos filtros.

**Volta de versão**
- A atualização normal continua com `GetUpdate` e `UpdateNow`, sem mudança para quem já usa.
- Versão vazia, inválida, igual ou maior que a instalada mostra erro e não altera nada.
- `canRevert` é verdadeiro só nas versões menores que a instalada.
- Usa o mesmo caminho da atualização normal: download, assinatura, app, versão, hashes e rollback.
- A versão assinada precisa ser igual à escolhida. Com `PublicKeys`, versões sem assinatura são recusadas.
- Versão inexistente mostra erro e não altera nada.
- A confirmação e o alerta sobre o banco de dados são do app.

**Aviso ignorado**
- Gravado só ao voltar de versão, depois da extração e antes de abrir o novo executável.
- Vale até a maior versão publicada naquele momento. Uma versão maior reativa o aviso.
- `GetUpdate` e `UpdateNow` respeitam o aviso ignorado. `GetVersionUpdate` continua informando a
  última versão publicada. A versão ignorada não é oferecida de novo.

**Novidades**
- Guardadas na instalação, nos modos Releases e clássico, quando a versão é maior que a atual.
- Só aparecem se a versão aberta for a guardada. Instalador cancelado não mostra nada.
- Uma vez por usuário do Windows: a leitura já marca como vista.
- Não aparecem na primeira instalação, em reinstalação manual nem depois de voltar de versão.
- O texto é devolvido como está na release, inclusive Markdown.

## Armazenamento

- `%ProgramData%\HDUpdate\<app>\`: um arquivo por versão ignorada e um por novidade.
- `%APPDATA%\HDUpdate\<app>\`: novidades já vistas pelo usuário.
- `<app>` é o `AppId`; sem ele, usuário, repositório e nome do executável.

Um arquivo por versão evita alterar arquivo criado por outro usuário do Windows, o que a permissão
padrão do `ProgramData` não deixa. Falha ao gravar não interrompe a atualização.

## Abordagens consideradas

| Decisão | Escolhida | Alternativa |
| ------- | --------- | ----------- |
| Lista | JSON: serve para FMX, VCL e um futuro Lazarus | Tela pronta: menos código no app, mas presa ao FMX |
| Novidades | Guardar na instalação: rápido, sem internet, atende o modo clássico | Buscar ao abrir: cobre reinstalação manual, mas depende de rede |

## Limites conhecidos

- Se a versão ruim não abrir, o usuário não chega à lista.
- As novidades aparecem a partir da atualização seguinte à que trouxer este recurso.
- O banco de dados não volta junto.
- Quem voltar por engano espera a próxima versão ou reinstala manualmente.

## Fora do escopo

Telas prontas, suporte a Lazarus, conversão de Markdown e reversão automática.

## Verificação

- Testes em `tests/HDUpdateTests`: filtros e ordem da lista, versão escolhida, aviso ignorado e
  reativado, novidades vistas uma vez, cancelamento e falha de gravação.
- `Samples`: combobox com as versões, botão para instalar e novidades na abertura. `Console`: lista.
- Builds core, Samples e Console, e teste no app real com o repositório `Updates`.
- README atualizado.
