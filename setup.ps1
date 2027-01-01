# Downloads what the Windows version needs and does not keep in the repository, into vendor/.
# Needs an installed Path of Building (PoE2), whose LuaJIT runs the tool.
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

# The commits of Penlight 1.14.0 and argparse 0.7.1: unlike a tag, a commit cannot be moved.
$penlight = 'e2e5f6477bd060f0d94349662f24ac1ecfdf543e'
$argparse = '27967d7b52295ea7885671af734332038c132837'
# The PoB release these files come from. Keep it in step with the installed PoB.
$pobVersion = '0.28.1'
$pobCommit = '60e8e7c4b761f12421c6b883e17cf6fa7a94ab65'

$root = $PSScriptRoot
$vendor = Join-Path $root 'vendor'
$work = Join-Path ([IO.Path]::GetTempPath()) ("pob-agent-setup-" + [guid]::NewGuid())
New-Item -ItemType Directory -Force "$vendor\lua", "$vendor\pob", $work | Out-Null
try {
    Invoke-WebRequest -UseBasicParsing "https://github.com/lunarmodules/Penlight/archive/$penlight.zip" -OutFile "$work\penlight.zip"
    Expand-Archive "$work\penlight.zip" $work
    Copy-Item -Recurse -Force "$work\Penlight-$penlight\lua\pl" "$vendor\lua"
    Copy-Item -Force "$work\Penlight-$penlight\LICENSE.md" "$vendor\lua\pl"

    Invoke-WebRequest -UseBasicParsing "https://raw.githubusercontent.com/luarocks/argparse/$argparse/src/argparse.lua" -OutFile "$vendor\lua\argparse.lua"

    foreach ($file in 'HeadlessWrapper.lua', '_SimpleGraphic.def.lua') {
        Invoke-WebRequest -UseBasicParsing "https://raw.githubusercontent.com/PathOfBuildingCommunity/PathOfBuilding-PoE2/$pobCommit/src/$file" -OutFile "$vendor\pob\$file"
    }
}
finally {
    Remove-Item -Recurse -Force $work
}

$pob = $env:POB_AGENT_POB_DIR
if (-not $pob) { $pob = "$env:APPDATA\Path of Building Community (PoE2)" }
if (-not (Test-Path "$pob\manifest.xml")) {
    Write-Warning "Path of Building (PoE2) not found in $pob. Install it or set POB_AGENT_POB_DIR."
}
else {
    $installed = ([xml](Get-Content -Raw "$pob\manifest.xml")).PoBVersion.Version.number
    if ($installed -ne $pobVersion) {
        Write-Warning "The installed PoB is $installed and these files are from $pobVersion. Update `$pobVersion and `$pobCommit in setup.ps1."
    }
}
# The host that runs the tool on PoB's LuaJIT, built with the compiler that Windows has.
$csc = "$env:WINDIR\Microsoft.NET\Framework64\v4.0.30319\csc.exe"
& $csc /nologo /platform:x64 /out:"$vendor\pob-agent-host.exe" "$root\agent\win\host.cs"
if ($LASTEXITCODE -ne 0) { throw 'Could not compile agent\win\host.cs' }
Write-Output "Done. Try: .\pob-agent.cmd stats agent\spec\fixtures\gui-build.xml --check"
