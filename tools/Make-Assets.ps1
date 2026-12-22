# =============================================================================
#  Сборка ассетов: логотип (PNG, .ico, баннер) и скриншоты для README.
#  Всё рисует сама программа в демо-режиме — железо не нужно.
#  Запуск:  powershell -ExecutionPolicy Bypass -File tools\Make-Assets.ps1
# =============================================================================
$ErrorActionPreference = 'Stop'
$Root = Split-Path -Parent $PSScriptRoot
$App  = Join-Path $Root 'app\CarPlayActivator.ps1'
$Docs = Join-Path $Root 'docs'
$Shots = Join-Path $Docs 'screenshots'
New-Item -ItemType Directory -Force -Path (Join-Path $Docs 'logo'), $Shots | Out-Null

function Run-App {
    & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $App
    if ($LASTEXITCODE -ne 0) { throw "программа завершилась с кодом $LASTEXITCODE" }
}
function Clear-Env {
    Get-ChildItem Env: | Where-Object { $_.Name -like 'CPA_*' } | ForEach-Object { Remove-Item ('Env:' + $_.Name) }
}

# 1. Логотип, иконка, баннер
Clear-Env
$env:CPA_EXPORT_ASSETS = Join-Path $Docs 'logo'
Write-Host '  логотип и баннер ...'
Run-App
Copy-Item (Join-Path $Docs 'logo\logo.ico') (Join-Path $Root 'app\logo.ico') -Force

# 2. Скриншоты в демо-режиме.
# Образец — дамп настоящего блока: на экране программы видны hex-строки, а в
# дампе есть ключи и сопряжения Bluetooth. Поэтому снимки делаются с
# обезличенной копии: всё, кроме флагов загрузки и блоков параметров,
# заменено случайными байтами (стёртые 0xFF остаются), EP-ID — условный.
Add-Type -TypeDefinition @'
public static class CleanSample {
    static bool Keep(int i) {
        return (i >= 0x3B0000 && i < 0x3C0000)      // флаги загрузки
            || (i >= 0x3C0000 && i < 0x3C0010)      // табличка: парт-номер
            || (i >= 0x3C0020 && i < 0x3C0024)      // табличка: дата
            || (i >= 0x3D0000 && i < 0x450000);     // блоки параметров A и B
    }
    public static byte[] Make(byte[] src) {
        byte[] d = (byte[])src.Clone();
        var rnd = new System.Random(70);
        for (int i = 0; i < d.Length; i++) {
            if (d[i] == 0xFF || Keep(i)) continue;
            byte v; do { v = (byte)rnd.Next(256); } while (v == 0xFF);
            d[i] = v;
        }
        byte[] ep = System.Text.Encoding.ASCII.GetBytes("23A000000000D");
        System.Array.Copy(ep, 0, d, 0x3C0010, ep.Length);
        return d;
    }
}
'@
$sample = Join-Path $Root 'demo\sample.bin'
$clean  = Join-Path $Root 'demo\_shots_clean.bin'
$work   = Join-Path $Root 'demo\_shots_work.bin'
$tmp    = Join-Path $Root 'demo\_shots'
[IO.File]::WriteAllBytes($clean, [CleanSample]::Make([IO.File]::ReadAllBytes($sample)))
Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue
New-Item -ItemType Directory -Force -Path $tmp | Out-Null
# $auto — что нажать, shot:имя снимает окно в этот момент. CPA_PUBLIC=1 ставит
# обычную шапку вместо «показ на файле». Снимаем в полтора раза крупнее.
function Shot([string]$auto, [hashtable]$extra) {
    Clear-Env
    Copy-Item $clean $work -Force
    $env:CPA_FAKE    = $work
    $env:CPA_DUMPS   = Join-Path $tmp 'dumps'
    $env:CPA_SNAP    = Join-Path $tmp 'okno.png'
    $env:CPA_PUBLIC  = '1'
    $env:CPA_SCALE   = '1.5'
    $env:CPA_AUTORUN = $auto
    if ($extra) { foreach ($k in $extra.Keys) { Set-Item ("Env:" + $k) ([string]$extra[$k]) } }
    Run-App
}
Write-Host '  снимки окна ...'
# программатор уже в ноутбуке, прищепку ещё не надели
Shot 'poll:3500 shot:podklyuchenie' @{ CPA_CLIP = 60000 }
Shot 'check wait:2500 shot:podhodit go wait:3500 shot:gotovo'
Get-ChildItem $Shots -Filter *.png | Remove-Item
foreach ($n in 'podklyuchenie', 'podhodit', 'gotovo') { Copy-Item (Join-Path $tmp ('okno_' + $n + '.png')) (Join-Path $Shots ($n + '.png')) -Force }
Clear-Env
Remove-Item $work, $clean -ErrorAction SilentlyContinue
Get-ChildItem $tmp -Recurse -File -ErrorAction SilentlyContinue | ForEach-Object { $_.IsReadOnly = $false }
Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue

Write-Host ''
Write-Host 'Готово:'
Get-ChildItem (Join-Path $Docs 'logo'), $Shots | ForEach-Object { '  ' + $_.FullName.Substring($Root.Length + 1) }
