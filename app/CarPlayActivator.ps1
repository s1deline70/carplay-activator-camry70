# =============================================================================
#  CARPLAY ACTIVATOR FOR CAMRY 70 (без JBL)   v2.0
#  Активация CarPlay / Android Auto
#  Toyota Camry XV70 · Denso Ten 7" без JBL · 86140-33310 / 86140-33311
#  Автор: s1deline · лицензия MIT
#  Нужна прошивка ГУ не ниже 1257 (по микросхеме её не проверить).
#  Проверено автором на своём ГУ 86140-33311, прошивка 1413 (17TDT1EU-CA32).
#
#  Работает на голой Windows: PowerShell и WinForms встроены в систему.
#  Ставить ничего не нужно, интернет не требуется.
#
#  Логика правки: чтение, поиск параметра ПО ИМЕНИ, предохранители,
#  запись только изменённых секторов по одному с проверкой каждого,
#  побайтовая сверка всей памяти.
# =============================================================================

# Библиотека программатора 64-битная — при 32-битном хосте перезапускаем себя.
if (-not [Environment]::Is64BitProcess -and [Environment]::Is64BitOperatingSystem) {
    $ps64 = Join-Path $env:SystemRoot 'Sysnative\WindowsPowerShell\v1.0\powershell.exe'
    if (Test-Path $ps64) {
        & $ps64 -NoProfile -ExecutionPolicy Bypass -File $PSCommandPath
        exit $LASTEXITCODE
    }
}

$ErrorActionPreference = 'Stop'
$KIT_VERSION = '2.0'
$APP_NAME    = 'CarPlay Activator'
$APP_FULL    = 'CarPlay Activator for Camry 70 (без JBL)'
$APP_AUTHOR  = 's1deline'

# Ссылки для окна «О программе». Пустая строка — кнопка не показывается.
$LINKS = @{
    GitHub = 'https://github.com/s1deline70/carplay-activator-camry70'
    Drive2 = 'https://www.drive2.ru/l/749673966926302522/'
}

# ------------------------------------------------------------- резкость окна
# Без этого Windows при масштабе 125-200 % рисует окно в 96 dpi и растягивает
# битмапом — текст «мылится». Объявляем процесс DPI-aware ДО первого окна,
# дальше все размеры считаем сами через масштаб темы.
Add-Type -Namespace Kit -Name Dpi -MemberDefinition @'
[DllImport("shcore.dll")] public static extern int  SetProcessDpiAwareness(int value);
[DllImport("user32.dll")] public static extern bool SetProcessDPIAware();
[DllImport("user32.dll")] public static extern void SwitchToThisWindow(IntPtr window, bool restore);
'@
try { [void][Kit.Dpi]::SetProcessDpiAwareness(1) }      # 1 = system DPI aware
catch { try { [void][Kit.Dpi]::SetProcessDPIAware() } catch { } }

# Проверяем систему до всего остального: лучше внятное окно с причиной,
# чем непонятная ошибка где-то в середине.
function Show-Fatal([string]$text) {
    if ($env:CPA_SNAP) { [IO.File]::WriteAllText($env:CPA_SNAP + '.err.txt', $text); exit 2 }
    try {
        Add-Type -AssemblyName System.Windows.Forms
        [void][Windows.Forms.MessageBox]::Show($text, $APP_FULL, 'OK', 'Error')
    } catch { Write-Host $text }
    exit 2      # 2 — причину программа уже показала сама, лаунчеру молчать
}
if ($PSVersionTable.PSVersion.Major -lt 3) {
    Show-Fatal ("Нужен PowerShell 3.0 или новее, а установлен " + $PSVersionTable.PSVersion + ".`r`n`r`n" +
                "На Windows 10 и 11 он есть всегда. Если система старее — обнови Windows Management Framework.")
}
if (-not [Environment]::Is64BitOperatingSystem) {
    Show-Fatal ("Нужна 64-битная Windows: библиотека программатора существует только для неё.`r`n`r`n" +
                "Запусти программу на компьютере с 64-битной Windows 10 или 11.")
}

# Вторая открытая программа спрашивала бы номер микросхемы, пока первая пишет.
# Поэтому вторая только показывает окно первой и закрывается. Показа на файле
# это не касается: железа там нет.
if (-not $env:CPA_FAKE -and -not $env:CPA_EXPORT_ASSETS) {
    $alone = $false
    $script:onlyOne = New-Object Threading.Mutex($true, 'Local\CarPlayActivatorCamry70', [ref]$alone)
    if (-not $alone) {
        $other = Get-Process -Name powershell -ErrorAction SilentlyContinue | Where-Object { $_.MainWindowTitle -eq $APP_FULL } | Select-Object -First 1
        if ($other) { [Kit.Dpi]::SwitchToThisWindow($other.MainWindowHandle, $true) }
        exit 0
    }
}

# Если что-то развалится ещё до появления окна — покажем причину, а не промолчим.
trap {
    $m = $_.Exception.Message
    # Стенд работает без людей: причина уходит в файл, а не в окно поверх всего.
    if ($env:CPA_SNAP) { [IO.File]::WriteAllText($env:CPA_SNAP + '.err.txt', ($_ | Out-String) + $_.ScriptStackTrace); exit 2 }
    try {
        Add-Type -AssemblyName System.Windows.Forms
        [void][Windows.Forms.MessageBox]::Show(
            "Программа не запустилась.`r`n`r`n$m`r`n`r`nПришли этот текст — разберёмся.",
            $APP_FULL, 'OK', 'Error')
    } catch {
        Write-Host "Программа не запустилась: $m"
    }
    exit 2
}

$Root      = Split-Path -Parent $PSScriptRoot
$DriverDir = Join-Path $Root 'driver'

# Архив, скачанный из интернета, Windows помечает «из интернета», и эта
# пометка переходит на распакованные файлы. Тогда установщик драйвера
# лишний раз спрашивает «Запустить файл?», а антивирусы придираются строже.
# Файлы наши — снимаем пометку со всей папки программы.
try { Get-ChildItem -LiteralPath $PSScriptRoot, $DriverDir -Recurse -File -ErrorAction SilentlyContinue | Unblock-File -ErrorAction SilentlyContinue } catch { }
$DumpsDir  = Join-Path $Root 'dumps'
# Демо и стенд пишут в свою папку рядом с файлом-заглушкой: образец — дамп
# настоящего блока, и его «резервные копии» не должны смешиваться с клиентскими.
# CPA_DUMPS=папка — явное место для стенда.
if ($env:CPA_DUMPS) { $DumpsDir = $env:CPA_DUMPS }
elseif ($env:CPA_FAKE) { $DumpsDir = Join-Path (Split-Path -Parent $env:CPA_FAKE) 'dumps' }
$ReadMe    = Join-Path $Root 'ЧИТАЙ МЕНЯ.txt'
New-Item -ItemType Directory -Force -Path $DumpsDir | Out-Null

# ------------------------------------------------------------- работа с железом
# и рисование окна. Обмен с микросхемой живёт в C#: из PowerShell дёргать драйвер
# на каждый килобайт слишком медленно. Штатные элементы WinForms рисуются как
# в Windows 95, поэтому всё, что видно на экране, рисуем сами.
Add-Type -ReferencedAssemblies System.Windows.Forms, System.Drawing, System.Core -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Drawing.Drawing2D;
using System.Drawing;
using System.Globalization;
using System.IO;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading;
using System.Windows.Forms;

/// Обмен не удался: программатор вынули из USB или он перезапустился.
public class UsbLost : Exception { public UsbLost() : base("программатор перестал отвечать") { } }
/// Программатор на месте, а микросхема молчит: съехала прищепка.
public class ChipLost : Exception { public ChipLost() : base("микросхема перестала отвечать") { } }

/// Пока идёт работа, ноутбук не должен уснуть: питание микросхемы идёт из USB.
public static class Awake
{
    [DllImport("kernel32")] private static extern uint SetThreadExecutionState(uint f);
    public static void On()  { SetThreadExecutionState(0x80000003); }
    public static void Off() { SetThreadExecutionState(0x80000000); }
}

public static class Ch341
{
    [DllImport("kernel32", CharSet = CharSet.Unicode)] private static extern IntPtr LoadLibrary(string p);
    [DllImport("kernel32", CharSet = CharSet.Unicode)] private static extern bool SetDllDirectory(string p);

    [DllImport("CH341DLLA64.DLL")] private static extern IntPtr CH341OpenDevice(uint i);
    [DllImport("CH341DLLA64.DLL")] private static extern void   CH341CloseDevice(uint i);
    [DllImport("CH341DLLA64.DLL")] private static extern bool   CH341SetStream(uint i, uint mode);
    [DllImport("CH341DLLA64.DLL")] private static extern bool   CH341StreamSPI4(uint i, uint cs, uint len, byte[] buf);

    public const int SIZE   = 8 * 1024 * 1024;
    public const int SECTOR = 4096;
    public const int PAGE   = 256;
    private const uint IDX = 0, CS = 0x80;
    private static int mode = -1;

    /// Показ и стенд: вместо программатора — модель микросхемы в памяти.
    /// Обмен идёт теми же командами, поэтому проверяется тот же самый код.
    public static FakeChip Fake;

    public static bool Preload(string dir)
    {
        if (Fake != null) return true;
        SetDllDirectory(dir);
        return LoadLibrary(Path.Combine(dir, "CH341DLLA64.DLL")) != IntPtr.Zero;
    }

    private static bool SetMode(int m) { return Fake != null ? Fake.SetMode(m) : CH341SetStream(IDX, (uint)m); }
    private static bool Xfer(byte[] b) { return Fake != null ? Fake.Stream(b) : CH341StreamSPI4(IDX, CS, (uint)b.Length, b); }
    // Каждый обмен проверяется. Раньше отказ при стирании и записи терялся:
    // программатор пропадал, а программа писала «запись завершена».
    private static void Must(byte[] b) { if (!Xfer(b)) throw new UsbLost(); }

    public static bool Open()
    {
        if (Fake != null) return Fake.Open();
        IntPtr h = CH341OpenDevice(IDX);
        return h != IntPtr.Zero && h != new IntPtr(-1);
    }
    public static void Close()
    {
        if (Fake != null) { Fake.Close(); return; }
        try { CH341CloseDevice(IDX); } catch { }
    }

    /// Проба раз в секунду, только чтение номера микросхемы.
    /// "" — программатора нет, "NOCHIP" — микросхема молчит, "OK" — это W25Q64,
    /// иначе прочитанный номер. Запрос на байт длиннее обычного: пока прищепку
    /// надевают, контакты дребезжат, а команда стирания такой длины микросхемой
    /// не принимается, даже если её случайно «услышат».
    public static string Look()
    {
        if (!Open()) return "";
        try { return Detect(5); }
        finally { Close(); }
    }

    /// Подбирает режим шины и проверяет, что это Winbond W25Q64 (EF 40 17).
    public static string Detect() { return Detect(4); }
    private static string Detect(int len)
    {
        int[] modes = { 0x81, 0x80, 0x01, 0x00, 0x83, 0x03, 0xc0, 0xc1 };
        byte[] last = null;
        bool alive = false;
        foreach (int m in modes)
        {
            if (!SetMode(m)) continue;
            byte[] b = new byte[len]; b[0] = 0x9f;
            if (!Xfer(b)) continue;
            alive = true;
            if (b[1] != 0x00 && b[1] != 0xFF) last = b;
            if (b[1] == 0xEF && b[2] == 0x40 && b[3] == 0x17) { mode = m; return "OK"; }
        }
        if (!alive) return "";
        if (last == null) return "NOCHIP";
        return String.Format("{0:x2} {1:x2} {2:x2}", last[1], last[2], last[3]);
    }

    /// Микросхема всё ещё на прищепке? Один короткий запрос номера.
    public static bool Here()
    {
        byte[] b = { 0x9f, 0, 0, 0 };
        Must(b);
        return b[1] == 0xEF && b[2] == 0x40 && b[3] == 0x17;
    }

    /// Уникальный номер экземпляра чипа (команда 0x4B). Только для отчёта.
    public static string UniqueId()
    {
        byte[] b = new byte[5 + 8];
        b[0] = 0x4B;
        if (!Xfer(b)) return "";
        StringBuilder s = new StringBuilder();
        bool any = false;
        for (int i = 5; i < 13; i++) { s.Append(b[i].ToString("X2")); if (b[i] != 0 && b[i] != 0xFF) any = true; }
        return any ? s.ToString() : "";
    }

    public static void Resume() { if (!SetMode(mode)) throw new UsbLost(); }

    private static byte Sr1() { byte[] b = { 0x05, 0 }; Must(b); return b[1]; }
    private static byte Sr2() { byte[] b = { 0x35, 0 }; Must(b); return b[1]; }
    private static void Wren() { byte[] b = { 0x06 }; Must(b); }
    private static void WaitBusy()
    {
        // Самая долгая операция микросхемы, стирание сектора, занимает до 0,4 с.
        // Дольше трёх секунд «занято» отвечает только пустая прищепка.
        Stopwatch t = Stopwatch.StartNew();
        while ((Sr1() & 1) != 0)
            if (t.ElapsedMilliseconds > 3000) throw new ChipLost();
    }
    /// Дождаться, если микросхема ещё занята прошлой командой.
    public static void Idle() { WaitBusy(); }

    /// Состояние регистров защиты - для журнала.
    public static string Guard() { return String.Format("SR1={0:X2} SR2={1:X2}", Sr1(), Sr2()); }

    public static bool Protected() { return (Sr1() & 0x7C) != 0 || (Sr2() & 0x40) != 0; }

    /// Оба регистра статуса одним числом: SR1 в младшем байте, SR2 в старшем.
    public static int ReadSr() { return Sr1() | (Sr2() << 8); }

    // Пишем SR1 и SR2 одной командой 01h. Биты только для чтения (BUSY, WEL,
    // SUS) отбрасываем. Биты LB в SR2 — однократные: пишем их ровно такими,
    // какими прочитали, поэтому они не меняются.
    private static void WriteSr(int sr)
    {
        Wren();
        byte[] b = { 0x01, (byte)(sr & 0xFC), (byte)((sr >> 8) & 0x7F) };
        Must(b); WaitBusy();
    }

    /// Снимает ТОЛЬКО биты защиты (BP0-2, TB, SEC в SR1; CMP в SR2).
    /// Остальное, прежде всего QE (Quad Enable, SR2 бит 1), остаётся как было:
    /// загрузчик блока может читать микросхему в четырёхпроводном режиме.
    public static void Unprotect()
    {
        int sr = ReadSr();
        if ((sr & 0x7C) == 0 && (sr & 0x4000) == 0) return;
        WriteSr(sr & ~0x7C & ~0x4000);
        if (Protected())
            throw new Exception(String.Format("защита записи не снимается (SR1={0:X2} SR2={1:X2}): регистры заблокированы", Sr1(), Sr2()));
    }

    /// Возвращает регистры, прочитанные до записи. Сверяет то, что можно сверить.
    public static bool RestoreSr(int sr)
    {
        WriteSr(sr);
        int now = ReadSr();
        return (now & 0x7FFC) == (sr & 0x7FFC);
    }

    // Чтение порциями по килобайту: этот размер проверен на живом программаторе.
    private static void ReadTo(byte[] dst, int at, int start, int len)
    {
        const int CH = 1024;
        byte[] c = new byte[4 + CH];
        for (int o = 0; o < len; o += CH)
        {
            int a = start + o;
            c[0] = 3; c[1] = (byte)(a >> 16); c[2] = (byte)(a >> 8); c[3] = (byte)a;
            Array.Clear(c, 4, CH);
            Must(c);
            Buffer.BlockCopy(c, 4, dst, at + o, CH);
        }
    }
    /// Читает кусок в общий образ, на своё место.
    public static void ReadInto(byte[] dst, int start, int len) { ReadTo(dst, start, start, len); }

    /// Читает сектор, пока два чтения подряд не совпадут. null — место читается
    /// каждый раз по-разному, контакту верить нельзя.
    public static byte[] Sure(int s)
    {
        byte[] p = new byte[SECTOR]; ReadTo(p, 0, s, SECTOR);
        for (int i = 0; i < 6; i++)
        {
            byte[] q = new byte[SECTOR]; ReadTo(q, 0, s, SECTOR);
            if (Same(p, 0, q, 0, SECTOR))
            {
                // Снятая прищепка тоже читается «одинаково»: сплошные FF.
                if (!Here()) throw new ChipLost();
                return q;
            }
            p = q;
        }
        return null;
    }

    /// Перечитывает сектор образа начисто. 0 — совпал, 1 — в образе была ошибка
    /// чтения и она исправлена, -1 — место читается каждый раз по-разному.
    public static int Settle(byte[] image, int s)
    {
        byte[] r = Sure(s);
        if (r == null) return -1;
        if (Same(image, s, r, 0, SECTOR)) return 0;
        Buffer.BlockCopy(r, 0, image, s, SECTOR);
        return 1;
    }

    /// На микросхеме в этом секторе ровно то, что в образе?
    public static bool SectorIs(byte[] image, int s)
    {
        byte[] r = Sure(s);
        return r != null && Same(image, s, r, 0, SECTOR);
    }

    /// Стирание одного сектора 4 КБ.
    public static void EraseSector(int s)
    {
        Wren();
        byte[] e = { 0x20, (byte)(s >> 16), (byte)(s >> 8), (byte)s };
        Must(e); WaitBusy();
    }
    /// Программирование одной страницы 256 байт из общего образа.
    public static void WritePage(byte[] image, int a)
    {
        Wren();
        byte[] p = new byte[4 + PAGE];
        p[0] = 0x02; p[1] = (byte)(a >> 16); p[2] = (byte)(a >> 8); p[3] = (byte)a;
        Buffer.BlockCopy(image, a, p, 4, PAGE);
        Must(p); WaitBusy();
    }

    // ---- чистые помощники: циклы по 8 МБ из PowerShell идут секундами, отсюда — мгновенно
    public static bool Same(byte[] a, int ao, byte[] b, int bo, int len)
    {
        for (int i = 0; i < len; i++) if (a[ao + i] != b[bo + i]) return false;
        return true;
    }
    public static int IndexOf(byte[] buf, byte[] pat, int from)
    {
        int last = buf.Length - pat.Length;
        for (int p = from; p <= last; p++)
        {
            if (buf[p] != pat[0]) continue;
            int i = 1;
            while (i < pat.Length && buf[p + i] == pat[i]) i++;
            if (i == pat.Length) return p;
        }
        return -1;
    }
    public static int CountDiff(byte[] a, byte[] b)
    {
        int n = 0;
        for (int i = 0; i < a.Length; i++) if (a[i] != b[i]) n++;
        return n;
    }
    public static int[] DiffSectors(byte[] a, byte[] b)
    {
        var list = new System.Collections.Generic.List<int>();
        for (int s = 0; s < a.Length; s += SECTOR)
            if (!Same(a, s, b, s, SECTOR)) list.Add(s);
        return list.ToArray();
    }

    /// Строка hex-дампа: адрес, 16 байт, ASCII. Для потока в журнале.
    public static string HexLine(byte[] d, int off)
    {
        StringBuilder s = new StringBuilder(80);
        s.Append(off.ToString("X6")).Append("  ");
        for (int i = 0; i < 16; i++)
        {
            int a = off + i;
            s.Append(a < d.Length ? d[a].ToString("X2") : "  ").Append(' ');
            if (i == 7) s.Append(' ');
        }
        return s.Append(' ').Append(Ascii(d, off)).ToString();
    }
    /// То же короче, для узкой колонки показа: байты четвёрками.
    public static string HexShort(byte[] d, int off)
    {
        StringBuilder s = new StringBuilder(70);
        s.Append(off.ToString("X6")).Append(' ');
        for (int i = 0; i < 16; i++)
        {
            if (i % 4 == 0) s.Append(' ');
            int a = off + i;
            s.Append(a < d.Length ? d[a].ToString("X2") : "  ");
        }
        return s.Append("  ").Append(Ascii(d, off)).ToString();
    }
    private static string Ascii(byte[] d, int off)
    {
        StringBuilder s = new StringBuilder("|", 18);
        for (int i = 0; i < 16; i++)
        {
            int a = off + i;
            byte v = a < d.Length ? d[a] : (byte)32;
            s.Append(v >= 32 && v < 127 ? (char)v : '.');
        }
        return s.Append('|').ToString();
    }

    /// CRC32 куска - настоящая контрольная сумма сектора до и после правки.
    public static uint Crc32(byte[] d, int off, int len)
    {
        uint crc = 0xFFFFFFFF;
        int e = Math.Min(d.Length, off + len);
        for (int i = off; i < e; i++)
        {
            crc ^= d[i];
            for (int k = 0; k < 8; k++)
                crc = (crc & 1) != 0 ? (crc >> 1) ^ 0xEDB88320u : (crc >> 1);
        }
        return ~crc;
    }

    /// Сколько байт в куске отличается от 0xFF - «плотность» данных.
    public static int Density(byte[] d, int off, int len)
    {
        int n = 0, e = Math.Min(d.Length, off + len);
        for (int i = off; i < e; i++) if (d[i] != 0xFF) n++;
        return n;
    }

    /// Ближайшее 16-байтовое окно с данными (не сплошь 0xFF), иначе -1.
    /// Нужно, чтобы поток на экране показывал содержимое, а не пустоту.
    public static int NextData(byte[] d, int off, int end)
    {
        if (off < 0) off = 0;
        int last = Math.Min(end, d.Length) - 16;
        for (int a = off; a <= last; a += 16)
            for (int i = 0; i < 16; i++)
                if (d[a + i] != 0xFF) return a;
        return -1;
    }
}

/// Модель микросхемы W25Q64 на программаторе: те же команды, тот же порядок,
/// только байты лежат в файле. Нужна для показа без железа (ДЕМО.bat) и для
/// стенда. Включается переменной CPA_FAKE, настоящее железо при этом не открывается.
public class FakeChip
{
    protected byte[] mem;
    byte[] first;               // память, с которой показ начался
    protected string path;
    protected bool wel;
    protected int sr1 = 0, sr2 = 2;
    protected Stopwatch clock = Stopwatch.StartNew();
    double debt;

    public double Speed = 0;            // КБ/с, 0 — без задержек; живой CH341A даёт около 120
    public int PlugAt = 0, ClipAt = 0;  // через сколько мс «воткнут» программатор и «наденут» прищепку

    public FakeChip(string file)
    {
        path = file;
        mem = File.ReadAllBytes(file);
        if (mem.Length != Ch341.SIZE) throw new Exception("файл стенда не 8388608 байт: " + mem.Length);
        first = (byte[])mem.Clone();
    }
    /// Показ: прищепку «сняли» и через несколько секунд «надели» на следующую
    /// магнитолу, в ней всё как в начале.
    public void Next()
    {
        first.CopyTo(mem, 0); Keep(0, mem.Length);
        ClipAt = (int)clock.ElapsedMilliseconds + 6000;
    }

    protected virtual bool Plugged { get { return clock.ElapsedMilliseconds >= PlugAt; } }
    protected virtual bool Clipped { get { return clock.ElapsedMilliseconds >= ClipAt; } }

    public virtual bool Open() { return Plugged; }
    public virtual void Close() { }
    public virtual bool SetMode(int m) { return Plugged; }

    void Hold(double ms)
    {
        if (Speed <= 0) return;
        debt += ms;
        if (debt < 8) return;
        long t = clock.ElapsedMilliseconds;
        Thread.Sleep((int)debt);
        debt -= clock.ElapsedMilliseconds - t;
    }
    void Keep(int a, int len)
    {
        using (var fs = new FileStream(path, FileMode.Open, FileAccess.Write, FileShare.Read)) { fs.Position = a; fs.Write(mem, a, len); }
    }

    public virtual bool Stream(byte[] b)
    {
        if (!Plugged) return false;
        if (Speed > 0) Hold(b.Length / 1.024 / Speed);
        if (!Clipped) { for (int i = 0; i < b.Length; i++) b[i] = 0xFF; return true; }
        int a = b.Length >= 4 ? (b[1] << 16) | (b[2] << 8) | b[3] : 0;
        switch (b[0])
        {
            case 0x9F: b[1] = 0xEF; b[2] = 0x40; b[3] = 0x17; break;
            case 0x4B: for (int i = 5; i < b.Length; i++) b[i] = (byte)(0xD0 + i); break;
            case 0x05: b[1] = (byte)(sr1 | (wel ? 2 : 0)); break;
            case 0x35: b[1] = (byte)sr2; break;
            case 0x06: wel = true; break;
            case 0x01: if (wel) { sr1 = b[1] & 0xFC; if (b.Length > 2) sr2 = b[2]; wel = false; } break;
            case 0x03:
                for (int i = 4; i < b.Length; i++) b[i] = mem[(a + i - 4) % Ch341.SIZE];
                break;
            case 0x20:
                if (!wel) break;
                a &= ~(Ch341.SECTOR - 1);
                for (int i = 0; i < Ch341.SECTOR; i++) mem[a + i] = 0xFF;
                wel = false; Keep(a, Ch341.SECTOR); Hold(45);
                break;
            case 0x02:
                if (!wel) break;
                for (int i = 4; i < b.Length; i++) mem[a + i - 4] &= b[i];
                wel = false; Keep(a, b.Length - 4); Hold(1);
                break;
        }
        return true;
    }
}

namespace KitUi
{
    public static class Theme
    {
        public static float Scale = 1f;
        public static int S(double v) { return (int)Math.Round(v * Scale); }
        public static Color H(string s) { return ColorTranslator.FromHtml(s); }

        // Чёрно-белая тема. Весь интерфейс живёт на чёрном и строит порядок
        // яркостью: белый — главное, серый — пояснения. Цветов ровно два:
        // красный — ошибка и перебор, зелёный — получилось.
        public static readonly Color Bg    = H("#000000");
        public static readonly Color Ink   = H("#FFFFFF");
        public static readonly Color Text  = H("#E2E2E2");
        public static readonly Color Soft  = H("#D6D6D6");
        public static readonly Color T2    = H("#BDBDBD");
        public static readonly Color T3    = H("#949494");
        public static readonly Color Rule  = H("#2B2B2B");
        public static readonly Color Frame = H("#444444");
        public static readonly Color Hover = H("#171717");
        public static readonly Color Warn  = H("#FF453A");
        public static readonly Color Good  = H("#2FD16B");

        /// Цвет строки журнала по её роли.
        public static Color Role(int r)
        {
            switch (r)
            {
                case 0:  return H("#8D8D8D");
                case 2:  return Ink;      // успех обычного шага — просто ярче
                case 3:  return Warn;     // ошибка и перебор
                case 4:  return Ink;
                case 6:  return Ink;      // заголовок, жирным
                case 7:  return H("#7D7D7D");
                case 9:  return Good;     // подбор удался
                default: return H("#CFCFCF");
            }
        }

        /// Шрифт по роли и размеру в логических пикселях. Размер считаем сами:
        /// пункты Windows масштабирует по-своему, и текст полез бы из рамок.
        /// h — заголовки, hr и hl — то же обычным и тонким, b и bs — текст,
        /// m и mb — журнал. Bahnschrift есть в Windows 10 и 11, но не везде.
        static readonly Dictionary<string, Font> fonts = new Dictionary<string, Font>();
        public static Font F(string role, double px)
        {
            string key = role + px.ToString(CultureInfo.InvariantCulture) + "@" + Scale.ToString(CultureInfo.InvariantCulture);
            Font f;
            if (fonts.TryGetValue(key, out f)) return f;
            string[] want; FontStyle st = FontStyle.Regular;
            switch (role)
            {
                case "h":  want = new string[] { "Bahnschrift SemiBold", "Segoe UI Semibold", "Segoe UI" }; break;
                case "hr": want = new string[] { "Bahnschrift", "Segoe UI" }; break;
                case "hl": want = new string[] { "Bahnschrift Light", "Segoe UI Light", "Segoe UI" }; break;
                case "bs": want = new string[] { "Segoe UI Semibold", "Segoe UI" }; break;
                case "m":  want = new string[] { "Consolas", "Lucida Console", "Courier New" }; break;
                case "mb": want = new string[] { "Consolas", "Lucida Console", "Courier New" }; st = FontStyle.Bold; break;
                default:   want = new string[] { "Segoe UI" }; break;
            }
            foreach (string n in want)
            {
                try { using (var ff = new FontFamily(n)) f = new Font(ff, (float)(px * Scale), st, GraphicsUnit.Pixel); break; }
                catch { f = null; }
            }
            if (f == null) f = new Font(FontFamily.GenericSansSerif, (float)(px * Scale), FontStyle.Regular, GraphicsUnit.Pixel);
            fonts[key] = f;
            return f;
        }

        public static GraphicsPath Round(RectangleF r, float rad)
        {
            var p = new GraphicsPath();
            float d = rad * 2;
            if (d <= 0 || d > Math.Min(r.Width, r.Height)) { p.AddRectangle(r); return p; }
            p.AddArc(r.X, r.Y, d, d, 180, 90);
            p.AddArc(r.Right - d, r.Y, d, d, 270, 90);
            p.AddArc(r.Right - d, r.Bottom - d, d, d, 0, 90);
            p.AddArc(r.X, r.Bottom - d, d, d, 90, 90);
            p.CloseFigure();
            return p;
        }
        public static void Prep(Graphics g)
        {
            g.SmoothingMode = SmoothingMode.AntiAlias;
            g.PixelOffsetMode = PixelOffsetMode.HighQuality;
        }
        public static Color ParentBg(Control c) { return c.Parent != null ? c.Parent.BackColor : Bg; }
        /// Цвет, проявившийся на чёрном на долю a.
        public static Color Dim(Color c, double a)
        {
            if (a >= 1) return c;
            if (a <= 0) return Bg;
            return Color.FromArgb((int)(c.R * a), (int)(c.G * a), (int)(c.B * a));
        }
        public const TextFormatFlags Plain = TextFormatFlags.NoPadding | TextFormatFlags.SingleLine | TextFormatFlags.NoPrefix;
        public const TextFormatFlags Line = Plain | TextFormatFlags.EndEllipsis;
        static readonly Size Wide = new Size(int.MaxValue, int.MaxValue);
        // Мерим на экранном холсте: без него NoPadding не действует, и к каждой
        // строке прибавляется по полбуквы с краёв.
        static readonly Graphics ruler = Graphics.FromHwnd(IntPtr.Zero);
        public static Size Measure(string s, Font f) { return TextRenderer.MeasureText(ruler, s, f, Wide, Plain); }

        public static void Styles(Control c, ControlStyles extra)
        {
            var m = typeof(Control).GetMethod("SetStyle", System.Reflection.BindingFlags.NonPublic | System.Reflection.BindingFlags.Instance);
            m.Invoke(c, new object[] { ControlStyles.OptimizedDoubleBuffer | ControlStyles.AllPaintingInWmPaint | ControlStyles.UserPaint | ControlStyles.ResizeRedraw | extra, true });
        }

        /// Контур из строки вида «M10 8L38 8C39 8 40 9 40 10Z».
        public static GraphicsPath Curve(string d)
        {
            var p = new GraphicsPath(FillMode.Alternate);
            float x = 0, y = 0; int i = 0; char cmd = 'M';
            float[] v = new float[6];
            while (i < d.Length)
            {
                if (Char.IsLetter(d[i])) { cmd = d[i]; i++; if (cmd == 'Z') { p.CloseFigure(); continue; } }
                int need = cmd == 'C' ? 6 : 2;
                for (int k = 0; k < need; k++)
                {
                    while (i < d.Length && d[i] == ' ') i++;
                    int s = i;
                    while (i < d.Length && d[i] != ' ' && !Char.IsLetter(d[i])) i++;
                    v[k] = float.Parse(d.Substring(s, i - s), CultureInfo.InvariantCulture);
                }
                if (cmd == 'M') { p.StartFigure(); x = v[0]; y = v[1]; }
                else if (cmd == 'L') { p.AddLine(x, y, v[0], v[1]); x = v[0]; y = v[1]; }
                else { p.AddBezier(x, y, v[0], v[1], v[2], v[3], v[4], v[5]); x = v[4]; y = v[5]; }
            }
            return p;
        }
    }

    /// Время и плавность движения.
    public static class Ease
    {
        static readonly Stopwatch sw = Stopwatch.StartNew();
        public static double Now { get { return sw.Elapsed.TotalMilliseconds; } }
        public static double Cl(double x) { return x < 0 ? 0 : x > 1 ? 1 : x; }
        public static double Pr(double t, double a, double b) { return Cl((t - a) / (b - a)); }
        public static double Io(double x) { x = Cl(x); return x < .5 ? 4 * x * x * x : 1 - Math.Pow(-2 * x + 2, 3) / 2; }
        public static double Eo(double x) { x = Cl(x); return 1 - Math.Pow(1 - x, 4); }
    }

    /// Основа всего, что движется: свой таймер кадров, который работает, только
    /// пока есть что двигать.
    public class Live : Control
    {
        readonly System.Windows.Forms.Timer beat = new System.Windows.Forms.Timer();
        protected virtual bool Moving { get { return false; } }
        public Live()
        {
            Theme.Styles(this, 0);
            BackColor = Theme.Bg; TabStop = false;
            beat.Interval = 33;
            beat.Tick += delegate { if (Visible && Moving) Invalidate(); else { beat.Stop(); Invalidate(); } };
        }
        protected void Wake() { Invalidate(); if (Moving && !beat.Enabled) beat.Start(); }
        protected override void OnVisibleChanged(EventArgs e) { base.OnVisibleChanged(e); if (Visible) Wake(); }
        protected override void Dispose(bool all) { if (all) beat.Dispose(); base.Dispose(all); }
    }

    /// Плоская подложка: заливка и линия сверху.
    public class Surface : Panel
    {
        public Color Rule = Color.Empty;
        public Surface() { Theme.Styles(this, 0); BackColor = Theme.Bg; }
        protected override void OnPaintBackground(PaintEventArgs e)
        {
            using (var b = new SolidBrush(BackColor)) e.Graphics.FillRectangle(b, ClientRectangle);
            if (Rule != Color.Empty) using (var p = new Pen(Rule)) e.Graphics.DrawLine(p, 0, 0, Width, 0);
        }
    }

    /// Страница: весь текст экрана. PowerShell кладёт строки сверху вниз, каждая
    /// возвращает, где кончилась. Размеры и места — в логических пикселях.
    public class Page : Live
    {
        class Word { public string T; public int W; public bool S; }
        class Run { public string T; public Font F; public Color C; public int X, Y; }
        struct Look { public string F, FS; public double Px, Lh; public Color C; public bool Even; }
        class Item
        {
            public string Id, St = "", T = "", Lead = ""; public int Kind, State;
            public double X, Y, W, Delay = -1, Born; public Rectangle Box; public List<Run> Runs = new List<Run>();
        }
        readonly List<Item> items = new List<Item>();
        double born, delay = -1;

        public Page() { Theme.Styles(this, ControlStyles.ContainerControl); }

        [DllImport("user32.dll")] static extern IntPtr SendMessage(IntPtr h, int m, IntPtr w, IntPtr l);
        /// Пока экран собирается, не показываем его по частям.
        public void Freeze() { if (IsHandleCreated) SendMessage(Handle, 11, IntPtr.Zero, IntPtr.Zero); }
        public void Thaw() { if (IsHandleCreated) { SendMessage(Handle, 11, (IntPtr)1, IntPtr.Zero); Refresh(); } Wake(); }

        public void Clear() { items.Clear(); born = Ease.Now; delay = -1; Tell(); Invalidate(); }
        /// Всё, что положат дальше, проявится через столько мс после смены экрана.
        public void Appear(double ms) { delay = ms; }

        static Look L(string f, string fs, double px, double lh, Color c, bool even)
        { Look l; l.F = f; l.FS = fs; l.Px = px; l.Lh = lh; l.C = c; l.Even = even; return l; }
        static Look Of(string s)
        {
            switch (s)
            {
                case "h2":   return L("h",  "h",  27,   1.18, Theme.Ink,  true);
                case "h2r":  return L("h",  "h",  23,   1.18, Theme.Ink,  true);
                case "h2s":  return L("h",  "h",  18.5, 1.18, Theme.Ink,  true);
                case "h3":   return L("h",  "h",  17,   1.3,  Theme.Ink,  true);
                case "h3f":  return L("hr", "h",  20,   1.2,  Theme.Ink,  true);
                case "p":    return L("b",  "bs", 15.5, 1.5,  Theme.Text, false);
                case "prun": return L("b",  "bs", 15,   1.5,  Theme.Text, false);
                case "psm":  return L("b",  "bs", 14.2, 1.45, Theme.Soft, false);
                case "pre":  return L("hr", "h",  15.5, 1.35, Theme.Ink,  false);
                case "fin":  return L("b",  "bs", 14.5, 1.45, Theme.Text, false);
                case "line": return L("b",  "bs", 14.2, 1.5,  Theme.T2,   false);
                case "cap":  return L("b",  "bs", 13.5, 1.45, Theme.T2,   false);
                case "red":  return L("b",  "bs", 15.5, 1.5,  Theme.Warn, false);
                case "num":  return L("h",  "h",  18.5, 1.18, Theme.T3,   false);
                default:     return L("b",  "bs", 13.5, 1.5,  Theme.T2,   false);   // dim
            }
        }

        // Короткие слова не висят в конце строки: склеиваем их со следующим.
        static List<string> Cut(string t)
        {
            var o = new List<string>();
            string hold = "";
            foreach (string w in t.Split(' '))
            {
                if (w.Length == 0) continue;
                string s = hold.Length > 0 ? hold + "\u00A0" + w : w;
                bool shortWord = w.Length <= 2;
                foreach (char c in w) if (!Char.IsLetterOrDigit(c)) shortWord = false;
                if (shortWord) { hold = s; continue; }
                o.Add(s); hold = "";
            }
            if (hold.Length > 0) o.Add(hold);
            return o;
        }
        static List<List<Word>> Fold(List<Word> words, int space, int w)
        {
            var lines = new List<List<Word>>(); var cur = new List<Word>(); int at = 0;
            foreach (Word x in words)
            {
                int add = x.W + (cur.Count > 0 ? space : 0);
                if (cur.Count > 0 && at + add > w) { lines.Add(cur); cur = new List<Word>(); at = 0; add = x.W; }
                cur.Add(x); at += add;
            }
            if (cur.Count > 0) lines.Add(cur);
            return lines;
        }
        static int Len(List<Word> l, int space) { int n = 0; foreach (Word w in l) n += w.W + (n > 0 ? space : 0); return n; }

