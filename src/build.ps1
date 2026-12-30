# Builds "Simple Player.exe" with the C# compiler that ships inside Windows.
# The Dolby decoder part needs the .NET 10 runtime (already on this PC) and the two Cavern files in lib.
param([string]$Name = 'Simple Player.exe')
$ErrorActionPreference = 'Stop'
$src = $PSScriptRoot
$out = Join-Path (Split-Path $src) $Name
$fw = "$env:WINDIR\Microsoft.NET\Framework64\v4.0.30319"
$meta = "$env:WINDIR\System32\WinMetadata"

# Icon: a play triangle on a dark tile.
$ico = Join-Path $src 'app.ico'
if (-not (Test-Path $ico)) {
    Add-Type -AssemblyName System.Drawing
    $bmp = New-Object Drawing.Bitmap 256, 256
    $g = [Drawing.Graphics]::FromImage($bmp)
    $g.SmoothingMode = 'AntiAlias'
    $tile = New-Object Drawing.Drawing2D.GraphicsPath
    foreach ($a in @(8, 8, 180), @(184, 8, 270), @(184, 184, 0), @(8, 184, 90)) { $tile.AddArc($a[0], $a[1], 64, 64, $a[2], 90) }
    $tile.CloseFigure()
    $g.FillPath((New-Object Drawing.SolidBrush ([Drawing.ColorTranslator]::FromHtml('#23272E'))), $tile)
    $points = [Drawing.PointF[]]@((New-Object Drawing.PointF 96, 70), (New-Object Drawing.PointF 96, 186), (New-Object Drawing.PointF 192, 128))
    $g.FillPolygon((New-Object Drawing.SolidBrush ([Drawing.ColorTranslator]::FromHtml('#EDB24C'))), $points)
    $g.Dispose()
    $png = New-Object IO.MemoryStream
    $bmp.Save($png, [Drawing.Imaging.ImageFormat]::Png)
    $w = New-Object IO.BinaryWriter ([IO.File]::Create($ico))
    $w.Write([uint16]0); $w.Write([uint16]1); $w.Write([uint16]1)
    $w.Write([byte[]](0, 0, 0, 0)); $w.Write([uint16]1); $w.Write([uint16]32)
    $w.Write([uint32]$png.Length); $w.Write([uint32]22); $w.Write($png.ToArray()); $w.Close()
}

# The Dolby decoder: a small .NET 10 program that ends up inside the .exe.
$net = Get-ChildItem "$env:ProgramFiles\dotnet\shared\Microsoft.NETCore.App" -Directory -Filter '10.*' | Sort-Object { [version]($_.Name -replace '-.*') } | Select-Object -Last 1
if (-not $net) { throw 'The .NET 10 runtime is needed to build the Dolby decoder.' }
$lib = Join-Path (Split-Path $src) 'lib'
$obj = Join-Path ([IO.Path]::GetTempPath()) 'SimplePlayerBuild'
New-Item -ItemType Directory -Force $obj | Out-Null
$decRefs = 'System.Private.CoreLib', 'System.Runtime', 'netstandard', 'System.Console', 'System.Collections', 'System.Numerics.Vectors' | ForEach-Object { "/r:$($net.FullName)\$_.dll" }
& "$fw\csc.exe" /nologo /noconfig /nostdlib /codepage:65001 /optimize+ "/out:$obj\decoder.dll" $decRefs "/r:$lib\Cavern.dll" "/r:$lib\Cavern.Format.dll" "$src\Decoder.cs" "$src\Ears.cs" "$src\DolbyFrames.cs"
if ($LASTEXITCODE -ne 0) { throw 'Decoder build failed' }

$refs = @('System.dll', 'System.Core.dll', 'System.Xaml.dll', 'System.Windows.Forms.dll', 'Microsoft.VisualBasic.dll', 'System.Runtime.dll',
    'System.Threading.Tasks.dll', 'System.Xml.dll', 'System.Runtime.InteropServices.WindowsRuntime.dll',
    'WPF\WindowsBase.dll', 'WPF\PresentationCore.dll', 'WPF\PresentationFramework.dll', 'WPF\UIAutomationTypes.dll') | ForEach-Object { "/r:$fw\$_" }
$refs += 'Windows.Foundation', 'Windows.Media', 'Windows.Storage' | ForEach-Object { "/r:$meta\$_.winmd" }

& "$fw\csc.exe" /nologo /noconfig /codepage:65001 /target:winexe /platform:x64 /optimize+ "/out:$out" "/win32icon:$ico" "/win32manifest:$src\app.manifest" `
    "/res:$src\Window.xaml,Window.xaml" "/res:$obj\decoder.dll,decoder.dll" "/res:$src\decoder.runtimeconfig.json,decoder.runtimeconfig.json" `
    "/res:$lib\Cavern.dll,Cavern.dll" "/res:$lib\Cavern.Format.dll,Cavern.Format.dll" $refs "$src\Core.cs" "$src\DolbyFrames.cs" "$src\DolbySource.cs" "$src\RoomView.cs" "$src\HeadModel.cs" "$src\App.cs"
if ($LASTEXITCODE -ne 0) { throw 'Build failed' }
"Built $out"
