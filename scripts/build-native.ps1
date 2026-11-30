param(
  [ValidateSet('debug', 'release')][string]$BuildMode = 'debug',
  [ValidateSet('arm64', 'x64')][string]$Architecture = 'arm64',
  [string]$NativeSdk = 'D:\DevEco Studio\sdk\default\openharmony\native'
)

$ErrorActionPreference = 'Stop'
$projectRoot = [System.IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$nativeRoot = Join-Path $projectRoot 'engine\wa-native'
$distributionRoot = Join-Path $nativeRoot 'dist'
$packageRoot = Join-Path $nativeRoot 'package'
$sdkRoot = Join-Path $projectRoot '.ohos-sdk'
$sdkAlias = Join-Path $sdkRoot 'native'
$abiDirectory = if ($Architecture -eq 'x64') { 'x86_64' } else { 'arm64-v8a' }
function Get-NativeSourceDigest {
  $nativeSourceFiles = @(
    Get-ChildItem -LiteralPath (Join-Path $projectRoot 'engine\wa-engine\src'), (Join-Path $projectRoot 'engine\wa-native\src') -Recurse -File | Where-Object { $_.Extension -in @('.rs', '.cpp', '.h') }
    Get-Item -LiteralPath (Join-Path $projectRoot 'engine\Cargo.toml'), (Join-Path $projectRoot 'engine\Cargo.lock'), (Join-Path $projectRoot 'engine\wa-engine\Cargo.toml'), (Join-Path $projectRoot 'engine\wa-native\Cargo.toml'), (Join-Path $projectRoot 'engine\wa-native\build.rs')
    Get-ChildItem -LiteralPath (Join-Path $projectRoot 'engine\.cargo') -File
  ) | Sort-Object FullName
  [string[]]$nativeSourceRows = @($nativeSourceFiles | ForEach-Object { $_.FullName.Substring($projectRoot.Length + 1).Replace('\', '/').ToLowerInvariant() + ':' + (Get-FileHash -LiteralPath $_.FullName -Algorithm SHA256).Hash.ToLowerInvariant() })
  [Array]::Sort($nativeSourceRows, [StringComparer]::Ordinal)
  $nativeSourceHasher = [Security.Cryptography.SHA256]::Create()
  try { return [Convert]::ToHexString($nativeSourceHasher.ComputeHash([Text.Encoding]::UTF8.GetBytes(($nativeSourceRows -join "`n")))).ToLowerInvariant() }
  finally { $nativeSourceHasher.Dispose() }
}
$nativeSourceDigest = Get-NativeSourceDigest

if (-not (Test-Path -LiteralPath (Join-Path $NativeSdk 'llvm\bin\clang.exe'))) {
  throw "Native SDK clang not found: $NativeSdk"
}
if (-not (Test-Path -LiteralPath $sdkAlias)) {
  New-Item -ItemType Directory -Path $sdkRoot -Force | Out-Null
  New-Item -ItemType Junction -Path $sdkAlias -Target $NativeSdk | Out-Null
}
if (-not (Test-Path -LiteralPath (Join-Path $sdkAlias 'llvm\bin\clang.exe'))) {
  throw "Native SDK alias is invalid: $sdkAlias"
}
if (-not (Test-Path -LiteralPath (Join-Path $projectRoot 'engine\Cargo.lock'))) {
  throw 'Cargo.lock missing. Run cargo generate-lockfile from engine/ first.'
}

$previousNdkHome = $env:OHOS_NDK_HOME
$previousNativePath = $env:PATH
$codecCmakeKey = if ($Architecture -eq 'x64') { 'CMAKE_TOOLCHAIN_FILE_x86_64_unknown_linux_ohos' } else { 'CMAKE_TOOLCHAIN_FILE_aarch64_unknown_linux_ohos' }
$previousCodecCmake = [Environment]::GetEnvironmentVariable($codecCmakeKey, 'Process')
try {
  $env:OHOS_NDK_HOME = $sdkRoot
  $env:PATH = (Join-Path $sdkAlias 'build-tools\cmake\bin') + ';' + $previousNativePath
  [Environment]::SetEnvironmentVariable($codecCmakeKey, (Join-Path $projectRoot "engine\.cargo\ohos-$Architecture.cmake"), 'Process')
  Push-Location $nativeRoot
  try {
    $compiledRustVersion = (& rustc --version).Trim()
    if ($BuildMode -eq 'release') {
      & ohrs build --arch $Architecture --release --dist $distributionRoot -- --locked
    } else {
      & ohrs build --arch $Architecture --dist $distributionRoot -- --locked
    }
    if ($LASTEXITCODE -ne 0) { throw "Rust native build failed: $LASTEXITCODE" }
  } finally {
    Pop-Location
  }

  $library = Join-Path $distributionRoot "$abiDirectory\libwa_native.so"
  if ((Get-NativeSourceDigest) -ne $nativeSourceDigest) { throw 'Native sources changed during compilation. Rebuild before staging the artifact.' }
  $declaration = Join-Path $distributionRoot 'index.d.ts'
  if (-not (Test-Path -LiteralPath $library)) { throw "Native library missing: $library" }
  if (-not (Test-Path -LiteralPath $declaration)) { throw "Type declaration missing: $declaration" }

  $declarationText = Get-Content -LiteralPath $declaration -Raw
  foreach ($accountExport in @('listAccounts', 'addAccount', 'switchAccount', 'logoutAccount')) {
    if ($declarationText -notmatch "function $accountExport\(") {
      throw "Native account declaration is stale or incomplete: $accountExport is missing"
    }
  }
  foreach ($nativeExport in @('initialize', 'getSnapshot', 'connect', 'beginPairing', 'cancelPairing', 'shutdown', 'chatRevision', 'listChats', 'listMessages', 'openChat', 'sendText', 'retryMessage', 'saveDraft', 'markChatRead', 'getOwnProfile', 'setProfileName', 'syncProfileName', 'setProfileAbout', 'getPrivacySettings', 'setPrivacySetting', 'getBlockedContacts', 'setContactBlocked', 'getLinkedDevices', 'getChatLists', 'getChatListMembers', 'saveChatList', 'deleteChatList', 'getChatStatistics', 'exportConversation', 'getNotificationEvents', 'acknowledgeNotifications', 'getOwnPhoto', 'getChatPhoto', 'removeProfilePhoto', 'setProfilePhoto', 'getStatusAudience', 'setStatusAudience')) {
    if ($declarationText -notmatch "function $nativeExport\(") {
      throw "Native declaration is stale or incomplete: $nativeExport is missing"
    }
  }
  foreach ($facade in @('Index.ets', 'Index.d.ets')) {
    $facadeText = Get-Content -LiteralPath (Join-Path $packageRoot $facade) -Raw
    $generatedNames = [regex]::Matches($declarationText, 'export (?:declare )?function ([A-Za-z0-9]+)\(')
    foreach ($generatedName in $generatedNames) {
      if ($facadeText -notmatch ('\b' + $generatedName.Groups[1].Value + '\b')) {
        throw "Native facade $facade is missing $($generatedName.Groups[1].Value)"
      }
    }
  }
  foreach ($snapshotField in @('initialized', 'linked', 'connected', 'phase', 'qrCode', 'pairingCode', 'errorCode', 'generation')) {
    if ($declarationText -notmatch "\b$snapshotField\s*:") {
      throw "Native snapshot declaration is incomplete: $snapshotField is missing"
    }
  }

  $libraryDestination = Join-Path $packageRoot "libs\$abiDirectory"
  $declarationDestination = Join-Path $packageRoot 'src\main\cpp\types\libwa_native'
  New-Item -ItemType Directory -Path $libraryDestination, $declarationDestination -Force | Out-Null
  Copy-Item -LiteralPath $library -Destination (Join-Path $libraryDestination 'libwa_native.so') -Force
  # The AVCodec host uses C++ standard-library objects. Applications must carry
  # the matching SDK runtime; it is not provided by the app linker namespace.
  $cppRuntimeTarget = if ($Architecture -eq 'x64') { 'x86_64-linux-ohos' } else { 'aarch64-linux-ohos' }
  $cppRuntime = Join-Path $sdkAlias "llvm\lib\$cppRuntimeTarget\libc++_shared.so"
  if (-not (Test-Path -LiteralPath $cppRuntime)) { throw "C++ runtime missing: $cppRuntime" }
  Copy-Item -LiteralPath $cppRuntime -Destination (Join-Path $libraryDestination 'libc++_shared.so') -Force
  Copy-Item -LiteralPath $declaration -Destination (Join-Path $declarationDestination 'index.d.ts') -Force
  $manifest = [ordered]@{
    schemaVersion = 1
    bridgeAbiVersion = 7
    version = '0.1.0'
    buildMode = $BuildMode
    architecture = $abiDirectory
    protocolRevision = 'edaa64b68d0de24bdb6848b98a824a32e276c55c'
    rustToolchain = $compiledRustVersion
    librarySha256 = (Get-FileHash -LiteralPath $library -Algorithm SHA256).Hash.ToLowerInvariant()
    declarationSha256 = (Get-FileHash -LiteralPath $declaration -Algorithm SHA256).Hash.ToLowerInvariant()
    sourceSha256 = $nativeSourceDigest
    cppRuntimeSha256 = (Get-FileHash -LiteralPath $cppRuntime -Algorithm SHA256).Hash.ToLowerInvariant()
  }
  $manifest | ConvertTo-Json | Set-Content -LiteralPath (Join-Path $distributionRoot 'build-manifest.json') -Encoding utf8
  $manifest | ConvertTo-Json | Set-Content -LiteralPath (Join-Path $distributionRoot "build-manifest-$abiDirectory.json") -Encoding utf8
  Write-Output "Wharmony Rust native library staged at $libraryDestination"
} finally {
  $env:OHOS_NDK_HOME = $previousNdkHome
  $env:PATH = $previousNativePath
  [Environment]::SetEnvironmentVariable($codecCmakeKey, $previousCodecCmake, 'Process')
}