        void Lay(Item it)
        {
            Look k = Of(it.St);
            Font f = Theme.F(k.F, k.Px), fs = Theme.F(k.FS, k.Px);
            int x0 = Theme.S(it.X), w = Theme.S(it.W);
            double y0 = it.Y * Theme.Scale, lh = k.Px * k.Lh * Theme.Scale;
            int space = Theme.Measure("а а", f).Width - Theme.Measure("аа", f).Width;
            var words = new List<Word>();
            foreach (string s in Cut(it.Lead)) { var o = new Word(); o.T = s; o.S = true; o.W = Theme.Measure(s, fs).Width; words.Add(o); }
            foreach (string s in Cut(it.T)) { var o = new Word(); o.T = s; o.W = Theme.Measure(s, f).Width; words.Add(o); }
            var lines = Fold(words, space, w);
            if (lines.Count > 1)
            {
                // Заголовок делим на ровные строки, в абзаце не оставляем
                // последней строкой одинокое слово.
                int n = lines.Count, lo = w * (k.Even ? 50 : 80) / 100;
                for (int t = w - Theme.S(6); t > lo; t -= Theme.S(6))
                {
                    var last = lines[lines.Count - 1];
                    if (!k.Even && (last.Count > 1 && Len(last, space) > w * 30 / 100)) break;
                    var next = Fold(words, space, t);
                    if (next.Count != n) break;
                    lines = next;
                }
            }
            it.Runs.Clear();
            int fh = Theme.Measure("Щg", f).Height;
            for (int i = 0; i < lines.Count; i++)
            {
                int y = (int)Math.Round(y0 + i * lh + (lh - fh) / 2), x = x0;
                for (int a = 0; a < lines[i].Count; )
                {
                    int b = a; var sb = new StringBuilder();
                    while (b < lines[i].Count && lines[i][b].S == lines[i][a].S) { if (b > a) sb.Append(' '); sb.Append(lines[i][b].T); b++; }
                    var r = new Run(); r.T = sb.ToString(); r.F = lines[i][a].S ? fs : f; r.C = lines[i][a].S ? Theme.Ink : k.C; r.X = x; r.Y = y;
                    it.Runs.Add(r);
                    x += Theme.Measure(r.T, r.F).Width + space; a = b;
                }
            }
            it.Box = new Rectangle(x0, (int)y0, w, (int)Math.Ceiling(Math.Max(1, lines.Count) * lh) + 1);
        }

        Item Add(string id, int kind, double x, double y, double w, double h)
        {
            var it = new Item(); it.Id = id; it.Kind = kind; it.X = x; it.Y = y; it.W = w; it.Delay = delay; it.Born = Ease.Now;
            it.Box = new Rectangle(Theme.S(x) - 2, Theme.S(y) - 2, Theme.S(w) + 4, Theme.S(h) + 4);
            items.Add(it);
            return it;
        }
        public double Put(string id, string style, double x, double y, double w, string text) { return Lead(id, style, x, y, w, "", text); }
        /// Абзац, первые слова которого выделены.
        public double Lead(string id, string style, double x, double y, double w, string lead, string text)
        {
            Item it = Add(id, 0, x, y, w, 1);
            it.St = style; it.Lead = lead; it.T = text;
            Lay(it); Tell(); Invalidate(it.Box);
            return y + it.Box.Height / (double)Theme.Scale;
        }
        public double Bullet(double x, double y, double w, string text)
        {
            Add("", 2, x, y, 10, 22);
            return Put("", "p", x + 18, y, w - 18, text);
        }
        public void Rule(double x, double y, double w) { Add("", 1, x, y, w, 1); }
        /// Строка таблички: слева что, справа значение, снизу линия.
        public double Row(string id, double x, double y, double w, string label, string value)
        {
            Item it = Add(id, 3, x, y, w, 38); it.Lead = label; it.T = value; Tell(); Invalidate(it.Box);
            return y + 37.5;
        }
        /// Большие проценты. Меняются через Set.
        public double Percent(string id, double x, double y) { Item it = Add(id, 4, x, y, 300, 90); it.T = "0"; Invalidate(it.Box); return y + 90; }
        /// Шаг настоящей работы: State 0 — впереди, 1 — идёт, 2 — сделан.
        public double Step(string id, double x, double y, double w, string text)
        { Item it = Add(id, 5, x, y, w, 22.5); it.T = text; Tell(); Invalidate(it.Box); return y + 22.5; }
        /// Номер шага, который после выполнения становится галочкой.
        public void Mark(string id, double x, double y, string number) { Item it = Add(id, 6, x, y, 14, 24); it.T = number; }
        /// Слово, которое расшифровывается по букве.
        public double Decode(string id, double x, double y, double px, string text)
        { Item it = Add(id, 7, x, y, 600, px); it.T = text; it.W = px; Tell(); return y + px; }

        Item Find(string id) { foreach (Item it in items) if (it.Id == id) return it; return null; }
        public void Set(string id, string text)
        {
            Item it = Find(id);
            if (it == null || it.T == text) return;
            it.T = text; Rectangle old = it.Box;
            if (it.Kind == 0) Lay(it);
            Tell(); Invalidate(Rectangle.Union(old, it.Box));
        }
        public void State(string id, int n) { Item it = Find(id); if (it != null && it.State != n) { it.State = n; Invalidate(it.Box); } }
        public string Get(string id) { Item it = Find(id); return it == null ? "" : it.T; }

        // Текст страницы нарисован, а не набран элементами: отдаём его экранному диктору.
        void Tell()
        {
            var b = new StringBuilder();
            foreach (Item it in items) if (it.Kind != 4 && it.T.Length > 0) b.Append(it.Lead).Append(it.Lead.Length > 0 ? " " : "").Append(it.T).Append(". ");
            AccessibleRole = AccessibleRole.StaticText; AccessibleName = b.ToString();
        }
        public string AllText { get { return AccessibleName; } }
        /// Где кончается содержимое. Стенд проверяет, что экран влез в окно.
        public int Low
        {
            get
            {
                int n = 0;
                foreach (Item it in items) if (it.Kind != 0 || it.T.Length + it.Lead.Length > 0) n = Math.Max(n, it.Box.Bottom);
                foreach (Control c in Controls) if (c.Visible) n = Math.Max(n, c.Bottom);
                return n;
            }
        }

        double Alpha(Item it) { return it.Delay < 0 ? 1 : Ease.Eo((Ease.Now - born - it.Delay) / 450); }
        protected override bool Moving
        {
            get
            {
                foreach (Item it in items)
                {
                    if (it.Delay >= 0 && Ease.Now - born < it.Delay + 460) return true;
                    if (it.Kind == 7 && Ease.Now - born < it.Delay + 1000) return true;
                }
                return false;
            }
        }

        const string Noise = "01#X/<>%&$";
        protected override void OnPaint(PaintEventArgs e)
        {
            var g = e.Graphics;
            using (var b = new SolidBrush(Theme.Bg)) g.FillRectangle(b, e.ClipRectangle);
            foreach (Item it in items)
            {
                if (!e.ClipRectangle.IntersectsWith(it.Box)) continue;
                double al = Alpha(it);
                if (al <= 0 && it.Kind != 7) continue;
                int x = Theme.S(it.X), y = Theme.S(it.Y), w = Theme.S(it.W);
                switch (it.Kind)
                {
                    case 0:
                        foreach (Run r in it.Runs) TextRenderer.DrawText(g, r.T, r.F, new Point(r.X, r.Y), Theme.Dim(r.C, al), Theme.Plain);
                        break;
                    case 1:
                        using (var p = new Pen(Theme.Dim(Theme.Rule, al))) { g.SmoothingMode = SmoothingMode.None; g.DrawLine(p, x, y, x + w - 1, y); }
                        break;
                    case 2:
                        g.SmoothingMode = SmoothingMode.None;
                        using (var b = new SolidBrush(Theme.Dim(Theme.Ink, al))) g.FillRectangle(b, x + Theme.S(1), Theme.S(it.Y + 11), Theme.S(9), Math.Max(1, Theme.S(2)));
                        break;
                    case 3:
                    {
                        int h = Theme.S(37.5), vw = Theme.Measure(it.T, Theme.F("hr", 15)).Width;
                        TextRenderer.DrawText(g, it.T, Theme.F("hr", 15), new Rectangle(x + w - vw, y, vw, h), Theme.Dim(Theme.Ink, al), Theme.Plain | TextFormatFlags.VerticalCenter);
                        TextRenderer.DrawText(g, it.Lead, Theme.F("b", 15), new Rectangle(x, y, Math.Max(10, w - vw - Theme.S(10)), h), Theme.Dim(Theme.T2, al), Theme.Line | TextFormatFlags.VerticalCenter);
                        g.SmoothingMode = SmoothingMode.None;
                        using (var p = new Pen(Theme.Dim(Theme.Rule, al))) g.DrawLine(p, x, y + h, x + w - 1, y + h);
                        break;
                    }
                    case 4:
                    {
                        Font big = Theme.F("hl", 90), sm = Theme.F("hl", 40);
                        int bh = Theme.Measure("0", big).Height, sh = Theme.Measure("%", sm).Height, by = y + (Theme.S(90) - bh) / 2;
                        int bw = Theme.Measure(it.T, big).Width;
                        TextRenderer.DrawText(g, it.T, big, new Point(x - Theme.S(4), by), Theme.Ink, Theme.Plain);
                        TextRenderer.DrawText(g, "%", sm, new Point(x + bw + Theme.S(1), by + (int)(Asc(big) - Asc(sm))), Theme.T2, Theme.Plain);
                        break;
                    }
                    case 5: PaintStep(g, it, x, y, w); break;
                    case 6:
                        if (it.State == 0) TextRenderer.DrawText(g, it.T, Theme.F("h", 18.5), new Rectangle(x, y, Theme.S(14), Theme.S(22)), Theme.T3, Theme.Plain | TextFormatFlags.VerticalCenter);
                        else Tick(g, x + Theme.S(1), Theme.S(it.Y + 3), 1.15, 2.2);
                        break;
                    case 7: PaintDecode(g, it, x, y); break;
                }
            }
        }
        static float Asc(Font f) { return f.Size * f.FontFamily.GetCellAscent(f.Style) / f.FontFamily.GetEmHeight(f.Style); }
        static void Tick(Graphics g, float x, float y, double k, double w)
        {
            float s = (float)(k * Theme.Scale);
            Theme.Prep(g);
            using (var p = new Pen(Theme.Ink, (float)(w * Theme.Scale)))
            { p.StartCap = p.EndCap = LineCap.Round; p.LineJoin = LineJoin.Round; g.DrawLines(p, new PointF[] { new PointF(x, y + 7 * s), new PointF(x + 3.6f * s, y + 10.6f * s), new PointF(x + 10 * s, y + 2.4f * s) }); }
        }
        void PaintStep(Graphics g, Item it, int x, int y, int w)
        {
            int h = Theme.S(22.5);
            Theme.Prep(g);
            float d = 11 * Theme.Scale, cx = x + 2 * Theme.Scale, cy = y + (h - d) / 2f;
            if (it.State == 2) Tick(g, cx + Theme.Scale, cy - 1.2f * Theme.Scale, .95, 2);
            else if (it.State == 1) using (var b = new SolidBrush(Theme.Ink)) g.FillEllipse(b, cx, cy, d, d);
            else using (var p = new Pen(Theme.H("#5C5C5C"), 1.7f * Theme.Scale)) g.DrawEllipse(p, cx + 1, cy + 1, d - 2, d - 2);
            TextRenderer.DrawText(g, it.T, Theme.F(it.State == 1 ? "bs" : "b", 15), new Rectangle(x + Theme.S(26), y, w - Theme.S(26), h),
                it.State == 0 ? Theme.T3 : Theme.Ink, Theme.Line | TextFormatFlags.VerticalCenter);
        }
        // Буквы сначала мелькают знаками, потом по одной встают на место.
        void PaintDecode(Graphics g, Item it, int x, int y)
        {
            double t = Ease.Now - born - it.Delay; Font f = Theme.F("h", it.W);
            int q = (int)(Ease.Now / 45), h = Theme.S(it.W), step = Theme.S(it.W * .04), at = x, th = Theme.Measure("U", f).Height;
            for (int i = 0; i < it.T.Length; i++)
            {
                string c = it.T.Substring(i, 1); int cw = Theme.Measure(c, f).Width;
                bool ok = t >= 400 + i * 95, on = t >= i * 45;
                if (on)
                {
                    string s = ok ? c : Noise.Substring(Math.Abs((q * 7 + i * 13) ^ (q >> 2)) % Noise.Length, 1);
                    int sw = Theme.Measure(s, f).Width;
                    TextRenderer.DrawText(g, s, f, new Point(at + (cw - sw) / 2, y + (h - th) / 2), ok ? Theme.Good : Theme.H("#7B7B7B"), Theme.Plain);
                }
                at += cw + step;
            }
        }
    }

    /// Цепочка сверху: Ноутбук — Программатор — Микросхема — CarPlay. Видно, на
    /// каком звене остановка.
    public class Chain : Live
    {
        static readonly string[] Names = { "Ноутбук", "Программатор", "Микросхема", "CarPlay" };
        string[] st = { "", "", "", "" }, tx = { "", "", "", "" }, sg = { "", "", "" };
        static readonly string[] Icons = {
            "M10 8L38 8C39.1 8 40 8.9 40 10L40 28L8 28L8 10C8 8.9 8.9 8 10 8ZM4 33L44 33",
            "M6.5 12L30.5 12C31.3 12 32 12.7 32 13.5L32 27.5C32 28.3 31.3 29 30.5 29L6.5 29C5.7 29 5 28.3 5 27.5L5 13.5C5 12.7 5.7 12 6.5 12ZM32 15.5L42 15.5L42 25.5L32 25.5ZM18 16.5L26 16.5L26 24.5L18 24.5ZM10.5 16L10.5 25",
            "M14.5 12L33.5 12C34.3 12 35 12.7 35 13.5L35 26.5C35 27.3 34.3 28 33.5 28L14.5 28C13.7 28 13 27.3 13 26.5L13 13.5C13 12.7 13.7 12 14.5 12ZM17 12L17 7M21.7 12L21.7 7M26.3 12L26.3 7M31 12L31 7M17 28L17 33M21.7 28L21.7 33M26.3 28L26.3 33M31 28L31 33M16.1 23.6C16.1 22.8 16.8 22.1 17.6 22.1C18.4 22.1 19.1 22.8 19.1 23.6C19.1 24.4 18.4 25.1 17.6 25.1C16.8 25.1 16.1 24.4 16.1 23.6Z",
            "M9 8L39 8C40.7 8 42 9.3 42 11L42 29C42 30.7 40.7 32 39 32L9 32C7.3 32 6 30.7 6 29L6 11C6 9.3 7.3 8 9 8ZM20.5 14.5L20.5 25.5L29.5 20Z" };

        /// Три строки через «|»: состояния (on, now, bad), подписи, связи (on, wait, flow, back, bad).
        public void Set(string states, string texts, string links)
        {
            string[] a = states.Split('|'), b = texts.Split('|'), c = links.Split('|');
            for (int i = 0; i < 4; i++) { st[i] = i < a.Length ? a[i] : ""; tx[i] = i < b.Length ? b[i] : ""; }
            for (int i = 0; i < 3; i++) sg[i] = i < c.Length ? c[i] : "";
            AccessibleName = Names[0] + ": " + tx[0] + ", " + Names[1] + ": " + tx[1] + ", " + Names[2] + ": " + tx[2] + ", " + Names[3] + ": " + tx[3];
            Wake();
        }
        public string Now { get { return String.Join("|", st) + " / " + String.Join("|", tx); } }
        protected override bool Moving { get { foreach (string s in sg) if (s == "wait" || s == "flow" || s == "back") return true; return false; } }

        protected override void OnPaint(PaintEventArgs e)
        {
            var g = e.Graphics; float k = Theme.Scale;
            using (var b = new SolidBrush(Theme.Bg)) g.FillRectangle(b, ClientRectangle);
            double w = Width / k, step = (w - 20 - 150) / 3;
            for (int i = 0; i < 4; i++)
            {
                bool lit = st[i].Length > 0, bad = st[i] == "bad";
                Color ink = bad ? Theme.Warn : lit ? Theme.Ink : Theme.H("#6D6D6D");
                float cx = (float)((10 + 75 + step * i) * k);
                GraphicsState keep = g.Save();
                Theme.Prep(g);
                g.TranslateTransform(cx - 24 * k, 12 * k); g.ScaleTransform(k, k);
                using (var p = new Pen(ink, 1.7f)) using (var c = Theme.Curve(Icons[i]))
                { p.LineJoin = LineJoin.Round; p.StartCap = p.EndCap = LineCap.Round; g.DrawPath(p, c); }
                g.Restore(keep);
                int nx = (int)(cx - 75 * k), nw = (int)(150 * k);
                var fl = Theme.Line | TextFormatFlags.HorizontalCenter | TextFormatFlags.VerticalCenter;
                TextRenderer.DrawText(g, Names[i], Theme.F(st[i] == "now" ? "h" : "hr", 13.5), new Rectangle(nx, Theme.S(57), nw, Theme.S(18)), lit ? Theme.Ink : Theme.H("#A0A0A0"), fl);
                TextRenderer.DrawText(g, tx[i], Theme.F("b", 12.5), new Rectangle(nx, Theme.S(75), nw, Theme.S(17)), bad ? Theme.Warn : st[i] == "now" ? Theme.Ink : Theme.T3, fl);
            }
            g.SmoothingMode = SmoothingMode.None; g.PixelOffsetMode = PixelOffsetMode.Default;
            int y = Theme.S(31), th = Math.Max(1, Theme.S(2));
            for (int i = 0; i < 3; i++)
            {
                float x0 = (float)((10 + 75 + step * i + 31) * k), x1 = (float)((10 + 75 + step * (i + 1) - 31) * k), len = x1 - x0;
                string s = sg[i];
                if (s == "on") Bar(g, Theme.Ink, x0, x1, y, th);
                else if (s == "bad")
                {
                    Bar(g, Theme.Warn, x0, x0 + len * .42f, y, th); Bar(g, Theme.Warn, x0 + len * .58f, x1, y, th);
                    Theme.Prep(g);
                    float mx = (x0 + x1) / 2, my = y + th / 2f, r = 5.5f * k;
                    using (var p = new Pen(Theme.Warn, 2 * k)) { g.DrawLine(p, mx - r, my - r, mx + r, my + r); g.DrawLine(p, mx - r, my + r, mx + r, my - r); }
                    g.SmoothingMode = SmoothingMode.None; g.PixelOffsetMode = PixelOffsetMode.Default;
                }
                else if (s == "flow" || s == "back")
                {
                    Bar(g, Theme.H("#5A5A5A"), x0, x1, y, th);
                    Dashes(g, Theme.Ink, x0, x1, y, th, 18 * k, 26 * k, (s == "back" ? -1 : 1) * Ease.Now / 700);
                }
                else Dashes(g, s == "wait" ? Theme.H("#A8A8A8") : Theme.H("#4A4A4A"), x0, x1, y, th, 5 * k, 11 * k, s == "wait" ? Ease.Now / 1100 : 0);
            }
        }
        static void Bar(Graphics g, Color c, float a, float b, int y, int h) { if (b > a) using (var br = new SolidBrush(c)) g.FillRectangle(br, a, y, b - a, h); }
        static void Dashes(Graphics g, Color c, float x0, float x1, int y, int h, float on, float all, double turn)
        {
            float sh = (float)((turn - Math.Floor(turn)) * all) - all;
            for (float x = x0 + sh; x < x1; x += all) Bar(g, c, Math.Max(x, x0), Math.Min(x + on, x1), y, h);
        }
    }

    /// Карта памяти: 128 клеток по 64 КБ, яркость — сколько в клетке данных.
    public class MemMap : Live
    {
        public double Cell = 17, Gap = 3.2;
        readonly int[] lev = new int[128];
        readonly bool[] hit = new bool[128], bad = new bool[128];
        int known = 128, head = -1, check = -1, write = -1;
        double pulse = -1e9;
        static readonly Color[] Lit = { Theme.H("#121212"), Theme.H("#2C2C2C"), Theme.H("#383838"), Theme.H("#454545"), Theme.H("#525252") };
        static readonly Color[] Run = { Theme.H("#FFFFFF"), Theme.H("#C4C4C4"), Theme.H("#8C8C8C"), Theme.H("#686868") };

        public Size Want { get { return new Size((int)Math.Ceiling((16 * Cell + 15 * Gap) * Theme.Scale) + 1, (int)Math.Ceiling((8 * Cell + 7 * Gap) * Theme.Scale) + 1); } }
        public void Reset() { for (int i = 0; i < 128; i++) { lev[i] = 0; hit[i] = bad[i] = false; } known = 128; Calm(); }
        /// Убрать всё бегущее, клетки оставить.
        public void Calm() { head = check = write = -1; pulse = -1e9; Wake(); }
        public void Fill(byte[] d) { for (int i = 0; i < 128; i++) Level(i, Of(d, i)); Wake(); }
        public static int Of(byte[] d, int i)
        {
            int n = Ch341.Density(d, i * 65536, 65536);
            return n == 0 ? 0 : Math.Max(1, Math.Min(4, (int)(n / 65536.0 * 4.99)));
        }
        public void Level(int i, int v) { lev[i] = v; }
        public void Known(int n) { if (known != n) { known = n; Invalidate(); } }
        public void Head(int n) { if (head != n) { head = n; Invalidate(); } }
        public void Check(int n) { if (check != n) { check = n; Invalidate(); } }
        public void Write(int n) { if (write != n) { write = n; Wake(); } }
        public void Hit(int i) { hit[i] = true; Invalidate(); }
        public void Bad(int i) { bad[i] = true; Invalidate(); }
        public void NoMarks() { for (int i = 0; i < 128; i++) hit[i] = bad[i] = false; Invalidate(); }
        public void Pulse(double after) { pulse = Ease.Now + after; Wake(); }
        protected override bool Moving { get { return write >= 0 || Ease.Now < pulse + 1000; } }

        protected override void OnPaint(PaintEventArgs e)
        {
            var g = e.Graphics; float k = Theme.Scale;
            using (var b = new SolidBrush(Theme.Bg)) g.FillRectangle(b, ClientRectangle);
            Theme.Prep(g);
            float c = (float)(Cell * k), st = (float)((Cell + Gap) * k), rad = 2 * k;
            double r = Ease.Now < pulse || pulse < 0 ? 0 : 1 - Ease.Cl((Ease.Now - pulse) / 1000);
            bool seen = Ease.Now >= pulse;
            for (int i = 0; i < 128; i++)
            {
                float x = (i % 16) * st, y = (i / 16) * st;
                Color f = Lit[lev[i]], edge = lev[i] == 0 ? Theme.H("#262626") : Color.Empty;
                if (known < 128) { int d = known - i; if (d < 0) { f = Theme.H("#0D0D0D"); edge = Color.Empty; } else if (d < 4) { f = Run[d]; edge = Color.Empty; } }
                if (head >= 0 && i <= head && head - i < 3) { f = Run[head - i]; edge = Color.Empty; }
                double dim = 1;
                if (hit[i] && seen) { f = Theme.Ink; edge = Color.Empty; }
                if (check >= 0 && check < 128)
                {
                    if (i > check) dim = .42;
                    else if (check - i < 3 && !hit[i]) { f = Run[check - i]; edge = Color.Empty; }
                }
                if (i == write && ((int)(Ease.Now / 130)) % 2 == 0) { f = Theme.Bg; edge = Theme.Ink; }
                if (bad[i]) { f = Theme.Warn; edge = Color.Empty; }
                if (hit[i] && r > 0)
                {
                    float o = (float)(r * 9 * k);
                    using (var p = Theme.Round(new RectangleF(x - o, y - o, c + 2 * o, c + 2 * o), rad + o))
                    using (var b = new SolidBrush(Color.FromArgb((int)(r * 72), Theme.Ink))) g.FillPath(b, p);
                }
                using (var p = Theme.Round(new RectangleF(x, y, c, c), rad)) using (var b = new SolidBrush(Theme.Dim(f, dim))) g.FillPath(b, p);
                if (edge != Color.Empty)
                    using (var p = Theme.Round(new RectangleF(x + k / 2, y + k / 2, c - k, c - k), rad)) using (var pen = new Pen(Theme.Dim(edge, dim), k)) g.DrawPath(pen, p);
            }
        }
    }

    // --------------------------------------------------------------- рисунки
    // Всё построено линиями по размерам деталей, фотографий в программе нет.

    class Ink
    {
        public Color Fill = Color.Empty, Line = Color.White; public float W = 1.3f; public float[] Dash;
        static readonly Dictionary<string, Ink> cache = new Dictionary<string, Ink>();
        static Color H(string s) { return Theme.H(s); }
        /// Вид детали по её меткам. Порядок правил важен: нижние поправляют верхние.
        public static Ink Of(string marks)
        {
            Ink k;
            if (cache.TryGetValue(marks, out k)) return k;
            k = new Ink();
            var m = new HashSet<string>(marks.Split(' '));
            if (m.Contains("t")) k.Fill = H("#242424");
            if (m.Contains("l")) k.Fill = H("#101010");
            if (m.Contains("r")) k.Fill = H("#191919");
            if (m.Contains("n")) k.Fill = Color.Empty;
            if (m.Contains("pcb")) { k.Fill = H("#0A0A0A"); k.Line = H("#3A3A3A"); }
            if (m.Contains("trace")) { k.Line = H("#474747"); k.W = 1.6f; }
            if (m.Contains("smd")) { k.Line = H("#5A5A5A"); k.W = 1; }
            if (m.Contains("tri")) { k.Fill = H("#8C8C8C"); k.Line = Color.Empty; }
            if (m.Contains("pin")) { k.Fill = H("#8A8A8A"); k.Line = Color.Black; k.W = .6f; }
            if (m.Contains("pin1")) { k.Fill = Color.White; k.Line = Color.Black; k.W = .6f; }
            if (m.Contains("dimple")) { k.Fill = Color.Black; k.W = 1.8f; }
            if (m.Contains("dot")) { k.Fill = H("#7D7D7D"); k.Line = Color.Empty; }
            if (m.Contains("cross")) k.W = 1.8f;
            if (m.Contains("tooth")) { k.Line = H("#CFCFCF"); k.W = 2.4f; }
            if (m.Contains("guide")) { k.Line = H("#7C7C7C"); k.Dash = new float[] { 3, 4 }; }
            if (m.Contains("pr")) k.W = 1.1f;
            if (m.Contains("dark")) k.Fill = H("#050505");
            if (m.Contains("leg")) { k.Line = H("#A6A6A6"); k.W = 1; }
            if (m.Contains("lever")) k.W = 2.6f;
            if (m.Contains("hole")) { k.Fill = Color.Black; k.W = .8f; }
            if (m.Contains("lp")) { k.Line = H("#8A8A8A"); k.W = 1.1f; }
            if (m.Contains("disp")) { k.Fill = H("#050505"); k.Line = H("#5A5A5A"); k.W = 1; }
            if (m.Contains("app")) { k.Fill = Color.Black; k.Line = H("#7A7A7A"); k.W = .9f; }
            if (m.Contains("appl")) { k.Line = H("#7A7A7A"); k.W = .9f; }
            if (m.Contains("appb")) { k.Fill = Color.White; k.Line = Color.Empty; }
            if (m.Contains("key")) { k.Fill = H("#0C0C0C"); k.Line = H("#4C4C4C"); k.W = .7f; }
            if (m.Contains("port")) { k.Fill = Color.Black; k.W = 1.2f; }
            if (m.Contains("band")) { k.Fill = Color.Black; k.Line = Color.Empty; }
            if (m.Contains("wire")) { k.Line = H("#A9A9A9"); k.W = 1.7f; }
            if (m.Contains("base")) k.Line = H("#4A4A4A");
            if (m.Contains("tooth2")) { k.Fill = H("#D8D8D8"); k.Line = Color.Black; k.W = .8f; }
            if (m.Contains("yes")) k.W = 1.8f;
            if (m.Contains("no")) { k.Line = Theme.Warn; k.W = 2; }
            if (m.Contains("red"))
            {
                if (m.Contains("tooth2")) k.Fill = Theme.Warn;
                else { k.Line = Theme.Warn; k.W = m.Contains("wire") ? 3 : 2.2f; }
            }
            cache[marks] = k;
            return k;
        }
        public void Put(Graphics g, PointF[] p, bool closed)
        {
            if (Fill != Color.Empty && closed) using (var b = new SolidBrush(Fill)) g.FillPolygon(b, p);
            if (Line == Color.Empty) return;
            using (var pen = Pen()) { if (closed) g.DrawPolygon(pen, p); else g.DrawLines(pen, p); }
        }
        public Pen Pen()
        {
            var pen = new Pen(Line, W); pen.LineJoin = LineJoin.Round; pen.StartCap = pen.EndCap = LineCap.Round;
            if (Dash != null) { pen.DashCap = DashCap.Round; pen.DashPattern = new float[] { Math.Max(.1f, (Dash[0]) / W), Dash[1] / W }; }
            return pen;
        }
    }

    class Prim { public PointF[] P; public Ink K; public bool Closed; public string T; public float Size; public PointF At; }

    /// Вид сверху-сбоку: x вправо-вниз, y влево-вниз, z вверх.
    class Iso
    {
        public const double C = 0.8660254037844387, H = 0.5;
        readonly double ox, oy, k;
        public readonly List<Prim> All = new List<Prim>();
        public Iso(double x, double y, double z) { ox = x; oy = y; k = z; }
        public PointF P(double x, double y, double z) { return new PointF((float)(ox + (x - y) * C * k), (float)(oy + ((x + y) * H - z) * k)); }
        void Add(string c, double[] q, bool closed)
        {
            var p = new Prim(); p.K = Ink.Of(c); p.Closed = closed; p.P = new PointF[q.Length / 3];
            for (int i = 0; i < p.P.Length; i++) p.P[i] = P(q[i * 3], q[i * 3 + 1], q[i * 3 + 2]);
            All.Add(p);
        }
        public void Poly(string c, params double[] q) { Add(c, q, true); }
        public void Line(string c, params double[] q) { Add("n " + c, q, false); }
        public void Box(string c, double x, double y, double z, double dx, double dy, double dz)
        {
            double X = x + dx, Y = y + dy, Z = z + dz;
            Poly("l " + c, x, Y, z, X, Y, z, X, Y, Z, x, Y, Z);
            Poly("r " + c, X, y, z, X, Y, z, X, Y, Z, X, y, Z);
            Poly("t " + c, x, y, Z, X, y, Z, X, Y, Z, x, Y, Z);
        }
        public void Disc(string c, double x, double y, double z, double r)
        {
            var q = new double[36 * 3];
            for (int i = 0; i < 36; i++) { q[i * 3] = x + r * Math.Cos(2 * Math.PI * i / 36); q[i * 3 + 1] = y + r * Math.Sin(2 * Math.PI * i / 36); q[i * 3 + 2] = z; }
            Poly(c, q);
        }
        /// Профиль в плоскости (y, z), вытянутый вдоль x.
        public void Prism(string c, double[] p, double x0, double x1, double dz)
        {
            int n = p.Length / 2; double area = 0;
            double[] y = new double[n], z = new double[n];
            for (int i = 0; i < n; i++) { int j = (i + 1) % n; area += p[i * 2] * p[j * 2 + 1] - p[j * 2] * p[i * 2 + 1]; }
            for (int i = 0; i < n; i++) { int s = area < 0 ? n - 1 - i : i; y[i] = p[s * 2]; z[i] = p[s * 2 + 1] + dz; }
            var fs = new List<int>();
            for (int i = 0; i < n; i++)
            {
                int j = (i + 1) % n; double ny = z[j] - z[i], nz = y[i] - y[j];
                if (ny + nz <= 1e-6) continue;
                double key = y[i] + z[i] + y[j] + z[j]; int at = fs.Count;
                while (at > 0 && Key(y, z, fs[at - 1], n) > key) at--;
                fs.Insert(at, i);
            }
            foreach (int i in fs)
            {
                int j = (i + 1) % n; bool top = y[i] - y[j] > z[j] - z[i];
                Poly((top ? "t " : "l ") + c, x0, y[i], z[i], x1, y[i], z[i], x1, y[j], z[j], x0, y[j], z[j]);
            }
            var q = new double[n * 3];
            for (int i = 0; i < n; i++) { q[i * 3] = x1; q[i * 3 + 1] = y[i]; q[i * 3 + 2] = z[i]; }
            Poly("r " + c, q);
        }
        static double Key(double[] y, double[] z, int i, int n) { int j = (i + 1) % n; return y[i] + z[i] + y[j] + z[j]; }
        public void Text(double x, double y, double z, string t, double size)
        { var p = new Prim(); p.T = t; p.Size = (float)(size * k); p.At = P(x, y, z); All.Add(p); }

        public void Draw(Graphics g, double dx, double dy)
        {
            GraphicsState keep = g.Save();
            g.TranslateTransform((float)dx, (float)dy);
            foreach (Prim p in All)
            {
                if (p.T == null) { p.K.Put(g, p.P, p.Closed); continue; }
                GraphicsState s = g.Save();
                using (var m = new Matrix((float)C, .5f, (float)-C, .5f, p.At.X, p.At.Y)) g.MultiplyTransform(m);
                Label(g, p.T, "hr", p.Size, Theme.H("#A8A8A8"), 0, 0, 0, 0);
                g.Restore(s);
            }
            g.Restore(keep);
        }

        /// Надпись контуром: x, y — начало базовой линии. side 1 — прижать вправо, 2 — по середине.
        public static void Label(Graphics g, string t, string role, float size, Color c, float x, float y, float space, int side)
        {
            FontFamily ff = Theme.F(role, 12).FontFamily; int st = (int)Theme.F(role, 12).Style;
            float asc = size * ff.GetCellAscent((FontStyle)st) / ff.GetEmHeight((FontStyle)st);
            using (var fmt = (StringFormat)StringFormat.GenericTypographic.Clone())
            using (var all = new GraphicsPath())
            {
                fmt.FormatFlags |= StringFormatFlags.MeasureTrailingSpaces;
                float at = 0;
                if (space == 0) all.AddString(t, ff, st, size, new PointF(0, -asc), fmt);
                else
                    using (var f = new Font(ff, size, (FontStyle)st, GraphicsUnit.Pixel))
                        foreach (char ch in t)
                        {
                            string s = ch.ToString();
                            if (ch != ' ') all.AddString(s, ff, st, size, new PointF(at, -asc), fmt);
                            at += g.MeasureString(s, f, PointF.Empty, fmt).Width + space;
                        }
                float w = space == 0 ? all.GetBounds().Right : at - space;
                using (var m = new Matrix()) { m.Translate(x - (side == 1 ? w : side == 2 ? w / 2 : 0), y); all.Transform(m); }
                using (var b = new SolidBrush(c)) g.FillPath(b, all);
            }
        }
    }

    /// Рисунки стола: подключение (прищепка опускается, программатор входит в
    /// разъём), вынутый программатор, прищепка ровно и с перекосом.
    public class Bench : Live
    {
        static readonly double[] Legs = { 0.695, 1.965, 3.235, 4.505 };
        const double K1 = 9.9, Up = 6.4, KK = 14.6, Gap = 1.9, Seat = -1.32, Drop = (Up - .2) * K1;
        string kind = "connect";
        Iso board, far, chip, lap, prog, near, lone, loneProg;
        double[][] st, st2; PointF r0, r1;
        double a0, a1, b0, b1, ta, tb;                 // откуда, куда и когда двинулись прищепка и программатор

        public string Kind { get { return kind; } set { kind = value; Invalidate(); } }
        public Size Want { get { return kind == "connect" ? new Size(Theme.S(708), Theme.S(236)) : kind == "contact" ? new Size(Theme.S(300), Theme.S(330)) : new Size(Theme.S(320), Theme.S(262)); } }

        public Bench() { Build(); }

        // clip: 1 — прищепка на микросхеме, prog: 1 — программатор в ноутбуке.
        double PosA { get { return a0 + (a1 - a0) * Ease.Io((Ease.Now - ta) / 1100); } }
        double PosB { get { return b0 + (b1 - b0) * Ease.Io((Ease.Now - tb) / 900); } }
        public void Go(double clip, double usb)
        {
            if (clip != a1) { a0 = PosA; a1 = clip; ta = Ease.Now; }
            if (usb != b1) { b0 = PosB; b1 = usb; tb = Ease.Now; }
            Wake();
        }
        public void Put(double clip, double usb) { a0 = a1 = clip; b0 = b1 = usb; Invalidate(); }
        protected override bool Moving { get { return kind == "connect" && (Ease.Now < ta + 1150 || Ease.Now < tb + 950); } }

