#!/usr/bin/env bash
# claude-sync: sincroniza ~/.claude (memoria, CLAUDE.md, rules, skills,
# agentes, comandos) entre maquinas usando um repositorio git privado.
#
# Uso:  claude-sync.sh start   -> hook SessionStart (sincroniza e avisa o Claude se houver problema)
#       claude-sync.sh end     -> hook SessionEnd   (sincroniza em silencio)
#       claude-sync.sh sync    -> manual / cron
#       claude-sync.sh status  -> mostra a situacao
#
# Nunca interrompe a sessao: qualquer falha vira aviso e sai com codigo 0.
set -u

DIR="${CLAUDE_CONFIG_DIR:-$HOME/.claude}"
STATE="$DIR/sync-local"          # estado local, fora do git
LOG="$STATE/sync.log"
STATUS="$STATE/status"
LOCK="$STATE/lock"
MODE="${1:-sync}"
BRANCH="main"
HOST="$(hostname 2>/dev/null | tr '[:upper:]' '[:lower:]')"
[ -n "$HOST" ] || HOST="maquina"

export GIT_TERMINAL_PROMPT=0
: "${GIT_SSH_COMMAND:=ssh -o BatchMode=yes -o ConnectTimeout=8}"
export GIT_SSH_COMMAND

mkdir -p "$STATE" 2>/dev/null || exit 0

log() { printf '%s [%s] %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$MODE" "$*" >> "$LOG" 2>/dev/null; }
g()   { git -C "$DIR" "$@"; }
net() { # comandos de rede com limite de tempo
  if command -v timeout >/dev/null 2>&1; then timeout 25 git -C "$DIR" "$@"; else git -C "$DIR" "$@"; fi
}
set_status()   { printf '%s\n' "$*" > "$STATUS"; log "PROBLEMA: $*"; }
clear_status() { rm -f "$STATUS"; }

show_status_for_claude() {
  [ -s "$STATUS" ] || return 0
  echo "[claude-sync] Atencao: a sincronizacao da memoria entre as maquinas esta parada nesta maquina ($HOST)."
  echo "Motivo: $(cat "$STATUS")"
  echo "Avise o usuario no inicio da conversa e, se ele pedir, ajude a resolver."
}

secret_scan() { # 0 = limpo, 1 = achou algo com cara de segredo nas linhas novas
  local hits
  hits="$(g diff --cached -U0 --no-color 2>/dev/null | grep -E '^\+' | grep -Ev '^\+\+\+' | grep -Eo \
    -e 'sk-ant-[A-Za-z0-9_-]{20,}' \
    -e 'sk-[A-Za-z0-9]{32,}' \
    -e 'gh[pousr]_[A-Za-z0-9]{30,}' \
    -e 'github_pat_[A-Za-z0-9_]{20,}' \
    -e 'AKIA[0-9A-Z]{16}' \
    -e 'xox[baprs]-[A-Za-z0-9-]{10,}' \
    -e '-----BEGIN [A-Z ]*PRIVATE KEY-----' | head -n 1)"
  [ -z "$hits" ]
}

commit_local() {
  g add -A >/dev/null 2>&1
  if g diff --cached --quiet 2>/dev/null; then return 0; fi
  if ! secret_scan; then
    local files; files="$(g diff --cached --name-only | tr '\n' ' ')"
    g reset -q >/dev/null 2>&1
    set_status "encontrei algo com cara de chave/token em arquivos alterados ($files). Nada foi enviado. Remova o segredo do arquivo e rode o sync de novo."
    return 1
  fi
  g commit -q -m "sync: $HOST $(date '+%Y-%m-%d %H:%M')" >/dev/null 2>&1 && log "commit local"
  return 0
}

integrate_remote() { # traz o que veio das outras maquinas
  net fetch -q origin 2>>"$LOG" || { log "sem acesso ao remoto (offline?)"; return 2; }
  g rev-parse -q --verify "origin/$BRANCH" >/dev/null 2>&1 || return 0   # remoto ainda vazio
  local behind; behind="$(g rev-list --count "HEAD..origin/$BRANCH" 2>/dev/null || echo 0)"
  [ "$behind" = "0" ] && return 0
  if g rebase -q --autostash "origin/$BRANCH" >>"$LOG" 2>&1; then
    log "recebi $behind commit(s) das outras maquinas"
    return 0
  fi
  local files; files="$(g diff --name-only --diff-filter=U 2>/dev/null | tr '\n' ' ')"
  g rebase --abort >/dev/null 2>&1
  set_status "conflito entre esta maquina e as outras em: ${files:-arquivos nao identificados}. As alteracoes locais estao salvas em commit local, mas nao foram enviadas. Para resolver: git -C \"$DIR\" pull --rebase origin $BRANCH, juntar os dois lados nos arquivos em conflito, git add, git rebase --continue e depois bash \"$DIR/sync/claude-sync.sh\" sync."
  return 1
}

push_local() {
  local ahead
  if g rev-parse -q --verify "origin/$BRANCH" >/dev/null 2>&1; then
    ahead="$(g rev-list --count "origin/$BRANCH..HEAD" 2>/dev/null || echo 0)"
    [ "$ahead" = "0" ] && return 0
  fi
  net push -q origin "HEAD:$BRANCH" >>"$LOG" 2>&1 && { log "enviado"; return 0; }
  return 1
}

do_sync() {
  [ -d "$DIR/.git" ] || { log "~/.claude nao e um repositorio; rode o install"; return 0; }
  command -v git >/dev/null 2>&1 || return 0

  # trava simples para duas sessoes nao sincronizarem ao mesmo tempo
  if ! mkdir "$LOCK" 2>/dev/null; then
    local age=0 now ts
    now="$(date +%s)"; ts="$(cat "$LOCK/ts" 2>/dev/null || echo 0)"
    age=$((now - ts))
    if [ "$age" -gt 180 ]; then rm -rf "$LOCK"; mkdir "$LOCK" 2>/dev/null || return 0
    else log "outra sincronizacao em andamento"; return 0; fi
  fi
  date +%s > "$LOCK/ts"
  trap 'rm -rf "$LOCK"' EXIT

  if [ -d "$DIR/.git/rebase-merge" ] || [ -d "$DIR/.git/rebase-apply" ]; then
    set_status "ha um rebase do git pela metade em $DIR. Conclua (git rebase --continue) ou cancele (git rebase --abort)."
    return 0
  fi

  commit_local || return 0
  integrate_remote; local rc=$?
  [ "$rc" = "1" ] && return 0
  [ "$rc" = "2" ] && return 0          # offline: fica para a proxima
  if ! push_local; then                # outra maquina enviou no meio do caminho: tenta mais uma vez
    integrate_remote || return 0
    push_local || { log "nao consegui enviar agora; fica para a proxima"; return 0; }
  fi
  clear_status

  # mantem o log pequeno
  if [ -f "$LOG" ] && [ "$(wc -l < "$LOG")" -gt 2000 ]; then tail -n 500 "$LOG" > "$LOG.tmp" && mv "$LOG.tmp" "$LOG"; fi
  return 0
}

case "$MODE" in
  start)  do_sync; show_status_for_claude ;;
  end|sync) do_sync ;;
  status)
    if [ -s "$STATUS" ]; then echo "PARADO: $(cat "$STATUS")"; else echo "OK: sincronizando normalmente ($HOST)."; fi
    g log -3 --format='  %ad  %s' --date=format:'%d/%m %H:%M' 2>/dev/null
    ;;
  *) echo "uso: claude-sync.sh start|end|sync|status" ;;
esac
exit 0
