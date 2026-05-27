$ErrorActionPreference = "Stop"

# -------------------------
# Helper functions
# -------------------------

$global:PASS = 0
$global:FAIL = 0

function Pass($msg) {
  Write-Host "✅ PASS: $msg"
  $global:PASS++
}

function Fail($msg, $out) {
  Write-Host "❌ FAIL: $msg"
  if ($out -ne "") {
    Write-Host "    Output:"
    Write-Host $out
  }
  $global:FAIL++
}

function Expect-Contains($out, $expected, $msg) {
  if ($out -like "*$expected*") {
    Pass $msg
  } else {
    Fail $msg $out
  }
}

function Expect-StatusAndContains($out, $status, $expected, $msg) {
  $statusPattern = "Response ($status):"
  if ($out -like "*$statusPattern*" -and $out -like "*$expected*") {
    Pass $msg
  } else {
    Write-Host "  Expected status: $status and text: $expected"
    Fail $msg $out
  }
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
# Full clean (equivalent to `gleam clean`)
# -------------------------

Write-Host "== Full clean (manifest + build) =="
Remove-Item manifest.toml -Force -ErrorAction SilentlyContinue
Remove-Item -Recurse build -Force -ErrorAction SilentlyContinue
Write-Host ""

# -------------------------
# Clean local keys
# -------------------------

Write-Host "== Step 0: Clean local key files =="
Remove-Item *.pem -ErrorAction SilentlyContinue
Get-ChildItem *.pem -ErrorAction SilentlyContinue | Format-List Name, Length, LastWriteTime, FullName
Write-Host ""

# -------------------------
# Build & start server
# -------------------------

Write-Host "== Building project =="
gleam build

Write-Host "== Starting HTTP server with reddit_api =="
$server = Start-Process gleam -ArgumentList "run","-m","reddit_api" -NoNewWindow -PassThru
Start-Sleep -Seconds 3

try {
  # -------------------------
  # Test 1: Registration
  # -------------------------
  Write-Host "== Test 1: Registration (4 users, duplicates) =="

  $out = gleam run -m rest_client register kaushik
  Expect-Contains $out "user_kaushik_0" "Register kaushik_0"

  $out = gleam run -m rest_client register abhinav
  Expect-Contains $out "user_abhinav_0" "Register abhinav_0"

  $out = gleam run -m rest_client register rohith
  Expect-Contains $out "user_rohith_0" "Register rohith_0"

  $out = gleam run -m rest_client register kaushik
  Expect-Contains $out "user_kaushik_1" "Register second kaushik (duplicate)"

  $out = gleam run -m rest_client list-keys
  Expect-Contains $out "kaushik_0.pem" "List shows kaushik_0.pem"
  Expect-Contains $out "kaushik_1.pem" "List shows kaushik_1.pem"
  Expect-Contains $out "abhinav_0.pem" "List shows abhinav_0.pem"
  Expect-Contains $out "rohith_0.pem"  "List shows rohith_0.pem"

  # -------------------------
  # Test 2: Authentication
  # -------------------------
  Write-Host "`n== Test 2: Authentication =="

  $out = gleam run -m rest_client login kaushik 0
  $KAUSHIK_0_TOKEN = ($out | Select-String '"session_token"' | Select-Object -First 1).ToString() `
    -replace '.*"session_token":"([^"]+)".*','$1'
  Expect-Contains $out "Login successful" "Login kaushik_0"

  $out = gleam run -m rest_client login abhinav
  $ABHINAV_TOKEN = ($out | Select-String '"session_token"' | Select-Object -First 1).ToString() `
    -replace '.*"session_token":"([^"]+)".*','$1'
  Expect-Contains $out "Login successful" "Login abhinav_0"

  $out = gleam run -m rest_client login rohith
  $ROHITH_TOKEN = ($out | Select-String '"session_token"' | Select-Object -First 1).ToString() `
    -replace '.*"session_token":"([^"]+)".*','$1'
  Expect-Contains $out "Login successful" "Login rohith_0"

  $out = gleam run -m rest_client me $KAUSHIK_0_TOKEN
  Expect-StatusAndContains $out 200 '"user_id":"user_kaushik_0"' "me with valid token"

  $out = gleam run -m rest_client me "invalid_token_123"
  Expect-StatusAndContains $out 401 "Session expired or invalid" "me with invalid token"

  $out = gleam run -m rest_client logout $KAUSHIK_0_TOKEN
  Expect-StatusAndContains $out 200 "Logged out successfully" "logout valid token"

  $out = gleam run -m rest_client me $KAUSHIK_0_TOKEN
  Expect-StatusAndContains $out 401 "Session expired or invalid" "me after logout"

  # -------------------------
  # Test 3: Subreddits
  # -------------------------
  Write-Host "`n== Test 3: Subreddits =="

  $out = gleam run -m rest_client login kaushik 1
  $KAUSHIK_1_TOKEN = ($out | Select-String '"session_token"' | Select-Object -First 1).ToString() `
    -replace '.*"session_token":"([^"]+)".*','$1'
  Expect-Contains $out "Login successful" "Login kaushik_1"

  $out = gleam run -m rest_client create-subreddit $KAUSHIK_1_TOKEN gaming
  $GAMING_SUB = ($out | Select-String '"subreddit_id"' | Select-Object -First 1).ToString() `
    -replace '.*"subreddit_id":"([^"]+)".*','$1'
  Expect-StatusAndContains $out 201 '"name":"gaming"' "Create subreddit gaming"

  $out = gleam run -m rest_client get-subreddit gaming
  Expect-StatusAndContains $out 200 '"creator":"user_kaushik_1"' "Subreddit creator is user_kaushik_1"

  $out = gleam run -m rest_client subscribe $ABHINAV_TOKEN $GAMING_SUB
  Expect-StatusAndContains $out 200 '"success":true' "abhinav subscribes gaming"

  $out = gleam run -m rest_client subscribe $ROHITH_TOKEN $GAMING_SUB
  Expect-StatusAndContains $out 200 '"success":true' "rohith subscribes gaming"

  $out = gleam run -m rest_client get-subreddit gaming
  Expect-Contains $out '"member_count":3' "gaming member_count is 3"

  $out = gleam run -m rest_client create-subreddit $ROHITH_TOKEN tech
  $TECH_SUB = ($out | Select-String '"subreddit_id"' | Select-Object -First 1).ToString() `
    -replace '.*"subreddit_id":"([^"]+)".*','$1'

  # Membership enforcement: your actual response is 400 + "User not member of subreddit"
  $out = gleam run -m rest_client post $ABHINAV_TOKEN $TECH_SUB "Should fail (not member)"
  Expect-StatusAndContains $out 400 "User not member of subreddit" "Post without membership rejected"

  # -------------------------
  # Test 4: Posts & Feed
  # -------------------------
  Write-Host "`n== Test 4: Posts & Feed =="

  # Your signed posts are currently succeeding with 201 and signed:true
  $out = gleam run -m rest_client post $KAUSHIK_1_TOKEN $GAMING_SUB "Post from kaushik_1"
  Expect-StatusAndContains $out 201 '"signed":true' "Signed post by kaushik_1 created"

  $out = gleam run -m rest_client post $ABHINAV_TOKEN $GAMING_SUB "Post from abhinav"
  Expect-StatusAndContains $out 201 '"signed":true' "Signed post by abhinav created"

  $out = gleam run -m rest_client post $ROHITH_TOKEN $GAMING_SUB "Post from rohith"
  Expect-StatusAndContains $out 201 '"signed":true' "Signed post by rohith created"

  $out = gleam run -m rest_client post-unsigned $ABHINAV_TOKEN $GAMING_SUB "Unsigned post"
  Expect-StatusAndContains $out 201 '"signed":false' "Unsigned post created"

  $out = gleam run -m rest_client feed $ABHINAV_TOKEN
  Expect-StatusAndContains $out 200 '"signature_valid":true' "Feed shows signature_valid true"

  $REAL_POST_ID = ($out | Select-String '"id":"post_' | Select-Object -First 1).ToString() `
    -replace '.*"id":"([^"]+)".*','$1'

  # -------------------------
  # Test 5: Comments
  # -------------------------
  Write-Host "`n== Test 5: Comments =="

  $out = gleam run -m rest_client comment $ABHINAV_TOKEN $REAL_POST_ID "Nice post!"
  Expect-StatusAndContains $out 201 '"success":true' "Comment on real post"

  $out = gleam run -m rest_client comment $ABHINAV_TOKEN post_999 "This should fail"
  Expect-StatusAndContains $out 400 "Post not found" "Comment on non-existent post rejected"

  # -------------------------
  # Test 6: Voting
  # -------------------------
  Write-Host "`n== Test 6: Voting =="

  $out = gleam run -m rest_client vote $ABHINAV_TOKEN $REAL_POST_ID post up
  Expect-StatusAndContains $out 200 '"success":true' "Upvote real post"

  $out = gleam run -m rest_client vote $ABHINAV_TOKEN post_999 post up
  Expect-StatusAndContains $out 400 "Post not found" "Vote on non-existent post rejected"

  # -------------------------
  # Test 7: Direct Messages
  # -------------------------
  Write-Host "`n== Test 7: Direct Messages =="

  $out = gleam run -m rest_client message compose $KAUSHIK_1_TOKEN user_abhinav_0 "Hello from kaushik_1"
  Expect-StatusAndContains $out 200 '"success":true' "DM kaushik_1 -> abhinav"

  $out = gleam run -m rest_client message compose $ABHINAV_TOKEN user_rohith_0 "Hello from abhinav"
  Expect-StatusAndContains $out 200 '"success":true' "DM abhinav -> rohith"

  $out = gleam run -m rest_client message compose $ROHITH_TOKEN user_kaushik_1 "Hello from rohith"
  Expect-StatusAndContains $out 200 '"success":true' "DM rohith -> kaushik_1"

  $out = gleam run -m rest_client message inbox $ABHINAV_TOKEN
  Expect-StatusAndContains $out 200 '"from":"user_kaushik_1"' "Abhinav inbox from kaushik_1"

  $out = gleam run -m rest_client message inbox $KAUSHIK_1_TOKEN
  Expect-StatusAndContains $out 200 '"from":"user_rohith_0"' "Kaushik_1 inbox from rohith"

  $out = gleam run -m rest_client message compose $KAUSHIK_1_TOKEN user_nonexistent_0 "This should fail"
  Expect-StatusAndContains $out 400 "Recipient not found" "DM to non-existent user rejected"

  # -------------------------
  # Test 8: Public key & stats
  # -------------------------
  Write-Host "`n== Test 8: Public key & stats =="

  $out = gleam run -m rest_client get-key kaushik
  Expect-StatusAndContains $out 200 '"public_key":"RSA-PUB-' "Get public key"

  $out = gleam run -m rest_client stats
  Expect-StatusAndContains $out 200 '"total_users"' "Stats endpoint OK"

  # -------------------------
  # Test 9: Tampered signature via Invoke-WebRequest
  # -------------------------
  Write-Host "`n== Test 9: Tampered signature (Invoke-WebRequest) =="

  $body = '{"subreddit_id":"' + $GAMING_SUB + '","content":"Hacked post","signature":"RSA-SIG-INVALID_SIGNATURE_12345"}'

  $headers = @{
      "Authorization" = "Bearer $ABHINAV_TOKEN"
      "Content-Type"  = "application/json"
  }

  try {
    $resp = Invoke-WebRequest -Uri "http://localhost:8080/api/submit" -Method POST -Headers $headers -Body $body
    Fail "Tampered signature should be rejected (expected 400)" $resp.Content
  } catch {
    $resp = $_.Exception.Response
    if ($resp -and $resp.StatusCode.value__ -eq 400) {
      Pass "Tampered signature rejected with 400"
    } else {
      Fail "Tampered signature unexpected error/status" "$_"
    }
  }

} finally {
  Write-Host "`n== Stopping server =="
  if ($server -and -not $server.HasExited) {
    $server.Kill()
  }
}

Write-Host ""
Write-Host "===================="
Write-Host "Test Summary:"
Write-Host "  Passed:  $PASS"
Write-Host "  Failed:  $FAIL"
Write-Host "===================="

if ($FAIL -eq 0) {
  Write-Host "🎉 ALL TESTS PASSED"
} else {
  Write-Host "⚠️ Some tests FAILED"
}