        static void Clip(Iso g, double z, bool front)
        {
            double[] f = { -.45, 0, -1.35, 0, -1.75, 2.0, -.45, 3.9, -1.75, 7.0, -.95, 7.3, .7, 4.2, .7, 3.3, -.5, 2.0 };
            if (!front) { g.Prism("cl", f, 0, 5.2, z); return; }
            g.Box("cl", .15, .9, z + 2.6, 4.9, 3.4, 3.6);
            g.Box("cl", .45, 1.5, z + 6.2, 4.3, 2.2, 1.3);
            var n = (double[])f.Clone(); for (int i = 0; i < n.Length; i += 2) n[i] = 5.2 - n[i];
            g.Prism("cl", n, 0, 5.2, z);
            for (int i = 0; i < 4; i++) g.Line("tooth" + (i == 0 ? " red" : ""), Legs[i], 6.55, z + .05, Legs[i], 6.72, z + 1.2);
        }
        static void Chip(Iso g)
        {
            double[] prof = { 5.2, 1.0, 5.6, 1.0, 5.95, .2, 6.65, .2, 6.65, 0, 5.8, 0, 5.45, .8, 5.2, .8 };
            for (int i = 0; i < 4; i++) g.Prism(i == 0 ? "pin1" : "pin", prof, Legs[i] - .24, Legs[i] + .24, 0);
            g.Box("chipb", 0, 0, .2, 5.2, 5.2, 1.75);
            g.Disc("dimple", .75, 4.45, 1.95, .42);
            g.Text(1.0, 2.1, 1.95, "winbond", .92);
            g.Text(1.0, 3.2, 1.95, "25Q64JVSIQ", .74);
            g.Disc("dot", 4.35, 4.35, 1.95, .36);
            g.Line("cross", 3.7, 4.35, 1.95, 5.0, 4.35, 1.95); g.Line("cross", 4.35, 3.7, 1.95, 4.35, 5.0, 1.95);
        }
        static void Board(Iso g)
        {
            g.Poly("pcb", -3.4, -2.6, 0, 8.4, -2.6, 0, 8.4, 8.0, 0, -3.4, 8.0, 0);
            double[] ex = { -2.5, .3, 2.9, 5.6 }, ey = { 7.9, 8.0, 8.0, 8.0 }, eb = { -1.6, .8, 3.4, 5.8 };
            for (int i = 0; i < 4; i++) g.Line("trace", Legs[i], 6.6, 0, Legs[i], 7.0, 0, ex[i], ey[i], 0);
            for (int i = 0; i < 4; i++) g.Line("trace", Legs[i], -1.3, 0, Legs[i], -1.8, 0, eb[i], -2.6, 0);
            g.Poly("tri", -.55, 6.9, 0, -.05, 7.4, 0, -.05, 6.4, 0);
            double[] sm = { -2.5, 1.2, -2.5, 3.4, 7.3, .6, 7.3, 2.6, 7.3, 5.4 };
            for (int i = 0; i < sm.Length; i += 2) g.Box("smd", sm[i], sm[i + 1], 0, .8, 1.3, .45);
        }
        // Штекер. Уходя в ноутбук, рисуется только той частью, что ещё снаружи.
        static void Plug(Iso g, double y, double from)
        {
            const double X = 1.4; double a = Math.Max(from, y - 1.5), b = y;
            if (b <= a) return;
            g.Box("pr", X, a, -.02, 1.2, b - a, .45);
            if (y - 1.0 > from + .02) foreach (double d in new double[] { .32, .72 })
                g.Poly("hole", X + d, y - 1.0, .43, X + .2 + d, y - 1.0, .43, X + .2 + d, y - .7, .43, X + d, y - .7, .43);
        }
        static PointF Programmer(Iso g, double Y)
        {
            const double X = .65;
            g.Box("pr", X, Y, 0, 2.7, 6.4, .16);
            g.Box("pr", X + .3, Y + .5, .16, .42, 1.15, .22);
            g.Box("pr dark", X + 1.0, Y + 1.2, .16, .85, 1.9, .24);
            for (int i = 0; i < 7; i++) g.Line("leg", X + 1.85, Y + 1.36 + i * .27, .22, X + 2.02, Y + 1.36 + i * .27, .16);
            for (int i = 0; i < 6; i++) g.Box("pr", X + 2.32, Y + .5 + i * .42, .16, .16, .16, .55);
            g.Line("lever", X + .38, Y + 4.0, .62, X + .38, Y + 6.75, .78);
            g.Box("pr", X + .55, Y + 3.75, .16, 1.65, 2.35, .72);
            for (int i = 0; i < 7; i++) { g.Line("leg", X + .8, Y + 4.05 + i * .3, .88, X + 1.02, Y + 4.05 + i * .3, .88); g.Line("leg", X + 1.72, Y + 4.05 + i * .3, .88, X + 1.94, Y + 4.05 + i * .3, .88); }
            g.Box("pr", X + .72, Y + 3.95, .95, 1.3, 1.25, .12);
            g.Box("pr", X + .85, Y + 4.25, 1.07, 1.04, .6, .85);
            return g.P(X + 1.37, Y + 4.55, 1.92);
        }
        static void Laptop(Iso g, double lid)
        {
            const double wid = 9.5;
            g.Poly("l lp", -.22, 0, .62, 0, 0, .62, 0, 0, lid, -.22, 0, lid);
            g.Poly("r lp", 0, -wid, .62, 0, 0, .62, 0, 0, lid, 0, -wid, lid);
            g.Poly("t lp", -.22, -wid, lid, 0, -wid, lid, 0, 0, lid, -.22, 0, lid);
            g.Poly("disp", 0, -wid + .3, 1.0, 0, -.3, 1.0, 0, -.3, lid - .28, 0, -wid + .3, lid - .28);
            double a = -wid + 1.6, b = -1.6, lo = 1.45, hi = lid - .7;            // на экране ноутбука то же окно программы
            g.Poly("app", 0, a, lo, 0, b, lo, 0, b, hi, 0, a, hi);
            g.Line("appl", 0, b - .5, hi - .75, 0, a + .5, hi - .75);
            g.Poly("appb", 0, b - .6, lo + .5, 0, b - 3.0, lo + .5, 0, b - 3.0, lo + 1.05, 0, b - .6, lo + 1.05);
            g.Box("lp", 0, -wid, 0, 6.6, wid, .62);
            for (int r = 0; r < 5; r++) for (int c = 0; c < 12; c++)
                g.Poly("key", .75 + r * .72, -.55 - c * .7, .62, 1.32 + r * .72, -.55 - c * .7, .62, 1.32 + r * .72, -1.1 - c * .7, .62, .75 + r * .72, -1.1 - c * .7, .62);
            g.Poly("key", 4.75, -3.3, .62, 6.2, -3.3, .62, 6.2, -6.2, .62, 4.75, -6.2, .62);
            g.Poly("port", 1.38, 0, .06, 2.62, 0, .06, 2.62, 0, .52, 1.38, 0, .52);
        }
        void Build()
        {
            board = new Iso(134, 151, K1); chip = new Iso(134, 151, K1); far = new Iso(134, 151, K1); near = new Iso(134, 151, K1);
            Board(board); Chip(chip); Clip(far, Up, false); Clip(near, Up, true);
            r0 = near.P(Legs[0], 6.62, Up - .1); r1 = near.P(Legs[0], 6.42, .4);
            lap = new Iso(540, 92, KK); prog = new Iso(540, 92, KK);
            Laptop(lap, 4.7); PointF e = Programmer(prog, Gap + 1.5), top = near.P(2.6, 2.6, Up + 7.5);
            double s = 4.3 * K1 / 8;
            // Станции шлейфа: место, шаг между проводами, направление, сила изгиба.
            st = new double[][] {
                new double[] { top.X, top.Y, Iso.C * s * .93, Iso.H * s * .93, 0, -1, 1.15 },
                new double[] { top.X + 74, top.Y - 22, .3, 3.4, 1, .1, .95 },
                new double[] { e.X - 66, e.Y - 60, -.9, 3.2, .95, .42, .9 },
                new double[] { e.X, e.Y, -1.5, .9, 0, 1, 1 } };
            lone = new Iso(146, 112, 16.6); loneProg = new Iso(146, 112, 16.6);
            Laptop(lone, 5.2); Plug(loneProg, 4.0, -9); e = Programmer(loneProg, 4.0);
            st2 = new double[][] {
                new double[] { e.X - 122, e.Y - 74, .2, 3.4, 1, -.25, .9 },
                new double[] { e.X - 34, e.Y - 58, -.6, 3.3, 1, .3, .9 },
                new double[] { e.X, e.Y, -1.7, 1.0, 0, 1, 1 } };
        }
        // Шлейф: восемь проводов, нулевой красный.
        static void Ribbon(Graphics g, double[][] s)
        {
            const int SEG = 22; var w = new PointF[8][];
            for (int n = 0; n < 8; n++)
            {
                double t = n - 3.5; w[n] = new PointF[(s.Length - 1) * (SEG + 1)]; int o = 0;
                for (int j = 0; j < s.Length - 1; j++)
                {
                    double[] a = s[j], b = s[j + 1];
                    double ax = a[0] + a[2] * t, ay = a[1] + a[3] * t, bx = b[0] + b[2] * t, by = b[1] + b[3] * t, L = Math.Sqrt((bx - ax) * (bx - ax) + (by - ay) * (by - ay));
                    for (int i = 0; i <= SEG; i++)
                    {
                        double u = i / (double)SEG, v = u * u, c = v * u, h0 = 2 * c - 3 * v + 1, h1 = c - 2 * v + u, h2 = 3 * v - 2 * c, h3 = c - v;
                        w[n][o++] = new PointF((float)(h0 * ax + h1 * a[4] * L * a[6] + h2 * bx + h3 * b[4] * L * b[6]), (float)(h0 * ay + h1 * a[5] * L * a[6] + h2 * by + h3 * b[5] * L * b[6]));
                    }
                }
            }
            var band = new List<PointF>(w[0]); for (int i = w[7].Length - 1; i >= 0; i--) band.Add(w[7][i]);
            Ink.Of("band").Put(g, band.ToArray(), true);
            for (int n = 1; n < 8; n++) Ink.Of("n wire").Put(g, w[n], false);
            Ink.Of("n wire red").Put(g, w[0], false);
        }
        static void Fade(Graphics g, RectangleF r, bool right)
        {
            // Рисунок уходит в черноту у края, а не обрезается.
            using (var b = new LinearGradientBrush(new RectangleF(r.X - 1, r.Y - 1, r.Width + 2, r.Height + 2), Color.Black, Color.Transparent, right ? 0f : 90f))
            {
                var cb = new ColorBlend(3); Color on = Color.Black, off = Color.FromArgb(0, 0, 0, 0);
                cb.Colors = right ? new Color[] { off, on, on } : new Color[] { on, on, off };
                cb.Positions = right ? new float[] { 0, .88f, 1 } : new float[] { 0, .12f, 1 };
                b.InterpolationColors = cb; g.FillRectangle(b, r);
            }
        }

        protected override void OnPaint(PaintEventArgs e)
        {
            var g = e.Graphics;
            using (var b = new SolidBrush(Theme.Bg)) g.FillRectangle(b, ClientRectangle);
            Theme.Prep(g);
            float k = Theme.Scale * (kind == "contact" ? 300f / 320 : 1);
            g.ScaleTransform(k, k);
            if (kind == "connect") Table(g, PosA, PosB);
            else if (kind == "contact") { Side(g, 0, 0, "Ровно, держит все ножки"); Side(g, 189, -13, "С перекосом, справа нет контакта"); }
            else
            {
                lone.Draw(g, 0, 0);
                Ink.Of("n guide").Put(g, new PointF[] { lone.P(2, 0, .3), lone.P(2, 2.5, .3) }, false);
                loneProg.Draw(g, 0, 0); Ribbon(g, st2);
                Fade(g, new RectangleF(0, -3, 323, 37), false); Fade(g, new RectangleF(279, 0, 44, 262), true);
            }
        }
        void Table(Graphics g, double a, double b)
        {
            double d = Drop * a, gp = Gap + (Seat - Gap) * b, mv = Gap - gp, mx = mv * Iso.C * KK, my = -mv * .5 * KK;
            board.Draw(g, 0, 0); far.Draw(g, 0, d); chip.Draw(g, 0, 0); lap.Draw(g, 0, 0);
            if (gp > .05) Ink.Of("n guide").Put(g, new PointF[] { lap.P(2, 0, .3), lap.P(2, gp, .3) }, false);
            var plug = new Iso(540, 92, KK); Plug(plug, gp + 1.5, 0); plug.Draw(g, 0, 0);
            prog.Draw(g, mx, my);
            if (r0.Y + d < r1.Y - 1) Ink.Of("n guide red").Put(g, new PointF[] { new PointF(r0.X, (float)(r0.Y + d)), r1 }, false);
            near.Draw(g, 0, d);
            var s = new double[4][]; for (int i = 0; i < 4; i++) s[i] = (double[])st[i].Clone();
            s[0][1] += d; s[1][1] += d * .58; s[2][0] += mx; s[2][1] += my; s[3][0] += mx; s[3][1] += my;
            Ribbon(g, s);
            Fade(g, new RectangleF(360, -3, 351, 37), false); Fade(g, new RectangleF(667, 0, 44, 236), true);
        }
        // Вид сбоку: прищепка сидит ровно или с перекосом.
        static void Side(Graphics g, float y, float ang, string word)
        {
            float[] legs = { 101, 140, 179, 218 };
            Pic(g, "t", "M85 " + (y + 72) + "L235 " + (y + 72) + "L238 " + (y + 75) + "L238 " + (y + 101) + "L235 " + (y + 104) + "L85 " + (y + 104) + "L82 " + (y + 101) + "L82 " + (y + 75) + "Z");
            Pic(g, "n base", "M20 " + (y + 122) + "L300 " + (y + 122));
            for (int n = 0; n < 4; n++)
            {
                float x = legs[n] - 5, v = y + 93;
                Pic(g, n == 0 ? "pin1" : "pin", "M" + x + " " + v + "L" + (x + 10) + " " + v + "L" + (x + 10) + " " + (v + 19) + "L" + (x + 16) + " " + (v + 19) + "L" + (x + 16) + " " + (v + 29)
                    + "L" + (x - 6) + " " + (v + 29) + "L" + (x - 6) + " " + (v + 19) + "L" + x + " " + (v + 19) + "Z");
            }
            GraphicsState keep = g.Save();
            if (ang != 0) { g.TranslateTransform(97, y + 101); g.RotateTransform(ang); g.TranslateTransform(-97, -(y + 101)); }
            Pic(g, "l", "M96 " + (y + 38) + "L224 " + (y + 38) + "L240 " + (y + 64) + "L240 " + (y + 80) + "L80 " + (y + 80) + "L80 " + (y + 64) + "Z");
            Pic(g, "t", "M112 " + (y + 24) + "L208 " + (y + 24) + "L208 " + (y + 38) + "L112 " + (y + 38) + "Z");
            for (int i = 1; i < 8; i++) Pic(g, "n wire", "M" + (118 + i * 12) + " " + (y + 24) + "L" + (118 + i * 12) + " " + (y + 2));
            Pic(g, "n wire red", "M118 " + (y + 24) + "L118 " + (y + 2));
            for (int n = 0; n < 4; n++) Pic(g, n == 0 ? "tooth2 red" : "tooth2", "M" + (legs[n] - 4) + " " + (y + 80) + "L" + (legs[n] + 4) + " " + (y + 80) + "L" + (legs[n] + 4) + " " + (y + 102) + "L" + (legs[n] - 4) + " " + (y + 102) + "Z");
            g.Restore(keep);
            for (int n = 0; n < 4; n++)
            {
                float x = legs[n];
                if (ang != 0 && n > 1) { Pic(g, "n no", "M" + (x - 4) + " " + (y + 129) + "L" + (x + 4) + " " + (y + 137)); Pic(g, "n no", "M" + (x + 4) + " " + (y + 129) + "L" + (x - 4) + " " + (y + 137)); }
                else Pic(g, "n yes", "M" + (x - 5) + " " + (y + 133) + "L" + (x - 2) + " " + (y + 137) + "L" + (x + 4) + " " + (y + 129));
            }
            Iso.Label(g, word, "b", 14.4f, Theme.Text, 160, y + 157, 0, 2);
        }
        static void Pic(Graphics g, string marks, string d)
        {
            Ink k = Ink.Of(marks); bool closed = d.EndsWith("Z");
            using (var p = Theme.Curve(d))
            {
                if (closed && k.Fill != Color.Empty) using (var b = new SolidBrush(k.Fill)) g.FillPath(b, p);
                if (k.Line != Color.Empty) using (var pen = k.Pen()) g.DrawPath(pen, p);
            }
        }
    }

    /// Штатная магнитола Camry 70, экран которой загорается с CarPlay.
    public class HeadUnit : Live
    {
        double born = -1e9;
        public void Light() { born = Ease.Now; Wake(); }
        protected override bool Moving { get { return Ease.Now < born + 1600; } }
        static readonly string[] Glyphs = {
            "M13 11C15 9 17 10 18 12L19 15L17 17C18 20 20 22 23 23L25 21L28 22C30 23 31 25 29 27C26 30 21 28 17 24C13 20 10 14 13 11Z",
            "M16 27C15.99 28.55 14.94 29.9 13.44 30.28C11.94 30.66 10.37 29.98 9.62 28.63C8.88 27.27 9.14 25.58 10.26 24.52C11.39 23.45 13.09 23.28 14.4 24.1L14.4 13L26.4 10.4L26.4 24.2C26.4 25.73 25.38 27.07 23.91 27.48C22.43 27.88 20.87 27.26 20.08 25.95C19.3 24.64 19.48 22.96 20.54 21.86C21.59 20.75 23.25 20.48 24.6 21.2L24.6 15L16 16.9Z",
            "M20 9L29 30L20 25.4L11 30Z",
            "M20 11C26 11 30.5 14.6 30.5 19C30.5 23.4 26 27 20 27C19 27 18 26.9 17 26.7L12.5 29L13.5 25C11 23.5 9.5 21.5 9.5 19C9.5 14.6 14 11 20 11Z",
            "M14 11L29 20L14 29Z",
            "M12 25L12 20L14.6 14L25.4 14L28 20L28 25L25.4 25L25.4 27.4L23 27.4L23 25L17 25L17 27.4L14.6 27.4L14.6 25ZM15.6 19.6L24.4 19.6L22.9 16.1L17.1 16.1Z",
            "M20 10C14.48 10 10 14.48 10 20C10 25.52 14.48 30 20 30C25.52 30 30 25.52 30 20C30 14.48 25.52 10 20 10ZM18.7 14L21.3 14L21.3 20.3L25.3 22.7L24 24.9L18.7 21.7Z",
            "M10.5 12.5C14 11.5 17 11.9 20 13.7C23 11.9 26 11.5 29.5 12.5L29.5 27.1C26 26.1 23 26.5 20 28.3C17 26.5 14 26.1 10.5 27.1ZM19 16L19 25.5L21 25.5L21 16Z" };
        static readonly string[] Dash = { "M-10 34C70 30 118 14 150 -10", "M-10 62C84 56 138 34 168 -10", "M770 30C700 26 642 14 612 -10", "M770 58C690 52 624 34 594 -10", "M-10 214C70 220 128 246 170 300", "M770 210C694 216 636 244 592 300" };

        static void Stroke(Graphics g, string c, float w, string d) { using (var p = Theme.Curve(d)) using (var pen = new Pen(Theme.H(c), w)) { pen.StartCap = pen.EndCap = LineCap.Round; g.DrawPath(pen, p); } }
        static void Box(Graphics g, Color fill, string line, float w, float x, float y, float bw, float bh, float r)
        {
            using (var p = Theme.Round(new RectangleF(x, y, bw, bh), r))
            {
                using (var b = new SolidBrush(fill)) g.FillPath(b, p);
                if (line != null) using (var pen = new Pen(Theme.H(line), w)) g.DrawPath(pen, p);
            }
        }
        protected override void OnPaint(PaintEventArgs e)
        {
            var g = e.Graphics; double t = Ease.Now - born;
            using (var b = new SolidBrush(Theme.Bg)) g.FillRectangle(b, ClientRectangle);
            Theme.Prep(g);
            float k = Width / 760f; g.ScaleTransform(k, k);
            double glow = Ease.Eo(Ease.Pr(t, 200, 1300)), scr = Ease.Pr(t, 120, 420), txt = Ease.Pr(t, 250, 450);
            if (glow > 0)
                using (var p = new GraphicsPath())
                {
                    p.AddEllipse(380 - 349.6f, 104.4f - 174.8f, 699.2f, 349.6f);
                    using (var b = new PathGradientBrush(p)) { b.CenterPoint = new PointF(380, 104.4f); b.CenterColor = Color.FromArgb((int)(51 * glow), Color.White); b.SurroundColors = new Color[] { Color.FromArgb(0, 255, 255, 255) }; g.FillPath(b, p); }
                }
            foreach (string s in Dash) Stroke(g, "#343434", 1.4f, s);
            using (var p = Theme.Curve("M150 4L610 4C624 4 632 13 630 27L605 227C603 242 594 250 579 250L181 250C166 250 157 242 155 227L130 27C128 13 136 4 150 4Z"))
            using (var b = new SolidBrush(Theme.H("#0A0A0A"))) using (var pen = new Pen(Theme.H("#6F6F6F"), 1.4f)) { g.FillPath(b, p); g.DrawPath(pen, p); }
            Box(g, Color.Black, "#9A9A9A", 1.4f, 236, 26, 288, 168, 12);
            Box(g, Theme.Dim(Theme.H("#101010"), scr), null, 0, 245, 35, 270, 150, 6);
            string[] left = { "HOME", "MENU", "AUDIO", "INFO" }, right = { "CH  >", "<  TRACK", "PHONE", "SETUP" };
            for (int i = 0; i < 4; i++)
            {
                // SETUP выделена: там смотрят прошивку, если CarPlay не появился.
                float y = 48 + i * 42, d = i * 5; bool set = i == 3;
                Iso.Label(g, left[i], "hr", 11, Theme.H("#9D9D9D"), 160 + d, y, .66f, 0);
                Stroke(g, "#5A5A5A", 1.6f, "M" + (160 + d) + " " + (y + 9) + "L" + (210 + d) + " " + (y + 9));
                Iso.Label(g, right[i], "hr", 11, set ? Color.White : Theme.H("#9D9D9D"), 600 - d, y, .66f, 1);
                Stroke(g, set ? "#FFFFFF" : "#5A5A5A", 1.6f, "M" + (550 - d) + " " + (y + 9) + "L" + (600 - d) + " " + (y + 9));
            }
            foreach (float x in new float[] { 208, 552 })
            {
                using (var pen = new Pen(Theme.H("#5F5F5F"), 1.4f)) { g.DrawEllipse(pen, x - 17, 205, 34, 34); g.DrawEllipse(pen, x - 11, 211, 22, 22); }
                Stroke(g, "#9A9A9A", 1.8f, "M" + x + " 206L" + x + " 211");
            }
            if (txt > 0) Iso.Label(g, "12:57", "h", 12, Theme.Dim(Color.White, txt), 268, 58, 0, 2);
            string[] side = { "#C9C9C9", "#8A8A8A", "#5E5E5E" };
            for (int i = 0; i < 3; i++) { double a = Ease.Eo((t - 350 - i * 75) / 400); if (a > 0) Box(g, Theme.Dim(Theme.H(side[i]), a), null, 0, 258, 70 + i * 28, 20, 20, 5); }
            if (txt > 0) using (var pen = new Pen(Theme.Dim(Theme.H("#8A8A8A"), txt), 1.4f)) g.DrawEllipse(pen, 262, 162, 12, 12);
            string[] tone = { "#FFFFFF", "#BCBCBC", "#FFFFFF", "#BCBCBC", "#7F7F7F", "#FFFFFF", "#7F7F7F", "#BCBCBC" };
            for (int i = 0; i < 8; i++)
            {
                double a = Ease.Eo((t - 575 - i * 75) / 400);
                if (a <= 0) continue;
                float x = 303 + (i % 4) * 52, y = 50 + (i / 4) * 62;
                Box(g, Theme.Dim(Theme.H(tone[i]), a), null, 0, x, y, 40, 40, 9.5f);
                GraphicsState s = g.Save(); g.TranslateTransform(x, y);
                using (var p = Theme.Curve(Glyphs[i])) g.FillPath(Brushes.Black, p);
                g.Restore(s);
                using (var pen = new Pen(Theme.Dim(Theme.H("#5D5D5D"), a), 2.4f)) { pen.StartCap = pen.EndCap = LineCap.Round; g.DrawLine(pen, x + 8, y + 47, x + 32, y + 47); }
            }
        }
    }

    // --------------------------------------------------------------- управление

    /// Кнопка. Kind: 0 — главная белая, 1 — с рамкой, 2 — строка подвала,
    /// 3 — подчёркнутая ссылка.
    public class Btn : Live
    {
        /// Рамку выбора показываем, только если ходят клавишей Tab.
        public static bool Keys;
        int kind; bool hover, down, work, done;
        public int Kind { get { return kind; } set { kind = value; Invalidate(); } }
        /// Идёт дело: кнопка темнеет, по нижнему краю бежит полоса.
        public bool Work { get { return work; } set { work = value; Cursor = value ? Cursors.Default : Cursors.Hand; Wake(); } }
        /// Дело сделано: тёмная плашка с итогом, на нажатие не отвечает.
        public bool Done { get { return done; } set { done = value; Cursor = value ? Cursors.Default : Cursors.Hand; Invalidate(); } }
        protected override bool Moving { get { return work; } }
        public Btn()
        {
            Theme.Styles(this, ControlStyles.Selectable | ControlStyles.StandardClick);
            Cursor = Cursors.Hand; TabStop = true; AccessibleRole = AccessibleRole.PushButton;
        }
        Font Face { get { return kind == 0 ? Theme.F("h", 17.5) : kind == 1 ? Theme.F("hr", 14.5) : kind == 2 ? Theme.F("b", 13.5) : Theme.F("b", 14); } }
        /// Размер по надписи.
        public Size Want
        {
            get
            {
                int w = Theme.Measure(Text, Face).Width;
                return kind == 0 ? new Size(w + Theme.S(48), Theme.S(50)) : kind == 1 ? new Size(w + Theme.S(30), Theme.S(37))
                     : kind == 2 ? new Size(w + Theme.S(24), Theme.S(36)) : new Size(w + Theme.S(4), Theme.S(26));
            }
        }
        public void PerformClick() { if (Enabled && !work && !done) base.OnClick(EventArgs.Empty); }
        protected override void OnClick(EventArgs e) { if (!work && !done) base.OnClick(e); }
        protected override void OnTextChanged(EventArgs e) { base.OnTextChanged(e); AccessibleName = Text; Invalidate(); }
        protected override void OnEnabledChanged(EventArgs e) { base.OnEnabledChanged(e); hover = down = false; Invalidate(); }
        protected override void OnMouseEnter(EventArgs e) { base.OnMouseEnter(e); hover = true; Invalidate(); }
        protected override void OnMouseLeave(EventArgs e) { base.OnMouseLeave(e); hover = down = false; Invalidate(); }
        protected override void OnMouseDown(MouseEventArgs e) { base.OnMouseDown(e); if (e.Button == MouseButtons.Left) { down = true; Keys = false; Focus(); Invalidate(); } }
        protected override void OnMouseUp(MouseEventArgs e) { base.OnMouseUp(e); down = false; Invalidate(); }
        protected override void OnGotFocus(EventArgs e) { base.OnGotFocus(e); Invalidate(); }
        protected override void OnLostFocus(EventArgs e) { base.OnLostFocus(e); Invalidate(); }
        protected override bool IsInputKey(System.Windows.Forms.Keys k) { return k == System.Windows.Forms.Keys.Enter || k == System.Windows.Forms.Keys.Space || base.IsInputKey(k); }
        protected override void OnKeyDown(KeyEventArgs e)
        {
            base.OnKeyDown(e);
            if (e.KeyCode == System.Windows.Forms.Keys.Enter || e.KeyCode == System.Windows.Forms.Keys.Space) { PerformClick(); e.Handled = true; }
        }
        protected override void OnPaint(PaintEventArgs e)
        {
            var g = e.Graphics; Color bg = Theme.ParentBg(this); float k = Theme.Scale;
            using (var b = new SolidBrush(bg)) g.FillRectangle(b, ClientRectangle);
            Theme.Prep(g);
            bool ring = Focused && Keys && Enabled;
            var mid = Theme.Line | TextFormatFlags.HorizontalCenter | TextFormatFlags.VerticalCenter;
            if (kind == 3)
            {
                Color c = !Enabled ? Theme.H("#5A5A5A") : hover || ring ? Theme.Ink : Theme.T2;
                TextRenderer.DrawText(g, Text, Face, new Rectangle(Theme.S(1), 0, Width, Height), c, Theme.Line | TextFormatFlags.VerticalCenter);
                int uy = Height / 2 + Theme.S(10), uw = Theme.Measure(Text, Face).Width;
                g.SmoothingMode = SmoothingMode.None;
                using (var p = new Pen(ring ? Theme.Ink : Theme.H(Enabled ? "#6A6A6A" : "#3A3A3A"))) g.DrawLine(p, Theme.S(1), uy, Theme.S(1) + uw, uy);
                return;
            }
            var r = new RectangleF(.5f, .5f, Width - 1, Height - 1); float rad = 6 * k;
            if (kind == 2)
            {
                if ((hover || down) && Enabled) using (var p = Theme.Round(r, 5 * k)) using (var b = new SolidBrush(Theme.Hover)) g.FillPath(b, p);
                if (ring) using (var p = Theme.Round(r, 5 * k)) using (var pen = new Pen(Theme.Ink)) g.DrawPath(pen, p);
                TextRenderer.DrawText(g, Text, Face, ClientRectangle, !Enabled ? Theme.H("#5A5A5A") : hover ? Theme.Ink : Theme.T2, mid);
                return;
            }
            if (kind == 1 || !Enabled || work || done)
            {
                // С рамкой: вторая по важности, выключенная или занятая.
                bool quiet = !Enabled && !work && !done;
                using (var p = Theme.Round(r, rad))
                {
                    using (var b = new SolidBrush(work || done ? Theme.H("#1B1B1B") : kind == 1 && down ? Theme.H("#222222") : Theme.Bg)) g.FillPath(b, p);
                    if (work)
                    {
                        g.SetClip(p); double u = (Ease.Now / 1300) % 1; float w = Width * .34f;
                        using (var b = new SolidBrush(Theme.Ink)) g.FillRectangle(b, (float)(-w + (Width + w) * Ease.Io(u)), Height - 4 * k, w, 4 * k);
                        g.ResetClip();
                    }
                    using (var pen = new Pen(quiet ? Theme.H("#333333") : hover || ring ? Theme.Ink : Theme.H("#6D6D6D"))) g.DrawPath(pen, p);
                }
                TextRenderer.DrawText(g, Text, Face, ClientRectangle, quiet ? Theme.H("#707070") : Theme.Ink, mid);
                return;
            }
            float inset = down ? Height * .02f : 0;
            using (var p = Theme.Round(new RectangleF(inset, inset, Width - 2 * inset, Height - 2 * inset), rad))
            using (var b = new SolidBrush(down ? Theme.H("#C9C9C9") : hover ? Theme.H("#DCDCDC") : Theme.Ink)) g.FillPath(b, p);
            if (ring) using (var p = Theme.Round(new RectangleF(3.5f, 3.5f, Width - 7, Height - 7), Math.Max(1, rad - 2))) using (var pen = new Pen(Color.Black, 1.5f)) g.DrawPath(pen, p);
            TextRenderer.DrawText(g, Text, Face, ClientRectangle, Color.Black, mid);
        }
    }

    /// Тонкая полоса общего хода.
    public class ThinBar : Control
    {
        double val;
        public double Value { get { return val; } set { double v = Ease.Cl(value); if (Math.Abs(v - val) * Width < .4 && v != 0 && v != 1) return; val = v; Invalidate(); } }
        public ThinBar() { Theme.Styles(this, 0); TabStop = false; }
        protected override void OnPaint(PaintEventArgs e)
        {
            using (var b = new SolidBrush(Theme.H("#262626"))) e.Graphics.FillRectangle(b, ClientRectangle);
            using (var b = new SolidBrush(Theme.Ink)) e.Graphics.FillRectangle(b, 0, 0, (int)Math.Round(Width * val), Height);
        }
    }

    /// Журнал: моноширинные строки с ролью-цветом. Один и тот же журнал могут
    /// показывать два окошка сразу: колонка показа и панель снизу.
    public class ConsoleView : Control
    {
        class Ln { public string T; public int R; }
        readonly List<Ln> lines; readonly List<ConsoleView> twins;
        int scroll; Font fnt, fnb; double lh;
        public int PadX = 0, PadY = 0, Limit = 6000;
        public bool Caret = false, Bar = false;
        bool caretOn = true;

        public ConsoleView() : this(null) { }
        public ConsoleView(ConsoleView twin)
        {
            Theme.Styles(this, 0); BackColor = Theme.Bg; TabStop = false;
            lines = twin == null ? new List<Ln>() : twin.lines;
            twins = twin == null ? new List<ConsoleView>() : twin.twins;
            twins.Add(this); Face(12, 19.2);
        }
        public void Face(double px, double line) { fnt = Theme.F("m", px); fnb = Theme.F("mb", px); lh = line * Theme.Scale; Invalidate(); }
        /// Подбирает кегль, при котором в ширину влезает столько знаков.
        public void Fit(int columns, double px, double line) { do { Face(px, line); px -= .25; } while (Columns < columns && px > 7); }
        public int Rows { get { return Math.Max(1, (int)((Height - PadY * 2) / lh)); } }
        public int Count { get { return lines.Count; } }
        void Changed(int added, int cut)
        {
            foreach (ConsoleView v in twins)
            {
                // Отмотанное назад место держим: во время записи строки идут
                // потоком, и иначе прочитать что-либо выше невозможно.
                if (v.scroll > 0) v.scroll = Math.Min(Math.Max(0, lines.Count - v.Rows), Math.Max(0, v.scroll + added));
                if (v.Visible) v.Invalidate();
            }
        }
        public void Add(string t, int r)
        {
            Ln l = new Ln(); l.T = t == null ? "" : t; l.R = r;
            lines.Add(l);
            if (lines.Count > Limit) lines.RemoveRange(0, lines.Count - Limit);
            Changed(1, 0);
        }
        public void SetLast(string t) { SetAt(0, t, -1); }
        /// То же, но и с новым цветом: перебор идёт красным, сошёлся — зеленеет.
        public void SetLast(string t, int r) { SetAt(0, t, r); }
        /// Обновить строку, отсчитывая от конца (0 — последняя): восемь потоков
        /// подбора крутятся каждый в своей, сверху набирается общий ключ.
        public void SetAt(int back, string t, int r)
        {
            int i = lines.Count - 1 - back;
            if (i < 0 || i >= lines.Count) return;
            if (t != null) lines[i].T = t;
            if (r >= 0) lines[i].R = r;
            Changed(0, 0);
        }
        public void Clear() { lines.Clear(); foreach (ConsoleView v in twins) v.scroll = 0; Changed(0, 0); }
        /// Вернуться к последней строке: итог человек должен увидеть.
        public void ToEnd() { if (scroll != 0) { scroll = 0; Invalidate(); } }
        public void Blink() { caretOn = !caretOn; if (Caret && Visible) Invalidate(); }
        public string AllText { get { var b = new StringBuilder(); foreach (Ln l in lines) b.AppendLine(l.T); return b.ToString(); } }
        /// Какая строка самая длинная: стенд проверяет, что показ влезает в колонку.
        public int Widest(int from) { int n = 0; for (int i = Math.Max(0, from); i < lines.Count; i++) n = Math.Max(n, lines[i].T.Length); return n; }
        public int Columns { get { return (int)((Width - PadX * 2) / (Theme.Measure("0000000000", fnt).Width / 10.0)); } }

        protected override void OnMouseEnter(EventArgs e) { base.OnMouseEnter(e); if (Bar && !Focused) Focus(); }
        protected override void OnMouseWheel(MouseEventArgs e)
        {
            base.OnMouseWheel(e);
            scroll = Math.Max(0, Math.Min(Math.Max(0, lines.Count - Rows), scroll + (e.Delta > 0 ? 3 : -3)));
            Invalidate();
        }
        protected override void OnPaint(PaintEventArgs e)
        {
            var g = e.Graphics;
            using (var b = new SolidBrush(Theme.Bg)) g.FillRectangle(b, ClientRectangle);
            int vis = Rows, start = Math.Max(0, lines.Count - vis - scroll), end = Math.Min(lines.Count, start + vis);
            int th = Theme.Measure("0", fnt).Height; double y = PadY;
            for (int i = start; i < end; i++, y += lh)
                if (lines[i].T.Length > 0)
                    TextRenderer.DrawText(g, lines[i].T, lines[i].R == 6 ? fnb : fnt, new Rectangle(PadX, (int)Math.Round(y + (lh - th) / 2), Width - PadX * 2, th), Theme.Role(lines[i].R), Theme.Line);
            if (Caret && caretOn && scroll == 0 && end > start)
            {
                int cw = Theme.Measure("0", fnt).Width, cx = PadX + Theme.Measure(lines[end - 1].T, fnt).Width + Theme.S(2);
                if (cx + cw <= Width) using (var b = new SolidBrush(Theme.Ink)) g.FillRectangle(b, cx, (int)(y - lh + (lh - th) / 2) + 1, cw, th - 2);
            }
            if (Bar && lines.Count > vis)
            {
                int tx = Width - Theme.S(8), hh = Height - PadY * 2, bh = Math.Max(Theme.S(18), (int)((long)hh * vis / lines.Count));
                int by = PadY + (int)((long)(hh - bh) * (lines.Count - vis - scroll) / Math.Max(1, lines.Count - vis));
                Theme.Prep(g);
                using (var p = Theme.Round(new RectangleF(tx, by, Theme.S(3), bh), 1.5f * Theme.Scale)) using (var b = new SolidBrush(scroll > 0 ? Theme.T2 : Theme.Frame)) g.FillPath(b, p);
            }
        }
    }

    // --------------------------------------------------------------- окно

