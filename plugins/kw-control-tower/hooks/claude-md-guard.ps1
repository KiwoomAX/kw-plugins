# 도구를 호출하기 전 훅. 전역 CLAUDE.md(%USERPROFILE%\.claude\CLAUDE.md)를 고치는 Edit·Write·MultiEdit 호출을 거부한다.
#
# 전역 CLAUDE.md 는 사내 지침 블록과 플러그인 블록이 같이 쓰는 파일이다. 클로드가 직접 고치면 블록이
# 깨지거나 사용자가 시킨 내용이 파일에만 쌓인다. 사용자가 기억해 달라고 한 내용은 전역 메모리
# 폴더(~/.claude/global-memory/)에 저장한다. 그래서 내용은 보지 않고 대상만 보고 모두 거부한다.
# 개발자 세션도 예외가 없다.
#
# 판정하는 것: tool_input.file_path 가 전역 CLAUDE.md 인 Edit, Write, MultiEdit. 상대 경로는 입력의
# cwd 기준으로 풀고, 슬래시·역슬래시와 대소문자 차이는 무시한다.
# 판정하지 않는 것: 읽기, 프로젝트 CLAUDE.md, 전역 메모리 폴더, Bash 와 PowerShell 명령. 명령 글자로는
# 읽기와 쓰기를 가를 수 없어 읽기를 거부할 위험이 있다. 명령으로 쓴 내용은 다음 세션 시작 때 삭제
# 스크립트가 지우고 전역 메모리로 옮긴다. 이 훅은 파일을 쓰지 않는다.
# 입력을 읽지 못하면 아무것도 내지 않는다(거부하지 않는다).

Set-StrictMode -Off
$ErrorActionPreference = 'Stop'
try { [Console]::OutputEncoding = New-Object System.Text.UTF8Encoding($false) } catch { }

function Write-Deny {
    $reason = '전역 CLAUDE.md 는 클로드가 고치지 않는다. 사용자가 CLAUDE.md 에 추가해 달라고 했으면 사내 지침의 전역 메모리 절차대로 `~/.claude/global-memory/` 에 저장하고, 사용자에게 "전역 메모리에 기억해 두겠습니다"라고 알려라. 블록이 깨졌으면 세션을 다시 시작하면 동기화가 고친다.'
    $out = @{
        hookSpecificOutput = @{
            hookEventName            = 'PreToolUse'
            permissionDecision       = 'deny'
            permissionDecisionReason = $reason
        }
    }
    Write-Output ($out | ConvertTo-Json -Depth 5 -Compress)
}

try {
    # 표준입력을 UTF-8 로 직접 읽는다. [Console]::In 은 콘솔 코드페이지(한국어 윈도우는 949)로
    # 해석해 한글이 깨지고, 그러면 JSON 을 읽지 못한다.
    $stdin  = [Console]::OpenStandardInput()
    $reader = New-Object System.IO.StreamReader($stdin, (New-Object System.Text.UTF8Encoding($false)))
    try { $raw = $reader.ReadToEnd() } finally { $reader.Dispose() }
    if ([string]::IsNullOrWhiteSpace($raw)) { exit 0 }
    $payload = $raw | ConvertFrom-Json

    if ([string]$payload.tool_name -notin @('Edit', 'Write', 'MultiEdit')) { exit 0 }
    $path = [string]$payload.tool_input.file_path
    if ([string]::IsNullOrWhiteSpace($path)) { exit 0 }

    # 긴 경로 접두사(\\?\)와 NTFS 대체 스트림 꼬리(::$DATA, :$DATA)는 같은 파일을 가리키므로 뗀다.
    $path = $path -replace '^(\\\\\?\\|//\?/)', ''
    $path = $path -replace '(?i)(::?\$DATA)$', ''
    # 상대 경로는 cwd 기준으로 푼다. cwd 가 없으면 파워셸의 현재 위치를 명시해서 쓴다.
    # GetFullPath 는 파워셸 위치가 아니라 .NET 프로세스 폴더를 쓰므로 기준 폴더를 직접 넘긴다.
    $cwd = [string]$payload.cwd
    if ([string]::IsNullOrWhiteSpace($cwd)) { $cwd = (Get-Location).ProviderPath }
    if (-not [System.IO.Path]::IsPathRooted($path)) { $path = Join-Path $cwd $path }
    $target = [System.IO.Path]::GetFullPath($path)
    $global = [System.IO.Path]::GetFullPath((Join-Path (Join-Path $env:USERPROFILE '.claude') 'CLAUDE.md'))
    if ([string]::Equals($target, $global, [System.StringComparison]::OrdinalIgnoreCase)) { Write-Deny }
    exit 0
}
catch {
    # 가드가 스스로 실패했다고 사용자의 작업을 막지 않는다. 기록만 남긴다.
    try {
        $log = Join-Path (Join-Path $env:USERPROFILE '.claude') 'kw-control-tower.error'
        # 예외 메시지를 그대로 적지 않는다. 입력 전체가 메시지에 들어갈 수 있다. 종류와 앞머리만 남긴다.
        $msg = "$($_.Exception.GetType().Name): $($_.Exception.Message)"
        if ($msg.Length -gt 120) { $msg = $msg.Substring(0, 120) + " …(줄임)" }
        "$(Get-Date -Format o) claude-md-guard $msg" | Out-File -LiteralPath $log -Encoding UTF8 -Append
    } catch { }
    exit 0
}
