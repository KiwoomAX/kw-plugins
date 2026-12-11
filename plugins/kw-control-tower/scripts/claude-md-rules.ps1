# 전역 CLAUDE.md 의 어느 줄을 남기고 어느 줄을 지울지 판정하는 함수 모음이다.
# 동기화 스크립트, 세션 점검 훅, 삭제 스크립트가 함께 쓰므로 `. (Join-Path $PSScriptRoot 'claude-md-rules.ps1')`
# 로 호출한다. 여기 있는 함수는 파일을 쓰지 않는다(Read-ClaudeMdText 는 파일을, Get-PendingMoves 는 폴더를 읽기만 한다).
# 세션 점검 훅이 세션마다 불러오므로 PowerShell 명령(New-Object, Get-Date, Test-Path, Get-ChildItem, Sort-Object)
# 대신 .NET 을 직접 호출한다. 명령을 처음 쓰면 그 명령이 든 모듈을 불러와 훅이 느려진다(session-check.ps1 의 주석).
#
# 규칙: 플러그인이 관리하는 시작 표시 줄(# BEGIN 이름)과 끝 표시 줄(# END 이름) 사이의 블록,
# 그리고 블록 밖의 @import 줄만 남긴다. 그 밖의 원문은 지울 줄이다.

[Console]::OutputEncoding = [System.Text.UTF8Encoding]::new($false)

$script:BeginPattern = '^\s*#\s*BEGIN\s+(\S+)'
$script:EndPattern   = '^\s*#\s*END\s+(\S+)'
$script:ImportPattern = '^\s*@\S+'
# 동기화가 템플릿으로 통째로 다시 쓰는 블록 이름. 이 블록 안의 원문은 알리기만 하면 수리 때 사라진다.
$script:OwnBlocks = @('AX', 'global-memory')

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
#                단, 컨트롤 타워가 수리 때 통째로 다시 쓰는 블록($script:OwnBlocks)은 다르다. 그 블록 안의 원문은
#                남겨도 수리가 지우므로 Removed 로 보내 백업과 옮길내용 파일에 남기고, Kept 에서는 그 줄만 뺀다.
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

    $removed = [System.Collections.Generic.List[string]]::new()
    $loose   = [System.Collections.Generic.List[string]]::new()
    $dirty   = [System.Collections.Generic.List[string]]::new()
    # 남길 덩어리. 블록 하나 또는 이어진 블록 밖 @import 줄이 한 덩어리다.
    $units   = [System.Collections.Generic.List[object]]::new()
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
            $own = $script:OwnBlocks -ccontains $name
            $isDirty = $false
            $keepBlock = [System.Collections.Generic.List[string]]::new()
            [void]$keepBlock.Add($block[0])
            for ($k = 1; $k -lt $block.Count - 1; $k++) {
                $raw = ($block[$k].Trim() -ne '' -and $block[$k] -notmatch $script:ImportPattern)
                if ($raw -and $own) { [void]$removed.Add($block[$k]); continue }
                if ($raw) { $isDirty = $true }
                [void]$keepBlock.Add($block[$k])
            }
            [void]$keepBlock.Add($block[$block.Count - 1])
            if ($isDirty) { [void]$dirty.Add($name) }
            [void]$units.Add($keepBlock.ToArray())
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

    if ([string]::IsNullOrEmpty($Dir) -or -not [System.IO.Directory]::Exists($Dir)) { return ,[string[]]@() }
    $cutoff = $Now.AddDays(-1)
    $picked = [System.Collections.Generic.List[string]]::new()
    foreach ($path in [System.IO.Directory]::GetFiles($Dir)) {
        $name = [System.IO.Path]::GetFileName($path)
        if ($name -match '^\d{8}-\d{6}(-\d+)?\.md$') { [void]$picked.Add($path) }
        elseif ($name.EndsWith('.처리중', [StringComparison]::Ordinal) -and
                [System.IO.File]::GetLastWriteTime($path) -lt $cutoff) { [void]$picked.Add($path) }
    }
    $arr = $picked.ToArray()
    [Array]::Sort($arr, [StringComparer]::Ordinal)
    return ,[string[]]$arr
}

# CLAUDE.md 를 읽어 본문 글자를 돌려준다. 파일은 UTF-8 이 원칙이지만, cmd 의 echo >> 나 Windows PowerShell 5.1 의
# Add-Content 로 덧붙인 줄은 CP949(한국어 윈도우 기본)로 들어간다. 파일 전체를 UTF-8 로 읽으면 그 줄의 한글이
# 깨진 채로 옮길내용 파일에 남고 원래 줄은 지워진다. 그래서 줄마다 엄격한 UTF-8 로 읽고, 읽지 못한 줄만 CP949 로 읽는다.
# 줄은 LF 로 나눈다. CR 은 줄 끝에 그대로 남아 판정 함수가 CRLF 로 알아본다. 앞의 UTF-8 BOM 은 뗀다.
# UTF-16 BOM(FF FE, FE FF)이 있으면 줄을 LF 바이트로 나눌 수 없으므로 BOM 이 가리키는 인코딩으로 파일 전체를 읽는다.
# Windows PowerShell 5.1 의 > 가 이런 파일을 만든다.
# 파일이 없으면 빈 글자를 돌려준다.
function Read-ClaudeMdText {
    param([string]$Path)

    if (-not [System.IO.File]::Exists($Path)) { return '' }
    $bytes = [System.IO.File]::ReadAllBytes($Path)
    $start = 0
    if ($bytes.Length -ge 2 -and (($bytes[0] -eq 0xFF -and $bytes[1] -eq 0xFE) -or ($bytes[0] -eq 0xFE -and $bytes[1] -eq 0xFF))) {
        return [System.IO.File]::ReadAllText($Path)
    }
    if ($bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF) { $start = 3 }
    $strict = [System.Text.UTF8Encoding]::new($false, $true)
    # 대부분의 파일은 전체가 UTF-8 이다. 그때는 한 번에 읽는다.
    try { return $strict.GetString($bytes, $start, $bytes.Length - $start) } catch { }

    try { [System.Text.Encoding]::RegisterProvider([System.Text.CodePagesEncodingProvider]::Instance) } catch { }
    $cp949 = [System.Text.Encoding]::GetEncoding(949)
    $sb = [System.Text.StringBuilder]::new()
    $pos = $start
    while ($pos -le $bytes.Length) {
        $nl = [Array]::IndexOf($bytes, [byte]0x0A, $pos)
        $stop = if ($nl -lt 0) { $bytes.Length } else { $nl }
        $len = $stop - $pos
        if ($len -gt 0) {
            $piece = $null
            try { $piece = $strict.GetString($bytes, $pos, $len) } catch { $piece = $cp949.GetString($bytes, $pos, $len) }
            [void]$sb.Append($piece)
        }
        if ($nl -lt 0) { break }
        [void]$sb.Append("`n")
        $pos = $nl + 1
    }
    return $sb.ToString()
}