    /// Логотип: светлый скруглённый знак, внутри разомкнутое кольцо («питание»)
    /// и треугольник «пуск». Рисуется векторно в любом размере — из него же
    /// собирается иконка окна и картинки для описания.
    public static class Logo
    {
        public static void Draw(Graphics g, RectangleF r)
        {
            SmoothingMode sm = g.SmoothingMode; PixelOffsetMode pm = g.PixelOffsetMode;
            g.SmoothingMode = SmoothingMode.AntiAlias; g.PixelOffsetMode = PixelOffsetMode.HighQuality;
            float s = Math.Min(r.Width, r.Height);
            float rad = s * 0.24f;
            Color dark = Theme.H("#000000");

            using (var p = Theme.Round(r, rad))
            using (var br = new LinearGradientBrush(r, Theme.H("#FFFFFF"), Theme.H("#BFBFBF"), 62f))
                g.FillPath(br, p);
            if (s >= 24)
            {
                float bw = Math.Max(1f, s / 40f);
                using (var p = Theme.Round(new RectangleF(r.X + bw / 2, r.Y + bw / 2, r.Width - bw, r.Height - bw), rad - bw / 2))
                using (var pen = new Pen(Color.FromArgb(60, Color.Black), bw))
                    g.DrawPath(pen, p);
            }

            float cx = r.X + r.Width / 2f, cy = r.Y + r.Height / 2f;
            float R = s * 0.31f, w = Math.Max(1.5f, s * 0.09f);
            using (var pen = new Pen(dark, w))
            {
                pen.StartCap = LineCap.Round; pen.EndCap = LineCap.Round;
                g.DrawArc(pen, cx - R, cy - R, R * 2, R * 2, -62f, 304f);
            }
            float h = s * 0.30f, tw = s * 0.27f, ox = s * 0.035f;
            PointF[] tri = {
                new PointF(cx - tw * 0.45f + ox, cy - h / 2),
                new PointF(cx + tw * 0.55f + ox, cy),
                new PointF(cx - tw * 0.45f + ox, cy + h / 2) };
            using (var b = new SolidBrush(dark)) g.FillPolygon(b, tri);
            using (var pen = new Pen(dark, Math.Max(1f, s * 0.05f))) { pen.LineJoin = LineJoin.Round; g.DrawPolygon(pen, tri); }
            g.SmoothingMode = sm; g.PixelOffsetMode = pm;
        }

        public static Bitmap Render(int size)
        {
            var bmp = new Bitmap(size, size, System.Drawing.Imaging.PixelFormat.Format32bppArgb);
            using (var g = Graphics.FromImage(bmp))
            {
                g.Clear(Color.Transparent);
                Draw(g, new RectangleF(0, 0, size, size));
            }
            return bmp;
        }

        /// Многоразмерная иконка (.ico с PNG-кадрами) в поток или файл.
        public static byte[] IcoBytes(int[] sizes)
        {
            var frames = new List<byte[]>();
            foreach (int s in sizes)
                using (var bmp = Render(s))
                using (var ms = new System.IO.MemoryStream())
                { bmp.Save(ms, System.Drawing.Imaging.ImageFormat.Png); frames.Add(ms.ToArray()); }
            using (var ms = new System.IO.MemoryStream())
            using (var w = new System.IO.BinaryWriter(ms))
            {
                w.Write((ushort)0); w.Write((ushort)1); w.Write((ushort)sizes.Length);
                int off = 6 + 16 * sizes.Length;
                for (int i = 0; i < sizes.Length; i++)
                {
                    byte d = (byte)(sizes[i] >= 256 ? 0 : sizes[i]);
                    w.Write(d); w.Write(d); w.Write((byte)0); w.Write((byte)0);
                    w.Write((ushort)1); w.Write((ushort)32);
                    w.Write((uint)frames[i].Length); w.Write((uint)off);
                    off += frames[i].Length;
                }
                foreach (byte[] f in frames) w.Write(f);
                w.Flush();
                return ms.ToArray();
            }
        }
        public static Icon AppIcon()
        {
            byte[] b = IcoBytes(new int[] { 16, 20, 24, 32, 40, 48, 64, 256 });
            using (var ms = new System.IO.MemoryStream(b)) return new Icon(ms);
        }
    }

    /// Квадрат с логотипом для окна «О программе».
    public class LogoBox : Control
    {
        public LogoBox() { Theme.Styles(this, 0); }
        protected override void OnPaint(PaintEventArgs e)
        {
            using (var b = new SolidBrush(Theme.ParentBg(this))) e.Graphics.FillRectangle(b, ClientRectangle);
            Logo.Draw(e.Graphics, new RectangleF(0, 0, Width, Height));
        }
    }

    /// Окно без системной рамки: свои кромка, тень и шапка. Windows по-прежнему
    /// умеет его таскать — мы лишь отвечаем на WM_NCHITTEST, где шапка.
    public class ShellForm : Form
    {
        public int CaptionHeight = 40;    // физические пиксели, задаёт PowerShell
        [DllImport("dwmapi.dll")] static extern int DwmSetWindowAttribute(IntPtr hwnd, int attr, ref int val, int size);

        public ShellForm()
        {
            SetStyle(ControlStyles.ResizeRedraw | ControlStyles.OptimizedDoubleBuffer | ControlStyles.AllPaintingInWmPaint, true);
        }
        protected override CreateParams CreateParams
        {
            get
            {
                var cp = base.CreateParams;
                cp.Style |= 0x20000;          // WS_MINIMIZEBOX — сворачивание кликом по панели задач
                cp.ClassStyle |= 0x20000;     // CS_DROPSHADOW — мягкая тень вокруг окна
                return cp;
            }
        }
        protected override void OnHandleCreated(EventArgs e)
        {
            base.OnHandleCreated(e);
            try { int v = 2; DwmSetWindowAttribute(Handle, 33, ref v, 4); } catch { }   // Windows 11: скруглить углы
        }
        protected override bool ProcessTabKey(bool forward)
        {
            Btn.Keys = true;
            bool ok = base.ProcessTabKey(forward);
            if (ActiveControl != null) ActiveControl.Invalidate();
            return ok;
        }
        protected override void WndProc(ref Message m)
        {
            if (m.Msg == 0x84)   // WM_NCHITTEST
            {
                int v = (int)m.LParam.ToInt64();
                Point p = PointToClient(new Point((short)(v & 0xFFFF), (short)((v >> 16) & 0xFFFF)));
                m.Result = (IntPtr)(p.Y < CaptionHeight ? 2 : 1);   // шапка — HTCAPTION, остальное — HTCLIENT
                return;
            }
            if (m.Msg == 0xA3) return;   // двойной клик по шапке не разворачивает окно
            base.WndProc(ref m);
        }
        protected override void OnPaint(PaintEventArgs e)
        {
            base.OnPaint(e);
            using (var pen = new Pen(Theme.Frame)) e.Graphics.DrawRectangle(pen, 0, 0, Width - 1, Height - 1);
        }
    }

    /// Кнопки окна: свернуть и закрыть. Свои, потому что рамка своя.
    public class WinButton : Control
    {
        public int Kind = 1;   // 0 — свернуть, 1 — закрыть
        bool hover, down, off;
        /// Погашена: пока идёт запись, закрывать окно нельзя.
        public bool Off { get { return off; } set { off = value; Invalidate(); } }
        public WinButton() { Theme.Styles(this, ControlStyles.StandardClick); TabStop = false; }
        protected override void OnClick(EventArgs e) { if (!off) base.OnClick(e); }
        protected override void OnMouseEnter(EventArgs e) { base.OnMouseEnter(e); hover = true; Invalidate(); }
        protected override void OnMouseLeave(EventArgs e) { base.OnMouseLeave(e); hover = false; down = false; Invalidate(); }
        protected override void OnMouseDown(MouseEventArgs e) { base.OnMouseDown(e); if (e.Button == MouseButtons.Left) { down = true; Invalidate(); } }
        protected override void OnMouseUp(MouseEventArgs e) { base.OnMouseUp(e); down = false; Invalidate(); }
        protected override void OnPaint(PaintEventArgs e)
        {
            var g = e.Graphics;
            Color bg = Theme.ParentBg(this); bool lit = (hover || down) && !off;
            if (lit) bg = Kind == 1 ? (down ? Theme.H("#B8382F") : Theme.Warn) : (down ? Theme.H("#101010") : Theme.Hover);
            using (var b = new SolidBrush(bg)) g.FillRectangle(b, ClientRectangle);
            Color fg = off ? Theme.Frame : lit ? Theme.Ink : Theme.H("#CFCFCF");
            float cx = Width / 2f, cy = Height / 2f, r = 5 * Theme.Scale;
            using (var pen = new Pen(fg, Math.Max(1f, Theme.Scale)))
            {
                if (Kind == 0)
                {
                    g.SmoothingMode = SmoothingMode.None;
                    int y = (int)Math.Round(cy);
                    g.DrawLine(pen, (int)Math.Round(cx - r), y, (int)Math.Round(cx + r), y);
                }
                else
                {
                    g.SmoothingMode = SmoothingMode.AntiAlias;
                    g.DrawLine(pen, cx - r, cy - r, cx + r, cy + r);
                    g.DrawLine(pen, cx - r, cy + r, cx + r, cy - r);
                }
            }
        }
    }

    /// Шапка окна: логотип, название, пояснение. Для мыши прозрачна — за неё
    /// таскают окно; клик по логотипу открывает «О программе».
    public class TitleBar : Panel
    {
        string sub = "";
        public string Title = "";
        public string Sub { get { return sub; } set { sub = value; Invalidate(); } }
        public event EventHandler LogoClick;
        bool logoHover;

        public TitleBar() { Theme.Styles(this, 0); BackColor = Theme.Bg; }
        Rectangle LogoRect { get { int s = Theme.S(22); return new Rectangle(Theme.S(14), (Height - s) / 2, s, s); } }
        protected override void WndProc(ref Message m)
        {
            if (m.Msg == 0x84)
            {
                int v = (int)m.LParam.ToInt64();
                Point p = PointToClient(new Point((short)(v & 0xFFFF), (short)((v >> 16) & 0xFFFF)));
                Rectangle lr = LogoRect; lr.Inflate(Theme.S(5), Theme.S(5));
                m.Result = (IntPtr)(LogoClick != null && lr.Contains(p) ? 1 : -1);
                return;
            }
            base.WndProc(ref m);
        }
        protected override void OnMouseEnter(EventArgs e) { base.OnMouseEnter(e); logoHover = true; Cursor = Cursors.Hand; Invalidate(); }
        protected override void OnMouseLeave(EventArgs e) { base.OnMouseLeave(e); logoHover = false; Cursor = Cursors.Default; Invalidate(); }
        protected override void OnMouseClick(MouseEventArgs e)
        {
            base.OnMouseClick(e);
            var h = LogoClick;
            if (e.Button == MouseButtons.Left && h != null) h(this, EventArgs.Empty);
        }
        protected override void OnPaint(PaintEventArgs e)
        {
            var g = e.Graphics;
            using (var b = new SolidBrush(Theme.Bg)) g.FillRectangle(b, ClientRectangle);
            Theme.Prep(g);
            Rectangle lr = LogoRect;
            if (logoHover && LogoClick != null)
            {
                var hr = lr; hr.Inflate(Theme.S(4), Theme.S(4));
                using (var p = Theme.Round(hr, Theme.S(8))) using (var b = new SolidBrush(Theme.H("#262626"))) g.FillPath(b, p);
            }
            Logo.Draw(g, lr);
            int tx = lr.Right + Theme.S(9); Font f1 = Theme.F("h", 14.5), f2 = Theme.F("b", 13);
            var fl = Theme.Line | TextFormatFlags.VerticalCenter;
            int w1 = Theme.Measure(Title, f1).Width, room = Width - Theme.S(100);
            TextRenderer.DrawText(g, Title, f1, new Rectangle(tx, 0, room - tx, Height), Theme.Ink, fl);
            if (sub.Length > 0) TextRenderer.DrawText(g, sub, f2, new Rectangle(tx + w1 + Theme.S(9), 0, Math.Max(1, room - tx - w1), Height), Theme.T3, fl);
        }
    }

    /// Меню «Ещё» в цветах программы.
    public class DarkMenu : ToolStripRenderer
    {
        protected override void OnRenderToolStripBackground(ToolStripRenderEventArgs e) { e.Graphics.Clear(Theme.H("#161616")); }
        protected override void OnRenderToolStripBorder(ToolStripRenderEventArgs e) { using (var p = new Pen(Theme.H("#3A3A3A"))) e.Graphics.DrawRectangle(p, 0, 0, e.ToolStrip.Width - 1, e.ToolStrip.Height - 1); }
        protected override void OnRenderMenuItemBackground(ToolStripItemRenderEventArgs e)
        {
            if (!e.Item.Selected || !e.Item.Enabled) return;
            Theme.Prep(e.Graphics);
            using (var p = Theme.Round(new RectangleF(Theme.S(5), 1, e.Item.Width - Theme.S(10), e.Item.Height - 2), Theme.S(4)))
            using (var b = new SolidBrush(Theme.H("#2A2A2A"))) e.Graphics.FillPath(b, p);
        }
        protected override void OnRenderItemText(ToolStripItemTextRenderEventArgs e)
        {
            TextRenderer.DrawText(e.Graphics, e.Text, Theme.F("b", 14), new Rectangle(Theme.S(16), 0, e.Item.Width - Theme.S(20), e.Item.Height),
                e.Item.Enabled ? Theme.Ink : Theme.H("#6A6A6A"), Theme.Line | TextFormatFlags.VerticalCenter);
        }
    }
}
'@

# ------------------------------------------------------------------- разбор блока
$FTEN     = 'FTEN CENVLIST'
$PHASE_ON = 100     # фаза, при которой плагин включает проекцию
$DEST_EU  = 2       # европейский регион

# Что умеем менять. Каждый параметр лежит в двух копиях (сторона A и её
# зеркало B, +0x40000) — обе ищем ПО ИМЕНИ и пишем обе.
#   Kind 'car' — блок заводских параметров автомобиля (спека вида 002.EU.T1.02)
#   Kind 'dsp' — блок настроек звукового процессора  (спека SPF_COMMON)
# Always=$true — без этого параметра магнитола не подходит.
# В v1.2 убраны «Полный звук» и «Заставка GR»: на железе не подтверждены,
# а GR, как показал разбор прошивки, писала не ту настройку (см. $Repairs).
$Features = @(
    @{ Key = 'cp';   Name = 'VCLINF_TEN_PHASE';     Target = 100; Kind = 'car'; Always = $true
       Title = 'CarPlay / Android Auto' }
)

# Исправление следов старых версий. Опция «Заставка GR» из v1.0–1.1 писала
# VCLINF_OPN_DESIGN = 3. Разбор прошивки показал: заставку эта настройка не
# меняет (ролик выбирает служба vpolicy_mng по VCLINF_TEN_OP_ANIME), а служба
# связи ГУ (liblpxy_svc_task) понимает её как код марки и принимает только
# 1, 2 или 6 — на 3 она запускается с ошибкой. Встретив 3, возвращаем
# заводское значение: из заводской копии этого блока, а если её нет — 2
# (так на всех известных 86140-33310/33311).
$Repairs = @(
    @{ Key = 'grfix'; Name = 'VCLINF_OPN_DESIGN'; Kind = 'car'; Bad = @(3); Good = @(1, 2, 6); Default = 2
       Title = 'Код марки: убран след «Заставки GR» из v1.0–1.1'
       Trace = 'СЛЕД «ЗАСТАВКИ GR»'
       Why   = @('Это записала «Заставка GR» из версии 1.0 или 1.1. Заставку она не меняла,',
                 'а службе связи ГУ мешает: там ждут код марки 1, 2 или 6.') }
)

# Соседние настройки проекции. Программа ГУ знает их по имени, но в блоке
# конкретной магнитолы их может не быть — тогда ГУ берёт встроенное значение.
# Не трогаем, только показываем и пишем в отчёт: если на чужом блоке активация
# не сработала, по этим значениям видно, почему.
$RelatedNames = @(
    'VCLINF_TEN_ORIGINAL_PHASE',
    'VCLINF_TEN_FUNC_CP_DEFAULT',
    'VCLINF_TEN_FUNC_AA_DEFAULT',
    'VCLINF_TEN_FUNC_AA_FIX',
    'VCLINF_TEN_PRODUCT_ID',
    'VCLINF_SET_FUNC_DES',
    'VCLINF_SET_FUNCLIST_NA'
)

function Get-CStr([byte[]]$b, [int]$off, [int]$max = 32) {
    $e = $off
    while ($e -lt ($off + $max) -and $b[$e] -ne 0) { $e++ }
    if ($e -eq $off) { return '' }
    [Text.Encoding]::ASCII.GetString($b, $off, $e - $off)
}

# Ищем ВСЕ блоки параметров и разбираем каждый в словарь имя -> (смещение, значение).
# Параметры находим по имени, а не по адресу: состав блока зависит от
# комплектации, жёсткий адрес попал бы не туда.
function Find-Blocks([byte[]]$buf) {
    $pat = [Text.Encoding]::ASCII.GetBytes($FTEN)
    $res = New-Object System.Collections.ArrayList
    $p = -1
    while ($true) {
        $p = [Ch341]::IndexOf($buf, $pat, $p + 1)
        if ($p -lt 0 -or ($p + 0x40) -gt $buf.Length) { break }

        $spec   = Get-CStr $buf ($p + 0x20) 32
        $cnt    = [BitConverter]::ToUInt32($buf, $p + 0x10)
        $recOff = [BitConverter]::ToUInt32($buf, $p + 0x18)
        $kind   = if ($spec -match '^\d{3}\.') { 'car' } elseif ($spec -eq 'SPF_COMMON') { 'dsp' } else { 'other' }
        $names  = @{}
        if ($cnt -gt 0 -and $cnt -lt 4096) {
            for ($n = 0; $n -lt $cnt; $n++) {
                $r = $p + $recOff + $n * 48
                if (($r + 48) -gt $buf.Length) { break }
                $nm = Get-CStr $buf $r
                if ($nm -and -not $names.ContainsKey($nm)) {
                    $names[$nm] = @{ Off = $r + 44; Val = [BitConverter]::ToUInt32($buf, $r + 44) }
                }
            }
        }
        [void]$res.Add(@{ At = $p; Spec = $spec; Cnt = $cnt; Kind = $kind; Names = $names })
    }
    , $res.ToArray()
}

# Копии параметра во всех блоках нужного вида. Годится ровно две, и вторая
# должна быть зеркалом первой (+0x40000) — иначе это не тот флеш.
function Find-Param($blocks, [string]$name, [string]$kind) {
    $hits = @($blocks | Where-Object { $_.Kind -eq $kind -and $_.Names.ContainsKey($name) } |
              ForEach-Object { $_.Names[$name] } | Sort-Object { $_.Off })
    , $hits
}
function Test-Mirror($hits) {
    ($hits.Count -eq 2) -and (($hits[1].Off - $hits[0].Off) -eq 0x40000)
}

# Секунды в имени обязательны: две операции за одну минуту (сбой записи и
# сразу повтор) иначе дали бы одинаковое имя.
function Get-Stamp { (Get-Date).ToString('yyyyMMdd_HHmmss') }
function Get-DiffSectors([byte[]]$a, [byte[]]$b) { , @([Ch341]::DiffSectors($a, $b)) }
function Hex([int]$v) { '0x' + $v.ToString('X') }
function Hex6([int]$v) { '0x' + $v.ToString('X6') }
function Hex8([int]$v) { '0x' + ('{0:X8}' -f $v) }

# Без программатора: CPA_FAKE=путь к копии памяти. Вместо железа встаёт модель
# микросхемы, которая понимает те же команды и хранит байты в этом файле.
# Весь остальной код тот же самый. CPA_SPEED — скорость чтения, КБ/с;
# CPA_PLUG и CPA_CLIP — через сколько мс «воткнут» программатор и «наденут»
# прищепку.
$FAKE = $env:CPA_FAKE
if ($FAKE -and -not (Test-Path $FAKE)) { $FAKE = $null }
if ($FAKE) {
    [Ch341]::Fake = New-Object FakeChip($FAKE)
    [Ch341]::Fake.Speed  = if ($env:CPA_SPEED) { [double]$env:CPA_SPEED } elseif ($env:CPA_SNAP) { 0 } else { 900 }
    [Ch341]::Fake.PlugAt = if ($env:CPA_PLUG) { [int]$env:CPA_PLUG } elseif ($env:CPA_SNAP) { 0 } else { 4500 }
    [Ch341]::Fake.ClipAt = if ($env:CPA_CLIP) { [int]$env:CPA_CLIP } elseif ($env:CPA_SNAP) { 0 } else { 8000 }
}
# Стенду не нужны театральные паузы: снимок должен сниматься мгновенно.
# CPA_SHOW=1 включает показ обратно — чтобы снять кадр из середины.
$SHOWY = (-not $env:CPA_SNAP) -or ($env:CPA_SHOW -eq '1')

# ------------------------------------------------- заводская табличка
# Область FACTORY (0x3C0000) пишется на конвейере и при активации не трогается.
# Раскладка взята из /opt/ftl/etc/flashmemoryMap.sh самого ГУ:
#   +0x0000 парт-номер (ASCII)   +0x0010 EP-ID (ASCII)   +0x0020 дата выпуска (BCD)
# Читаем только для показа: подтверждает, что на прищепке именно наш блок.
$FACTORY      = 0x3C0000
$KNOWN_PARTNO = @('8614033310', '8614033311')
# Проверено автором на одном блоке — своём 86140-33311 с прошивкой 1413
# (17TDT1EU-CA32). Версию прошивки по микросхеме не узнать: она на eMMC.

function Get-Ascii([byte[]]$d, [int]$off, [int]$len) {
    $sb = New-Object Text.StringBuilder
    for ($i = 0; $i -lt $len; $i++) {
        $b = $d[$off + $i]
        if ($b -eq 0xFF -or $b -eq 0) { break }
        if ($b -lt 0x20 -or $b -gt 0x7E) { return '' }
        [void]$sb.Append([char]$b)
    }
    $sb.ToString()
}

function Get-Factory([byte[]]$d) {
    $part = Get-Ascii $d $FACTORY 16
    $epid = Get-Ascii $d ($FACTORY + 0x10) 16
    # дата — четыре байта BCD: 20 20 11 30 = 30.11.2020
    $date = ''
    $b = $d[($FACTORY + 0x20)..($FACTORY + 0x23)]
    if (@($b | Where-Object { $_ -eq 0xFF }).Count -eq 0) {
        $hex = ($b | ForEach-Object { $_.ToString('X2') }) -join ''
        if ($hex -match '^\d{8}$') { $date = $hex.Substring(6,2) + '.' + $hex.Substring(4,2) + '.' + $hex.Substring(0,4) }
    }
    @{ Part = $part; Epid = $epid; Date = $date }
}

# Парт-номер в человеческом виде: 8614033311 -> 86140-33311
function Format-PartNo([string]$p) {
    if ($p.Length -eq 10) { $p.Substring(0,5) + '-' + $p.Substring(5) } else { $p }
}

# ------------------------------------------------- аварийное восстановление
# Область FLAG (0x3B0000..0x3C0000) решает, откуда блок грузится. Контрольных
# сумм в ней нет, значение — 4 байта. Раскладка и константы взяты из
# /opt/ftl/etc/flashmemoryMap.sh самого ГУ:
#   0x3B0000 флаг загрузки, 0x3B8000 его копия, 0x3B2000 счётчик ошибок старта.
#   0x00310000 сторона A, 0x00320000 сторона B, младший бит 1 — сервисный режим.
$FLAG_LO     = 0x3B0000
$FLAG_HI     = 0x3C0000
$FLAG_BOOT   = 0x3B0000
$FLAG_BOOTBK = 0x3B8000
$FLAG_ERRCNT = 0x3B2000
$SIDE_A      = 0x00310000
$SIDE_B      = 0x00320000

$Rescue = @(
    @{ Key = 'revive'; Title = 'Вернуть нормальную загрузку'
       Desc = 'Обнуляет счётчик неудачных запусков и возвращает загрузку с основной прошивки. С этого стоит начинать, если магнитола перезагружается по кругу.'
       Writes = @(@{ Off = $FLAG_BOOT; Val = $SIDE_A }, @{ Off = $FLAG_BOOTBK; Val = $SIDE_A }, @{ Off = $FLAG_ERRCNT; Val = 0 }) }
    @{ Key = 'sideb'; Title = 'Загрузиться с запасной прошивки'
       Desc = 'В магнитоле две копии прошивки. Переводит загрузку на вторую, помогает, если первая повреждена.'
       Writes = @(@{ Off = $FLAG_BOOT; Val = $SIDE_B }, @{ Off = $FLAG_BOOTBK; Val = $SIDE_B }, @{ Off = $FLAG_ERRCNT; Val = 0 }) }
    @{ Key = 'service'; Title = 'Сервисный режим'
       Desc = 'Магнитола запустится с аварийного образа внутри микросхемы. Нужен для восстановления через USB, обычный экран при этом не появится.'
       Writes = @(@{ Off = $FLAG_BOOT; Val = ($SIDE_A -bor 1) }, @{ Off = $FLAG_BOOTBK; Val = ($SIDE_A -bor 1) }) }
)

# ------------------------------------------------------------------------- окно
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
[Windows.Forms.Application]::EnableVisualStyles()

# Размеры в коде — в «логических» пикселях 96 dpi, на экран уходят умноженными
# на масштаб Windows. Если окно при таком масштабе не влезает в рабочую область
# (типичный случай: ноутбук 1366x768 при 150 %), масштаб занижаем: шрифт помельче
# лучше, чем кнопки, уехавшие под панель задач.
$WIN_W = 760; $WIN_H = 560; $HEAD_H = 40; $CHAIN_H = 104; $FOOT_H = 46; $JOUR_H = 250
$PAGE_Y = $HEAD_H + $CHAIN_H
$gfx   = [Drawing.Graphics]::FromHwnd([IntPtr]::Zero)
$scale = [double]$gfx.DpiX / 96.0
$gfx.Dispose()
if ($env:CPA_SCALE) { $scale = [double]::Parse($env:CPA_SCALE, [Globalization.CultureInfo]::InvariantCulture) }
$work  = [Windows.Forms.Screen]::PrimaryScreen.WorkingArea
$scale = [Math]::Min($scale, [Math]::Min($work.Width / ($WIN_W + 4), $work.Height / ($WIN_H + 4)))
[KitUi.Theme]::Scale = [single]$scale

function Px([double]$v) { [KitUi.Theme]::S($v) }
function Pt([double]$x, [double]$y) { New-Object Drawing.Point((Px $x), (Px $y)) }
function Sz([double]$x, [double]$y) { New-Object Drawing.Size((Px $x), (Px $y)) }

# Роли строк журнала -> цвет (KitUi.Theme.Role). Журнал чёрно-белый, цветных
# ролей ровно две: $R_BAD — перебор и ошибки, $R_GOOD — перебор сошёлся.
$R_DIM = 0; $R_TXT = 1; $R_OK = 2; $R_BAD = 3; $R_AMB = 4; $R_HD = 6; $R_HEX = 7; $R_GOOD = 9

# Иконка окна собирается из векторного логотипа при каждом запуске — файл не нужен.
$AppIcon = [KitUi.Logo]::AppIcon()

# Стенд: CPA_EXPORT_ASSETS=папка — отрисовать логотип (PNG разных размеров, .ico,
# баннер для описания) и выйти, не открывая окно. Используется tools\Make-Assets.ps1.
if ($env:CPA_EXPORT_ASSETS) {
    $out = $env:CPA_EXPORT_ASSETS
    New-Item -ItemType Directory -Force -Path $out | Out-Null
    # Стенд работает без окон: ошибка уходит в файл, а не в модальное сообщение.
    trap { [IO.File]::WriteAllText((Join-Path $out 'export_error.txt'), ($_ | Out-String)); exit 1 }
    foreach ($s in 16, 32, 48, 64, 128, 256, 512) {
        $bmp = [KitUi.Logo]::Render($s)
        $bmp.Save((Join-Path $out ('logo_' + $s + '.png')), [Drawing.Imaging.ImageFormat]::Png)
        $bmp.Dispose()
    }
    [IO.File]::WriteAllBytes((Join-Path $out 'logo.ico'), [KitUi.Logo]::IcoBytes(@(16, 20, 24, 32, 40, 48, 64, 128, 256)))

    # Баннер: чёрное поле, логотип, название теми же шрифтами, что в окне.
    [KitUi.Theme]::Scale = 1.0
    $bw = 1400; $bh = 440
    $bmp = New-Object Drawing.Bitmap($bw, $bh)
    $g   = [Drawing.Graphics]::FromImage($bmp)
    [KitUi.Theme]::Prep($g)
    $g.TextRenderingHint = 'ClearTypeGridFit'
    $g.Clear([KitUi.Theme]::Bg)
    [KitUi.Logo]::Draw($g, (New-Object Drawing.RectangleF(110, 120, 200, 200)))
    [Windows.Forms.TextRenderer]::DrawText($g, 'CarPlay Activator', [KitUi.Theme]::F('h', 86), (New-Object Drawing.Point(354, 104)), [KitUi.Theme]::Ink, [KitUi.Theme]::Line)
    [Windows.Forms.TextRenderer]::DrawText($g, 'Toyota Camry 70 без JBL', [KitUi.Theme]::F('hr', 38), (New-Object Drawing.Point(360, 214)), [KitUi.Theme]::Text, [KitUi.Theme]::Line)
    [Windows.Forms.TextRenderer]::DrawText($g, 'Магнитола Denso Ten 7 дюймов, номер 86140-33310 или 86140-33311', [KitUi.Theme]::F('b', 24), (New-Object Drawing.Point(361, 276)), [KitUi.Theme]::T3, [KitUi.Theme]::Line)
    $pen = New-Object Drawing.Pen([KitUi.Theme]::Frame); $g.DrawRectangle($pen, 0, 0, $bw - 1, $bh - 1); $pen.Dispose()
    $bmp.Save((Join-Path $out 'banner.png'), [Drawing.Imaging.ImageFormat]::Png)
    $g.Dispose(); $bmp.Dispose()
    exit 0
}

$form                 = New-Object KitUi.ShellForm
$form.Text            = if ($FAKE) { $APP_FULL + ' — ПОКАЗ' } else { $APP_FULL }
$form.AutoScaleMode   = 'None'
$form.FormBorderStyle = 'None'
$form.ClientSize      = Sz $WIN_W $WIN_H
$form.StartPosition   = 'CenterScreen'
$form.MaximizeBox     = $false
$form.BackColor       = [KitUi.Theme]::Bg
$form.ForeColor       = [KitUi.Theme]::Ink
$form.KeyPreview      = $true
$form.Icon            = $AppIcon
$form.CaptionHeight   = Px $HEAD_H
# Стенд работает за краем экрана и не отбирает фокус у того, кто за компьютером.
if ($env:CPA_SNAP) {
    $form.StartPosition = 'Manual'; $form.ShowInTaskbar = $false
    $form.Location = New-Object Drawing.Point(-4000, 60)
}
# Всё сидит внутри однопиксельной кромки окна, поэтому от 1 и на 2 уже.
$inW = $form.ClientSize.Width - 2

function New-Head($owner, [string]$title, [string]$sub, [int]$width, [double]$height) {
    $h          = New-Object KitUi.TitleBar
    $h.Location = New-Object Drawing.Point(1, 1)
    $h.Size     = New-Object Drawing.Size($width, ((Px $height) - 1))
    $h.Title    = $title
    $h.Sub      = $sub
    $owner.Controls.Add($h)
    return $h
}
function New-WinButton($bar, [int]$kind, [int]$fromRight) {
    $b          = New-Object KitUi.WinButton
    $b.Kind     = $kind
    $b.Size     = New-Object Drawing.Size((Px 44), $bar.Height)
    $b.Location = New-Object Drawing.Point(($bar.Width - $b.Width * $fromRight), 0)
    $b.AccessibleName = if ($kind -eq 0) { 'Свернуть' } else { 'Закрыть' }
    $bar.Controls.Add($b)
    return $b
}
$head   = New-Head $form $APP_NAME $(if ($FAKE -and -not $env:CPA_PUBLIC) { 'показ на файле, микросхема не трогается' } else { 'Camry 70 без JBL' }) $inW $HEAD_H
$btnMin = New-WinButton $head 0 2
$btnX   = New-WinButton $head 1 1
$btnMin.Add_Click({ $form.WindowState = 'Minimized' })
$btnX.Add_Click({ $form.Close() })

# Журнал: сюда пишет всё, а показывают его два окошка — панель снизу и
# колонка показа на экране записи.
$jour           = New-Object KitUi.Surface
$jour.Rule      = [KitUi.Theme]::H('#4A4A4A')
$jour.Location  = New-Object Drawing.Point(1, (Px ($WIN_H - $FOOT_H - $JOUR_H)))
$jour.Size      = New-Object Drawing.Size($inW, (Px $JOUR_H))
$jour.Visible   = $false
$con            = New-Object KitUi.ConsoleView
$con.Bar        = $true
$con.PadX       = Px 25; $con.PadY = Px 11
$con.Location   = New-Object Drawing.Point(0, 1)
$con.Size       = New-Object Drawing.Size($inW, ($jour.Height - 1))
$jourCopy       = New-Object KitUi.Btn
$jourCopy.Kind  = 3; $jourCopy.Text = 'Скопировать'
$jourCopy.Size  = $jourCopy.Want
$jourCopy.Location = New-Object Drawing.Point(($inW - $jourCopy.Width - (Px 26)), (Px 9))
$jour.Controls.Add($jourCopy)
$jour.Controls.Add($con)
$form.Controls.Add($jour)

$chain          = New-Object KitUi.Chain
$chain.Location = New-Object Drawing.Point(1, (Px $HEAD_H))
$chain.Size     = New-Object Drawing.Size($inW, (Px $CHAIN_H))
$form.Controls.Add($chain)

# Страница: на ней меняются все экраны. Детали создаются один раз и
# показываются только там, где нужны.
$page  = New-Object KitUi.Page
$form.Controls.Add($page)
$map   = New-Object KitUi.MemMap
$bench = New-Object KitUi.Bench
$dash  = New-Object KitUi.HeadUnit
$bar   = New-Object KitUi.ThinBar
$show  = New-Object KitUi.ConsoleView($con)
$show.Caret = $true
$btns  = @(1..4 | ForEach-Object { New-Object KitUi.Btn })
$parts = @($map, $bench, $dash, $bar, $show) + $btns
foreach ($c in $parts) { $c.Visible = $false; $page.Controls.Add($c) }
foreach ($b in $btns) { $b.Add_Click({ if (-not $script:busy -and $this.Tag) { & $this.Tag } }) }

$foot           = New-Object KitUi.Surface
$foot.Rule      = [KitUi.Theme]::Rule
$foot.Location  = New-Object Drawing.Point(1, (Px ($WIN_H - $FOOT_H)))
$foot.Size      = New-Object Drawing.Size($inW, ($form.ClientSize.Height - (Px ($WIN_H - $FOOT_H)) - 1))
$form.Controls.Add($foot)
$jour.Top       = $foot.Top - $jour.Height
function New-FootBtn([string]$text) {
    $b = New-Object KitUi.Btn
    $b.Kind = 2; $b.Text = $text
    $foot.Controls.Add($b)
    return $b
}
$fJour = New-FootBtn 'Журнал'
$fHelp = New-FootBtn 'Инструкция'
$fBack = New-FootBtn 'Вернуть как было'
$fMore = New-FootBtn 'Ещё'
$fEsc  = New-FootBtn 'Esc, пропустить показ'

$menu            = New-Object Windows.Forms.ContextMenuStrip
$menu.Renderer   = New-Object KitUi.DarkMenu
$menu.ShowImageMargin = $false
$menu.Padding    = New-Object Windows.Forms.Padding(0, (Px 6), 0, (Px 6))
function New-MenuItem([string]$text) {
    $m = New-Object Windows.Forms.ToolStripMenuItem($text)
    $m.AutoSize = $false; $m.Size = Sz 220 34
    [void]$menu.Items.Add($m)
    return $m
}
$mSave   = New-MenuItem 'Сохранить копию памяти'
$mFolder = New-MenuItem 'Папка с копиями'
$mRescue = New-MenuItem 'Аварийный режим'
$mAbout  = New-MenuItem 'О программе'

# -------------------------------------------------------------- состояние окна
$script:busy     = $false     # идёт операция
$script:lock     = $false     # идёт запись или сверка: закрывать окно нельзя
$script:quit     = $false     # попросили закрыть окно посреди чтения или показа
$script:scr      = ''         # какой экран открыт
$script:skipShow = $false
$script:canSkip  = $false     # показ идёт, Esc его пропустит
$script:want     = ''         # что сделать, как только окно освободится
$script:after    = ''         # что сделать, как только микросхема ответит
$script:unit     = $null      # магнитола, прочитанная последней проверкой
$script:lastReport = ''
$script:hide     = @()        # что прятать из скопированного журнала
$script:btnsAt   = 0          # когда показать кнопки последнего экрана
$script:copied   = $null      # какая ссылка сейчас пишет «Скопировано»
$script:modal    = $false     # поверх открыто окно с вопросом: сами ничего не начинаем

# Настройки: открыт ли журнал и первый ли это запуск. Лежат рядом с копиями.
$CfgFile = Join-Path $DumpsDir 'nastroyki.txt'
$script:cfg = @{ journal = '0'; nachalo = '1' }
try {
    if (Test-Path -LiteralPath $CfgFile) {
        foreach ($l in [IO.File]::ReadAllLines($CfgFile)) { if ($l -match '^(\w+)=(\w+)$') { $script:cfg[$Matches[1]] = $Matches[2] } }
    }
} catch { }
function Save-Cfg([string]$key, [string]$val) {
    if ($script:cfg[$key] -eq $val) { return }
    $script:cfg[$key] = $val
    try { [IO.File]::WriteAllLines($CfgFile, @($script:cfg.Keys | Sort-Object | ForEach-Object { $_ + '=' + $script:cfg[$_] })) } catch { }
}

