param([switch]$SmokeTest)
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
[Windows.Forms.Application]::EnableVisualStyles()

function Convert-VideoLink([string]$Value) {
    $match = [regex]::Match($Value, 'https?://[^\s<>，。！？；)）\]】]+', 'IgnoreCase')
    $uri = $null
    if (!$match.Success -or ![Uri]::TryCreate($match.Value, 'Absolute', [ref]$uri) -or $uri.UserInfo -or !$uri.IsDefaultPort) {
        throw '请粘贴完整的 B 站视频链接。'
    }
    if ($uri.Host -in @('b23.tv', 'bili2233.cn') -and $uri.AbsolutePath -cmatch '^/[a-zA-Z0-9]+/?$') {
        return "https://$($uri.Host)$($uri.AbsolutePath)"
    }
    if ($uri.Host -in @('www.bilibili.com', 'm.bilibili.com', 'bilibili.com') -and
        $uri.AbsolutePath -cmatch '^/video/(BV[a-zA-Z0-9]+|av[0-9]+)/?$') {
        $page = '1'
        if ($uri.Query -match '(?:^\?|&)p=([1-9][0-9]{0,5})(?:&|$)') { $page = $Matches[1] }
        return "https://www.bilibili.com$($uri.AbsolutePath)?p=$page"
    }
    throw '请输入 B 站公开视频链接，支持 BV、av 和 b23.tv 分享链接。'
}

$form = New-Object Windows.Forms.Form
$form.Text = 'B 站视频转文字'
$form.ClientSize = [Drawing.Size]::new(740, 540)
$form.MinimumSize = [Drawing.Size]::new(640, 460)
$form.StartPosition = 'CenterScreen'
$form.Font = [Drawing.Font]::new('Microsoft YaHei UI', 10)
$form.BackColor = [Drawing.Color]::FromArgb(248, 250, 252)
$form.ForeColor = [Drawing.Color]::FromArgb(25, 40, 57)

function Add-Control($Type, $Text, $X, $Y, $Width, $Height) {
    $control = New-Object "Windows.Forms.$Type"
    $control.Text = $Text
    $control.Location = [Drawing.Point]::new($X, $Y)
    $control.Size = [Drawing.Size]::new($Width, $Height)
    $form.Controls.Add($control)
    return $control
}

$heading = Add-Control Label 'B 站视频转文字' 24 20 500 42
$heading.Font = [Drawing.Font]::new('Microsoft YaHei UI', [single]20, [Drawing.FontStyle]::Bold)
$null = Add-Control Label '粘贴公开视频链接，使用本机显卡生成文字稿和字幕。' 26 66 600 28
$null = Add-Control Label '视频链接' 26 109 90 23
$link = Add-Control TextBox '' 26 134 688 32
$link.Anchor = 'Top, Left, Right'
$link.AccessibleName = '视频链接'
$language = Add-Control ComboBox '' 26 176 105 32
$language.DropDownStyle = 'DropDownList'
$language.AccessibleName = '视频语言'
$language.Items.AddRange(@('自动识别', '中文', '英语', '日语'))
$language.SelectedIndex = 0
$modelOptions = @(
    @{ Id = 'base'; Label = 'Base · 快速' }
    @{ Id = 'small'; Label = 'Small · 均衡' }
    @{ Id = 'large-v3-turbo'; Label = 'Large V3 Turbo · 精细' }
)
$model = Add-Control ComboBox '' 142 176 185 32
$model.DropDownStyle = 'DropDownList'
$model.AccessibleName = '识别模型'
$model.Items.AddRange([object[]]@($modelOptions | ForEach-Object { $_.Label }))
$model.SelectedIndex = 0
$start = Add-Control Button '开始转写' 339 173 100 34
$start.FlatStyle = 'Flat'
$start.FlatAppearance.BorderSize = 0
$start.BackColor = [Drawing.Color]::FromArgb(0, 107, 153)
$start.ForeColor = [Drawing.Color]::White
$form.AcceptButton = $start
$openFile = Add-Control Button '转写本地文件' 451 173 135 34
$status = Add-Control Label '首次启动转写时会下载模型和所需组件。' 26 221 688 46
$status.Anchor = 'Top, Left, Right'
$output = Add-Control TextBox '' 26 274 688 193
$output.Multiline = $true
$output.ReadOnly = $true
$output.ScrollBars = 'Vertical'
$output.BackColor = [Drawing.Color]::White
$output.AccessibleName = '文字稿'
$output.Anchor = 'Top, Bottom, Left, Right'
$copy = Add-Control Button '复制文字' 26 484 105 32
$txt = Add-Control Button '保存 TXT' 143 484 105 32
$srt = Add-Control Button '保存 SRT' 260 484 105 32
foreach ($button in @($copy, $txt, $srt)) {
    $button.Anchor = 'Bottom, Left'
    $button.Enabled = $false
}

$state = @{ Process = $null; JobFolder = $null }
$timer = New-Object Windows.Forms.Timer
$timer.Interval = 350

function Clear-Job {
    if ($state.JobFolder) {
        Get-ChildItem -LiteralPath $state.JobFolder -File -ErrorAction SilentlyContinue |
            Remove-Item -Force -ErrorAction SilentlyContinue
        Remove-Item -LiteralPath $state.JobFolder -ErrorAction SilentlyContinue
        $state.JobFolder = $null
    }
}

