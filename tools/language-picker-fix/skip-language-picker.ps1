<#
skip-language-picker.ps1 - workaround for WSM 0.2.8 setup failing at 42 %
"WSM couldn't take control of the macOS installer" (issues #260, #268, #270).

macOS Tahoe Recovery opens on a Language picker. WSM 0.2.8 does not answer it, so it can never
open Terminal. This script watches the setup VM's screen through its QMP socket and, when the
picker is up, clicks its Continue arrow (and if needed presses Return). It changes no WSM file.

Use: run it, then press "Reintentar"/"Retry" in WSM. It stops by itself once the picker is gone.
  powershell -ExecutionPolicy Bypass -File .\skip-language-picker.ps1
#>
param(
    [string]$WsmRoot = "$env:LOCALAPPDATA\Programs\WSM",
    [string]$VmName = "wsm-default",
    [int]$Minutes = 20
)
$ErrorActionPreference = 'Stop'

$csharp = @'
// Helper for skip-language-picker.ps1. C# 5 so that Windows PowerShell 5.1's Add-Type compiles it.
// Talks to the setup VM's QMP socket (AF_UNIX, Windows 10 1803+), takes screendumps and answers
// Recovery's Language picker, which WSM 0.2.8 cannot get past (#260, #268, #270).
using System;
using System.IO;
using System.Net;
using System.Net.Sockets;
using System.Text;
using System.Threading;

public class WsmUnixEndPoint : EndPoint {
    private readonly string path;
    public WsmUnixEndPoint(string path) { this.path = path; }
    public override AddressFamily AddressFamily { get { return AddressFamily.Unix; } }
    public override SocketAddress Serialize() {
        byte[] bytes = Encoding.UTF8.GetBytes(path);
        SocketAddress sa = new SocketAddress(AddressFamily.Unix, 110);   // sun_family + sun_path[108]
        for (int i = 0; i < bytes.Length && i < 107; i++) sa[2 + i] = bytes[i];
        return sa;
    }
    public override EndPoint Create(SocketAddress socketAddress) { return this; }
}

public class WsmQmp : IDisposable {
    private readonly Socket socket;
    private readonly NetworkStream stream;
    // Tests on Mono swap in Mono.Unix.UnixEndPoint; Windows uses WsmUnixEndPoint.
    public static Func<string, EndPoint> EndPointFactory = delegate(string p) { return new WsmUnixEndPoint(p); };

    public WsmQmp(string socketPath, int timeoutMs) {
        socket = new Socket(AddressFamily.Unix, SocketType.Stream, ProtocolType.Unspecified);
        socket.ReceiveTimeout = timeoutMs;
        socket.SendTimeout = timeoutMs;
        socket.Connect(EndPointFactory(socketPath));
        stream = new NetworkStream(socket, true);
        ReadLine();                                              // greeting
        Command("{\"execute\":\"qmp_capabilities\"}");
    }

    private string ReadLine() {
        MemoryStream line = new MemoryStream();
        while (true) {
            int b = stream.ReadByte();
            if (b < 0) throw new IOException("QMP closed the connection");
            if (b == '\n') break;
            line.WriteByte((byte)b);
        }
        return Encoding.UTF8.GetString(line.ToArray());
    }

    // Sends one command and returns its answer, skipping asynchronous events.
    public string Command(string json) {
        byte[] bytes = Encoding.UTF8.GetBytes(json + "\n");
        stream.Write(bytes, 0, bytes.Length);
        for (int i = 0; i < 50; i++) {
            string line = ReadLine();
            if (line.Contains("\"error\"")) throw new IOException("QMP: " + line);
            if (line.Contains("\"return\"")) return line;
        }
        throw new IOException("QMP: no answer");
    }

    public void Key(string qcode) {
        Command("{\"execute\":\"input-send-event\",\"arguments\":{\"events\":[{\"type\":\"key\",\"data\":{\"down\":true,\"key\":{\"type\":\"qcode\",\"data\":\"" + qcode + "\"}}}]}}");
        Thread.Sleep(60);
        Command("{\"execute\":\"input-send-event\",\"arguments\":{\"events\":[{\"type\":\"key\",\"data\":{\"down\":false,\"key\":{\"type\":\"qcode\",\"data\":\"" + qcode + "\"}}}]}}");
    }

    public void Click(double fx, double fy) {
        int x = (int)(fx * 32767), y = (int)(fy * 32767);
        int pre = x >= 64 ? x - 64 : x + 64;
        Command("{\"execute\":\"input-send-event\",\"arguments\":{\"events\":[{\"type\":\"abs\",\"data\":{\"axis\":\"x\",\"value\":" + pre + "}},{\"type\":\"abs\",\"data\":{\"axis\":\"y\",\"value\":" + y + "}}]}}");
        Thread.Sleep(30);
        Command("{\"execute\":\"input-send-event\",\"arguments\":{\"events\":[{\"type\":\"abs\",\"data\":{\"axis\":\"x\",\"value\":" + x + "}},{\"type\":\"abs\",\"data\":{\"axis\":\"y\",\"value\":" + y + "}}]}}");
        Thread.Sleep(80);
        Command("{\"execute\":\"input-send-event\",\"arguments\":{\"events\":[{\"type\":\"btn\",\"data\":{\"down\":true,\"button\":\"left\"}}]}}");
        Thread.Sleep(80);
        Command("{\"execute\":\"input-send-event\",\"arguments\":{\"events\":[{\"type\":\"btn\",\"data\":{\"down\":false,\"button\":\"left\"}}]}}");
    }

    public void Screendump(string ppmPath) {
        string file = ppmPath.Replace('\\', '/');
        try {
            Command("{\"execute\":\"screendump\",\"arguments\":{\"filename\":\"" + file + "\",\"device\":\"gfx\",\"head\":0,\"format\":\"ppm\"}}");
        } catch (IOException) {
            Command("{\"execute\":\"screendump\",\"arguments\":{\"filename\":\"" + file + "\"}}");
        }
    }

    public void Dispose() { stream.Dispose(); }
}

public class WsmPicker {
    public bool Visible;
    public double ContinueX, ContinueY;   // fractions of the screen

    public static byte[] ReadPpm(string path, out int w, out int h) {
        byte[] all = File.ReadAllBytes(path);
        int pos = 0;
        string[] tokens = new string[4];
        for (int t = 0; t < 4; t++) {
            while (pos < all.Length && char.IsWhiteSpace((char)all[pos])) pos++;
            int start = pos;
            while (pos < all.Length && !char.IsWhiteSpace((char)all[pos])) pos++;
            tokens[t] = Encoding.ASCII.GetString(all, start, pos - start);
        }
        pos++;   // the single whitespace after maxval
        if (tokens[0] != "P6") throw new IOException("not a P6 PPM");
        w = int.Parse(tokens[1]); h = int.Parse(tokens[2]);
        byte[] rgb = new byte[w * h * 3];
        if (all.Length - pos < rgb.Length) throw new IOException("short PPM");
        Buffer.BlockCopy(all, pos, rgb, 0, rgb.Length);
        return rgb;
    }

    // Same rule as wsm::runtime::find_language_picker in src/wsm-runtime/include/wsm/language_picker.hpp.
    public static WsmPicker Find(byte[] rgb, int w, int h) {
        WsmPicker result = new WsmPicker();
        int step = w >= 1280 ? 2 : 1;
        long n = 0, dark = 0, globe = 0, sel = 0;
        double globeY = 0, selY = 0;
        int selMinX = w, selMaxX = -1;
        for (int y = 0; y < h; y += step)
            for (int x = 0; x < w; x += step, n++) {
                int i = (y * w + x) * 3;
                int r = rgb[i], g = rgb[i + 1], b = rgb[i + 2];
                if (r < 48 && g < 48 && b < 48) { dark++; continue; }
                if (r <= 20 && Math.Abs(g - 122) <= 16 && b >= 235) { globe++; globeY += y; continue; }
                if (r <= 20 && Math.Abs(g - 89) <= 14 && Math.Abs(b - 209) <= 16) {
                    sel++; selY += y;
                    if (x < selMinX) selMinX = x;
                    if (x > selMaxX) selMaxX = x;
                }
            }
        if (n == 0) return result;
        if (!(globe * 1000 > n && sel * 1000 > n * 2 && dark * 100 > n * 75)) return result;
        globeY /= globe; selY /= sel;
        if (globeY >= selY) return result;
        int listW = selMaxX - selMinX;
        if (listW <= 0 || listW > w * 3 / 4) return result;
        double cx = (selMinX + selMaxX) / 2.0 + 1.537 * listW;
        double cy = selY + 1.34 * listW;
        result.Visible = true;
        result.ContinueX = cx < w ? cx / w : 0.78;
        result.ContinueY = cy < h ? cy / h : 0.84;
        return result;
    }
}

'@
Add-Type -TypeDefinition $csharp -Language CSharp

$vmDir = Join-Path $WsmRoot "runtime\reims-ctl\vms\$VmName"
$sock = Join-Path $vmDir 'qmp.sock'
if (-not (Test-Path $vmDir)) {
    Write-Host "No encuentro la maquina virtual de WSM en: $vmDir" -ForegroundColor Red
    Write-Host "Si instalaste WSM en otra carpeta, usa:  -WsmRoot 'C:\ruta\a\WSM'"
    exit 1
}
$dump = Join-Path $env:TEMP 'wsm-language-picker.ppm'

Write-Host "Vigilando la pantalla de macOS durante $Minutes minutos." -ForegroundColor Cyan
Write-Host "Ahora pulsa 'Reintentar' en WSM (si macOS ya esta arrancado, actuo enseguida)."
Write-Host "No cierres esta ventana. Ctrl+C para cancelar.`n"

$deadline = (Get-Date).AddMinutes($Minutes)
$seen = 0; $actions = 0; $lastState = ''
while ((Get-Date) -lt $deadline) {
    $state = ''
    try {
        $q = New-Object WsmQmp -ArgumentList $sock, 3000
        try {
            $q.Screendump($dump)
            Start-Sleep -Milliseconds 300
            $w = 0; $h = 0
            $rgb = [WsmPicker]::ReadPpm($dump, [ref]$w, [ref]$h)
            $p = [WsmPicker]::Find($rgb, $w, $h)
            if ($p.Visible) {
                $seen++
                $state = "Selector de idioma en pantalla ($w x $h)"
                if ($seen -ge 2) {
                    if ($actions % 2 -eq 0) {
                        Write-Host "$(Get-Date -Format HH:mm:ss)  Selector de idioma detectado: clic en la flecha de continuar" -ForegroundColor Yellow
                        $q.Click($p.ContinueX, $p.ContinueY)
                    } else {
                        Write-Host "$(Get-Date -Format HH:mm:ss)  Sigue ahi: pulso Enter" -ForegroundColor Yellow
                        $q.Key('ret')
                    }
                    $actions++; $seen = 0
                    if ($actions -ge 6) { Write-Host "El selector no desaparece tras 6 intentos. Me detengo." -ForegroundColor Red; break }
                }
            } else {
                $seen = 0
                $state = "macOS en pantalla, sin selector de idioma"
                if ($actions -gt 0) {
                    Write-Host "`n$(Get-Date -Format HH:mm:ss)  Listo: el selector de idioma ya no esta. WSM puede seguir con la instalacion." -ForegroundColor Green
                    Write-Host "Deja WSM trabajando; la instalacion completa puede tardar bastante."
                    break
                }
            }
        } finally { $q.Dispose() }
    } catch {
        $state = "Esperando a que arranque macOS..."
        if ($_.Exception.Message -match 'not supported|no compatible|10047') {
            Write-Host "Windows no permite sockets AF_UNIX aqui: $($_.Exception.Message)" -ForegroundColor Red
            break
        }
    }
    if ($state -ne $lastState) { Write-Host "$(Get-Date -Format HH:mm:ss)  $state"; $lastState = $state }
    Start-Sleep -Seconds $(if ($actions -gt 0) { 8 } else { 2 })
}
Remove-Item $dump -ErrorAction SilentlyContinue
if ((Get-Date) -ge $deadline) { Write-Host "Tiempo agotado sin ver el selector de idioma." }