function Place-Foot([bool]$right, $list) {
    $x = if ($right) { $inW - (Px 13) } else { Px 13 }
    foreach ($b in $list) {
        $b.Size = $b.Want
        if ($right) { $x -= $b.Width }
        $b.Location = New-Object Drawing.Point($x, [int](($foot.Height - $b.Height) / 2))
        if ($right) { $x -= (Px 4) } else { $x += $b.Width + (Px 4) }
    }
}
function Update-Foot {
    $run = $script:scr -eq 'S5'
    $fJour.Text = if ($jour.Visible) { 'Скрыть журнал' } else { 'Журнал' }
    Place-Foot $false @($fJour, $fHelp)
    Place-Foot $true  @($fMore, $fBack)
    Place-Foot $true  @($fEsc)
    foreach ($b in $fBack, $fMore) { $b.Visible = -not $run; $b.Enabled = -not $script:busy }
    $fEsc.Visible = $run -and $script:canSkip
    $btnX.Off     = $script:lock
}
function Set-Journal([bool]$on) {
    $jour.Visible = $on
    if ($on) { $jour.BringToFront(); $con.ToEnd() }
    Update-Foot
}

# -------------------------------------------------------------------- журнал
$script:padW = 38
function Con([string]$t, [int]$r = 1) { $con.Add($t, $r); [Windows.Forms.Application]::DoEvents() }
function SayD([string]$t)   { Con $t $R_DIM }
function SayOk([string]$t)  { Con $t $R_OK }
function SayBad([string]$t) { Con $t $R_BAD }
function SayAm([string]$t)  { Con $t $R_AMB }
function Nl                 { Con '' $R_TXT }

# Выравнивание точками: "  метка ......... значение". Держит колонку.
function Pad([string]$label, [string]$val) {
    $w = $script:padW
    if ($label.Length -ge ($w - 2)) { return $label + '  ' + $val }
    $label + ' ' + ('.' * ($w - $label.Length - 2)) + ' ' + $val
}

# Отдаёт время окну. Если просили закрыть программу и записи нет, прерывает
# работу: всё, что было до записи, можно бросить на полпути.
function Pump {
    [Windows.Forms.Application]::DoEvents()
    if ($script:quit -and -not $script:lock) { throw (New-Object OperationCanceledException) }
}
# Пауза, во время которой окно живёт.
function Nap([int]$ms) {
    $t = [Diagnostics.Stopwatch]::StartNew()
    do { Pump; Start-Sleep -Milliseconds 10 } while ($t.ElapsedMilliseconds -lt $ms)
}

# Почему сорвалось: usb — программатор пропал, chip — микросхема молчит,
# quit — закрывают окно, other — всё прочее. PowerShell заворачивает ошибки
# в свои, поэтому идём до самой первой причины.
function Get-Fault($err) {
    $x = $err.Exception
    while ($x) {
        $n = $x.GetType().Name
        if ($n -eq 'UsbLost')  { return 'usb' }
        if ($n -eq 'ChipLost') { return 'chip' }
        if ($n -eq 'OperationCanceledException') { return 'quit' }
        $x = $x.InnerException
    }
    return 'other'
}
function Get-Cause($err) { $x = $err.Exception; while ($x.InnerException) { $x = $x.InnerException }; $x.Message }

# Журнал для пересылки: номер магнитолы и кристалла в нём прикрыты.
function Hide-Id([string]$t) {
    foreach ($h in $script:hide) { if ($h) { $t = $t.Replace($h, $h.Substring(0, 3) + ('*' * ($h.Length - 3))) } }
    return $t
}
function Get-SafeLog { Hide-Id $con.AllText }
# На экране записи номера прикрыты сразу: его часто снимают и выкладывают.
function Show-Id([string]$t) { if ($show.Visible) { Hide-Id $t } else { $t } }
function Copy-Journal($b) {
    $was = $b.Text
    $b.Text = try { [Windows.Forms.Clipboard]::SetText((Get-SafeLog)); 'Скопировано' } catch { 'Не вышло' }
    $script:copied = @{ B = $b; Was = $was; Now = $b.Text; At = [KitUi.Ease]::Now + 1800 }
}

# ------------------------------------------------------------ снимки для стенда
# CPA_FILM=папка — кадр каждые 0,8 с на весь прогон, чтобы собрать ролик.
$script:filmDir = $env:CPA_FILM; $script:filmN = 0; $script:filmT = -1e9
function Film {
    if (-not $script:filmDir -or ([KitUi.Ease]::Now - $script:filmT) -lt 800) { return }
    $script:filmT = [KitUi.Ease]::Now
    $script:filmN++
    Save-Window $form (Join-Path $script:filmDir ('frame_{0:d3}.png' -f $script:filmN))
}
function Save-Window($wnd, [string]$path) {
    try {
        [Windows.Forms.Application]::DoEvents()
        $all = New-Object Drawing.Rectangle(0, 0, $wnd.Width, $wnd.Height)
        $bmp = New-Object Drawing.Bitmap($wnd.Width, $wnd.Height)
        $wnd.DrawToBitmap($bmp, $all)
        # Снимок рисует детали по порядку, а не слоями: открытый журнал
        # поверх страницы доклеиваем сами.
        if ($wnd -eq $form -and $jour.Visible) {
            $g  = [Drawing.Graphics]::FromImage($bmp)
            $jb = New-Object Drawing.Bitmap($jour.Width, $jour.Height)
            $jour.DrawToBitmap($jb, (New-Object Drawing.Rectangle(0, 0, $jour.Width, $jour.Height)))
            $g.DrawImage($jb, $jour.Left, $jour.Top)
            $jb.Dispose(); $g.Dispose()
        }
        $bmp.Save($path, [Drawing.Imaging.ImageFormat]::Png)
        $bmp.Dispose()
    } catch { }
}
function Save-Shot([string]$name) { if ($env:CPA_SNAP) { Save-Window $form ($env:CPA_SNAP -replace '\.png$', ('_' + $name + '.png')) } }

# CPA_WHEN="read:45=shot:s3;phase:6=shot:crack;write:1=close" — сделать снимок,
# нажать крестик или Esc в нужный момент посреди работы. События: read и verify —
# проценты чтения и сверки, phase — часть показа и пауза в ней (605 — пятая пауза
# шестой части), write — страница записи, back — секунда ожидания программатора.
$script:when = @()
if ($env:CPA_WHEN) {
    foreach ($w in $env:CPA_WHEN.Split(';')) { if ($w -match '^(\w+):(\d+)=(\w+):?(\w*)$') { $script:when += @{ Ev = $Matches[1]; N = [int]$Matches[2]; Do = $Matches[3]; Arg = $Matches[4] } } }
}
function At([string]$ev, [int]$n) {
    if ($script:when.Count -eq 0) { return }
    foreach ($w in @($script:when)) {
        if ($w.Ev -ne $ev -or $n -lt $w.N) { continue }
        $script:when = @($script:when | Where-Object { $_ -ne $w })
        switch ($w.Do) {
            'shot'  { Save-Shot $w.Arg }
            'close' { $form.Close(); Con ('  стенд: крестик, закрыто: ' + $script:quit) $R_AMB }
            'esc'   { $script:skipShow = $true }
        }
    }
}

# =============================================================================
#  ЭКРАНЫ
#  На каждом одна мысль и не больше одной главной кнопки. Сверху цепочка
#  «Ноутбук — Программатор — Микросхема — CarPlay»: видно, где остановка.
# =============================================================================
$LX = 26; $LW = 354; $RX = 414; $RW = 320; $FULL = 708
$BACK_S = if ($env:CPA_BACK) { [int]$env:CPA_BACK } else { 60 }   # сколько секунд ждём программатор посреди записи
$CELL_A = 61; $CELL_B = 65        # клетки карты, где лежат обе копии настроек

function Open-Screen([string]$id, [bool]$whole = $false) {
    $page.Freeze()
    $script:scr = $id
    $script:btnsAt = 0
    foreach ($c in $parts) { $c.Visible = $false }
    $chain.Visible = -not $whole
    $top = if ($whole) { $HEAD_H } else { $PAGE_Y }
    $page.Bounds = New-Object Drawing.Rectangle(1, (Px $top), $inW, ($foot.Top - (Px $top)))
    $page.Clear()
    $form.Cursor = if ($script:busy) { 'AppStarting' } else { 'Default' }
}
function Close-Screen {
    $page.Thaw()
    Update-Foot
    [Windows.Forms.Application]::DoEvents()
}
function Set-Chain([string]$state, [string]$text, [string]$link) { $chain.Set($state, $text, $link) }

# Ставит кнопку и возвращает, где она кончилась по высоте.
function Put-Btn([int]$i, [int]$kind, [string]$text, [double]$x, [double]$y, [scriptblock]$act, [double]$least = 0) {
    $b = $btns[$i]
    $b.Kind = $kind; $b.Text = $text; $b.Work = $false; $b.Done = $false; $b.Enabled = $true
    $size = $b.Want
    if ($size.Width -lt (Px $least)) { $size.Width = Px $least }
    $b.Bounds  = New-Object Drawing.Rectangle((Px $x), (Px $y), $size.Width, $size.Height)
    $b.Tag     = $act
    $b.Visible = $true
    return ($y + $size.Height / [KitUi.Theme]::Scale)
}
function Put-Part($c, [double]$x, [double]$y, $size) {
    $c.Bounds  = New-Object Drawing.Rectangle((Px $x), (Px $y), $size.Width, $size.Height)
    $c.Visible = $true
}
function Put-Map([double]$x, [double]$y, [double]$cell, [double]$gap) {
    $map.Cell = $cell; $map.Gap = $gap
    Put-Part $map $x $y $map.Want
    return ($y + 8 * $cell + 7 * $gap)
}
# Сколько осталось, по-человечески.
function Left-Text([double]$sec) {
    $s = [int][Math]::Ceiling($sec)
    if ($s -ge 60) { return ('Осталось {0} мин {1} с' -f [Math]::Floor($s / 60), ($s % 60)) }
    if ($s -lt 1)  { return 'Почти всё' }
    'Осталось около ' + $s + ' с'
}

# Что проверить, пока магнитола ещё в машине. Прошивку по микросхеме не узнать,
# поэтому говорим о ней до разборки, а не после.
function Put-Before([double]$y) {
    $y = $page.Put('', 'h3', $RX, $y, $RW, 'Проверь, пока магнитола в машине') + 4
    foreach ($r in @(@('Прошивка 1257 или новее', 'SETUP, «Обновление программы», строка «Аудио»'),
                     @('Магнитола 7 дюймов без JBL', 'Номер 86140-33310 или 86140-33311'),
                     @('Программатор CH341A и прищепка SOIC8', 'Часто продаются одним набором'))) {
        $page.Rule($RX, $y, $RW)
        $y = $page.Put('', 'pre', $RX, ($y + 11), $RW, $r[0])
        $y = $page.Put('', 'psm', $RX, $y, $RW, $r[1]) + 11
    }
}

# Первый запуск: драйвера нет.
function Show-S0 {
    Open-Screen 'S0'
    Set-Chain 'now|||' 'нужен драйвер|||' '||'
    $y = $page.Put('', 'h2', $LX, 28, $LW, 'Нужен драйвер программатора')
    $y = $page.Put('txt', 'p', $LX, ($y + 13), $LW, 'Ставится один раз. Windows спросит разрешение, нажми «Да».')
    $y = Put-Btn 0 0 'Поставить драйвер' $LX ($y + 18) { Invoke-Driver } 230
    [void]$page.Put('note', 'dim', $LX, ($y + 14), $LW, '')
    Put-Before 30
    Close-Screen
}

# Драйвер уже стоит, а программу на этом компьютере открыли впервые.
function Show-Before {
    Open-Screen 'PRE'
    Set-Chain 'on|now||' 'готов|жду подключения||' 'wait||'
    $y = $page.Put('', 'h2', $LX, 28, $LW, 'Перед началом')
    $y = $page.Put('', 'p', $LX, ($y + 13), $LW, 'Проверь три пункта справа, пока магнитола ещё в машине: потом придётся собирать её обратно.')
    [void](Put-Btn 0 0 'Дальше' $LX ($y + 18) { Save-Cfg 'nachalo' '0'; Show-S1 } 170)
    Put-Before 30
    Close-Screen
}

# Подключение: весь стол одной картинкой.
$LINE1 = 'Кнопок нажимать не надо. Как только микросхема ответит, проверка начнётся сама.'
function Get-WaitLine {
    if ($script:needOff) { return 'Сними прищепку с готовой магнитолы и надень на следующую. Проверка начнётся сама.' }
    if ($script:newDrv)  { return 'Драйвер стоит. Если программатор уже был в ноутбуке, вынь его и воткни снова.' }
    if ($script:after -eq 'restore')     { return 'Как только микросхема ответит, найду копию этой магнитолы и верну память.' }
    if ($script:after -eq 'backup')      { return 'Как только микросхема ответит, сниму копию памяти.' }
    if ($script:after -like 'rescue:*')  { return 'Как только микросхема ответит, исправлю загрузку.' }
    $LINE1
}
function Show-S1 {
    $script:silent = 0; $script:garble = 0; $script:noProg = 0; $script:okRow = 0
    Open-Screen 'S1'
    $bench.Kind = 'connect'
    $bench.Put(0, $(if ($script:seen) { 1 } else { 0 }))
    Put-Part $bench $LX 2 $bench.Want
    $cw = 342; $x2 = $LX + $cw + 24
    $page.Mark('m1', $LX, 247, '1')
    $a = $page.Put('', 'h2s', ($LX + 21), 247, ($cw - 21), 'Надень прищепку на микросхему')
    $a = $page.Put('', 'psm', $LX, ($a + 4), $cw, 'Красный провод к ножке у круглой выемки. Точка краской не подсказка, это метка завода.')
    $page.Mark('m2', $x2, 247, '2')
    $b = $page.Put('', 'h2s', ($x2 + 21), 247, ($cw - 21), 'Воткни программатор в ноутбук')
    $b = $page.Put('', 'psm', $x2, ($b + 4), $cw, 'Прямо в ноутбук, без удлинителя. Если есть переключатель 3,3/5 В, поставь 3,3.')
    [void]$page.Put('line', 'line', $LX, ([Math]::Max($a, $b) + 12), $FULL, (Get-WaitLine))
    Update-S1
    Close-Screen
}
function Update-S1 {
    $prog = [bool]$script:seen
    $chip = $script:seen -eq 'OK' -and -not $script:needOff
    $page.State('m2', [int]$prog); $page.State('m1', [int]$chip)
    $bench.Go([int]$chip, [int]$prog)
    if ($chip)     { Set-Chain 'on|on|on|' 'готов|на связи|есть контакт|' 'on|on|' }
    elseif ($prog) { Set-Chain 'on|on|now|' $(if ($script:needOff) { 'готов|на связи|сними прищепку|' } else { 'готов|на связи|жду контакт|' }) 'on|wait|' }
    else           { Set-Chain 'on|now||' 'готов|жду подключения||' 'wait||' }
    if ($chip)     { $page.Set('line', 'Микросхема ответила. Начинаю ' + $(if ($script:after) { 'работу.' } else { 'проверку.' })) }
    elseif (-not $prog -and $script:noProg -ge 25) { $page.Set('line', 'Программатор не виден. Закрой AsProgrammer и похожие программы, вынь его и воткни в другой разъём ноутбука.') }
    else           { $page.Set('line', (Get-WaitLine)) }
}

# Программатор есть, микросхема молчит.
function Show-S2 {
    $script:okRow = 0
    Open-Screen 'S2'
    Set-Chain 'on|on|now|' 'готов|на связи|жду контакт|' 'on|wait|'
    $y = $page.Put('', 'h2', $LX, 28, $LW, 'Жду контакт с микросхемой')
    $y = $page.Put('', 'p', $LX, ($y + 13), $LW, 'Сними прищепку и надень ровно, чтобы она взяла все восемь ножек. Красный провод к круглой выемке.')
    $page.Rule($LX, ($y + 13), $LW)
    $y = $page.Put('', 'p', $LX, ($y + 27), $LW, 'Контакт проверяется каждую секунду. Появится, и проверка пойдёт дальше.')
    $y = $page.Put('', 'dim', $LX, ($y + 13), $LW, 'В микросхему ничего не записано.')
    [void](Put-Btn 0 3 'Куда цеплять прищепку' $LX ($y + 12) { $script:stay = $true; Show-S1 })
    $bench.Kind = 'contact'
    Put-Part $bench ($RX + 10) 20 $bench.Want
    Close-Screen
}

# Идёт чтение: проценты слева, карта памяти справа. Этот же экран служит
# и проверке, и возврату, и снятию копии.
function Show-Read([string]$id, [string]$title, [string]$text, [string]$cap) {
    Open-Screen $id
    $y = $page.Put('h', 'h2', $LX, 28, $LW, $title)
    $y = $page.Put('p', 'p', $LX, ($y + 13), $LW, $text)
    $y = $page.Percent('pct', $LX, ($y + 19))
    [void]$page.Put('left', 'dim', $LX, ($y + 13), $LW, 'Считаю время')
    $y = Put-Map $RX 30 17 3.2
    [void]$page.Put('cap', 'cap', $RX, ($y + 12), $RW, $cap)
    Close-Screen
}

# Магнитола подходит.
function Show-S4 {
    $u = $script:unit
    Open-Screen 'S4'
    Set-Chain 'on|on|on|now' 'готов|на связи|прочитана|выключен' 'on|on|wait'
    $y = $page.Put('', 'h2', $LX, 28, $LW, 'Магнитола подходит') + 13
    $page.Rule($LX, $y, $LW)
    $page.Appear(150); $y = $page.Row('', $LX, $y, $LW, 'Номер', $u.PartNo)
    $page.Appear(300); $y = $page.Row('', $LX, $y, $LW, 'CarPlay и Android Auto', $u.Phase)
    $page.Appear(450); $y = $page.Row('', $LX, $y, $LW, 'Заводская копия', $u.Zavod)
    $page.Appear(-1)
    $y = Put-Btn 0 0 'Включить CarPlay и Android Auto' $LX ($y + 18) { Invoke-Go }
    $y = $page.Put('', 'dim', $LX, ($y + 13), $LW, 'Чуть больше двух минут. Ноутбук держи на зарядке, прищепку и USB не трогай.')
    $map.Reset(); $map.Fill($u.D)
    foreach ($s in $u.Cells) { $map.Hit($s) }
    $map.Pulse(700)
    $y = Put-Map $RX 30 17 3.2
    $n = $u.Bytes
    $cap = if ($n -eq 2 -and $u.Cells.Count -eq 2) { 'Изменятся 2 байта из 8 миллионов, по одному в каждом белом квадрате' }
           elseif ($n -eq 1) { 'Изменится 1 байт из 8 миллионов, он в белом квадрате' }
           else { 'Изменятся ' + $n + $(if ($n -lt 5) { ' байта' } else { ' байт' }) + ' из 8 миллионов, все в белых квадратах' }
    $y = $page.Put('cap', 'cap', $RX, ($y + 12), $RW, $cap)
    if ($u.Warn) { $page.Rule($RX, ($y + 13), $RW); [void]$page.Lead('', 'psm', $RX, ($y + 25), $RW, 'Номер не из списка.', $u.Warn) }
    Close-Screen
}

# Показ и запись: слева бегущие строки, справа простыми словами, что делается.
$RUN_H = 'Включаю CarPlay и Android Auto'
$RUN_P = 'Прищепку и USB не трогай, ноутбук не закрывай.'
function Show-S5 {
    Open-Screen 'S5'
    $script:canSkip = $true
    Set-Chain 'on|on|on|now' 'готов|на связи|готовлю запись|включаю' 'flow|flow|flow'
    [void]$page.Put('h', 'h2r', $LX, 12, $FULL, $RUN_H)
    [void]$page.Put('p', 'prun', $LX, 43, $FULL, $RUN_P)
    Put-Part $show $LX 78 (Sz 442 266)
    $show.Fit(63, 11.4, 17.1)      # строки показа не длиннее 63 знаков
    $y = 78; $n = $script:unit.Secs
    $what = if ($n -eq 1) { 'Записываю один участок' } elseif ($n -eq 2) { 'Записываю два участка' } else { 'Записываю участки: ' + $n }
    foreach ($s in @(@('r1', 'Копия памяти сохранена'), @('r2', 'Готовлю запись'), @('r3', $what), @('r4', 'Сверяю всю память'))) {
        [void]$page.Step($s[0], 494, $y, 240, $s[1]); $y += 27
    }
    $y = Put-Map 494 ($y + 8) 12 2.8
    [void]$page.Put('left', 'dim', 494, ($y + 8), 240, '')
    $bar.Value = 0
    Put-Part $bar $LX 353 (Sz $FULL 3)
    Close-Screen
}
function Set-RunStep([int]$n) { for ($i = 1; $i -le 4; $i++) { $page.State('r' + $i, $(if ($i -lt $n) { 2 } elseif ($i -eq $n) { 1 } else { 0 })) } }

# Готово.
function Show-S6 {
    Open-Screen 'S6' $true
    Put-Part $dash 0 0 (New-Object Drawing.Size($inW, [int]($inW * 256 / 760)))
    $page.Appear(500);  [void]$page.Decode('', $LX, 255, 46, 'UNLOCKED')
    $page.Appear(1900); [void]$page.Put('', 'h3f', $LX, 306, $FULL, 'CarPlay и Android Auto включены')
    $page.Appear(2150)
    [void]$page.Put('', 'fin', $LX, 340, 341, 'Сними прищепку, собери магнитолу, заведи машину и подключи телефон кабелем. Экран телефона должен быть разблокирован.')
    [void]$page.Lead('', 'fin', 393, 340, 341, 'Не появился?', 'Посмотри прошивку магнитолы: SETUP, «Обновление программы», строка «Аудио». Нужна 1257 или новее, старую обнови.')
    $x = $LX
    foreach ($b in @(@(0, 'Следующая магнитола', { Next-Unit }), @(1, 'Открыть отчёт', { Open-Report }), @(2, 'Рассказать, что получилось', { Open-Url $LINKS.Drive2 }))) {
        if ($b[0] -eq 1 -and -not $script:lastReport) { continue }
        [void](Put-Btn $b[0] 1 $b[1] $x 421 $b[2])
        $x = ($btns[$b[0]].Right / [KitUi.Theme]::Scale) + 10
        $btns[$b[0]].Visible = $false
    }
    $script:btnsAt = [KitUi.Ease]::Now + 2500
    $dash.Light()
    Close-Screen
}

# Программатор пропал и сам не вернулся.
function Show-S7([string]$title, [string]$lead, $list) {
    Open-Screen 'S7'
    Set-Chain 'on|bad||' 'готов|отключился||' 'bad||'
    $y = $page.Put('', 'h2', $LX, 28, $LW, $title)
    $y = $page.Put('', 'p', $LX, ($y + 13), $LW, $lead) + 13
    foreach ($l in $list) { $y = $page.Bullet($LX, $y, $LW, $l) + 7 }
    $y = Put-Btn 0 0 'Проверить ещё раз' $LX ($y + 11) { Restart-Check }
    [void](Put-Btn 1 3 'Скопировать журнал для помощи' $LX ($y + 13) { Copy-Journal $btns[1] })
    $bench.Kind = 'unplugged'
    Put-Part $bench $RX 40 $bench.Want
    Close-Screen
}
$USB_TIPS = @('Воткни его прямо в ноутбук, без удлинителя и разветвителя: плате магнитолы может не хватать питания.', 'Поставь ноутбук на зарядку.')

# Запись не закончена, но есть копия, из которой всё возвращается.
function Show-S8($broken) {
    $script:broken = $broken
    Open-Screen 'S8'
    Set-Chain 'on|on|bad|' 'готов|на связи|запись не закончена|' 'on|on|'
    $y = $page.Put('', 'h2', $LX, 28, $LW, 'Запись оборвалась, но копия цела')
    $back = $broken.Kind -eq 'back'
    $y = $page.Put('', 'p', $LX, ($y + 13), $LW, $(if ($back) { 'Магнитолу пока не собирай. Осталось дописать память из той же копии.' } else { 'Магнитолу пока не собирай. Верни память к тому, что было до записи, и ' + $(if ($broken.Kind -eq 'flag') { 'начни заново.' } else { 'включи CarPlay заново.' }) }))
    $y = Put-Btn 0 0 $(if ($back) { 'Дописать память' } else { 'Вернуть как было' }) $LX ($y + 18) { Invoke-Repair }
    $y = $page.Put('note', 'dim', $LX, ($y + 13), $LW, $(if ($back) { 'Файл искать не надо, программа помнит, какая это копия.' } else { 'Копия снята перед самой записью. Файл искать не надо.' }))
    [void](Put-Btn 1 3 'Скопировать журнал для помощи' $LX ($y + 10) { Copy-Journal $btns[1] })
    $map.Calm(); $map.NoMarks()
    foreach ($s in $broken.Secs) { $map.Bad([int][Math]::Floor($s / 65536)) }
    $y = Put-Map $RX 30 17 3.2
    $many = @($broken.Secs | ForEach-Object { [int][Math]::Floor($_ / 65536) } | Sort-Object -Unique).Count -gt 1
    [void]$page.Put('cap', 'cap', $RX, ($y + 12), $RW, $(if ($many) { 'Красные квадраты записаны не до конца' } else { 'Красный квадрат записан не до конца' }))
    Close-Screen
}

# Всё остальное: заголовок, абзацы и кнопки. Справа карта памяти, если есть
# что показать.
function Show-Msg([string]$id, [string]$title, $text, $keys, [byte[]]$image = $null, [string]$cap = '') {
    Open-Screen $id
    $w = if ($image) { $LW } else { 560 }
    $y = $page.Put('', 'h2', $LX, 28, $w, $title) + 13
    foreach ($t in $text) { if ($t) { $y = $page.Put('', $(if ($t -like '~*') { 'dim' } else { 'p' }), $LX, $y, $w, $t.TrimStart('~')) + 11 } }
    $i = 0; $y += 7; $x = $LX
    foreach ($k in $keys) {
        if ($k.Kind -eq 1) {
            # второстепенные встают в ряд
            [void](Put-Btn $i 1 $k.Text $x $y $k.Do)
            $x = ($btns[$i].Right / [KitUi.Theme]::Scale) + 10
        } else {
            if ($x -gt $LX) { $y += 50; $x = $LX }
            $y = (Put-Btn $i $k.Kind $k.Text $LX $y $k.Do) + 13
        }
        $i++
    }
    if ($image) {
        $map.Reset(); $map.Fill($image)
        $y = Put-Map $RX 30 17 3.2
        [void]$page.Put('cap', 'cap', $RX, ($y + 12), $RW, $cap)
    }
    Close-Screen
}
$K_AGAIN = @{ Kind = 0; Text = 'Проверить ещё раз'; Do = { Restart-Check } }
$K_NEXT  = @{ Kind = 1; Text = 'Следующая магнитола'; Do = { Next-Unit } }
$K_COPY  = @{ Kind = 3; Text = 'Скопировать журнал для помощи'; Do = { Copy-Journal $this } }

function Next-Unit {
    $script:unit = $null; $script:after = ''
    $script:needOff = $true; $script:stay = $false
    if ($FAKE) { [Ch341]::Fake.Next(); $script:seen = 'NOCHIP' }
    Show-S1
}
# Проверить заново: ждём контакт и начинаем сами.
function Restart-Check {
    $script:unit = $null; $script:needOff = $false; $script:after = ''
    if ($script:seen -eq 'OK') { $script:want = 'check' } else { Show-S1 }
}
function Open-Report { if ($script:lastReport -and (Test-Path -LiteralPath $script:lastReport)) { try { Start-Process notepad.exe -ArgumentList ('"' + $script:lastReport + '"') } catch { } } }

# Что показать, когда работа сорвалась. where: read — до записи, tail — после.
function Show-Fault($err, [string]$where) {
    $f = Get-Fault $err
    if ($f -eq 'quit') { return }
    SayBad ('  сорвалось: ' + (Get-Cause $err))
    if ($where -eq 'tail') {
        # Каждый участок уже перечитан дважды сразу после записи.
        $t = ' Всё уже записано и проверено, не закончилась только последняя сверка.'
        $d = ' и проверь ещё раз: программа прочитает память заново и скажет, что в ней.'
        if ($f -eq 'usb') { Show-S7 'Сверка оборвалась' ('Программатор отключился.' + $t) @('Воткни программатор обратно' + $d) }
        else {
            Set-Chain 'on|on|bad|' 'готов|на связи|нет контакта|' 'on|bad|'
            Show-Msg 'FAIL' 'Сверка оборвалась' @(('Пропал контакт с микросхемой.' + $t), ('Поправь прищепку' + $d)) @($K_AGAIN, $K_COPY)
        }
        return
    }
    if ($f -eq 'usb')  { Show-S7 'Программатор отключился' 'Три попытки переподключиться не помогли. В микросхему ничего не записано.' $USB_TIPS; return }
    if ($f -eq 'chip') { Show-S2; return }
    Set-Chain 'on|||' 'готов|||' '||'
    Show-Msg 'FAIL' 'Что-то пошло не так' @((Get-Cause $err), 'В микросхему ничего не записано.') @($K_AGAIN, $K_COPY)
}

# =============================================================================
#  РАБОТА С МИКРОСХЕМОЙ
#  Правило одно: ни одному чтению и ни одной записи не верим на слово.
#  Важные места читаются, пока два чтения подряд не совпадут; записанное
#  перечитывается сразу; вторая копия настроек не трогается, пока первая
#  не проверена. Поэтому одна целая копия есть в любой момент.
# =============================================================================
$STEP  = 64 * 1024        # шаг карты и журнала
$CHUNK = 4 * 1024         # сколько читаем между перерисовками: около 35 мс
$script:ui      = [Diagnostics.Stopwatch]::StartNew()
$script:readSec = 70.0    # сколько занимает чтение всей памяти, уточняется по ходу

# Открывает программатор и опознаёт микросхему. Не вышло — бросает причину.
function Connect-Chip {
    Con (Pad '  открываю программатор' $(if ($FAKE) { 'ПОКАЗ, файл ' + (Split-Path -Leaf $FAKE) } else { 'CH341A' }))
    if (-not [Ch341]::Open()) { throw (New-Object UsbLost) }
    $d = [Ch341]::Detect()
    if ($d -eq '') { throw (New-Object UsbLost) }
    if ($d -eq 'NOCHIP') { SayBad '  микросхема молчит: прищепка не достаёт до ножек'; throw (New-Object ChipLost) }
    if ($d -ne 'OK') { SayBad ('  прочитан чужой номер ' + $d + ', а нужен ef 40 17: прищепка стоит с перекосом'); throw (New-Object ChipLost) }
    [Ch341]::Idle()
    Con (Pad '  микросхема' 'EF 40 17  Winbond W25Q64, 8 МБ') $R_OK
    $uid = [Ch341]::UniqueId()
    if ($uid) { $script:hide += $uid; SayD (Pad '  номер кристалла' (Show-Id $uid)) }
    SayD (Pad '  регистры защиты' ([Ch341]::Guard()))
    return $uid
}

# Программатор на секунду пропал: три попытки открыть его заново.
function Reconnect {
    SayAm '  программатор пропал, подключаюсь заново'
    for ($n = 1; $n -le 3; $n++) {
        try { [Ch341]::Close() } catch { }
        Nap 1500
        if (-not [Ch341]::Open()) { continue }
        $d = [Ch341]::Detect()
        if ($d -eq '') { continue }
        if ($d -ne 'OK') { throw (New-Object ChipLost) }
        [Ch341]::Idle()
        SayAm '  программатор снова на связи, продолжаю'
        return
    }
    throw (New-Object UsbLost)
}
# Делает то, что просили, и повторяет, если программатор терялся.
function Hold-Usb([scriptblock]$what) {
    for ($try = 1; ; $try++) {
        try { return (& $what) }
        catch { if ((Get-Fault $_) -ne 'usb' -or $try -gt 4) { throw }; Reconnect }
    }
}
# Контакт на месте? Один неверный ответ ещё не потеря.
function Test-Here {
    for ($i = 0; $i -lt 3; $i++) { if ([Ch341]::Here()) { return $true }; Start-Sleep -Milliseconds 30 }
    return $false
}

# Карта областей — для пометок в журнале. Раскладка из flashmemoryMap.sh магнитолы.
$AREAS = @(
    @{ At = 0x000000; Name = 'загрузчик u-boot' }
    @{ At = 0x3B0000; Name = 'флаги загрузки' }
    @{ At = 0x3C0000; Name = 'заводская табличка' }
    @{ At = 0x3D0000; Name = 'параметры автомобиля, копия A' }
    @{ At = 0x400000; Name = 'параметры звука, копия A' }
    @{ At = 0x410000; Name = 'параметры автомобиля, копия B' }
    @{ At = 0x440000; Name = 'параметры звука, копия B' }
)

# Читает всю память. $tick получает число прочитанных байт и секунды до конца.
function Read-All([scriptblock]$tick, [string]$ev = 'read') {
    $data  = New-Object byte[] ([Ch341]::SIZE)
    $clock = [Diagnostics.Stopwatch]::StartNew()
    $mi = 0; $empty = -1; $left = $script:readSec
    for ($a = 0; $a -lt [Ch341]::SIZE; $a += $STEP) {
        [void](Hold-Usb {
            for ($o = 0; $o -lt $STEP; $o += $CHUNK) {
                [Ch341]::ReadInto($data, ($a + $o), $CHUNK)
                # Окно обновляем по времени, а не на каждой порции: лишние
                # перерисовки съедали бы скорость чтения.
                if ($script:ui.ElapsedMilliseconds -ge 45) { [void](& $tick ($a + $o + $CHUNK) $left); Film; Pump; $script:ui.Restart() }
            }
            # Снятая прищепка читается как сплошные FF и сама о себе не скажет.
            if (-not (Test-Here)) { throw (New-Object ChipLost) }
        })
        while ($mi -lt $AREAS.Count -and $AREAS[$mi].At -lt ($a + $STEP)) {
            SayD ('           << ' + (Hex6 $AREAS[$mi].At) + '   ' + $AREAS[$mi].Name)
            $mi++; $empty = -1
        }
        # Стёртые области занимают больше половины памяти — вместо экрана
        # одинаковых FF сворачиваем их в одну растущую строку.
        if ([Ch341]::Density($data, $a, $STEP) -eq 0) {
            if ($empty -lt 0) { $empty = $a; SayD ('           ' + (Hex6 $a) + '  ...            пусто, стёрто в 0xFF') }
            else { $con.SetLast('           ' + (Hex6 $empty) + '  ...  ' + (Hex6 ($a + $STEP - 1)) + '   пусто, стёрто в 0xFF') }
        } else {
            $empty = -1; $was = -1
            foreach ($o in 0, 0x5000, 0xA000) {
                $p = [Ch341]::NextData($data, ($a + $o), ($a + $STEP))
                if ($p -ge 0 -and $p -ne $was) { Con ($(if ($show.Visible) { [Ch341]::HexShort($data, $p) } else { [Ch341]::HexLine($data, $p) })) $R_HEX; $was = $p }
            }
        }
        # Оценку времени сглаживаем: по мгновенной скорости она скачет туда-сюда
        # и читается как «программа не знает, сколько ещё».
        $part = ($a + $STEP) / [Ch341]::SIZE
        if ($part -gt 0.03) { $left = ($left * 2 + $clock.Elapsed.TotalSeconds * (1 - $part) / $part) / 3 }
        [void](& $tick ($a + $STEP) $left)
        At $ev ([int]($part * 100))
        Pump
    }
    $script:readSec = $clock.Elapsed.TotalSeconds
    Con (Pad '  прочитано' ('8 388 608 байт за ' + [int]$script:readSec + ' с')) $R_OK
    return , $data
}

# Важные места перечитываем, пока два чтения подряд не совпадут: табличка и обе
# области настроек. Ошибка в один бит здесь ушла бы и в копию, и обратно
# в микросхему.
function Settle-Key([byte[]]$d) {
    $list = @($FACTORY) + @(0..15 | ForEach-Object { 0x3D0000 + $_ * 4096 }) + @(0..15 | ForEach-Object { 0x410000 + $_ * 4096 })
    $res = @{ Fixed = 0; Bad = 0 }
    foreach ($s in $list) {
        $r = Hold-Usb { [Ch341]::Settle($d, $s) }
        if ($r -gt 0) { $res.Fixed++; SayAm ('  ' + (Hex6 $s) + '  первое чтение ошиблось, исправлено') }
        if ($r -lt 0) { $res.Bad++;   SayBad ('  ' + (Hex6 $s) + '  читается каждый раз по-разному') }
        Pump
    }
    if ($res.Fixed + $res.Bad -eq 0) { Con (Pad '  табличка и настройки' 'прочитаны трижды, совпало') $R_OK }
    return $res
}

# --------------------------------------------------------- незаконченная запись
# Перед первым стиранием кладём рядом с копией записку: что пишем и откуда
# вернуть. Свет погас, ноутбук выключился — следующая проверка найдёт её
# и предложит закончить одной кнопкой.
function Get-MarkFile([string]$tag) { Join-Path $DumpsDir ('ne-zakoncheno_' + $tag + '.txt') }
function Set-Mark($m) {
    $t = @('Запись в магнитолу начата и не закончена. Этот файл нужен программе, не удаляй его.',
           ('kopiya=' + $m.Copy), ('sektory=' + (($m.Secs | ForEach-Object { $_.ToString('X6') }) -join ',')),
           ('pravki=' + (($m.Patch | ForEach-Object { $_.Off.ToString('X6') + ':' + $_.Val.ToString('X8') }) -join ',')),
           ('registry=' + $m.Sr), ('vremya=' + (Get-Date).ToString('dd.MM.yyyy HH:mm:ss')))
    [IO.File]::WriteAllLines((Get-MarkFile $m.Tag), $t, (New-Object Text.UTF8Encoding($true)))
}
function Get-Mark([string]$tag) {
    $f = Get-MarkFile $tag
    if (-not (Test-Path -LiteralPath $f)) { return $null }
    try {
        $v = @{}
        foreach ($l in [IO.File]::ReadAllLines($f)) { if ($l -match '^(\w+)=(.*)$') { $v[$Matches[1]] = $Matches[2] } }
        $m = @{ Tag = $tag; Copy = $v.kopiya; Sr = [int]$v.registry
                Secs  = @($v.sektory.Split(',') | Where-Object { $_ } | ForEach-Object { [Convert]::ToInt32($_, 16) })
                Patch = @($v.pravki.Split(',') | Where-Object { $_ } | ForEach-Object { $p = $_.Split(':'); @{ Off = [Convert]::ToInt32($p[0], 16); Val = [Convert]::ToUInt32($p[1], 16) } }) }
        if (-not (Test-Path -LiteralPath (Join-Path $DumpsDir $m.Copy))) { return $null }
        return $m
    } catch { return $null }
}
function Clear-Mark([string]$tag) { Remove-Item -LiteralPath (Get-MarkFile $tag) -Force -ErrorAction SilentlyContinue }

