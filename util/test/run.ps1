#Requires -Version 5.1

$script:TestResults = [System.Collections.Generic.List[object]]::new()

function Write-TestResult {
    param(
        [string]$Name,
        [bool]$Passed,
        [string]$ErrorMessage = ''
    )
    $script:TestResults.Add([pscustomobject]@{
            Name       = $Name
            Passed     = $Passed
            Error      = $ErrorMessage
        })
    if ($Passed) {
        Write-Host "  PASS  $Name" -ForegroundColor Green
    }
    else {
        Write-Host "  FAIL  $Name" -ForegroundColor Red
        if ($ErrorMessage) {
            Write-Host "        $ErrorMessage" -ForegroundColor DarkRed
        }
    }
}

function Test-Case {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Name,
        [Parameter(Mandatory = $true)]
        [scriptblock]$Body
    )
    try {
        & $Body
        Write-TestResult -Name $Name -Passed $true
    }
    catch {
        Write-TestResult -Name $Name -Passed $false -ErrorMessage $_.Exception.Message
    }
}

function Assert-True {
    param(
        [Parameter(Mandatory = $true)]
        [bool]$Condition,
        [string]$Message = 'Expected condition to be true.'
    )
    if (!$Condition) {
        throw $Message
    }
}

function Assert-False {
    param(
        [Parameter(Mandatory = $true)]
        [bool]$Condition,
        [string]$Message = 'Expected condition to be false.'
    )
    if ($Condition) {
        throw $Message
    }
}

function Assert-Equal {
    param(
        $Expected,
        $Actual,
        [string]$Message = ''
    )
    $isEqual = if ($null -eq $Expected -and $null -eq $Actual) {
        $true
    }
    else {
        $Expected -eq $Actual
    }
    if (!$isEqual) {
        $detail = "Expected: [$Expected] Actual: [$Actual]"
        if ($Message) { $detail = "$Message $detail" }
        throw $detail
    }
}

function Assert-Null {
    param($Value, [string]$Message = 'Expected value to be null.')
    if ($null -ne $Value) {
        throw "$Message Actual: [$Value]"
    }
}

$utilRoot = Split-Path $PSScriptRoot -Parent
$root = Split-Path $utilRoot -Parent
. (Join-Path $utilRoot 'version\2\load.ps1')

$testFiles = Get-ChildItem -LiteralPath $PSScriptRoot -Recurse -File -Filter '*.Tests.ps1' | Sort-Object FullName
foreach ($file in $testFiles) {
    Write-Host "Running $($file.FullName.Substring($root.Length + 1))"
    . $file.FullName
}

$failed = @($script:TestResults | Where-Object { !$_.Passed })
Write-Host ''
Write-Host ("Total: {0}, Passed: {1}, Failed: {2}" -f $script:TestResults.Count, ($script:TestResults.Count - $failed.Count), $failed.Count)
if ($failed.Count -gt 0) {
    exit 1
}
exit 0
