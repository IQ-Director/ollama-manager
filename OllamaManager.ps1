#Requires -Version 5.1

[CmdletBinding()]
param()

Set-StrictMode -Version 3.0
$ErrorActionPreference = 'Stop'

Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing

[System.Windows.Forms.Application]::EnableVisualStyles()

$script:ApiBase = 'http://127.0.0.1:11434'
$script:OllamaExecutable = $null
$script:ServerRunning = $false
$script:IsBusy = $false

function Get-OllamaExecutable {
    $command = Get-Command -Name 'ollama.exe', 'ollama' -CommandType Application -ErrorAction SilentlyContinue |
        Select-Object -First 1

    if ($null -ne $command) {
        return $command.Source
    }

    $candidates = [System.Collections.Generic.List[string]]::new()
    if ($env:LOCALAPPDATA) {
        $candidates.Add((Join-Path $env:LOCALAPPDATA 'Programs\Ollama\ollama.exe'))
        $candidates.Add((Join-Path $env:LOCALAPPDATA 'Ollama\ollama.exe'))
    }
    if ($env:ProgramFiles) {
        $candidates.Add((Join-Path $env:ProgramFiles 'Ollama\ollama.exe'))
    }

    foreach ($candidate in $candidates) {
        if (Test-Path -LiteralPath $candidate -PathType Leaf) {
            return $candidate
        }
    }

    return $null
}

function Invoke-OllamaApi {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string]$Endpoint,

        [ValidateSet('Get', 'Post')]
        [string]$Method = 'Get',

        [AllowNull()]
        [hashtable]$Body,

        [ValidateRange(1, 1800)]
        [int]$TimeoutSec = 10
    )

    $parameters = @{
        Uri         = "$($script:ApiBase)$Endpoint"
        Method      = $Method
        TimeoutSec  = $TimeoutSec
        ErrorAction = 'Stop'
    }

    if ($null -ne $Body) {
        $parameters.ContentType = 'application/json; charset=utf-8'
        $parameters.Body = $Body | ConvertTo-Json -Compress -Depth 5
    }

    Invoke-RestMethod @parameters
}

function Test-OllamaServer {
    try {
        $null = Invoke-OllamaApi -Endpoint '/api/version' -TimeoutSec 2
        return $true
    }
    catch {
        return $false
    }
}

function Start-OllamaServer {
    if (Test-OllamaServer) {
        return
    }

    if (-not $script:OllamaExecutable) {
        throw 'ollama.exe was not found. Install Ollama or add it to PATH.'
    }

    $startParameters = @{
        FilePath     = $script:OllamaExecutable
        ArgumentList = 'serve'
        WindowStyle  = 'Hidden'
        PassThru     = $true
        ErrorAction  = 'Stop'
    }
    $process = Start-Process @startParameters

    $deadline = [DateTime]::UtcNow.AddSeconds(20)
    while ([DateTime]::UtcNow -lt $deadline) {
        [System.Windows.Forms.Application]::DoEvents()
        if (Test-OllamaServer) {
            return
        }
        if ($process.HasExited) {
            throw "Ollama exited before the service became ready (exit code $($process.ExitCode))."
        }
        Start-Sleep -Milliseconds 250
    }

    throw 'Ollama did not become ready within 20 seconds.'
}

function Get-LocalOllamaModels {
    $response = Invoke-OllamaApi -Endpoint '/api/tags'
    return @(
        $response.models |
            ForEach-Object { $_.name } |
            Where-Object { $_ } |
            Sort-Object -Unique
    )
}

function Get-RunningOllamaModels {
    $response = Invoke-OllamaApi -Endpoint '/api/ps'
    return @(
        $response.models |
            ForEach-Object {
                if ($_.name) { $_.name } else { $_.model }
            } |
            Where-Object { $_ } |
            Sort-Object -Unique
    )
}

function Set-OllamaModelLoaded {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string]$Model,

        [Parameter(Mandatory)]
        [bool]$Loaded
    )

    $keepAlive = if ($Loaded) { -1 } else { 0 }
    $body = @{
        model      = $Model
        stream     = $false
        keep_alive = $keepAlive
    }

    $null = Invoke-OllamaApi -Endpoint '/api/generate' -Method Post -Body $body -TimeoutSec 900
}