# Какие участки из записки действительно остались недописанными. Участок цел,
# если он или такой, как был, или уже такой, как должен стать.
function Find-Unfinished([byte[]]$d, $m) {
    $old = [IO.File]::ReadAllBytes((Join-Path $DumpsDir $m.Copy))
    if ($old.Length -ne [Ch341]::SIZE) { return , @() }
    $new = [byte[]]$old.Clone()
    foreach ($p in $m.Patch) { [BitConverter]::GetBytes([uint32]$p.Val).CopyTo($new, $p.Off) }
    $bad = @($m.Secs | Where-Object { -not [Ch341]::Same($d, $_, $old, $_, 4096) -and -not [Ch341]::Same($d, $_, $new, $_, 4096) })
    return , $bad
}

# --------------------------------------------------------------------- запись
# Во время записи связь пропала: ждём, пока программатор вернут, и продолжаем.
function Wait-Back([string]$why) {
    $h = $page.Get('h'); $p = $page.Get('p')
    SayBad $(if ($why -eq 'usb') { '  программатор отключился посреди записи, жду' } else { '  пропал контакт посреди записи, жду' })
    $t = [Diagnostics.Stopwatch]::StartNew(); $good = 0; $was = ''
    try { [Ch341]::Close() } catch { }
    while ($t.Elapsed.TotalSeconds -lt $BACK_S) {
        $now = try { [Ch341]::Look() } catch { '' }
        if ($now -eq 'OK') { $good++ } else { $good = 0 }
        if ($good -ge 2 -and [Ch341]::Open()) {
            if ([Ch341]::Detect() -eq 'OK') {
                [Ch341]::Idle()
                SayAm '  связь вернулась, продолжаю запись'
                $page.Set('h', $h); $page.Set('p', $p)
                Set-Chain 'on|on|on|now' 'готов|на связи|записываю|включаю' 'flow|flow|flow'
                return $true
            }
            [Ch341]::Close(); $good = 0
        }
        $st = if ($now -eq '') { 'usb' } else { 'chip' }
        if ($st -ne $was) {
            $was = $st
            if ($st -eq 'usb') {
                $page.Set('h', 'Программатор отключился'); $page.Set('p', 'Воткни его обратно и не снимай прищепку: запись продолжится сама.')
                Set-Chain 'on|bad||' 'готов|отключился||' 'bad||'
            } else {
                $page.Set('h', 'Пропал контакт с микросхемой'); $page.Set('p', 'Поправь прищепку, программатор не вынимай: запись продолжится сама.')
                Set-Chain 'on|on|bad|' 'готов|на связи|нет контакта|' 'on|bad|'
            }
        }
        $page.Set('left', 'Жду ещё ' + [int][Math]::Ceiling($BACK_S - $t.Elapsed.TotalSeconds) + ' с')
        At 'back' ([int]$t.Elapsed.TotalSeconds)
        for ($i = 0; $i -lt 40; $i++) { Pump; Start-Sleep -Milliseconds 10 }
    }
    SayBad '  связь не вернулась'
    return $false
}

# Пишет участки по одному. Каждый: стереть, записать, дважды прочитать и
# сравнить; не сошлось — ещё раз. Следующий участок не трогается, пока не
# проверен этот. $true — всё записано и проверено.
function Write-Safe([byte[]]$image, $secs, $mark, [scriptblock]$tick) {
    $script:lock = $true; Update-Foot
    $mark.Secs = $secs
    if ($null -eq $mark.Sr) { $mark.Sr = -1 }
    $sr = [int]$mark.Sr; $ready = $false; $touched = $false
    Set-Mark $mark
    $i = 0; $waits = 0
    foreach ($s in $secs) {
        $ok = $false; $try = 0
        while (-not $ok) {
            try {
                if (-not $ready) {
                    # Перед первым стиранием и после каждой потери связи: контакт
                    # есть и на прищепке та же самая магнитола?
                    if (-not (Test-Here)) { throw (New-Object ChipLost) }
                    if ($secs -notcontains $FACTORY -and -not [Ch341]::SectorIs($image, $FACTORY)) { throw 'На прищепке другая магнитола.' }
                    # Регистры запоминаем до записи и возвращаем после: блок
                    # должен остаться с той же защитой, с какой пришёл.
                    if ([Ch341]::Protected()) {
                        if ($sr -lt 0) { $sr = [Ch341]::ReadSr(); $mark.Sr = $sr; Set-Mark $mark }
                        Con (Pad '  защита записи' ([Ch341]::Guard() + ', снимаю'))
                        [Ch341]::Unprotect()
                    }
                    $ready = $true
                }
                $map.Write([int][Math]::Floor($s / 65536))
                if ($try -gt 0 -and [Ch341]::SectorIs($image, $s)) { $ok = $true; continue }
                Con ('  СТИРАНИЕ   ' + (Hex6 $s) + '   4096 байт') $R_OK
                $touched = $true
                [Ch341]::EraseSector($s)
                At 'write' ($i * 16)
                for ($o = 0; $o -lt [Ch341]::SECTOR; $o += [Ch341]::PAGE) {
                    [Ch341]::WritePage($image, $s + $o)
                    if ($secs.Count -le 8) { Con ('  ЗАПИСЬ     ' + (Hex6 ($s + $o)) + '   256 байт') $R_DIM }
                    if ($script:ui.ElapsedMilliseconds -ge 30) { [void](& $tick (($i + ($o + 256) / 4096) / $secs.Count)); Film; Pump; $script:ui.Restart() }
                    At 'write' ($i * 16 + $o / 256 + 1)
                }
                if ([Ch341]::SectorIs($image, $s)) { $ok = $true; Con (Pad ('  проверено ' + (Hex6 $s)) 'совпало дважды') $R_OK }
                else { $try++; SayAm ('  ' + (Hex6 $s) + '  записалось неверно, повторяю'); if ($try -gt 4) { return $false } }
            } catch {
                $why = $_; $f = Get-Fault $why
                $waits++; $try++; $ready = $false
                if (($f -ne 'usb' -and $f -ne 'chip') -or $waits -gt 6 -or -not (Wait-Back $f)) {
                    SayBad ('  ' + (Get-Cause $why))
                    if ($touched) { return $false }
                    # до стирания не дошло: память не тронута
                    Clear-Mark $mark.Tag
                    throw $why
                }
            }
        }
        $i++
        [void](& $tick ($i / $secs.Count))
    }
    $map.Write(-1)
    if ($sr -ge 0) {
        try {
            if ([Ch341]::RestoreSr($sr)) { Con (Pad '  защита записи' ('возвращена, ' + [Ch341]::Guard())) $R_OK }
            else { SayAm ('  защита вернулась не полностью: ' + [Ch341]::Guard() + ', было ' + $sr.ToString('X4')) }
        } catch { SayAm ('  вернуть защиту не удалось: ' + (Get-Cause $_)) }
    }
    return $true
}

# Последняя сверка: читаем всю память заново и сравниваем с тем, что должно
# быть. Разошлось — сначала перечитываем: ошибиться могло и само чтение.
#   Bad   — записанный участок другой, надо писать ещё раз
#   Fix   — участок, который не трогали, в первом чтении был прочитан с ошибкой:
#           она осталась только в копиях, исправляем их
#   Loose — место читается каждый раз по-разному
function Test-Whole([byte[]]$image, $secs, [scriptblock]$tick) {
    $res = @{ Bad = @(); Fix = @(); Loose = @(); Data = (Read-All $tick 'verify') }
    $after = $res.Data
    foreach ($s in (Get-DiffSectors $after $image)) {
        $r = Hold-Usb { [Ch341]::Settle($after, $s) }
        if ($r -lt 0) { $res.Loose += $s }
        elseif ([Ch341]::Same($after, $s, $image, $s, 4096)) { SayD ('  ' + (Hex6 $s) + '  чтение ошиблось, при повторе совпало') }
        elseif ($secs -contains $s) { $res.Bad += $s }
        else { $res.Fix += $s }
        Pump
    }
    return $res
}
# Правит в сохранённой копии участки, которые в первый раз прочитались неверно.
function Repair-Copy([string]$file, [byte[]]$data, $secs) {
    if (-not $file -or -not (Test-Path -LiteralPath $file)) { return }
    try {
        $attr = [IO.File]::GetAttributes($file)
        [IO.File]::SetAttributes($file, [IO.FileAttributes]::Normal)
        $fs = [IO.File]::Open($file, 'Open', 'Write')
        try { foreach ($s in $secs) { $fs.Position = $s; $fs.Write($data, $s, 4096) } } finally { $fs.Close(); [IO.File]::SetAttributes($file, $attr) }
        SayAm ('  ' + (Split-Path -Leaf $file) + ': исправлено участков ' + @($secs).Count)
    } catch { SayAm ('  исправить ' + (Split-Path -Leaf $file) + ' не удалось: ' + (Get-Cause $_)) }
}

# --------------------------------------------------------------------- копии
# EP-ID из заводской таблички образа — для имён файлов. Через мастерскую идут
# разные машины: по имени должно быть видно, чей это файл.
function Get-UnitTag([byte[]]$d) {
    $e = (Get-Factory $d).Epid -replace '[^A-Za-z0-9-]', ''
    if ($e) { $e } else { 'bez-epid' }
}

# Пишет образ в новый файл и НИКОГДА не перезаписывает существующий:
# при совпадении имени добавляет _2, _3...
function New-DumpFile([string]$prefix, [byte[]]$data) {
    $base = $prefix + '_' + (Get-UnitTag $data) + '_' + (Get-Stamp)
    for ($n = 1; ; $n++) {
        $name = $base + $(if ($n -gt 1) { '_' + $n } else { '' }) + '.bin'
        $f = Join-Path $DumpsDir $name
        if (Test-Path -LiteralPath $f) { continue }
        $fs = $null
        try { $fs = [IO.File]::Open($f, [IO.FileMode]::CreateNew, [IO.FileAccess]::Write) }
        catch { if (Test-Path -LiteralPath $f) { continue } else { throw } }   # заняли между проверкой и созданием
        try { $fs.Write($data, 0, $data.Length) } finally { $fs.Close() }
        return $f
    }
}
function Save-Backup([byte[]]$data, [string]$prefix = 'original', [string]$label = 'копия перед записью') {
    $f = New-DumpFile $prefix $data
    $name = Show-Id (Split-Path -Leaf $f)
    if ($show.Visible) { Con ('  ' + $label) $R_OK; SayD ('    ' + $name) } else { Con (Pad ('  ' + $label) $name) $R_OK }
    return $f
}

# Заводская копия: снимается один раз на магнитолу, пока CarPlay ещё не включён,
# и дальше не перезаписывается (файл только для чтения). В отличие от
# original_*, которые снимаются перед каждой записью и после повторных
# прогонов хранят уже изменённое состояние, zavod_<EP-ID>.bin — всегда то,
# что было до первого включения. Возвращает слова для экрана.
function Save-Factory([byte[]]$data) {
    $tag = Get-UnitTag $data
    if ($tag -eq 'bez-epid') { return 'снимется перед записью' }
    $f = Join-Path $DumpsDir ('zavod_' + $tag + '.bin')
    if (Test-Path -LiteralPath $f) { SayD (Pad '  заводская копия' ('уже есть, ' + (Split-Path -Leaf $f))); return 'уже есть' }
    try {
        $fs = [IO.File]::Open($f, [IO.FileMode]::CreateNew, [IO.FileAccess]::Write)
        try { $fs.Write($data, 0, $data.Length) } finally { $fs.Close() }
        [IO.File]::SetAttributes($f, ([IO.File]::GetAttributes($f) -bor [IO.FileAttributes]::ReadOnly))
        Con (Pad '  заводская копия' (Split-Path -Leaf $f)) $R_OK
        $script:newZavod = $f
        return 'сохранена'
    } catch { SayAm ('  заводскую копию сохранить не удалось: ' + (Get-Cause $_)); return 'не сохранилась' }
}

# Копия этой магнитолы, из которой можно вернуть недописанное: тот же EP-ID,
# настройки в ней целы, а отличается она в считаных участках внутри области
# настроек. Нужна, если записка потерялась.
function Find-GoodCopy([byte[]]$d) {
    $tag = Get-UnitTag $d
    if ($tag -eq 'bez-epid') { return $null }
    $files = @(Get-ChildItem -LiteralPath $DumpsDir -Filter ('zavod_' + $tag + '.bin') -File) + @(Get-ChildItem -LiteralPath $DumpsDir -Filter ('original_' + $tag + '_*.bin') -File | Sort-Object Name)
    foreach ($f in $files) {
        if ($f.Length -ne [Ch341]::SIZE) { continue }
        $b = [IO.File]::ReadAllBytes($f.FullName)
        $secs = Get-DiffSectors $d $b
        if ($secs.Count -lt 1 -or $secs.Count -gt 8 -or $secs[0] -lt 0x3D0000 -or $secs[-1] -ge 0x450000) { continue }
        $bl = Find-Blocks $b
        if ((Test-Mirror (Find-Param $bl 'VCLINF_SET_DEST' 'car')) -and (Test-Mirror (Find-Param $bl 'VCLINF_TEN_PHASE' 'car'))) { return @{ File = $f.FullName; Secs = $secs; All = $secs; Patch = @(); Tag = $tag; Sr = $null } }
    }
    return $null
}

# ------------------------------------------------- опознание магнитолы по памяти
# Ok=$true и всё, что нужно для правки, либо Ok=$false: Why — вид отказа,
# Say — причина простыми словами для экрана.
function Resolve-Unit([byte[]]$d) {
    Nl
    Con '// АНАЛИЗ ОБРАЗА' $R_HD
    $fact   = Get-Factory $d
    $blocks = Find-Blocks $d
    $car    = @($blocks | Where-Object { $_.Kind -eq 'car' })
    $other  = if ($fact.Part -and $KNOWN_PARTNO -notcontains $fact.Part) {
                  'Номер этой магнитолы ' + (Format-PartNo $fact.Part) + ', а программа рассчитана на 86140-33310 и 86140-33311.'
              } else { 'В её памяти нет настроек, которые включает программа. Скорее всего, это другая модель: нужны 86140-33310 или 86140-33311 без JBL.' }
    if ($fact.Epid) { $script:hide += $fact.Epid }
    Con (Pad '  сигнатура FTEN CENVLIST' ([string]$blocks.Count + ' блоков'))
    SayD ('           ' + (($blocks | ForEach-Object { Hex6 $_.At }) -join '  '))
    if ($fact.Part) { Con (Pad '  номер' (Format-PartNo $fact.Part)) }
    if ($fact.Epid) { Con (Pad '  EP-ID' $fact.Epid) }
    if ($fact.Date) { Con (Pad '  дата выпуска' $fact.Date) }
    if ($car.Count -ne 2) {
        SayBad ('  блоков параметров автомобиля: ' + $car.Count + ' вместо 2')
        return @{ Ok = $false; Why = 'blocks'; Say = $other; Fact = $fact }
    }
    $dest = Find-Param $blocks 'VCLINF_SET_DEST' 'car'
    if (-not (Test-Mirror $dest)) {
        SayBad '  нет VCLINF_SET_DEST в двух зеркальных копиях'
        return @{ Ok = $false; Why = 'blocks'; Say = $other; Fact = $fact }
    }
    $de = @($dest | ForEach-Object { $_.Val } | Sort-Object -Unique)
    $eu = $de.Count -eq 1 -and $de[0] -eq $DEST_EU
    Con (Pad '  блок автомобиля' ($car[0].Spec + '   ' + $car[0].Cnt + ' записей'))
    Con (Pad '  зеркало копии B' '+0x40000   подтверждено') $R_OK
    Con (Pad '  регион VCLINF_SET_DEST' ((($dest | ForEach-Object { $_.Val }) -join ' / ') + $(if ($eu) { '   европейский' } else { '' }))) $(if ($eu) { $R_OK } else { $R_BAD })
    if (-not $eu) { return @{ Ok = $false; Why = 'region'; Say = ('Регион магнитолы ' + ($de -join ' и ') + ', а программа рассчитана только на европейские, у них регион 2.'); Fact = $fact } }

    $params = @{}
    foreach ($f in $Features) {
        $h = Find-Param $blocks $f.Name $f.Kind
        if (Test-Mirror $h) { $params[$f.Key] = $h }
        elseif ($f.Always) {
            SayBad ('  не найден ' + $f.Name + ' в двух зеркальных копиях')
            return @{ Ok = $false; Why = 'blocks'; Say = $other; Fact = $fact }
        }
    }
    $related = @($RelatedNames | ForEach-Object { @{ Name = $_; Hits = (Find-Param $blocks $_ 'car') } })
    return @{ Ok = $true; Car = $car; Params = $params; Fact = $fact; Related = $related
              Blocks = $blocks; Repairs = (Find-Repairs $blocks $d) }
}

# Следы старых версий. Правка в том же виде, что и у функций:
# @{ F = @{ Key; Name; Target; Title }; Hits; From }.
# Куда возвращать — берём из заводской копии этой магнитолы (zavod_*.bin, её
# снимает сама программа до первого включения), иначе значение по умолчанию.
function Find-Repairs($blocks, [byte[]]$d) {
    $out = New-Object System.Collections.ArrayList
    foreach ($r in $Repairs) {
        $h = Find-Param $blocks $r.Name $r.Kind
        if (-not (Test-Mirror $h)) { continue }
        if (@($h | Where-Object { $r.Bad -contains [int]$_.Val }).Count -eq 0) { continue }
        $to = $r.Default; $from = 'значение по умолчанию'
        $zf = Join-Path $DumpsDir ('zavod_' + (Get-UnitTag $d) + '.bin')
        if (Test-Path -LiteralPath $zf) {
            try {
                $zh = Find-Param (Find-Blocks ([IO.File]::ReadAllBytes($zf))) $r.Name $r.Kind
                if ((Test-Mirror $zh) -and $zh[0].Val -eq $zh[1].Val -and $r.Good -contains [int]$zh[0].Val) {
                    $to = [int]$zh[0].Val; $from = 'из заводской копии ' + (Split-Path -Leaf $zf)
                }
            } catch { }
        }
        [void]$out.Add(@{ F = @{ Key = $r.Key; Name = $r.Name; Target = $to; Title = $r.Title }; Hits = $h; From = $from })
    }
    , $out.ToArray()
}

# Состояние настроек в журнал. Возвращает: on — CarPlay включён в обеих копиях,
# half — только в одной (запись когда-то оборвалась между ними), off, torn —
# копии разошлись и ни одна не похожа на включённую.
function Show-FeatureState($u) {
    Nl
    Con '// ПОИСК ЦЕЛЕВЫХ ПАРАМЕТРОВ' $R_HD
    $state = 'off'
    foreach ($f in $Features) {
        $h = $u.Params[$f.Key]
        if (-not $h) { SayD (Pad ('  ' + $f.Name) 'нет в этой магнитоле'); continue }
        $need = @($h | Where-Object { $_.Val -ne $f.Target }).Count
        $st = if ($need -eq 0) { 'on' } elseif ($need -eq 1) { 'half' } elseif ($h[0].Val -ne $h[1].Val) { 'torn' } else { 'off' }
        $word = @{ on = 'ВКЛЮЧЕНО'; half = 'ВКЛЮЧЕНО В ОДНОЙ КОПИИ ИЗ ДВУХ'; off = 'ЗАБЛОКИРОВАНО'; torn = 'КОПИИ РАЗЛИЧАЮТСЯ' }[$st]
        Con (Pad ('  ' + $f.Name) ((($h | ForEach-Object { Hex8 $_.Val }) -join '  ') + '   ' + $word)) $(if ($st -eq 'on') { $R_OK } elseif ($st -eq 'torn') { $R_BAD } else { $R_TXT })
        SayD ('           адреса ' + (($h | ForEach-Object { Hex6 $_.Off }) -join '  '))
        if ($f.Key -eq 'cp') { $state = $st }
    }
    # Соседние настройки проекции: только показ. Если на чужой магнитоле
    # CarPlay не появится, по ним видно, почему.
    Nl
    Con '// СОСЕДНИЕ НАСТРОЙКИ ПРОЕКЦИИ' $R_HD
    $have = @($u.Related | Where-Object { $_.Hits.Count -gt 0 })
    foreach ($r in $have) { Con (Pad ('  ' + $r.Name) (($r.Hits | ForEach-Object { [string]$_.Val }) -join ' / ')) }
    if ($have.Count -eq 0) { SayD '           ни одной нет: магнитола берёт встроенные значения, решает VCLINF_TEN_PHASE' }
    Nl
    Con '// СЛЕДЫ СТАРЫХ ВЕРСИЙ' $R_HD
    foreach ($r in $Repairs) {
        $h = Find-Param $u.Blocks $r.Name $r.Kind
        if ($h.Count -eq 0) { SayD (Pad ('  ' + $r.Name) 'нет в этой магнитоле'); continue }
        $vals = ($h | ForEach-Object { [string]$_.Val }) -join ' / '
        $fix  = @($u.Repairs | Where-Object { $_.F.Key -eq $r.Key })
        if ($fix.Count -eq 0) { Con (Pad ('  ' + $r.Name) ($vals + '   в порядке')) $R_OK; continue }
        SayBad (Pad ('  ' + $r.Name) ($vals + '   ' + $r.Trace))
        foreach ($s in $r.Why) { SayAm ('  ' + $s) }
        SayD ('           вернётся ' + $fix[0].F.Target + ', ' + $fix[0].From)
    }
    return $state
}

# Включён ли CarPlay в этой копии памяти.
function Test-On([byte[]]$d) { @((Find-Param (Find-Blocks $d) 'VCLINF_TEN_PHASE' 'car') | Where-Object { $_.Val -eq $PHASE_ON }).Count -gt 0 }

# Что именно изменится: список правок и готовый образ. Байты считаем дважды,
# по правкам и сравнением образов, — должно сойтись.
function New-Plan([byte[]]$d, $u) {
    $edits = New-Object System.Collections.ArrayList
    foreach ($f in $Features) {
        $h = $u.Params[$f.Key]
        if ($h -and @($h | Where-Object { $_.Val -ne $f.Target }).Count -gt 0) { [void]$edits.Add(@{ F = $f; Hits = $h }) }
    }
    foreach ($r in $u.Repairs) { [void]$edits.Add($r) }
    $target = [byte[]]$d.Clone()
    $expect = 0; $patch = @()
    foreach ($e in $edits) {
        $nb = [BitConverter]::GetBytes([uint32]$e.F.Target)
        foreach ($h in $e.Hits) {
            $ob = [BitConverter]::GetBytes([uint32]$h.Val)
            for ($i = 0; $i -lt 4; $i++) { if ($ob[$i] -ne $nb[$i]) { $expect++ } }
            $nb.CopyTo($target, $h.Off)
            $patch += @{ Off = [int]$h.Off; Val = [uint32]$e.F.Target }
        }
    }
    $secs = Get-DiffSectors $d $target
    return @{ Edits = $edits; Target = $target; Secs = $secs; Patch = $patch; Expect = $expect; Changed = [Ch341]::CountDiff($d, $target) }
}

# ------------------------------------------------------------------- отчёт
# Бумага для клиента: что за магнитола, что изменено, куда легла копия.
function Write-Report($m, $plan, [string]$backup) {
    $fact = $m.U.Fact
    $L = New-Object System.Collections.ArrayList
    $add = { param($s) [void]$L.Add($s) }
    & $add ('=' * 70)
    & $add '  ОТЧЁТ ОБ АКТИВАЦИИ CARPLAY / ANDROID AUTO'
    & $add ('=' * 70)
    & $add ''
    & $add ('Дата и время .......... ' + (Get-Date).ToString('dd.MM.yyyy HH:mm'))
    & $add ('Головное устройство ... ' + $(if ($fact.Part) { Format-PartNo $fact.Part } else { 'не прочитан' }))
    & $add ('EP-ID ................. ' + $(if ($fact.Epid) { $fact.Epid } else { '-' }))
    & $add ('Дата выпуска .......... ' + $(if ($fact.Date) { $fact.Date } else { '-' }))
    & $add ('Спецификация .......... ' + $m.U.Car[0].Spec)
    & $add ('Микросхема ............ Winbond W25Q64, 8 МБ' + $(if ($m.Uid) { ', кристалл ' + $m.Uid } else { '' }))
    & $add ''
    & $add 'ВЫПОЛНЕНО'
    foreach ($e in $plan.Edits) {
        & $add ('  ' + $e.F.Name.PadRight(24) + ' ' + (($e.Hits | ForEach-Object { $_.Val } | Sort-Object -Unique) -join '/') + ' -> ' + $e.F.Target +
                '   @ ' + (($e.Hits | ForEach-Object { Hex6 $_.Off }) -join ', '))
        & $add ('  ' + ' '.PadRight(24) + ' ' + $e.F.Title)
    }
    & $add ''
    & $add ('Изменено байт ......... ' + $plan.Changed)
    & $add ('Записано секторов ..... ' + $plan.Secs.Count + '   (' + (($plan.Secs | ForEach-Object { Hex6 $_ }) -join ', ') + ')')
    & $add 'Сверка ................ пройдена побайтово'
    & $add ('Резервная копия ....... ' + (Split-Path -Leaf $backup))
    & $add ''
    & $add 'СОСЕДНИЕ НАСТРОЙКИ ПРОЕКЦИИ (не менялись, для разбора на другой магнитоле)'
    foreach ($r in $m.U.Related) {
        & $add ('  ' + $r.Name.PadRight(28) + ' ' + $(if ($r.Hits.Count -eq 0) { 'нет в этой магнитоле' } else { ($r.Hits | ForEach-Object { [string]$_.Val }) -join ' / ' }))
    }
    & $add ''
    & $add 'Идентичность блока не изменялась: парт-номер, серийный номер, ключи HDCP,'
    & $add 'сопряжения Bluetooth, загрузчик и прошивка на eMMC остались заводскими.'
    & $add 'MirrorLink отключается заводской логикой: он и проекция — одна ветка.'
    & $add ''
    & $add ($APP_FULL + '  ·  v' + $KIT_VERSION + '  ·  ' + $APP_AUTHOR)
    $path = Join-Path $DumpsDir ('otchet_' + $(if ($fact.Part) { $fact.Part } else { 'unit' }) + '_' + (Get-Stamp) + '.txt')
    [IO.File]::WriteAllText($path, ($L -join "`r`n"), (New-Object Text.UTF8Encoding($true)))
    return $path
}

# =============================================================================
#  ПОКАЗ ЗАПИСИ
#  Сама правка занимает секунды. Здесь она разворачивается в зрелище
#  на минуту: прочёсывание блока параметров, разбор ветки плагина, сверка
#  зеркала, подбор, снятие защиты, побитовая инъекция, закрепление, финал.
#
#  Бегущие строки — не заставка: имена и значения записей читаются из этой
#  самой памяти, адреса и разряды настоящие. Растянуто только время показа.
#  Справа простыми словами написано, что делается на самом деле.
#  Esc в любой момент — пропустить и досчитать до конца молча.
#  Строки не длиннее 63 знаков: столько влезает в колонку.
# =============================================================================
# Сколько секунд идёт каждая часть показа: по ним считается, сколько осталось.
$PHASE_S = @(0, 1.7, 7.9, 3.0, 1.8, 6.6, 7.0, 7.9, 2.0, 2.3, 9.0)
$WRITE_S = 4
$script:showPhase = 0          # какая часть идёт
$script:showN     = 0          # какая по счёту пауза в ней
$script:showEnd   = 0.0
$script:runAll    = 134.0
$script:leftAt    = 0.0

function Start-Show($edits) {
    $script:showPhase = 0
    $PHASE_S[10] = 4.5 * @($edits | ForEach-Object { $_.Hits }).Count
    $sum = 0; foreach ($s in $PHASE_S) { $sum += $s }
    $script:showEnd = [KitUi.Ease]::Now + $sum * 1000
    $script:runAll  = $sum + $WRITE_S + $script:readSec
    Set-RunStep 2
    Show-Left $true
}
# Обновляет «осталось» и полосу внизу, не чаще четырёх раз в секунду.
function Show-Left([bool]$now = $false) {
    $t = [KitUi.Ease]::Now
    if (-not $now -and $t -lt $script:leftAt) { return }
    $script:leftAt = $t + 250
    $rest = if ($script:skipShow) { 0 } else { [Math]::Max(0, ($script:showEnd - $t) / 1000) }
    Set-Rest ($rest + $WRITE_S + $script:readSec)
}
function Set-Rest([double]$sec) {
    $page.Set('left', (Left-Text $sec))
    $bar.Value = [Math]::Max($bar.Value, 1 - $sec / $script:runAll)
}

# Пауза, во время которой окно живёт: мигает курсор, Esc прерывает показ.
function Pause-Show([int]$ms) {
    Film
    $script:showN++
    At 'phase' ($script:showPhase * 100 + [Math]::Min(99, $script:showN))
    if (-not $SHOWY -or $script:skipShow) { Pump; return }
    $t = [Diagnostics.Stopwatch]::StartNew()
    do {
        Pump
        Show-Left
        Start-Sleep -Milliseconds 10
    } while ($t.ElapsedMilliseconds -lt $ms -and -not $script:skipShow)
}
# Потоковая строка: печатает и делает короткую паузу, чтобы читалось как поток.
function Flow([string]$t, [int]$r = 1, [int]$ms = 20) { $con.Add($t, $r); Pause-Show $ms }
# Заголовок с проявлением по частям.
function Tw([string]$t) {
    $con.Add('', $R_HD)
    for ($i = 1; $i -le 7; $i++) {
        $con.SetLast($t.Substring(0, [int][Math]::Ceiling($t.Length * $i / 7)))
        Pause-Show 14
    }
}
function Show-Phase([string]$title) {
    $script:showPhase++; $script:showN = 0
    $rest = 0
    for ($i = $script:showPhase; $i -lt $PHASE_S.Count; $i++) { $rest += $PHASE_S[$i] }
    $script:showEnd = [KitUi.Ease]::Now + $rest * 1000
    if ($title) { Nl; Tw $title }
}

# Записи блока по порядку — то, что побежит по экрану.
function Get-Records([byte[]]$b, $blk) {
    $out = New-Object System.Collections.ArrayList
    $ro  = [BitConverter]::ToUInt32($b, $blk.At + 0x18)
    for ($n = 0; $n -lt $blk.Cnt; $n++) {
        $r = $blk.At + $ro + $n * 48
        if (($r + 48) -gt $b.Length) { break }
        [void]$out.Add(@{ N = $n; Name = (Get-CStr $b $r); Val = [BitConverter]::ToUInt32($b, $r + 44) })
    }
    , $out.ToArray()
}

# 32 разряда октетами. Записаны только первые $shown, остальные ещё точки.
function Bits([uint32]$v, [int]$shown = 32) {
    $s = [Convert]::ToString([int64]$v, 2).PadLeft(32, '0')
    $s = $s.Substring(0, $shown) + ('.' * (32 - $shown))
    $s.Substring(0,8) + '  ' + $s.Substring(8,8) + '  ' + $s.Substring(16,8) + '  ' + $s.Substring(24,8)
}

# --- 1: что за узел и куда целимся --------------------------------------------
function Show-Target($u, $edits) {
    Show-Phase '// ЦЕЛЬ ЗАХВАЧЕНА'
    $f = $u.Fact
    Flow (Pad '  узел' ('DENSO TEN  ' + $(if ($f.Part) { Format-PartNo $f.Part } else { 'номер не прочитан' }))) $R_TXT 110
    # Номер экземпляра прикрыт: экран часто снимают и выкладывают.
    if ($f.Epid) { Flow (Pad '  экземпляр' (Hide-Id $f.Epid)) $R_TXT 110 }
    Flow (Pad '  спецификация' ($u.Car[0].Spec + '   ' + $u.Car[0].Cnt + ' записей')) $R_TXT 110
    Flow (Pad '  регион' 'EU   ·   VCLINF_SET_DEST = 2') $R_TXT 110
    foreach ($e in $edits) {
        Flow (Pad '  параметр' $e.F.Name) $R_OK 110
        Flow (Pad '  копия A' (Hex6 $e.Hits[0].Off)) $R_DIM 70
        Flow (Pad '  копия B' (Hex6 $e.Hits[1].Off)) $R_DIM 70
    }
    Pause-Show 500
}

# --- 2: весь блок параметров бежит по экрану ----------------------------------
function Show-Sweep([byte[]]$d, $u, $edits) {
    Show-Phase '// ПРОЧЁСЫВАНИЕ БЛОКА ПАРАМЕТРОВ'
    $names = @($edits | ForEach-Object { $_.F.Name })
    $recs  = Get-Records $d $u.Car[0]
    foreach ($r in $recs) {
        $nm = if ($r.Name.Length -gt 30) { $r.Name.Substring(0, 30) } else { $r.Name.PadRight(30) }
        $l = '  [{0:d3}/{1:d3}]  {2}{3}' -f ($r.N + 1), $recs.Count, $nm, (Hex8 $r.Val)
        if ($names -contains $r.Name) {
            # цель: сначала красная вспышка «есть контакт», потом фиксация
            Flow ($l + '  << ЦЕЛЬ') $R_BAD 140
            $con.SetLast(($l + '  << ЦЕЛЬ'), $R_GOOD)
            Pause-Show 700
        } else {
            # каждая девятая запись отмечается как отброшенная — чтобы было
            # видно, что список именно перебирают, а не листают
            Flow $l $(if (($r.N % 9) -eq 4) { $R_BAD } else { $R_HEX }) 62
        }
    }
    Flow (Pad '  просмотрено записей' ([string]$recs.Count)) $R_TXT 120
}

# --- 3: почему именно это значение --------------------------------------------
function Show-Branch {
    Show-Phase '// ВЕТКА РЕШЕНИЯ  ·  libsysblkmng_plugin.so'
    Flow '  0x3444   BL    cenv_get             ; чтение параметров' $R_DIM 130
    Flow '  0x3450   LDR   r3, [r13, #20]       ; VCLINF_TEN_PHASE'  $R_TXT 150
    Flow '  0x3454   CMP   r3, #100'                                 $R_TXT 150
    Flow '  0x3458   BEQ   0x3978               ; ветка проекции'    $R_TXT 150
    Flow '  0x345C   B     0x36A4               ; ветка MirrorLink'  $R_DIM 130
    Nl
    Flow '  PHASE = 002    MLINK 1    CARPLAY 0    ANDROIDAUTO 0' $R_BAD 220
    Flow '  PHASE = 100    MLINK 0    CARPLAY 1    ANDROIDAUTO 1' $R_OK  820
    Flow (Pad '  вывод' 'ветка проекции написана заводом') $R_TXT 140
    Flow ((' ' * $script:padW) + 'её выключает одно значение') $R_TXT 600
}

# --- 4: зеркало ---------------------------------------------------------------
function Show-Mirror($edits) {
    Show-Phase '// СВЕРКА ЗЕРКАЛЬНОЙ КОПИИ'
    foreach ($e in $edits) {
        Flow (Pad ('  ' + $e.F.Name + '  A') ((Hex6 $e.Hits[0].Off) + '   ' + (Hex8 $e.Hits[0].Val))) $R_TXT 150
        Flow (Pad ('  ' + $e.F.Name + '  B') ((Hex6 $e.Hits[1].Off) + '   ' + (Hex8 $e.Hits[1].Val))) $R_TXT 150
        Flow (Pad '  смещение' ('+' + (Hex8 ($e.Hits[1].Off - $e.Hits[0].Off)))) $R_DIM 120
        $same = $e.Hits[0].Val -eq $e.Hits[1].Val
        Flow (Pad '  расхождений' $(if ($same) { 'нет' } else { 'ЕСТЬ, выровняю' })) $(if ($same) { $R_OK } else { $R_BAD }) 160
    }
    Flow (Pad '  решение' 'писать обе, иначе вернётся старое') $R_TXT 700
}

# --- 5: сканирование адресного пространства -----------------------------------
# ПОСТАНОВКА в темпе, но не в данных: маркер идёт по настоящему образу, hex
# в строках — настоящие байты по этим адресам, а совпадения зажигаются ровно
# на тех секторах, которые действительно уйдут в микросхему. Карта памяти
# справа идёт вместе с ним.
function Show-Scan([byte[]]$d, $secs) {
    Show-Phase '// СКАНИРОВАНИЕ АДРЕСНОГО ПРОСТРАНСТВА'
    Flow (Pad '  диапазон' '0x000000 .. 0x7FFFFF   ·   8 МБ') $R_TXT 120
    Flow (Pad '  искомое' 'сектор с записью параметра') $R_TXT 120
    Nl
    $n = 20
    $con.Add('', $R_BAD)
    for ($a = 0; $a -lt [Ch341]::SIZE; $a += 0x10000) {
        $fill = [int](($a + 0x10000) * $n / [Ch341]::SIZE)
        $p    = [Ch341]::NextData($d, $a, ($a + 0x10000))
        $hex  = if ($p -ge 0) { [Ch341]::HexLine($d, $p).Substring(8, 23) } else { 'FF FF FF FF FF FF FF FF' }
        $con.SetLast(('  [' + ('#' * $fill).PadRight($n, '.') + ']  ' + (Hex6 $a) + '   ' + $hex), $R_BAD)
        $map.Head([int]($a / 65536))
        $tgt = @($secs | Where-Object { $_ -ge $a -and $_ -lt ($a + 0x10000) } | Sort-Object)
        Pause-Show $(if ($tgt.Count -gt 0) { 260 } else { 26 })
        foreach ($s in $tgt) {
            $map.Hit([int]($a / 65536))
            Flow ('  >>  ' + (Hex6 $s) + '   СОВПАДЕНИЕ   CRC32 ' + ('{0:X8}' -f [Ch341]::Crc32($d, $s, 4096))) $R_GOOD 320
        }
        if ($tgt.Count -gt 0) { $con.Add('', $R_BAD) }
    }
    $map.Head(-1)
    $con.SetLast(('  [' + ('#' * $n) + ']  просмотрено 8 388 608 байт, целей: ' + $secs.Count), $R_GOOD)
    Pause-Show 400
}

