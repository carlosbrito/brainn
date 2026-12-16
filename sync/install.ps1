# Instala o claude-sync no Windows.
#   powershell -ExecutionPolicy Bypass -File install.ps1 <url-do-repositorio>
# Requer Git for Windows (que traz o bash usado pelo script de sincronizacao).
param([Parameter(Mandatory = $true)][string]$RepoUrl)
$ErrorActionPreference = 'Stop'

$gitCmd = Get-Command git -ErrorAction SilentlyContinue
if (-not $gitCmd) { throw 'git nao encontrado. Instale o Git for Windows (https://git-scm.com/downloads/win) e rode de novo.' }

# localizar o bash.exe do Git for Windows
$candidates = @()
if ($env:CLAUDE_CODE_GIT_BASH_PATH) { $candidates += $env:CLAUDE_CODE_GIT_BASH_PATH }
$candidates += (Join-Path $env:ProgramFiles 'Git\bin\bash.exe')
if (${env:ProgramFiles(x86)}) { $candidates += (Join-Path ${env:ProgramFiles(x86)} 'Git\bin\bash.exe') }
$gitRoot = Split-Path -Parent (Split-Path -Parent $gitCmd.Source)
$candidates += (Join-Path $gitRoot 'bin\bash.exe')
$bash = $candidates | Where-Object { $_ -and (Test-Path $_) } | Select-Object -First 1
if (-not $bash) { throw 'bash.exe do Git for Windows nao encontrado. Reinstale o Git for Windows ou defina CLAUDE_CODE_GIT_BASH_PATH.' }

$claudeDir = if ($env:CLAUDE_CONFIG_DIR) { $env:CLAUDE_CONFIG_DIR } else { Join-Path $env:USERPROFILE '.claude' }

# 1) instalacao (repositorio, backup, importacao de memorias) pelo mesmo script do Linux
& $bash (Join-Path $PSScriptRoot 'install.sh') $RepoUrl '--skip-settings'
if ($LASTEXITCODE -ne 0) { throw "install.sh falhou (codigo $LASTEXITCODE)." }

# 2) settings.json: memoria unica + hooks
$settingsPath = Join-Path $claudeDir 'settings.json'
$bashFwd   = $bash -replace '\\', '/'
$scriptFwd = ((Join-Path $claudeDir 'sync\claude-sync.sh') -replace '\\', '/')
$memDir    = '~/.claude/memory-shared'

$settings = $null
if ((Test-Path $settingsPath) -and ((Get-Item $settingsPath).Length -gt 0)) {
    Copy-Item $settingsPath "$settingsPath.antes-do-sync" -Force
    $settings = Get-Content $settingsPath -Raw -Encoding UTF8 | ConvertFrom-Json
}
if ($null -eq $settings) { $settings = New-Object PSObject }

function Set-Prop($obj, [string]$name, $value) {
    if ($obj.PSObject.Properties[$name]) { $obj.$name = $value }
    else { $obj | Add-Member -NotePropertyName $name -NotePropertyValue $value }
}

$current = $null
if ($settings.PSObject.Properties['autoMemoryDirectory']) { $current = $settings.autoMemoryDirectory }
if (($null -eq $current) -or ($current -eq $memDir)) { Set-Prop $settings 'autoMemoryDirectory' $memDir }
else { Write-Warning "autoMemoryDirectory ja aponta para $current; mantive. Para unificar a memoria, troque para $memDir." }

if (-not $settings.PSObject.Properties['hooks']) { Set-Prop $settings 'hooks' (New-Object PSObject) }
$hooks = $settings.hooks

foreach ($spec in @(@('SessionStart', 'start', 'startup|resume'), @('SessionEnd', 'end', $null))) {
    $eventName = $spec[0]; $mode = $spec[1]; $matcher = $spec[2]
    $groups = New-Object System.Collections.ArrayList
    if ($hooks.PSObject.Properties[$eventName]) {
        foreach ($grp in @($hooks.$eventName)) {
            if ($null -eq $grp) { continue }
            $kept = New-Object System.Collections.ArrayList
            foreach ($h in @($grp.hooks)) {
                if ($null -eq $h) { continue }
                $txt = [string]$h.command
                if ($h.PSObject.Properties['args']) { $txt = $txt + ' ' + (@($h.args) -join ' ') }
                if ($txt -notlike '*claude-sync*') { [void]$kept.Add($h) }
            }
            if ($kept.Count -gt 0) { $grp.hooks = [object[]]$kept.ToArray(); [void]$groups.Add($grp) }
        }
    }
    # forma "exec": o Claude Code chama o bash.exe direto, sem depender do shell padrao
    $hook = [ordered]@{ type = 'command'; command = $bashFwd; args = [object[]]@($scriptFwd, $mode); timeout = 30 }
    $newGroup = [ordered]@{}
    if ($matcher) { $newGroup['matcher'] = $matcher }
    $newGroup['hooks'] = [object[]]@($hook)
    [void]$groups.Add($newGroup)
    Set-Prop $hooks $eventName ([object[]]$groups.ToArray())
}

$json = $settings | ConvertTo-Json -Depth 30
[System.IO.File]::WriteAllText($settingsPath, $json + "`n", (New-Object System.Text.UTF8Encoding($false)))
Write-Host "settings.json atualizado: $settingsPath"
Write-Host 'Pronto. Abra uma sessao nova do Claude Code para valer.'
