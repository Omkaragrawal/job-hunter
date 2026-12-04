# job-hunter duplicate check for Windows. dupes.sh has the same rules for Mac.
# Usage: powershell -NoProfile -ExecutionPolicy Bypass -File dupes.ps1 -DataDir <data folder> -Company '<company>' -Title '<title>' -Url '<url>' [-SubmittedOnly]
# Compares one job with every row of applications.csv and prints:
#   DUPLICATE     same posting URL (with the same company or a similar title), the same requisition code at
#                 the same company, or the same company with the same seniority and a similar title (a repost counts)
#   EARLIER       a duplicate-looking row whose status is skipped or failed (re-judge it, using its reason)
#   SAME COMPANY  other openings at that company, for information only (judge each opening on its own)
# By default duplicates of submitted, ready and needs-you rows count. With -SubmittedOnly (use it right before
# submitting, so the job's own ready row doesn't match) only submitted rows count.
# Prints "none" when nothing matches. Exit 1 when any DUPLICATE is printed, else 0.
param(
  [Parameter(Mandatory)][string]$DataDir,
  [Parameter(Mandatory)][AllowEmptyString()][string]$Company,
  [Parameter(Mandatory)][AllowEmptyString()][string]$Title,
  [AllowEmptyString()][string]$Url = '',
  [switch]$SubmittedOnly
)
$ErrorActionPreference = 'Stop'
$apps = Join-Path $DataDir 'applications.csv'
if (-not (Test-Path $apps)) { "no applications.csv in $DataDir"; exit 2 }

function Set-Of([string]$list) { $h = @{}; foreach ($w in $list -split ' ') { $h[$w] = 1 }; $h }
$companyFiller = Set-Of 'pvt private ltd limited inc llc llp plc corp corporation co company the india technologies technology tech software softwares services service solutions systems labs global group consulting infotech it'
$unknownCompany = Set-Of 'confidential stealth undisclosed'
$seniority = Set-Of 'senior junior lead staff principal intern trainee associate head manager architect i ii iii iv 1 2 3'
$titleFiller = Set-Of 'and of for the with a an in at to'
$synonyms = @{ sr = 'senior'; jr = 'junior'; fullstack = 'full stack'; nodejs = 'node'; reactjs = 'react'; nextjs = 'next';
  nestjs = 'nest'; dev = 'developer'; engr = 'engineer'; engg = 'engineer' }
$tracking = '^(utm_.*|trackingid|refid|ref|src|source|logstr|position|pagenum|currentjobid|dcr_ci)$'

function Get-Words([string]$s) {
  $s = ($s.ToLower() -replace '\b(node|react|next|nest)\.js\b', '$1').Replace('&', ' and ')
  $out = New-Object System.Collections.Generic.List[string]
  foreach ($m in [regex]::Matches($s, '[a-z0-9]+')) {
    if ($synonyms.ContainsKey($m.Value)) { $out.AddRange([string[]]($synonyms[$m.Value] -split ' ')) } else { $out.Add($m.Value) }
  }
  , $out
}
function Get-CompanyKey([string]$name) {
  $all = Get-Words $name
  $keep = New-Object System.Collections.Generic.List[string]
  foreach ($w in $all) { if (-not $companyFiller.ContainsKey($w)) { $keep.Add($w) } }
  if ($keep.Count -eq 0) { , $all } else { , $keep }
}
function Test-SameCompany($ka, $kb) {
  if ($ka.Count -eq 0 -or $kb.Count -eq 0) { return $false }
  if ($unknownCompany.ContainsKey(($ka -join ' ')) -or $unknownCompany.ContainsKey(($kb -join ' '))) { return $false }
  for ($i = 0; $i -lt [Math]::Min($ka.Count, $kb.Count); $i++) { if ($ka[$i] -ne $kb[$i]) { return $false } }
  $true  # token prefix either way: "acme" matches "acme softwares"
}
function Get-TitleParts([string]$t) {
  $sen = New-Object 'System.Collections.Generic.SortedSet[string]' ([StringComparer]::Ordinal)
  $rest = @{}
  foreach ($w in (Get-Words ($t -replace '\([^)]*\)', ' '))) {
    if ($titleFiller.ContainsKey($w)) { continue }
    if ($seniority.ContainsKey($w)) { [void]$sen.Add($w) } else { $rest[$w] = 1 }
  }
  @{ sen = ($sen -join ' '); rest = $rest }
}
function Test-SimilarTitle($pa, $pb) {
  if ($pa.sen -ne $pb.sen) { return $false }
  $union = 0; $both = 0
  foreach ($k in $pa.rest.Keys) { $union++; if ($pb.rest.ContainsKey($k)) { $both++ } }
  foreach ($k in $pb.rest.Keys) { if (-not $pa.rest.ContainsKey($k)) { $union++ } }
  ($union -gt 0) -and ($both / $union -ge 0.6)
}
function Get-CleanUrl([string]$u) {
  # keep the query (some boards keep the job id there), drop the fragment and tracking keys
  $u = ($u.Trim().ToLower() -split '#', 2)[0]
  $parts = $u -split '\?', 2
  $base = $parts[0].TrimEnd('/')
  $keep = @()
  if ($parts.Count -gt 1) {
    foreach ($p in $parts[1] -split '&') {
      $kv = $p -split '=', 2
      if ($kv.Count -eq 2 -and $kv[1] -ne '' -and $kv[0] -notmatch $tracking) { $keep += $p }
    }
  }
  if ($keep.Count -gt 0) { "$base?$($keep -join '&')" } else { $base }
}
function Get-ReqCodes([string]$s) {   # requisition codes like ab01783: 1-4 letters, then 4+ digits
  $h = @{}
  foreach ($m in [regex]::Matches($s.ToLower(), '[a-z0-9]+')) { if ($m.Value -cmatch '^[a-z]{1,4}[0-9]{4,}$') { $h[$m.Value] = 1 } }
  $h
}