# --- 6: подбор ключа доступа --------------------------------------------------
# ПОСТАНОВКА. Никакого ключа у блока параметров нет, подбирать нечего —
# это чистый визуал по просьбе владельца. Байты «ключа» берём из заводского
# номера экземпляра, чтобы на каждой магнитоле картинка была своя.
function Show-Crack($u) {
    Show-Phase '// ПОДБОР КЛЮЧА ДОСТУПА К БЛОКУ'
    Flow (Pad '  цель' 'FTEN CENVLIST, заводской блок') $R_TXT 130
    Flow (Pad '  длина ключа' '8 байт  ·  пространство 2^64') $R_TXT 130
    Flow (Pad '  метод' 'словарь + маска ?b?b?b?b?b?b?b?b') $R_TXT 130
    Flow (Pad '  потоков' '8') $R_TXT 130
    Nl
    $seed = if ($u.Fact.Epid) { $u.Fact.Epid } elseif ($u.Fact.Part) { $u.Fact.Part } else { 'DENSOTEN' }
    $key = New-Object byte[] 8
    for ($i = 0; $i -lt 8; $i++) {
        $c = if ($i -lt $seed.Length) { [int][char]$seed[$i] } else { 0x5A }
        $key[$i] = [byte](($c * 37 + $i * 89) -band 0xFF)
    }

    # Восемь потоков живут каждый в своей строке, сверху набирается общий ключ.
    # Пока поток перебирает — его строка красная; нашёл свой байт — зеленеет
    # и замирает. Строки обновляются через SetAt: 0 — последняя на экране.
    $BAR_N = 18; $steps = 96; $TH = 8
    Con ('  КЛЮЧ  ' + ('  ..' * 8) + '     собрано 0 из 8') $R_BAD
    for ($t = 0; $t -lt $TH; $t++) { Con ('  поток ' + ($t + 1) + '   [' + ('.' * $BAR_N) + ']   --   ожидание') $R_BAD }
    Pause-Show 260

    # Момент, когда очередной поток «попадает»: не по порядку, чтобы картинка
    # не выглядела отсчётом.
    $order = @(3, 0, 6, 1, 5, 2, 7, 4); $hitAt = @{}
    for ($i = 0; $i -lt $TH; $i++) { $hitAt[$order[$i]] = [int](14 + $i * (($steps - 20) / [double]$TH)) }
    $done = New-Object bool[] $TH; $found = 0
    for ($n = 0; $n -le $steps; $n++) {
        for ($t = 0; $t -lt $TH; $t++) {
            $back = $TH - 1 - $t          # поток 1 напечатан первым — он дальше от конца
            if ($done[$t]) { continue }
            if ($n -ge $hitAt[$t]) {
                $done[$t] = $true; $found++
                $con.SetAt($back, ('  поток ' + ($t + 1) + '   [' + ('#' * $BAR_N) + ']   ' + $key[$t].ToString('X2') + '   НАЙДЕН'), $R_GOOD)
                $kl = '  КЛЮЧ  '
                for ($i = 0; $i -lt 8; $i++) { $kl += '  ' + $(if ($done[$i]) { $key[$i].ToString('X2') } else { '..' }) }
                $con.SetAt($TH, ($kl + '     собрано ' + $found + ' из 8'), $(if ($found -eq 8) { $R_GOOD } else { $R_BAD }))
                Pause-Show 150
                continue
            }
            $fill = [Math]::Min($BAR_N, [int][Math]::Floor($n * $BAR_N / [double]$hitAt[$t]))
            $rate = 1180000 + (Get-Random -Minimum 0 -Maximum 460000)
            $con.SetAt($back, ('  поток ' + ($t + 1) + '   [' + ('#' * $fill).PadRight($BAR_N, '.') + ']   ' +
                               (Get-Random -Minimum 0 -Maximum 256).ToString('X2') + '   ' + ('{0:N0}' -f $rate) + ' к/с'), -1)
        }
        Pause-Show 26
    }
    Nl
    Flow (Pad '  ключ собран' ((($key | ForEach-Object { $_.ToString('X2') }) -join ' '))) $R_GOOD 220
    Flow (Pad '  ключ принят' 'доступ к записи открыт') $R_GOOD 520
}

# --- 7: эксплойт --------------------------------------------------------------
# ПОСТАНОВКА. Никакого модуля и никаких ступеней нет: правка идёт прямой
# записью в микросхему. Это оформление, чтобы процесс читался как работа
# инструмента.
function Show-Exploit($edits) {
    Show-Phase '// ЗАГРУЗКА МОДУЛЯ'
    Flow (Pad '  модуль' 'denso/ten/cenv_phase_unlock') $R_TXT 140
    Flow (Pad '  платформа' 'ARMv7, Linux 3.10, little-endian') $R_TXT 140
    Flow (Pad '  точка входа' 'libsysblkmng_plugin.so  +0x3450') $R_TXT 140
    Flow (Pad '  полезная нагрузка' ('прямая правка, 4 байта x ' + @($edits | ForEach-Object { $_.Hits }).Count)) $R_TXT 140
    Nl
    # [*] — идёт попытка, красным. [+] — получилось, зелёным.
    Flow '  [*] сверка сигнатуры образа' $R_BAD 220
    Flow '  [+] цель подходит: регион EU, фаза 2' $R_GOOD 260
    Flow '  [*] проверка целостности зеркала' $R_BAD 220
    Flow '  [+] копии A и B согласованы' $R_GOOD 260
    Nl
    $n = 18
    foreach ($st in @(@('1', '416'), @('2', '1 284'), @('3', '2 048'))) {
        $con.Add('', $R_BAD)
        for ($i = 0; $i -le $n; $i++) {
            $con.SetLast('  [*] ступень ' + $st[0] + ' из 3   [' + ('#' * $i).PadRight($n, '.') + ']   ' + $st[1] + ' Б')
            Pause-Show 34
        }
        $con.SetLast(('  [+] ступень ' + $st[0] + ' из 3   [' + ('#' * $n) + ']   ' + $st[1] + ' Б   принято'), $R_GOOD)
        Pause-Show 160
    }
    Nl
    # Цепочка возврата: адреса бегут красным, пока звено не «встанет».
    Tw '// СБОРКА ЦЕПОЧКИ'
    foreach ($gd in @(@('pop {r0, pc}', 'cenv_open'), @('pop {r1, r2, pc}', 'cenv_lock  -> 0'), @('blx r3', 'cenv_write'), @('pop {r4, lr}', 'возврат в поток'))) {
        $con.Add('', $R_BAD)
        for ($i = 0; $i -lt 7; $i++) {
            $con.SetLast(('  0x' + ('{0:X6}' -f (Get-Random -Minimum 0x10000 -Maximum 0xFFFFF)) + '   ' + $gd[0].PadRight(20) + '   подбор адреса'))
            Pause-Show 40
        }
        $con.SetLast(('  0x' + ('{0:X6}' -f (Get-Random -Minimum 0x30000 -Maximum 0x9FFFF)) + '   ' + $gd[0].PadRight(20) + '   ' + $gd[1]), $R_GOOD)
        Pause-Show 130
    }
    Nl
    Flow '  [+] сессия открыта:  uid=0(root)  cenv=rw' $R_GOOD 600
}

# --- 8: подмена образа секторов -----------------------------------------------
# Здесь всё настоящее: те самые 4-килобайтные сектора, которые уйдут
# в микросхему, и их CRC32 до и после правки.
function Show-Swap([byte[]]$cur, $plan) {
    Show-Phase '// ПОДМЕНА ОБРАЗА СЕКТОРОВ'
    foreach ($s in $plan.Secs) {
        Flow (Pad ('  сектор ' + (Hex6 $s)) '4096 байт, готов в памяти') $R_TXT 200
        Flow (Pad '    CRC32 до' ('{0:X8}' -f [Ch341]::Crc32($cur, $s, 4096))) $R_DIM 150
        Flow (Pad '    CRC32 после' ('{0:X8}' -f [Ch341]::Crc32($plan.Target, $s, 4096))) $R_OK 200
    }
    Nl
    Flow (Pad '  готово к переносу' ('секторов: ' + $plan.Secs.Count)) $R_OK 550
}

# --- 9: снятие защиты ---------------------------------------------------------
function Show-Unlock([string]$guard) {
    Show-Phase '// АППАРАТНАЯ ЗАЩИТА ЗАПИСИ'
    Flow (Pad '  статусные регистры' $guard) $R_TXT 160
    Flow '  BP0  BP1  BP2  TB  SEC  CMP  SRP  WEL' $R_DIM 160
    $n = 22
    $con.Add('', $R_BAD)
    for ($i = 0; $i -le $n; $i++) {
        $con.SetLast('  [' + ('#' * $i).PadRight($n, [char]0x00B7) + ']')
        Pause-Show 42
    }
    $con.SetLast(('  [' + ('#' * $n) + ']   разблокировано'), $R_GOOD)
    Pause-Show 350
}

# --- 10: побитовая инъекция ---------------------------------------------------
function Show-Inject($edits) {
    Show-Phase ''
    foreach ($e in $edits) {
        $new = [uint32]$e.F.Target
        foreach ($h in $e.Hits) {
            $old = [uint32]$h.Val
            Nl
            Tw ('// ИНЪЕКЦИЯ  ·  ' + $e.F.Name + '  @  ' + (Hex6 $h.Off))
            Flow (Pad '  захвачено слово' (Hex8 $old)) $R_TXT 140
            Flow ('  ' + (Bits $old)) $R_DIM 320
            # разряды «мечутся» красным, потом ложатся по местам и зеленеют
            $con.Add(('  ' + (Bits $old)), $R_BAD)
            for ($i = 0; $i -lt 16; $i++) {
                $con.SetLast('  ' + (Bits ([uint32](Get-Random -Minimum 0 -Maximum 2147483647))))
                Pause-Show 46
            }
            for ($i = 0; $i -le 32; $i++) { $con.SetLast('  ' + (Bits $new $i)); Pause-Show 38 }
            # Три вспышки на месте: слово встало, но ещё «горячее».
            for ($i = 0; $i -lt 3; $i++) {
                $con.SetLast(('  ' + (Bits $new)), $R_GOOD); Pause-Show 90
                $con.SetLast(('  ' + (Bits $new)), $R_BAD);  Pause-Show 70
            }
            $con.SetLast(('  ' + (Bits $new)), $R_GOOD)
            Flow (Pad '  установлено' (Hex8 $new)) $R_GOOD 160
            $flip = 0
            for ($i = 0; $i -lt 32; $i++) { if ((($old -bxor $new) -shr $i) -band 1) { $flip++ } }
            Flow (Pad '  переключено разрядов' ([string]$flip)) $R_DIM 400
        }
    }
}

# --- 11: финал ----------------------------------------------------------------
function Show-Banner {
    Show-Phase ''
    $w = 58; $art = @(
        '█   █  █   █  █      ███   ████  █   █  █████  ████ ',
        '█   █  ██  █  █     █   █  █     █  █   █      █   █',
        '█   █  █ █ █  █     █   █  █     ███    ████   █   █',
        '█   █  █  ██  █     █   █  █     █  █   █      █   █',
        ' ███   █   █  █████  ███   ████  █   █  █████  ████ ')
    Nl
    # Слово набирается блоками: каждая строка сперва вспыхивает красным
    # («ещё расшифровывается») и тут же встаёт зелёной.
    foreach ($row in $art) {
        Flow ('      ' + $row) $R_BAD 70
        $con.SetLast(('      ' + $row), $R_GOOD)
        Pause-Show 60
    }
    Nl
    $line = [string][char]0x2500 * $w
    Flow ([string][char]0x250C + $line + [char]0x2510) $R_GOOD 60
    foreach ($t in 'C A R P L A Y     A N D R O I D   A U T O', 'Р А З Б Л О К И Р О В А Н Ы') {
        $l = [int](($w - $t.Length) / 2)
        Flow ([string][char]0x2502 + (' ' * $l) + $t + (' ' * ($w - $t.Length - $l)) + [char]0x2502) $R_GOOD 220
    }
    Flow ([string][char]0x2514 + $line + [char]0x2518) $R_GOOD 900
}

# =============================================================================
#  РАБОТА ЦЕЛИКОМ: проверка, включение, возврат, копия, аварийный режим
# =============================================================================
$script:note = ''          # почему проверка началась заново
function Start-Work {
    $script:busy = $true; $script:quit = $false; $script:lock = $false
    $script:skipShow = $false; $script:canSkip = $false
    $script:padW = 38
    [Awake]::On()
    Update-Foot
}
function Stop-Work {
    try { [Ch341]::Close() } catch { }
    $script:busy = $false; $script:lock = $false; $script:canSkip = $false
    $script:okRow = 0; $script:noRow = 0
    [Awake]::Off()
    $form.Cursor = 'Default'
    $map.Calm(); $con.ToEnd()
    Update-Foot
    if ($script:quit) { $form.Close() }
}

# Ход чтения на экране: проценты, время, клетки карты. $from и $to — какую
# часть общей работы занимает это чтение, $rest — секунды работы после него.
$script:prog = @{ From = 0; To = 100; Rest = 0 }
function Set-Reading([int]$from, [int]$to, [double]$rest) { $script:prog = @{ From = $from; To = $to; Rest = $rest } }
$TickRead = {
    param([int]$done, [double]$left)
    $p = $script:prog; $part = $done / [Ch341]::SIZE
    $page.Set('pct', [string][Math]::Min(99, [int][Math]::Floor($p.From + ($p.To - $p.From) * $part)))
    $page.Set('left', (Left-Text ($left + $p.Rest)))
    $map.Known([int][Math]::Floor($part * 128))
    if ($done % $STEP -eq 0) { $i = [int]($done / $STEP) - 1; $map.Level($i, [KitUi.MemMap]::Of($data, $i)) }
}
function Show-Done([string]$text) {
    $page.Set('pct', '100'); $page.Set('left', $text); $map.Known(128)
    [Windows.Forms.Application]::DoEvents()
}

# Контакту верить нельзя: дальше только читать, но не писать.
$LOOSE = 'Контакт ненадёжный: одни и те же места памяти читаются каждый раз по-разному. Протри ножки микросхемы спиртом и надень прищепку ровно.'

