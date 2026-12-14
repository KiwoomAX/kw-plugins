# 전역 CLAUDE.md 에서 블록 밖에 직접 쓴 원문을 지운다. 지운 줄은 두 곳에 남긴다.
#   - 시각을 붙인 백업(고치기 전 파일 전체)
#   - 옮길내용 폴더의 시각 이름 파일(지운 줄만). 클로드가 읽고 전역 메모리로 옮긴다.
# 잠금은 잡지 않는다. 동기화 스크립트가 잠금 안에서 이 파일을 dot-source 해 함수를 호출한다.
#
# 단독 실행(미리보기만 한다. 실제로 지우려면 -Apply):
#   pwsh -File claude-md-clean.ps1 [-Apply]

[Console]::OutputEncoding = New-Object System.Text.UTF8Encoding($false)

. (Join-Path $PSScriptRoot 'claude-md-rules.ps1')

# 결과 줄을 돌려준다. -WhatIfOnly 이면 파일과 폴더를 만들거나 고치지 않는다.
function Invoke-ClaudeMdClean {
    param(
        [Parameter(Mandatory)][string]$Target,
        [Parameter(Mandatory)][string]$BackupDir,
        [Parameter(Mandatory)][string]$MoveDir,
        [switch]$WhatIfOnly,
        [datetime]$Now = (Get-Date)
    )

    $utf8 = New-Object System.Text.UTF8Encoding($false)
    $result = New-Object System.Collections.Generic.List[string]
    if (-not (Test-Path -LiteralPath $Target -PathType Leaf)) { return [string[]]@() }

    # 줄마다 UTF-8 또는 CP949 로 읽는다. 덧붙인 CP949 줄의 한글이 옮길내용 파일에서 깨지지 않게 한다.
    $text = Read-ClaudeMdText $Target
    $verdict = Get-ClaudeMdVerdict $text

    # 지우지 않고 남기는 것은 지울 줄이 없어도 알린다.
    foreach ($l in $verdict.LooseImports) {
        [void]$result.Add("CLAUDE.md 의 표시 줄 없는 @import 줄은 그대로 두었습니다: $l")
    }
    foreach ($n in $verdict.DirtyBlocks) {
        [void]$result.Add("CLAUDE.md 의 $n 블록 안에 원문이 있어 그대로 두었습니다. 그 플러그인에서 고칠 문제입니다.")
    }

    $count = $verdict.Removed.Count
    if ($count -gt 0) {
        $now = $Now
        $stamp = $now.ToString('yyyyMMdd-HHmmss')
        # 같은 시각에 다시 실행해도 앞서 남긴 파일을 덮어쓰지 않는다. 둘 다 비어 있는 번호를 고른다.
        $suffix = ''
        $n = 1
        while ((Test-Path -LiteralPath (Join-Path $MoveDir "$stamp$suffix.md")) -or
               (Test-Path -LiteralPath (Join-Path $BackupDir "CLAUDE.md.$stamp$suffix.bak"))) {
            $n++
            $suffix = "-$n"
        }
        $movePath = Join-Path $MoveDir "$stamp$suffix.md"
        $backupPath = Join-Path $BackupDir "CLAUDE.md.$stamp$suffix.bak"

        if ($WhatIfOnly) {
            [void]$result.Insert(0, "[미리보기] 전역 CLAUDE.md 에서 직접 쓴 내용 ${count}줄을 지울 예정입니다.")
        }
        else {
            New-Item -ItemType Directory -Force -Path $BackupDir | Out-Null
            New-Item -ItemType Directory -Force -Path $MoveDir | Out-Null
            Copy-Item -LiteralPath $Target -Destination $backupPath -Force

            $nl = $verdict.NewLine
            $moveText = "<!-- $Target 에서 $($now.ToString('yyyy-MM-dd HH:mm:ss')) 에 지운 원문 -->" + $nl + $nl +
                (($verdict.Removed -join $nl) + $nl)
            [System.IO.File]::WriteAllText($movePath, $moveText, $utf8)
            [System.IO.File]::WriteAllText($Target, $verdict.Kept, $utf8)

            # 쓴 뒤에도 지울 줄이 남아 있으면 조용히 넘기지 않는다. 백업으로 되돌릴 수 있다.
            $after = Get-ClaudeMdVerdict (Read-ClaudeMdText $Target)
            if ($after.Removed.Count -ne 0) {
                throw "CLAUDE.md 를 정리한 뒤에도 지울 줄이 $($after.Removed.Count)줄 남았습니다 (백업: $backupPath)"
            }

            [void]$result.Insert(0, "전역 CLAUDE.md 에서 직접 쓴 내용 ${count}줄을 지웠습니다. 클로드가 전역 메모리로 옮깁니다. 지운 내용: $movePath")
        }
    }
    return [string[]]@($result)
}

# 단독 실행. dot-source 로 불러올 때는 실행하지 않는다.
if ($MyInvocation.InvocationName -ne '.') {
    $claudeDir = Join-Path $env:USERPROFILE '.claude'
    $apply = $args -contains '-Apply'
    $lines = Invoke-ClaudeMdClean `
        -Target (Join-Path $claudeDir 'CLAUDE.md') `
        -BackupDir (Join-Path $claudeDir 'kw-control-tower-backups') `
        -MoveDir (Join-Path $claudeDir 'global-memory\_옮길내용') `
        -WhatIfOnly:(-not $apply)
    $lines | ForEach-Object { Write-Host $_ }
    if (-not $apply) { Write-Host '미리보기만 했습니다. 실제로 지우려면 -Apply 를 붙이십시오.' }
}
