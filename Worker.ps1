param(
    [Parameter(Mandatory = $true)][string]$JobFolder,
    [string]$TestAudio
)
$ErrorActionPreference = 'Stop'
$runtime = Join-Path $PSScriptRoot '.runtime'
$log = Join-Path $JobFolder 'worker.log'

function Set-Status([string]$Message) {
    [IO.File]::WriteAllText((Join-Path $JobFolder 'status.txt'), $Message)
}

function Invoke-Native([string]$Program, [string[]]$Arguments) {
    $ErrorActionPreference = 'Continue'
    $output = & $Program @Arguments 2>&1
    $exitCode = $LASTEXITCODE
    $output | Out-File -LiteralPath $log -Encoding utf8 -Append
    if ($exitCode -ne 0) {
        $detail = ($output | ForEach-Object { [string]$_ } | Where-Object { $_.Trim() } | Select-Object -Last 1)
        $detail = $detail -replace '\x1b\[[0-9;]*[A-Za-z]', ''
        throw "组件运行失败：$([IO.Path]::GetFileName($Program))。$detail"
    }
    return ($output -join [Environment]::NewLine)
}

function Get-Sha256([string]$Path) {
    $stream = [IO.File]::OpenRead($Path)
    try {
        $algorithm = [Security.Cryptography.SHA256]::Create()
        try {
            return [BitConverter]::ToString($algorithm.ComputeHash($stream)).Replace('-', '')
        } finally {
            $algorithm.Dispose()
        }
    } finally {
        $stream.Dispose()
    }
}

function Get-Download([string]$Url, [string]$Target, [string]$Sha256, [switch]$Resume, [long]$ExpectedBytes) {
    if (Test-Path -LiteralPath $Target) { return }
    $partial = "$Target.partial"
    if ($Resume -and $ExpectedBytes -gt 0 -and (Test-Path -LiteralPath $partial)) {
        $partialBytes = (Get-Item -LiteralPath $partial).Length
        if ($partialBytes -ge $ExpectedBytes) {
            if ($partialBytes -eq $ExpectedBytes -and (Get-Sha256 $partial) -eq $Sha256) {
                Move-Item -LiteralPath $partial -Destination $Target -Force
                return
            }
            Remove-Item -LiteralPath $partial -Force
        }
    }
    $download = @('--fail', '--location', '--silent', '--show-error', '--connect-timeout', '20',
        '--output', $partial)
    if ($Resume) {
        for ($attempt = 0; $attempt -lt 3; $attempt++) {
            try {
                $null = Invoke-Native 'curl.exe' ($download + @('--continue-at', '-', '--speed-limit', '1024', '--speed-time', '30', $Url))
                break
            } catch {
                if ($attempt -eq 2) { throw }
            }
        }
    } else {
        $null = Invoke-Native 'curl.exe' ($download + @('--retry', '2', $Url))
    }
    if ($Sha256 -and (Get-Sha256 $partial) -ne $Sha256) {
        if ($Resume) { Remove-Item -LiteralPath $partial -Force }
        throw "下载文件校验失败：$([IO.Path]::GetFileName($Target))。"
    }
    Move-Item -LiteralPath $partial -Destination $Target -Force
}

function Find-Whisper {
    $path = Join-Path $runtime 'whisper\whisper-server.exe'
    if (Test-Path -LiteralPath $path) { return $path }
}

