# claude-sync: uma memória do Claude Code para todas as máquinas

O `~/.claude` de cada máquina vira um clone do mesmo repositório git privado. Um hook sincroniza ao abrir e ao fechar cada sessão do Claude Code.

## O que é sincronizado

| Item | Para que serve |
| --- | --- |
| `CLAUDE.md` | Suas instruções pessoais, lidas em toda sessão |
| `rules/`, `skills/`, `agents/`, `commands/` | Regras, skills, agentes e comandos pessoais |
| `memory-shared/` | A memória automática do Claude, agora única para todas as máquinas e projetos |
| `memory-projetos/` | Memória separada para um projeto específico (opcional, ver abaixo) |
| `memory-import/` | Cópia das memórias antigas de cada máquina, anteriores à unificação |
| `sync/` | Os scripts deste kit |

Tudo o mais fica fora: credenciais, `settings.json`, histórico de sessões, plugins. O `.gitignore` é uma lista de permissão, então arquivo novo em `~/.claude` não entra por acidente.

## Antes de começar

1. Crie um repositório **privado e vazio** (sem README) no GitHub, por exemplo `claude-brain`.
2. Cada máquina precisa de `git` e de acesso de escrita a esse repositório (chave SSH cadastrada no GitHub ou login por HTTPS). Teste com `git ls-remote <url>`.
3. No Windows, o git precisa ser o Git for Windows, porque o script de sincronização roda no bash que vem com ele.

## Instalação

### Primeira máquina (a que tem a configuração mais completa)

Descompacte o kit e rode, de dentro da pasta dele:

Linux/macOS:

```bash
bash sync/install.sh git@github.com:SEU_USUARIO/claude-brain.git
```

Windows (PowerShell):

```powershell
powershell -ExecutionPolicy Bypass -File sync\install.ps1 git@github.com:SEU_USUARIO/claude-brain.git
```

### Demais máquinas (não precisam do zip)

Linux (as duas VPS):

```bash
git clone -b main git@github.com:SEU_USUARIO/claude-brain.git /tmp/claude-brain
bash /tmp/claude-brain/sync/install.sh git@github.com:SEU_USUARIO/claude-brain.git
rm -rf /tmp/claude-brain
```

Windows (PowerShell):

```powershell
git clone -b main git@github.com:SEU_USUARIO/claude-brain.git $env:TEMP\claude-brain
powershell -ExecutionPolicy Bypass -File $env:TEMP\claude-brain\sync\install.ps1 git@github.com:SEU_USUARIO/claude-brain.git
Remove-Item -Recurse -Force $env:TEMP\claude-brain
```

Depois, abra uma sessão nova do Claude Code em cada máquina.

### O que o instalador faz

1. Copia o estado atual para `~/.claude-sync-backup/<data>/`.
2. Transforma `~/.claude` em repositório git ligado ao seu repositório privado.
3. Copia as memórias automáticas antigas da máquina para `memory-import/<máquina>/<projeto>/`. Os originais ficam onde estavam.
4. Na primeira máquina, envia tudo. Nas demais, traz o conteúdo do repositório e soma o que só existia nelas (skills, agentes, comandos).
5. Se a máquina já tinha um `CLAUDE.md` diferente do compartilhado, vale o compartilhado; o local vai para `memory-import/<máquina>/CLAUDE.local.md`.
6. Ajusta o `settings.json`: aponta `autoMemoryDirectory` para `~/.claude/memory-shared` e cria os hooks `SessionStart` e `SessionEnd`. O arquivo anterior fica em `settings.json.antes-do-sync`.

Rodar o instalador de novo na mesma máquina não duplica nada.

## Depois de instalar

**Consolidar as memórias antigas.** Em uma sessão, em qualquer máquina, peça:

> Leia tudo em ~/.claude/memory-import/ e consolide na memória compartilhada o que continuar valendo. Junte no ~/.claude/CLAUDE.md o que houver de útil nos arquivos CLAUDE.local.md.

**Conferir.** `/memory` deve mostrar a pasta de memória automática em `~/.claude/memory-shared`. Para ver a situação da sincronização:

```bash
bash ~/.claude/sync/claude-sync.sh status
```

## Como funciona no dia a dia

- Ao abrir uma sessão: salva o que mudou localmente, traz o que veio das outras máquinas e envia.
- Ao fechar: salva e envia.
- Sem rede, nada trava: fica para a próxima sincronização.
- Se duas máquinas gravarem memória ao mesmo tempo, as linhas das duas são mantidas.
- Se duas máquinas editarem o mesmo trecho do `CLAUDE.md` ou de uma skill, a sincronização daquela máquina para, e o Claude avisa no início da sessão seguinte, com o comando para resolver. Nada é perdido: as alterações ficam em commit local.
- Antes de enviar, o script procura chaves e tokens conhecidos (Anthropic, GitHub, AWS, Slack, chaves privadas). Se achar, não envia e avisa. É uma rede de segurança, não uma garantia: não guarde segredos em `CLAUDE.md`, skills ou memória.

### Sessões longas nas VPS

A sincronização só acontece ao abrir e fechar sessão. Para agentes que ficam dias rodando, agende também:

```bash
crontab -e
*/15 * * * * bash $HOME/.claude/sync/claude-sync.sh sync
```

Uma sessão já aberta só enxerga a memória nova das outras máquinas quando for reiniciada, porque o índice `MEMORY.md` é carregado no início.

## Limites conhecidos

- A memória passa a ser uma só para todos os projetos. O índice `MEMORY.md` carrega no máximo 200 linhas ou 25 KB por sessão; o Claude move os detalhes para arquivos de tópico, mas vale revisar de vez em quando.
- Para dar a um projeto uma memória própria (também sincronizada), crie no projeto o arquivo `.claude/settings.local.json` com:

  ```json
  { "autoMemoryDirectory": "~/.claude/memory-projetos/NOME-DO-PROJETO" }
  ```

- Isso cobre o Claude Code (terminal, extensão de IDE e o que mais usar o `~/.claude`). A memória da conta, usada no chat, é outra coisa e já é a mesma em todo dispositivo.
- O `settings.json` não é sincronizado de propósito: caminhos e hooks mudam entre Windows e Linux.

## Problemas comuns

**"sincronização parada" no início da sessão.** Peça ao Claude para resolver, ou siga o comando que aparece no aviso.

**Os hooks não rodam no Windows.** O instalador grava os hooks na forma "exec" (`command` com o caminho do `bash.exe` e `args` com o script). Se a sua versão do Claude Code for antiga e não aceitar `args`, atualize o Claude Code ou troque cada hook por:

```json
{ "type": "command", "command": "bash ~/.claude/sync/claude-sync.sh start", "timeout": 30 }
```

(essa forma exige que o Claude Code esteja usando o Git Bash).

**settings.json na mão** (se o instalador avisar que não conseguiu ajustar):

```json
{
  "autoMemoryDirectory": "~/.claude/memory-shared",
  "hooks": {
    "SessionStart": [
      { "matcher": "startup|resume",
        "hooks": [ { "type": "command", "command": "bash \"$HOME/.claude/sync/claude-sync.sh\" start", "timeout": 30 } ] }
    ],
    "SessionEnd": [
      { "hooks": [ { "type": "command", "command": "bash \"$HOME/.claude/sync/claude-sync.sh\" end", "timeout": 30 } ] }
    ]
  }
}
```

## Desinstalar de uma máquina

Remova os dois hooks e a linha `autoMemoryDirectory` do `settings.json` e apague `~/.claude/.git`. Os arquivos continuam no lugar.
