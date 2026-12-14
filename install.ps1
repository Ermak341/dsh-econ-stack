#Requires -Version 7.0
<#
.SYNOPSIS
    Ставит DSH Econ Stack в профиль DeepSeek Harness.

.DESCRIPTION
    Экономия контекста:
      dsh-argp                        детерминированный прунинг устаревших tool-результатов
      @goodandready/dsh-context-lens  AST-скелеты кода, сжатие логов тестов и сборки
      CostMax (MCP)                   сводка вывода команд, полный текст — в артефакте

    Наблюдение (токенов в промпт не добавляет):
      dsh-context@0.95.3              состав контекста, команда /context
      dsh-scope@0.3.0                 дашборд расхода токенов

    Скрипт идемпотентен. Чужие плагины и настройки не затрагиваются;
    AGENTS.md дописывается в конец после бэкапа.

.PARAMETER Profile
    Профиль DSH. По умолчанию $env:DSH_PROFILE, иначе desktop.

.PARAMETER DshHome
    Каталог DSH. По умолчанию $env:DSH_HOME, иначе %USERPROFILE%\.dsh.

.PARAMETER DshCli
    Путь к исполняемому файлу dsh. По умолчанию ищется автоматически.

.PARAMETER CostmaxVersion
    Тег релиза CostMax на GitHub. По умолчанию v0.2.0.

.PARAMETER SkipCostmax
    Не ставить CostMax и его MCP-мостик.

.PARAMETER AgentRules
    Дописать правила экономии в $DshHome\AGENTS.md.

.PARAMETER DryRun
    Показать план, ничего не менять.

.EXAMPLE
    pwsh -File .\install.ps1

.EXAMPLE
    pwsh -File .\install.ps1 -Profile my-profile -AgentRules

.EXAMPLE
    pwsh -File .\install.ps1 -DryRun