function Stop-AllOllamaProcesses {
    $processes = @(
        Get-Process -ErrorAction SilentlyContinue |
            Where-Object { $_.ProcessName -like 'ollama*' }
    )

    if ($processes.Count -eq 0) {
        return 0
    }

    $stopped = 0
    $failures = [System.Collections.Generic.List[string]]::new()
    foreach ($process in $processes) {
        try {
            Stop-Process -Id $process.Id -Force -ErrorAction Stop
            $stopped++
        }
        catch {
            $failures.Add("$($process.ProcessName) (PID $($process.Id)): $($_.Exception.Message)")
        }
    }

    if ($failures.Count -gt 0) {
        throw "Some Ollama processes could not be stopped:`r`n$($failures -join "`r`n")"
    }

    return $stopped
}

function Get-ErrorMessage {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [System.Management.Automation.ErrorRecord]$ErrorRecord
    )

    if ($ErrorRecord.ErrorDetails -and $ErrorRecord.ErrorDetails.Message) {
        return $ErrorRecord.ErrorDetails.Message
    }
    return $ErrorRecord.Exception.Message
}

function Set-WindowIcon {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [System.Windows.Forms.Form]$Form
    )

    try {
        $iconPath = Join-Path $PSScriptRoot 'OllamaManager.ico'
        if (Test-Path -LiteralPath $iconPath -PathType Leaf) {
            $Form.Icon = [System.Drawing.Icon]::new($iconPath)
            return
        }

        $processPath = [System.Diagnostics.Process]::GetCurrentProcess().MainModule.FileName
        $processName = [System.IO.Path]::GetFileNameWithoutExtension($processPath)
        if ($processName -notin @('powershell', 'powershell_ise', 'pwsh')) {
            $embeddedIcon = [System.Drawing.Icon]::ExtractAssociatedIcon($processPath)
            if ($null -ne $embeddedIcon) {
                $Form.Icon = $embeddedIcon
            }
        }
    }
    catch {
        # A missing or unreadable icon must not prevent the manager from starting.
    }
}

$form = New-Object System.Windows.Forms.Form -Property @{
    Text            = 'Ollama Manager'
    ClientSize      = New-Object System.Drawing.Size(720, 590)
    StartPosition   = 'CenterScreen'
    FormBorderStyle = 'FixedSingle'
    MaximizeBox     = $false
    AutoScaleMode   = 'Dpi'
    Font            = New-Object System.Drawing.Font('Segoe UI', 9)
}
Set-WindowIcon -Form $form

$titleLabel = New-Object System.Windows.Forms.Label -Property @{
    Location = New-Object System.Drawing.Point(18, 14)
    Size     = New-Object System.Drawing.Size(684, 28)
    Text     = 'Ollama Service and Model Manager'
    Font     = New-Object System.Drawing.Font('Segoe UI Semibold', 15)
}

$pathLabel = New-Object System.Windows.Forms.Label -Property @{
    Location     = New-Object System.Drawing.Point(20, 44)
    Size         = New-Object System.Drawing.Size(680, 20)
    Text         = 'Locating ollama.exe...'
    ForeColor    = [System.Drawing.Color]::DimGray
    AutoEllipsis = $true
}

$serviceGroup = New-Object System.Windows.Forms.GroupBox -Property @{
    Location = New-Object System.Drawing.Point(18, 70)
    Size     = New-Object System.Drawing.Size(684, 92)
    Text     = 'Service'
}

$statusCaption = New-Object System.Windows.Forms.Label -Property @{
    Location = New-Object System.Drawing.Point(16, 28)
    Size     = New-Object System.Drawing.Size(55, 25)
    Text     = 'Status:'
}

$statusLabel = New-Object System.Windows.Forms.Label -Property @{
    Location  = New-Object System.Drawing.Point(72, 27)
    Size      = New-Object System.Drawing.Size(145, 25)
    Text      = 'Checking...'
    Font      = New-Object System.Drawing.Font('Segoe UI Semibold', 9)
    ForeColor = [System.Drawing.Color]::DimGray
}

$startButton = New-Object System.Windows.Forms.Button -Property @{
    Location = New-Object System.Drawing.Point(300, 25)
    Size     = New-Object System.Drawing.Size(112, 32)
    Text     = 'Start service'
}

$stopButton = New-Object System.Windows.Forms.Button -Property @{
    Location = New-Object System.Drawing.Point(422, 25)
    Size     = New-Object System.Drawing.Size(112, 32)
    Text     = 'Stop all'
}

$refreshButton = New-Object System.Windows.Forms.Button -Property @{
    Location = New-Object System.Drawing.Point(544, 25)
    Size     = New-Object System.Drawing.Size(112, 32)
    Text     = 'Refresh'
}

