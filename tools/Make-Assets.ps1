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
    foreach ($n in 'CPA_FAKE', 'CPA_SNAP', 'CPA_AUTORUN', 'CPA_SNAPAT', 'CPA_SNAPPHASE', 'CPA_SNAPN', 'CPA_EXPORT_ASSETS', 'CPA_DUMPS', 'CPA_RESTORE', 'CPA_CONFIRM') {
        Remove-Item ("Env:" + $n) -ErrorAction SilentlyContinue
    }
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
function Shot([string]$name, [string]$auto, [hashtable]$extra) {
    Clear-Env
    Copy-Item $clean $work -Force
    $env:CPA_FAKE    = $work
    $env:CPA_SNAP    = Join-Path $tmp ($name + '.png')
    $env:CPA_AUTORUN = $auto
    if ($extra) { foreach ($k in $extra.Keys) { Set-Item ("Env:" + $k) ([string]$extra[$k]) } }
    Write-Host ("  снимок " + $name + ' ...')
    Run-App
}
Shot 'main'    ''
Shot 'check'   'check'
Shot 'final'   'go+loud' @{ CPA_SNAPPHASE = 11; CPA_SNAPN = 14 }                    # финальный баннер
# В README идут только эти три; промежуточные кадры не нужны.
foreach ($n in 'main.png', 'check.png', 'final_ph11.png') { Copy-Item (Join-Path $tmp $n) (Join-Path $Shots $n) -Force }
Clear-Env
Remove-Item $work, $clean -ErrorAction SilentlyContinue
Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue

Write-Host ''
Write-Host 'Готово:'
Get-ChildItem (Join-Path $Docs 'logo'), $Shots | ForEach-Object { '  ' + $_.FullName.Substring($Root.Length + 1) }
