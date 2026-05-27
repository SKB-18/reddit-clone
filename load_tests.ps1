param(
  [int]$UserCount = 10,
  [int]$Iterations = 5
)

$ErrorActionPreference = "Stop"

# -------------------------
# Helper functions (similar to run_tests.ps1)
# -------------------------

$global:PASS = 0
$global:FAIL = 0

function Pass($msg) {
  Write-Host "✅ $msg"
  $global:PASS++
}

function Fail($msg, $out) {
  Write-Host "❌ $msg"
  if ($out -ne "") {
    Write-Host "    Output:"
    Write-Host $out
  }
  $global:FAIL++
}

function Expect-Status(
  [string]$out,
  [int]$status,
  [string]$label,
  [System.IO.StreamWriter]$log
) {
  $statusPattern = "Response ($status):"
  if ($out -like "*$statusPattern*") {
    $log.WriteLine("[$label] OK (status $status)")
    $global:PASS++
    return $true
  } else {
    $log.WriteLine("[$label] FAIL (expected status $status)")
    $log.WriteLine($out)
    $global:FAIL++
    return $false
  }
}

function Extract-SessionToken([string]$out) {
  $match = $out | Select-String '"session_token"' | Select-Object -First 1
  if (-not $match) { return $null }
  return ($match.ToString() -replace '.*"session_token":"([^"]+)".*','$1')
}

function Extract-AnyPostId([string]$feedJson) {
  $match = $feedJson | Select-String '"id":"post_' | Select-Object -First 1
  if (-not $match) { return $null }
  return ($match.ToString() -replace '.*"id":"([^"]+)".*','$1')
}

# -------------------------
# Kill any process using port 8080
# -------------------------

Write-Host "== Checking for existing process on port 8080 =="
$net = netstat -a -n -o | Select-String ":8080"

if ($net) {
  $lines = @($net)
  foreach ($line in $lines) {
    $tokens = ($line.ToString().Trim() -split '\s+')
    if ($tokens.Length -gt 0) {
      $portPid = $tokens[-1]
      Write-Host "Found process using port 8080: PID $portPid - killing..."
      try {
        taskkill /PID $portPid /F | Out-Null
        Write-Host "Killed process $portPid using port 8080."
      } catch {
        Write-Host "Warning: Failed to kill process $portPid. You may need to close it manually."
      }
    }
  }
} else {
  Write-Host "No existing process found on port 8080."
}
Write-Host ""

# -------------------------
# Full clean (manifest + build) and key cleanup
# -------------------------

Write-Host "== Full clean (manifest + build) =="
Remove-Item manifest.toml -Force -ErrorAction SilentlyContinue
Remove-Item -Recurse build -Force -ErrorAction SilentlyContinue

Write-Host "== Clean .pem keys =="
Remove-Item *.pem -ErrorAction SilentlyContinue

# -------------------------
# Build & start server
# -------------------------

Write-Host "== Building project =="
gleam build

Write-Host "== Starting reddit_api server =="
$server = Start-Process gleam -ArgumentList "run","-m","reddit_api" -NoNewWindow -PassThru
Start-Sleep -Seconds 3

# -------------------------
# Ensure base data exists (minimal deterministic setup)
# -------------------------

Write-Host "== Preparing base data for load test =="

$prepOut = gleam run -m rest_client register baseuser
$prepOut = gleam run -m rest_client login baseuser 0
$BASE_TOKEN = Extract-SessionToken $prepOut

if (-not $BASE_TOKEN) {
  Write-Host "❌ Failed to create base user/session; aborting."
  if ($server -and -not $server.HasExited) { $server.Kill() }
  exit 1
}

$prepOut = gleam run -m rest_client create-subreddit $BASE_TOKEN gaming
$GAMING_SUB = ($prepOut | Select-String '"subreddit_id"' | Select-Object -First 1)
if ($GAMING_SUB) {
  $GAMING_SUB = ($GAMING_SUB.ToString() -replace '.*"subreddit_id":"([^"]+)".*','$1')
} else {
  Write-Host "❌ Failed to create base subreddit; aborting."
  if ($server -and -not $server.HasExited) { $server.Kill() }
  exit 1
}

