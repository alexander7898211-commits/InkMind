param([switch]$Tests,[switch]$Versioned,[switch]$DiscoveryTest)
$output=if ($Versioned) {'dist/0.5.4/InkMind-Windows'} else {'dist/InkMind-Windows'}
$ErrorActionPreference = 'Stop'
Set-Location (Split-Path -Parent $PSScriptRoot)
$deps = @(
    'pdfpig|pdfpig|0.1.16|D67171846EA8C28F50359137065FEC4514266D7A32B23EAE6C5F2EBED8FFCFC4'
    'sdk|microsoft.windows.sdk.contracts|10.0.19041.1|7DC674587605F02B0B22266071834DD6E23EFAEED0D615C2A7F1C2601C18698D'
    'microsoft.bcl.hashcode|microsoft.bcl.hashcode|6.0.0|F3B9B2BAB0BF8CC717D5FDF6D7AEE3EC54E36D9E85BD41347ACAE161319CBD6B'
    'system.memory|system.memory|4.6.0|3A10042B350CE9E11A1FDF4370668CCF6A452C6FEAFCDE0A556AAA881614385A'
    'system.buffers|system.buffers|4.6.0|736425805075E8895F066B3960BB1308543F41E2A84BAA61D5AF6675192AFC97'
    'system.runtime.compilerservices.unsafe|system.runtime.compilerservices.unsafe|6.1.0|372AAAA51707BA6CD2C69B2044382E0F9486C1D50D1C16E8D0E39DCCB4C8CC25'
    'system.numerics.vectors|system.numerics.vectors|4.6.0|7CA4B7B964361E647AF6F3610C7A8F2D834EB77AA98E25903976431EF444D475'
)
New-Item -ItemType Directory -Force -Path .check/qrpc, build/desktop, "$output/lib" | Out-Null
foreach ($d in $deps) {
    $dir,$name,$ver,$checksum = $d.Split('|')
    $zip = ".check/qrpc/$dir.zip"
    if (!(Test-Path -LiteralPath $zip)) {
        Invoke-WebRequest -Uri "https://api.nuget.org/v3-flatcontainer/$name/$ver/$name.$ver.nupkg" -OutFile $zip
    }
    if ((Get-FileHash -LiteralPath $zip).Hash -ne $checksum) { throw "Package digest mismatch: $name" }
    if (!(Test-Path -LiteralPath ".check/qrpc/$dir")) {
        Expand-Archive -LiteralPath $zip -DestinationPath ".check/qrpc/$dir"
    }
}
$net="$env:WINDIR/Microsoft.NET/Framework64/v4.0.30319"
$win="$env:WINDIR/System32/WinMetadata"
$refs=@("/r:$net/System.Runtime.dll","/r:$net/System.Runtime.InteropServices.WindowsRuntime.dll","/r:$net/System.Runtime.WindowsRuntime.dll","/r:$PWD\.check\qrpc\sdk\ref\netstandard2.0\Windows.WinMD", "/r:System.Xml.Linq.dll","/r:System.IO.Compression.dll","/r:System.IO.Compression.FileSystem.dll","/r:System.Security.dll","/r:System.Web.Extensions.dll","/r:System.Windows.Forms.dll","/r:System.Drawing.dll","/r:Microsoft.CSharp.dll")
$refs+=@(Get-ChildItem .check/qrpc/sdk/ref/netstandard2.0 -Filter *Foundation* | ForEach-Object { "/r:"+$_.FullName })
$libs=@(Get-ChildItem .check/qrpc/pdfpig/lib/net471/*.dll)
foreach ($entry in $deps[2..6]) {
    $dir=$entry.Split('|')[0]
    $libs+=@(Get-ChildItem ".check/qrpc/$dir/lib/net462/*.dll")
}
$refs+=@($libs | ForEach-Object { "/r:"+$_.FullName })
$refs+="/r:System.Numerics.dll"

$libs | ForEach-Object {Copy-Item -LiteralPath $_.FullName -Destination "$output/lib"}
$fontFiles = @('Regular.otf','Italic.otf','Bold.otf','BoldItalic.otf','OFL.txt') | ForEach-Object {
    "InkMind.swiftpm/Sources/Resources/OpenDyslexic-$_"
}
Copy-Item -LiteralPath $fontFiles -Destination "$output/lib"
# Use the existing InkMind application artwork as the Windows shell icon.
Add-Type -AssemblyName System.Drawing
$png=Join-Path $PWD 'Assets.xcassets/AppIcon.appiconset/InkMind.png'
$original=[System.Drawing.Bitmap]::new($png)
$icon=[System.Drawing.Bitmap]::new($original,64,64)
$ico=[System.Drawing.Icon]::FromHandle($icon.GetHicon())
$stream=[System.IO.File]::Create("$PWD\build\desktop\InkMind.ico")
try { $ico.Save($stream) } finally { $stream.Dispose();$ico.Dispose();$icon.Dispose();$original.Dispose() }
$iconArg="/resource:$png,InkMind.png"
& "$net/csc.exe" /nologo /utf8output /optimize+ /target:winexe /platform:x64 @refs $iconArg /win32icon:build\desktop\InkMind.ico "/out:$output\InkMind.exe" Desktop\*.cs
if ($LASTEXITCODE -ne 0) { throw "Compile failed" }
Copy-Item -LiteralPath Desktop/App.config -Destination "$output/InkMind.exe.config"
Copy-Item -LiteralPath Desktop/ThirdParty.txt, Desktop/Guide.txt -Destination $output
if ($Tests) {
    New-Item -ItemType Directory -Force -Path build/desktop/lib | Out-Null
    Copy-Item -LiteralPath $fontFiles -Destination build/desktop/lib
    $libs | ForEach-Object {Copy-Item -LiteralPath $_.FullName -Destination build/desktop}
    foreach ($case in @('Home','Books','WindowsUI')) {
        $main=if ($case -eq 'Home') {'HomeTest'} elseif ($case -eq 'Books') {'BookTests'} else {'WindowsUI'}
        & "$net/csc.exe" /nologo /utf8output /platform:x64 @refs $iconArg "/main:$main" "/out:build\desktop\$main.exe" Desktop\*.cs "Tests\$case.cs"
        if ($LASTEXITCODE -ne 0) { throw "Compile failed: $case" }
        & ".\build\desktop\$main.exe"
        if ($LASTEXITCODE -ne 0) { throw "Test failed: $case" }
    }
}
if ($DiscoveryTest) {
    & "$net/csc.exe" /nologo /utf8output /platform:x64 @refs /out:build\desktop\DiscoveryTest.exe Desktop\Core.cs Desktop\Link.cs Desktop\Bonjour.cs Tests\Discovery.cs
    if ($LASTEXITCODE -ne 0) { throw "Compile failed: Discovery" }
    & ".\build\desktop\DiscoveryTest.exe"
    if ($LASTEXITCODE -ne 0) { throw "Test failed: Discovery" }
}
Compress-Archive -Path $output -DestinationPath "$output.zip" -Force
Get-FileHash "$output/InkMind.exe","$output.zip"
