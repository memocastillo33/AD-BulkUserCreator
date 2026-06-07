<#
.SYNOPSIS
    Tests New-BulkUsers logic with simulated AD data (no real AD needed).
#>

# ---- Simulated AD state ----

$script:createdUsers = @{}

# ana.martinez already exists to test the duplicate check
$script:existingUsers = @{
    'ana.martinez' = $true
}

$script:managersInAD = @{
    'Carlos Lopez' = [PSCustomObject]@{
        SamAccountName    = 'carlos.lopez'
        DistinguishedName = 'CN=Carlos Lopez,OU=IT,DC=lab,DC=local'
        DisplayName       = 'Carlos Lopez'
    }
}

# ---- Mock AD cmdlets ----

function Get-ADDomain {
    [PSCustomObject]@{ DNSRoot = 'lab.local' }
}

function Get-ADUser {
    param($Identity, $Filter, $Properties, $ErrorAction)

    if ($Filter -match "SamAccountName -eq '(.+?)'") {
        $sam = $Matches[1]
        if ($script:existingUsers.ContainsKey($sam)) {
            return [PSCustomObject]@{ SamAccountName = $sam }
        }
        return $null
    }

    if ($Filter -match "DisplayName -eq '(.+?)'") {
        $name = $Matches[1]
        if ($script:managersInAD.ContainsKey($name)) {
            return $script:managersInAD[$name]
        }
        return $null
    }

    return $null
}

function New-ADUser {
    param(
        $Name, $GivenName, $Surname, $SamAccountName, $UserPrincipalName,
        $DisplayName, $Department, $Title, $Path, $AccountPassword,
        $ChangePasswordAtLogon, $Enabled
    )

    $script:createdUsers[$SamAccountName] = [PSCustomObject]@{
        Name      = $Name
        Sam       = $SamAccountName
        UPN       = $UserPrincipalName
        Dept      = $Department
        Title     = $Title
        OU        = $Path
    }

    # Also mark as existing so a second run would skip it
    $script:existingUsers[$SamAccountName] = $true
}

function Set-ADUser {
    param($Identity, $Manager)
    if ($script:createdUsers.ContainsKey($Identity)) {
        $script:createdUsers[$Identity] | Add-Member -NotePropertyName 'Manager' -NotePropertyValue $Manager -Force
    }
}

# ---- Password function (copied from main script) ----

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

# ---- Run the main logic ----

$CsvPath = ".\example_users.csv"
$OUPath  = "OU=Employees,DC=lab,DC=local"
$LogPath = ".\TestResults_$(Get-Date -Format 'yyyyMMdd_HHmmss').csv"

$domain  = (Get-ADDomain).DNSRoot
$users   = Import-Csv -Path $CsvPath
$results = [System.Collections.Generic.List[PSCustomObject]]::new()

Write-Host "`n=== New-BulkUsers TEST MODE ===" -ForegroundColor Yellow
Write-Host "  CSV: $CsvPath ($($users.Count) users)"
Write-Host "  Target OU: $OUPath`n"

foreach ($user in $users) {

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

    if (Get-ADUser -Filter "SamAccountName -eq '$samAccount'" -ErrorAction SilentlyContinue) {
        $result.Status  = 'SKIPPED'
        $result.Message = 'User already exists'
        Write-Warning "User '$samAccount' already exists - skipping."
        $results.Add($result)
        continue
    }

    $tempPassword = New-TemporaryPassword | ConvertTo-SecureString -AsPlainText -Force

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

    try {
        New-ADUser @params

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

    $results.Add($result)
}

$results | Export-Csv -Path $LogPath -NoTypeInformation -Encoding UTF8
Write-Host "`nLog: $LogPath" -ForegroundColor Cyan

# ---- Summary ----

$summary = $results | Group-Object Status | Select-Object Name, Count
Write-Host "`n--- Summary ---" -ForegroundColor Yellow
$summary | ForEach-Object { Write-Host "  $($_.Name): $($_.Count)" }

# ---- Validate results ----

Write-Host "`n=== Test Validation ===" -ForegroundColor Magenta

$tests = @(
    @{
        Name  = 'ana.martinez was SKIPPED (already exists)'
        Check = @($results | Where-Object { $_.SamAccountName -eq 'ana.martinez' -and $_.Status -eq 'SKIPPED' }).Count -eq 1
    }
    @{
        Name  = 'diego.hernandez was CREATED'
        Check = @($results | Where-Object { $_.SamAccountName -eq 'diego.hernandez' -and $_.Status -eq 'CREATED' }).Count -eq 1
    }
    @{
        Name  = 'sofia.ramirez was CREATED'
        Check = @($results | Where-Object { $_.SamAccountName -eq 'sofia.ramirez' -and $_.Status -eq 'CREATED' }).Count -eq 1
    }
    @{
        Name  = 'miguel.sanchez got manager assigned (Carlos Lopez)'
        Check = $script:createdUsers['miguel.sanchez'].Manager -eq 'CN=Carlos Lopez,OU=IT,DC=lab,DC=local'
    }
    @{
        Name  = 'valentina.cruz created with no manager (empty field)'
        Check = $script:createdUsers.ContainsKey('valentina.cruz') -and -not $script:createdUsers['valentina.cruz'].PSObject.Properties['Manager']
    }
    @{
        Name  = 'Total: 4 created + 1 skipped = 5 processed'
        Check = $results.Count -eq 5
    }
    @{
        Name  = 'UPN format is correct (first.last@lab.local)'
        Check = @($results | Where-Object { $_.Message -match '@lab\.local$' }).Count -eq 4
    }
    @{
        Name  = 'Password meets complexity (10 chars, mixed)'
        Check = $(
            $pw = New-TemporaryPassword
            $pw.Length -eq 10 -and $pw -cmatch '[A-Z]' -and $pw -cmatch '[a-z]' -and $pw -match '[0-9]' -and $pw -match '[!@#$%&*]'
        )
    }
)

$passed = 0
$failed = 0

foreach ($test in $tests) {
    if ($test.Check) {
        Write-Host "  PASS: $($test.Name)" -ForegroundColor Green
        $passed++
    }
    else {
        Write-Host "  FAIL: $($test.Name)" -ForegroundColor Red
        $failed++
    }
}

Write-Host "`n  Results: $passed passed, $failed failed out of $($tests.Count)" -ForegroundColor $(if ($failed -eq 0) { 'Green' } else { 'Red' })
Write-Host "========================`n" -ForegroundColor Magenta