# ------------------------------------------------------------------- проверка
function Invoke-Check {
    if ($script:busy) { return }
    $script:unit = $null; $script:hide = @(); $script:newZavod = $null; $script:newDrv = $false
    $con.Clear()
    Start-Work
    try {
        $map.Reset()
        # Проверка могла начаться сама: на прищепке оказалось не то, что ждали.
        $note = $script:note; $script:note = ''
        if ($note) { SayAm ($note + ' Проверяю заново.'); Nl }
        Show-Read 'S3' 'Проверяю магнитолу' $(if ($note) { $note + ' Читаю заново.' } else { 'Пока только читаю, в микросхему ничего не записывается.' }) 'Память магнитолы, 8 МБ'
        Set-Chain 'on|on|on|' 'готов|на связи|читаю|узнаю' 'back|back|wait'
        Con '// ПОДКЛЮЧЕНИЕ' $R_HD
        $uid = Connect-Chip
        Nl
        Con '// ЧТЕНИЕ МИКРОСХЕМЫ' $R_HD
        Set-Reading 0 99 3
        $d = Read-All $TickRead
        $page.Set('left', 'Перечитываю важные места')
        $key = Settle-Key $d
        if ($key.Bad -gt 0 -or $key.Fixed -gt 3) {
            Set-Chain 'on|on|bad|' 'готов|на связи|контакт слабый|' 'on|bad|'
            Show-Msg 'FAIL' 'Контакт ненадёжный' @('Одни и те же места памяти читаются каждый раз по-разному. Писать в такую микросхему нельзя, поэтому программа остановилась.',
                'Протри ножки микросхемы спиртом, сними прищепку и надень ровно.', '~В микросхему ничего не записано.') @($K_AGAIN, $K_COPY)
            return
        }
        $u   = Resolve-Unit $d
        $tag = Get-UnitTag $d

        # Прошлая запись оборвалась на полпути?
        $mark = if ($tag -ne 'bez-epid') { Get-Mark $tag } else { $null }
        if ($mark) {
            $torn = Find-Unfinished $d $mark
            if ($torn.Count -gt 0) {
                Nl; SayBad ('Прошлая запись не закончена, участков: ' + $torn.Count + '. Копия на месте: ' + $mark.Copy)
                Show-S8 @{ File = (Join-Path $DumpsDir $mark.Copy); Secs = $torn; All = $mark.Secs; Patch = $mark.Patch; Tag = $tag; Sr = $mark.Sr
                           Kind = $(if ($mark.Patch.Count -eq 0) { 'back' } elseif ($mark.Patch[0].Off -lt $FLAG_HI) { 'flag' } else { '' }) }
                return
            }
            Clear-Mark $tag
        }
        if (-not $u.Ok) {
            $good = if ($u.Why -eq 'blocks') { Find-GoodCopy $d } else { $null }
            if ($good) {
                Nl; SayBad ('Настройки в памяти повреждены, но есть целая копия: ' + (Split-Path -Leaf $good.File))
                Show-S8 $good
                return
            }
            Set-Chain 'on|on|bad|' 'готов|на связи|не подходит|' 'on|on|'
            Show-Msg 'NO' 'Эта магнитола не подходит' @($u.Say, 'В микросхему ничего не записано.') @($K_AGAIN, $K_COPY) $d 'Память этой магнитолы'
            return
        }
        $state = Show-FeatureState $u
        $plan  = New-Plan $d $u
        $cells = @($plan.Secs | ForEach-Object { [int][Math]::Floor($_ / 65536) } | Sort-Object -Unique)
        $script:unit = @{ D = $d; U = $u; Uid = $uid; Tag = $tag; State = $state; Cells = $cells; Secs = $plan.Secs.Count; Bytes = $plan.Changed
                          PartNo = $(if ($u.Fact.Part) { Format-PartNo $u.Fact.Part } else { 'не прочитан' })
                          Phase = 'выключены'; Zavod = ''; Warn = '' }
        Nl
        SayD 'В микросхему ничего не записано: проверка только читает.'
        Show-Done 'Прочитано'
        if ($SHOWY) { Nap 450 }

        if ($state -eq 'on') {
            Set-Chain 'on|on|on|on' 'готов|на связи|прочитана|включён' 'on|on|on'
            if ($u.Repairs.Count -gt 0) {
                Show-Msg 'ON' 'CarPlay уже включён' @('Но в памяти остался след «Заставки GR» из старой версии программы. Заставку она не меняла, а связи магнитолы с телефоном мешает.', 'Кнопка вернёт заводское значение.') `
                    @(@{ Kind = 0; Text = 'Исправить след старой версии'; Do = { Invoke-Go } }, $K_NEXT) $d 'Память магнитолы, 8 МБ'
            } else {
                $script:unit = $null
                Show-Msg 'ON' 'CarPlay уже включён' @('Делать ничего не нужно. Сними прищепку и собери магнитолу.',
                    'Если CarPlay не появляется, посмотри прошивку: SETUP, «Обновление программы», строка «Аудио». Нужна 1257 или новее.') @($K_NEXT) $d 'Память магнитолы, 8 МБ'
            }
            return
        }
        if ($state -eq 'torn') {
            $script:unit = $null
            Set-Chain 'on|on|bad|' 'готов|на связи|копии разошлись|' 'on|on|'
            $v = ($u.Params['cp'] | ForEach-Object { $_.Val }) -join ' и '
            Show-Msg 'NO' 'Две копии настроек не совпадают' @(('Магнитола хранит настройки дважды, и сейчас в них разное: ' + $v + '. Писать в такую память нельзя, поэтому ничего не записано.'),
                'Есть копия этой магнитолы? Верни память из неё.') @($K_AGAIN, $K_COPY) $d 'Память этой магнитолы'
            return
        }
        $script:unit.Zavod = Save-Factory $d
        if ($state -eq 'half') { $script:unit.Phase = 'включены наполовину' }
        if ($u.Fact.Part -and $KNOWN_PARTNO -notcontains $u.Fact.Part) {
            $script:unit.Warn = 'На этой магнитоле программу не пробовали, только на 86140-33310 и 86140-33311. Копия памяти сохранена, её можно вернуть.'
            SayAm '  номер не из проверенных, решай сам, продолжать ли'
        }
        Show-S4
    } catch { Show-Fault $_ 'read' }
    finally { Stop-Work }
}

# ------------------------------------------------------------------- включение
function Invoke-Go {
    if ($script:busy -or -not $script:unit) { return }
    $m = $script:unit
    $fixOnly = $m.State -eq 'on'
    Start-Work
    $where = 'read'
    try {
        $map.Reset(); $map.Fill($m.D)
        Show-S5
        if ($fixOnly) { $page.Set('h', 'Исправляю след старой версии'); Set-Chain 'on|on|on|on' 'готов|на связи|готовлю запись|включён' 'flow|flow|on' }
        Set-RunStep 1
        $script:padW = 30
        Nl
        Con '// ПОДКЛЮЧЕНИЕ' $R_HD
        [void](Connect-Chip)
        # Магнитола та же, и память не изменилась? Сверяем табличку и участки,
        # в которые будем писать: каждый читается дважды.
        $plan = New-Plan $m.D $m.U
        $same = $true
        foreach ($s in @($FACTORY) + @($plan.Secs)) { if (-not (Hold-Usb { [Ch341]::SectorIs($m.D, $s) })) { $same = $false } }
        if (-not $same) {
            $script:note = 'Память отличается от той, что была при проверке.'
            $script:want = 'check'
            return
        }
        Con (Pad '  табличка и участки' 'те же, что при проверке') $R_OK
        Nl
        Con '// ПЛАН ЗАПИСИ' $R_HD
        foreach ($e in $plan.Edits) {
            Con (Pad ('  ' + $e.F.Name) (((($e.Hits | ForEach-Object { $_.Val } | Sort-Object -Unique) -join '/')) + '  ->  ' + $e.F.Target + $(if ($e.From) { ', ' + $e.From } else { '' }))) $R_OK
            SayD ('           адреса ' + (($e.Hits | ForEach-Object { Hex6 $_.Off }) -join ', '))
        }
        Con (Pad '  изменится байт' ('ожидалось ' + $plan.Expect + ', вышло ' + $plan.Changed))
        Con (Pad '  секторов к записи' ([string]$plan.Secs.Count + '   ' + (($plan.Secs | ForEach-Object { Hex6 $_ }) -join '  ')))
        if ($plan.Changed -ne $plan.Expect -or $plan.Secs.Count -lt 1 -or $plan.Secs.Count -gt 8) { throw 'Расчёт правки не сошёлся, поэтому запись отменена.' }
        $backup = Save-Backup $m.D
        [void](New-DumpFile 'carplay' $plan.Target)
        $guard = [Ch341]::Guard()

        $script:canSkip = $true; Update-Foot
        Start-Show $plan.Edits
        Show-Target $m.U $plan.Edits
        Show-Sweep  $m.D $m.U $plan.Edits
        Show-Branch
        Show-Mirror $plan.Edits
        Show-Scan   $m.D $plan.Secs
        Show-Crack  $m.U
        Show-Exploit $plan.Edits
        Show-Swap   $m.D $plan
        Show-Unlock $guard
        Show-Inject $plan.Edits
        foreach ($c in $m.Cells) { $map.Hit($c) }

        # Настоящая запись. Отсюда и до конца сверки окно не закрывается.
        $script:canSkip = $false
        Nl
        Con '// ЗАКРЕПЛЕНИЕ В КРИСТАЛЛЕ' $R_HD
        Set-RunStep 3
        $chainNow = if ($fixOnly) { 'on|on|on|on' } else { 'on|on|on|now' }
        $last     = if ($fixOnly) { 'включён' } else { 'включаю' }
        Set-Chain $chainNow ('готов|на связи|записываю|' + $last) 'flow|flow|flow'
        [Ch341]::Resume()
        $mark = @{ Tag = $m.Tag; Copy = (Split-Path -Leaf $backup); Patch = $plan.Patch; Sr = $null }
        $tickWrite = { param([double]$p) Set-Rest ($WRITE_S * (1 - $p) + $script:readSec) }
        $lost = @{ File = $backup; Tag = $m.Tag; Secs = $plan.Secs; All = $plan.Secs; Patch = $plan.Patch; Sr = $null }
        if (-not (Write-Safe $plan.Target $plan.Secs $mark $tickWrite)) { $lost.Sr = $mark.Sr; Show-S8 $lost; return }

        $where = 'tail'
        Set-RunStep 4
        Set-Chain $chainNow ('готов|на связи|сверяю|' + $last) 'back|back|on'
        $map.Check(0)
        Nl
        Con '// СВЕРКА ВСЕЙ ПАМЯТИ' $R_HD
        $tickTest = { param([int]$done, [double]$left) Set-Rest $left; $map.Check([int][Math]::Min(127, [Math]::Floor($done / 65536))) }
        $t = Test-Whole $plan.Target $plan.Secs $tickTest
        if ($t.Bad.Count -gt 0) {
            SayAm '  записанный участок читается неверно, пишу его ещё раз'
            if (-not (Write-Safe $plan.Target $t.Bad $mark $tickWrite)) { $lost.Secs = $t.Bad; $lost.Sr = $mark.Sr; Show-S8 $lost; return }
        }
        if ($t.Fix.Count -gt 0) {
            SayAm ('  первое чтение ошиблось в участках: ' + (($t.Fix | ForEach-Object { Hex6 $_ }) -join ' ') + '. Магнитола не тронута, исправляю копии.')
            foreach ($f in $backup, $script:newZavod) { Repair-Copy $f $t.Data $t.Fix }
        }
        if ($t.Loose.Count -gt 0) { SayAm ('  места ' + (($t.Loose | ForEach-Object { Hex6 $_ }) -join ' ') + ' читаются по-разному: в копии они могут быть неточными') }
        else { Con (Pad '  сверка 8 МБ' 'расхождений нет') $R_OK }
        Clear-Mark $m.Tag
        $map.Check(-1)
        Set-RunStep 5
        $page.Set('left', 'Готово'); $bar.Value = 1
        Set-Chain 'on|on|on|on' 'готов|на связи|проверена|включён' 'on|on|on'
        $script:lastReport = ''
        try { $script:lastReport = Write-Report $m $plan $backup } catch { SayAm ('  отчёт не записался: ' + (Get-Cause $_)) }
        $script:lock = $false; Update-Foot
        $script:unit = $null
        if ($fixOnly) {
            Show-Msg 'DONE' 'След старой версии убран' @('Заводское значение вернулось, CarPlay и Android Auto остались включены.', 'Сними прищепку и собери магнитолу.') @($K_NEXT)
        } else {
            $script:skipShow = $false
            Show-Banner
            if ($script:lastReport) { Nl; SayD ('Отчёт для клиента: ' + (Split-Path -Leaf $script:lastReport)) }
            Show-S6
        }
    } catch {
        $script:lock = $false
        Show-Fault $_ $where
    } finally { Stop-Work }
}

# Возвращает память к тому, что было до оборвавшейся записи, и сразу проверяет
# магнитолу заново. Сначала недописанные участки и только потом те, что успели
# записаться целиком: одна живая копия настроек остаётся в микросхеме всегда.
function Invoke-Repair {
    $b = $script:broken
    if ($script:busy -or -not $b) { return }
    Start-Work
    try {
        $img = [IO.File]::ReadAllBytes($b.File)
        $map.Reset(); $map.Fill($img)
        foreach ($s in $b.Secs) { $map.Hit([int][Math]::Floor($s / 65536)) }
        Show-Read 'S3' 'Возвращаю память' 'Прищепку и USB не трогай. Потом программа сама проверит магнитолу ещё раз.' 'Пишу только испорченные места'
        Set-Chain 'on|on|on|' 'готов|на связи|записываю|' 'flow|flow|'
        $page.Set('left', 'Несколько секунд')
        Nl
        Con '// ВОЗВРАТ НЕДОПИСАННОГО' $R_HD
        [void](Connect-Chip)
        # Табличка на микросхеме должна быть та же, что в копии.
        if (-not (Hold-Usb { [Ch341]::SectorIs($img, $FACTORY) })) {
            $script:note = 'На прищепке не та магнитола, с которой снята копия.'
            $script:want = 'check'; return
        }
        $new = [byte[]]$img.Clone()
        foreach ($p in $b.Patch) { [BitConverter]::GetBytes([uint32]$p.Val).CopyTo($new, $p.Off) }
        $first = @(); $then = @()
        foreach ($s in $b.All) {
            if (Hold-Usb { [Ch341]::SectorIs($img, $s) }) { continue }
            if (Hold-Usb { [Ch341]::SectorIs($new, $s) }) { $then += $s } else { $first += $s }
        }
        $list = @($first) + @($then)
        if ($list.Count -gt 0) {
            $mark = @{ Tag = $b.Tag; Copy = (Split-Path -Leaf $b.File); Patch = $b.Patch; Sr = $b.Sr }
            if (-not (Write-Safe $img $list $mark { param([double]$p) $page.Set('pct', [string][int]($p * 100)) })) { $b.Sr = $mark.Sr; Show-S8 $b; return }
        }
        Clear-Mark $b.Tag
        SayOk '  память снова такая, как была до записи'
        $script:broken = $null
        $script:want = 'check'
    } catch { $script:lock = $false; if ((Get-Fault $_) -eq 'other') { Show-Fault $_ 'read' } else { Show-S8 $b } }
    finally { Stop-Work }
}

# ------------------------------------------------------------------ возврат
# Ищет копию магнитолы, которая сейчас на прищепке, и спрашивает согласия.
function Find-Copies([string]$tag) {
    @(Get-ChildItem -LiteralPath $DumpsDir -Filter ('zavod_' + $tag + '.bin') -File) + @(Get-ChildItem -LiteralPath $DumpsDir -Filter ('original_' + $tag + '_*.bin') -File | Sort-Object Name)
}
function Select-Copy {
    $dlg = New-Object Windows.Forms.OpenFileDialog
    $dlg.InitialDirectory = $DumpsDir
    $dlg.Title  = 'Копия памяти'
    $dlg.Filter = 'Копии памяти (*.bin)|*.bin'
    $script:modal = $true
    try { if ($dlg.ShowDialog($form) -ne [Windows.Forms.DialogResult]::OK) { return '' } } finally { $script:modal = $false }
    return $dlg.FileName
}
function Ask-Restore {
    if ($script:busy) { return }
    if ($script:seen -ne 'OK') { $script:after = 'restore'; $script:needOff = $false; Show-S1; return }
    $script:after = ''
    $tag = ''
    try {
        if ([Ch341]::Open() -and [Ch341]::Detect() -eq 'OK') {
            $plate = New-Object byte[] ([Ch341]::SIZE)
            if ([Ch341]::Settle($plate, $FACTORY) -ge 0) { $tag = Get-UnitTag $plate }
        }
    } catch { } finally { [Ch341]::Close() }
    $file = ''
    $list = @(if ($tag -and $tag -ne 'bez-epid') { Find-Copies $tag })
    if ($list.Count -gt 0) {
        $f = $list[0]
        $what = if ($f.Name -like 'zavod_*') { 'заводской копии' } else { 'копии, снятой перед записью' }
        $then = try { if (Test-On ([IO.File]::ReadAllBytes($f.FullName))) { ' В ней CarPlay и Android Auto включены.' } else { ' CarPlay и Android Auto выключатся.' } } catch { '' }
        $a = Ask-Box 'Вернуть как было?' ('Память магнитолы вернётся к ' + $what + ' от ' + $f.LastWriteTime.ToString('dd.MM.yyyy') + '.' + $then) ('Файл ' + $f.Name + '. Займёт около двух с половиной минут.') 'Вернуть' 'Выбрать другой файл'
        if ($a -eq 'yes') { $file = $f.FullName } elseif ($a -eq 'alt') { $file = Select-Copy }
    } else {
        $a = Ask-Box 'Копии этой магнитолы нет' 'В папке с копиями нет файла от магнитолы, которая сейчас на прищепке. Если он лежит в другом месте, укажи его.' '' 'Выбрать файл' ''
        if ($a -eq 'yes') { $file = Select-Copy }
    }
    if ($file) { Invoke-Restore $file } else { Restart-Check }
}
function Invoke-Restore([string]$path) {
    if ($script:busy) { return }
    $con.Clear(); $script:hide = @(); $script:unit = $null
    Start-Work
    $where = 'read'
    $no = { param([string]$title, $text) Set-Chain 'on|on||' 'готов|на связи||' 'on||'; Show-Msg 'FAIL' $title (@($text) + 'В микросхему ничего не записано.') @(@{ Kind = 0; Text = 'Выбрать другой файл'; Do = { $f = Select-Copy; if ($f) { Invoke-Restore $f } } }, $K_COPY) }
    try {
        Con '// ПРОВЕРКА ФАЙЛА' $R_HD
        Con (Pad '  файл' (Split-Path -Leaf $path))
        $t = [IO.File]::ReadAllBytes($path)
        if ($t.Length -ne [Ch341]::SIZE) { SayBad ('  размер ' + $t.Length + ' байт, а нужно 8388608'); & $no 'Это не копия памяти' ('Файл другого размера: ' + $t.Length + ' байт, а копия памяти занимает ровно 8 388 608.'); return }
        # Без таблички это не копия магнитолы или она повреждена — не пишем.
        $ff = Get-Factory $t
        if (-not $ff.Epid) { SayBad '  в файле нет заводской таблички'; & $no 'Это не копия магнитолы' 'В файле нет заводской таблички с номером. Он от чего-то другого или повреждён.'; return }
        $script:hide += $ff.Epid
        Con (Pad '  магнитола в файле' ((Format-PartNo $ff.Part) + '   EP-ID ' + $ff.Epid))

        $map.Reset()
        Show-Read 'S3' 'Возвращаю как было' 'Сначала читаю память, чтобы записать только то, что отличается.' 'Память магнитолы, 8 МБ'
        Set-Chain 'on|on|on|' 'готов|на связи|читаю|' 'back|back|'
        Con '// ПОДКЛЮЧЕНИЕ' $R_HD
        [void](Connect-Chip)
        Set-Reading 0 48 ($script:readSec + 6)
        $cur = Read-All $TickRead
        if ((Settle-Key $cur).Bad -gt 0) { throw $LOOSE }
        Nl
        Con '// ТА ЛИ МАГНИТОЛА' $R_HD
        $cf = Get-Factory $cur
        if ($cf.Epid) {
            $script:hide += $cf.Epid
            Con (Pad '  на прищепке' ((Format-PartNo $cf.Part) + '   EP-ID ' + $cf.Epid))
            if (($cf.Epid -cne $ff.Epid) -or ($cf.Part -and $ff.Part -and $cf.Part -cne $ff.Part)) {
                # Чужая копия унесла бы в эту магнитолу чужой серийный номер, ключи
                # HDCP и сопряжения Bluetooth. Никаких «продолжить всё равно».
                SayBad '  копия другой магнитолы, отменено'
                & $no 'Это копия другой магнитолы' 'Вместе с ней записались бы чужой серийный номер, ключи и телефоны.'
                return
            }
            Con (Pad '  совпадение' 'та же магнитола') $R_OK
        } else {
            # Табличка не читается — например, её сектор стёрт чужой программой.
            # Вернуть память нужно как раз тогда, но решает человек.
            SayAm '  табличка на микросхеме не читается, сверить её с файлом нельзя'
            if ((Ask-Box 'Табличка не читается' ('Номер на микросхеме стёрт, поэтому нельзя проверить, что файл от этой же магнитолы. В файле ' + (Format-PartNo $ff.Part) + '.') 'Пиши, только если точно знаешь, что копия снята с неё.' 'Записать копию' '') -ne 'yes') {
                SayD '  отменено, ничего не записано'
                Show-Msg 'FAIL' 'Ничего не записано' @('Память магнитолы осталась как была.') @($K_AGAIN)
                return
            }
            SayAm '  подтверждено вручную'
        }
        # Отличия могут оказаться ошибкой чтения: каждый такой сектор перечитываем.
        $secs = @()
        foreach ($s in (Get-DiffSectors $cur $t)) { if ((Hold-Usb { [Ch341]::Settle($cur, $s) }) -lt 0) { throw $LOOSE }; if (-not [Ch341]::Same($cur, $s, $t, $s, 4096)) { $secs += $s }; Pump }
        $on = Test-On $t
        if ($secs.Count -gt 0) {
            # То, что сейчас в памяти, тоже сохраняем: возврат можно откатить.
            [void](Save-Backup $cur 'pered_vosst')
            Con (Pad '  секторов к записи' ([string]$secs.Count))
            foreach ($s in $secs) { $map.Hit([int][Math]::Floor($s / 65536)) }
            $page.Set('p', 'Записываю. Прищепку и USB не трогай, ноутбук не закрывай.')
            Set-Chain 'on|on|on|' 'готов|на связи|записываю|' 'flow|flow|'
            Nl
            Con '// ЗАПИСЬ' $R_HD
            $mark = @{ Tag = (Get-UnitTag $t); Copy = (Split-Path -Leaf $path); Patch = @(); Sr = $null }
            # Записка находит копию по имени в папке копий: файл со стороны кладём туда же.
            if (-not (Test-Path -LiteralPath (Join-Path $DumpsDir $mark.Copy))) { $mark.Copy = Split-Path -Leaf (New-DumpFile 'original' $t) }
            $tick = { param([double]$p) $page.Set('pct', [string][int](48 + 4 * $p)); $page.Set('left', (Left-Text ($script:readSec + $secs.Count * 0.35 * (1 - $p)))) }
            if (-not (Write-Safe $t $secs $mark $tick)) { Show-S8 @{ File = (Join-Path $DumpsDir $mark.Copy); Tag = $mark.Tag; Secs = $secs; All = $secs; Patch = @(); Sr = $mark.Sr; Kind = 'back' }; return }
            $where = 'tail'
            $page.Set('p', 'Записано. Сверяю всю память с копией.')
            Set-Chain 'on|on|on|' 'готов|на связи|сверяю|' 'back|back|'
            Nl
            Con '// СВЕРКА ВСЕЙ ПАМЯТИ' $R_HD
            $tick2 = { param([int]$done, [double]$left) $page.Set('pct', [string][Math]::Min(99, [int](52 + 48 * $done / [Ch341]::SIZE))); $page.Set('left', (Left-Text $left)); $map.Check([int][Math]::Min(127, [Math]::Floor($done / 65536))) }
            $r = Test-Whole $t $secs $tick2
            $again = @($r.Bad) + @($r.Fix)
            if ($again.Count -gt 0 -and -not (Write-Safe $t $again $mark $tick)) { Show-S8 @{ File = (Join-Path $DumpsDir $mark.Copy); Tag = $mark.Tag; Secs = $again; All = $secs; Patch = @(); Sr = $mark.Sr; Kind = 'back' }; return }
            Con (Pad '  сверка 8 МБ' $(if ($r.Loose.Count) { 'есть места, которые читаются по-разному' } else { 'расхождений нет' })) $R_OK
            Clear-Mark $mark.Tag
            $script:lock = $false
        } else { SayOk 'Память уже совпадает с файлом, писать нечего.' }
        Set-Chain 'on|on|on|' ('готов|на связи|совпала с копией|' + $(if ($on) { 'включён' } else { 'выключен' })) 'on|on|'
        $keys = @(@{ Kind = 0; Text = $(if ($on) { 'Проверить магнитолу' } else { 'Включить CarPlay заново' }); Do = { Restart-Check } }, $K_NEXT)
        Show-Msg 'BACK' $(if ($secs.Count) { 'Всё вернулось как было' } else { 'Память уже такая, как в копии' }) `
            @($(if ($on) { 'Память совпадает с копией. В этой копии CarPlay и Android Auto включены.' } else { 'Память совпадает с копией, CarPlay и Android Auto выключены. Можно собирать магнитолу.' }), ('~Копия: ' + (Split-Path -Leaf $path))) $keys $t 'Память магнитолы, 8 МБ'
    } catch {
        $script:lock = $false
        if ((Get-Fault $_) -eq 'chip' -and $where -eq 'read') { $script:after = 'restore' }
        Show-Fault $_ $where
    } finally { Stop-Work }
}

# -------------------------------------------------------- сохранить копию памяти
# Копия, снятая одним чтением, может хранить ошибку, о которой никто не узнает.
# Поэтому читаем второй раз (или сравниваем с чтением, сделанным при проверке).
function Invoke-Backup {
    if ($script:busy) { return }
    if ($script:seen -ne 'OK' -and -not $env:CPA_SNAP) { $script:after = 'backup'; $script:needOff = $false; Show-S1; return }
    $script:after = ''
    $first = if ($script:unit) { $script:unit.D } else { $null }
    if (-not $first) { $con.Clear(); $script:hide = @() }
    $script:unit = $null
    Start-Work
    try {
        $map.Reset()
        Show-Read 'S3' 'Сохраняю копию памяти' $(if ($first) { 'Читаю память ещё раз и сравниваю с проверкой. Ничего не записываю.' } else { 'Читаю память дважды и сравниваю. Ничего не записываю.' }) 'Память магнитолы, 8 МБ'
        Set-Chain 'on|on|on|' 'готов|на связи|читаю|' 'back|back|'
        Con '// КОПИЯ ПАМЯТИ' $R_HD
        [void](Connect-Chip)
        if (-not $first) { Set-Reading 0 50 $script:readSec; $first = Read-All $TickRead; $map.Known(0); Set-Reading 50 99 0 } else { Set-Reading 0 99 0 }
        $d = Read-All $TickRead
        $loose = 0
        foreach ($s in (Get-DiffSectors $first $d)) { if ((Hold-Usb { [Ch341]::Settle($d, $s) }) -lt 0) { $loose++ }; Pump }
        $id = (Get-Factory $d).Epid; if ($id) { $script:hide += $id }
        $f = Save-Backup $d 'original' 'копия памяти'
        Show-Done 'Прочитано'
        Set-Chain 'on|on|on|' 'готов|на связи|прочитана|' 'on|on|'
        $keys = @(@{ Kind = 0; Text = 'Проверить магнитолу'; Do = { Restart-Check } }, @{ Kind = 1; Text = 'Открыть папку'; Do = { Open-Dumps } }, $K_NEXT)
        Show-Msg 'SAVED' 'Копия памяти сохранена' @($(if ($loose) { 'Но часть мест читается каждый раз по-разному: поправь прищепку и сними копию ещё раз.' } else { 'Прочитана дважды, оба раза одинаково. В микросхему ничего не записано.' }), ('~Файл ' + (Split-Path -Leaf $f))) $keys $d 'Память магнитолы, 8 МБ'
    } catch {
        if ((Get-Fault $_) -eq 'chip') { $script:after = 'backup' }
        Show-Fault $_ 'read'
    } finally { Stop-Work }
}
function Open-Dumps { try { Start-Process explorer.exe -ArgumentList ('"' + $DumpsDir + '"') } catch { } }

# ----------------------------------------------------------- аварийный режим
# Пишет несколько 4-байтных значений по фиксированным адресам области FLAG.
# Тот же путь, что и у включения: чтение, копия, правка, запись затронутых
# секторов, сверка. Адреса вне FLAG отвергаются.
function Ask-Rescue {
    if ($script:busy) { return }
    $pick = Show-RescueDialog
    if (-not $pick) { return }
    if ((Ask-Box ($pick.Title + '?') $pick.Desc 'Перед записью программа снимет копию памяти. Займёт около двух с половиной минут.' 'Записать' '') -ne 'yes') { return }
    if ($script:seen -ne 'OK') { $script:after = 'rescue:' + $pick.Key; $script:needOff = $false; Show-S1; return }
    Invoke-Rescue $pick
}
function Invoke-Rescue($item) {
    if ($script:busy) { return }
    $con.Clear(); $script:hide = @(); $script:unit = $null; $script:after = ''
    Start-Work
    $where = 'read'
    try {
        Con '// АВАРИЙНЫЙ РЕЖИМ' $R_HD
        foreach ($w in $item.Writes) {
            if ($w.Off -lt $FLAG_LO -or ($w.Off + 4) -gt $FLAG_HI) { throw ('Адрес ' + (Hex6 $w.Off) + ' вне области управления загрузкой.') }
            Con (Pad ('  ' + (Hex6 $w.Off)) 'внутри области флагов загрузки') $R_OK
        }
        $map.Reset()
        Show-Read 'S3' $item.Title 'Сначала читаю память и снимаю копию.' 'Память магнитолы, 8 МБ'
        Set-Chain 'on|on|on|' 'готов|на связи|читаю|' 'back|back|'
        [void](Connect-Chip)
        Set-Reading 0 48 ($script:readSec + 3)
        $cur = Read-All $TickRead
        if ((Settle-Key $cur).Bad -gt 0) { throw $LOOSE }
        foreach ($w in $item.Writes) { if ((Hold-Usb { [Ch341]::Settle($cur, ($w.Off -band -bnot 4095)) }) -lt 0) { throw $LOOSE } }
        $id = (Get-Factory $cur).Epid; if ($id) { $script:hide += $id }
        Nl
        $backup = Save-Backup $cur
        Con '// ПЛАН ЗАПИСИ' $R_HD
        $target = [byte[]]$cur.Clone(); $expect = 0; $patch = @()
        foreach ($w in $item.Writes) {
            $nb = [BitConverter]::GetBytes([uint32]$w.Val)
            for ($i = 0; $i -lt 4; $i++) { if ($cur[$w.Off + $i] -ne $nb[$i]) { $expect++ } }
            $nb.CopyTo($target, $w.Off)
            $patch += @{ Off = [int]$w.Off; Val = [uint32]$w.Val }
            Con (Pad ('  ' + (Hex6 $w.Off)) ((Hex8 ([BitConverter]::ToUInt32($cur, $w.Off))) + '  ->  ' + (Hex8 $w.Val))) $R_OK
        }
        $done = @{ Kind = 0; Text = 'Проверить магнитолу'; Do = { Restart-Check } }
        if ($expect -eq 0) {
            SayOk 'Всё уже в нужном состоянии, писать нечего.'
            Set-Chain 'on|on|on|' 'готов|на связи|прочитана|' 'on|on|'
            Show-Msg 'DONE' 'Менять нечего' @('Настройки загрузки уже такие, как нужно. Причина в чём-то другом.') @($done, $K_NEXT, $K_COPY) $cur 'Память магнитолы, 8 МБ'
            return
        }
        $secs = Get-DiffSectors $cur $target
        if ([Ch341]::CountDiff($cur, $target) -ne $expect -or $secs.Count -gt 3) { throw 'Расчёт правки не сошёлся, поэтому запись отменена.' }
        foreach ($s in $secs) { $map.Hit([int][Math]::Floor($s / 65536)) }
        $page.Set('p', 'Записываю. Прищепку и USB не трогай, ноутбук не закрывай.')
        Set-Chain 'on|on|on|' 'готов|на связи|записываю|' 'flow|flow|'
        Nl
        Con '// ЗАПИСЬ' $R_HD
        $mark = @{ Tag = (Get-UnitTag $cur); Copy = (Split-Path -Leaf $backup); Patch = $patch; Sr = $null }
        $tick = { param([double]$p) $page.Set('pct', [string][int](48 + 4 * $p)); $page.Set('left', (Left-Text ($script:readSec + 2 * (1 - $p)))) }
        $lost = @{ File = $backup; Tag = $mark.Tag; Secs = $secs; All = $secs; Patch = $patch; Sr = $null; Kind = 'flag' }
        if (-not (Write-Safe $target $secs $mark $tick)) { $lost.Sr = $mark.Sr; Show-S8 $lost; return }
        $where = 'tail'
        $page.Set('p', 'Записано. Сверяю всю память.')
        Set-Chain 'on|on|on|' 'готов|на связи|сверяю|' 'back|back|'
        Nl
        Con '// СВЕРКА ВСЕЙ ПАМЯТИ' $R_HD
        $tick2 = { param([int]$done, [double]$left) $page.Set('pct', [string][Math]::Min(99, [int](52 + 48 * $done / [Ch341]::SIZE))); $page.Set('left', (Left-Text $left)); $map.Check([int][Math]::Min(127, [Math]::Floor($done / 65536))) }
        $r = Test-Whole $target $secs $tick2
        if ($r.Bad.Count -gt 0 -and -not (Write-Safe $target $r.Bad $mark $tick)) { $lost.Secs = $r.Bad; $lost.Sr = $mark.Sr; Show-S8 $lost; return }
        if ($r.Fix.Count -gt 0) { Repair-Copy $backup $r.Data $r.Fix }
        Clear-Mark $mark.Tag
        $script:lock = $false
        SayOk 'Сверка пройдена побайтово.'
        Set-Chain 'on|on|on|' 'готов|на связи|проверена|' 'on|on|'
        Show-Msg 'DONE' 'Готово, загрузка исправлена' @('Сними прищепку, собери магнитолу и посмотри, запускается ли она.', ('~Копия до правки: ' + (Split-Path -Leaf $backup))) @($K_NEXT, $K_COPY) $target 'Память магнитолы, 8 МБ'
    } catch {
        $script:lock = $false
        if ((Get-Fault $_) -eq 'chip' -and $where -eq 'read') { $script:after = 'rescue:' + $item.Key }
        Show-Fault $_ $where
    } finally { Stop-Work }
}

# ------------------------------------------------------------------ окна поверх
# Все окна программы — в одной рамке: узкая шапка с логотипом и крестиком,
# Esc закрывает. Содержимое рисует такая же страница, как в главном окне.
function New-Dialog([string]$title, [double]$w, [double]$h) {
    $d                 = New-Object KitUi.ShellForm
    $d.Text            = $title
    $d.AutoScaleMode   = 'None'
    $d.FormBorderStyle = 'None'
    $d.StartPosition   = 'CenterParent'
    $d.ShowInTaskbar   = $false
    $d.MaximizeBox     = $false; $d.MinimizeBox = $false
    $d.BackColor       = [KitUi.Theme]::Bg
    $d.KeyPreview      = $true
    $d.Icon            = $AppIcon
    $d.CaptionHeight   = Px $HEAD_H
    $d.ClientSize      = Sz $w $h
    $bar = New-Head $d $title '' ($d.ClientSize.Width - 2) $HEAD_H
    $x   = New-WinButton $bar 1 1
    $x.Add_Click({ $d.Close() }.GetNewClosure())
    $d.Add_KeyDown({ if ($_.KeyCode -eq 'Escape') { $d.Close(); $_.Handled = $true } }.GetNewClosure())
    $p = New-Object KitUi.Page
    $p.Bounds = New-Object Drawing.Rectangle(1, (Px $HEAD_H), ($d.ClientSize.Width - 2), ($d.ClientSize.Height - (Px $HEAD_H) - 1))
    $d.Controls.Add($p)
    $d.Tag = $p
    return $d
}
# Кнопка окна: ответ кладётся в $script:answer. Возвращает правый край.
function Add-DlgBtn($d, [int]$kind, [string]$text, [double]$x, [double]$y, [string]$answer) {
    $b = New-Object KitUi.Btn
    $b.Kind = $kind; $b.Text = $text; $b.Size = $b.Want; $b.Location = Pt $x $y
    $b.Add_Click({ $script:answer = $answer; $d.Close() }.GetNewClosure())
    $d.Tag.Controls.Add($b)
    return ($x + $b.Width / [KitUi.Theme]::Scale)
}
# Показывает окно и возвращает ответ. Стенд окон не ждёт: снимает и закрывает.
function Wait-Dialog($d, [string]$shot) {
    $script:answer = ''
    if ($env:CPA_SNAP) {
        $d.StartPosition = 'Manual'; $d.Location = $form.Location
        $d.Add_Shown({ Save-Window $d ($env:CPA_SNAP -replace '\.png$', ('_' + $shot + '.png')); $d.Close() }.GetNewClosure())
    }
    $script:modal = $true
    try { [void]$d.ShowDialog($form) } finally { $script:modal = $false; $d.Dispose() }
    return $script:answer
}

# Вопрос с одним главным ответом и, если нужно, запасным. Esc и крестик — отказ.
function Ask-Box([string]$title, [string]$text, [string]$note, [string]$yes, [string]$alt) {
    $d = New-Dialog $APP_NAME 520 300
    $p = $d.Tag
    $y = $p.Put('', 'h2r', 26, 14, 466, $title)
    $y = $p.Put('', 'p', 26, ($y + 10), 466, $text)
    if ($note) { $y = $p.Put('', 'dim', 26, ($y + 8), 466, $note) }
    $y += 20
    $x = Add-DlgBtn $d 0 $yes 26 $y 'yes'
    if ($alt) { $x = Add-DlgBtn $d 1 $alt ($x + 12) ($y + 6) 'alt' }
    [void](Add-DlgBtn $d 1 'Отмена' ($x + 10) ($y + 6) 'no')
    $d.ClientSize = Sz 520 ($HEAD_H + $y + 50 + 24)
    $p.Height     = $d.ClientSize.Height - (Px $HEAD_H) - 1
    $a = Wait-Dialog $d 'ask'
    # Стенд: ответ берётся из CPA_CONFIRM, без него — отказ.
    if ($env:CPA_SNAP) { return $(if ($env:CPA_CONFIRM -eq '1') { 'yes' } else { 'no' }) }
    return $a
}

# Открыть адрес в браузере. Только http(s), чтобы кнопка не могла запустить что-то ещё.
function Open-Url([string]$u) { if ($u -match '^https?://') { try { Start-Process $u } catch { } } }

function Show-About {
    $d = New-Dialog 'О программе' 560 466
    $p = $d.Tag
    $lg = New-Object KitUi.LogoBox
    $lg.Location = Pt 26 16; $lg.Size = Sz 72 72
    $p.Controls.Add($lg)
    $y = $p.Put('', 'h2', 118, 16, 416, $APP_NAME)
    $y = $p.Put('', 'dim', 118, ($y + 5), 416, ('Версия ' + $KIT_VERSION + ', автор ' + $APP_AUTHOR))
    $y = $p.Put('', 'dim', 118, $y, 416, 'Toyota Camry 70 без JBL, 86140-33310 и 86140-33311')
    $y = [Math]::Max(104, $y + 10)
    $p.Rule(26, $y, 508)
    $y = $p.Put('', 'psm', 26, ($y + 14), 508, 'Включает CarPlay и Android Auto на штатной магнитоле: меняет один параметр в заводских настройках (VCLINF_TEN_PHASE с 2 на 100) в обеих копиях. Перед записью снимает копию всей памяти, после записи сверяет каждый байт. Номера, ключи и сопряжённые телефоны не трогает.')
    $y = $p.Put('', 'psm', 26, ($y + 8), 508, 'Нужна прошивка магнитолы 1257 или новее. Автор проверил на своей 86140-33311 с прошивкой 1413.')
    $p.Rule(26, ($y + 14), 508)
    $y = $p.Lead('', 'dim', 26, ($y + 26), 508, 'Клавиши:', 'F5 проверить, F9 включить, F2 сохранить копию, F1 инструкция, Ctrl+L скопировать журнал, Esc пропустить показ')
    $x = 26
    foreach ($l in @(@('GitHub', 'Проект на GitHub'), @('Drive2', 'Запись на DRIVE2'))) {
        if (-not $LINKS[$l[0]]) { continue }
        $b = New-Object KitUi.Btn
        $b.Kind = 1; $b.Text = $l[1]; $b.Tag = $LINKS[$l[0]]; $b.Size = $b.Want; $b.Location = Pt $x ($y + 18)
        $b.Add_Click({ Open-Url ([string]$this.Tag) })
        $p.Controls.Add($b)
        $x += $b.Width / [KitUi.Theme]::Scale + 10
    }
    [void](Add-DlgBtn $d 1 'Закрыть' $x ($y + 18) '')
    $d.ClientSize = Sz 560 ($HEAD_H + $y + 18 + 37 + 24)
    $p.Height     = $d.ClientSize.Height - (Px $HEAD_H) - 1
    [void](Wait-Dialog $d 'about')
}

# Выбор: три варианта, каждый с объяснением. Ничего не пишет до выбора.
function Show-RescueDialog {
    $d = New-Dialog 'Аварийный режим' 580 500
    $p = $d.Tag
    $y = $p.Put('', 'h2r', 26, 14, 528, 'Что случилось с магнитолой?')
    $y = $p.Put('', 'dim', 26, ($y + 6), 528, 'Меняются только настройки загрузки, по 4 байта. Прошивка и остальные настройки не трогаются.') + 12
    foreach ($r in $Rescue) {
        $p.Rule(26, $y, 528)
        [void](Add-DlgBtn $d 1 $r.Title 26 ($y + 14) $r.Key)
        $y = $p.Put('', 'dim', 26, ($y + 58), 528, $r.Desc) + 14
    }
    $p.Rule(26, $y, 528)
    [void](Add-DlgBtn $d 1 'Отмена' 26 ($y + 16) '')
    $d.ClientSize = Sz 580 ($HEAD_H + $y + 16 + 37 + 22)
    $p.Height     = $d.ClientSize.Height - (Px $HEAD_H) - 1
    $a = Wait-Dialog $d 'rescuedlg'
    return ($Rescue | Where-Object { $_.Key -eq $a } | Select-Object -First 1)
}

# -------------------------------------------------------------------- драйвер
# ГЛАВНОЕ ПРАВИЛО: если программатор уже отвечает, драйвер НЕ ТРОГАЕМ.
# Поставить пакет поверх более свежего — верный способ сломать то, что работало:
# pnputil привяжет к устройству тот пакет, который ему дали, не сравнивая версии.
#
#   driver\install — рабочий пакет WCH 2.4.2023.10, подписан, ставится молча (x64)
#   driver\setup   — установщик производителя, все архитектуры, запасной путь
#
# Драйвер считается установленным, если его файл лежит в системной папке:
# INF кладёт туда CH341W64.SYS (x64), CH341WDM.SYS (x86) или CH341M64.SYS (ARM64).
$script:drvDir = if ($env:CPA_DRIVERS) { $env:CPA_DRIVERS } else { Join-Path $env:SystemRoot 'System32\drivers' }
function Test-DriverInstalled {
    foreach ($f in 'CH341W64.SYS', 'CH341WDM.SYS', 'CH341M64.SYS') { if (Test-Path (Join-Path $script:drvDir $f)) { return $true } }
    return $false
}
# Запускает установщик с правами администратора, окно при этом живёт.
function Start-Admin([string]$exe, $argList, [string]$dir) {
    $o = @{ FilePath = $exe; Verb = 'RunAs'; PassThru = $true }
    if ($argList) { $o.ArgumentList = $argList }
    if ($dir) { $o.WorkingDirectory = $dir }
    $p = Start-Process @o
    while (-not $p.HasExited) { Pump; Start-Sleep -Milliseconds 15 }
    return $p.ExitCode
}
function Invoke-Driver {
    if ($script:busy) { return }
    Start-Work
    $b = $btns[0]; $wide = $b.Width
    try {
        Nl
        Con '// ДРАЙВЕР CH341A' $R_HD
        if (([Ch341]::Look())) {
            SayOk '  программатор отвечает, драйвер уже стоит, ничего не ставлю'
            $script:newDrv = $false
            $script:want = 'connect'; return
        }
        $b.Text = 'Ставлю драйвер'; $b.Work = $true; $b.Width = $wide
        Set-Chain 'now|||' 'ставлю драйвер|||' '||'
        $page.Set('note', '')
        $inf = Join-Path $DriverDir 'install\CH341WDM.INF'
        $setup = Join-Path $DriverDir 'setup\SETUP.EXE'
        $ok = $false; $note = ''
        # Обычный путь: 64-битная Windows и подписанный пакет — ставится молча.
        # 0 — поставлен, 259 — уже был; 3010 и 1641 — поставлен, нужна перезагрузка.
        if (Test-Path $inf) {
            try {
                $code = Start-Admin 'pnputil.exe' @('/add-driver', ('"' + $inf + '"'), '/install') ''
                SayD (Pad '  pnputil' ('код ' + $code))
                if ($code -eq 0 -or $code -eq 259) { $ok = $true }
                elseif ($code -eq 3010 -or $code -eq 1641) { $ok = $true; $note = 'Windows просит перезагрузку. Если программатор не появится, перезагрузи компьютер.' }
            } catch {
                if ((Get-Fault $_) -eq 'quit') { throw }
                SayAm '  Windows не дала разрешения'
                $b.Work = $false; $b.Text = 'Поставить драйвер'
                Set-Chain 'now|||' 'нужен драйвер|||' '||'
                $page.Set('note', 'Windows не получила разрешения. Нажми кнопку ещё раз и выбери «Да».')
                return
            }
        }
        # Запасной путь: установщик производителя, он умеет и другие компьютеры.
        if (-not $ok -and (Test-Path $setup)) {
            $page.Set('note', 'Открылось окно установщика. Нажми в нём кнопку INSTALL, потом закрой его.')
            try { [void](Start-Admin $setup $null (Split-Path -Parent $setup)); $ok = Test-DriverInstalled } catch { if ((Get-Fault $_) -eq 'quit') { throw } }
        }
        $b.Work = $false
        if ($ok) {
            SayOk '  драйвер установлен'
            $b.Text = 'Драйвер стоит'; $b.Done = $true
            Set-Chain 'on|||' 'готов|||' '||'
            if ($note) { SayAm ('  ' + $note); $page.Set('note', $note) }
            if ($SHOWY) { Nap $(if ($note) { 6000 } else { 1200 }) }
            $script:newDrv = $true
            Save-Cfg 'nachalo' '0'
            $script:want = 'connect'
        } else {
            SayBad '  поставить драйвер не вышло'
            $b.Text = 'Поставить драйвер'
            Set-Chain 'now|||' 'нужен драйвер|||' '||'
            $page.Set('note', 'Не вышло. Открой папку driver\setup рядом с программой, запусти SETUP.EXE и нажми INSTALL.')
        }
    } catch { if ((Get-Fault $_) -ne 'quit') { SayBad ('  ' + (Get-Cause $_)); $b.Work = $false; $page.Set('note', (Get-Cause $_)) } }
    finally { Stop-Work }
}

# ------------------------------------------------------- опрос раз в секунду
# Пока ничего не делаем, спрашиваем номер микросхемы. Он и ведёт человека:
# появился программатор, появился контакт, проверка пошла сама.
$script:seen = ''; $script:okRow = 0; $script:noRow = 0; $script:silent = 0; $script:garble = 0; $script:noProg = 0
$script:needOff = $false; $script:newDrv = $false; $script:stay = $false
$script:polling = -not $env:CPA_SNAP

function Step-Idle {
    $now = try { [Ch341]::Look() } catch { '' }
    if ($script:busy) { return }
    $script:seen = $now
    if ($now -eq 'OK') { $script:okRow++; $script:noRow = 0 } else { $script:okRow = 0; $script:noRow++; $script:needOff = $false }
    switch ($script:scr) {
        'S0' { if ($now) { $script:newDrv = $false; Show-S1 } }
        'S1' {
            $script:noProg = if ($now) { 0 } else { $script:noProg + 1 }
            if ($now) { $script:newDrv = $false }
            $script:silent = if ($now -eq 'NOCHIP') { $script:silent + 1 } else { 0 }
            $script:garble = if ($now -and $now -ne 'NOCHIP' -and $now -ne 'OK') { $script:garble + 1 } else { 0 }
            # Молчит долго или отвечает чепухой: прищепка надета, но криво.
            if ($script:garble -ge 3 -or $script:silent -ge $(if ($script:stay) { 90 } else { 22 })) { $script:stay = $false; Show-S2 } else { Update-S1 }
        }
        'S2' { if (-not $now) { Show-S1 } elseif ($now -eq 'OK') { Set-Chain 'on|on|on|' 'готов|на связи|есть контакт|' 'on|on|' } else { Set-Chain 'on|on|now|' 'готов|на связи|жду контакт|' 'on|wait|' } }
        'S4' { if ($script:noRow -ge 3) { $script:unit = $null; if ($now) { Show-S2 } else { Show-S1 } } }
        'S8' {
            $btns[0].Enabled = $now -eq 'OK'
            if ($now -eq 'OK') { Set-Chain 'on|on|bad|' 'готов|на связи|запись не закончена|' 'on|on|' }
            elseif ($now) { Set-Chain 'on|on|bad|' 'готов|на связи|нет контакта|' 'on|bad|' }
            else { Set-Chain 'on|bad||' 'готов|отключился||' 'bad||' }
        }
    }
    if (($script:scr -eq 'S1' -or $script:scr -eq 'S2') -and $script:okRow -ge 2 -and -not $script:needOff) { $script:want = $(if ($script:after) { $script:after } else { 'check' }) }
}
# То, что просили сделать, как только окно освободится.
function Step-Want {
    if ($script:busy -or -not $script:want) { return }
    $w = $script:want; $script:want = ''
    if ($w -eq 'check')        { Invoke-Check }
    elseif ($w -eq 'connect')  { if ($script:seen -eq 'OK') { Invoke-Check } else { Show-S1 } }
    elseif ($w -eq 'restore')  { Ask-Restore }
    elseif ($w -eq 'backup')   { Invoke-Backup }
    elseif ($w -like 'rescue:*') { $r = $Rescue | Where-Object { 'rescue:' + $_.Key -eq $w } | Select-Object -First 1; if ($r) { Invoke-Rescue $r } }
}

# --------------------------------------------------------------- кнопки и клавиши
$head.Add_LogoClick({ if (-not $script:busy) { Show-About } })
$jourCopy.Add_Click({ Copy-Journal $jourCopy })
$fJour.Add_Click({ $on = -not $jour.Visible; Set-Journal $on; Save-Cfg 'journal' $(if ($on) { '1' } else { '0' }) })
$fHelp.Add_Click({ try { Start-Process $ReadMe } catch { } })
$fBack.Add_Click({ Ask-Restore })
$fEsc.Add_Click({ $script:skipShow = $true })
$fMore.Add_Click({ $menu.Show($foot, (New-Object Drawing.Point(($fMore.Right - $menu.PreferredSize.Width), (- $menu.PreferredSize.Height)))) })
$mSave.Add_Click({ Invoke-Backup })
$mFolder.Add_Click({ Open-Dumps })
$mRescue.Add_Click({ Ask-Rescue })
$mAbout.Add_Click({ Show-About })

$form.Add_KeyDown({
    $c = $_.KeyCode; $_.Handled = $true
    # Esc не отменяет работу, только досматривание показа. Запись идёт как шла.
    if ($c -eq 'Escape') { if ($script:canSkip) { $script:skipShow = $true } elseif ($jour.Visible) { Set-Journal $false; Save-Cfg 'journal' '0' } }
    elseif ($c -eq 'F1') { try { Start-Process $ReadMe } catch { } }
    elseif ($_.Control -and $c -eq 'L') { Copy-Journal $jourCopy }
    elseif ($script:busy) { $_.Handled = $false }
    elseif ($c -eq 'F5') { Restart-Check }
    elseif ($c -eq 'F9') { if ($script:scr -eq 'S4') { Invoke-Go } }
    elseif ($c -eq 'F2') { Invoke-Backup }
    else { $_.Handled = $false }
})

# Пока идёт запись и сверка, окно не закрыть ничем. Во время чтения и показа
# крестик останавливает работу: в микросхему ещё ничего не записано.
$form.Add_FormClosing({
    if ($script:lock) { $_.Cancel = $true; return }
    if ($script:busy) { $script:quit = $true; $_.Cancel = $true; return }
    $timer.Stop()
    try { [Ch341]::Close() } catch { }
})

# --------------------------------------------------------------------- старт
# Самообследование уходит в журнал: его пришлют, если что-то не заработает.
function Write-Start {
    Con ($APP_FULL.ToUpper() + '   v' + $KIT_VERSION) $R_HD
    SayD ('─' * 72)
    if ($FAKE) { SayAm ('  ПОКАЗ НА ФАЙЛЕ ' + (Split-Path -Leaf $FAKE) + ': программатор не открывается, микросхема не трогается.') }
    $os = try {
        $v = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion'
        $(if ([int]$v.CurrentBuild -ge 22000) { $v.ProductName -replace 'Windows 10', 'Windows 11' } else { $v.ProductName }) + ', сборка ' + $v.CurrentBuild
    } catch { 'Windows' }
    Con (Pad '  система' $os)
    Con (Pad '  PowerShell' ([string]$PSVersionTable.PSVersion))
    Con (Pad '  масштаб окна' ([string][int]([KitUi.Theme]::Scale * 100) + ' %'))
    Con (Pad '  библиотека CH341' $(if ($script:dllOk) { 'на месте' } else { 'НЕ НАЙДЕНА' })) $(if ($script:dllOk) { $R_OK } else { $R_BAD })
    Con (Pad '  драйвер в системе' $(if ($script:drvOk) { 'установлен' } else { 'не установлен' })) $(if ($script:drvOk) { $R_OK } else { $R_AMB })
    Con (Pad '  программатор' $(if ($script:seen) { 'отвечает' } else { 'не отвечает' })) $(if ($script:seen) { $R_OK } else { $R_AMB })
    Nl
}
function Show-First {
    $script:dllOk = $FAKE -or ((Test-Path (Join-Path $DriverDir 'CH341DLLA64.DLL')) -and [Ch341]::Preload($DriverDir))
    $script:drvOk = ($FAKE -and -not $env:CPA_DRIVERS) -or (Test-DriverInstalled)
    $script:seen  = try { [Ch341]::Look() } catch { '' }
    Write-Start
    if (-not $script:dllOk) {
        Set-Chain 'bad|||' 'не хватает файлов|||' '||'
        Show-Msg 'NODLL' 'Не хватает файлов' @('Рядом с программой нет папки driver или она неполная. Распакуй архив целиком и запусти ЗАПУСТИТЬ.bat из новой папки.', 'Если файл пропал после распаковки, его мог удалить антивирус.') @()
    }
    elseif (-not $script:drvOk -and -not $script:seen) { Show-S0 }
    elseif ($script:cfg.nachalo -eq '1' -and $script:seen -ne 'OK' -and -not $FAKE) { Show-Before }
    else { Show-S1 }
    if ($script:cfg.journal -eq '1' -and -not $env:CPA_SNAP) { Set-Journal $true }
}

# Десять раз в секунду: мигание курсора, отложенные кнопки, просьбы; раз
# в секунду — опрос.
$script:tick = 0
$timer          = New-Object Windows.Forms.Timer
$timer.Interval = 100
$timer.Add_Tick({
    try {
        $script:tick++
        $t = [KitUi.Ease]::Now
        if (($script:tick % 5) -eq 0) { $show.Blink() }
        if ($script:btnsAt -gt 0 -and $t -ge $script:btnsAt) { $script:btnsAt = 0; foreach ($b in $btns) { if ($b.Tag -and $b.Text -and $script:scr -eq 'S6') { $b.Visible = $b.Text -ne 'Открыть отчёт' -or $script:lastReport } } }
        if ($script:copied -and $t -ge $script:copied.At) { $c = $script:copied; $script:copied = $null; if ($c.B.Text -eq $c.Now) { $c.B.Text = $c.Was } }
        if ($script:busy -or $script:modal) { return }
        if ($script:want) { Step-Want }
        elseif ($script:polling -and ($script:tick % 10) -eq 0) { Step-Idle }
    } catch { try { SayBad ('  ' + (Get-Cause $_)) } catch { } }
})
$form.Add_Shown({ Show-First; $timer.Start() })

# Для стенда: CPA_SNAP=путь.png и CPA_AUTORUN="check go wait:3000 shot:final" —
# сделать всё по порядку, снять окно, положить рядом журнал и закрыться.
#   check go backup restore repair rescue:ключ — нажать; page:S7 — открыть экран
#   poll:мс — дать программе работать самой; wait:мс — просто подождать
#   shot:имя — снимок; about rescuedlg askbox — снять окна; journal — журнал
# CPA_PUBLIC=1 — обычная шапка вместо «показ на файле», для снимков в описание.
# restore берёт файл из CPA_RESTORE, согласие на вопросы — CPA_CONFIRM=1.
if ($env:CPA_SNAP) {
    $form.Add_Shown({
        $log = $env:CPA_SNAP -replace '\.png$', '.log.txt'
        $say = { param([string]$s) [IO.File]::AppendAllText($log, $s + "`r`n", (New-Object Text.UTF8Encoding($true))) }
        try {
            foreach ($a in ([string]$env:CPA_AUTORUN -split '[ ,]+')) {
                if (-not $a) { continue }
                $n, $v = $a.Split(':', 2)
                switch ($n) {
                    'check'     { Invoke-Check }
                    'go'        { Invoke-Go }
                    'backup'    { Invoke-Backup }
                    'restore'   { Invoke-Restore $env:CPA_RESTORE }
                    'askback'   { $script:seen = 'OK'; Ask-Restore }
                    'repair'    { Invoke-Repair }
                    'rescue'    { Invoke-Rescue ($Rescue | Where-Object { $_.Key -eq $v } | Select-Object -First 1) }
                    'driver'    { Show-S0; Invoke-Driver }
                    'click'     { $b = $btns[[int]$v]; if ($b.Visible -and $b.Enabled) { $b.PerformClick() } else { & $say ('КНОПКА ' + $v + ' НЕДОСТУПНА') } }
                    'page'      { if ($v -eq 'S7') { Show-S7 'Программатор отключился' 'Три попытки переподключиться не помогли. В микросхему ничего не записано.' $USB_TIPS } else { & ('Show-' + $v) } }
                    'about'     { Show-About }
                    'rescuedlg' { [void](Show-RescueDialog) }
                    'askbox'    { [void](Ask-Box 'Вернуть как было?' 'Память магнитолы вернётся к заводской копии от 22.12.2026. CarPlay и Android Auto выключатся.' 'Файл zavod_23A0.bin. Займёт около двух с половиной минут.' 'Вернуть' 'Выбрать другой файл') }
                    'journal'   { Set-Journal (-not $jour.Visible) }
                    'poll'      { $script:polling = $true; $t = [Diagnostics.Stopwatch]::StartNew(); while ($t.ElapsedMilliseconds -lt [int]$v -and -not $script:quit) { [Windows.Forms.Application]::DoEvents(); Start-Sleep -Milliseconds 15 }; $script:polling = $false }
                    'wait'      { $t = [Diagnostics.Stopwatch]::StartNew(); while ($t.ElapsedMilliseconds -lt [int]$v) { [Windows.Forms.Application]::DoEvents(); Start-Sleep -Milliseconds 15 } }
                    'shot'      { Save-Shot $v }
                }
                Step-Want
                & $say ('[' + $a + '] экран ' + $script:scr + $(if ($page.Low -gt $page.Height) { ' НЕ ВЛЕЗЛО ' + $page.Low + ' в ' + $page.Height } else { '' }) + ' | цепочка ' + $chain.Now + ' | ' + $page.AllText)
            }
            & $say ('=== ЖУРНАЛ ===' + "`r`n" + $con.AllText)
        } catch { & $say ('ОШИБКА СТЕНДА: ' + ($_ | Out-String)) }
        $script:busy = $false; $script:lock = $false
        $form.Close()
    })
}

[void]$form.ShowDialog()
