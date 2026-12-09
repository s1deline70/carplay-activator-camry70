# =============================================================================
#  CARPLAY ACTIVATOR FOR CAMRY 70 (без JBL)   v1.2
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
#  запись только изменённых секторов, побайтовая сверка.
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
$KIT_VERSION = '1.2'
$APP_NAME    = 'CarPlay Activator'
$APP_FULL    = 'CarPlay Activator for Camry 70 (без JBL)'
$APP_SUB     = 'for Camry 70  ·  без JBL'
$APP_AUTHOR  = 's1deline'

# Ссылки для окна «О программе». Пустая строка — кнопка не показывается.
$LINKS = @{
    GitHub = 'https://github.com/s1deline70/carplay-activator-camry70'
    Drive2 = 'https://www.drive2.ru/l/749673966926302522/'
}

# ------------------------------------------------------------- резкость окна
# Без этого Windows при масштабе 125-200 % рисует окно в 96 dpi и растягивает
# битмапом — текст «мылится». Объявляем процесс DPI-aware ДО первого окна,
# дальше все размеры считаем сами через коэффициент $K.
Add-Type -Namespace Kit -Name Dpi -MemberDefinition @'
[DllImport("shcore.dll")] public static extern int  SetProcessDpiAwareness(int value);
[DllImport("user32.dll")] public static extern bool SetProcessDPIAware();
'@
try { [void][Kit.Dpi]::SetProcessDpiAwareness(1) }      # 1 = system DPI aware
catch { try { [void][Kit.Dpi]::SetProcessDPIAware() } catch { } }

