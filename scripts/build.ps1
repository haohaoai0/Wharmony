param(
  [ValidateSet('debug', 'release')][string]$BuildMode = 'debug',
  [switch]$SkipNative,
  [ValidateSet('default', 'ohosTest')][string]$Target = 'default',
  [string]$NativeSdk = 'D:\DevEco Studio\sdk\default\openharmony\native'
)

$ErrorActionPreference = 'Stop'
$projectRoot = [System.IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$localProfile = Join-Path $projectRoot 'build-profile.json5'
if (-not (Test-Path -LiteralPath $localProfile)) {
  Copy-Item -LiteralPath (Join-Path $projectRoot 'build-profile.template.json5') -Destination $localProfile
  Write-Output 'Created an unsigned local build profile. Configure local signing before device installation.'
}
if (-not $SkipNative) {
  & (Join-Path $PSScriptRoot 'build-native.ps1') -BuildMode $BuildMode -NativeSdk $NativeSdk
}
$nativeLibrary = Join-Path $projectRoot 'engine\wa-native\package\libs\arm64-v8a\libwa_native.so'
$nativeDeclaration = Join-Path $projectRoot 'engine\wa-native\package\src\main\cpp\types\libwa_native\index.d.ts'
if (-not (Test-Path -LiteralPath $nativeLibrary) -or -not (Test-Path -LiteralPath $nativeDeclaration)) {
  throw 'Rust artifacts are missing. Run without -SkipNative first.'
}
$previewerBin = [System.IO.Path]::GetFullPath((Join-Path $NativeSdk '..\previewer\common\bin'))
$sdkHome = [System.IO.Path]::GetFullPath((Join-Path $NativeSdk '..\..'))
$resourceLibraryRoot = Join-Path $sdkHome 'hms\toolchains\lib'
$resourceToolRoot = Join-Path $sdkHome 'hms\toolchains'
if (-not (Test-Path -LiteralPath $previewerBin)) {
  throw "DevEco previewer dependency directory not found: $previewerBin"
}
$previousBuildPath = $env:PATH
$env:PATH = "$resourceLibraryRoot;$resourceToolRoot;$previewerBin;$previousBuildPath"
Push-Location $projectRoot
try {
  $cliShim = (Get-Command devecocli -ErrorAction Stop).Source
  $cliEntry = Join-Path (Split-Path $cliShim -Parent) 'node_modules\@deveco\deveco-cli\dist\cli.js'
  if ($Target -eq 'ohosTest') {
    & node (Join-Path $PSScriptRoot 'deveco-build.mjs') $cliEntry build --modules entry@ohosTest --build-mode $BuildMode
  } else {
    & node (Join-Path $PSScriptRoot 'deveco-build.mjs') $cliEntry build --build-mode $BuildMode
  }
  if ($LASTEXITCODE -ne 0) { throw "HarmonyOS build failed: $LASTEXITCODE" }
} finally {
  Pop-Location
  $env:PATH = $previousBuildPath
}