$serviceGroup.Controls.AddRange(@($statusCaption, $statusLabel, $startButton, $stopButton, $refreshButton))

$localGroup = New-Object System.Windows.Forms.GroupBox -Property @{
    Location = New-Object System.Drawing.Point(18, 172)
    Size     = New-Object System.Drawing.Size(684, 112)
    Text     = 'Local models'
}

$localModelLabel = New-Object System.Windows.Forms.Label -Property @{
    Location = New-Object System.Drawing.Point(16, 30)
    Size     = New-Object System.Drawing.Size(105, 24)
    Text     = 'Select a model:'
}

$localModelCombo = New-Object System.Windows.Forms.ComboBox -Property @{
    Location      = New-Object System.Drawing.Point(120, 27)
    Size          = New-Object System.Drawing.Size(400, 25)
    DropDownStyle = 'DropDownList'
}

$loadButton = New-Object System.Windows.Forms.Button -Property @{
    Location = New-Object System.Drawing.Point(532, 25)
    Size     = New-Object System.Drawing.Size(124, 32)
    Text     = 'Load model'
}

$localHintLabel = New-Object System.Windows.Forms.Label -Property @{
    Location  = New-Object System.Drawing.Point(18, 68)
    Size      = New-Object System.Drawing.Size(638, 22)
    Text      = 'Loaded models remain in memory until unloaded or the service is stopped.'
    ForeColor = [System.Drawing.Color]::DimGray
}

$localGroup.Controls.AddRange(@($localModelLabel, $localModelCombo, $loadButton, $localHintLabel))

$runningGroup = New-Object System.Windows.Forms.GroupBox -Property @{
    Location = New-Object System.Drawing.Point(18, 294)
    Size     = New-Object System.Drawing.Size(684, 132)
    Text     = 'Loaded models'
}

$runningModelList = New-Object System.Windows.Forms.ListBox -Property @{
    Location      = New-Object System.Drawing.Point(18, 26)
    Size          = New-Object System.Drawing.Size(502, 84)
    SelectionMode = 'One'
}

$unloadButton = New-Object System.Windows.Forms.Button -Property @{
    Location = New-Object System.Drawing.Point(532, 26)
    Size     = New-Object System.Drawing.Size(124, 32)
    Text     = 'Unload model'
}

$runningRefreshButton = New-Object System.Windows.Forms.Button -Property @{
    Location = New-Object System.Drawing.Point(532, 68)
    Size     = New-Object System.Drawing.Size(124, 32)
    Text     = 'Refresh list'
}

$runningGroup.Controls.AddRange(@($runningModelList, $unloadButton, $runningRefreshButton))

$logLabel = New-Object System.Windows.Forms.Label -Property @{
    Location = New-Object System.Drawing.Point(20, 438)
    Size     = New-Object System.Drawing.Size(100, 20)
    Text     = 'Activity log'
}

$logTextBox = New-Object System.Windows.Forms.TextBox -Property @{
    Location   = New-Object System.Drawing.Point(18, 460)
    Size       = New-Object System.Drawing.Size(684, 82)
    Multiline  = $true
    ReadOnly   = $true
    ScrollBars = 'Vertical'
    WordWrap   = $true
    BackColor  = [System.Drawing.Color]::White
}

$closeButton = New-Object System.Windows.Forms.Button -Property @{
    Location = New-Object System.Drawing.Point(590, 548)
    Size     = New-Object System.Drawing.Size(112, 28)
    Text     = 'Close window'
}

$form.Controls.AddRange(@(
    $titleLabel,
    $pathLabel,
    $serviceGroup,
    $localGroup,
    $runningGroup,
    $logLabel,
    $logTextBox,
    $closeButton
))

function Write-ActivityLog {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string]$Message
    )

    $timestamp = Get-Date -Format 'HH:mm:ss'
    $logTextBox.AppendText("[$timestamp] $Message`r`n")
    $logTextBox.SelectionStart = $logTextBox.TextLength
    $logTextBox.ScrollToCaret()
}

function Set-ServiceStatusDisplay {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [bool]$Running
    )

    $script:ServerRunning = $Running
    if ($Running) {
        $statusLabel.Text = 'Running'
        $statusLabel.ForeColor = [System.Drawing.Color]::ForestGreen
    }
    else {
        $statusLabel.Text = 'Stopped'
        $statusLabel.ForeColor = [System.Drawing.Color]::Firebrick
    }
}