# Проверяем систему до всего остального: лучше внятное окно с причиной,
# чем непонятная ошибка где-то в середине.
function Show-Fatal([string]$text) {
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

# Если что-то развалится ещё до появления окна — покажем причину, а не промолчим.
trap {
    $m = $_.Exception.Message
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

# ---------------------------------------------------------------- нативный слой
# Внутренние циклы SPI живут в C#: из PowerShell вызывать драйвер на каждый
# килобайт слишком медленно. Прогресс считает вызывающая сторона, порциями.
Add-Type -TypeDefinition @'
using System;
using System.Text;
using System.Runtime.InteropServices;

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

    public static bool Preload(string dir)
    {
        SetDllDirectory(dir);
        return LoadLibrary(System.IO.Path.Combine(dir, "CH341DLLA64.DLL")) != IntPtr.Zero;
    }

    private static bool Xfer(byte[] b) { return CH341StreamSPI4(IDX, CS, (uint)b.Length, b); }

    public static bool Open()
    {
        IntPtr h = CH341OpenDevice(IDX);
        return h != IntPtr.Zero && h != new IntPtr(-1);
    }
    public static void Close() { try { CH341CloseDevice(IDX); } catch {} }

    /// Быстрая проба для индикатора: открыть и сразу закрыть.
    /// Ничего не шлёт по шине, чип не трогает.
    public static bool Probe()
    {
        IntPtr h = CH341OpenDevice(IDX);
        if (h == IntPtr.Zero || h == new IntPtr(-1)) return false;
        CH341CloseDevice(IDX);
        return true;
    }

    /// Подбирает режим шины и проверяет, что это Winbond W25Q64 (EF 40 17).
    /// "OK" - нашли; "NOCHIP" - молчит; иначе строка прочитанного ID.
    public static string Detect()
    {
        int[] modes = { 0x81, 0x80, 0x01, 0x00, 0x83, 0x03, 0xc0, 0xc1 };
        byte[] last = null;
        foreach (int m in modes)
        {
            if (!CH341SetStream(IDX, (uint)m)) continue;
            byte[] b = { 0x9f, 0, 0, 0 };
            if (!Xfer(b)) continue;
            if (b[1] != 0x00 && b[1] != 0xFF) last = b;
            if (b[1] == 0xEF && b[2] == 0x40 && b[3] == 0x17) { mode = m; return "OK"; }
        }
        if (last == null) return "NOCHIP";
        return String.Format("{0:x2} {1:x2} {2:x2}", last[1], last[2], last[3]);
    }

    /// Уникальный номер экземпляра чипа (команда 0x4B). Только для отчёта.
    public static string UniqueId()
    {
        try
        {
            byte[] b = new byte[5 + 8];
            b[0] = 0x4B;
            if (!Xfer(b)) return "";
            StringBuilder s = new StringBuilder();
            bool any = false;
            for (int i = 5; i < 13; i++) { s.Append(b[i].ToString("X2")); if (b[i] != 0 && b[i] != 0xFF) any = true; }
            return any ? s.ToString() : "";
        }
        catch { return ""; }
    }

    public static void Resume() { CH341SetStream(IDX, (uint)mode); }

    private static byte Sr1() { byte[] b = { 0x05, 0 }; Xfer(b); return b[1]; }
    private static byte Sr2() { byte[] b = { 0x35, 0 }; Xfer(b); return b[1]; }
    private static void Wren() { byte[] b = { 0x06 }; Xfer(b); }
    private static void WaitBusy()
    {
        DateTime t = DateTime.Now;
        while ((Sr1() & 1) != 0)
            if ((DateTime.Now - t).TotalSeconds > 8) throw new Exception("chip timeout");
    }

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
        Xfer(b); WaitBusy();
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

    /// Читает кусок в готовый буфер.
    public static void ReadInto(byte[] dst, int start, int len)
    {
        const int CH = 1024;
        byte[] c = new byte[4 + CH];
        for (int a = start; a < start + len; a += CH)
        {
            c[0] = 3; c[1] = (byte)(a >> 16); c[2] = (byte)(a >> 8); c[3] = (byte)a;
            Array.Clear(c, 4, CH);
            if (!Xfer(c)) throw new Exception("read failed");
            Buffer.BlockCopy(c, 4, dst, a, CH);
        }
    }

    /// Стирание одного сектора 4 КБ.
    public static void EraseSector(int s)
    {
        Wren();
        byte[] e = { 0x20, (byte)(s >> 16), (byte)(s >> 8), (byte)s };
        Xfer(e); WaitBusy();
    }
    /// Программирование одной страницы 256 байт из общего образа.
    public static void WritePage(byte[] image, int a)
    {
        Wren();
        byte[] p = new byte[4 + PAGE];
        p[0] = 0x02; p[1] = (byte)(a >> 16); p[2] = (byte)(a >> 8); p[3] = (byte)a;
        Buffer.BlockCopy(image, a, p, 4, PAGE);
        Xfer(p); WaitBusy();
    }
    /// Стирает и записывает один сектор целиком.
    public static void WriteSector(byte[] image, int s)
    {
        EraseSector(s);
        for (int o = 0; o < SECTOR; o += PAGE) WritePage(image, s + o);
    }

    // ---- чистые помощники: циклы по 8 МБ из PowerShell идут секундами, отсюда — мгновенно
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
            for (int k = 0; k < SECTOR; k++)
                if (a[s + k] != b[s + k]) { list.Add(s); break; }
        return list.ToArray();
    }

    /// Строка hex-дампа: адрес, 16 байт, ASCII. Для потока на экране.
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
        s.Append(" |");
        for (int i = 0; i < 16; i++)
        {
            int a = off + i;
            byte v = a < d.Length ? d[a] : (byte)32;
            s.Append(v >= 32 && v < 127 ? (char)v : '.');
        }
        s.Append('|');
        return s.ToString();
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
'@

# ----------------------------------------------------------------- свои элементы
# Штатные WinForms-элементы рисуются как в Windows 95. Всё, что видно на экране,
# рисуем сами через GDI+: карточки, кнопки, статусы, переключатель, консоль.
# Размеры внутри масштабируются через Theme.Scale — его задаёт PowerShell.
Add-Type -ReferencedAssemblies System.Windows.Forms, System.Drawing -TypeDefinition @'
using System;
using System.Text;
using System.Collections.Generic;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Runtime.InteropServices;
using System.Windows.Forms;

namespace KitUi
{
    public static class Theme
    {
        public static float Scale = 1f;
        public static int S(double v) { return (int)Math.Round(v * Scale); }
        public static Color H(string s) { return ColorTranslator.FromHtml(s); }

        // Чёрно-белая тема. Весь интерфейс живёт на чёрном и строит иерархию
        // яркостью: белый — главное, серый — фон повествования. Цвет включается
        // ровно дважды: красный, пока идёт перебор, и зелёный, когда он удался.
        public static readonly Color Bg            = H("#000000");
        public static readonly Color Card          = H("#0B0B0B");
        public static readonly Color CardHi        = H("#141414");
        public static readonly Color Sunk          = H("#000000");
        public static readonly Color Border        = H("#232323");
        public static readonly Color BorderHi      = H("#3C3C3C");
        public static readonly Color Ink           = H("#FFFFFF");
        public static readonly Color Ink2          = H("#C9C9C9");
        public static readonly Color Muted         = H("#8A8A8A");
        public static readonly Color Accent        = H("#FFFFFF");
        public static readonly Color AccentHover   = H("#FFFFFF");
        public static readonly Color AccentDown    = H("#CFCFCF");
        public static readonly Color OnAccent      = H("#000000");
        public static readonly Color Cyan          = H("#C9C9C9");
        public static readonly Color Warn          = H("#FF3B30");
        public static readonly Color Amber         = H("#FFFFFF");
        public static readonly Color Good          = H("#2FD16B");
        public static readonly Color Violet        = H("#C9C9C9");
        public static readonly Color Disabled      = H("#0A0A0A");
        public static readonly Color DisabledText  = H("#707070");
        public static readonly Color DisabledBorder= H("#1A1A1A");
        public static readonly Color HoverFill     = H("#161616");
        public static readonly Color DownFill      = H("#101010");
        public static readonly Color Header        = H("#000000");
        public static readonly Color HeaderSub     = H("#8A8A8A");
        public static readonly Color Track         = H("#1C1C1C");
        public static readonly Color TrackOff      = H("#3C3C3C");
        public static readonly Color Hex           = H("#6E6E6E");

        public static Color Fore(string st)
        {
            switch (st)
            {
                case "ok":   return Ink;
                case "good": return Good;
                case "bad":  return Warn;
                case "work": return Cyan;
                case "hint": return Amber;
                default:     return Muted;
            }
        }
        public static Color Tint(string st)
        {
            switch (st)
            {
                case "ok":   return H("#161616");
                case "good": return H("#07180E");
                case "bad":  return H("#1E0A08");
                case "work": return H("#121212");
                case "hint": return H("#161616");
                default:     return H("#101010");
            }
        }
        public static Color Edge(string st)
        {
            switch (st)
            {
                case "ok":   return H("#4A4A4A");
                case "good": return H("#1C5334");
                case "bad":  return H("#5A1A15");
                case "work": return H("#2E2E2E");
                case "hint": return H("#3C3C3C");
                default:     return H("#232323");
            }
        }
        public static Color Role(int r)
        {
            switch (r)
            {
                case 0:  return Muted;
                case 2:  return Ink;      // успех обычного шага — просто ярче
                case 3:  return Warn;     // ошибка и перебор
                case 4:  return Amber;
                case 5:  return Cyan;
                case 6:  return Ink;
                case 7:  return Hex;
                case 8:  return Violet;
                case 9:  return Good;     // подбор удался
                default: return Ink2;
            }
        }

        /// Шрифты создаются в пикселях, а не в пунктах: пункты Windows масштабирует
        /// сама по системному DPI, и тогда текст живёт по одному масштабу, а короба
        /// под него — по другому (Scale). На маленьком экране Scale приходится
        /// занижать, чтобы окно влезло, — с пунктами текст полез бы из коробов.
        /// При Scale = системный DPI/96 размер совпадает с прежним пунктовым.
        static float Px(float pt) { return pt * 96f / 72f * Scale; }
        public static Font UI(float pt, bool semibold)
        {
            if (semibold)
            {
                try { return new Font(new FontFamily("Segoe UI Semibold"), Px(pt), FontStyle.Regular, GraphicsUnit.Pixel); }
                catch { return new Font("Segoe UI", Px(pt), FontStyle.Bold, GraphicsUnit.Pixel); }
            }
            return new Font("Segoe UI", Px(pt), FontStyle.Regular, GraphicsUnit.Pixel);
        }
        static string monoName;
        public static Font Mono(float pt, bool bold)
        {
            if (monoName == null)
            {
                monoName = "Courier New";
                string[] want = new string[] { "Cascadia Mono", "Consolas", "Lucida Console" };
                foreach (string n in want)
                {
                    try { FontFamily ff = new FontFamily(n); monoName = ff.Name; ff.Dispose(); break; }
                    catch { }
                }
            }
            return new Font(monoName, Px(pt), bold ? FontStyle.Bold : FontStyle.Regular, GraphicsUnit.Pixel);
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
        public const TextFormatFlags Line = TextFormatFlags.NoPadding | TextFormatFlags.SingleLine | TextFormatFlags.NoPrefix | TextFormatFlags.EndEllipsis;
        public static void Styles(Control c, ControlStyles extra)
        {
            var m = typeof(Control).GetMethod("SetStyle", System.Reflection.BindingFlags.NonPublic | System.Reflection.BindingFlags.Instance);
            m.Invoke(c, new object[] { ControlStyles.OptimizedDoubleBuffer | ControlStyles.AllPaintingInWmPaint | ControlStyles.UserPaint | ControlStyles.ResizeRedraw | extra, true });
        }
        /// Разрядка надписи. Между буквами — тонкий пробел (U+2009), а не
        /// обычный: обычный в моношрифте равен целому знаку, и «ШАГ 3»
        /// расползается на полкнопки. Работает только с пропорциональным
        /// шрифтом — в моно все пробелы одной ширины.
        public static string Spread(string s)
        {
            if (string.IsNullOrEmpty(s)) return "";
            StringBuilder b = new StringBuilder(s.Length * 2);
            for (int i = 0; i < s.Length; i++)
            {
                char c = s[i];
                // Пробел между словами — полукруглый (U+2002): обычный рядом
                // с разряженными буквами не читается, слова слипаются в одно.
                if (c == ' ') { b.Append(' '); continue; }
                if (i > 0 && s[i - 1] != ' ') b.Append(' ');
                b.Append(c);
            }
            return b.ToString();
        }
    }

    /// Плоская поверхность-подложка: заливка и необязательная линия снизу.
    public class Surface : Panel
    {
        public Color Fill = Theme.Bg;
        public Color Rule = Color.Empty;
        public Surface() { Theme.Styles(this, 0); }
        protected override void OnPaintBackground(PaintEventArgs e)
        {
            var g = e.Graphics;
            using (var b = new SolidBrush(Fill)) g.FillRectangle(b, ClientRectangle);
            if (Rule != Color.Empty)
                using (var p = new Pen(Rule)) g.DrawLine(p, 0, Height - 1, Width, Height - 1);
        }
    }

    /// Карточка со скруглением на общем фоне.
    public class Card : Panel
    {
        public int Radius = 10;
        public Color Fill = Theme.Card;
        public Color Line = Theme.Border;
        public Card() { Theme.Styles(this, 0); BackColor = Theme.Card; }
        protected override void OnPaintBackground(PaintEventArgs e)
        {
            var g = e.Graphics; Theme.Prep(g);
            using (var b = new SolidBrush(Theme.ParentBg(this))) g.FillRectangle(b, ClientRectangle);
            var r = new RectangleF(0.5f, 0.5f, Width - 1, Height - 1);
            using (var p = Theme.Round(r, Theme.S(Radius)))
            using (var b = new SolidBrush(Fill))
            using (var pen = new Pen(Line))
            { g.FillPath(b, p); g.DrawPath(pen, p); }
        }
    }

    /// Статус-пилюля: короткий текст на тонированной подложке с тонкой рамкой.
    public class StatusPill : Control
    {
        string st = "wait";
        public StatusPill() { Theme.Styles(this, 0); }
        public void Set(string text, string state) { st = state == null ? "wait" : state; Text = text == null ? "" : text; Invalidate(); }
        protected override void OnPaint(PaintEventArgs e)
        {
            var g = e.Graphics; Theme.Prep(g);
            using (var b = new SolidBrush(Theme.ParentBg(this))) g.FillRectangle(b, ClientRectangle);
            if (Text.Length == 0) return;
            using (var f = Theme.Mono(8.25f, false))
            {
                var sz = TextRenderer.MeasureText(g, Text, f, new Size(int.MaxValue, int.MaxValue), Theme.Line);
                int padX = Theme.S(10);
                int w = Math.Min(Width, sz.Width + padX * 2);
                var r = new RectangleF(0.5f, 0.5f, w - 1, Height - 1);
                using (var p = Theme.Round(r, (Height - 1) / 2f))
                using (var b = new SolidBrush(Theme.Tint(st)))
                using (var pen = new Pen(Theme.Edge(st)))
                { g.FillPath(b, p); g.DrawPath(pen, p); }
                TextRenderer.DrawText(g, Text, f, new Rectangle(padX, 0, w - padX * 2, Height), Theme.Fore(st),
                    Theme.Line | TextFormatFlags.VerticalCenter | TextFormatFlags.Left);
            }
        }
    }

    /// Кнопка. Primary — заливка акцентом (текущий шаг), с мягким ореолом.
    /// Quiet — текстовая ссылка без рамки. Kicker — маленькая надпись сверху.
    public class ModernButton : Control
    {
        string kicker = ""; bool primary, quiet, hover, down, large;
        public string Kicker  { get { return kicker; }  set { kicker = value == null ? "" : value; Invalidate(); } }
        public bool   Primary { get { return primary; } set { primary = value; Invalidate(); } }
        public bool   Quiet   { get { return quiet; }   set { quiet = value; Invalidate(); } }
        /// Главная кнопка окна: крупная надпись пропорциональным шрифтом.
        public bool   Large   { get { return large; }   set { large = value; Invalidate(); } }
        /// Итог, а не кнопка: зелёная плашка «сделано». Не реагирует на мышь,
        /// но читается — в отличие от погашенной кнопки, где контраст 2:1.
        public bool   Done    { get { return done; }    set { done = value; Cursor = value ? Cursors.Default : Cursors.Hand; Invalidate(); } }
        bool done;
        public ModernButton()
        {
            Theme.Styles(this, ControlStyles.Selectable | ControlStyles.StandardClick);
            Cursor = Cursors.Hand; TabStop = true;
        }
        public void PerformClick() { if (Enabled) OnClick(EventArgs.Empty); }
        protected override void OnTextChanged(EventArgs e) { base.OnTextChanged(e); Invalidate(); }
        protected override void OnEnabledChanged(EventArgs e) { base.OnEnabledChanged(e); hover = down = false; Cursor = (Enabled && !done) ? Cursors.Hand : Cursors.Default; Invalidate(); }
        protected override void OnMouseEnter(EventArgs e) { base.OnMouseEnter(e); hover = true; Invalidate(); }
        protected override void OnMouseLeave(EventArgs e) { base.OnMouseLeave(e); hover = false; down = false; Invalidate(); }
        protected override void OnMouseDown(MouseEventArgs e) { base.OnMouseDown(e); if (e.Button == MouseButtons.Left) { down = true; Focus(); Invalidate(); } }
        protected override void OnMouseUp(MouseEventArgs e) { base.OnMouseUp(e); down = false; Invalidate(); }
        protected override void OnGotFocus(EventArgs e) { base.OnGotFocus(e); Invalidate(); }
        protected override void OnLostFocus(EventArgs e) { base.OnLostFocus(e); Invalidate(); }
        protected override bool IsInputKey(Keys k) { return k == Keys.Enter || k == Keys.Space || base.IsInputKey(k); }
        protected override void OnKeyDown(KeyEventArgs e)
        {
            base.OnKeyDown(e);
            if (e.KeyCode == Keys.Enter || e.KeyCode == Keys.Space) { PerformClick(); e.Handled = true; }
        }
        protected override void OnPaint(PaintEventArgs e)
        {
            var g = e.Graphics; Theme.Prep(g);
            Color pbg = Theme.ParentBg(this);
            using (var b = new SolidBrush(pbg)) g.FillRectangle(b, ClientRectangle);

            Color fill, border, fore, kick;
            if (done)
            {
                fill = Theme.Tint("good"); border = Theme.Edge("good");
                fore = Theme.Good; kick = Theme.Good;
            }
            else if (quiet)
            {
                fill = (hover || down) && Enabled ? Theme.HoverFill : pbg;
                border = fill;
                fore = !Enabled ? Theme.DisabledText : ((hover || down) ? Theme.Accent : Theme.Muted);
                kick = fore;
            }
            else if (!Enabled)
            {
                fill = Theme.Disabled; border = Theme.DisabledBorder;
                fore = Theme.DisabledText; kick = Theme.DisabledText;
            }
            else if (primary)
            {
                fill = down ? Theme.AccentDown : (hover ? Theme.AccentHover : Theme.Accent);
                border = fill; fore = Theme.OnAccent; kick = Color.FromArgb(170, Theme.OnAccent);
            }
            else
            {
                fill = down ? Theme.DownFill : (hover ? Theme.HoverFill : Theme.CardHi);
                border = (hover || down) ? Theme.BorderHi : Theme.Border;
                fore = Theme.Ink; kick = Theme.Muted;
            }

            int rad = Theme.S(quiet ? 6 : 8);
            if (primary && Enabled && !quiet && !done)
                for (int i = 3; i >= 1; i--)
                    using (var gp = Theme.Round(new RectangleF(-i, -i, Width + i * 2 - 1, Height + i * 2 - 1), rad + i))
                    using (var pen = new Pen(Color.FromArgb(11 * (4 - i), Theme.Accent)))
                        g.DrawPath(pen, gp);

            var r = new RectangleF(0.5f, 0.5f, Width - 1, Height - 1);
            using (var p = Theme.Round(r, rad))
            {
                using (var b = new SolidBrush(fill)) g.FillPath(b, p);
                using (var pen = new Pen(border)) g.DrawPath(pen, p);
            }
            if (Focused && Enabled && !quiet)
                using (var p = Theme.Round(new RectangleF(2.5f, 2.5f, Width - 5, Height - 5), Math.Max(1, rad - 2)))
                using (var pen = new Pen(primary ? Color.FromArgb(120, Theme.OnAccent) : Theme.Accent)) g.DrawPath(pen, p);

            var flags = Theme.Line | TextFormatFlags.HorizontalCenter | TextFormatFlags.VerticalCenter;
            if (kicker.Length > 0)
            {
                int kh = Theme.S(15), th = Theme.S(23);
                int top = (Height - kh - th) / 2;
                using (var f = Theme.UI(8f, true))
                    TextRenderer.DrawText(g, Theme.Spread(kicker), f, new Rectangle(0, top, Width, kh), kick, flags);
                using (var f = Theme.UI(11f, true))
                    TextRenderer.DrawText(g, Text, f, new Rectangle(0, top + kh, Width, th), fore, flags);
            }
            else if (large)
            {
                using (var f = Theme.UI(12f, true))
                    TextRenderer.DrawText(g, Text, f, ClientRectangle, fore, flags);
            }
            else
            {
                using (var f = Theme.Mono(quiet ? 8.5f : 9f, false))
                    TextRenderer.DrawText(g, Text, f, ClientRectangle, fore, flags);
            }
        }
    }

    /// Полоса шагов: кружок с номером или галочкой, подпись, соединительная
    /// линия до следующего. Пройденный шаг — контур с галочкой, текущий —
    /// залитый кружок, будущий — приглушённый. Шаг кликабелен: это запасной
    /// путь, если человеку нужно вернуться и повторить, например, проверку.
    public class StepBar : Control
    {
        public string[] Titles = new string[] { "", "", "" };
        public int[]    States = new int[] { 0, 0, 0 };        // 0 впереди, 1 сейчас, 2 пройден
        public bool[]   Live   = new bool[] { true, true, true };
        int hover = -1, down = -1;
        int[] cx = new int[3], cw = new int[3];
        public int ClickedIndex = -1;
        public event EventHandler StepClicked;

        public StepBar() { Theme.Styles(this, ControlStyles.StandardClick); }
        protected override void OnMouseDown(MouseEventArgs e)
        {
            base.OnMouseDown(e);
            int i = HitAt(e.X);
            if (i >= 0 && Live[i]) { down = i; Invalidate(); }
        }
        protected override void OnMouseUp(MouseEventArgs e) { base.OnMouseUp(e); down = -1; Invalidate(); }
        protected override void OnEnabledChanged(EventArgs e)
        {
            base.OnEnabledChanged(e);
            hover = down = -1; Cursor = Cursors.Default; Invalidate();
        }
        public void Set(int i, string title, int state, bool live)
        {
            Titles[i] = title == null ? "" : title;
            States[i] = state;
            Live[i]   = live;
            Invalidate();
        }
        int HitAt(int x)
        {
            for (int i = 0; i < 3; i++) if (x >= cx[i] && x < cx[i] + cw[i]) return i;
            return -1;
        }
        protected override void OnMouseMove(MouseEventArgs e)
        {
            base.OnMouseMove(e);
            int h = HitAt(e.X);
            if (h == hover) return;
            hover = h;
            Cursor = (h >= 0 && Live[h] && Enabled) ? Cursors.Hand : Cursors.Default;
            Invalidate();
        }
        protected override void OnMouseLeave(EventArgs e)
        {
            base.OnMouseLeave(e); hover = -1; Cursor = Cursors.Default; Invalidate();
        }
        protected override void OnMouseClick(MouseEventArgs e)
        {
            base.OnMouseClick(e);
            int i = HitAt(e.X);
            if (i < 0 || !Live[i]) return;
            ClickedIndex = i;
            var h = StepClicked;
            if (h != null) h(this, EventArgs.Empty);
        }
        protected override void OnPaint(PaintEventArgs e)
        {
            var g = e.Graphics; Theme.Prep(g);
            using (var b = new SolidBrush(Theme.ParentBg(this))) g.FillRectangle(b, ClientRectangle);
            int n = 3, d = Theme.S(20), gap = Theme.S(10), pad = Theme.S(6);
            using (var f  = Theme.UI(9.5f, false))
            using (var fb = Theme.UI(9.5f, true))
            using (var fn = Theme.Mono(8f, true))
            {
                int[] tw = new int[n]; int sum = 0;
                for (int i = 0; i < n; i++)
                {
                    tw[i] = TextRenderer.MeasureText(g, Titles[i], States[i] == 1 ? fb : f,
                                                     new Size(int.MaxValue, int.MaxValue), Theme.Line).Width;
                    sum += d + gap + tw[i];
                }
                int link = Math.Max(Theme.S(16), (Width - sum - pad * 2) / (n - 1));
                int x = pad, cy = Height / 2;
                for (int i = 0; i < n; i++)
                {
                    bool act = Enabled && Live[i];
                    bool lit = States[i] != 0 || (hover == i && act);
                    Color ink = lit ? Theme.Ink : Theme.Muted;
                    cx[i] = x - pad; cw[i] = d + gap + tw[i] + pad * 2;

                    // Отклик на мышь: подложка под шагом. Без неё кликабельная
                    // полоса выглядит нарисованной — курсор-рука сигнал слабый.
                    if (act && (hover == i || down == i))
                        using (var p = Theme.Round(new RectangleF(cx[i], Theme.S(1), cw[i] - Theme.S(2), Height - Theme.S(2)), Theme.S(7)))
                        using (var b = new SolidBrush(down == i ? Theme.DownFill : Theme.HoverFill))
                            g.FillPath(b, p);

                    var rc = new RectangleF(x, cy - d / 2f, d, d);
                    if (States[i] == 1)
                    {
                        using (var b = new SolidBrush(Theme.Ink)) g.FillEllipse(b, rc);
                        TextRenderer.DrawText(g, (i + 1).ToString(), fn, new Rectangle(x, cy - d / 2, d, d),
                            Theme.OnAccent, Theme.Line | TextFormatFlags.HorizontalCenter | TextFormatFlags.VerticalCenter);
                    }
                    else if (States[i] == 2)
                    {
                        using (var pen = new Pen(Theme.BorderHi)) g.DrawEllipse(pen, rc);
                        using (var pen = new Pen(Theme.Ink, Math.Max(1.4f, (float)Theme.S(1.6))))
                        {
                            pen.StartCap = LineCap.Round; pen.EndCap = LineCap.Round;
                            float mx = x + d / 2f;
                            g.DrawLines(pen, new PointF[] {
                                new PointF(mx - d * 0.21f, cy + d * 0.02f),
                                new PointF(mx - d * 0.06f, cy + d * 0.17f),
                                new PointF(mx + d * 0.23f, cy - d * 0.18f) });
                        }
                    }
                    else
                    {
                        using (var pen = new Pen(hover == i && act ? Theme.BorderHi : Theme.Border)) g.DrawEllipse(pen, rc);
                        TextRenderer.DrawText(g, (i + 1).ToString(), fn, new Rectangle(x, cy - d / 2, d, d),
                            ink, Theme.Line | TextFormatFlags.HorizontalCenter | TextFormatFlags.VerticalCenter);
                    }
                    x += d + gap;
                    TextRenderer.DrawText(g, Titles[i], States[i] == 1 ? fb : f, new Rectangle(x, 0, tw[i], Height),
                        ink, Theme.Line | TextFormatFlags.Left | TextFormatFlags.VerticalCenter);
                    x += tw[i];
                    if (i < n - 1)
                    {
                        using (var pen = new Pen(States[i] == 2 ? Theme.BorderHi : Theme.Border))
                            g.DrawLine(pen, x + Theme.S(10), cy, x + link - Theme.S(10), cy);
                        x += link;
                    }
                }
            }
        }
    }

    /// Строка с переключателем: заголовок, описание, справа — метка состояния
    /// и сам переключатель. Кликабельна целиком.
    public class OptionRow : Control
    {
        bool chk, hover, beta; string title = "", desc = "", tag = "", tagState = "wait";
        public event EventHandler CheckedChanged;
        /// Значок «BETA» у заголовка: функция рабочая, но проверена не на всех блоках.
        public bool Beta { get { return beta; } set { beta = value; Invalidate(); } }
        public bool Checked
        {
            get { return chk; }
            set { if (chk == value) return; chk = value; Invalidate(); var h = CheckedChanged; if (h != null) h(this, EventArgs.Empty); }
        }
        public string Title       { get { return title; } set { title = value == null ? "" : value; Invalidate(); } }
        public string Description { get { return desc; }  set { desc = value == null ? "" : value;  Invalidate(); } }
        public void SetTag(string text, string state) { tag = text == null ? "" : text; tagState = state == null ? "wait" : state; Invalidate(); }
        public OptionRow()
        {
            Theme.Styles(this, ControlStyles.Selectable | ControlStyles.StandardClick);
            Cursor = Cursors.Hand; TabStop = true;
        }
        protected override void OnEnabledChanged(EventArgs e) { base.OnEnabledChanged(e); hover = false; Cursor = Enabled ? Cursors.Hand : Cursors.Default; Invalidate(); }
        protected override void OnMouseEnter(EventArgs e) { base.OnMouseEnter(e); hover = true; Invalidate(); }
        protected override void OnMouseLeave(EventArgs e) { base.OnMouseLeave(e); hover = false; Invalidate(); }
        protected override void OnClick(EventArgs e) { base.OnClick(e); if (Enabled) { Focus(); Checked = !Checked; } }
        protected override void OnGotFocus(EventArgs e) { base.OnGotFocus(e); Invalidate(); }
        protected override void OnLostFocus(EventArgs e) { base.OnLostFocus(e); Invalidate(); }
        protected override bool IsInputKey(Keys k) { return k == Keys.Space || base.IsInputKey(k); }
        protected override void OnKeyDown(KeyEventArgs e) { base.OnKeyDown(e); if (e.KeyCode == Keys.Space && Enabled) { Checked = !Checked; e.Handled = true; } }
        protected override void OnPaint(PaintEventArgs e)
        {
            var g = e.Graphics; Theme.Prep(g);
            using (var b = new SolidBrush(Theme.ParentBg(this))) g.FillRectangle(b, ClientRectangle);
            // Включённая опция переворачивает цвета: поле становится белым,
            // надписи и переключатель — чёрными. В списке сразу видно выбранное.
            bool on = chk && Enabled;
            Color field = on ? (hover || Focused ? Theme.H("#E6E6E6") : Theme.Ink)
                             : ((Enabled && (hover || Focused)) ? Theme.HoverFill : Color.Empty);
            if (field != Color.Empty)
                using (var p = Theme.Round(new RectangleF(0.5f, 0.5f, Width - 1, Height - 1), Theme.S(8)))
                using (var b = new SolidBrush(field)) g.FillPath(b, p);

            Color ink  = on ? Theme.OnAccent : (Enabled ? Theme.Ink   : Theme.DisabledText);
            Color ink2 = on ? Theme.H("#454545") : (Enabled ? Theme.Muted : Theme.DisabledText);

            int sw = Theme.S(42), sh = Theme.S(24), pad = Theme.S(14);
            int sx = Width - pad - sw, sy = (Height - sh) / 2;
            Color track = !Enabled ? Theme.Disabled : (chk ? Theme.OnAccent : Theme.TrackOff);
            using (var p = Theme.Round(new RectangleF(sx, sy, sw, sh), sh / 2f))
            using (var b = new SolidBrush(track)) g.FillPath(b, p);
            int kd = sh - Theme.S(6);
            int kx = chk ? (sx + sw - Theme.S(3) - kd) : (sx + Theme.S(3));
            using (var b = new SolidBrush(!Enabled ? Theme.DisabledBorder : (chk ? Theme.Ink : Theme.Ink2)))
                g.FillEllipse(b, kx, sy + Theme.S(3), kd, kd);

            int right = sx - Theme.S(12);
            if (tag.Length > 0)
            {
                using (var f = Theme.Mono(8.25f, false))
                {
                    var sz = TextRenderer.MeasureText(g, tag, f, new Size(int.MaxValue, int.MaxValue), Theme.Line);
                    int padX = Theme.S(10), h = Theme.S(20);
                    int tw = sz.Width + padX * 2;
                    int x = right - tw;
                    var st = Enabled ? tagState : "wait";
                    // На перевёрнутом поле пилюля тоже переворачивается, иначе
                    // тёмная плашка на белом смотрится дырой.
                    Color pf = on ? Theme.H("#DCDCDC") : Theme.Tint(st);
                    Color pe = on ? Theme.H("#A8A8A8") : Theme.Edge(st);
                    Color pt = on ? Theme.OnAccent     : Theme.Fore(st);
                    using (var p = Theme.Round(new RectangleF(x + 0.5f, (Height - h) / 2f + 0.5f, tw - 1, h - 1), (h - 1) / 2f))
                    using (var b = new SolidBrush(pf))
                    using (var pen = new Pen(pe))
                    { g.FillPath(b, p); g.DrawPath(pen, p); }
                    TextRenderer.DrawText(g, tag, f, new Rectangle(x + padX, (Height - h) / 2, tw - padX * 2, h), pt,
                        Theme.Line | TextFormatFlags.VerticalCenter | TextFormatFlags.Left);
                    right = x - Theme.S(12);
                }
            }

            int tx = Theme.S(16), ty = Theme.S(10);
            using (var f = Theme.UI(10f, true))
            {
                TextRenderer.DrawText(g, title, f, new Rectangle(tx, ty, right - tx, Theme.S(22)),
                    ink, Theme.Line | TextFormatFlags.VerticalCenter | TextFormatFlags.Left);
                if (beta)
                {
                    int tw = TextRenderer.MeasureText(g, title, f, new Size(int.MaxValue, int.MaxValue), Theme.Line).Width;
                    using (var fb = Theme.Mono(6.5f, true))
                    {
                        string bt = "BETA";
                        var bs = TextRenderer.MeasureText(g, bt, fb, new Size(int.MaxValue, int.MaxValue), Theme.Line);
                        int bw = bs.Width + Theme.S(9), bh = Theme.S(13);
                        int bx = tx + tw + Theme.S(8), by = ty + (Theme.S(22) - bh) / 2;
                        if (bx + bw <= right)
                        {
                            // Значок — сплошная заливка: белая на тёмном поле и
                            // чёрная на перевёрнутом, чтобы он всегда читался.
                            Color bbg = on ? Theme.OnAccent : (Enabled ? Theme.Ink : Theme.DisabledText);
                            Color bfg = on ? Theme.Ink      : Theme.OnAccent;
                            using (var p = Theme.Round(new RectangleF(bx, by, bw, bh), bh / 2f))
                            using (var b = new SolidBrush(bbg)) g.FillPath(b, p);
                            TextRenderer.DrawText(g, bt, fb, new Rectangle(bx, by, bw, bh), bfg,
                                Theme.Line | TextFormatFlags.HorizontalCenter | TextFormatFlags.VerticalCenter);
                        }
                    }
                }
            }
            using (var f = Theme.UI(8.75f, false))
                TextRenderer.DrawText(g, desc, f, new Rectangle(tx, ty + Theme.S(24), right - tx, Height - ty - Theme.S(24) - Theme.S(6)),
                    ink2,
                    TextFormatFlags.WordBreak | TextFormatFlags.Left | TextFormatFlags.Top | TextFormatFlags.NoPadding | TextFormatFlags.NoPrefix | TextFormatFlags.EndEllipsis);
        }
    }

    /// Тонкий прогресс: дорожка, акцентная заливка и светлая кромка впереди.
    public class SlimProgress : Control
    {
        int val;
        public bool Indet = false;
        public float Phase = 0f;
        public int Value { get { return val; } set { val = Math.Max(0, Math.Min(100, value)); Invalidate(); } }
        public SlimProgress() { Theme.Styles(this, 0); }
        protected override void OnPaint(PaintEventArgs e)
        {
            var g = e.Graphics; Theme.Prep(g);
            using (var b = new SolidBrush(Theme.ParentBg(this))) g.FillRectangle(b, ClientRectangle);
            float rad = Height / 2f;
            using (var p = Theme.Round(new RectangleF(0, 0, Width, Height), rad))
            using (var b = new SolidBrush(Theme.Track)) g.FillPath(b, p);

            if (Indet)
            {
                float w = Width * 0.22f;
                float x = (Width + w) * ((Phase % 6.2832f) / 6.2832f) - w;
                float xx = Math.Max(0, x);
                float ww = Math.Min(w, Width - xx);
                if (ww > 1)
                    using (var p = Theme.Round(new RectangleF(xx, 0, ww, Height), rad))
                    using (var b = new SolidBrush(Theme.Accent)) g.FillPath(b, p);
                return;
            }
            int fw = (int)Math.Round(Width * val / 100.0);
            if (fw <= 0) return;
            using (var p = Theme.Round(new RectangleF(0, 0, Math.Max(fw, Height), Height), rad))
            using (var b = new SolidBrush(Theme.Accent)) g.FillPath(b, p);
            if (fw > Height)
                using (var b = new SolidBrush(Color.FromArgb(160, Color.White)))
                    g.FillRectangle(b, fw - Theme.S(2), 0, Theme.S(2), Height);
        }
    }

    /// Консоль: моноширинные строки с ролью-цветом, кольцевой буфер,
    /// колесо мыши прокручивает назад, курсор и полоса развёртки.
    public class ConsoleView : Control
    {
        class Ln { public string T; public int R; }
        List<Ln> lines = new List<Ln>();
        int scroll = 0;
        Font fnt, fnb;
        int lh, pad;
        public int Limit = 6000;
        public bool Caret = false;
        bool caretOn = true;
        public float Sweep = -1f;


        public ConsoleView()
        {
            Theme.Styles(this, 0);
            BackColor = Theme.Sunk;
            fnt = Theme.Mono(8.75f, false);
            fnb = Theme.Mono(8.75f, true);
            lh  = TextRenderer.MeasureText("0", fnt).Height + Theme.S(1);
            pad = Theme.S(9);
        }
        public int Rows { get { return Math.Max(1, (Height - pad * 2) / lh); } }
        public int Count { get { return lines.Count; } }
        public void Add(string t, int r)
        {
            Ln l = new Ln(); l.T = t == null ? "" : t; l.R = r;
            lines.Add(l);
            if (lines.Count > Limit)
            {
                int cut = lines.Count - Limit;
                lines.RemoveRange(0, cut);
                if (scroll > 0) scroll = Math.Max(0, scroll - cut);
            }
            // Если человек отмотал назад — держим показанное место, а не дёргаем
            // его вниз на каждой новой строке: во время записи строки идут
            // потоком, и иначе прочитать что-либо выше просто невозможно.
            if (scroll > 0)
            {
                scroll++;
                int max = Math.Max(0, lines.Count - Rows);
                if (scroll > max) scroll = max;
            }
            Invalidate();
        }
        public void SetLast(string t) { if (lines.Count > 0) { lines[lines.Count - 1].T = t == null ? "" : t; Invalidate(); } }
        /// То же, но и с новым цветом строки: перебор идёт красным, а как
        /// только он сошёлся — та же строка становится зелёной.
        public void SetLast(string t, int r)
        {
            if (lines.Count == 0) return;
            lines[lines.Count - 1].T = t == null ? "" : t;
            lines[lines.Count - 1].R = r;
            Invalidate();
        }
        /// Обновить строку, отсчитывая от конца (0 — последняя). Нужно, когда
        /// на экране одновременно живут несколько строк: восемь потоков подбора
        /// крутятся каждый в своей, а сверху набирается общий ключ.
        public void SetAt(int back, string t, int r)
        {
            int i = lines.Count - 1 - back;
            if (i < 0 || i >= lines.Count) return;
            if (t != null) lines[i].T = t;
            if (r >= 0) lines[i].R = r;
            Invalidate();
        }
        public void Clear() { lines.Clear(); scroll = 0; Invalidate(); }
        /// Вернуть журнал к последней строке. Зовём по концу операции: во время
        /// работы отмотанный вид держится, но итог человек должен увидеть.
        public void ToEnd() { if (scroll != 0) { scroll = 0; Invalidate(); } }
        public void Blink() { caretOn = !caretOn; if (Caret) Invalidate(); }
        public string AllText
        {
            get
            {
                StringBuilder b = new StringBuilder();
                foreach (Ln l in lines) b.AppendLine(l.T);
                return b.ToString();
            }
        }
        protected override void OnMouseWheel(MouseEventArgs e)
        {
            base.OnMouseWheel(e);
            int max = Math.Max(0, lines.Count - Rows);
            scroll = Math.Max(0, Math.Min(max, scroll + (e.Delta > 0 ? 3 : -3)));
            Invalidate();
        }
        protected override void OnPaint(PaintEventArgs e)
        {
            var g = e.Graphics;
            using (var b = new SolidBrush(Theme.Sunk)) g.FillRectangle(b, ClientRectangle);


            int vis = Rows;
            int start = Math.Max(0, lines.Count - vis - scroll);
            int end = Math.Min(lines.Count, start + vis);
            int y = pad;
            for (int i = start; i < end; i++)
            {
                Ln l = lines[i];
                if (l.T.Length > 0)
                    TextRenderer.DrawText(g, l.T, l.R == 6 ? fnb : fnt,
                        new Rectangle(pad, y, Width - pad * 2, lh), Theme.Role(l.R), Theme.Line);
                y += lh;
            }
            if (Caret && caretOn && scroll == 0)
            {
                int cw = TextRenderer.MeasureText(g, "0", fnt, new Size(int.MaxValue, int.MaxValue), Theme.Line).Width;
                int cx = pad, cy = y - lh;
                if (end > start && lines[end - 1].T.Length > 0)
                    cx = pad + TextRenderer.MeasureText(g, lines[end - 1].T, fnt, new Size(int.MaxValue, int.MaxValue), Theme.Line).Width + Theme.S(2);
                if (cy < pad) cy = pad;
                using (var b = new SolidBrush(Theme.Accent))
                    g.FillRectangle(b, cx, cy + Theme.S(2), Math.Max(2, cw), lh - Theme.S(5));
            }
            if (Sweep >= 0f)
            {
                Theme.Prep(g);
                int band = Theme.S(46);
                int sy = (int)(Sweep * (Height + band)) - band;
                int ry = Math.Max(0, sy);
                int rh = Math.Min(band, Height - ry);
                if (rh > 1)
                {
                    Rectangle rr = new Rectangle(0, ry, Width, rh);
                    using (var br = new LinearGradientBrush(rr,
                            Color.FromArgb(0, Theme.Accent), Color.FromArgb(18, Theme.Accent), LinearGradientMode.Vertical))
                        g.FillRectangle(br, rr);
                }
            }
            // Полоска положения: сколько журнала видно и где мы в нём. Рисуем
            // только когда есть что прокручивать, и всегда — иначе непонятно,
            // отмотано ли что-то вообще.
            if (lines.Count > vis)
            {
                int tx = Width - Theme.S(4), th = Height - pad;
                int bh = Math.Max(Theme.S(18), (int)((long)th * vis / lines.Count));
                int top = lines.Count - vis - scroll;                       // первая видимая строка
                int by = pad / 2 + (int)((long)(th - bh) * top / Math.Max(1, lines.Count - vis));
                Theme.Prep(g);
                using (var p = Theme.Round(new RectangleF(tx, by, Theme.S(3), bh), Theme.S(1.5)))
                using (var b = new SolidBrush(scroll > 0 ? Theme.Ink2 : Theme.Border)) g.FillPath(b, p);
            }
            // Плашка «отмотано» — внизу справа: вверху она закрывала бы те самые
            // строки, ради которых человек и отматывал.
            if (scroll > 0)
            {
                string tag = "  ПРОКРУЧЕНО НАЗАД  ";
                using (var f = Theme.Mono(7.5f, true))
                {
                    var sz = TextRenderer.MeasureText(g, tag, f, new Size(int.MaxValue, int.MaxValue), Theme.Line);
                    int h = Theme.S(18);
                    Rectangle r = new Rectangle(Width - sz.Width - pad - Theme.S(8), Height - h - pad / 2, sz.Width, h);
                    Theme.Prep(g);
                    using (var p = Theme.Round(r, Theme.S(9)))
                    using (var b = new SolidBrush(Theme.Tint("hint"))) g.FillPath(b, p);
                    using (var pen = new Pen(Theme.Edge("hint")))
                    using (var p = Theme.Round(new RectangleF(r.X + 0.5f, r.Y + 0.5f, r.Width - 1, r.Height - 1), Theme.S(9)))
                        g.DrawPath(pen, p);
                    TextRenderer.DrawText(g, tag, f, r, Theme.Amber, Theme.Line | TextFormatFlags.HorizontalCenter | TextFormatFlags.VerticalCenter);
                }
            }
        }
    }

    /// Логотип: зелёный скруглённый знак, внутри разомкнутое кольцо («питание»)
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
    /// умеет его таскать (за шапку) и тянуть по высоте (за нижнюю кромку) —
    /// мы лишь отвечаем на WM_NCHITTEST, что где находится.
    public class ShellForm : Form
    {
        public int CaptionHeight = 46;    // физические пиксели, задаёт PowerShell
        public int Grip = 7;              // 0 — окно не тянется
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
        protected override void WndProc(ref Message m)
        {
            if (m.Msg == 0x84)   // WM_NCHITTEST
            {
                int v = (int)m.LParam.ToInt64();
                Point p = PointToClient(new Point((short)(v & 0xFFFF), (short)((v >> 16) & 0xFFFF)));
                if (Grip > 0 && p.Y >= ClientSize.Height - Grip) { m.Result = (IntPtr)15; return; }   // HTBOTTOM
                if (p.Y < CaptionHeight) { m.Result = (IntPtr)2; return; }                            // HTCAPTION
                m.Result = (IntPtr)1; return;                                                          // HTCLIENT
            }
            if (m.Msg == 0xA3) return;   // WM_NCLBUTTONDBLCLK — двойной клик по шапке не разворачивает
            base.WndProc(ref m);
        }
        protected override void OnPaint(PaintEventArgs e)
        {
            base.OnPaint(e);
            using (var pen = new Pen(Theme.BorderHi)) e.Graphics.DrawRectangle(pen, 0, 0, Width - 1, Height - 1);
        }
    }

    /// Кнопки окна: свернуть и закрыть. Свои, потому что рамка своя.
    public class WinButton : Control
    {
        public int Kind = 1;   // 0 — свернуть, 1 — закрыть
        bool hover, down;
        public WinButton() { Theme.Styles(this, ControlStyles.StandardClick); TabStop = false; }
        protected override void OnMouseEnter(EventArgs e) { base.OnMouseEnter(e); hover = true; Invalidate(); }
        protected override void OnMouseLeave(EventArgs e) { base.OnMouseLeave(e); hover = false; down = false; Invalidate(); }
        protected override void OnMouseDown(MouseEventArgs e) { base.OnMouseDown(e); if (e.Button == MouseButtons.Left) { down = true; Invalidate(); } }
        protected override void OnMouseUp(MouseEventArgs e) { base.OnMouseUp(e); down = false; Invalidate(); }
        protected override void OnPaint(PaintEventArgs e)
        {
            var g = e.Graphics;
            Color bg = Theme.ParentBg(this);
            if (hover || down)
                bg = Kind == 1 ? (down ? Theme.H("#B8382F") : Theme.Warn) : (down ? Theme.DownFill : Theme.HoverFill);
            using (var b = new SolidBrush(bg)) g.FillRectangle(b, ClientRectangle);
            Color fg = (hover || down) ? (Kind == 1 ? Color.White : Theme.Ink) : Theme.Ink2;
            float cx = Width / 2f, cy = Height / 2f, r = Theme.S(4.5);
            using (var pen = new Pen(fg, Math.Max(1f, Theme.S(1))))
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

    /// Шапка окна: акцентная кромка сверху, логотип, название, служебная
    /// строка и индикатор связи. Для мыши прозрачна — за неё таскают окно;
    /// исключение — логотип, клик по нему открывает «О программе».
    public class TitleBar : Panel
    {
        public bool Compact = false;                 // узкая шапка для диалогов
        public string Title = "", TitleSub = "", Line2 = "", Link = "";
        public Color LinkColor = Theme.Muted;
        public int LinkRight = 16;                   // логический отступ строки связи справа
        public event EventHandler LogoClick;
        bool logoHover;

        public TitleBar() { Theme.Styles(this, 0); BackColor = Theme.Header; }
        public void SetLink(string text, Color c) { Link = text == null ? "" : text; LinkColor = c; Invalidate(); }
        public int Row1 { get { return Theme.S(Compact ? 40 : 46); } }
        public Rectangle LogoRect
        {
            get
            {
                int s = Theme.S(Compact ? 20 : 30);
                return new Rectangle(Theme.S(Compact ? 14 : 18), (Row1 - s) / 2, s, s);
            }
        }
        protected override void WndProc(ref Message m)
        {
            if (m.Msg == 0x84)
            {
                if (!Compact)
                {
                    int v = (int)m.LParam.ToInt64();
                    Point p = PointToClient(new Point((short)(v & 0xFFFF), (short)((v >> 16) & 0xFFFF)));
                    Rectangle lr = LogoRect; lr.Inflate(Theme.S(5), Theme.S(5));
                    if (lr.Contains(p)) { m.Result = (IntPtr)1; return; }    // логотип кликабелен
                }
                m.Result = (IntPtr)(-1); return;                               // остальное — прозрачно, тащим окно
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
        protected override void OnPaintBackground(PaintEventArgs e)
        {
            var g = e.Graphics;
            using (var b = new SolidBrush(Theme.Header)) g.FillRectangle(b, ClientRectangle);
            int sh = Math.Max(2, Theme.S(2));
            var sr = new Rectangle(0, 0, Math.Max(2, Width), sh);
            using (var br = new LinearGradientBrush(sr, Theme.Accent, Color.FromArgb(0, Theme.Accent), LinearGradientMode.Horizontal))
                g.FillRectangle(br, sr);
            using (var p = new Pen(Theme.Border)) g.DrawLine(p, 0, Height - 1, Width, Height - 1);
        }
        protected override void OnPaint(PaintEventArgs e)
        {
            var g = e.Graphics; Theme.Prep(g);
            Rectangle lr = LogoRect;
            if (logoHover && !Compact)
            {
                var hr = lr; hr.Inflate(Theme.S(6), Theme.S(6));
                using (var p = Theme.Round(hr, Theme.S(10)))
                using (var b = new SolidBrush(Color.FromArgb(38, Theme.Accent))) g.FillPath(b, p);
            }
            Logo.Draw(g, lr);
            int tx = lr.Right + Theme.S(Compact ? 10 : 13);
            int row1 = Row1;
            var flags = Theme.Line | TextFormatFlags.Left | TextFormatFlags.VerticalCenter;
            if (Compact)
            {
                using (var f = Theme.UI(10.5f, true))
                    TextRenderer.DrawText(g, Title, f, new Rectangle(tx, 0, Width - tx - Theme.S(50), row1), Theme.Ink, flags);
                return;
            }
            using (var f1 = Theme.UI(13f, true))
            using (var f2 = Theme.UI(10f, false))
            {
                var s1 = TextRenderer.MeasureText(g, Title, f1, new Size(int.MaxValue, int.MaxValue), Theme.Line);
                var s2 = TextRenderer.MeasureText(g, TitleSub, f2, new Size(int.MaxValue, int.MaxValue), Theme.Line);
                int y1 = (row1 - s1.Height) / 2;
                TextRenderer.DrawText(g, Title, f1, new Point(tx, y1), Theme.Ink, Theme.Line);
                int y2 = y1 + s1.Height - s2.Height - Theme.S(2);
                TextRenderer.DrawText(g, TitleSub, f2, new Point(tx + s1.Width + Theme.S(9), y2), Theme.Ink2, Theme.Line);
            }
            // Граница между строкой слева и строкой связи справа: 58 % ширины.
            // Раньше зоны перекрывались, и левая строка обрезалась на 125 %.
            int row2h = Height - row1 - Theme.S(3);
            int split = (int)(Width * 0.58);
            using (var f = Theme.Mono(8.25f, false))
                TextRenderer.DrawText(g, Line2, f, new Rectangle(tx, row1, split - tx, row2h), Theme.HeaderSub, flags);
            if (Link.Length > 0)
                using (var f = Theme.Mono(8.75f, false))
                    TextRenderer.DrawText(g, Link, f, new Rectangle(split, row1, Width - split - Theme.S(LinkRight), row2h), LinkColor,
                        Theme.Line | TextFormatFlags.Right | TextFormatFlags.VerticalCenter);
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
# Always=$true — пишется всегда; остальное — по переключателю (карточка
# переключателей появляется сама, как только в списке есть такая строка).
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

# Стенд без программатора: CPA_FAKE=путь к 8-МБ дампу. Чип подменяется
# этим файлом — читаем из него, «записываем» в него. Логика правки при этом
# проходит тот же путь, что и с живым чипом.
$FAKE = $env:CPA_FAKE
if ($FAKE -and -not (Test-Path $FAKE)) { $FAKE = $null }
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
$TESTED_PARTNO = '8614033311'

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
       Desc = 'Обнуляет счётчик неудачных стартов и возвращает загрузку на основную сторону. С этого стоит начинать, если после правки блок уходит в перезагрузку.'
       Writes = @(@{ Off = $FLAG_BOOT; Val = $SIDE_A }, @{ Off = $FLAG_BOOTBK; Val = $SIDE_A }, @{ Off = $FLAG_ERRCNT; Val = 0 }) }
    @{ Key = 'sideb'; Title = 'Переключить на запасную сторону'
       Desc = 'В памяти ГУ лежат два экземпляра прошивки. Переводит загрузку на второй — помогает, если основной повреждён.'
       Writes = @(@{ Off = $FLAG_BOOT; Val = $SIDE_B }, @{ Off = $FLAG_BOOTBK; Val = $SIDE_B }, @{ Off = $FLAG_ERRCNT; Val = 0 }) }
    @{ Key = 'service'; Title = 'Сервисный режим загрузки'
       Desc = 'Блок стартует с аварийного образа внутри самой микросхемы, минуя основную память. Нужен для восстановления через USB; обычный экран при этом не появится.'
       Writes = @(@{ Off = $FLAG_BOOT; Val = ($SIDE_A -bor 1) }, @{ Off = $FLAG_BOOTBK; Val = ($SIDE_A -bor 1) }) }
)

# ------------------------------------------------------------------------- GUI
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
[Windows.Forms.Application]::EnableVisualStyles()

# Коэффициент масштаба экрана. Размеры в коде — в «логических» пикселях 96 dpi,
# на экран уходят умноженными; шрифты считаются от того же коэффициента.
# Окончательное значение выставляется ниже, когда известна высота компоновки:
# на тесном экране масштаб приходится занижать, иначе окно не влезет.
$gfx = [Drawing.Graphics]::FromHwnd([IntPtr]::Zero)
$K   = [double]$gfx.DpiX / 96.0
$gfx.Dispose()
function Px([double]$v) { [int][Math]::Round($v * $K) }
function Pt([double]$x, [double]$y) { New-Object Drawing.Point((Px $x), (Px $y)) }
function Sz([double]$w, [double]$h) { New-Object Drawing.Size((Px $w), (Px $h)) }
function Fnt([double]$size, [bool]$semibold = $false) { [KitUi.Theme]::UI([single]$size, $semibold) }
function Mno([double]$size, [bool]$bold = $false) { [KitUi.Theme]::Mono([single]$size, $bold) }
function Col([string]$state) { [KitUi.Theme]::Fore($state) }

# Состояния для статусов и заголовка. Цвет из них достаёт тема.
$COL_OK   = 'ok'      # всё хорошо
$COL_GOOD = 'good'    # получилось — единственное зелёное состояние
$COL_BAD  = 'bad'     # мешает работе
$COL_WORK = 'work'    # идёт процесс
$COL_WAIT = 'wait'    # ещё не известно
$COL_GREY = 'muted'   # нейтрально
$COL_HINT = 'hint'    # подсказка «делай это»

# Роли строк консоли -> цвет (KitUi.Theme.Role)
# Журнал чёрно-белый; цветных ролей ровно две: $R_BAD — перебор и ошибки,
# $R_GOOD — момент, когда перебор сошёлся.
$R_DIM = 0; $R_TXT = 1; $R_OK = 2; $R_BAD = 3; $R_AMB = 4
$R_CY  = 5; $R_HD  = 6; $R_HEX = 7; $R_VI = 8; $R_GOOD = 9

# ------------------------------------------------------------- иконка и экспорт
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

    # Баннер: тёмное поле, логотип, словесный знак, строка с моделями.
    [KitUi.Theme]::Scale = 2.0
    $bw = 1400; $bh = 440
    $bmp = New-Object Drawing.Bitmap($bw, $bh)
    $g   = [Drawing.Graphics]::FromImage($bmp)
    [KitUi.Theme]::Prep($g)
    $g.TextRenderingHint = 'ClearTypeGridFit'
    $g.Clear([KitUi.Theme]::Bg)
    $sr = New-Object Drawing.Rectangle(0, 0, $bw, 6)
    $br = New-Object Drawing.Drawing2D.LinearGradientBrush($sr, [KitUi.Theme]::Accent, [Drawing.Color]::FromArgb(0, [KitUi.Theme]::Accent), [Drawing.Drawing2D.LinearGradientMode]::Horizontal)
    $g.FillRectangle($br, $sr); $br.Dispose()
    [KitUi.Logo]::Draw($g, (New-Object Drawing.RectangleF(110, 120, 200, 200)))
    # Шрифты в пикселях: в пунктах они привязались бы к DPI экрана, а не картинки.
    $f1 = New-Object Drawing.Font('Segoe UI Semibold', 78, [Drawing.FontStyle]::Regular, [Drawing.GraphicsUnit]::Pixel)
    $f2 = New-Object Drawing.Font('Segoe UI', 36, [Drawing.FontStyle]::Regular, [Drawing.GraphicsUnit]::Pixel)
    $f3 = New-Object Drawing.Font('Consolas', 21, [Drawing.FontStyle]::Regular, [Drawing.GraphicsUnit]::Pixel)
    [Windows.Forms.TextRenderer]::DrawText($g, 'CarPlay Activator', $f1, (New-Object Drawing.Point(356, 112)), [KitUi.Theme]::Ink, [KitUi.Theme]::Line)
    [Windows.Forms.TextRenderer]::DrawText($g, 'for Camry 70  ·  без JBL', $f2, (New-Object Drawing.Point(362, 214)), [KitUi.Theme]::Ink2, [KitUi.Theme]::Line)
    [Windows.Forms.TextRenderer]::DrawText($g, 'TOYOTA CAMRY XV70   ·   DENSO TEN 7"   ·   86140-33310 / 86140-33311', $f3, (New-Object Drawing.Point(364, 282)), [KitUi.Theme]::HeaderSub, [KitUi.Theme]::Line)
    $f1.Dispose(); $f2.Dispose(); $f3.Dispose()
    $pen = New-Object Drawing.Pen([KitUi.Theme]::Border); $g.DrawRectangle($pen, 0, 0, $bw - 1, $bh - 1); $pen.Dispose()
    $bmp.Save((Join-Path $out 'banner.png'), [Drawing.Imaging.ImageFormat]::Png)
    $g.Dispose(); $bmp.Dispose()
    exit 0
}

# ------------------------------------------------------------------ раскладка
# Все вертикальные позиции считаются от высоты шапки: сдвинул её — поехало всё.
$W        = 760
$MARGIN   = 26
$CW       = $W - $MARGIN * 2          # 708 — ширина содержимого
$HEAD_H   = 84
$NOW_Y    = $HEAD_H + 18              # карточка «сейчас»
$NOW_H    = 86
$LIST_Y   = $NOW_Y + $NOW_H + 12      # чеклист
$LIST_H   = 4 * 28 + 16
$BTN_TOP  = $LIST_Y + $LIST_H + 16    # полоса шагов
$STEP_H   = 28
$MAIN_H   = 50                        # главная кнопка
$OPT_Y    = $BTN_TOP + $STEP_H + 8 + $MAIN_H + 14   # дополнительно
# Высота карточки считается по числу переключателей: добавится новая опция —
# карточка и всё, что ниже, разъедутся сами.
# Нет переключателей — нет и карточки: ссылки встают сразу под кнопку.
$OPT_ROW_H = 74
$OPT_CNT   = @($Features | Where-Object { -not $_.Always }).Count
$OPT_H     = if ($OPT_CNT -gt 0) { $OPT_CNT * ($OPT_ROW_H + 2) + 4 + 12 } else { 0 }
$TOOLS_Y  = $OPT_Y + $OPT_H           # тихие ссылки
$BAR_Y    = $TOOLS_Y + 34             # полоса прогресса
$LOG_TOP  = $BAR_Y + 20               # консоль
$BASE_H   = $LOG_TOP + 302

$work    = [Windows.Forms.Screen]::PrimaryScreen.WorkingArea

# Минимальная компоновка — всё до журнала плюс 120 px самого журнала. Если при
# системном масштабе она не влезает в рабочую область (типичный случай: ноутбук
# 1366x768 при 125 %), занижаем собственный масштаб, пока не влезет: шрифт
# помельче лучше, чем кнопка и журнал, уехавшие под панель задач.
$MIN_H = $LOG_TOP + 120
$fit   = [Math]::Min(($work.Width / ($W * $K + 4)), ($work.Height / ($MIN_H * $K + 4)))
if ($fit -lt 1) { $K = $K * $fit }
[KitUi.Theme]::Scale = [single]$K

$clientH = [Math]::Min((Px $BASE_H), [Math]::Max((Px $MIN_H), ($work.Height - (Px 60))))

$form                 = New-Object KitUi.ShellForm
$form.Text            = if ($FAKE) { $APP_FULL + ' — ДЕМО' } else { $APP_FULL }
$form.AutoScaleMode   = 'None'
$form.FormBorderStyle = 'None'
$form.ClientSize      = New-Object Drawing.Size((Px $W), $clientH)
$form.StartPosition   = 'CenterScreen'
$form.MaximizeBox     = $false
$form.BackColor       = [KitUi.Theme]::Bg
$form.ForeColor       = [KitUi.Theme]::Ink
$form.Font            = Fnt 9.5
$form.KeyPreview      = $true
$form.Icon            = $AppIcon
$form.CaptionHeight   = Px $HEAD_H
$form.Grip            = Px 7

function New-Label([string]$text, [double]$x, [double]$y, [double]$w, [double]$h, $color, $font, $parent) {
    $l           = New-Object Windows.Forms.Label
    $l.Text      = $text
    $l.Location  = Pt $x $y
    $l.Size      = Sz $w $h
    $l.ForeColor = $color
    $l.BackColor = $parent.BackColor
    if ($font) { $l.Font = $font }
    $parent.Controls.Add($l)
    return $l
}
function New-Card([double]$x, [double]$y, [double]$w, [double]$h) {
    $c          = New-Object KitUi.Card
    $c.Location = Pt $x $y
    $c.Size     = Sz $w $h
    $form.Controls.Add($c)
    return $c
}

# ------------------------------------------------------------------ шапка
# Шапка сидит внутри однопиксельной кромки окна, поэтому (1,1) и на 2 уже.
$head           = New-Object KitUi.TitleBar
$head.Location  = New-Object Drawing.Point(1, 1)
$head.Size      = New-Object Drawing.Size(((Px $W) - 2), ((Px $HEAD_H) - 1))
$head.Title     = $APP_NAME
$head.TitleSub  = $APP_SUB
$head.Line2     = if ($FAKE) { 'ДЕМО-ПОКАЗ НА ФАЙЛЕ   ·   МИКРОСХЕМА НЕ ТРОГАЕТСЯ' } else { '86140-33310 / 86140-33311   ·   DENSO TEN 7"   ·   v' + $KIT_VERSION }
$head.Link      = 'ПРОВЕРКА...'
$form.Controls.Add($head)

# Кнопки окна — в правом верхнем углу шапки, вровень с кромкой.
$WB_W = 44; $WB_H = 32
$btnMin          = New-Object KitUi.WinButton
$btnMin.Kind     = 0
$btnMin.Location = New-Object Drawing.Point(($head.Width - (Px ($WB_W * 2))), 0)
$btnMin.Size     = Sz $WB_W $WB_H
$btnMin.Anchor   = 'Top,Right'
$head.Controls.Add($btnMin)
$btnClose          = New-Object KitUi.WinButton
$btnClose.Kind     = 1
$btnClose.Location = New-Object Drawing.Point(($head.Width - (Px $WB_W)), 0)
$btnClose.Size     = Sz $WB_W $WB_H
$btnClose.Anchor   = 'Top,Right'
$head.Controls.Add($btnClose)
$btnMin.Add_Click({ $form.WindowState = 'Minimized' })
$btnClose.Add_Click({ $form.Close() })

$btnAuto        = New-Object KitUi.ModernButton
$btnAuto.Quiet  = $true
$btnAuto.Text   = 'АВТОПРОВЕРКА: ВКЛ'
$btnAuto.Location = New-Object Drawing.Point(($head.Width - (Px ($WB_W * 2 + 14 + 170))), (Px 12))
$btnAuto.Size     = Sz 170 22
$btnAuto.Anchor   = 'Top,Right'
$head.Controls.Add($btnAuto)

# ------------------------------------------------------- «сейчас»: статус + что делать
$nowCard = New-Card $MARGIN $NOW_Y $CW $NOW_H
$status  = New-Label 'Проверяю систему...' 20 11 ($CW - 40) 29 (Col $COL_WORK) (Fnt 14 $true) $nowCard
$hint    = New-Label '' 20 42 ($CW - 40) 36 ([KitUi.Theme]::Ink2) (Fnt 9.5) $nowCard

# ------------------------------------------------------- чеклист
$ROWS   = 4
$ROW_H  = 28
$panel  = New-Card $MARGIN $LIST_Y $CW $LIST_H

$IndRows = @{}
function New-Row([string]$key, [string]$caption, [int]$idx) {
    $y = 8 + $idx * $ROW_H
    $cap = New-Label $caption 20 ($y + 5) 210 18 ([KitUi.Theme]::Muted) (Mno 8.25) $panel
    $pill          = New-Object KitUi.StatusPill
    $pill.Location = Pt 238 ($y + 3)
    $pill.Size     = Sz ($CW - 258) 22
    $pill.Set('НЕ ПРОВЕРЕНО', 'wait')
    $panel.Controls.Add($pill)
    $IndRows[$key] = @{ Cap = $cap; Pill = $pill }
}

New-Row 'prog' 'ПРОГРАММАТОР CH341A'   0
New-Row 'chip' 'МИКРОСХЕМА W25Q64'     1
New-Row 'unit' 'ГОЛОВНОЕ УСТРОЙСТВО'   2
New-Row 'cp'   'CARPLAY / ANDROID AUTO' 3

# ---------------------------------------------------------------- шаги
function New-Btn([string]$kicker, [string]$text, [double]$x, [double]$y, [double]$w, [double]$h, [bool]$primary = $false, [bool]$quiet = $false) {
    $b          = New-Object KitUi.ModernButton
    $b.Kicker   = $kicker
    $b.Text     = $text
    $b.Primary  = $primary
    $b.Quiet    = $quiet
    $b.Location = Pt $x $y
    $b.Size     = Sz $w $h
    $form.Controls.Add($b)
    return $b
}

# Три действия остаются самостоятельными командами со своими обработчиками,
# но собственных кнопок у них больше нет: на экране полоса шагов (где я) и одна
# кнопка (что делать сейчас). Команды невидимы, их по-прежнему дергают F5/F9,
# автопроверка и клик по шагу — вся прежняя логика доступности работает как была.
$btnDriver = New-Btn '' 'Поставить драйвер' 0 0 10 10
$btnCheck  = New-Btn '' 'Проверить ГУ'      0 0 10 10
$btnGo     = New-Btn '' 'Включить'          0 0 10 10
foreach ($b in @($btnDriver, $btnCheck, $btnGo)) { $b.Visible = $false }

$steps          = New-Object KitUi.StepBar
$steps.Location = Pt $MARGIN $BTN_TOP
$steps.Size     = Sz $CW $STEP_H
$form.Controls.Add($steps)

$btnMain          = New-Object KitUi.ModernButton
$btnMain.Large    = $true
$btnMain.Primary  = $true
$btnMain.Location = Pt $MARGIN ($BTN_TOP + $STEP_H + 8)
$btnMain.Size     = Sz $CW $MAIN_H
$form.Controls.Add($btnMain)

# Команда, которую сейчас выполняет главная кнопка. Ставится в Update-Steps.
$script:mainCmd = $null
$btnMain.Add_Click({ if ($script:mainCmd -and $script:mainCmd.Enabled) { $script:mainCmd.PerformClick() } })
$steps.Add_StepClicked({
    if ($script:busy) { return }
    $cmd = @($btnDriver, $btnCheck, $btnGo)[$steps.ClickedIndex]
    if ($cmd.Enabled) { $cmd.PerformClick() }
})

# ------------------------------------------------- дополнительно
$Checks  = @{}
$optIdx  = 0
if ($OPT_CNT -gt 0) { $optCard = New-Card $MARGIN $OPT_Y $CW ($OPT_H - 12) }
foreach ($f in $Features) {
    if ($f.Always) { continue }
    $row             = New-Object KitUi.OptionRow
    $row.Title       = $f.Title
    $row.Description = $f.Desc
    $row.Beta        = [bool]$f.Beta
    $row.Location    = Pt 2 (2 + $optIdx * ($OPT_ROW_H + 2))
    $row.Size        = Sz ($CW - 4) $OPT_ROW_H
    $optCard.Controls.Add($row)
    $Checks[$f.Key] = @{ Box = $row }
    $optIdx++
}

# ------------------------------------------------- служебное: тихие ссылки
$btnBackup  = New-Btn '' 'Снять дамп'       26  $TOOLS_Y 120 28 $false $true
$btnRestore = New-Btn '' 'Восстановить'     154 $TOOLS_Y 126 28 $false $true
$btnFolder  = New-Btn '' 'Папка дампов'     288 $TOOLS_Y 118 28 $false $true
$btnCopy    = New-Btn '' 'Скопировать лог'  414 $TOOLS_Y 150 28 $false $true
$btnRescue  = New-Btn '' 'Аварийный режим'  578 $TOOLS_Y 156 28 $false $true

$bar          = New-Object KitUi.SlimProgress
$bar.Location = Pt $MARGIN $BAR_Y
$bar.Size     = Sz $CW 5
$form.Controls.Add($bar)

# ------------------------------------------------- консоль
$logCard = New-Card $MARGIN $LOG_TOP $CW 100
$logCard.Size   = New-Object Drawing.Size((Px $CW), ($clientH - (Px $LOG_TOP) - (Px $MARGIN)))
$logCard.Fill   = [KitUi.Theme]::Sunk
$logCard.Anchor = 'Top,Bottom,Left,Right'

$con           = New-Object KitUi.ConsoleView
$con.Location  = Pt 10 8
$con.Size      = New-Object Drawing.Size(($logCard.Width - (Px 20)), ($logCard.Height - (Px 16)))
$con.Anchor    = 'Top,Bottom,Left,Right'
$logCard.Controls.Add($con)

# ------------------------------------------------- накладка «идёт работа»
# Одна и та же консоль переезжает сюда на время операции, поэтому журнал
# непрерывный: то, что видно в накладке, остаётся в общем логе.
$scene           = New-Object KitUi.Surface
$scene.Location  = New-Object Drawing.Point(1, (Px $HEAD_H))
$scene.Size      = New-Object Drawing.Size(((Px $W) - 2), ($clientH - (Px $HEAD_H) - 1))
$scene.Fill      = [KitUi.Theme]::Bg
$scene.BackColor = [KitUi.Theme]::Bg
$scene.Anchor    = 'Top,Bottom,Left,Right'
$scene.Visible   = $false
$form.Controls.Add($scene)

$stPhase = New-Label '' $MARGIN 22 ($CW - 200) 18 ([KitUi.Theme]::Accent) (Mno 8.75 $true) $scene
$stTitle = New-Label '' $MARGIN 42 ($CW - 200) 34 ([KitUi.Theme]::Ink) (Fnt 17 $true) $scene
$stPct   = New-Label '' ($W - $MARGIN - 190) 30 190 40 ([KitUi.Theme]::Accent) (Mno 21 $true) $scene
$stPct.TextAlign = 'MiddleRight'
$stPct.Anchor    = 'Top,Right'

$stBar          = New-Object KitUi.SlimProgress
$stBar.Location = Pt $MARGIN 0
$stBar.Size     = Sz $CW 6
$stBar.Anchor   = 'Bottom,Left,Right'
$scene.Controls.Add($stBar)

$stLeft  = New-Label '' $MARGIN 0 400 18 ([KitUi.Theme]::Muted) (Mno 8.25) $scene
$stRight = New-Label '' ($W - $MARGIN - 300) 0 300 18 ([KitUi.Theme]::Muted) (Mno 8.25) $scene
$stRight.TextAlign = 'MiddleRight'
$stLeft.Anchor  = 'Bottom,Left'
$stRight.Anchor = 'Bottom,Right'

$AllButtons  = @($btnCheck, $btnBackup, $btnGo, $btnDriver, $btnRestore, $btnFolder, $btnRescue, $btnCopy, $btnAuto, $btnMain)
$ChipButtons = @($btnCheck, $btnBackup, $btnGo, $btnRestore, $btnRescue)   # нужен живой программатор

function Set-BtnEnabled($b, [bool]$on) { $b.Enabled = $on }

# ------------------------------------------------------------------ консоль
function Con([string]$t, [int]$r = 1) { $con.Add($t, $r); [Windows.Forms.Application]::DoEvents() }
function Say([string]$t)    { Con $t $R_TXT }
function SayD([string]$t)   { Con $t $R_DIM }
function SayOk([string]$t)  { Con $t $R_OK }
function SayBad([string]$t) { Con $t $R_BAD }
function SayAm([string]$t)  { Con $t $R_AMB }
function Nl                 { Con '' $R_TXT }
function Rule               { Con ((([string][char]0x2500)) * 72) $R_DIM }

# Выравнивание точками: "  метка ......... значение". Держит колонку.
function Pad([string]$label, [string]$val, [int]$w = 38) {
    if ($label.Length -ge ($w - 2)) { return $label + '  ' + $val }
    $label + ' ' + ('.' * ($w - $label.Length - 2)) + ' ' + $val
}

# Потоковая строка: печатает и делает короткую паузу, чтобы читалось как поток.
function Flow([string]$t, [int]$r = 1, [int]$ms = 20) {
    Con $t $r
    Film
    if ($SHOWY -and $ms -gt 0 -and -not $script:skipShow) { Start-Sleep -Milliseconds $ms }
}
# Заголовок с проявлением по частям.
function Tw([string]$t, [int]$r = 6, [int]$steps = 7, [int]$ms = 14) {
    if (-not $SHOWY -or $script:skipShow) { Con $t $r; return }
    $con.Add('', $r)
    $n = $t.Length
    for ($i = 1; $i -le $steps; $i++) {
        $con.SetLast($t.Substring(0, [int][Math]::Ceiling($n * $i / $steps)))
        [Windows.Forms.Application]::DoEvents()
        Start-Sleep -Milliseconds $ms
    }
}

# --------------------------------------------------------------- анимация
$script:sweep = 0.0
$script:phase = 0.0
$script:skipShow = $false
# Часы перерисовки: по ним длинные циклы решают, пора ли отдать время окну.
$script:uiClock = [Diagnostics.Stopwatch]::StartNew()

# Фазу «занято» двигает только таймер — иначе полоса дёргается: во время
# циклов чтения её толкали два источника сразу, с разным шагом.
function Beat {
    $script:sweep = ($script:sweep + 0.05) % 1.0
    $con.Sweep    = [single]$script:sweep
    [Windows.Forms.Application]::DoEvents()
}

# --------------------------------------------------------------- накладка
function Show-Stage([string]$phase, [string]$title) {
    Set-Band 0 100
    $stPhase.Text = $phase
    $stTitle.Text = $title
    if (-not $scene.Visible) {
        $stPct.Text = ''; $stLeft.Text = ''; $stRight.Text = ''
        $logCard.Controls.Remove($con)
        $scene.Controls.Add($con)
        $con.Location = Pt $MARGIN 96
        $con.Size     = New-Object Drawing.Size((Px $CW), ($scene.Height - (Px 96) - (Px 74)))
        $con.Caret    = $true
        $stBar.Location   = New-Object Drawing.Point((Px $MARGIN), ($scene.Height - (Px 56)))
        $stLeft.Location  = New-Object Drawing.Point((Px $MARGIN), ($scene.Height - (Px 40)))
        $stRight.Location = New-Object Drawing.Point((Px ($W - $MARGIN - 300)), ($scene.Height - (Px 40)))
        $scene.Visible = $true
        $scene.BringToFront()
    }
    [Windows.Forms.Application]::DoEvents()
}
function Hide-Stage {
    if (-not $scene.Visible) { return }
    $scene.Visible = $false
    $scene.Controls.Remove($con)
    $logCard.Controls.Add($con)
    $con.Location = Pt 10 8
    $con.Size     = New-Object Drawing.Size(($logCard.Width - (Px 20)), ($logCard.Height - (Px 16)))
    $con.Caret    = $false
    $con.Sweep    = [single](-1)
    [Windows.Forms.Application]::DoEvents()
}

$script:t0 = $null
function Start-Clock { $script:t0 = Get-Date }
function Clock {
    if (-not $script:t0) { return '00:00' }
    $s = [int]((Get-Date) - $script:t0).TotalSeconds
    '{0:d2}:{1:d2}' -f [int]($s / 60), ($s % 60)
}
# Полоса умеет работать в «диапазоне»: во время показа реальная запись
# занимает свой кусок шкалы и не отматывает общий прогресс назад.
$script:bandLo = 0
$script:bandHi = 100
function Set-Band([int]$lo, [int]$hi) { $script:bandLo = $lo; $script:bandHi = $hi }

function Set-Prog([int]$pct, [string]$left, [string]$right) {
    $bar.Indet = $false; $stBar.Indet = $false
    $pct = $script:bandLo + [int]($pct * ($script:bandHi - $script:bandLo) / 100)
    $bar.Value = $pct; $stBar.Value = $pct
    $stPct.Text = [string]$pct + '%'
    if ($null -ne $left)  { $stLeft.Text  = $left }
    if ($null -ne $right) { $stRight.Text = $right }
    if ($script:snapAt -ne $null -and $pct -ge $script:snapAt) { Save-Shot '_work' }
    Film
}

# Стенд: CPA_SNAPAT=45 — снять окно посреди работы, на 45 %.
$script:snapAt = $null
if ($env:CPA_SNAPAT) { $script:snapAt = [int]$env:CPA_SNAPAT }
# Стенд: CPA_FILM=папка — кадр каждые 0,8 с на весь прогон,
# чтобы собрать ролик всего процесса.
$script:filmDir = $env:CPA_FILM
$script:filmN   = 0
$script:filmT   = $null
function Film {
    if (-not $script:filmDir) { return }
    if ($script:filmT -and ((Get-Date) - $script:filmT).TotalMilliseconds -lt 800) { return }
    $script:filmT = Get-Date
    $script:filmN++
    Save-Shot ('|' + (Join-Path $script:filmDir ('frame_{0:d3}.png' -f $script:filmN)))
}

function Save-Shot([string]$suffix) {
    # суффикс, начинающийся с '|', — это готовый полный путь (режим ролика)
    if ($suffix -like '|*') { $p = $suffix.Substring(1) }
    elseif (-not $env:CPA_SNAP) { return }
    else {
        if ($suffix -eq '_work') { $script:snapAt = $null }
        $p = $env:CPA_SNAP -replace '\.png$', ($suffix + '.png')
    }
    try {
        [Windows.Forms.Application]::DoEvents()
        $bmp = New-Object Drawing.Bitmap($form.Width, $form.Height)
        $form.DrawToBitmap($bmp, (New-Object Drawing.Rectangle(0, 0, $form.Width, $form.Height)))
        # DrawToBitmap рисует детей по порядку коллекции, а не по z-порядку,
        # поэтому накладку доклеиваем сверху вручную.
        if ($scene.Visible) {
            $off = $form.PointToScreen((New-Object Drawing.Point(0, 0)))
            $dx  = $off.X - $form.Left
            $dy  = $off.Y - $form.Top
            $g   = [Drawing.Graphics]::FromImage($bmp)
            $sb  = New-Object Drawing.Bitmap($scene.Width, $scene.Height)
            $scene.DrawToBitmap($sb, (New-Object Drawing.Rectangle(0, 0, $scene.Width, $scene.Height)))
            $g.DrawImage($sb, ($dx + $scene.Left), ($dy + $scene.Top))
            $sb.Dispose()
            $g.Dispose()
        }
        $bmp.Save($p, [Drawing.Imaging.ImageFormat]::Png)
        $bmp.Dispose()
    } catch { }
}
function Set-BusyBar {
    $bar.Indet = $true; $stBar.Indet = $true
    $stPct.Text = ''
}

function Set-State([string]$t, [string]$state) {
    $status.Text = $t; $status.ForeColor = Col $state
    [Windows.Forms.Application]::DoEvents()
}
function Set-Hint([string]$t) { $hint.Text = $t; [Windows.Forms.Application]::DoEvents() }

# Состояние дополнительной функции живёт меткой в её собственной строке.
function Set-Ind([string]$key, [string]$text, [string]$state) {
    if ($IndRows.ContainsKey($key)) { $IndRows[$key].Pill.Set($text, $state) }
    elseif ($Checks.ContainsKey($key)) { $Checks[$key].Box.SetTag($text, $state) }
    [Windows.Forms.Application]::DoEvents()
}
function Reset-ChipRows {
    foreach ($k in 'chip', 'unit', 'cp') { Set-Ind $k 'НЕ ПРОВЕРЕНО' $COL_WAIT }
    foreach ($c in $Checks.Values) { $c.Box.SetTag('', 'wait') }
}

# --------------------------------------------------- живая индикация связи
$script:busy     = $false
$script:progOk   = $false
$script:drvOk    = $false
$script:stage    = 'start'    # start | ready | done | reject
$script:lastConn = ''
$script:drvDir   = $null      # пусто = системная папка; на стенде подменяется
$script:featOn   = @{}        # Key -> $true, если по последнему чтению функция уже включена
$script:fixNeed  = @()        # исправления, найденные последним чтением (см. $Repairs)
$script:autoOn   = $true      # автопроверка при появлении чипа
$script:autoDone = $false
$script:autoWant = $false
$script:lastReport = $null

function Get-Selected {
    , @($Features | Where-Object { -not $_.Always -and $Checks[$_.Key].Box.Checked })
}
function Get-PendingFeatures {
    , @((Get-Selected) | Where-Object { -not $script:featOn[$_.Key] })
}
# Всё, что кнопка «дописать» запишет на уже активированный блок.
function Get-Pending {
    # Сначала в переменную: Get-PendingFeatures отдаёт массив целиком, и
    # @(вызов) обернул бы даже пустой массив в список из одного элемента.
    $feat = Get-PendingFeatures
    , @(@($feat) + @($script:fixNeed))
}

# Драйвер считается установленным, если его файл лежит в системной папке:
# INF кладёт туда CH341W64.SYS (x64), CH341WDM.SYS (x86) или CH341M64.SYS (ARM64).
function Test-DriverInstalled([string]$dir) {
    if (-not $dir) { $dir = Join-Path $env:SystemRoot 'System32\drivers' }
    foreach ($f in @('CH341W64.SYS', 'CH341WDM.SYS', 'CH341M64.SYS')) {
        if (Test-Path (Join-Path $dir $f)) { return $true }
    }
    return $false
}

function Get-Hint {
    if (-not $script:progOk) {
        if (-not $script:drvOk) { return 'Нажми кнопку — программа поставит драйвер сама. Потом воткни программатор в USB.' }
        return 'Воткни программатор в USB — шаги 2 и 3 включатся сами.'
    }
    switch ($script:stage) {
        'ready'  { return 'ГУ подходит. Нажми кнопку — CarPlay и Android Auto включатся примерно за 3 минуты.' }
        'done'   { if ((Get-PendingFeatures).Count -gt 0) { return 'CarPlay и Android Auto уже есть. Выбранное допишется той же кнопкой.' }
                   if ($script:fixNeed.Count -gt 0) { return 'CarPlay и Android Auto уже есть. Найден след старой «Заставки GR» — кнопка вернёт заводское значение.' }
                   return 'Сними прищепку, собери ГУ, заведи машину и подключи iPhone или Android кабелем.' }
        'reject' { return 'Это ГУ не подходит под правку. Ничего не записано.' }
        default  { if ($FAKE) { return 'Демонстрация на файле-образце: жми кнопку — всё пройдёт как на живой машине, но микросхема не тронется.' }
                   return 'Надень прищепку на микросхему: красный провод — к выемке на корпусе. Потом жми кнопку.' }
    }
}

# Шаги честно показывают, что уже сделано и что нажимать следующим:
# пройденный — с галочкой, текущий — заливкой.
function Update-Steps {
    $pending = (Get-Pending).Count

    # Какой шаг сейчас: 0 драйвер, 1 проверка, 2 активация, -1 всё сделано.
    if (-not $script:drvOk -and -not $script:progOk) { $cur = 0 }
    elseif ($script:stage -eq 'ready')               { $cur = 2 }
    elseif ($script:stage -eq 'done')                { $cur = $(if ($pending -gt 0) { 2 } else { -1 }) }
    else                                             { $cur = 1 }

    $done = $script:stage -eq 'done'
    $st1 = if ($cur -eq 0) { 1 } else { 2 }
    $st2 = if ($cur -eq 1) { 1 } elseif ($script:stage -eq 'ready' -or $done) { 2 } else { 0 }
    $st3 = if ($cur -eq 2) { 1 } elseif ($done -and $pending -eq 0) { 2 } else { 0 }
    $steps.Set(0, 'Драйвер',     $st1, $btnDriver.Enabled)
    $steps.Set(1, 'Проверка ГУ', $st2, $btnCheck.Enabled)
    $steps.Set(2, 'Активация',   $st3, $btnGo.Enabled)

    if ($cur -lt 0) {
        $script:mainCmd  = $null
        $btnMain.Text    = 'Готово — можно собирать ГУ'
        $btnMain.Enabled = $false
        $btnMain.Done    = $true      # зелёная плашка итога, а не погашенная кнопка
    } else {
        $btnMain.Done   = $false
        $script:mainCmd = @($btnDriver, $btnCheck, $btnGo)[$cur]
        $btnMain.Text = switch ($cur) {
            0 { 'Поставить драйвер CH341A' }
            1 { 'Проверить головное устройство' }
            2 { if ($done -and (Get-PendingFeatures).Count -gt 0) { 'Дописать выбранное' }
                elseif ($done -and $pending -gt 0) { 'Исправить след старой версии' }
                else { 'Включить CarPlay и Android Auto' } }
        }
        $btnMain.Enabled = $script:mainCmd.Enabled
    }
    $btnAuto.Text = 'АВТОПРОВЕРКА: ' + $(if ($script:autoOn) { 'ВКЛ' } else { 'ВЫКЛ' })
}

function Update-Links([bool]$allowStatus = $true) {
    if ($script:busy) { return }

    $script:drvOk  = Test-DriverInstalled $script:drvDir
    $wasProg = $script:progOk
    $script:progOk = $false
    if ($FAKE) { $script:progOk = $true; $script:drvOk = $true }
    else { try { $script:progOk = [Ch341]::Probe() } catch { $script:progOk = $false } }

    # Строка связи в шапке — сама себе индикатор: зелёная, когда работать можно,
    # красная, когда нет. Никаких лампочек рядом.
    $link = ''; $linkCol = [KitUi.Theme]::Good
    if ($FAKE)               { Set-Ind 'prog' 'ДЕМО-РЕЖИМ'   $COL_HINT; $link = 'ДЕМО  ·  ЖЕЛЕЗО НЕ ЗАДЕЙСТВОВАНО' }
    elseif ($script:progOk)  { Set-Ind 'prog' 'ПОДКЛЮЧЁН'    $COL_OK;  $link = 'ПРОГРАММАТОР НА СВЯЗИ' }
    elseif ($script:drvOk)   { Set-Ind 'prog' 'НЕ ПОДКЛЮЧЁН' $COL_BAD; $link = 'НЕТ СВЯЗИ';    $linkCol = [KitUi.Theme]::Warn }
    else                     { Set-Ind 'prog' 'НЕТ ДРАЙВЕРА' $COL_BAD; $link = 'НЕТ ДРАЙВЕРА'; $linkCol = [KitUi.Theme]::Warn }
    $head.SetLink($link, $linkCol)

    # программатор отключили — всё, что читалось с чипа, больше не актуально
    if ($wasProg -and -not $script:progOk) {
        $script:stage    = 'start'
        $script:featOn   = @{}
        $script:fixNeed  = @()
        $script:autoDone = $false
        Reset-ChipRows
    }
    # программатор появился — можно один раз проверить сам
    if (-not $wasProg -and $script:progOk -and $script:autoOn -and -not $script:autoDone) {
        $script:autoDone = $true
        $script:autoWant = $true
    }

    foreach ($b in $ChipButtons) { Set-BtnEnabled $b $script:progOk }
    Set-BtnEnabled $btnDriver $true
    Set-BtnEnabled $btnFolder $true
    Set-BtnEnabled $btnCopy   $true
    Set-BtnEnabled $btnAuto   $true
    foreach ($c in $Checks.Values) { $c.Box.Enabled = $true }
    Update-Steps
    Set-Hint (Get-Hint)

    # Статус трогаем ТОЛЬКО когда подключение реально изменилось, и никогда
    # сразу после операции: иначе результат затирался бы, не успев прочитаться.
    $conn = [string]$script:drvOk + '/' + [string]$script:progOk
    if ($allowStatus -and $conn -ne $script:lastConn) {
        $script:lastConn = $conn
        if (-not $script:progOk) {
            if ($script:drvOk) { Set-State 'Программатор не подключён' $COL_BAD }
            else               { Set-State 'Нужно поставить драйвер'   $COL_BAD }
        } else {
            if ($FAKE) { Set-State 'Демо-режим — железо не задействовано' $COL_HINT }
            else       { Set-State 'Программатор готов' $COL_OK }
        }
    }
}

function Lock-Ui([bool]$busy) {
    $script:busy = $busy
    if ($busy) {
        Start-Clock
        foreach ($b in $AllButtons) { Set-BtnEnabled $b $false }
        foreach ($c in $Checks.Values) { $c.Box.Enabled = $false }
        $steps.Enabled = $false          # иначе полоса шагов зовёт нажать, а клик молча пропадает
        $form.Cursor = 'WaitCursor'
        [Windows.Forms.Application]::DoEvents()
    } else {
        $form.Cursor = 'Default'
        $bar.Value = 0;   $bar.Indet   = $false
        $stBar.Value = 0; $stBar.Indet = $false   # иначе таймер до конца сессии перерисовывает скрытую полосу
        $steps.Enabled = $true
        $con.ToEnd()
        Hide-Stage
        Update-Links $false        # доступность вернём, статус операции не трогаем
    }
}

# ------------------------------------------------------------- работа с чипом
function Connect-Chip {
    if ($FAKE) {
        Flow (Pad '  режим' ('СТЕНД, файл ' + (Split-Path -Leaf $FAKE))) $R_AMB
        Set-Ind 'prog' 'СТЕНД'          $COL_OK
        Set-Ind 'chip' 'ФАЙЛ-ЗАГЛУШКА'  $COL_OK
        return $true
    }
    if (-not (Test-Path (Join-Path $DriverDir 'CH341DLLA64.DLL'))) {
        SayBad 'Не найден файл driver\CH341DLLA64.DLL — папка driver повреждена.'
        Set-State 'Комплект неполный' $COL_BAD
        return $false
    }
    [void][Ch341]::Preload($DriverDir)
    Flow (Pad '  открываю программатор' 'CH341A') $R_TXT
    if (-not [Ch341]::Open()) {
        Set-Ind 'prog' 'НЕ ОТКРЫВАЕТСЯ' $COL_BAD
        SayBad 'Программатор не открывается.'
        SayD '  1. если запускаешь первый раз — поставь драйвер шагом 1'
        SayD '  2. закрой AsProgrammer / CH341A, если они открыты'
        SayD '  3. переподключи программатор в USB'
        Set-State 'Программатор не найден' $COL_BAD
        return $false
    }
    Set-Ind 'prog' 'ПОДКЛЮЧЁН' $COL_OK
    Flow (Pad '  опрос шины SPI' 'JEDEC 0x9F') $R_TXT
    $d = [Ch341]::Detect()
    if ($d -eq 'OK') {
        Set-Ind 'chip' 'WINBOND W25Q64  ·  8 МБ' $COL_OK
        Flow (Pad '  микросхема' 'EF 40 17  Winbond W25Q64, 8 МБ') $R_OK
        $uid = [Ch341]::UniqueId()
        if ($uid) { Flow (Pad '  серийный номер кристалла' $uid) $R_DIM }
        Flow (Pad '  регистры защиты' ([Ch341]::Guard())) $R_DIM
        return $true
    }
    if ($d -eq 'NOCHIP') {
        Set-Ind 'chip' 'НЕТ КОНТАКТА' $COL_BAD
        SayBad 'Чип молчит. Проверь прищепку: красный провод шлейфа — на пин 1,'
        SayBad 'он у круглой выемки на корпусе микросхемы.'
    } else {
        Set-Ind 'chip' ('ЧУЖОЙ ЧИП: ' + $d) $COL_BAD
        SayBad ('Чип не опознан, прочитано: ' + $d + '   (ожидался W25Q64 = ef 40 17)')
        SayD 'Обычно это перекос прищепки. Поправь и попробуй снова.'
    }
    SayD 'Чтение чип не портит — ничего не сломалось.'
    Set-State 'Чип не опознан' $COL_BAD
    [Ch341]::Close()
    return $false
}

# Карта областей — для пометок в потоке чтения. Данные из flashmemoryMap.sh ГУ.
$MAP = @(
    @{ At = 0x000000; Name = 'загрузчик u-boot' }
    @{ At = 0x3B0000; Name = 'флаги загрузки' }
    @{ At = 0x3C0000; Name = 'заводская табличка' }
    @{ At = 0x3D0000; Name = 'параметры автомобиля, копия A' }
    @{ At = 0x400000; Name = 'параметры звука, копия A' }
    @{ At = 0x410000; Name = 'параметры автомобиля, копия B' }
    @{ At = 0x440000; Name = 'параметры звука, копия B' }
)

function Read-Chip([string]$title = 'Чтение микросхемы') {
    Nl
    Tw ('// ' + $title.ToUpper()) $R_HD
    $data = New-Object byte[] ([Ch341]::SIZE)
    if ($FAKE) {
        # Стенд идёт тем же путём, что и живой чип: те же порции, тот же поток
        # на экране — меняется только источник байтов.
        $src = [IO.File]::ReadAllBytes($FAKE)
        if ($src.Length -ne [Ch341]::SIZE) { throw ('файл стенда не 8388608 байт: ' + $src.Length) }
        [Array]::Copy($src, $data, $src.Length)
    } else {
        [Ch341]::Resume()
    }
    # Шаг отображения — 64 КБ: на нём считаются пометки карты и строки дампа.
    # Читаем же мелкими порциями: живой CH341A отдаёт около 120 КБ/с, и вызов
    # на все 64 КБ занял бы полсекунды, в течение которых окно не отвечает и
    # анимация стоит. С порцией в 8 КБ окно оживает раз в ~70 мс — движение
    # становится ровным, хотя сама скорость чтения не меняется.
    $step  = 64 * 1024
    $chunk = 8 * 1024
    $mi   = 0
    $emptyFrom = -1
    $rt0  = Get-Date
    $left = 0
    for ($a = 0; $a -lt [Ch341]::SIZE; $a += $step) {
        if (-not $FAKE) {
            for ($o = 0; $o -lt $step; $o += $chunk) {
                [Ch341]::ReadInto($data, ($a + $o), $chunk)
                # Окно обновляем по времени, а не на каждой порции: на быстром
                # программаторе порции идут чаще, чем нужно глазу, и лишние
                # перерисовки съедали бы скорость чтения.
                if ($script:uiClock.ElapsedMilliseconds -ge 50) {
                    Set-Prog ([int](($a + $o + $chunk) * 100 / [Ch341]::SIZE)) $null $null
                    Beat
                    $script:uiClock.Restart()
                }
            }
        }

        while ($mi -lt $MAP.Count -and $MAP[$mi].At -lt ($a + $step)) {
            Con ('           << ' + (Hex6 $MAP[$mi].At) + '   ' + $MAP[$mi].Name) $R_DIM
            $mi++
            $emptyFrom = -1
        }
        # Пустые области (стёртые в 0xFF) занимают больше половины чипа — вместо
        # экрана одинаковых FF сворачиваем их в одну растущую строку.
        if ([Ch341]::Density($data, $a, $step) -eq 0) {
            if ($emptyFrom -lt 0) {
                $emptyFrom = $a
                Con ('           ' + (Hex6 $a) + '  ...            пусто, стёрто в 0xFF') $R_DIM
            } else {
                $con.SetLast('           ' + (Hex6 $emptyFrom) + '  ...  ' + (Hex6 ($a + $step - 1)) + '   пусто, стёрто в 0xFF')
            }
        } else {
            $emptyFrom = -1
            $lastP = -1
            foreach ($o in 0, 0x5000, 0xA000) {
                $p = [Ch341]::NextData($data, ($a + $o), ($a + $step))
                if ($p -ge 0 -and $p -ne $lastP) { Con ([Ch341]::HexLine($data, $p)) $R_HEX; $lastP = $p }
            }
        }

        $pct  = [int](($a + $step) * 100 / [Ch341]::SIZE)
        $el   = ((Get-Date) - $rt0).TotalSeconds
        # Оценку времени сглаживаем: по мгновенной скорости она скачет туда-сюда
        # и читается как «программа не знает, сколько ещё».
        if ($pct -gt 3) {
            $raw  = [int]($el * (100 - $pct) / $pct)
            $left = if ($left -gt 0) { [int](($left * 2 + $raw) / 3) } else { $raw }
        }
        Set-Prog $pct ('ПРОЧИТАНО  ' + ('{0:N0}' -f ($a + $step)) + ' / 8 388 608 байт') `
                      ('ОСТАЛОСЬ ~' + $left + ' с   ·   ' + (Clock))
        Set-State ($title + '... ' + $pct + '%') $COL_WORK
        Beat
    }
    Flow (Pad '  образ получен' '8 388 608 байт') $R_OK
    return , $data
}

function Write-Sectors([byte[]]$image, $sectors) {
    if ($FAKE) {
        $fs = [IO.File]::Open($FAKE, 'Open', 'ReadWrite')
        try { foreach ($s in $sectors) { $fs.Position = $s; $fs.Write($image, $s, [Ch341]::SECTOR) } }
        finally { $fs.Close() }
        Flow (Pad '  записано секторов (стенд)' ([string]$sectors.Count)) $R_OK
        return
    }
    [Ch341]::Resume()
    # Регистры статуса запоминаем до записи и возвращаем после — блок должен
    # остаться с той же защитой и тем же QE, с какими пришёл.
    $sr0 = [Ch341]::ReadSr()
    $wasProt = [Ch341]::Protected()
    if ($wasProt) {
        Flow (Pad '  аппаратная защита записи' ([Ch341]::Guard() + '  снимаю')) $R_TXT
        [Ch341]::Unprotect()
        Flow (Pad '  защита снята' ([Ch341]::Guard() + '  QE не тронут')) $R_OK
    } else {
        Flow (Pad '  аппаратная защита записи' ('не взведена  ' + [Ch341]::Guard())) $R_DIM
    }
    try {
        Write-SectorPages $image $sectors
    } finally {
        if ($wasProt) {
            try {
                if ([Ch341]::RestoreSr($sr0)) { Flow (Pad '  защита возвращена' ([Ch341]::Guard())) $R_OK }
                else { SayAm ('  защита вернулась не полностью: ' + [Ch341]::Guard() + ', было SR1=' + ('{0:X2}' -f ($sr0 -band 0xFF)) + ' SR2=' + ('{0:X2}' -f ($sr0 -shr 8))) }
            } catch { SayAm ('  вернуть защиту не удалось: ' + $_.Exception.Message) }
        }
    }
}

function Write-SectorPages([byte[]]$image, $sectors) {
    $total = $sectors.Count * ([Ch341]::SECTOR / [Ch341]::PAGE)
    $done  = 0
    foreach ($s in $sectors) {
        Flow ('  СТИРАНИЕ   ' + (Hex6 $s) + '   4096 байт') $R_TXT 30
        # Стирание сектора — самая долгая одиночная операция (до полусекунды),
        # прервать её нельзя. Отдаём сообщения вплотную до и сразу после, чтобы
        # окно не выглядело зависшим дольше, чем оно действительно занято.
        Beat
        [Ch341]::EraseSector($s)
        Beat
        for ($o = 0; $o -lt [Ch341]::SECTOR; $o += [Ch341]::PAGE) {
            [Ch341]::WritePage($image, $s + $o)
            $done++
            Con ('  ЗАПИСЬ     ' + (Hex6 ($s + $o)) + '   256 байт   ' + [Ch341]::HexLine($image, $s + $o).Substring(8, 24)) $R_TXT
            Set-Prog ([int]($done * 100 / $total)) ('СТРАНИЦА ' + $done + ' / ' + $total) (Clock)
            Beat
        }
    }
    Flow (Pad '  запись завершена' ($total.ToString() + ' страниц')) $R_OK
}

# EP-ID из заводской таблички образа — для имён файлов. Через мастерскую идут
# разные машины: по имени должно быть видно, чей это дамп.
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

function Save-Backup([byte[]]$data, [string]$prefix = 'original', [string]$label = 'резервная копия') {
    $f = New-DumpFile $prefix $data
    Flow (Pad ('  ' + $label) ((Split-Path -Leaf $DumpsDir) + '\' + (Split-Path -Leaf $f))) $R_OK
    return $f
}

# Заводская копия: снимается один раз на блок, пока проекция ещё не включена,
# и дальше не перезаписывается (файл только для чтения). В отличие от
# original_*, которые снимаются перед каждой записью и после повторных
# прогонов хранят уже изменённое состояние, zavod_<EP-ID>.bin — всегда то,
# что было на блоке до первой активации.
function Save-Factory([byte[]]$data) {
    $tag = Get-UnitTag $data
    if ($tag -eq 'bez-epid') { return }
    $f = Join-Path $DumpsDir ('zavod_' + $tag + '.bin')
    if (Test-Path $f) {
        Flow (Pad '  заводская копия' ('уже есть, ' + (Split-Path -Leaf $f))) $R_DIM
        return
    }
    try {
        $fs = [IO.File]::Open($f, [IO.FileMode]::CreateNew, [IO.FileAccess]::Write)
        try { $fs.Write($data, 0, $data.Length) } finally { $fs.Close() }
        [IO.File]::SetAttributes($f, ([IO.File]::GetAttributes($f) -bor [IO.FileAttributes]::ReadOnly))
        Flow (Pad '  заводская копия' ((Split-Path -Leaf $DumpsDir) + '\' + (Split-Path -Leaf $f))) $R_OK
    } catch {
        SayAm ('  заводскую копию сохранить не удалось: ' + $_.Exception.Message)
    }
}

# ------------------------------------------------- опознание ГУ по дампу
# Возвращает @{ Ok; Car; Params; Fact } либо пишет причину отказа и возвращает Ok=$false.
function Resolve-Unit([byte[]]$d) {
    Nl
    Tw '// АНАЛИЗ ОБРАЗА' $R_HD
    $blocks = Find-Blocks $d
    $car    = @($blocks | Where-Object { $_.Kind -eq 'car' })
    Flow (Pad '  сигнатура FTEN CENVLIST' ([string]$blocks.Count + ' блоков')) $R_TXT
    SayD  ('           ' + (($blocks | ForEach-Object { Hex6 $_.At }) -join '  '))
    if ($car.Count -ne 2) {
        SayBad ('  блоков параметров автомобиля: ' + $car.Count + ' вместо 2')
        SayBad '  Похоже, это другое головное устройство. Активация недоступна.'
        Set-Ind 'unit' 'НЕ ОПОЗНАНО' $COL_BAD; Set-Ind 'cp' 'НЕДОСТУПНО' $COL_BAD
        $script:stage = 'reject'; Set-State 'Не подходит' $COL_BAD
        return @{ Ok = $false }
    }
    $dest = Find-Param $blocks 'VCLINF_SET_DEST' 'car'
    if (-not (Test-Mirror $dest)) {
        SayBad '  нет VCLINF_SET_DEST в двух зеркальных копиях. Активация недоступна.'
        Set-Ind 'unit' 'НЕТ НУЖНЫХ ПАРАМЕТРОВ' $COL_BAD; Set-Ind 'cp' 'НЕДОСТУПНО' $COL_BAD
        $script:stage = 'reject'; Set-State 'Не подходит' $COL_BAD
        return @{ Ok = $false }
    }
    $de   = @($dest | ForEach-Object { $_.Val } | Sort-Object -Unique)
    $fact = Get-Factory $d
    Flow (Pad '  блок автомобиля' ($car[0].Spec + '   ' + $car[0].Cnt + ' записей')) $R_TXT
    Flow (Pad '  зеркало копии B' ('+0x40000   подтверждено')) $R_OK
    if ($fact.Part) { Flow (Pad '  парт-номер' (Format-PartNo $fact.Part)) $R_TXT }
    if ($fact.Epid) { Flow (Pad '  EP-ID' $fact.Epid) $R_TXT }
    if ($fact.Date) { Flow (Pad '  дата выпуска' $fact.Date) $R_TXT }
    Flow (Pad '  регион VCLINF_SET_DEST' ((($dest | ForEach-Object { $_.Val }) -join ' / ') + $(if ($de.Count -eq 1 -and $de[0] -eq $DEST_EU) { '   европейский' } else { '' }))) `
         $(if ($de.Count -eq 1 -and $de[0] -eq $DEST_EU) { $R_OK } else { $R_BAD })
    if ($fact.Part -and $KNOWN_PARTNO -notcontains $fact.Part) {
        Nl
        SayAm ('  ВНИМАНИЕ: парт-номер ' + (Format-PartNo $fact.Part) + ' не из поддерживаемых (86140-33310 / 86140-33311).')
        SayAm '  Правка на нём не проверялась. Решай сам, продолжать ли.'
    } elseif ($fact.Part -and $fact.Part -ne $TESTED_PARTNO) {
        Nl
        SayAm ('  Парт-номер ' + (Format-PartNo $fact.Part) + ' устроен так же, как 86140-33311, но автором не проверялся.')
        SayAm '  Резервная копия будет — при неудаче её можно вернуть.'
    }
    if ($de.Count -ne 1 -or $de[0] -ne $DEST_EU) {
        SayBad ('  регион ' + ($de -join ',') + ', а правка рассчитана на европейский (2)')
        Set-Ind 'unit' ('РЕГИОН ' + ($de -join ',') + ' — НЕ ЕВРОПЕЙСКИЙ') $COL_BAD
        Set-Ind 'cp' 'НЕДОСТУПНО' $COL_BAD
        $script:stage = 'reject'; Set-State 'Другой регион' $COL_BAD
        return @{ Ok = $false }
    }
    $label = if ($fact.Part) { (Format-PartNo $fact.Part) + '  ·  ' + $car[0].Spec } else { $car[0].Spec + ', регион 2' }
    Set-Ind 'unit' $label $COL_OK

    $params = @{}
    foreach ($f in $Features) {
        $h = Find-Param $blocks $f.Name $f.Kind
        if (Test-Mirror $h) { $params[$f.Key] = $h }
        elseif ($f.Always) {
            SayBad ('  не найден ' + $f.Name + ' в двух зеркальных копиях. Активация недоступна.')
            Set-Ind 'cp' 'НЕДОСТУПНО' $COL_BAD
            $script:stage = 'reject'; Set-State 'Не подходит' $COL_BAD
            return @{ Ok = $false }
        }
    }
    $related = New-Object System.Collections.ArrayList
    foreach ($nm in $RelatedNames) {
        $h = Find-Param $blocks $nm 'car'
        [void]$related.Add(@{ Name = $nm; Hits = $h })
    }
    return @{ Ok = $true; Car = $car; Params = $params; Fact = $fact; Related = $related
              Blocks = $blocks; Repairs = (Find-Repairs $blocks $d) }
}

# Следы старых версий. Правка в том же виде, что и у функций:
# @{ F = @{ Key; Name; Target; Title }; Hits; From }.
# Куда возвращать — берём из заводской копии этого блока (zavod_*.bin, её
# снимает сама программа до первой активации), иначе значение по умолчанию.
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

# Показ следов в журнале; запоминает найденное для кнопки «исправить».
function Show-RepairState($u) {
    Nl
    Tw '// СЛЕДЫ СТАРЫХ ВЕРСИЙ' $R_HD
    foreach ($r in $Repairs) {
        $h = Find-Param $u.Blocks $r.Name $r.Kind
        if ($h.Count -eq 0) { Flow (Pad ('  ' + $r.Name) 'нет в этом ГУ') $R_DIM; continue }
        $vals = ($h | ForEach-Object { [string]$_.Val }) -join ' / '
        $fix  = @($u.Repairs | Where-Object { $_.F.Key -eq $r.Key })
        if ($fix.Count -eq 0) { Flow (Pad ('  ' + $r.Name) ($vals + '   в порядке')) $R_OK; continue }
        Flow (Pad ('  ' + $r.Name) ($vals + '   ' + $r.Trace)) $R_BAD
        foreach ($s in $r.Why) { SayAm ('  ' + $s) }
        SayD ('           вернётся ' + $fix[0].F.Target + ', ' + $fix[0].From)
    }
    $script:fixNeed = @($u.Repairs)
}

# Соседние настройки проекции: только показ, без оценки «хорошо/плохо».
function Show-RelatedState($related) {
    Nl
    Tw '// СОСЕДНИЕ НАСТРОЙКИ ПРОЕКЦИИ' $R_HD
    $present = 0
    foreach ($r in $related) {
        if ($r.Hits.Count -eq 0) {
            Flow (Pad ('  ' + $r.Name) 'нет в этом ГУ') $R_DIM
        } else {
            $present++
            Flow (Pad ('  ' + $r.Name) (($r.Hits | ForEach-Object { [string]$_.Val }) -join ' / ')) $R_TXT
        }
    }
    if ($present -eq 0) {
        SayD '           ни одной нет: ГУ берёт встроенные значения, проекцию решает VCLINF_TEN_PHASE'
    } else {
        SayD '           эти настройки не меняются; если проекция не заработает — приложи этот журнал'
    }
}

# Заполняет состояние по текущим значениям; возвращает $true, если CarPlay уже включён.
function Show-FeatureState($params) {
    Nl
    Tw '// ПОИСК ЦЕЛЕВЫХ ПАРАМЕТРОВ' $R_HD
    $cpOn = $false
    foreach ($f in $Features) {
        $h = $params[$f.Key]
        if (-not $h) {
            Flow (Pad ('  ' + $f.Name) 'нет в этом ГУ') $R_DIM
            Set-Ind $f.Key 'НЕТ В ЭТОМ ГУ' $COL_WAIT
            continue
        }
        $on = @($h | Where-Object { $_.Val -ne $f.Target }).Count -eq 0
        $script:featOn[$f.Key] = $on
        $vals = ($h | ForEach-Object { Hex8 $_.Val }) -join '  '
        $sfx  = if ($on) { '   ВКЛЮЧЕНО' } else { '   ЗАБЛОКИРОВАНО' }
        Flow (Pad ('  ' + $f.Name) ($vals + $sfx)) $(if ($on) { $R_OK } else { $R_TXT })
        SayD ('           адреса ' + (($h | ForEach-Object { Hex6 $_.Off }) -join '  '))
        if ($f.Key -eq 'cp') {
            $cpOn = $on
            if ($on) { Set-Ind 'cp' 'УЖЕ ВКЛЮЧЁН' $COL_OK }
            else { Set-Ind 'cp' ('ВЫКЛЮЧЕН, ФАЗА ' + (($h | ForEach-Object { $_.Val }) -join '/')) $COL_BAD }
        } elseif ($on) {
            Set-Ind $f.Key 'УЖЕ ВКЛЮЧЕНО' $COL_OK
            $Checks[$f.Key].Box.Checked = $true
        } else {
            Set-Ind $f.Key 'ВЫКЛЮЧЕНО' $COL_GREY
        }
    }
    return $cpOn
}

# ------------------------------------------------------------------- отчёт
# Бумага для клиента: что за блок, что изменено, куда легла резервная копия.
function Write-Report($fact, $spec, $edits, $backup, $secs, $changed, $uid, $related) {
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
    & $add ('Спецификация .......... ' + $spec)
    & $add ('Микросхема ............ Winbond W25Q64, 8 МБ' + $(if ($uid) { ', кристалл ' + $uid } else { '' }))
    & $add ''
    & $add 'ВЫПОЛНЕНО'
    foreach ($e in $edits) {
        & $add ('  ' + $e.F.Name.PadRight(24) + ' ' + $e.Hits[0].Val + ' -> ' + $e.F.Target +
                '   @ ' + (($e.Hits | ForEach-Object { Hex6 $_.Off }) -join ', '))
        & $add ('  ' + ' '.PadRight(24) + ' ' + $e.F.Title + $(if ($e.F.Beta) { '   (бета)' } else { '' }))
    }
    & $add ''
    & $add ('Изменено байт ......... ' + $changed)
    & $add ('Записано секторов ..... ' + $secs.Count + '   (' + (($secs | ForEach-Object { Hex6 $_ }) -join ', ') + ')')
    & $add 'Сверка ................ пройдена побайтово'
    & $add ('Резервная копия ....... ' + (Split-Path -Leaf $backup))
    & $add ''
    if ($related) {
        & $add 'СОСЕДНИЕ НАСТРОЙКИ ПРОЕКЦИИ (не менялись, для разбора на другом блоке)'
        foreach ($r in $related) {
            $v = if ($r.Hits.Count -eq 0) { 'нет в этом ГУ' } else { ($r.Hits | ForEach-Object { [string]$_.Val }) -join ' / ' }
            & $add ('  ' + $r.Name.PadRight(28) + ' ' + $v)
        }
        & $add ''
    }
    & $add 'Идентичность блока не изменялась: парт-номер, серийный номер, ключи HDCP,'
    & $add 'сопряжения Bluetooth, загрузчик и прошивка на eMMC остались заводскими.'
    & $add 'MirrorLink отключается заводской логикой: он и проекция — одна ветка.'
    & $add ''
    & $add ($APP_FULL + '  ·  v' + $KIT_VERSION + '  ·  ' + $APP_AUTHOR)
    $name = 'otchet_' + $(if ($fact.Part) { $fact.Part } else { 'unit' }) + '_' + (Get-Stamp) + '.txt'
    $path = Join-Path $DumpsDir $name
    [IO.File]::WriteAllText($path, ($L -join "`r`n"), (New-Object Text.UTF8Encoding($true)))
    return $path
}

# =============================================================================
#  ПОКАЗ ЗАПИСИ
#  Сама правка занимает доли секунды. Здесь она разворачивается в зрелище
#  на полминуты: прочёсывание блока параметров, разбор ветки плагина, сверка
#  зеркала, снятие защиты, побитовая инъекция, закрепление, финал.
#
#  Бегущие строки — не заставка: имена и значения записей читаются из этого
#  самого дампа, адреса и разряды настоящие. Растянуто только время показа.
#  Esc в любой момент — пропустить и досчитать до конца молча.
# =============================================================================
$script:skipShow  = $false
$script:showPhase = 0
$SHOW_TOTAL       = 11

# Пауза, во время которой окно живёт: крутится анимация, мигает курсор,
# нажатие Esc прерывает показ.
$script:pauseN   = 0
$script:snapPhase = $null      # стенд: CPA_SNAPPHASE=6 — кадр из этой фазы
$script:snapN     = 24         #        CPA_SNAPN=6 — на какой паузе внутри неё
if ($env:CPA_SNAPPHASE) { $script:snapPhase = [int]$env:CPA_SNAPPHASE }
if ($env:CPA_SNAPN)     { $script:snapN     = [int]$env:CPA_SNAPN }

function Pause-Show([int]$ms) {
    [Windows.Forms.Application]::DoEvents()
    Film
    if ($script:snapPhase -eq $script:showPhase) {
        $script:pauseN++
        if ($script:pauseN -eq $script:snapN) { Save-Shot ('_ph' + $script:showPhase) }
    }
    if (-not $SHOWY -or $script:skipShow) { return }
    $t = [Diagnostics.Stopwatch]::StartNew()
    while ($t.ElapsedMilliseconds -lt $ms -and -not $script:skipShow) {
        Start-Sleep -Milliseconds 12
        [Windows.Forms.Application]::DoEvents()
    }
}
function Show-Phase([string]$name) {
    $script:showPhase++
    $script:pauseN = 0
    Set-Prog ([int]($script:showPhase * 100 / $SHOW_TOTAL)) `
             ('ФАЗА ' + $script:showPhase + ' ИЗ ' + $SHOW_TOTAL + '   ·   ' + $name) `
             'ESC  ПРОПУСТИТЬ ПОКАЗ'
}

# Записи блока по порядку — то, что побежит по экрану.
function Get-Records([byte[]]$b, $blk) {
    $out = New-Object System.Collections.ArrayList
    $ro  = [BitConverter]::ToUInt32($b, $blk.At + 0x18)
    for ($n = 0; $n -lt $blk.Cnt; $n++) {
        $r = $blk.At + $ro + $n * 48
        if (($r + 48) -gt $b.Length) { break }
        [void]$out.Add(@{ N = $n; Name = (Get-CStr $b $r); Off = $r + 44
                          Val = [BitConverter]::ToUInt32($b, $r + 44) })
    }
    , $out.ToArray()
}

# 32 разряда октетами: 0000 0000  0000 0000  0000 0000  0110 0100
function Bits([uint32]$v) {
    $s = [Convert]::ToString([int64]$v, 2).PadLeft(32, '0')
    $s.Substring(0,8) + '  ' + $s.Substring(8,8) + '  ' + $s.Substring(16,8) + '  ' + $s.Substring(24,8)
}
# То же, но записаны только первые $k разрядов — остальные ещё точки.
function BitsReveal([uint32]$v, [int]$k) {
    $s = [Convert]::ToString([int64]$v, 2).PadLeft(32, '0')
    $s = $s.Substring(0, $k) + ('.' * (32 - $k))
    $s.Substring(0,8) + '  ' + $s.Substring(8,8) + '  ' + $s.Substring(16,8) + '  ' + $s.Substring(24,8)
}
function Box-Row([string]$t, [int]$w) {
    $pad = $w - $t.Length
    if ($pad -lt 0) { $pad = 0 }
    $l = [int]($pad / 2)
    [string][char]0x2502 + (' ' * $l) + $t + (' ' * ($pad - $l)) + [string][char]0x2502
}

# --- фаза 1: что за узел и куда целимся --------------------------------------
function Show-Target($u, $edits) {
    Show-Phase 'ЦЕЛЬ'
    Nl; Tw '// ЦЕЛЬ ЗАХВАЧЕНА' $R_HD
    $f = $u.Fact
    Flow (Pad '  узел' ('DENSO TEN  ' + $(if ($f.Part) { Format-PartNo $f.Part } else { 'парт-номер не прочитан' }))) $R_TXT 110
    if ($f.Epid) { Flow (Pad '  экземпляр' $f.Epid) $R_TXT 110 }
    Flow (Pad '  спецификация' ($u.Car[0].Spec + '   ' + $u.Car[0].Cnt + ' записей')) $R_TXT 110
    Flow (Pad '  регион' 'EU   ·   VCLINF_SET_DEST = 0x00000002') $R_TXT 110
    foreach ($e in $edits) {
        Flow (Pad '  параметр' $e.F.Name) $R_OK 110
        Flow (Pad '  копия A' (Hex6 $e.Hits[0].Off)) $R_DIM 70
        Flow (Pad '  копия B' (Hex6 $e.Hits[1].Off)) $R_DIM 70
    }
    Pause-Show 500
}

# --- фаза 2: весь блок параметров бежит по экрану ----------------------------
function Show-Sweep([byte[]]$d, $u, $edits) {
    Show-Phase 'ПРОЧЁСЫВАНИЕ БЛОКА'
    Nl; Tw '// ПРОЧЁСЫВАНИЕ БЛОКА ПАРАМЕТРОВ' $R_HD
    $names = @{}
    foreach ($e in $edits) { $names[$e.F.Name] = $true }
    $recs = Get-Records $d $u.Car[0]
    foreach ($r in $recs) {
        $l = '  [{0:d3}/{1:d3}]   {2}  {3}' -f ($r.N + 1), $recs.Count, $r.Name.PadRight(26), (Hex8 $r.Val)
        if ($names.ContainsKey($r.Name)) {
            # цель: сначала красная вспышка «есть контакт», потом фиксация
            Con ($l + '   <<  ЦЕЛЬ') $R_BAD
            Pause-Show 140
            $con.SetLast(($l + '   <<  ЦЕЛЬ'), $R_GOOD)
            Pause-Show 700
        } else {
            # каждая девятая запись отмечается как отброшенная — чтобы было
            # видно, что список именно перебирают, а не листают
            Con $l $(if (($r.N % 9) -eq 4) { $R_BAD } else { $R_HEX })
            Pause-Show 62
        }
    }
    Flow (Pad '  просмотрено записей' ([string]$recs.Count)) $R_TXT 120
}

# --- фаза 3: почему именно это значение --------------------------------------
function Show-Branch {
    Show-Phase 'РАЗБОР ВЕТКИ'
    Nl; Tw '// ВЕТКА РЕШЕНИЯ  ·  libsysblkmng_plugin.so' $R_HD
    Flow '  0x3444   BL    cenv_get                  ; чтение параметров' $R_DIM 130
    Flow '  0x3450   LDR   r3, [r13, #20]            ; VCLINF_TEN_PHASE'  $R_TXT 150
    Flow '  0x3454   CMP   r3, #100'                                      $R_TXT 150
    Flow '  0x3458   BEQ   0x3978                    ; ветка проекции'    $R_TXT 150
    Flow '  0x345C   B     0x36A4                    ; ветка MirrorLink'  $R_DIM 130
    Nl
    Flow '  PHASE = 002     MLINK 1    CARPLAY 0    ANDROIDAUTO 0' $R_BAD 220
    Flow '  PHASE = 100     MLINK 0    CARPLAY 1    ANDROIDAUTO 1' $R_OK  220
    Pause-Show 600
    Flow (Pad '  вывод' 'ветка проекции написана заводом') $R_TXT 140
    Flow (Pad '  ' 'её держит выключенной одно значение') $R_TXT 200
    Pause-Show 400
}

# --- фаза 4: зеркало ---------------------------------------------------------
function Show-Mirror($edits) {
    Show-Phase 'СВЕРКА ЗЕРКАЛА'
    Nl; Tw '// СВЕРКА ЗЕРКАЛЬНОЙ КОПИИ' $R_HD
    foreach ($e in $edits) {
        Flow (Pad ('  ' + $e.F.Name + '  A') ((Hex6 $e.Hits[0].Off) + '   ' + (Hex8 $e.Hits[0].Val))) $R_TXT 150
        Flow (Pad ('  ' + $e.F.Name + '  B') ((Hex6 $e.Hits[1].Off) + '   ' + (Hex8 $e.Hits[1].Val))) $R_TXT 150
        Flow (Pad '  смещение' ('+' + (Hex8 ($e.Hits[1].Off - $e.Hits[0].Off)))) $R_DIM 120
        $same = $e.Hits[0].Val -eq $e.Hits[1].Val
        Flow (Pad '  расхождений' $(if ($same) { 'нет' } else { 'ЕСТЬ' })) $(if ($same) { $R_OK } else { $R_BAD }) 160
    }
    Flow (Pad '  решение' 'писать обе, иначе банк вернёт старое') $R_TXT 200
    Pause-Show 500
}

# --- фаза 5: снятие защиты ---------------------------------------------------
function Show-Unlock {
    Show-Phase 'СНЯТИЕ ЗАЩИТЫ'
    Nl; Tw '// АППАРАТНАЯ ЗАЩИТА ЗАПИСИ' $R_HD
    $g = if ($FAKE) { 'SR1=00 SR2=00' } else { [Ch341]::Guard() }
    Flow (Pad '  статусные регистры' $g) $R_TXT 160
    Flow '  BP0  BP1  BP2  TB  SEC  CMP  SRP  WEL' $R_DIM 160
    $n = 22
    for ($i = 0; $i -le $n; $i++) {
        $s = '  [' + ('#' * $i).PadRight($n, [char]0x00B7) + ']'
        if ($i -eq 0) { Con $s $R_BAD } else { $con.SetLast($s) }
        Pause-Show 42
    }
    $con.SetLast(('  [' + ('#' * $n) + ']   разблокировано'), $R_GOOD)
    Pause-Show 350
}

# --- фаза 6: побитовая инъекция ----------------------------------------------
# Реальная запись идёт внутри, между показом разрядов и подтверждением.
function Show-Inject($edits, [byte[]]$target, $secs, [bool]$doWrite) {
    Show-Phase 'ИНЪЕКЦИЯ'
    foreach ($e in $edits) {
        $new = [uint32]$e.F.Target
        foreach ($h in $e.Hits) {
            $old = [uint32]$h.Val
            Nl
            Tw ('// ИНЪЕКЦИЯ  ·  ' + $e.F.Name + '  @  ' + (Hex6 $h.Off)) $R_HD
            Flow (Pad '  захвачено слово' (Hex8 $old)) $R_TXT 140
            Con ('  ' + (Bits $old)) $R_DIM
            Pause-Show 320
            # разряды «мечутся» красным, потом ложатся по местам и зеленеют
            Con ('  ' + (Bits $old)) $R_BAD
            for ($i = 0; $i -lt 16; $i++) {
                $con.SetLast('  ' + (Bits ([uint32](Get-Random -Minimum 0 -Maximum 2147483647))))
                Pause-Show 46
            }
            for ($k = 0; $k -le 32; $k++) {
                $con.SetLast('  ' + (BitsReveal $new $k))
                Pause-Show 38
            }
            # Три вспышки на месте: слово встало, но ещё «горячее».
            for ($f = 0; $f -lt 3; $f++) {
                $con.SetLast(('  ' + (Bits $new)), $R_GOOD); Pause-Show 90
                $con.SetLast(('  ' + (Bits $new)), $R_BAD);  Pause-Show 70
            }
            $con.SetLast(('  ' + (Bits $new)), $R_GOOD)
            Flow (Pad '  установлено' (Hex8 $new)) $R_GOOD 160
            $flip = 0
            for ($b = 0; $b -lt 32; $b++) { if ((($old -bxor $new) -shr $b) -band 1) { $flip++ } }
            Flow (Pad '  переключено разрядов' ([string]$flip)) $R_DIM 140
            Pause-Show 260
        }
    }
    if ($doWrite) {
        Nl
        Tw '// ЗАКРЕПЛЕНИЕ В КРИСТАЛЛЕ' $R_HD
        Set-Band 86 99
        Write-Sectors $target $secs
        Set-Band 0 100
    }
}

# --- фаза: сканирование адресного пространства -------------------------------
# ПОСТАНОВКА в темпе, но не в данных: маркер идёт по настоящему образу, hex
# в строках — настоящие байты по этим адресам, а совпадения зажигаются ровно
# на тех секторах, которые действительно уйдут в чип.
function Show-Scan([byte[]]$d, $secs) {
    Show-Phase 'СКАНИРОВАНИЕ ПАМЯТИ'
    Nl; Tw '// СКАНИРОВАНИЕ АДРЕСНОГО ПРОСТРАНСТВА' $R_HD
    Flow (Pad '  диапазон' '0x000000 .. 0x7FFFFF   ·   8 МБ') $R_TXT 120
    Flow (Pad '  искомое' 'сектор с записью параметра') $R_TXT 120
    Nl

    $BAR  = 26
    $step = 0x10000
    $con.Add('', $R_BAD)
    for ($a = 0; $a -lt [Ch341]::SIZE; $a += $step) {
        $fill = [int](($a + $step) * $BAR / [Ch341]::SIZE)
        $p    = [Ch341]::NextData($d, $a, ($a + $step))
        $bytes = if ($p -ge 0) { [Ch341]::HexLine($d, $p).Substring(8, 23) } else { 'FF FF FF FF FF FF FF FF' }
        # цели, попадающие в текущее окно: на них строка не говорит «не совпало»
        $tgt  = @($secs | Where-Object { $_ -ge $a -and $_ -lt ($a + $step) } | Sort-Object)
        $tail = if ($tgt.Count -gt 0) { 'есть отклик, проверяю' } else { 'не совпало' }
        $con.SetLast(('  [' + ('#' * $fill).PadRight($BAR, '.') + ']   ' + (Hex6 $a) + '   ' + $bytes + '   ' + $tail), $R_BAD)
        Pause-Show $(if ($tgt.Count -gt 0) { 260 } else { 26 })
        foreach ($s in $tgt) {
            $con.Add(('  >>  ' + (Hex6 $s) + '   СОВПАДЕНИЕ   сектор 4096 байт  ·  CRC32 ' +
                      ('{0:X8}' -f [Ch341]::Crc32($d, $s, 4096))), $R_GOOD)
            Pause-Show 320
        }
        if ($tgt.Count -gt 0) { $con.Add('', $R_BAD) }
    }
    $con.SetLast(('  [' + ('#' * $BAR) + ']   просмотрено 8 388 608 байт   ·   целей: ' + $secs.Count), $R_GOOD)
    Pause-Show 400
}

# --- фаза: подбор ключа доступа ----------------------------------------------
# ПОСТАНОВКА. Никакого ключа у блока параметров нет, подбирать нечего —
# это чистый визуал по просьбе владельца. Байты «ключа» берём из заводского
# номера экземпляра, чтобы на каждом ГУ картинка была своя, а не выдуманная.
function Show-Crack($u) {
    Show-Phase 'ПОДБОР КЛЮЧА'
    Nl; Tw '// ПОДБОР КЛЮЧА ДОСТУПА К БЛОКУ' $R_HD
    Flow (Pad '  цель' 'FTEN CENVLIST  ·  заводские параметры') $R_TXT 130
    Flow (Pad '  длина ключа' '8 байт  ·  пространство 2^64') $R_TXT 130
    Flow (Pad '  метод' 'словарь + маска ?b?b?b?b?b?b?b?b') $R_TXT 130
    Flow (Pad '  потоков' '8') $R_TXT 130
    Nl

    $seed = ''
    if ($u.Fact.Epid) { $seed = $u.Fact.Epid } elseif ($u.Fact.Part) { $seed = $u.Fact.Part }
    if (-not $seed) { $seed = 'DENSOTEN' }
    $key = New-Object byte[] 8
    for ($i = 0; $i -lt 8; $i++) {
        $c = if ($i -lt $seed.Length) { [int][char]$seed[$i] } else { 0x5A }
        $key[$i] = [byte](($c * 37 + $i * 89) -band 0xFF)
    }

    # Восемь потоков живут каждый в своей строке, сверху набирается общий ключ.
    # Пока поток перебирает — его строка красная; нашёл свой байт — зеленеет
    # и замирает. Строки обновляются через SetAt: 0 — последняя на экране.
    $BAR   = 18
    $steps = 96
    $TH    = 8
    Con '' $R_DIM
    Con ('  КЛЮЧ    ' + (('..' ) * 1) + ('  ..' * 7) + '        собрано 0 из 8') $R_BAD
    for ($t = 0; $t -lt $TH; $t++) {
        Con ('  поток ' + ($t + 1) + '   [' + ('.' * $BAR) + ']   --   ожидание') $R_BAD
    }
    Pause-Show 260

    # Момент, когда очередной поток «попадает»: не по порядку, чтобы картинка
    # не выглядела отсчётом.
    $order = @(3, 0, 6, 1, 5, 2, 7, 4)
    $hitAt = @{}
    for ($i = 0; $i -lt $TH; $i++) { $hitAt[$order[$i]] = [int](14 + $i * (($steps - 20) / [double]$TH)) }
    $done  = New-Object bool[] $TH
    $found = 0

    for ($n = 0; $n -le $steps; $n++) {
        for ($t = 0; $t -lt $TH; $t++) {
            $back = $TH - 1 - $t          # поток 1 напечатан первым — он дальше от конца
            if ($done[$t]) { continue }
            if ($n -ge $hitAt[$t]) {
                $done[$t] = $true
                $found++
                $con.SetAt($back, ('  поток ' + ($t + 1) + '   [' + ('#' * $BAR) + ']   ' +
                                   $key[$t].ToString('X2') + '   НАЙДЕН'), $R_GOOD)
                # общий ключ пересобираем: найденное — байтами, остальное — точками
                $kl = '  КЛЮЧ    '
                for ($k = 0; $k -lt 8; $k++) {
                    $kl += $(if ($done[$k]) { $key[$k].ToString('X2') } else { '..' }) + '  '
                }
                $con.SetAt(($TH), ($kl + '      собрано ' + $found + ' из 8'), $(if ($found -eq 8) { $R_GOOD } else { $R_BAD }))
                Pause-Show 150
                continue
            }
            $fill = [int]([Math]::Floor($n * $BAR / [double]$hitAt[$t]))
            if ($fill -gt $BAR) { $fill = $BAR }
            $rate = 1180000 + (Get-Random -Minimum 0 -Maximum 460000)
            $con.SetAt($back, ('  поток ' + ($t + 1) + '   [' + ('#' * $fill).PadRight($BAR, '.') + ']   ' +
                               (Get-Random -Minimum 0 -Maximum 256).ToString('X2') + '   ' +
                               ('{0:N0}' -f $rate) + ' к/с'), -1)
        }
        Pause-Show 26
    }
    Nl
    Flow (Pad '  ключ собран' ((($key | ForEach-Object { $_.ToString('X2') }) -join ' '))) $R_GOOD 220
    Flow (Pad '  ключ принят' 'доступ к записи открыт') $R_GOOD 220
    Pause-Show 300
}

# --- фаза: эксплойт ----------------------------------------------------------
# ПОСТАНОВКА. Никакого модуля и никаких ступеней нет: правка идёт прямой
# записью в SPI. Это оформление, чтобы процесс читался как работа инструмента.
function Show-Exploit($u, $edits) {
    Show-Phase 'ЭКСПЛОЙТ'
    Nl; Tw '// ЗАГРУЗКА МОДУЛЯ' $R_HD
    Flow (Pad '  модуль' 'denso/ten/cenv_phase_unlock') $R_TXT 140
    Flow (Pad '  платформа' 'ARMv7  ·  Linux 3.10  ·  little-endian') $R_TXT 140
    Flow (Pad '  точка входа' 'libsysblkmng_plugin.so  +0x3450') $R_TXT 140
    $n = 0
    foreach ($e in $edits) { $n += $e.Hits.Count }
    Flow (Pad '  полезная нагрузка' ('прямая правка, 4 байта x ' + $n)) $R_TXT 140
    Nl
    # [*] — идёт попытка, красным. [+] — получилось, зелёным.
    Flow '  [*] сверка сигнатуры образа' $R_BAD 220
    Flow '  [+] цель подходит: регион EU, фаза 2' $R_GOOD 260
    Flow '  [*] проверка целостности зеркала' $R_BAD 220
    Flow '  [+] копии A и B согласованы' $R_GOOD 260
    Nl

    $BAR = 22
    foreach ($st in @(@('1', '416'), @('2', '1 284'), @('3', '2 048'))) {
        Con '' $R_BAD
        for ($i = 0; $i -le $BAR; $i++) {
            $con.SetLast('  [*] ступень ' + $st[0] + ' из 3   [' + ('#' * $i).PadRight($BAR, '.') + ']   ' + $st[1] + ' Б')
            Pause-Show 34
        }
        $con.SetLast(('  [+] ступень ' + $st[0] + ' из 3   [' + ('#' * $BAR) + ']   ' + $st[1] + ' Б   принято'), $R_GOOD)
        Pause-Show 160
    }
    Nl
    # Цепочка возврата: адреса бегут красным, пока звено не «встанет».
    Tw '// СБОРКА ЦЕПОЧКИ' $R_HD
    $gadgets = @(
        @('pop {r0, pc}',        'cenv_open'),
        @('pop {r1, r2, pc}',    'cenv_lock  -> 0'),
        @('blx r3',              'cenv_write'),
        @('pop {r4, lr}',        'возврат в поток')
    )
    foreach ($gd in $gadgets) {
        $con.Add('', $R_BAD)
        for ($i = 0; $i -lt 7; $i++) {
            $con.SetLast(('  0x' + ('{0:X6}' -f (Get-Random -Minimum 0x10000 -Maximum 0xFFFFF)) +
                          '   ' + $gd[0].PadRight(20) + '   подбор адреса'))
            Pause-Show 40
        }
        $con.SetLast(('  0x' + ('{0:X6}' -f (Get-Random -Minimum 0x30000 -Maximum 0x9FFFF)) +
                      '   ' + $gd[0].PadRight(20) + '   ' + $gd[1]), $R_GOOD)
        Pause-Show 130
    }
    Nl
    Flow '  [+] сессия открыта:  uid=0(root)  cenv=rw' $R_GOOD 300
    Pause-Show 300
}

# --- фаза: подмена образа секторов -------------------------------------------
# Здесь всё настоящее: те самые 4-килобайтные сектора, которые уйдут в чип,
# и их реальные CRC32 до и после правки.
function Show-Swap([byte[]]$cur, [byte[]]$target, $secs) {
    Show-Phase 'ПОДМЕНА ОБРАЗА'
    Nl; Tw '// ПОДМЕНА ОБРАЗА СЕКТОРОВ' $R_HD
    foreach ($s in $secs) {
        $a = [Ch341]::Crc32($cur, $s, 4096)
        $b = [Ch341]::Crc32($target, $s, 4096)
        Flow (Pad ('  сектор ' + (Hex6 $s)) '4096 байт  ·  подготовлен в памяти') $R_TXT 200
        Flow (Pad '    CRC32 до' ('{0:X8}' -f $a)) $R_DIM 150
        Flow (Pad '    CRC32 после' ('{0:X8}' -f $b)) $R_OK 200
    }
    Nl
    Flow (Pad '  готово к переносу' ([string]$secs.Count + ' сектора')) $R_OK 250
    Pause-Show 300
}

# --- фаза 7: финал -----------------------------------------------------------
function Show-Banner($edits) {
    Show-Phase 'ГОТОВО'
    $w = 58
    Nl
    # Слово набирается блоками: каждая строка сперва вспыхивает красным
    # («ещё расшифровывается») и тут же встаёт зелёной.
    $art = @(
        '█   █  █   █  █      ███   ████  █   █  █████  ████ ',
        '█   █  ██  █  █     █   █  █     █  █   █      █   █',
        '█   █  █ █ █  █     █   █  █     ███    ████   █   █',
        '█   █  █  ██  █     █   █  █     █  █   █      █   █',
        ' ███   █   █  █████  ███   ████  █   █  █████  ████ '
    )
    foreach ($row in $art) {
        Con ('      ' + $row) $R_BAD
        Pause-Show 70
        $con.SetLast(('      ' + $row), $R_GOOD)
        Pause-Show 60
    }
    Nl
    Con ([string][char]0x250C + ([string][char]0x2500 * $w) + [string][char]0x2510) $R_GOOD
    Pause-Show 90
    Con (Box-Row '' $w) $R_GOOD
    Pause-Show 90
    Con (Box-Row 'C A R P L A Y     A N D R O I D   A U T O' $w) $R_GOOD
    Pause-Show 260
    Con (Box-Row 'Р А З Б Л О К И Р О В А Н Ы' $w) $R_GOOD
    Pause-Show 260
    Con (Box-Row '' $w) $R_GOOD
    Pause-Show 90
    Con ([string][char]0x2514 + ([string][char]0x2500 * $w) + [string][char]0x2518) $R_GOOD
    Pause-Show 700
}
# ----------------------------------------------------------------- проверить чип
$btnCheck.Add_Click({
    $con.Clear(); Lock-Ui $true
    Show-Stage '// ПРОВЕРКА  ·  ЧТЕНИЕ БЕЗ ЗАПИСИ' 'Читаю микросхему'
    Set-State 'Проверка...' $COL_WORK
    Set-BusyBar
    try {
        Tw '// ПОДКЛЮЧЕНИЕ' $R_HD
        if (-not (Connect-Chip)) { return }
        $d = Read-Chip 'Чтение микросхемы'
        $u = Resolve-Unit $d
        if (-not $u.Ok) { return }
        $cpOn = Show-FeatureState $u.Params
        Show-RelatedState $u.Related
        Show-RepairState $u
        if (-not $cpOn) { Save-Factory $d }
        Nl
        if ($cpOn -and $script:fixNeed.Count -gt 0) {
            SayOk 'CarPlay и Android Auto уже активированы.'
            SayAm 'Найден след старой версии. Нажми кнопку — вернётся заводское значение.'
            $script:stage = 'done'; Set-State 'Включено, но есть что исправить' $COL_OK
            Show-Stage '// ПРОВЕРКА ЗАВЕРШЕНА' 'Найден след старой версии'
        } elseif ($cpOn) {
            SayOk 'CarPlay и Android Auto уже активированы.'
            $script:stage = 'done'; Set-State 'CarPlay и Android Auto уже включены' $COL_OK
            Show-Stage '// ПРОВЕРКА ЗАВЕРШЕНА' 'CarPlay и Android Auto уже включены'
        } else {
            SayOk 'CarPlay и Android Auto выключены. Блок подходит — можно активировать.'
            $script:stage = 'ready'; Set-State 'Готов к активации' $COL_OK
            Show-Stage '// ПРОВЕРКА ЗАВЕРШЕНА' 'Блок подходит к активации'
        }
        SayD 'В микросхему ничего не записано: проверка только читает.'
        if ($SHOWY) { Start-Sleep -Milliseconds 900 }
    } catch {
        SayBad ('Ошибка: ' + $_.Exception.Message)
        Set-State 'Сбой связи' $COL_BAD
    } finally { [Ch341]::Close(); Lock-Ui $false }
})

# ----------------------------------------------------------------- снять дамп
$btnBackup.Add_Click({
    $con.Clear(); Lock-Ui $true
    Show-Stage '// СНЯТИЕ ПОЛНОГО ОБРАЗА' 'Читаю микросхему'
    Set-State 'Снятие дампа...' $COL_WORK
    Set-BusyBar
    try {
        Tw '// ПОДКЛЮЧЕНИЕ' $R_HD
        if (-not (Connect-Chip)) { return }
        $d = Read-Chip 'Чтение микросхемы'
        Nl
        [void](Save-Backup $d)
        SayOk 'Готово. Ничего не изменено.'
        Set-State 'Дамп сохранён' $COL_OK
        Show-Stage '// ГОТОВО' 'Образ сохранён в папку dumps'
        if ($SHOWY) { Start-Sleep -Milliseconds 900 }
    } catch {
        SayBad ('Ошибка: ' + $_.Exception.Message)
        Set-State 'Сбой связи' $COL_BAD
    } finally { [Ch341]::Close(); Lock-Ui $false }
})

$btnFolder.Add_Click({ try { Start-Process explorer.exe -ArgumentList ('"' + $DumpsDir + '"') } catch { } })

$btnCopy.Add_Click({
    try {
        [Windows.Forms.Clipboard]::SetText($con.AllText)
        Set-State 'Журнал скопирован в буфер обмена' $COL_OK
    } catch { Set-State 'Не удалось скопировать' $COL_BAD }
})

$btnAuto.Add_Click({
    $script:autoOn = -not $script:autoOn
    if (-not $script:autoOn) { $script:autoWant = $false }
    Update-Steps
})

# ----------------------------------------------------------------- активировать
$btnGo.Add_Click({
    $selected = Get-Selected
    $script:skipShow = $false
    $con.Clear(); Lock-Ui $true
    Show-Stage '// ЭТАП 1 ИЗ 4  ·  ЧТЕНИЕ' 'Снимаю образ микросхемы'
    Set-State 'Активация...' $COL_WORK
    Set-BusyBar
    try {
        Tw '// ПОДКЛЮЧЕНИЕ' $R_HD
        if (-not (Connect-Chip)) { return }
        $uid = if ($FAKE) { '' } else { [Ch341]::UniqueId() }
        $cur = Read-Chip 'Чтение микросхемы'
        Nl
        $backup = Save-Backup $cur

        Show-Stage '// ЭТАП 2 ИЗ 4  ·  АНАЛИЗ' 'Ищу параметр по имени'
        Set-BusyBar
        $u = Resolve-Unit $cur
        if (-not $u.Ok) { Nl; SayBad 'ОСТАНОВЛЕНО, ничего не записано.'; return }
        $cpOn = Show-FeatureState $u.Params
        Show-RelatedState $u.Related
        Show-RepairState $u
        if (-not $cpOn) { Save-Factory $cur }

        # Список правок: CarPlay всегда, дополнительное — по переключателю,
        # плюс исправления следов старых версий. Уже включённое пропускаем.
        Nl
        Tw '// ПЛАН ЗАПИСИ' $R_HD
        $edits = New-Object System.Collections.ArrayList
        foreach ($f in $Features) {
            if (-not $f.Always -and -not ($selected | Where-Object { $_.Key -eq $f.Key })) { continue }
            $h = $u.Params[$f.Key]
            if (-not $h) { Flow (Pad ('  ' + $f.Title) 'параметра нет в этом ГУ, пропускаю') $R_DIM; continue }
            $need = @($h | Where-Object { $_.Val -ne $f.Target })
            if ($need.Count -eq 0) { Flow (Pad ('  ' + $f.Title) 'уже включено, правка не нужна') $R_DIM; continue }
            if ($need.Count -ne 2) {
                $vv = ($h | ForEach-Object { $_.Val }) -join ' / '
                SayBad ('  ' + $f.Title + ': копии A и B различаются (' + $vv + ').')
                SayBad '  ОСТАНОВЛЕНО, ничего не записано.'
                Set-State 'Проверка не прошла' $COL_BAD; return
            }
            [void]$edits.Add(@{ F = $f; Hits = $h })
        }
        foreach ($r in $u.Repairs) {
            Flow (Pad ('  ' + $r.F.Name) ('исправление, ' + $r.From)) $R_TXT
            [void]$edits.Add($r)
        }
        if ($edits.Count -eq 0) {
            Nl; SayOk 'Всё выбранное уже включено. Писать нечего.'
            $script:stage = 'done'; Set-State 'Уже включено' $COL_OK
            Show-Stage '// ГОТОВО' 'Всё выбранное уже включено'
            if ($SHOWY) { Start-Sleep -Milliseconds 900 }
            return
        }

        # Применяем к копии образа и считаем, сколько байт ДОЛЖНО измениться.
        $target = New-Object byte[] ($cur.Length)
        [Array]::Copy($cur, $target, $cur.Length)
        $expect = 0
        foreach ($e in $edits) {
            $nb = [BitConverter]::GetBytes([uint32]$e.F.Target)
            foreach ($h in $e.Hits) {
                $ob = [BitConverter]::GetBytes([uint32]$h.Val)
                for ($k = 0; $k -lt 4; $k++) { if ($ob[$k] -ne $nb[$k]) { $expect++ } }
                $nb.CopyTo($target, $h.Off)
            }
            $ad = ($e.Hits | ForEach-Object { Hex6 $_.Off }) -join ', '
            Flow (Pad ('  ' + $e.F.Name) ((Hex8 $e.Hits[0].Val) + '  ->  ' + (Hex8 $e.F.Target))) $R_OK
            SayD  ('           адреса ' + $ad)
        }

        $changed = [Ch341]::CountDiff($cur, $target)
        Nl
        Tw '// КОНТРОЛЬ ПЕРЕД ЗАПИСЬЮ' $R_HD
        Flow (Pad '  ожидалось изменённых байт' ([string]$expect)) $R_TXT
        if ($changed -ne $expect) {
            SayBad ('  получилось ' + $changed + '. ОСТАНОВЛЕНО, ничего не записано.')
            Set-State 'Проверка не прошла' $COL_BAD; return
        }
        Flow (Pad '  фактически изменено' ([string]$changed + '  совпало')) $R_OK

        $secs = Get-DiffSectors $cur $target
        if ($secs.Count -gt 8) {
            SayBad ('  различий слишком много (' + $secs.Count + ' секторов). ОСТАНОВЛЕНО.')
            Set-State 'Проверка не прошла' $COL_BAD; return
        }
        Flow (Pad '  секторов к записи' ([string]$secs.Count + '   ' + (($secs | ForEach-Object { Hex6 $_ }) -join '  '))) $R_OK
        [void](New-DumpFile 'carplay' $target)

        Show-Stage '// ЭТАП 3 ИЗ 4  ·  ИНЪЕКЦИЯ' 'Снимаю блокировку параметра'
        $script:showPhase = 0
        Show-Target $u $edits
        Show-Sweep  $cur $u $edits
        Show-Branch
        Show-Mirror $edits
        Show-Scan   $cur $secs
        Show-Crack  $u
        Show-Exploit $u $edits
        Show-Swap   $cur $target $secs
        Show-Unlock
        Show-Inject $edits $target $secs $true

        Show-Stage '// ЭТАП 4 ИЗ 4  ·  СВЕРКА' 'Перечитываю и сверяю побайтово'
        Set-BusyBar
        $after = Read-Chip 'Сверка'
        $bad = [Ch341]::CountDiff($after, $target)
        Nl
        if ($bad -ne 0) {
            SayBad ('СВЕРКА НЕ ПРОШЛА, расхождений: ' + $bad + '. НЕ СОБИРАЙ ГУ.')
            SayBad ('Нажми «Восстановить» и выбери ' + (Split-Path -Leaf $backup))
            Set-State 'Сверка не прошла' $COL_BAD
            Show-Stage '// ОШИБКА' 'Сверка не прошла'
            if ($SHOWY) { Start-Sleep -Milliseconds 1400 }
            return
        }
        Flow (Pad '  побайтовая сверка 8 МБ' 'расхождений нет') $R_OK

        foreach ($e in $edits) {
            $script:featOn[$e.F.Key] = $true
            if ($e.F.Key -eq 'cp') { Set-Ind 'cp' 'ВКЛЮЧЁН' $COL_OK } else { Set-Ind $e.F.Key 'ВКЛЮЧЕНО' $COL_OK }
        }
        $script:fixNeed = @()
        $script:stage = 'done'

        $rep = $null
        try { $rep = Write-Report $u.Fact $u.Car[0].Spec $edits $backup $secs $changed $uid $u.Related } catch { }
        if ($rep) { $script:lastReport = $rep }

        Show-Stage '// ГОТОВО' 'CarPlay и Android Auto включены'
        Show-Banner $edits
        Nl
        Say 'Снимай прищепку, собирай ГУ.'
        Say 'Заведи двигатель и подключи телефон оригинальным кабелем:'
        Say 'iPhone — появится CarPlay, Android — Android Auto.'
        Say 'Экран телефона при первом подключении должен быть разблокирован.'
        foreach ($e in @($edits | Where-Object { $_.From })) {
            Say ('Исправлено: ' + $e.F.Name + ' = ' + $e.F.Target + ' (' + $e.From + ').')
        }
        if ($rep) { Nl; SayD ('Отчёт для клиента: dumps\' + (Split-Path -Leaf $rep)) }
        Set-State 'Готово — CarPlay и Android Auto включены' $COL_GOOD
        Set-Prog 100 'ЗАПИСАНО И СВЕРЕНО' ('ВРЕМЯ ' + (Clock))
        if ($SHOWY) { Start-Sleep -Milliseconds 1600 }
    } catch {
        SayBad ('Ошибка: ' + $_.Exception.Message)
        SayD 'Если она возникла на этапе записи — нажми «Восстановить».'
        Set-State 'Сбой' $COL_BAD
    } finally { [Ch341]::Close(); Lock-Ui $false }
})

# ----------------------------------------------------------------- восстановить
# Работа вынесена из обработчика: обработчик только спрашивает файл.
function Invoke-Restore([string]$path) {
    $con.Clear(); Lock-Ui $true
    Show-Stage '// ВОССТАНОВЛЕНИЕ ИЗ ФАЙЛА' 'Возвращаю состояние из дампа'
    Set-State 'Восстановление...' $COL_WORK
    Set-BusyBar
    try {
        Tw '// ПРОВЕРКА ФАЙЛА' $R_HD
        if (-not (Test-Path $path)) { SayBad 'Файл не найден. Отменено.'; Set-State 'Неверный файл' $COL_BAD; return }
        $t = [IO.File]::ReadAllBytes($path)
        Flow (Pad '  файл' (Split-Path -Leaf $path)) $R_TXT
        if ($t.Length -ne [Ch341]::SIZE) {
            SayBad ('  размер ' + $t.Length + ' байт, а нужно ровно 8388608. Отменено.')
            Set-State 'Неверный файл' $COL_BAD; return
        }
        Flow (Pad '  размер' '8 388 608 байт  верно') $R_OK
        # Табличка файла: без неё это не дамп ГУ (или он повреждён) — не пишем.
        $ff = Get-Factory $t
        if (-not $ff.Epid) {
            SayBad '  в файле нет заводской таблички (EP-ID) — это не дамп ГУ или он повреждён. Отменено.'
            Set-State 'Неверный файл' $COL_BAD; return
        }
        Flow (Pad '  блок в файле' ((Format-PartNo $ff.Part) + '   EP-ID ' + $ff.Epid)) $R_TXT
        if (-not (Connect-Chip)) { return }
        $cur = Read-Chip 'Чтение микросхемы'
        Nl
        Tw '// СВЕРКА БЛОКА' $R_HD
        $cf = Get-Factory $cur
        if ($cf.Epid) {
            Flow (Pad '  блок на прищепке' ((Format-PartNo $cf.Part) + '   EP-ID ' + $cf.Epid)) $R_TXT
            if (($cf.Epid -cne $ff.Epid) -or ($cf.Part -and $ff.Part -and $cf.Part -cne $ff.Part)) {
                # Дамп чужого блока унёс бы в этот его серийный номер, ключи HDCP
                # и сопряжения Bluetooth. Никаких «продолжить всё равно».
                SayBad ('  ДАМП ДРУГОГО БЛОКА: в файле EP-ID ' + $ff.Epid + ', на прищепке ' + $cf.Epid + '.')
                SayBad '  Запись перенесла бы в этот блок чужой серийный номер, ключи HDCP'
                SayBad '  и сопряжения Bluetooth. Отменено, ничего не записано.'
                SayD   ('  Дампы этого блока: ' + (Split-Path -Leaf $DumpsDir) + '\*_' + (Get-UnitTag $cur) + '_*.bin и zavod_' + (Get-UnitTag $cur) + '.bin')
                Set-State 'Дамп другого блока' $COL_BAD; return
            }
            Flow (Pad '  совпадение' 'тот же блок') $R_OK
        } else {
            # Табличка на чипе не читается — например, её сектор стёрт оборванной
            # записью. Восстановить нужно как раз тогда, но решает человек.
            SayAm '  заводская табличка на микросхеме не читается — сверить блок с файлом нельзя.'
            if (-not (Confirm-Risky 'Табличка не читается' ('Заводская табличка на микросхеме не читается, поэтому нельзя проверить, что файл от этого же блока.' +
                    "`r`n`r`nВ файле: " + (Format-PartNo $ff.Part) + ', EP-ID ' + $ff.Epid +
                    "`r`n`r`nПиши, только если точно знаешь, что этот дамп снят с блока на прищепке.") 'Записать дамп')) {
                SayD '  Отменено, ничего не записано.'
                Set-State 'Отменено' $COL_WAIT; return
            }
            SayAm '  подтверждено вручную'
        }
        $secs = Get-DiffSectors $cur $t
        Nl
        if ($secs.Count -eq 0) { SayOk 'Чип уже совпадает с файлом, писать нечего.'; Set-State 'Совпадает' $COL_OK; return }
        # То, что сейчас на чипе, тоже сохраняем: восстановление можно откатить.
        [void](Save-Backup $cur 'pered_vosst' 'копия перед записью')
        Flow (Pad '  секторов к записи' ([string]$secs.Count)) $R_TXT
        Show-Stage '// ЗАПИСЬ' 'Возвращаю содержимое из файла'
        Write-Sectors $t $secs
        Show-Stage '// СВЕРКА' 'Перечитываю и сверяю побайтово'
        Set-BusyBar
        $after = Read-Chip 'Сверка'
        $bad = [Ch341]::CountDiff($after, $t)
        Nl
        if ($bad -eq 0) {
            SayOk 'Восстановлено, сверка пройдена побайтово.'
            Set-State 'Восстановлено' $COL_OK
            Show-Stage '// ГОТОВО' 'Микросхема восстановлена'
            if ($SHOWY) { Start-Sleep -Milliseconds 1200 }
        } else {
            SayBad ('Сверка не прошла, расхождений: ' + $bad + '. Повтори восстановление.')
            Set-State 'Сверка не прошла' $COL_BAD
        }
    } catch {
        SayBad ('Ошибка: ' + $_.Exception.Message)
        Set-State 'Сбой' $COL_BAD
    } finally { [Ch341]::Close(); Lock-Ui $false }
}

$btnRestore.Add_Click({
    $dlg = New-Object Windows.Forms.OpenFileDialog
    $dlg.InitialDirectory = $DumpsDir
    $dlg.Filter = 'Дампы (*.bin)|*.bin'
    if ($dlg.ShowDialog() -ne [Windows.Forms.DialogResult]::OK) { return }
    Invoke-Restore $dlg.FileName
})

# ----------------------------------------------------------- аварийная запись
# Пишет несколько 4-байтных значений по фиксированным адресам области FLAG.
# Тот же путь, что и у активации: чтение -> резервная копия -> правка ->
# запись затронутых секторов -> побайтовая сверка. Адреса вне FLAG отвергаются.
function Invoke-Rescue($item) {
    $con.Clear(); Lock-Ui $true
    Show-Stage '// АВАРИЙНЫЙ РЕЖИМ' $item.Title
    Set-State ($item.Title + '...') $COL_WORK
    Set-BusyBar
    try {
        Tw '// КОНТРОЛЬ АДРЕСОВ' $R_HD
        foreach ($w in $item.Writes) {
            if ($w.Off -lt $FLAG_LO -or ($w.Off + 4) -gt $FLAG_HI) {
                SayBad ('  адрес ' + (Hex6 $w.Off) + ' вне области управления загрузкой. ОСТАНОВЛЕНО.')
                Set-State 'Проверка не прошла' $COL_BAD; return
            }
            Flow (Pad ('  ' + (Hex6 $w.Off)) 'внутри области флагов загрузки') $R_OK
        }
        if (-not (Connect-Chip)) { return }
        $cur = Read-Chip 'Чтение микросхемы'
        Nl
        [void](Save-Backup $cur)

        $target = New-Object byte[] ($cur.Length)
        [Array]::Copy($cur, $target, $cur.Length)
        $expect = 0
        Nl
        Tw '// ПЛАН ЗАПИСИ' $R_HD
        foreach ($w in $item.Writes) {
            $nb = [BitConverter]::GetBytes([uint32]$w.Val)
            $ov = [BitConverter]::ToUInt32($cur, $w.Off)
            for ($k = 0; $k -lt 4; $k++) { if ($cur[$w.Off + $k] -ne $nb[$k]) { $expect++ } }
            $nb.CopyTo($target, $w.Off)
            Flow (Pad ('  ' + (Hex6 $w.Off)) ((Hex8 $ov) + '  ->  ' + (Hex8 $w.Val))) $R_OK
        }
        if ($expect -eq 0) {
            Nl; SayOk 'Всё уже в нужном состоянии. Писать нечего.'
            Set-State 'Изменений не требуется' $COL_OK; return
        }

        $changed = [Ch341]::CountDiff($cur, $target)
        if ($changed -ne $expect) {
            SayBad ('Ожидалось ' + $expect + ' изменённых байт, вышло ' + $changed + '. ОСТАНОВЛЕНО.')
            Set-State 'Проверка не прошла' $COL_BAD; return
        }
        $secs = Get-DiffSectors $cur $target
        if ($secs.Count -gt 3) {
            SayBad ('Затронуто секторов: ' + $secs.Count + ' — больше ожидаемого. ОСТАНОВЛЕНО.')
            Set-State 'Проверка не прошла' $COL_BAD; return
        }
        Flow (Pad '  байт к изменению' ([string]$changed)) $R_OK
        Flow (Pad '  секторов' (($secs | ForEach-Object { Hex6 $_ }) -join '  ')) $R_OK

        Show-Stage '// ЗАПИСЬ ФЛАГОВ' $item.Title
        Nl
        Tw '// ЗАПИСЬ В SPI' $R_HD
        Write-Sectors $target $secs

        Show-Stage '// СВЕРКА' 'Перечитываю и сверяю побайтово'
        Set-BusyBar
        $after = Read-Chip 'Сверка'
        $bad = [Ch341]::CountDiff($after, $target)
        Nl
        if ($bad -ne 0) {
            SayBad ('СВЕРКА НЕ ПРОШЛА, расхождений: ' + $bad + '. Повтори операцию.')
            Set-State 'Сверка не прошла' $COL_BAD; return
        }
        SayOk 'Сверка пройдена побайтово.'
        Nl
        Say 'Готово. Снимай прищепку, собирай ГУ и пробуй запустить.'
        Set-State 'Готово' $COL_OK
        Show-Stage '// ГОТОВО' $item.Title
        if ($SHOWY) { Start-Sleep -Milliseconds 1200 }
    } catch {
        SayBad ('Ошибка: ' + $_.Exception.Message)
        Set-State 'Сбой' $COL_BAD
    } finally { [Ch341]::Close(); Lock-Ui $false }
}

# ------------------------------------------------------------------ диалоги
# Все окна программы — в одной рамке: узкая шапка с логотипом и крестиком,
# Esc закрывает. Содержимое начинается с $DLG_TOP.
$DLG_TOP = 40
function New-Dialog([string]$title, [double]$w, [double]$h) {
    $d                 = New-Object KitUi.ShellForm
    $d.Text            = $title
    $d.AutoScaleMode   = 'None'
    $d.FormBorderStyle = 'None'
    $d.StartPosition   = 'CenterParent'
    $d.ShowInTaskbar   = $false
    $d.MaximizeBox     = $false; $d.MinimizeBox = $false
    $d.BackColor       = [KitUi.Theme]::Bg
    $d.ForeColor       = [KitUi.Theme]::Ink
    $d.Font            = Fnt 9.5
    $d.KeyPreview      = $true
    $d.Icon            = $AppIcon
    $d.Grip            = 0
    $d.CaptionHeight   = Px $DLG_TOP
    $d.ClientSize      = New-Object Drawing.Size((Px $w), (Px $h))

    $tb          = New-Object KitUi.TitleBar
    $tb.Compact  = $true
    $tb.Title    = $title
    $tb.Location = New-Object Drawing.Point(1, 1)
    $tb.Size     = New-Object Drawing.Size(($d.ClientSize.Width - 2), ((Px $DLG_TOP) - 1))
    $d.Controls.Add($tb)

    $x          = New-Object KitUi.WinButton
    $x.Kind     = 1
    $x.Location = New-Object Drawing.Point(($tb.Width - (Px 44)), 0)
    $x.Size     = New-Object Drawing.Size((Px 44), $tb.Height)
    $tb.Controls.Add($x)
    $x.Add_Click({ $d.DialogResult = [Windows.Forms.DialogResult]::Cancel; $d.Close() }.GetNewClosure())
    $d.Add_KeyDown({
        if ($_.KeyCode -eq 'Escape') { $d.DialogResult = [Windows.Forms.DialogResult]::Cancel; $d.Close(); $_.Handled = $true }
    }.GetNewClosure())
    return $d
}

# Открыть адрес в браузере. Только http(s), чтобы кнопка не могла запустить что-то ещё.
function Open-Url([string]$u) {
    if ($u -match '^https?://') { try { Start-Process $u } catch { } }
}

# Подтверждение рискованного шага. По умолчанию (Esc, крестик) — отказ.
# Стенд: окна не показывает, ответ берёт из CPA_CONFIRM=1 (иначе — отказ).
function Confirm-Risky([string]$title, [string]$text, [string]$yes) {
    if ($env:CPA_SNAP) { return ($env:CPA_CONFIRM -eq '1') }
    $d = New-Dialog $title 520 270
    [void](New-Label ('// ' + $title.ToUpper()) 22 ($DLG_TOP + 18) 476 16 ([KitUi.Theme]::Accent) (Mno 8.75 $true) $d)
    [void](New-Label $text 22 ($DLG_TOP + 44) 476 140 ([KitUi.Theme]::Ink2) (Fnt 9.5) $d)
    $no = New-Object KitUi.ModernButton
    $no.Text = 'Отмена'; $no.Quiet = $true
    $no.Location = Pt (520 - 22 - 130) ($DLG_TOP + 192); $no.Size = Sz 130 30
    $no.Add_Click({ $d.DialogResult = [Windows.Forms.DialogResult]::Cancel; $d.Close() }.GetNewClosure())
    $d.Controls.Add($no)
    $ok = New-Object KitUi.ModernButton
    $ok.Text = $yes
    $ok.Location = Pt 22 ($DLG_TOP + 192); $ok.Size = Sz 170 30
    $ok.Add_Click({ $d.DialogResult = [Windows.Forms.DialogResult]::OK; $d.Close() }.GetNewClosure())
    $d.Controls.Add($ok)
    $r = $d.ShowDialog($form)
    $d.Dispose()
    return ($r -eq [Windows.Forms.DialogResult]::OK)
}

# «О программе»: логотип, версия, что делает, клавиши, ссылки.
function Show-About {
    $d = New-Dialog 'О программе' 560 452
    $lg          = New-Object KitUi.LogoBox
    $lg.Location = Pt 26 ($DLG_TOP + 24)
    $lg.Size     = Sz 76 76
    $d.Controls.Add($lg)

    [void](New-Label $APP_NAME 122 ($DLG_TOP + 22) 410 32 ([KitUi.Theme]::Ink) (Fnt 17 $true) $d)
    [void](New-Label 'для Toyota Camry 70 (XV70)  ·  Denso Ten 7"  ·  без JBL' 122 ($DLG_TOP + 56) 410 20 ([KitUi.Theme]::Ink2) (Fnt 10) $d)
    [void](New-Label ('ВЕРСИЯ ' + $KIT_VERSION + '   ·   ' + $APP_AUTHOR.ToUpper() + '   ·   86140-33310 / 86140-33311') 122 ($DLG_TOP + 82) 420 16 ([KitUi.Theme]::HeaderSub) (Mno 8.25) $d)

    $card = New-Object KitUi.Card
    $card.Location = Pt 26 ($DLG_TOP + 118)
    $card.Size     = Sz 508 150
    $d.Controls.Add($card)
    [void](New-Label 'ЧТО ДЕЛАЕТ' 18 14 470 14 ([KitUi.Theme]::Accent) (Mno 7.5 $true) $card)
    [void](New-Label ('Включает CarPlay и Android Auto на штатном головном устройстве, меняя один параметр ' +
                      'в блоке заводских настроек (VCLINF_TEN_PHASE 2 → 100) в обеих зеркальных копиях. ' +
                      'Перед любой записью снимается полный дамп микросхемы, после записи — побайтовая сверка. ' +
                      'Парт-номер, серийный номер, ключи HDCP и сопряжения Bluetooth не трогаются.') `
           18 32 474 84 ([KitUi.Theme]::Ink2) (Fnt 9) $card)
    [void](New-Label 'Нужна прошивка ГУ 1257 или новее · проверено автором на 86140-33311 с 1413.' 18 118 474 18 ([KitUi.Theme]::Muted) (Fnt 8.5) $card)

    [void](New-Label 'КЛАВИШИ' 26 ($DLG_TOP + 284) 200 14 ([KitUi.Theme]::Accent) (Mno 7.5 $true) $d)
    [void](New-Label 'F5 проверить · F9 включить · F2 снять дамп · Ctrl+L скопировать журнал' 26 ($DLG_TOP + 302) 508 16 ([KitUi.Theme]::Muted) (Mno 8.25) $d)
    [void](New-Label 'F1 инструкция · Esc пропустить показ · клик по логотипу — это окно' 26 ($DLG_TOP + 320) 508 16 ([KitUi.Theme]::Muted) (Mno 8.25) $d)

    $x = 26
    foreach ($lk in @('GitHub', 'Drive2')) {
        $u = $LINKS[$lk]
        if (-not $u) { continue }
        $b = New-Object KitUi.ModernButton
        $b.Text = $(if ($lk -eq 'GitHub') { 'Проект на GitHub' } else { 'Запись на DRIVE2' })
        $b.Location = Pt $x ($DLG_TOP + 352); $b.Size = Sz 170 30
        $b.Tag = $u
        $b.Add_Click({ Open-Url ([string]$this.Tag) })
        $d.Controls.Add($b)
        $x += 182
    }
    $ok = New-Object KitUi.ModernButton
    $ok.Text = 'Закрыть'; $ok.Quiet = $true
    $ok.Location = Pt (560 - 26 - 110) ($DLG_TOP + 352); $ok.Size = Sz 110 30
    $ok.Add_Click({ $d.DialogResult = [Windows.Forms.DialogResult]::OK; $d.Close() }.GetNewClosure())
    $d.Controls.Add($ok)

    # Стенд: снять окно «О программе» и закрыть его.
    if ($env:CPA_SNAP -and [string]$env:CPA_AUTORUN -match 'about') {
        $d.Add_Shown({
            [Windows.Forms.Application]::DoEvents()
            $bmp = New-Object Drawing.Bitmap($d.Width, $d.Height)
            $d.DrawToBitmap($bmp, (New-Object Drawing.Rectangle(0, 0, $d.Width, $d.Height)))
            $bmp.Save(($env:CPA_SNAP -replace '\.png$', '_about.png'), [Drawing.Imaging.ImageFormat]::Png)
            $bmp.Dispose()
            $d.DialogResult = [Windows.Forms.DialogResult]::Cancel; $d.Close()
        }.GetNewClosure())
    }
    [void]$d.ShowDialog($form)
    $d.Dispose()
}
$head.Add_LogoClick({ if (-not $script:busy) { Show-About } })

# Окно выбора: три варианта, каждый с объяснением. Ничего не пишет до выбора.
function Show-RescueDialog {
    $rowH = 78
    $d = New-Dialog 'Аварийный режим' 580 ($DLG_TOP + 112 + $Rescue.Count * ($rowH + 8) + 46)

    [void](New-Label '// АВАРИЙНЫЙ РЕЖИМ' 22 ($DLG_TOP + 18) 520 16 ([KitUi.Theme]::Accent) (Mno 8.75 $true) $d)
    [void](New-Label 'Что случилось с блоком?' 22 ($DLG_TOP + 38) 520 28 ([KitUi.Theme]::Ink) (Fnt 13 $true) $d)
    [void](New-Label 'Меняются только настройки загрузки — 4 байта на пункт. Прошивка и параметры не трогаются.' `
           22 ($DLG_TOP + 68) 536 38 ([KitUi.Theme]::Muted) (Fnt 9) $d)

    $y = $DLG_TOP + 116
    foreach ($r in $Rescue) {
        $card = New-Object KitUi.Card
        $card.Location = Pt 22 $y
        $card.Size     = Sz 536 $rowH
        $d.Controls.Add($card)

        $b = New-Object KitUi.ModernButton
        $b.Text = $r.Title; $b.Location = Pt 12 12; $b.Size = Sz 512 28
        $card.Controls.Add($b)
        [void](New-Label $r.Desc 14 44 508 30 ([KitUi.Theme]::Muted) (Fnt 8.5) $card)

        $b.Add_Click({
            $script:rescuePick = $this.Tag
            $d.DialogResult = [Windows.Forms.DialogResult]::OK
            $d.Close()
        }.GetNewClosure())
        $b.Tag = $r
        $y += $rowH + 8
    }

    $cancel = New-Object KitUi.ModernButton
    $cancel.Text = 'Отмена'; $cancel.Quiet = $true
    $cancel.Location = Pt 22 ($y + 6); $cancel.Size = Sz 130 28
    $cancel.Add_Click({ $d.DialogResult = [Windows.Forms.DialogResult]::Cancel; $d.Close() })
    $d.Controls.Add($cancel)

    $script:rescuePick = $null
    # Стенд: снять окно выбора и сразу закрыть его, ничего не выбрав.
    if ($env:CPA_SNAP -and [string]$env:CPA_AUTORUN -match 'rescuedlg') {
        $d.Add_Shown({
            [Windows.Forms.Application]::DoEvents()
            $bmp = New-Object Drawing.Bitmap($d.Width, $d.Height)
            $d.DrawToBitmap($bmp, (New-Object Drawing.Rectangle(0, 0, $d.Width, $d.Height)))
            $bmp.Save(($env:CPA_SNAP -replace '\.png$', '_dlg.png'), [Drawing.Imaging.ImageFormat]::Png)
            $bmp.Dispose()
            $d.DialogResult = [Windows.Forms.DialogResult]::Cancel; $d.Close()
        }.GetNewClosure())
    }
    [void]$d.ShowDialog($form)
    $d.Dispose()
    return $script:rescuePick
}

$btnRescue.Add_Click({
    $pick = Show-RescueDialog
    if ($pick) { Invoke-Rescue $pick }
})

# -------------------------------------------------------------- драйвер
# ГЛАВНОЕ ПРАВИЛО: если программатор уже отвечает, драйвер НЕ ТРОГАЕМ.
# Поставить пакет поверх более свежего — верный способ сломать то, что работало:
# pnputil привяжет к устройству тот пакет, который ему дали, не сравнивая версии.
#
#   driver\install — рабочий пакет WCH 2.4.2023.10, подписан, ставится молча (x64)
#   driver\setup   — вендорский установщик, все архитектуры, запасной путь
$btnDriver.Add_Click({
    $con.Clear()
    Lock-Ui $true
    try {
        Tw '// ДРАЙВЕР CH341A' $R_HD
        # 1. Не сломать то, что и так работает
        if (Test-Path (Join-Path $DriverDir 'CH341DLLA64.DLL')) {
            [void][Ch341]::Preload($DriverDir)
            if ([Ch341]::Open()) {
                [Ch341]::Close()
                Flow (Pad '  проверка' 'программатор отвечает') $R_OK
                SayOk 'Драйвер уже установлен. Ставить ничего не нужно —'
                SayOk 'переустановка поверх рабочего пакета может только навредить.'
                Nl
                Say 'Подключай прищепку и жми кнопку — программа проверит ГУ.'
                Set-State 'Драйвер уже стоит' $COL_OK
                return
            }
        }

        Flow (Pad '  проверка' 'программатор не отвечает') $R_AMB
        Say 'Ставлю драйвер CH341A. Windows спросит права администратора — подтверди.'
        Nl

        $insDir = Join-Path $DriverDir 'install'
        $inf    = Join-Path $insDir 'CH341WDM.INF'
        $setDir = Join-Path $DriverDir 'setup'
        $setup  = Join-Path $setDir 'SETUP.EXE'
        $done   = $false

        # 2. Обычный путь: x64 и подписанный пакет — pnputil справляется молча
        if ([Environment]::Is64BitOperatingSystem -and (Test-Path $inf)) {
            try {
                $p = Start-Process -FilePath 'pnputil.exe' `
                                   -ArgumentList @('/add-driver', ('"' + $inf + '"'), '/install') `
                                   -Verb RunAs -Wait -PassThru
                # 0 — поставлен, 259 (ERROR_NO_MORE_ITEMS) — уже был, оба годятся;
                # 3010 / 1641 — поставлен, Windows просит перезагрузку
                if ($p.ExitCode -eq 0 -or $p.ExitCode -eq 259) { SayOk '  драйвер установлен'; $done = $true }
                elseif ($p.ExitCode -eq 3010 -or $p.ExitCode -eq 1641) {
                    SayOk '  драйвер установлен'
                    SayAm '  Windows просит перезагрузку: если программатор не появится — перезагрузи компьютер.'
                    $done = $true
                }
                else { SayAm ('  pnputil вернул код ' + $p.ExitCode) }
            } catch {
                SayAm '  запрос прав администратора отклонён'
            }
        }

        # 3. Запасной путь: вендорский установщик — он умеет x86 и ARM64
        if (-not $done -and (Test-Path $setup)) {
            Nl
            Say 'Пробую штатный установщик WCH — нажми в нём кнопку INSTALL.'
            try {
                Start-Process -FilePath $setup -WorkingDirectory $setDir -Verb RunAs -Wait
                Say 'Установщик закрыт.'
                $done = $true
            } catch {
                SayAm 'Установщик запустить не удалось.'
            }
        }

        Nl
        if ($done) {
            SayOk 'Вынь программатор из USB и вставь обратно, затем проверь ГУ.'
            Set-State 'Драйвер установлен' $COL_OK
        } else {
            SayBad 'Поставь вручную: папка driver\setup, запусти SETUP.EXE,'
            SayBad 'либо правый клик по driver\install\CH341WDM.INF -> «Установить».'
            Set-State 'Поставь вручную' $COL_BAD
        }
    } catch {
        SayBad ('Ошибка: ' + $_.Exception.Message)
        Set-State 'Сбой' $COL_BAD
    } finally {
        [Ch341]::Close()
        Lock-Ui $false
    }
})

# Переключатель меняет подпись шага 3 и подсказку.
foreach ($c in $Checks.Values) {
    $c.Box.Add_CheckedChanged({ Update-Steps; Set-Hint (Get-Hint) })
}

# ------------------------------------------------------------------ горячие клавиши
$form.Add_KeyDown({
    # Esc не отменяет операцию — только досматривание показа. Запись идёт как шла.
    if ($_.KeyCode -eq 'Escape')  { $script:skipShow = $true; $_.Handled = $true }
    elseif ($_.KeyCode -eq 'F5')  { if ($btnCheck.Enabled)  { $btnCheck.PerformClick() };  $_.Handled = $true }
    elseif ($_.KeyCode -eq 'F9')  { if ($btnGo.Enabled)     { $btnGo.PerformClick() };     $_.Handled = $true }
    elseif ($_.KeyCode -eq 'F2')  { if ($btnBackup.Enabled) { $btnBackup.PerformClick() }; $_.Handled = $true }
    elseif ($_.KeyCode -eq 'F1')  { try { Start-Process $ReadMe } catch { }; $_.Handled = $true }
    elseif ($_.Control -and $_.KeyCode -eq 'L') { $btnCopy.PerformClick(); $_.Handled = $true }
})

# --------------------------------------------------------------------- старт
# Самообследование: человек должен видеть, что программа проверила,
# а не гадать, почему кнопка не нажимается.
function Start-SelfCheck {
    Con ($APP_FULL.ToUpper() + '   v' + $KIT_VERSION) $R_HD
    Rule
    Con 'TOYOTA CAMRY XV70   ·   DENSO TEN 7"   ·   86140-33310 / 86140-33311' $R_DIM
    if ($FAKE) {
        Nl
        Con '  ДЕМО-РЕЖИМ. Всё, что будет дальше, идёт по файлу-образцу:' $R_AMB
        Con ('  ' + $FAKE) $R_AMB
        Con '  Программатор не открывается, микросхема не трогается.' $R_AMB
    }
    Nl

    Tw '// ПРОВЕРКА СИСТЕМЫ' $R_HD
    $os = try { (Get-CimInstance Win32_OperatingSystem -ErrorAction Stop).Caption } catch { 'Windows' }
    Flow (Pad '  система' $os) $R_TXT
    Flow (Pad '  разрядность' $(if ([Environment]::Is64BitProcess) { '64 бита' } else { '32 бита' })) $R_TXT
    Flow (Pad '  PowerShell' ([string]$PSVersionTable.PSVersion)) $R_TXT
    Flow (Pad '  масштаб экрана' ([string][int]($K * 100) + ' %')) $R_TXT

    $dllOk = Test-Path (Join-Path $DriverDir 'CH341DLLA64.DLL')
    Flow (Pad '  библиотека CH341' $(if ($dllOk) { 'на месте' } else { 'НЕ НАЙДЕНА, папка driver повреждена' })) $(if ($dllOk) { $R_OK } else { $R_BAD })
    $pkOk = Test-Path (Join-Path $DriverDir 'install\CH341WDM.INF')
    Flow (Pad '  пакет драйвера' $(if ($pkOk) { 'на месте' } else { 'НЕ НАЙДЕН' })) $(if ($pkOk) { $R_OK } else { $R_BAD })
    $dd = if ($DumpsDir.StartsWith($Root)) { $DumpsDir.Substring($Root.Length).TrimStart([char]92) } else { $DumpsDir }
    Flow (Pad '  папка дампов' $dd) $R_DIM
    Nl

    Tw '// ПРОВЕРКА ПОДКЛЮЧЕНИЙ' $R_HD
    $drv = if ($FAKE) { $true } else { Test-DriverInstalled }
    Flow (Pad '  драйвер в системе' $(if ($drv) { 'установлен' } else { 'НЕ УСТАНОВЛЕН' })) $(if ($drv) { $R_OK } else { $R_AMB })
    $pr = $false
    if ($FAKE) { $pr = $true } else { try { $pr = [Ch341]::Probe() } catch { $pr = $false } }
    Flow (Pad '  программатор' $(if ($pr) { 'отвечает' } else { 'не отвечает' })) $(if ($pr) { $R_OK } else { $R_AMB })
    Nl

    if (-not $drv -and -not $pr) {
        SayAm 'Драйвер программатора не установлен.'
        Say 'Нажми кнопку — программа поставит его сама, нужно только'
        Say 'подтвердить запрос прав администратора.'
    } elseif (-not $pr) {
        SayAm 'Драйвер стоит, но программатор не отвечает.'
        Say 'Воткни его в USB — шаги 2 и 3 включатся сами.'
    } else {
        SayOk 'Всё готово. Порядок работы:'
        Say '  шаг 2 — прочитает микросхему и покажет, что за ГУ и что уже включено'
        Say '  шаг 3 — включит CarPlay / Android Auto'
        Nl
        SayD 'Резервная копия снимается всегда, до любой записи.'
    }
    Nl
    SayD 'Клавиши: F5 проверить · F9 включить · F2 снять дамп · Ctrl+L скопировать · F1 инструкция'
    SayD 'Клик по логотипу — о программе. Окно тянется за нижнюю кромку.'
    Nl
}

Start-SelfCheck
Update-Links

# Раз в полторы секунды перепроверяем связь; между этим — кадры анимации,
# чтобы точка связи дышала, а полоса «занято» ехала.
$script:tick = 0
$timer          = New-Object Windows.Forms.Timer
$timer.Interval = 70
$timer.Add_Tick({
    try {
        $script:tick++
        $script:phase = $script:phase + 0.22
        $bar.Phase   = [single]$script:phase
        $stBar.Phase = [single]$script:phase
        if ($bar.Indet)   { $bar.Invalidate() }
        if ($stBar.Indet) { $stBar.Invalidate() }
        if (($script:tick % 7) -eq 0) { $con.Blink() }
        if (($script:tick % 21) -eq 0) { Update-Links }
        if ($script:autoWant -and -not $script:busy) {
            $script:autoWant = $false
            if ($btnCheck.Enabled) { $btnCheck.PerformClick() }
        }
    } catch { }
})
$form.Add_Shown({ $timer.Start() })
$form.Add_FormClosing({ $timer.Stop(); try { [Ch341]::Close() } catch { } })

# Окно тянется только по высоте: ширина держит выверенную сетку,
# а высота отдаётся журналу — на большом экране видно втрое больше строк.
$form.Add_Load({
    $form.MinimumSize = New-Object Drawing.Size(($form.Width), ([Math]::Min((Px $MIN_H), $work.Height)))
    $form.MaximumSize = New-Object Drawing.Size(($form.Width), $work.Height)
})

# Для стенда: CPA_AUTORUN=check|go|restore|rescuedlg|about — нажать кнопки самому,
# CPA_SNAP=путь.png — снять окно в файл (и журнал в путь.log.txt) и закрыться.
# restore берёт файл из CPA_RESTORE; ответ на подтверждения — CPA_CONFIRM=1.
if ($env:CPA_SNAP) {
    $form.Add_Shown({
        try {
            $script:autoOn = $false; $script:autoWant = $false
            [Windows.Forms.Application]::DoEvents()
            $auto = [string]$env:CPA_AUTORUN
            if ($auto -match 'check') { $btnCheck.PerformClick() }
            if ($auto -match 'go')    { $btnGo.PerformClick() }
            foreach ($r in $Rescue) { if ($auto -match ('rescue:' + $r.Key)) { Invoke-Rescue $r } }
            if ($auto -match '\brestore\b' -and $env:CPA_RESTORE) { Invoke-Restore $env:CPA_RESTORE }
            if ($auto -match 'rescuedlg') { $btnRescue.PerformClick() }
            if ($auto -match 'about')     { Show-About }
            [Windows.Forms.Application]::DoEvents()
            Save-Shot ''
            # журнал прогона рядом со снимком — для автопроверок
            [IO.File]::WriteAllText(($env:CPA_SNAP -replace '\.png$', '.log.txt'), $con.AllText, (New-Object Text.UTF8Encoding($true)))
        } catch {
            [IO.File]::WriteAllText($env:CPA_SNAP + '.err.txt', ($_ | Out-String))
        }
        $form.Close()
    })
}

[void]$form.ShowDialog()
