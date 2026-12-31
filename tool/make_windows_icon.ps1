# Builds windows/runner/resources/app_icon.ico from design/icon.svg.
#
# The SVG follows the macOS grid: an 824 tile with 100 of empty margin around
# it. Windows draws an icon edge to edge (taskbar, Start, Explorer), so that
# margin would make the tile look small there. This script crops the drawing
# to the tile and renders every size straight from the vector with headless
# Chrome.
#
#   powershell -ExecutionPolicy Bypass -File tool\make_windows_icon.ps1
param(
  [string]$Chrome = "$env:ProgramFiles\Google\Chrome\Application\chrome.exe"
)
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Drawing

$root = Split-Path $PSScriptRoot -Parent
$svg = Get-Content (Join-Path $root 'design\icon.svg') -Raw -Encoding UTF8
# The tile alone; its soft shadow (1.2 units lower) is left out.
$svg = $svg -replace 'width="1024" height="1024" viewBox="0 0 1024 1024"', 'viewBox="100 100 824 824"'
$svg = $svg -replace '<rect y="1.2" width="100" height="100" rx="22.5" fill="#000" opacity=".22"/>', ''

$work = Join-Path ([IO.Path]::GetTempPath()) ("coverix-icon-" + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory $work | Out-Null
try {
  $sizes = 16, 20, 24, 32, 40, 48, 64, 128, 256
  $pngs = @()
  foreach ($size in $sizes) {
    $html = Join-Path $work "$size.html"
    $shot = Join-Path $work "$size-shot.png"
    $page = "<!doctype html><html><body style='margin:0;background:transparent'>" +
      "<div style='width:${size}px;height:${size}px'>" +
      ($svg -replace '<svg ', "<svg width='$size' height='$size' ") + "</div></body></html>"
    [IO.File]::WriteAllText($html, $page, (New-Object Text.UTF8Encoding $false))
    $chromeArgs = @('--headless=new', '--disable-gpu', '--hide-scrollbars', '--force-device-scale-factor=1',
      '--default-background-color=00000000', '--window-size=600,600',
      "--user-data-dir=$work\profile", "--screenshot=$shot", "file:///$($html -replace '\\', '/')")
    Start-Process -FilePath $Chrome -ArgumentList $chromeArgs -Wait -WindowStyle Hidden
    if (-not (Test-Path $shot)) { throw "Chrome made no picture for size $size" }
    $full = [Drawing.Bitmap]::FromFile($shot)
    $cut = $full.Clone((New-Object Drawing.Rectangle 0, 0, $size, $size), [Drawing.Imaging.PixelFormat]::Format32bppArgb)
    $full.Dispose()
    $stream = New-Object IO.MemoryStream
    $cut.Save($stream, [Drawing.Imaging.ImageFormat]::Png)
    $cut.Dispose()
    $pngs += , $stream.ToArray()
  }

  # ICO: a 6-byte header, one 16-byte entry per picture, then the PNG data.
  $out = New-Object IO.MemoryStream
  $w = New-Object IO.BinaryWriter $out
  $w.Write([uint16]0); $w.Write([uint16]1); $w.Write([uint16]$sizes.Count)
  $offset = 6 + 16 * $sizes.Count
  for ($i = 0; $i -lt $sizes.Count; $i++) {
    $edge = if ($sizes[$i] -ge 256) { 0 } else { $sizes[$i] }
    $w.Write([byte]$edge); $w.Write([byte]$edge); $w.Write([byte]0); $w.Write([byte]0)
    $w.Write([uint16]1); $w.Write([uint16]32)
    $w.Write([uint32]$pngs[$i].Length); $w.Write([uint32]$offset)
    $offset += $pngs[$i].Length
  }
  foreach ($png in $pngs) { $w.Write($png) }
  $w.Flush()
  $target = Join-Path $root 'windows\runner\resources\app_icon.ico'
  [IO.File]::WriteAllBytes($target, $out.ToArray())
  "wrote $target ($($out.Length) bytes, sizes: $($sizes -join ', '))"
} finally {
  Remove-Item -Recurse -Force $work -ErrorAction SilentlyContinue
}