function Invoke-Whisper($Engine, $ModelFile, $Audio, $Language, $Result) {
    $listener = [Net.Sockets.TcpListener]::new([Net.IPAddress]::Loopback, 0)
    try {
        $listener.Start()
        $port = $listener.LocalEndpoint.Port
    } finally {
        $listener.Stop()
    }
    $route = '/transcribe-' + [guid]::NewGuid().ToString('N')
    $stderr = Join-Path $JobFolder 'whisper.log'
    $server = Start-Process -FilePath $Engine -WorkingDirectory $runtime -WindowStyle Hidden -PassThru `
        -RedirectStandardError $stderr -RedirectStandardOutput (Join-Path $JobFolder 'whisper.stdout') `
        -ArgumentList @('-m', $ModelFile, '--host', '127.0.0.1', '--port', $port, '--inference-path', $route, '-nfa')
    try {
        $ready = $false
        for ($attempt = 0; $attempt -lt 160; $attempt++) {
            if ($server.HasExited) { break }
            $reader = [IO.StreamReader]::new([IO.File]::Open($stderr, 'Open', 'Read', 'ReadWrite'))
            try { $gpuLog = $reader.ReadToEnd() } finally { $reader.Dispose() }
            if ($gpuLog -match '(?im)using\s+Vulkan\d*\s+backend') {
                $connection = [Net.Sockets.TcpClient]::new()
                try {
                    $connection.Connect([Net.IPAddress]::Loopback, $port)
                    $ready = $true
                    break
                } catch [Net.Sockets.SocketException] {
                    Start-Sleep -Milliseconds 150
                } finally {
                    $connection.Dispose()
                }
            } else {
                Start-Sleep -Milliseconds 250
            }
        }
        if (!$ready) {
            throw 'Whisper Vulkan 显卡引擎启动失败。请检查显卡驱动和模型下载。'
        }
        $null = Invoke-Native 'curl.exe' @('--fail', '--silent', '--show-error', '--noproxy', '*',
            '--output', "$Result.srt", '--form', ('file=@"' + $Audio + '"'), '--form', "language=$Language",
            '--form', 'response_format=srt', "http://127.0.0.1:$port$route")
    } finally {
        if (!$server.HasExited) { $server.Kill() }
        $server.WaitForExit()
        $server.Dispose()
    }
    $subtitle = [IO.File]::ReadAllText("$Result.srt")
    $lines = foreach ($cue in ($subtitle -split '\r?\n\s*\r?\n')) {
        if ($cue -match '(?s)^\s*\d+\r?\n[^\n]+ --> [^\n]+\r?\n(.*)') {
            $Matches[1].Trim()
        }
    }
    [IO.File]::WriteAllText("$Result.txt", ($lines -join [Environment]::NewLine), [Text.UTF8Encoding]::new($true))
}

