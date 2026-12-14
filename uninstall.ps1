#requires -Version 7.0
<#
.SYNOPSIS
    Удаляет DSH Econ Stack из профиля DeepSeek Harness.

.DESCRIPTION
    Снимает пакеты стека и MCP-мостик CostMax, по флагу — блок правил из AGENTS.md.
    Скачанный бинарник CostMax и его артефакты остаются: удалите их вручную,
    если они больше не нужны ($DshHome/tools/costmaxx и ~/.costmax на Windows).

.PARAMETER Profile
    Профиль DSH. По умолчанию $env:DSH_PROFILE, иначе "desktop".

.PARAMETER DshHome
    Каталог DSH. По умолчанию $env:DSH_HOME, иначе ~/.dsh.

.PARAMETER AgentRules
    Удалить блок правил из $DshHome/AGENTS.md (с бэкапом).

.PARAMETER DryRun
    Показать план, ничего не меняя.
#>
[CmdletBinding()]
param(
    [string] $Profile = $(if ($env:DSH_PROFILE) { $env:DSH_PROFILE } else { 'desktop' }),
    [string] $DshHome = $(if ($env:DSH_HOME) { $env:DSH_HOME } else { Join-Path $HOME '.dsh' }),
    [switch] $AgentRules,
    [switch] $DryRun
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$RepoRoot = Split-Path -Parent $MyInvocation.MyCommand.Path
$StackDir = Join-Path $DshHome 'stacks/dsh-costmaxx-mcp'

$NpmPackages = @(
    '@goodandready/dsh-context-lens'
    'dsh-argp'
    'dsh-context'
    'dsh-scope'
)

function Write-Step { param([string] $Text) Write-Host "`n==> $Text" -ForegroundColor Cyan }
function Write-Ok   { param([string] $Text) Write-Host "    OK: $Text" -ForegroundColor Green }
function Write-Info { param([string] $Text) Write-Host "    $Text" -ForegroundColor Gray }

function Resolve-DshCli {
    $cmd = Get-Command dsh -ErrorAction SilentlyContinue
    if ($cmd -and $cmd.Source -and (Test-Path -LiteralPath $cmd.Source)) { return $cmd.Source }
    $roots = @()
    if ($env:DSH_INSTALL_DIR) { $roots += $env:DSH_INSTALL_DIR }
    if ($env:LOCALAPPDATA) { $roots += (Join-Path $env:LOCALAPPDATA 'Programs') }
    $relative = 'resources\runtime\cli\bin\dsh.cmd'
    foreach ($root in $roots) {
        $cursor = $root
        for ($i = 0; $i -lt 8 -and $cursor; $i++) {
            $candidate = Join-Path $cursor $relative
            if (Test-Path -LiteralPath $candidate) { return $candidate }
            $parent = Split-Path -Parent $cursor
            if (-not $parent -or $parent -eq $cursor) { break }
            $cursor = $parent
        }
        if (Test-Path -LiteralPath $root) {
            foreach ($dir in Get-ChildItem -LiteralPath $root -Directory -ErrorAction SilentlyContinue) {
                $candidate = Join-Path $dir.FullName $relative
                if (Test-Path -LiteralPath $candidate) { return $candidate }
            }
        }
    }
    throw 'Не удалось найти dsh. Он есть в PATH?'
}

$DshCli = Resolve-DshCli
Write-Host 'DSH Econ Stack — удаление' -ForegroundColor White
Write-Info "профиль: $Profile"

Write-Step 'MCP-мостик CostMax'
if (Test-Path -LiteralPath $StackDir) {
    if ($DryRun) { Write-Info "dry-run: dsh plugin remove $StackDir" }
    else {
        & $DshCli plugin --profile $Profile remove $StackDir 2>&1 | Out-Null
        Write-Ok "отключён: $StackDir"
    }
} else {
    Write-Info 'мостика нет — пропуск'
}

Write-Step 'Пакеты стека'
foreach ($pkg in $NpmPackages) {
    if ($DryRun) { Write-Info "dry-run: dsh plugin remove $pkg" }
    else { & $DshCli plugin --profile $Profile remove $pkg 2>&1 | Out-Null; Write-Ok "убран: $pkg" }
}

if ($AgentRules) {
    Write-Step 'Блок правил в AGENTS.md'
    $target = Join-Path $DshHome 'AGENTS.md'
    $marker = '## DSH Econ Stack'
    if (-not (Test-Path -LiteralPath $target)) { Write-Info 'AGENTS.md нет — пропуск' }
    elseif ($DryRun) { Write-Info "dry-run: вырезать блок из $target" }
    else {
        $text = Get-Content -LiteralPath $target -Raw
        if ($text -notmatch [regex]::Escape($marker)) { Write-Info 'блока нет — пропуск' }
        else {
            $backup = "$target.bak-$(Get-Date -Format 'yyyyMMdd-HHmmss')"
            Copy-Item -LiteralPath $target -Destination $backup -Force
            $index = $text.IndexOf($marker)
            $kept = $text.Substring(0, $index).TrimEnd()
            Set-Content -LiteralPath $target -Value $kept -Encoding utf8NoBOM
            Write-Ok "блок вырезан (бэкап: $(Split-Path -Leaf $backup))"
        }
    }
}

Write-Host @'

Готово. Бинарник CostMax и его артефакты не тронуты:
  удалить: <DshHome>/tools/costmaxx  и  ~/.costmax
'@ -ForegroundColor Gray