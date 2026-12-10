[CmdletBinding()]
param(
  [string]$Flutter = 'flutter',
  [ValidateSet('All','Prepare','Build','Test','Package')][string]$Phase = 'All',
  [ValidateSet('all','platform')][string]$TestGroup = 'all',
  [string]$AffectedPlan = '',
  [switch]$StaticChecked
)
. (Join-Path $PSScriptRoot '../paths.ps1')
. (Join-Path $PSScriptRoot 'prepare.ps1')
. (Join-Path $PSScriptRoot 'timing.ps1')
$ErrorActionPreference = 'Stop'
$Flutter = Resolve-ShenViewFlutterTool $Flutter
$CiTimingPath = Join-Path $ArtifactRoot 'ci/windows-timings.jsonl'
New-Item -ItemType Directory -Path (Split-Path $CiTimingPath) -Force | Out-Null
if ($Phase -in @('All','Prepare')) { [IO.File]::WriteAllText($CiTimingPath, '') }
Push-Location $ViewerRoot
try {
  if ($Phase -in @('All','Prepare')) {
    Measure-CiStage 'Dependencies and generated files' { Invoke-CiPreparation $Flutter }
  }
  if ($Phase -in @('All','Build')) {
    Measure-CiStage 'Windows Release build' { Run $Flutter @('build','windows','--release','--no-pub') }
    Measure-CiStage 'Native codecs and layout' {
      & (Join-Path $PSScriptRoot '../build/build_hdr_codecs.ps1')
      & (Join-Path $PSScriptRoot '../build/package_windows_codecs.ps1')
    }
  }
  if ($Phase -in @('All','Test')) {
    $affected = if ($AffectedPlan) {
      if (-not (Test-Path -LiteralPath $AffectedPlan)) { throw "Affected plan not found: $AffectedPlan" }
      Get-Content -LiteralPath $AffectedPlan -Raw | ConvertFrom-Json
    } else {
      $null
    }
    # Bundled codecs keep selected native tests from silently skipping.
    $env:SHENVIEW_MAGICK = Join-Path $ViewerRoot 'build/windows/x64/runner/Release/codecs/imagemagick/magick.exe'
    if (-not (Test-Path -LiteralPath $env:SHENVIEW_MAGICK)) { throw 'Bundled ImageMagick is missing' }
    $flutterTests = if ($affected) { @($affected.flutter_tests) } else { @() }
    if (-not $affected -or $flutterTests.Count -gt 0) {
      Measure-CiStage 'Flutter checks' {
        if (-not $StaticChecked) {
          & (Join-Path $PSScriptRoot '../check/check.ps1') -Flutter $Flutter -Mode Static
          if ($LASTEXITCODE) { throw 'Flutter static checks failed' }
        }
        if ($affected) {
          $arguments = @((Join-Path $PSScriptRoot '../check/flutter_tests.py'),'--files') + $flutterTests + @('--flutter',$Flutter,'--require-native')
          Run python $arguments
        } else {
          Run python @((Join-Path $PSScriptRoot '../check/flutter_tests.py'),'--group',$TestGroup.ToLowerInvariant(),'--flutter',$Flutter,'--require-native')
        }
      }
    }
    if (-not $affected) {
      Measure-CiStage 'HDR video smoke' { Run node @((Join-Path $PSScriptRoot '../check/hdr_video_smoke.cjs')) }
    }
    if ($affected -and $affected.hdr_video) {
      Measure-CiStage 'HDR video smoke' { Run node @((Join-Path $PSScriptRoot '../check/hdr_video_smoke.cjs')) }
    }
    $runNativeQueue = (-not $affected) -or $affected.native_queue
    if ($runNativeQueue) {
      Measure-CiStage 'Native queue tests' {
        $cmake = Resolve-ShenViewCMake
        $ctest = Join-Path (Split-Path $cmake) 'ctest.exe'
        Run $cmake @('-S',(Join-Path $RepositoryRoot 'native/tests'),'-B',(Join-Path $NativeBuildRoot 'native-tests'),'-G',(Resolve-ShenViewVisualStudioGenerator),'-A','x64')
        Run $cmake @('--build',(Join-Path $NativeBuildRoot 'native-tests'),'--config','Release','--parallel','2')
        Run $ctest @('--test-dir',(Join-Path $NativeBuildRoot 'native-tests'),'-C','Release','--output-on-failure')
      }
    }
    if ($affected -and @($affected.integration_tests).Count -gt 0) {
      Measure-CiStage 'Affected Windows integration tests' {
        $env:NATIVE_DECODER_FIXTURES = Join-Path $ViewerRoot 'testdata/formats'
        $env:SVG_FIXTURES = Join-Path $ViewerRoot 'testdata/svg'
        $integrationArguments = @(
          "--dart-define=NATIVE_DECODER_FIXTURES=$env:NATIVE_DECODER_FIXTURES",
          "--dart-define=SVG_FIXTURES=$env:SVG_FIXTURES",
          "--dart-define=PHOTO_MEDIA_FIXTURES=$(Join-Path $ViewerRoot 'testdata/photo_media')"
        )
        foreach ($test in @($affected.integration_tests)) {
          Run $Flutter (@('test','--no-pub','-d','windows',$test) + $integrationArguments)
        }
      }
    }
  }
  if ($Phase -in @('All','Package')) {
    $affected = if ($AffectedPlan) {
      if (-not (Test-Path -LiteralPath $AffectedPlan)) { throw "Affected plan not found: $AffectedPlan" }
      Get-Content -LiteralPath $AffectedPlan -Raw | ConvertFrom-Json
    } else {
      $null
    }
    Measure-CiStage 'Portable package validation' {
      & (Join-Path $PSScriptRoot '../release/package_windows_portable.ps1') -Flutter $Flutter -SkipBuild -SkipCodecs
      $line = Get-Content pubspec.yaml | Where-Object { $_.StartsWith('version: ') }
      $parts = $line.Substring(9).Trim().Split('+')
      if ($parts.Count -ne 2) { throw 'Cannot read release version' }
      $output = Join-Path $ArtifactRoot ('releases/' + $parts[0] + '.' + $parts[1] + '/windows-x64/portable-ci')
      $runSmoke = (-not $affected) -or $affected.package_smoke
      if ($runSmoke) {
        & (Join-Path $PSScriptRoot '../check/windows_portable_smoke.ps1') -ReleaseDirectory $output
      }
    }
  }
  Run git @('diff','--exit-code')
} finally { Pop-Location }
