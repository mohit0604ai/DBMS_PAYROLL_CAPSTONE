# Windows PowerShell version of run_all.sh
# Usage (from inside the project folder):   powershell -ExecutionPolicy Bypass -File .\run_all.ps1
$ErrorActionPreference = "Continue"
Set-Location $PSScriptRoot
$u = if ($env:MYSQL_ROOT_USER) { $env:MYSQL_ROOT_USER } else { "root" }
if (-not $env:MYSQL_PWD) {
    $sec = Read-Host "MySQL password for $u" -AsSecureString
    $env:MYSQL_PWD = [Runtime.InteropServices.Marshal]::PtrToStringAuto([Runtime.InteropServices.Marshal]::SecureStringToBSTR($sec))
}
if (-not (Get-Command mysql -ErrorAction SilentlyContinue)) {
    Write-Host "mysql.exe not found. Add C:\Program Files\MySQL\MySQL Server 8.x\bin to PATH and retry." -ForegroundColor Red; exit 1
}
New-Item -ItemType Directory -Force output_traces | Out-Null

function Run-Sql($file, $flags, $user) {
    $name = [IO.Path]::GetFileNameWithoutExtension($file)
    Write-Host ">> $file"
    # cmd /c is used because PowerShell has no '<' file redirection
    cmd /c "mysql -u$user --table --force $flags < `"$file`" > `"output_traces\$name.txt`" 2>&1"
}

Run-Sql "sql\01_schema.sql" "" $u
Run-Sql "sql\02_routines_triggers.sql" "" $u
Run-Sql "sql\03_sample_data.sql" "" $u
Run-Sql "sql\04_reports.sql" "-v" $u
Run-Sql "sql\05_indexes_explain.sql" "-v" $u
Run-Sql "sql\06_security_rbac.sql" "" $u
Run-Sql "sql\07_transactions.sql" "-v" $u
Run-Sql "sql\08_tests.sql" "" $u
Run-Sql "sql\09_verify_expected.sql" "" $u

Write-Host ">> RBAC test as employee emp3"
$env:MYSQL_PWD = 'Emp@3#2026'
cmd /c "mysql -uemp3 --table --force -v payroll_db < tests\rbac_employee_tests.sql > output_traces\rbac_employee_tests.txt 2>&1"
Write-Host ">> RBAC test as hr_admin"
$env:MYSQL_PWD = 'HrAdmin@2026!'
cmd /c "mysql -uhr_admin --table --force -v payroll_db < tests\rbac_hr_tests.sql > output_traces\rbac_hr_tests.txt 2>&1"
Remove-Item Env:MYSQL_PWD
Write-Host "Done. Check output_traces\08_tests.txt (all PASS) and output_traces\09_verify_expected.txt."