function Update-ControlState {
    $available = $null -ne $script:OllamaExecutable
    $canUseServer = $available -and $script:ServerRunning -and -not $script:IsBusy

    $startButton.Enabled = $available -and -not $script:ServerRunning -and -not $script:IsBusy
    $stopButton.Enabled = $available -and -not $script:IsBusy
    $refreshButton.Enabled = -not $script:IsBusy
    $localModelCombo.Enabled = $canUseServer
    $loadButton.Enabled = $canUseServer -and $null -ne $localModelCombo.SelectedItem
    $runningModelList.Enabled = $canUseServer
    $unloadButton.Enabled = $canUseServer -and $null -ne $runningModelList.SelectedItem
    $runningRefreshButton.Enabled = $canUseServer
    $closeButton.Enabled = -not $script:IsBusy
}

function Set-UiBusy {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [bool]$Busy
    )

    $script:IsBusy = $Busy
    $form.UseWaitCursor = $Busy
    Update-ControlState
    [System.Windows.Forms.Application]::DoEvents()
}

function Show-OperationError {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$Message
    )

    Write-ActivityLog -Message "ERROR: $Message"
    $null = [System.Windows.Forms.MessageBox]::Show(
        $form,
        $Message,
        'Ollama Manager',
        [System.Windows.Forms.MessageBoxButtons]::OK,
        [System.Windows.Forms.MessageBoxIcon]::Error
    )
}

function Clear-ModelLists {
    $localModelCombo.Items.Clear()
    $runningModelList.Items.Clear()
}

function Refresh-ModelLists {
    if (-not (Test-OllamaServer)) {
        Set-ServiceStatusDisplay -Running $false
        Clear-ModelLists
        Update-ControlState
        return
    }

    Set-ServiceStatusDisplay -Running $true

    $selectedLocal = if ($null -ne $localModelCombo.SelectedItem) {
        [string]$localModelCombo.SelectedItem
    }
    else {
        $null
    }

    $localModels = @(Get-LocalOllamaModels)
    $localModelCombo.BeginUpdate()
    try {
        $localModelCombo.Items.Clear()
        foreach ($model in $localModels) {
            $null = $localModelCombo.Items.Add($model)
        }
    }
    finally {
        $localModelCombo.EndUpdate()
    }

    if ($selectedLocal -and $localModelCombo.Items.Contains($selectedLocal)) {
        $localModelCombo.SelectedItem = $selectedLocal
    }
    elseif ($localModelCombo.Items.Count -gt 0) {
        $localModelCombo.SelectedIndex = 0
    }

    $selectedRunning = if ($null -ne $runningModelList.SelectedItem) {
        [string]$runningModelList.SelectedItem
    }
    else {
        $null
    }

    $runningModels = @(Get-RunningOllamaModels)
    $runningModelList.BeginUpdate()
    try {
        $runningModelList.Items.Clear()
        foreach ($model in $runningModels) {
            $null = $runningModelList.Items.Add($model)
        }
    }
    finally {
        $runningModelList.EndUpdate()
    }

    if ($selectedRunning -and $runningModelList.Items.Contains($selectedRunning)) {
        $runningModelList.SelectedItem = $selectedRunning
    }

    Update-ControlState
}

function Refresh-AllState {
    $running = Test-OllamaServer
    Set-ServiceStatusDisplay -Running $running

    if ($running) {
        Refresh-ModelLists
    }
    else {
        Clear-ModelLists
        Update-ControlState
    }
}

$startButton.Add_Click({
    Set-UiBusy -Busy $true
    try {
        Write-ActivityLog -Message 'Starting Ollama service...'
        Start-OllamaServer
        Write-ActivityLog -Message 'Ollama service is ready.'
        Refresh-ModelLists
    }
    catch {
        Set-ServiceStatusDisplay -Running (Test-OllamaServer)
        Show-OperationError -Message (Get-ErrorMessage -ErrorRecord $_)
    }
    finally {
        Set-UiBusy -Busy $false
    }
})

$stopButton.Add_Click({
    $answer = [System.Windows.Forms.MessageBox]::Show(
        $form,
        'Stop every Ollama process, including the desktop app and all loaded models?',
        'Confirm stop',
        [System.Windows.Forms.MessageBoxButtons]::YesNo,
        [System.Windows.Forms.MessageBoxIcon]::Warning
    )
    if ($answer -ne [System.Windows.Forms.DialogResult]::Yes) {
        return
    }

    Set-UiBusy -Busy $true
    try {
        $count = Stop-AllOllamaProcesses
        Start-Sleep -Milliseconds 300
        Set-ServiceStatusDisplay -Running $false
        Clear-ModelLists
        Write-ActivityLog -Message "Stopped $count Ollama process(es)."
    }
    catch {
        Set-ServiceStatusDisplay -Running (Test-OllamaServer)
        Show-OperationError -Message (Get-ErrorMessage -ErrorRecord $_)
    }
    finally {
        Set-UiBusy -Busy $false
    }
})

