#!/usr/bin/env bash
# Instala o claude-sync nesta maquina.
#   bash install.sh <url-do-repositorio-privado> [--skip-settings]
# Primeira maquina: o repositorio esta vazio e e criado a partir do ~/.claude dela.
# Demais maquinas: entram no repositorio existente, sem perder o que tem de local.
set -eu

URL="${1:-}"
SKIP_SETTINGS=0
[ "${2:-}" = "--skip-settings" ] && SKIP_SETTINGS=1
[ -n "$URL" ] || { echo "uso: bash install.sh <url-do-repositorio> [--skip-settings]"; exit 1; }
command -v git >/dev/null 2>&1 || { echo "ERRO: git nao encontrado. Instale o git e rode de novo."; exit 1; }

DIR="${CLAUDE_CONFIG_DIR:-$HOME/.claude}"
KIT="$(cd "$(dirname "$0")/.." && pwd)"          # raiz do kit (pasta que contem sync/)
HOST="$(hostname 2>/dev/null | tr '[:upper:]' '[:lower:]')"; [ -n "$HOST" ] || HOST="maquina"
TS="$(date +%Y%m%d-%H%M%S)"
BACKUP="$HOME/.claude-sync-backup/$TS"
BRANCH="main"
SYNCED="CLAUDE.md rules skills agents commands memory-shared memory-projetos memory-import"

echo "== claude-sync: instalando em $DIR (maquina: $HOST) =="
mkdir -p "$DIR" "$DIR/sync-local" "$BACKUP"

# 1) backup do que sera sincronizado + settings.json
for item in $SYNCED settings.json; do
  [ -e "$DIR/$item" ] && cp -R "$DIR/$item" "$BACKUP/" 2>/dev/null || true
done
echo "Backup do estado atual: $BACKUP"

# 2) arquivos do kit
if [ "$KIT" != "$DIR" ]; then
  mkdir -p "$DIR/sync"
  cp "$KIT/.gitignore" "$KIT/.gitattributes" "$DIR/"
  cp "$KIT"/sync/* "$DIR/sync/"
fi

# 3) repositorio
cd "$DIR"
if [ ! -d .git ]; then
  git init -q
  git symbolic-ref HEAD "refs/heads/$BRANCH"
fi
if git remote get-url origin >/dev/null 2>&1; then git remote set-url origin "$URL"; else git remote add origin "$URL"; fi
git config core.fileMode false
git config core.autocrlf false
git config pull.rebase true
git config user.name  >/dev/null 2>&1 || git config user.name  "claude-sync ($HOST)"
git config user.email >/dev/null 2>&1 || git config user.email "claude-sync@$HOST"

# 4) memorias automaticas antigas desta maquina (uma pasta por projeto) -> memory-import/<maquina>/
if [ ! -f sync-local/imported ]; then
  n=0
  for d in "$DIR"/projects/*/memory; do
    [ -d "$d" ] && [ -n "$(ls -A "$d" 2>/dev/null)" ] || continue
    proj="$(basename "$(dirname "$d")")"
    mkdir -p "memory-import/$HOST/$proj"
    cp -R "$d"/. "memory-import/$HOST/$proj/"
    n=$((n+1))
  done
  date > sync-local/imported
  [ "$n" -gt 0 ] && echo "Memorias antigas de $n projeto(s) copiadas para memory-import/$HOST/ (os originais continuam onde estavam)."
fi

# 5) primeira maquina ou entrada em repositorio existente?
echo "Conectando ao repositorio..."
if ! REMOTE_HEADS="$(GIT_TERMINAL_PROMPT=0 git ls-remote --heads origin 2>&1)"; then
  echo "ERRO: nao consegui acessar $URL"
  echo "$REMOTE_HEADS"
  echo "Confira a URL e se esta maquina tem chave SSH (ou login) com permissao de escrita no repositorio."
  exit 1
fi

if printf '%s\n' "$REMOTE_HEADS" | grep -q "refs/heads/$BRANCH"; then
  echo "Repositorio ja tem conteudo: entrando como maquina adicional."
  git fetch -q origin "$BRANCH"
  # o que existe aqui E no repositorio com conteudo diferente: vale o do repositorio;
  # a versao local fica no backup (e o CLAUDE.md local tambem em memory-import para ser aproveitado)
  git ls-tree -r --name-only "origin/$BRANCH" | while IFS= read -r f; do
    [ -f "$f" ] || continue
    if ! git show "origin/$BRANCH:$f" 2>/dev/null | cmp -s - "$f"; then
      case "$f" in
        CLAUDE.md) mkdir -p "memory-import/$HOST"; cp "$f" "memory-import/$HOST/CLAUDE.local.md"
                   echo "  CLAUDE.md local diferente do compartilhado: copia em memory-import/$HOST/CLAUDE.local.md" ;;
        sync/*|.gitignore|.gitattributes) : ;;
        *) echo "  $f: mantida a versao do repositorio (a local esta no backup)" ;;
      esac
    fi
  done
  git reset -q --hard "origin/$BRANCH"
else
  echo "Repositorio vazio: esta e a primeira maquina."
  [ -f CLAUDE.md ] || cp sync/CLAUDE.modelo.md CLAUDE.md
fi

mkdir -p memory-shared
if [ ! -f memory-shared/MEMORY.md ]; then
  cat > memory-shared/MEMORY.md <<'MD'
# Memoria compartilhada entre as maquinas

- Memorias antigas de cada maquina (anteriores a unificacao) estao em `~/.claude/memory-import/<maquina>/<projeto>/`. Consultar quando faltar contexto e trazer para ca o que continuar valendo.
MD
fi

# 6) settings.json: memoria unica + hooks
if [ "$SKIP_SETTINGS" = "0" ]; then
  PY="$(command -v python3 || command -v python || true)"
  if [ -n "$PY" ]; then
    "$PY" "$DIR/sync/merge-settings.py" "$DIR/settings.json" "$DIR/sync/claude-sync.sh" || echo "AVISO: ajuste o settings.json manualmente (veja sync/LEIA-ME.md)."
  else
    echo "AVISO: python3 nao encontrado. Ajuste o settings.json manualmente (veja sync/LEIA-ME.md, secao 'settings.json na mao')."
  fi
fi

# 7) primeira sincronizacao
bash "$DIR/sync/claude-sync.sh" sync
echo
bash "$DIR/sync/claude-sync.sh" status
echo
echo "Pronto. Abra uma sessao nova do Claude Code para valer."
