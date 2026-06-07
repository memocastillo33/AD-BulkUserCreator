# AD Bulk User Creator

PowerShell script to create Active Directory user accounts in bulk from a CSV file.

Built to automate the repetitive process of onboarding new employees — instead of creating accounts one by one through the AD GUI, you feed it a CSV and it handles the rest.

## What it does

- Reads user data from a CSV (name, department, title, manager)
- Creates AD accounts with `first.last` naming convention
- Generates temporary passwords (forces change at first logon)
- Assigns managers when specified
- Skips users that already exist (safe to re-run)
- Exports a log with the result of each account (CREATED / SKIPPED / FAILED)

## Requirements

- Windows PowerShell 5.1+
- RSAT: Active Directory module (`Install-WindowsFeature RSAT-AD-PowerShell`)
- Permission to create users in the target OU

## Usage

```powershell
# Create users from a CSV
.\New-BulkUsers.ps1 -CsvPath ".\example_users.csv" -OUPath "OU=Employees,DC=contoso,DC=com"

# Dry run — see what would happen without creating anything
.\New-BulkUsers.ps1 -CsvPath ".\example_users.csv" -OUPath "OU=Employees,DC=contoso,DC=com" -WhatIf
```

## CSV Format

```
FirstName,LastName,Department,Title,Manager
Ana,Martinez,IT,Systems Administrator,Carlos Lopez
Diego,Hernandez,Finance,Analyst,Maria Garcia
```

The `Manager` column is optional — leave it blank if not applicable.

## Testing

The repo includes a test script that simulates AD without requiring a domain controller:

```powershell
.\Test-NewBulkUsers.ps1
```

It mocks `New-ADUser`, `Get-ADUser`, and `Set-ADUser` with in-memory data, then validates that duplicates are skipped, managers are assigned correctly, and passwords meet complexity requirements.

## Files

| File | Description |
|---|---|
| `New-BulkUsers.ps1` | Main script |
| `Test-NewBulkUsers.ps1` | Test with simulated AD data |
| `example_users.csv` | Sample input file |