$counted = if ($SubmittedOnly) { @('submitted') } else { @('submitted', 'ready', 'needs-you') }
$myKey = Get-CompanyKey $Company
$myParts = Get-TitleParts $Title
$myUrl = Get-CleanUrl $Url
$myBase = ($Url.Trim().ToLower() -split '[?#]', 2)[0].TrimEnd('/')
$myCodes = Get-ReqCodes "$Title $Url"
$found = New-Object System.Collections.Generic.List[object]
$companyCache = @{}  # PowerShell function calls are slow, so skip rows that can't match before the title work
foreach ($r in Import-Csv $apps -Encoding UTF8) {
  $rc = "$($r.company)"; $ru = "$($r.url)"
  if (-not $companyCache.ContainsKey($rc)) { $companyCache[$rc] = Test-SameCompany $myKey (Get-CompanyKey $rc) }
  $sameCo = $companyCache[$rc]
  $urlMaybe = ($myBase -ne '') -and ((($ru.Trim().ToLower() -split '[?#]', 2)[0].TrimEnd('/')) -eq $myBase)
  if (-not $sameCo -and -not $urlMaybe) { continue }
  $status = ("$($r.status)" -split ':')[0].Trim().ToLower()
  $sim = Test-SimilarTitle $myParts (Get-TitleParts "$($r.title)")
  # a shared URL alone isn't enough: some rows hold a search-results link shared by many jobs
  $sameUrl = $urlMaybe -and ($sameCo -or $sim) -and ($myUrl -eq (Get-CleanUrl $ru))
  $shared = $false
  if ($sameCo -and -not $sim -and $myCodes.Count -gt 0) {
    $codes = Get-ReqCodes "$($r.title) $($r.url)"
    foreach ($k in $myCodes.Keys) { if ($codes.ContainsKey($k)) { $shared = $true } }
  }
  $dup = $sameUrl -or ($sameCo -and ($sim -or $shared))
  $line = "$($r.date) $status | $($r.company) | $($r.title) | $($r.url)"
  if ($dup -and $counted -contains $status) { $found.Add(@('DUPLICATE', $line)) }
  elseif ($dup -and ($status -eq 'skipped' -or $status -eq 'failed')) {
    $notes = "$($r.notes)"; if ($notes.Length -gt 120) { $notes = $notes.Substring(0, 120) }
    $found.Add(@('EARLIER', "$line | $notes"))
  }
  elseif ($sameCo) { $found.Add(@('SAME COMPANY', $line)) }
}

if ($found.Count -eq 0) { 'none' }
$same = 0
foreach ($f in $found) {
  if ($f[0] -eq 'SAME COMPANY') { $same++; if ($same -gt 5) { continue } }
  "$($f[0]): $($f[1])"
}
if ($same -gt 5) { "SAME COMPANY: +$($same - 5) more" }
foreach ($f in $found) { if ($f[0] -eq 'DUPLICATE') { exit 1 } }
exit 0
