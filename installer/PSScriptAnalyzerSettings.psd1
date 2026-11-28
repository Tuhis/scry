# Lint settings for the player installer, used by ./dev check.
# Players run it with Windows PowerShell 5.1, so syntax and commands are
# checked against that version, not against the pwsh 7 that runs the tests.
@{
    Severity     = @('Error', 'Warning', 'Information')
    ExcludeRules = @(
        # The installer talks to a person in a console; Write-Host is the point.
        'PSAvoidUsingWriteHost'
    )
    Rules        = @{
        PSUseCompatibleSyntax   = @{
            Enable         = $true
            TargetVersions = @('5.1')
        }
        PSUseCompatibleCommands = @{
            Enable         = $true
            TargetProfiles = @('win-48_x64_10.0.17763.0_5.1.17763.316_x64_4.0.30319.42000_framework')
        }
        PSUseCompatibleTypes    = @{
            Enable         = $true
            TargetProfiles = @('win-48_x64_10.0.17763.0_5.1.17763.316_x64_4.0.30319.42000_framework')
        }
    }
}
