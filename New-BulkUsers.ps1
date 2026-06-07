#Requires -Module ActiveDirectory

<#
.SYNOPSIS
    Creates AD users in bulk from a CSV file.

.DESCRIPTION
    Reads a CSV (FirstName, LastName, Department, Title, Manager),
    creates accounts with first.last naming, generates temp passwords,
    and logs results to a CSV.

.PARAMETER CsvPath
    Path to the input CSV file.

.PARAMETER OUPath
    Target OU distinguished name.

.PARAMETER LogPath
    Output log path. Defaults to .\BulkUsers_Log_<timestamp>.csv

.EXAMPLE
    .\New-BulkUsers.ps1 -CsvPath ".\new_hires.csv" -OUPath "OU=Employees,DC=contoso,DC=com"

.EXAMPLE
    .\New-BulkUsers.ps1 -CsvPath ".\new_hires.csv" -OUPath "OU=Employees,DC=contoso,DC=com" -WhatIf
#>

[CmdletBinding(SupportsShouldProcess)]
param(
    [Parameter(Mandatory)]
    [ValidateScript({ Test-Path $_ -PathType Leaf })]
    [string]$CsvPath,

    [Parameter(Mandatory)]
    [ValidatePattern('^OU=')]
    [string]$OUPath,

    [string]$LogPath = ".\BulkUsers_Log_$(Get-Date -Format 'yyyyMMdd_HHmmss').csv"
)

# Generate a random password that meets complexity requirements
# Excludes ambiguous chars: 0/O, 1/l
function New-TemporaryPassword {
    $upper   = 'ABCDEFGHJKLMNPQRSTUVWXYZ'
    $lower   = 'abcdefghjkmnpqrstuvwxyz'
    $digits  = '23456789'
    $special = '!@#$%&*'

    $password = (
        ($upper.ToCharArray()   | Get-Random -Count 3) +
        ($lower.ToCharArray()   | Get-Random -Count 4) +
        ($digits.ToCharArray()  | Get-Random -Count 2) +
        ($special.ToCharArray() | Get-Random -Count 1)
    ) | Get-Random -Count 10

    return -join $password
}

$domain  = (Get-ADDomain).DNSRoot
$users   = Import-Csv -Path $CsvPath
$results = [System.Collections.Generic.List[PSCustomObject]]::new()

Write-Host "Processing $($users.Count) users from '$CsvPath'..." -ForegroundColor Cyan

foreach ($user in $users) {

    # Build username: first.last format
    $samAccount  = "$($user.FirstName).$($user.LastName)".ToLower()
    $upn         = "$samAccount@$domain"
    $displayName = "$($user.FirstName) $($user.LastName)"

    $result = [PSCustomObject]@{
        SamAccountName = $samAccount
        DisplayName    = $displayName
        Department     = $user.Department
        Status         = ''
        Message        = ''
    }

    # Skip if user already exists
    if (Get-ADUser -Filter "SamAccountName -eq '$samAccount'" -ErrorAction SilentlyContinue) {
        $result.Status  = 'SKIPPED'
        $result.Message = 'User already exists'
        Write-Warning "User '$samAccount' already exists — skipping."
        $results.Add($result)
        continue
    }

    $tempPassword = New-TemporaryPassword | ConvertTo-SecureString -AsPlainText -Force

    # Splatting: all params in a hashtable instead of one giant line
    $params = @{
        Name                  = $displayName
        GivenName             = $user.FirstName
        Surname               = $user.LastName
        SamAccountName        = $samAccount
        UserPrincipalName     = $upn
        DisplayName           = $displayName
        Department            = $user.Department
        Title                 = $user.Title
        Path                  = $OUPath
        AccountPassword       = $tempPassword
        ChangePasswordAtLogon = $true
        Enabled               = $true
    }

    if ($PSCmdlet.ShouldProcess($displayName, 'Create AD User')) {
        try {
            New-ADUser @params

            # Set manager if specified
            if ($user.Manager -and $user.Manager.Trim()) {
                $mgr = Get-ADUser -Filter "DisplayName -eq '$($user.Manager)'" -ErrorAction SilentlyContinue
                if ($mgr) {
                    Set-ADUser -Identity $samAccount -Manager $mgr.DistinguishedName
                }
                else {
                    Write-Warning "Manager '$($user.Manager)' not found for '$samAccount'."
                }
            }

            $result.Status  = 'CREATED'
            $result.Message = "UPN: $upn"
            Write-Host "  Created: $displayName ($samAccount)" -ForegroundColor Green
        }
        catch {
            $result.Status  = 'FAILED'
            $result.Message = $_.Exception.Message
            Write-Error "Failed to create '$samAccount': $_"
        }
    }

    $results.Add($result)
}

# Export log
$results | Export-Csv -Path $LogPath -NoTypeInformation -Encoding UTF8
Write-Host "`nResults exported to '$LogPath'" -ForegroundColor Cyan

# Print summary
$summary = $results | Group-Object Status | Select-Object Name, Count
Write-Host "`n--- Summary ---" -ForegroundColor Yellow
$summary | ForEach-Object { Write-Host "  $($_.Name): $($_.Count)" }