$runtimeLock = $null
try {
    New-Item -ItemType Directory -Path $runtime -Force | Out-Null
    try {
        $runtimeLock = [IO.File]::Open((Join-Path $runtime 'worker.lock'), 'OpenOrCreate', 'ReadWrite', 'None')
    } catch [IO.IOException] {
        throw '另一个转写任务正在使用本机引擎，请等它完成后再试。'
    }
    if ($TestAudio) {
        $audio = $TestAudio
    } else {
        $job = Get-Content -LiteralPath (Join-Path $JobFolder 'input.json') -Encoding UTF8 -Raw | ConvertFrom-Json
        if ($job.file) {
            $sourcePath = (Get-Item -LiteralPath $job.file).FullName
        } else {
            Set-Status '正在准备视频下载组件…'
            $downloader = Join-Path $runtime 'yt-dlp.exe'
            Get-Download 'https://github.com/yt-dlp/yt-dlp/releases/latest/download/yt-dlp.exe' $downloader
            Set-Status '正在获取 B 站视频音频…'
            $sourceTemplate = Join-Path $JobFolder 'source.%(ext)s'
            $infoTemplate = Join-Path $JobFolder 'download.%(ext)s'
            $downloadInfo = Join-Path $JobFolder 'download.info.json'
            $downloadArgs = @('--ignore-config', '--no-playlist', '--playlist-items', '1',
                '--socket-timeout', '15', '--retries', '3', '--no-progress',
                '-f', 'bestaudio/best', '-o', $sourceTemplate)
            $videoArgs = @('--write-info-json', '--no-write-playlist-metafiles',
                '-o', "infojson:$infoTemplate", '--', $job.url)
            try {
                $null = Invoke-Native $downloader ($downloadArgs + @('--http-chunk-size', '1M') + $videoArgs)
            } catch {
                if ($_.Exception.Message -notmatch 'HTTP Error (5\d\d|429)|UNEXPECTED_EOF|timed?\s*out|connection (reset|aborted|refused)') { throw }
                Set-Status '音频下载连接中断，正在尝试用更小的数据段续传…'
                try {
                    $resumeArgs = $downloadArgs + @('--http-chunk-size', '256K')
                    if (Test-Path -LiteralPath $downloadInfo) {
                        $null = Invoke-Native $downloader ($resumeArgs + @('--load-info-json', $downloadInfo))
                    } else {
                        Start-Sleep -Seconds 2
                        $null = Invoke-Native $downloader ($resumeArgs + $videoArgs)
                    }
                } catch {
                    throw 'B 站连接中断，音频未下载完成。请确认浏览器能播放该视频，稍后重试。'
                }
            }
            $source = @(Get-ChildItem -LiteralPath $JobFolder -Filter 'source.*' -File)
            if ($source.Count -ne 1) { throw '未能获取单个可用的音频文件。' }
            $sourcePath = $source[0].FullName
        }

        Set-Status '正在准备音频转换…'
        $ffmpeg = (Get-Command ffmpeg.exe -ErrorAction SilentlyContinue).Source
        if (!$ffmpeg) {
            $ffmpegRoot = Join-Path $runtime 'ffmpeg'
            $ffmpeg = Get-ChildItem -LiteralPath $ffmpegRoot -Recurse -File -Filter ffmpeg.exe -ErrorAction SilentlyContinue |
                Select-Object -First 1 -ExpandProperty FullName
            if (!$ffmpeg) {
                $ffmpegZip = Join-Path $runtime 'ffmpeg-essentials.zip'
                Get-Download 'https://www.gyan.dev/ffmpeg/builds/ffmpeg-release-essentials.zip' $ffmpegZip
                Expand-Archive -LiteralPath $ffmpegZip -DestinationPath $ffmpegRoot -Force
                $ffmpeg = Get-ChildItem -LiteralPath $ffmpegRoot -Recurse -File -Filter ffmpeg.exe |
                    Select-Object -First 1 -ExpandProperty FullName
            }
        }
        if (!$ffmpeg) { throw '未找到 FFmpeg。' }
        $audio = Join-Path $JobFolder 'audio.wav'
        $null = Invoke-Native $ffmpeg @('-nostdin', '-hide_banner', '-loglevel', 'error', '-y', '-i', $sourcePath, '-vn', '-ac', '1', '-ar', '16000', '-c:a', 'pcm_s16le', $audio)
    }

    Set-Status '正在准备 Vulkan 显卡引擎和 Whisper 模型…'
    $engine = Find-Whisper
    if (!$engine) {
        $engineZip = Join-Path $runtime 'whisper-vulkan-win-x64-v1.9.5.zip'
        Get-Download 'https://github.com/fahrim/whisper-vulkan-win/releases/download/engine-vulkan-b5454-static/whisper-vulkan-win-x64-v1.9.5.zip' $engineZip '105b03c51d38583b333c7f116c5c12e8ce72c443f3a614204425f617e9ecbdde'
        Expand-Archive -LiteralPath $engineZip -DestinationPath (Join-Path $runtime 'whisper') -Force
        $engine = Find-Whisper
    }
    if (!$engine) { throw '未找到 Whisper Vulkan 引擎。' }
    $modelId = if ($TestAudio -or !$job.model) { 'base' } else { [string]$job.model }
    $models = @{
        'base' = @{ File = 'ggml-base.bin'; Bytes = 147951465; Hash = '60ed5bc3dd14eea856493d334349b405782ddcaf0028d4b5df4088345fba2efe' }
        'small' = @{ File = 'ggml-small-q5_1.bin'; Bytes = 190085487; Hash = 'ae85e4a935d7a567bd102fe55afc16bb595bdb618e11b2fc7591bc08120411bb' }
        'large-v3-turbo' = @{ File = 'ggml-large-v3-turbo-q5_0.bin'; Bytes = 574041195; Hash = '394221709cd5ad1f40c46e6031ca61bce88931e6e088c188294c6d5a55ffa7e2' }
    }
    if (!$models.ContainsKey($modelId)) { throw '无法识别所选模型，请在窗口中重新选择。' }
    $model = $models[$modelId]
    $modelPath = Join-Path $runtime $model.File
    if (!(Test-Path -LiteralPath $modelPath)) { Set-Status "首次使用，正在下载 $modelId 模型…" }
    Get-Download "https://huggingface.co/ggerganov/whisper.cpp/resolve/main/$($model.File)?download=true" $modelPath $model.Hash -Resume -ExpectedBytes $model.Bytes
    Set-Status "正在使用本机显卡和 $modelId 模型识别语音…"
    $result = Join-Path $JobFolder 'transcript'
    $language = if ($TestAudio) { 'en' } else { $job.language }
    Invoke-Whisper $engine $model.File $audio $language $result
    if (!(Test-Path -LiteralPath "$result.txt") -or !(Test-Path -LiteralPath "$result.srt")) {
        throw '转写引擎未生成文件。'
    }
    Set-Status '显卡转写完成'
    exit 0
} catch {
    Set-Status $_.Exception.Message
    exit 1
} finally {
    if ($runtimeLock) { $runtimeLock.Dispose() }
}