#>
[CmdletBinding()]
param(
    [string] $Profile = $(if ($env:DSH_PROFILE) { $env:DSH_PROFILE } else { 'desktop' }),
    [string] $DshHome = $(if ($env:DSH_HOME) { $env:DSH_HOME } else { Join-Path $env:USERPROFILE '.dsh' }),
    [string] $DshCli = '',
    [string] $CostmaxVersion = 'v0.2.0',
    [switch] $SkipCostmax,
    [switch] $AgentRules,
    [switch] $DryRun
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$RepoRoot  = Split-Path -Parent $MyInvocation.MyCommand.Path
$BundleDir = Join-Path $RepoRoot 'bundle/dsh-costmaxx-mcp'
$RulesFile = Join-Path $RepoRoot 'agents/economy-rules.md'

# Пакеты экономии и наблюдения. Версии dsh-context и dsh-scope закреплены:
# обе проверены на DSH 0.3.0-rc.2.
$NpmPackages = @(
    'dsh-argp'
    '@goodandready/dsh-context-lens'
    'dsh-context@0.95.3'
    'dsh-scope@0.3.0'
)

function Write-Stage { param([string] $Text) Write-Host ''; Write-Host "== $Text" -ForegroundColor Cyan }
function Write-Ok    { param([string] $Text) Write-Host "   + $Text" -ForegroundColor Green }
function Write-Note  { param([string] $Text) Write-Host "   - $Text" -ForegroundColor Gray }
function Write-Warn  { param([string] $Text) Write-Host "   ! $Text" -ForegroundColor Yellow }

function Resolve-DshCli {
    param([string] $Explicit)

    if ($Explicit) {
        if (-not (Test-Path -LiteralPath $Explicit)) { throw "dsh не найден: $Explicit" }
        return $Explicit
    }
    $cmd = Get-Command dsh -ErrorAction SilentlyContinue
    if ($cmd -and $cmd.Source) { return $cmd.Source }

    $roots = @()
    if ($env:LOCALAPPDATA) { $roots += (Join-Path $env:LOCALAPPDATA 'Programs') }
    if ($env:ProgramFiles) { $roots += $env:ProgramFiles }
    if (${env:ProgramFiles(x86)}) { $roots += ${env:ProgramFiles(x86)} }

    $relative = 'resources\runtime\cli\bin\dsh.cmd'
    foreach ($root in $roots) {
        if (-not (Test-Path -LiteralPath $root)) { continue }
        foreach ($dir in Get-ChildItem -LiteralPath $root -Directory -ErrorAction SilentlyContinue) {
            $candidate = Join-Path $dir.FullName $relative
            if (Test-Path -LiteralPath $candidate) { return $candidate }
        }
    }
    throw 'Не удалось найти dsh CLI. Укажите путь параметром -DshCli.'
}

function Resolve-GitSh {
    $cmd = Get-Command sh -ErrorAction SilentlyContinue
    if ($cmd -and $cmd.Source) { return (Split-Path -Parent $cmd.Source) }

    $candidates = @(
        'C:\Program Files\Git\usr\bin\sh.exe'
        'C:\Program Files (x86)\Git\usr\bin\sh.exe'
    )
    if ($env:LOCALAPPDATA) { $candidates += (Join-Path $env:LOCALAPPDATA 'Programs\Git\usr\bin\sh.exe') }

    foreach ($candidate in $candidates) {
        if (Test-Path -LiteralPath $candidate) { return (Split-Path -Parent $candidate) }
    }
    return $null
}

# YAML-блок env для stdio-сервера: PATH с каталогом sh впереди.
#
# Путь проходит два уровня экранирования, поэтому в файле нужно по четыре
# обратных слэша на каждый разделитель:
#   YAML в двойных кавычках "\\\\" -> "\\" в строке JS,
#   JS-строка в одинарных кавычках "\\" -> "\" в значении.
# Второй .Replace вызывается на результате первого, поэтому слэши удваиваются
# дважды; менять на -replace нельзя — это regex-замена.
function New-EnvBlock {
    param([string] $ShDir)

    $quad  = $ShDir.Replace('\', '\\').Replace('\', '\\')
    $jsExpr = "['$quad', process.env.PATH || ''].join(';')"
    Write-Output '        env:'
    Write-Output ('          PATH: !!js "' + $jsExpr + '"')
}

function Add-BundleEntry {
    param([string] $ManifestPath, [string] $BundleName)

    $json = Get-Content -LiteralPath $ManifestPath -Raw | ConvertFrom-Json
    if ($null -eq $json.dsh -or $null -eq $json.dsh.profile) { throw "В $ManifestPath нет секции dsh.profile" }
    $bundles = @($json.dsh.profile.bundles)
    if ($bundles -contains $BundleName) { return $false }

    $backup = "$ManifestPath.bak-econ-$(Get-Date -Format 'yyyyMMdd-HHmmss')"
    Copy-Item -LiteralPath $ManifestPath -Destination $backup -Force

    $json.dsh.profile.bundles = @($bundles + $BundleName)
    $json | ConvertTo-Json -Depth 20 | Set-Content -LiteralPath $ManifestPath -Encoding utf8NoBOM
    return $true
}

# --- 1. Окружение -------------------------------------------------------------
Write-Host 'DSH Econ Stack — установка' -ForegroundColor White
$dsh = Resolve-DshCli -Explicit $DshCli

Write-Note "профиль:  $Profile"
Write-Note "DSH home: $DshHome"
Write-Note "dsh:      $dsh"

$version = (& $dsh --version 2>&1 | Select-Object -First 1)
Write-Note "версия:   $version"

if ($DryRun) { Write-Warn 'режим dry-run: изменения не применяются' }
if (-not (Test-Path -LiteralPath $BundleDir)) { throw "Нет шаблона мостика: $BundleDir" }

# --- 2. Пакеты профиля --------------------------------------------------------
Write-Stage 'Пакеты экономии и наблюдения'
if ($DryRun) {
    Write-Note ('dry-run: dsh plugin --profile ' + $Profile + ' add ' + ($NpmPackages -join ' '))
}
else {
    & $dsh plugin --profile $Profile add @NpmPackages
    if ($LASTEXITCODE -ne 0) { throw "Установка пакетов завершилась с кодом $LASTEXITCODE" }
    Write-Ok ($NpmPackages -join ', ')
}

# --- 3. CostMax ---------------------------------------------------------------
if ($SkipCostmax) {
    Write-Stage 'CostMax — пропущен (-SkipCostmax)'
}
else {
    Write-Stage "CostMax $CostmaxVersion"

    $arch = switch -Wildcard ($env:PROCESSOR_ARCHITECTURE) {
        'ARM64' { 'arm64' }
        default { 'amd64' }
    }
    $toolDir = Join-Path $DshHome 'tools\costmaxx'
    $exePath = Join-Path $toolDir 'costmaxx.exe'
    $asset   = "costmaxx-windows-$arch.exe"
    $baseUrl = "https://github.com/derinbarutcu17/costmaxx/releases/download/$CostmaxVersion"
    $url     = "$baseUrl/$asset"

    if ($DryRun) {
        Write-Note "dry-run: скачать $url → $exePath"
    }
    elseif (Test-Path -LiteralPath $exePath) {
        Write-Note "бинарник уже на месте: $exePath"
    }
    else {
        New-Item -ItemType Directory -Force -Path $toolDir | Out-Null
        $ProgressPreference = 'SilentlyContinue'
        Invoke-WebRequest -Uri $url -OutFile $exePath -TimeoutSec 300
        Write-Ok "скачан: $exePath"
    }

    if (-not $DryRun) {
        $costmaxLine = (& $exePath --version 2>&1 | Select-Object -First 1)
        Write-Ok $costmaxLine
    }

    $shDir = Resolve-GitSh
    if (-not $shDir) {
        Write-Warn 'sh не найден. CostMax исполняет команды как `sh -c`, без него инструмент бесполезен.'
        Write-Warn 'Поставьте Git for Windows и запустите скрипт снова, либо используйте -SkipCostmax.'
        Write-Warn 'MCP-мостик не создан.'
    }
    else {
        Write-Note "sh:       $(Join-Path $shDir 'sh.exe')"

        Write-Stage 'MCP-мостик CostMax'
        $stackDir = Join-Path $DshHome 'stacks\dsh-costmaxx-mcp'

        if ($DryRun) {
            Write-Note "dry-run: разложить мостик в $stackDir и подключить к профилю $Profile"
        }
        else {
            New-Item -ItemType Directory -Force -Path (Join-Path $stackDir 'locale') | Out-Null
            foreach ($file in @('package.json', 'icon.svg')) {
                Copy-Item -LiteralPath (Join-Path $BundleDir $file) -Destination (Join-Path $stackDir $file) -Force
            }
            foreach ($file in @('ru.json', 'en.json')) {
                Copy-Item -LiteralPath (Join-Path $BundleDir "locale\$file") -Destination (Join-Path $stackDir "locale\$file") -Force
            }

            $template = Get-Content -LiteralPath (Join-Path $BundleDir 'cordis.patch.yml.tpl') -Raw
            $envLines = (New-EnvBlock -ShDir $shDir) -join "`n"
            $patch = $template.
                Replace('@@COSTMAXX_EXE@@', $exePath).
                Replace('@@COSTMAXX_DIR@@', $toolDir).
                Replace('@@ENV_BLOCK@@', "`n$envLines`n")
            Set-Content -LiteralPath (Join-Path $stackDir 'cordis.patch.yml') -Value $patch -Encoding utf8NoBOM
            Write-Ok "мостик:   $stackDir"

            & $dsh plugin --profile $Profile add $stackDir
            if ($LASTEXITCODE -ne 0) { throw "Подключение мостика завершилось с кодом $LASTEXITCODE" }

            # CLI обычно сам добавляет пакет с dsh.bundle в список бандлов профиля.
            # Если по какой-то причине не добавил — добавляем явно.
            $manifest = Join-Path $DshHome "profiles\$Profile\package.json"
            if (Test-Path -LiteralPath $manifest) {
                if (Add-BundleEntry -ManifestPath $manifest -BundleName '@local/dsh-costmaxx-mcp') {
                    Write-Note 'пакет добавлен в dsh.profile.bundles вручную'
                }
            }
            Write-Ok "подключён к профилю $Profile"
        }
    }
}

# --- 4. Правила для агента ----------------------------------------------------
if ($AgentRules) {
    Write-Stage 'Правила экономии в глобальных инструкциях'
    $target = Join-Path $DshHome 'AGENTS.md'
    $begin  = '<!-- dsh-econ-stack:begin -->'
    $end    = '<!-- dsh-econ-stack:end -->'

    if ($DryRun) {
        Write-Note "dry-run: дописать блок в $target"
    }
    elseif (-not (Test-Path -LiteralPath $RulesFile)) {
        Write-Warn "нет файла правил: $RulesFile"
    }
    else {
        $body = (Get-Content -LiteralPath $RulesFile -Raw).Trim()
        $block = "`n$begin`n## Экономия контекста (DSH Econ Stack)`n`n$body`n$end`n"

        if ((Test-Path -LiteralPath $target) -and ((Get-Content -LiteralPath $target -Raw) -match [regex]::Escape($begin))) {
            Write-Note "блок уже есть в $target — оставляю как есть"
        }
        else {
            if (Test-Path -LiteralPath $target) {
                $backup = "$target.bak-econ-$(Get-Date -Format 'yyyyMMdd-HHmmss')"
                Copy-Item -LiteralPath $target -Destination $backup -Force
                Add-Content -LiteralPath $target -Value $block -Encoding utf8NoBOM
                Write-Ok "дописано в $target (бэкап: $(Split-Path -Leaf $backup))"
            }
            else {
                Set-Content -LiteralPath $target -Value $block.Trim() -Encoding utf8NoBOM
                Write-Ok "создан $target"
            }
        }
    }
}

# --- 5. Итог ------------------------------------------------------------------
if ($DryRun) {
    Write-Host ''
    Write-Host 'Dry-run завершён: ничего не изменено.' -ForegroundColor Yellow
    exit 0
}

Write-Host @'

Готово. Проверка:
  1. Перезапустите DSH (или перезагрузите страницу GUI).
  2. Plugins -> dsh-argp, dsh-context-lens, costmaxx-mcp, dsh-context, dsh-scope: active.
  3. В сессии: /argp, /context, виджеты dsh-scope в шапке чата.
  4. Экономия на выводе: mcp__costmaxx__costmax_run с длинной командой.
  5. Сводка: costmaxx savings
'@ -ForegroundColor Gray