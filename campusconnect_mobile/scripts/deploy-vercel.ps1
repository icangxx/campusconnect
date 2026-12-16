[CmdletBinding()]
param(
    [switch]$BuildOnly,
    [switch]$UseExistingBuild
)

$ErrorActionPreference = 'Stop'
$apiUrl = 'https://campusconnect-production-a86f09bb.up.railway.app/api/v1'
$appRoot = Split-Path -Parent $PSScriptRoot

function Invoke-Checked {
    param([string]$Executable, [string[]]$Arguments)

    & $Executable @Arguments
    if ($LASTEXITCODE -ne 0) {
        throw "$Executable exited with code $LASTEXITCODE."
    }
}

Push-Location $appRoot
try {
    $projectLink = Join-Path $appRoot '.vercel/project.json'
    if (!$BuildOnly) {
        Invoke-Checked vercel.cmd @('whoami')
        if (!(Test-Path -LiteralPath $projectLink -PathType Leaf)) {
            throw 'Run vercel.cmd link from campusconnect_mobile and select campusconnect-web.'
        }
    }

    if (!$UseExistingBuild) {
        Invoke-Checked flutter @('pub', 'get')
        Invoke-Checked flutter @('analyze', '--no-pub', '--no-fatal-infos')
        Invoke-Checked flutter @('build', 'web', '--release', '--no-pub', "--dart-define=BASE_URL=$apiUrl")
    }

    $web = Join-Path $appRoot 'build/web'
    foreach ($asset in @('index.html', 'flutter_bootstrap.js', 'main.dart.js', 'assets', 'canvaskit', 'icons')) {
        if (!(Test-Path -LiteralPath (Join-Path $web $asset))) {
            throw "Flutter web output is missing $asset."
        }
    }
    if (!(Select-String -LiteralPath (Join-Path $web 'main.dart.js') -SimpleMatch $apiUrl -Quiet)) {
        throw 'The compiled web app is missing the production API URL.'
    }

    # Stage a fresh Build Output API directory, so removed assets cannot carry over.
    $stage = Join-Path $appRoot ('build/vercel-' + [guid]::NewGuid().ToString('N'))
    $output = Join-Path $stage '.vercel/output'
    New-Item -ItemType Directory -Path $output -Force | Out-Null
    Copy-Item -LiteralPath $web -Destination (Join-Path $output 'static') -Recurse
    $config = Get-Content -LiteralPath 'vercel.json' -Raw | ConvertFrom-Json
    $outputConfig = @{version = 3; routes = $config.routes} | ConvertTo-Json -Depth 10
    [IO.File]::WriteAllText((Join-Path $output 'config.json'), $outputConfig)
    if ($BuildOnly) {
        Write-Output "Verified static deployment staged in $stage"
    } else {
        Copy-Item -LiteralPath $projectLink -Destination (Join-Path $stage '.vercel/project.json')
        Invoke-Checked vercel.cmd @('deploy', '--prebuilt', '--prod', '--cwd', $stage)
    }
}
finally {
    Pop-Location
}
