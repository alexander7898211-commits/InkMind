# Compile the two-colour vector app mark using Windows' native path renderer.
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName PresentationCore, WindowsBase
[xml]$source = Get-Content -LiteralPath (Join-Path $PSScriptRoot 'InkMind.svg') -Raw
$visual = [System.Windows.Media.DrawingVisual]::new()
$graphics = $visual.RenderOpen()
function New-InkMindDiagonal($gradient) {
    $brush = [System.Windows.Media.LinearGradientBrush]::new()
    $brush.MappingMode = 'Absolute'
    $brush.StartPoint = [System.Windows.Point]::new(1024,0)
    $brush.EndPoint = [System.Windows.Point]::new(0,1024)
    foreach($part in $gradient.stop) {
        $brush.GradientStops.Add([System.Windows.Media.GradientStop]::new([System.Windows.Media.ColorConverter]::ConvertFromString($part.'stop-color'),0.5))
    }
    return $brush
}
$bg = New-InkMindDiagonal $source.svg.defs.linearGradient[0]
$fg = New-InkMindDiagonal $source.svg.defs.linearGradient[1]
$graphics.DrawRectangle($bg,$null,[System.Windows.Rect]::new(0,0,1024,1024))
foreach ($curve in $source.svg.g.path) {
    $graphics.DrawGeometry($fg,$null,[System.Windows.Media.Geometry]::Parse($curve.d))
}
$graphics.Close()
$bitmap = [System.Windows.Media.Imaging.RenderTargetBitmap]::new(1024,1024,96,96,[System.Windows.Media.PixelFormats]::Pbgra32)
$bitmap.Render($visual)
$rgb = [System.Windows.Media.Imaging.FormatConvertedBitmap]::new($bitmap,[System.Windows.Media.PixelFormats]::Rgb24,$null,0)
$png = [System.Windows.Media.Imaging.PngBitmapEncoder]::new()
$png.Frames.Add([System.Windows.Media.Imaging.BitmapFrame]::Create($rgb))
$target = Join-Path $PSScriptRoot '..\Assets.xcassets\AppIcon.appiconset\InkMind.png'
$file = [System.IO.File]::Create($target)
try { $png.Save($file) } finally { $file.Dispose() }
