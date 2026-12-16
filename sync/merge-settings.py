#!/usr/bin/env python3
"""Liga o claude-sync no settings.json do Claude Code (Linux/macOS).
Uso: merge-settings.py <settings.json> <caminho do claude-sync.sh>"""
import json, os, shutil, sys

path, script = sys.argv[1], sys.argv[2]
MEMDIR = "~/.claude/memory-shared"

data = {}
if os.path.exists(path) and os.path.getsize(path) > 0:
    try:
        with open(path, encoding="utf-8") as f:
            data = json.load(f)
    except Exception as e:
        print(f"ERRO: nao consegui ler {path} ({e}). Ajuste o settings.json manualmente (veja o LEIA-ME).")
        sys.exit(1)
    shutil.copy2(path, path + ".antes-do-sync")
if not isinstance(data, dict):
    print("ERRO: settings.json nao e um objeto JSON."); sys.exit(1)

atual = data.get("autoMemoryDirectory")
if atual in (None, MEMDIR):
    data["autoMemoryDirectory"] = MEMDIR
else:
    print(f"AVISO: autoMemoryDirectory ja aponta para {atual}; mantive. Para unificar a memoria, troque para {MEMDIR}.")

def is_ours(h):
    txt = str(h.get("command", "")) + " " + " ".join(map(str, h.get("args", []) or []))
    return "claude-sync" in txt

hooks = data.setdefault("hooks", {})
for event, mode, matcher in (("SessionStart", "start", "startup|resume"), ("SessionEnd", "end", None)):
    groups = []
    for grp in hooks.get(event, []) or []:
        kept = [h for h in grp.get("hooks", []) if not is_ours(h)]
        if kept:
            grp["hooks"] = kept
            groups.append(grp)
    new = {"hooks": [{"type": "command", "command": f'bash "{script}" {mode}', "timeout": 30}]}
    if matcher:
        new["matcher"] = matcher
    groups.append(new)
    hooks[event] = groups

os.makedirs(os.path.dirname(path), exist_ok=True)
with open(path, "w", encoding="utf-8") as f:
    json.dump(data, f, indent=2, ensure_ascii=False)
    f.write("\n")
print(f"settings.json atualizado: {path}")
