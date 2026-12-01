param(
    [Parameter(Mandatory)] [ValidateRange(1, 2100000000)] [int] $BuildNumber
)

$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $true
Set-Location (Join-Path $PSScriptRoot '..')
$mobile = (Get-Location).Path
$unity = (Resolve-Path '../rumbo-ar-unity').Path
$output = Join-Path $mobile 'build/rumbo-distribution'
New-Item -ItemType Directory -Path $output -Force | Out-Null

$editorVersion = (Select-String '^m_EditorVersion: (\S+)$' "$unity/ProjectSettings/ProjectVersion.txt").Matches[0].Groups[1].Value
$editor = Join-Path $env:ProgramFiles "Unity/Hub/Editor/$editorVersion/Editor/Unity.exe"
if (!(Test-Path "$editor" -PathType Leaf)) { throw "Install Unity $editorVersion on the runner." }
$gradleExport = Join-Path $unity 'Builds/Android/unityLibrary/build.gradle'
if (Test-Path $gradleExport) { throw 'A clean Unity checkout is required to verify a fresh export.' }

$unityLog = Join-Path $output 'unity-export.log'
$unityArguments = "-batchmode -nographics -quit -buildTarget Android -projectPath `"$unity`" -executeMethod Rumbo.Editor.RumboArSceneBuilder.ExportAndroid -logFile `"$unityLog`""
$export = Start-Process -FilePath $editor -ArgumentList $unityArguments -WindowStyle Hidden -Wait -PassThru
if ($export.ExitCode -ne 0 -or !(Test-Path $gradleExport -PathType Leaf)) {
    throw "Unity export failed. Review $unityLog."
}

# Use the same runner account and Android debug keystore for every test release.
if (!(Test-Path (Join-Path $env:USERPROFILE '.android/debug.keystore') -PathType Leaf)) {
    throw 'Provision a persistent Android debug keystore for the runner before releasing APKs.'
}
$env:ORG_GRADLE_PROJECT_rumboLocalInstall = 'false'
flutter pub get
flutter analyze --no-pub
flutter test --no-pub
flutter build apk --debug --no-pub --target-platform android-arm64 "--build-number=$BuildNumber" --dart-define=RUMBO_API_BASE_URL=https://rumbo-api-demo.onrender.com

$apk = Join-Path $mobile 'build/app/outputs/flutter-apk/app-debug.apk'
$sdk = $env:ANDROID_HOME
if (!$sdk) { $sdk = Join-Path $env:LOCALAPPDATA 'Android/Sdk' }
$buildTools = Get-ChildItem "$sdk/build-tools" -Directory |
    Where-Object { (Test-Path "$($_.FullName)/aapt.exe") -and $_.Name -match '^\d+\.\d+\.\d+$' } |
    Sort-Object { [version]$_.Name } -Descending | Select-Object -First 1
if (!$buildTools) { throw 'Android SDK Build Tools with aapt.exe are required.' }
$aapt = Join-Path $buildTools.FullName 'aapt.exe'
& (Join-Path $buildTools.FullName 'apksigner.bat') verify $apk
$files = & $aapt list $apk
foreach ($library in 'libunity.so', 'libil2cpp.so') {
    if ($files -notcontains "lib/arm64-v8a/$library") { throw "APK is missing $library." }
}
$badging = & $aapt dump badging $apk
$launchers = @($badging | Select-String '^launchable-activity:')
if (!($badging -match "^package: name='com\.uitopic\.rumbo' ") -or
    $launchers.Count -ne 1 -or $launchers[0] -notmatch 'com\.uitopic\.rumbo\.MainActivity') {
    throw 'Unexpected package ID or Android launcher.'
}

$mobileRevision = git -C $mobile rev-parse HEAD
$unityRevision = git -C $unity rev-parse HEAD
@("Mobile $mobileRevision", "Unity $unityRevision", "Android build $BuildNumber") |
    Set-Content (Join-Path $output 'release-notes.txt')