Write-Host "Base subreddit for load tests: $GAMING_SUB"

# -------------------------
# Log directory
# -------------------------

$logDir = Join-Path (Get-Location) "logs"
if (-not (Test-Path $logDir)) {
  New-Item -ItemType Directory -Path $logDir | Out-Null
}

# -------------------------
# Sequential load: many user flows
# -------------------------

Write-Host "== Starting sequential load: $UserCount users x $Iterations iterations each =="

$usernames = @("kaushik","abhinav","rohith","yagnesh")

for ($u = 0; $u -lt $UserCount; $u++) {
  $logPath = Join-Path $logDir ("load_seq_user_{0}.log" -f $u)
  $log = New-Object System.IO.StreamWriter($logPath, $false)
  $log.AutoFlush = $true

  try {
    $log.WriteLine("=== User flow $u starting ===")

    $baseName = $usernames[$u % $usernames.Count]
    $loginIndex = 0

    # Register (idempotent)
    $log.WriteLine("[setup] register $baseName")
    $regOut = gleam run -m rest_client register $baseName
    $log.WriteLine($regOut)

    # Login
    $log.WriteLine("[setup] login $baseName $loginIndex")
    $loginOut = gleam run -m rest_client login $baseName $loginIndex
    $log.WriteLine($loginOut)
    $token = Extract-SessionToken $loginOut

    if (-not $token) {
      $log.WriteLine("[error] Could not extract session token for $baseName")
      continue
    }

    # Subscribe to shared subreddit
    $log.WriteLine("[step] subscribe to $GAMING_SUB")
    $subOut = gleam run -m rest_client subscribe $token $GAMING_SUB
    $log.WriteLine($subOut)
    Expect-Status $subOut 200 "subscribe" $log

    for ($i = 0; $i -lt $Iterations; $i++) {
      $log.WriteLine("=== Iteration $i for user $u ===")

      # 1) Create signed post
      $content = "User $u iteration $i post"
      $log.WriteLine("[step] post signed: $content")
      $postOut = gleam run -m rest_client post $token $GAMING_SUB $content
      $log.WriteLine($postOut)
      Expect-Status $postOut 201 "post_signed" $log

      # 2) Feed
      $log.WriteLine("[step] feed")
      $feedOut = gleam run -m rest_client feed $token
      $log.WriteLine($feedOut)
      $feedOk = Expect-Status $feedOut 200 "feed" $log

      $postId = $null
      if ($feedOk) {
        $postId = Extract-AnyPostId $feedOut
      }

      if ($postId) {
        # 3) Comment
        $log.WriteLine("[step] comment on $postId")
        $commentOut = gleam run -m rest_client comment $token $postId "Load comment from user $u"
        $log.WriteLine($commentOut)
        Expect-Status $commentOut 201 "comment" $log

        # 4) Vote
        $log.WriteLine("[step] vote up on $postId")
        $voteOut = gleam run -m rest_client vote $token $postId post up
        $log.WriteLine($voteOut)
        Expect-Status $voteOut 200 "vote" $log
      } else {
        $log.WriteLine("[warn] No post id in feed for user $u iteration $i")
      }
    }

    # Logout
    $log.WriteLine("[step] logout")
    $logoutOut = gleam run -m rest_client logout $token
    $log.WriteLine($logoutOut)
    Expect-Status $logoutOut 200 "logout" $log

    $log.WriteLine("=== User flow $u finished ===")
  } finally {
    $log.Dispose()
  }
}

# -------------------------
# Stop server
# -------------------------

Write-Host "`n== Stopping server =="
if ($server -and -not $server.HasExited) {
  $server.Kill()
}

# -------------------------
# Summary
# -------------------------

Write-Host ""
Write-Host "===================="
Write-Host "Sequential Load Test Summary:"
Write-Host "  Operations succeeded: $PASS"
Write-Host "  Operations failed:    $FAIL"
Write-Host "Logs written to: $logDir"
Write-Host "===================="

if ($FAIL -eq 0) {
  Write-Host "LOAD TEST COMPLETED WITH NO FAILURES"
} else {
  Write-Host "LOAD TEST COMPLETED WITH SOME FAILURES (see per-user logs)"
}