$refreshButton.Add_Click({
    Set-UiBusy -Busy $true
    try {
        Refresh-AllState
        if ($script:ServerRunning) {
            Write-ActivityLog -Message 'Service and model lists refreshed.'
        }
        else {
            Write-ActivityLog -Message 'Ollama service is not running.'
        }
    }
    catch {
        Show-OperationError -Message (Get-ErrorMessage -ErrorRecord $_)
    }
    finally {
        Set-UiBusy -Busy $false
    }
})

$loadButton.Add_Click({
    if ($null -eq $localModelCombo.SelectedItem) {
        return
    }

    $model = [string]$localModelCombo.SelectedItem
    Set-UiBusy -Busy $true
    try {
        Write-ActivityLog -Message "Loading model '$model'..."
        Set-OllamaModelLoaded -Model $model -Loaded $true
        Refresh-ModelLists
        Write-ActivityLog -Message "Model '$model' is loaded and pinned in memory."
    }
    catch {
        Show-OperationError -Message (Get-ErrorMessage -ErrorRecord $_)
    }
    finally {
        Set-UiBusy -Busy $false
    }
})

$unloadButton.Add_Click({
    if ($null -eq $runningModelList.SelectedItem) {
        return
    }

    $model = [string]$runningModelList.SelectedItem
    Set-UiBusy -Busy $true
    try {
        Write-ActivityLog -Message "Unloading model '$model'..."
        Set-OllamaModelLoaded -Model $model -Loaded $false
        Refresh-ModelLists
        Write-ActivityLog -Message "Model '$model' was unloaded."
    }
    catch {
        Show-OperationError -Message (Get-ErrorMessage -ErrorRecord $_)
    }
    finally {
        Set-UiBusy -Busy $false
    }
})

$runningRefreshButton.Add_Click({
    Set-UiBusy -Busy $true
    try {
        Refresh-ModelLists
        Write-ActivityLog -Message 'Loaded model list refreshed.'
    }
    catch {
        Show-OperationError -Message (Get-ErrorMessage -ErrorRecord $_)
    }
    finally {
        Set-UiBusy -Busy $false
    }
})

$localModelCombo.Add_SelectedIndexChanged({ Update-ControlState })
$runningModelList.Add_SelectedIndexChanged({ Update-ControlState })
$closeButton.Add_Click({ $form.Close() })

$statusTimer = New-Object System.Windows.Forms.Timer -Property @{
    Interval = 3000
}
$statusTimer.Add_Tick({
    if ($script:IsBusy) {
        return
    }

    $running = Test-OllamaServer
    if ($running -ne $script:ServerRunning) {
        Set-ServiceStatusDisplay -Running $running
        if ($running) {
            try {
                Refresh-ModelLists
                Write-ActivityLog -Message 'Ollama service became available.'
            }
            catch {
                Show-OperationError -Message (Get-ErrorMessage -ErrorRecord $_)
            }
        }
        else {
            Clear-ModelLists
            Write-ActivityLog -Message 'Ollama service stopped.'
        }
        Update-ControlState
    }
})

$form.Add_Shown({
    $script:OllamaExecutable = Get-OllamaExecutable
    if ($script:OllamaExecutable) {
        $pathLabel.Text = "Executable: $($script:OllamaExecutable)"
        Write-ActivityLog -Message "Found ollama.exe at '$($script:OllamaExecutable)'."
    }
    else {
        $pathLabel.Text = 'ollama.exe was not found.'
        Write-ActivityLog -Message 'ERROR: ollama.exe was not found. Install Ollama or add it to PATH.'
    }

    try {
        Refresh-AllState
        if ($script:ServerRunning) {
            Write-ActivityLog -Message 'Ollama service is running.'
        }
        else {
            Write-ActivityLog -Message 'Ollama service is stopped.'
        }
    }
    catch {
        Show-OperationError -Message (Get-ErrorMessage -ErrorRecord $_)
    }

    $statusTimer.Start()
})

$form.Add_FormClosed({
    $statusTimer.Stop()
    $statusTimer.Dispose()
})

Update-ControlState
$null = $form.ShowDialog()
$form.Dispose()
