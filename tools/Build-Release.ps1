# =============================================================================
#  Сборка поставки для пользователей.
#
#  Делает две вещи:
#    release\<имя>\      — готовая папка, её можно просто отдать человеку;
#    release\<имя>.zip   — та же папка архивом, для GitHub Releases.
#
#  В поставку идёт только то, что нужно для работы: лаунчер, инструкция,
#  лицензия, программа, драйвер, пустая папка dumps. Демо-режим (ДЕМО.bat и
#  образец — дамп настоящего блока), README, скриншоты, инструменты сборки,
#  клиентские дампы и сторонняя программа CH341A из архива в поставку не
#  попадают никогда. После сборки поставка проверяется: нет ли в ней
#  дампов, демо и путей или данных с этого компьютера.
#
#  Запуск:  powershell -ExecutionPolicy Bypass -File tools\Build-Release.ps1
# =============================================================================
[CmdletBinding()]
param()
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.IO.Compression, System.IO.Compression.FileSystem

$Root = Split-Path -Parent $PSScriptRoot
$App  = Join-Path $Root 'app\CarPlayActivator.ps1'
$ver  = ([regex]::Match([IO.File]::ReadAllText($App), "\`$KIT_VERSION\s*=\s*'([^']+)'")).Groups[1].Value
if (-not $ver) { throw 'не нашёл $KIT_VERSION в скрипте' }

$name = 'CarPlay_Activator_Camry70_v' + $ver
$out  = Join-Path $Root 'release'
$dir  = Join-Path $out $name
$zip  = Join-Path $out ($name + '.zip')

# Что кладём: относительные пути от корня. Папки — рекурсивно.
# Из driver — только то, чем пользуется программа: 64-битная библиотека
# (её грузит сама программа) и два пакета драйвера целиком (install —
# подписанный, его каталог .CAT покрывает все файлы пакета, поэтому из него
# ничего не выкидываем; setup — запасной установщик WCH).
$include = @(
    'ЗАПУСТИТЬ.bat', 'ЧИТАЙ МЕНЯ.txt', 'LICENSE',
    'app\CarPlayActivator.ps1', 'app\logo.ico',
    'driver\CH341DLLA64.DLL', 'driver\install', 'driver\setup'
)

# Чистим прошлую сборку: папка пересобирается целиком, чтобы в неё не
# затесался файл, который убрали из списка.
if (Test-Path $dir) { Remove-Item $dir -Recurse -Force }
if (Test-Path $zip) { Remove-Item $zip -Force }
New-Item -ItemType Directory -Force -Path $dir | Out-Null

function Copy-Rel([string]$rel) {
    $src = Join-Path $Root $rel
    if (-not (Test-Path $src)) { throw "нет файла: $rel" }
    $dst = Join-Path $dir $rel
    New-Item -ItemType Directory -Force -Path (Split-Path -Parent $dst) | Out-Null
    Copy-Item $src $dst -Force
    Write-Host ('  + ' + $rel)
}
foreach ($item in $include) {
    $src = Join-Path $Root $item
    if (-not (Test-Path $src)) { throw "нет файла: $item" }
    if ((Get-Item $src).PSIsContainer) {
        Get-ChildItem $src -Recurse -File | ForEach-Object {
            Copy-Rel $_.FullName.Substring($Root.Length + 1)
        }
    } else { Copy-Rel $item }
}
# Пустая папка dumps: программа создала бы её сама, но пусть человек сразу
# видит, куда лягут резервные копии и отчёты.
New-Item -ItemType Directory -Force -Path (Join-Path $dir 'dumps') | Out-Null

# ---- проверка поставки: лучше сорвать сборку, чем отдать лишнее
$bad = @()
Get-ChildItem $dir -Recurse -File | ForEach-Object {
    $rel = $_.FullName.Substring($dir.Length + 1)
    if ($_.Extension -eq '.bin')                       { $bad += "дамп или образ: $rel" }
    if ($_.Name -match '(?i)demo|ДЕМО|\.zip$|\.7z$')   { $bad += "лишний файл: $rel" }
    if ($_.Extension -match '^\.(ps1|bat|txt|ini|md)$' -or $_.Name -eq 'LICENSE') {
        $t = [IO.File]::ReadAllText($_.FullName)
        # пути с этого ПК, имя пользователя Windows, адреса почты, заводские номера
        # блоков (EP-ID) и VIN не должны попасть к людям
        foreach ($pat in @([regex]::Escape($env:USERPROFILE), [regex]::Escape($Root),
                           '(?i)[a-z]:[\\/]users[\\/]','[\w.+-]+@[\w-]+\.[a-z]{2,}',
                           '\b23A[0-9A-F]{9}[A-Z0-9]\b', '\b[A-HJ-NPR-Z0-9]{8}[0-9X][A-HJ-NPR-Z0-9]{8}\b')) {
            $m = [regex]::Match($t, $pat)
            if ($m.Success) { $bad += ("личные данные в " + $rel + ": " + $m.Value) }
        }
    }
}
if ($bad.Count) {
    $bad | ForEach-Object { Write-Host ('  !! ' + $_) -ForegroundColor Red }
    Remove-Item $dir -Recurse -Force
    throw 'поставка не собрана: в неё попало лишнее'
}
Write-Host '  проверка: дампов, демо и данных с этого ПК нет'

# Архив собираем сами: CreateFromDirectory в .NET Framework пишет пути через
# обратную косую черту, а по стандарту ZIP нужна прямая — иначе часть
# распаковщиков (на телефоне, онлайн) выдаёт файлы с именами «app\...».
# Имена в UTF-8 с флагом — русские названия видят и Проводник, и 7-Zip.
$fs = [IO.File]::Open($zip, [IO.FileMode]::CreateNew)
try {
    $za = New-Object IO.Compression.ZipArchive($fs, [IO.Compression.ZipArchiveMode]::Create, $false, [Text.Encoding]::UTF8)
    try {
        $base = Split-Path -Parent $dir
        Get-ChildItem $dir -Recurse | Sort-Object FullName | ForEach-Object {
            $rel = $_.FullName.Substring($base.Length + 1).Replace([char]92, [char]47)
            if ($_.PSIsContainer) {
                # пустая папка (dumps) — отдельной записью с косой чертой на конце
                if (-not (Get-ChildItem $_.FullName -Force)) { [void]$za.CreateEntry($rel + '/') }
            } else {
                $e = $za.CreateEntry($rel, [IO.Compression.CompressionLevel]::Optimal)
                $e.LastWriteTime = $_.LastWriteTime
                $w = $e.Open(); $r = [IO.File]::OpenRead($_.FullName)
                try { $r.CopyTo($w) } finally { $r.Close(); $w.Close() }
            }
        }
    } finally { $za.Dispose() }
} finally { $fs.Close() }

$size  = [Math]::Round((Get-Item $zip).Length / 1MB, 1)
$files = (Get-ChildItem $dir -Recurse -File).Count
Write-Host ''
Write-Host ('Папка для отправки: ' + $dir + '   (' + $files + ' файлов)')
Write-Host ('Архив:              ' + $zip + '   (' + $size + ' МБ)')