function Start-Transcription([string]$LocalFile) {
    try {
        $code = @('auto', 'zh', 'en', 'ja')[$language.SelectedIndex]
        $inputData = @{ language = $code; model = $modelOptions[$model.SelectedIndex].Id }
        if ($LocalFile) {
            $inputData.file = $LocalFile
        } else {
            $inputData.url = Convert-VideoLink $link.Text
        }
        Clear-Job
        $state.JobFolder = Join-Path ([IO.Path]::GetTempPath()) ('BiliTranscript-' + [guid]::NewGuid())
        New-Item -ItemType Directory -Path $state.JobFolder | Out-Null
        $inputJson = ConvertTo-Json $inputData -Compress
        [IO.File]::WriteAllText((Join-Path $state.JobFolder 'input.json'), $inputJson)
        foreach ($control in @($start, $openFile, $link, $language, $model, $copy, $txt, $srt)) { $control.Enabled = $false }
        $output.Clear()
        $status.Text = '正在准备转写…'
        $scriptPath = Join-Path $PSScriptRoot 'Worker.ps1'
        $state.Process = Start-Process -FilePath 'powershell.exe' -WindowStyle Hidden -PassThru -ArgumentList @(
            '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', ('"' + $scriptPath + '"'),
            '-JobFolder', ('"' + $state.JobFolder + '"')
        )
        $timer.Start()
    } catch {
        $status.Text = $_.Exception.Message
        foreach ($control in @($start, $openFile, $link, $language, $model)) { $control.Enabled = $true }
    }
}

$start.Add_Click({ Start-Transcription })
$openFile.Add_Click({
    $dialog = New-Object Windows.Forms.OpenFileDialog
    try {
        $dialog.Filter = '音视频文件|*.mp4;*.mkv;*.webm;*.mov;*.mp3;*.wav;*.m4a;*.flac;*.aac;*.ogg|所有文件|*.*'
        if ($dialog.ShowDialog($form) -eq 'OK') { Start-Transcription $dialog.FileName }
    } finally {
        $dialog.Dispose()
    }
})

$timer.Add_Tick({
    $statusFile = Join-Path $state.JobFolder 'status.txt'
    if (Test-Path -LiteralPath $statusFile) {
        try {
            $message = [IO.File]::ReadAllText($statusFile)
            if (!$state.Process.HasExited -and $message -match '正在获取 B 站视频音频|正在尝试用更小的数据段续传') {
                $partial = Get-ChildItem -LiteralPath $state.JobFolder -Filter 'source.*.part' -File |
                    Select-Object -First 1
                if ($partial -and $partial.Length -gt 0) {
                    $message += (' 已下载 {0:N1} MB' -f ($partial.Length / 1MB))
                }
            }
            $status.Text = $message
        } catch [IO.IOException] {}
    }
    if (!$state.Process.HasExited) { return }
    $timer.Stop()
    foreach ($control in @($start, $openFile, $link, $language, $model)) { $control.Enabled = $true }
    if ($state.Process.ExitCode -ne 0) {
        if (!(Test-Path -LiteralPath $statusFile)) { $status.Text = '转写组件启动失败。' }
        return
    }
    $output.Text = [IO.File]::ReadAllText((Join-Path $state.JobFolder 'transcript.txt')).Trim()
    if (!$output.Text) {
        $status.Text = '转写完成，未检测到可识别的语音。'
        return
    }
    foreach ($button in @($copy, $txt, $srt)) { $button.Enabled = $true }
})

function Save-Output([string]$Extension, [string]$Filter) {
    $dialog = New-Object Windows.Forms.SaveFileDialog
    try {
        $dialog.Filter = $Filter
        $dialog.DefaultExt = $Extension
        $dialog.FileName = "transcript.$Extension"
        if ($dialog.ShowDialog($form) -eq 'OK') {
            Copy-Item -LiteralPath (Join-Path $state.JobFolder "transcript.$Extension") -Destination $dialog.FileName -Force
        }
    } catch {
        $status.Text = $_.Exception.Message
    } finally {
        $dialog.Dispose()
    }
}

$copy.Add_Click({
    [Windows.Forms.Clipboard]::SetText($output.Text)
    $status.Text = '文字已复制。'
})
$txt.Add_Click({ Save-Output 'txt' '文字稿 (*.txt)|*.txt' })
$srt.Add_Click({ Save-Output 'srt' '字幕 (*.srt)|*.srt' })
$form.Add_FormClosing({
    param($sender, $eventArgs)
    if ($timer.Enabled) {
        $eventArgs.Cancel = $true
        return
    }
    Clear-Job
})

if ($SmokeTest) {
    if ((Convert-VideoLink '分享 https://m.bilibili.com/video/BV1GJ411x7h7?p=2') -ne 'https://www.bilibili.com/video/BV1GJ411x7h7?p=2') {
        throw '分 P 链接测试失败。'
    }
    if ((Convert-VideoLink 'https://b23.tv/AbC2') -ne 'https://b23.tv/AbC2') { throw '短链接测试失败。' }
    $form.Dispose()
    Write-Output 'Desktop UI and URL smoke test passed'
    exit
}
[void]$form.ShowDialog()
