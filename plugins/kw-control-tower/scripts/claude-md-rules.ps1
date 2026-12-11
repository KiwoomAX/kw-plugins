# 전역 CLAUDE.md 의 어느 줄을 남기고 어느 줄을 지울지 판정하는 함수 모음이다.
# 동기화 스크립트, 세션 점검 훅, 삭제 스크립트가 함께 쓰므로 `. (Join-Path $PSScriptRoot 'claude-md-rules.ps1')`
# 로 호출한다. 여기 있는 함수는 파일을 읽거나 쓰지 않는다(Get-PendingMoves 는 폴더를 읽기만 한다).
#
# 규칙: 플러그인이 관리하는 시작 표시 줄(# BEGIN 이름)과 끝 표시 줄(# END 이름) 사이의 블록,
# 그리고 블록 밖의 @import 줄만 남긴다. 그 밖의 원문은 지울 줄이다.

[Console]::OutputEncoding = New-Object System.Text.UTF8Encoding($false)

$script:BeginPattern = '^\s*#\s*BEGIN\s+(\S+)'
$script:EndPattern   = '^\s*#\s*END\s+(\S+)'
$script:ImportPattern = '^\s*@\S+'

# 전역 메모리 블록의 세 줄. 동기화가 이 문구로 CLAUDE.md 에 블록을 넣는다.
function Get-GlobalMemoryBlock {
    @(
        '# BEGIN global-memory (자동 생성 블록이므로 직접 고치지 마십시오)'
        '@global-memory/MEMORY.md'
        '# END global-memory'
    ) -join "`n"
}

# CLAUDE.md 본문을 줄 단위로 읽어 남길 내용과 지울 줄을 구분한다.
#   Kept         남길 내용. 원래 줄바꿈 방식을 유지하고 블록 사이 빈 줄은 하나다.
#   Removed      지울 줄(빈 줄 제외). 짝 없는 표시 줄도 여기 들어간다.
#   LooseImports 블록 밖에 있는 @import 줄. 지우지 않고 남기되 알린다.
#   DirtyBlocks  안에 @import 가 아닌 원문이 있는 블록 이름. 지우지 않고 남기되 알린다.
#   NewLine      "`r`n" 또는 "`n"
function Get-ClaudeMdVerdict {
    param([string]$Text)

    if ($null -eq $Text) { $Text = '' }
    $Text = $Text.TrimStart([char]0xFEFF)
    $newLine = if ($Text.Contains("`r`n")) { "`r`n" } else { "`n" }

    $lines = @($Text -split '\r?\n')
    # 끝의 줄바꿈이 만드는 마지막 빈 조각은 줄이 아니다.
    if ($lines.Count -gt 0 -and $lines[$lines.Count - 1] -eq '') {
        $lines = @($lines[0..($lines.Count - 2)])
    }
    if ($Text -eq '') { $lines = @() }

    $removed = New-Object System.Collections.Generic.List[string]
    $loose   = New-Object System.Collections.Generic.List[string]
    $dirty   = New-Object System.Collections.Generic.List[string]
    # 남길 덩어리. 블록 하나 또는 이어진 블록 밖 @import 줄이 한 덩어리다.
    $units   = New-Object System.Collections.Generic.List[object]
    $lastWasLoose = $false

    $i = 0
    while ($i -lt $lines.Count) {
        $line = $lines[$i]

        if ($line -cmatch $script:BeginPattern) {
            $name = $Matches[1]
            # 같은 이름의 끝 표시 줄을 앞에서부터 찾는다. 사이에 낀 다른 표시 줄은 블록 안 원문이다.
            $end = -1
            for ($j = $i + 1; $j -lt $lines.Count; $j++) {
                if ($lines[$j] -cmatch $script:EndPattern -and $Matches[1] -ceq $name) { $end = $j; break }
            }
            if ($end -lt 0) {
                [void]$removed.Add($line)
                $i++
                continue
            }
            $block = @($lines[$i..$end])
            $isDirty = $false
            for ($k = 1; $k -lt $block.Count - 1; $k++) {
                if ($block[$k].Trim() -ne '' -and $block[$k] -notmatch $script:ImportPattern) { $isDirty = $true; break }
            }
            if ($isDirty) { [void]$dirty.Add($name) }
            [void]$units.Add(@($block))
            $lastWasLoose = $false
            $i = $end + 1
            continue
        }

        if ($line -cmatch $script:EndPattern) {
            [void]$removed.Add($line)
        }
        elseif ($line -match $script:ImportPattern) {
            [void]$loose.Add($line)
            if ($lastWasLoose) { $units[$units.Count - 1] = @($units[$units.Count - 1]) + $line }
            else { [void]$units.Add(@($line)); $lastWasLoose = $true }
        }
        elseif ($line.Trim() -ne '') {
            [void]$removed.Add($line)
        }
        $i++
    }

    $kept = ''
    if ($units.Count -gt 0) {
        $parts = foreach ($u in $units) { (@($u) -join $newLine) }
        $kept = ($parts -join ($newLine + $newLine)) + $newLine
    }

    [pscustomobject]@{
        Kept         = [string]$kept
        Removed      = [string[]]@($removed)
        LooseImports = [string[]]@($loose)
        DirtyBlocks  = [string[]]@($dirty)
        NewLine      = $newLine
    }
}

# _옮길내용 폴더에서 이번에 처리할 파일의 전체 경로를 돌려준다. 파일을 고치지 않는다.
#   - 이름이 20261211-090000.md 또는 20261211-090000-2.md 형식인 파일: 새로 쌓인 것
#   - 이름이 .처리중 으로 끝나고 수정 시각이 $Now 보다 1일 넘게 이전인 파일: 처리하다 멈춘 것
function Get-PendingMoves {
    param([string]$Dir, [datetime]$Now)

    if (-not (Test-Path -LiteralPath $Dir -PathType Container)) { return ,[string[]]@() }
    $cutoff = $Now.AddDays(-1)
    $picked = foreach ($f in Get-ChildItem -LiteralPath $Dir -File) {
        if ($f.Name -match '^\d{8}-\d{6}(-\d+)?\.md$') { $f.FullName }
        elseif ($f.Name.EndsWith('.처리중', [StringComparison]::Ordinal) -and $f.LastWriteTime -lt $cutoff) { $f.FullName }
    }
    return ,[string[]]@($picked | Sort-Object)
}
