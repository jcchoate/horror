@echo off
title Kill the Light - Windows Launcher
cd /d "%~dp0"
set "BAT_SELF=%~f0"
powershell -NoProfile -ExecutionPolicy Bypass -Command "$c=(Get-Content -Raw $env:BAT_SELF) -split '###PS###',2; Invoke-Expression $c[1]"
exit /b
###PS###
$baseDir = Split-Path -Parent $env:BAT_SELF
if (Test-Path (Join-Path $baseDir "docs\index.html")) {
    $webRoot = Join-Path $baseDir "docs"
} else {
    $webRoot = $baseDir
}

if (-not (Test-Path (Join-Path $webRoot "index.html"))) {
    Write-Host "ERROR: Could not find index.html or horror.riv in $webRoot" -ForegroundColor Red
    Pause
    exit 1
}

$tcp = New-Object System.Net.Sockets.TcpListener([System.Net.IPAddress]::Loopback, 0)
$tcp.Start()
$port = $tcp.LocalEndpoint.Port
$tcp.Stop()

$prefix = "http://127.0.0.1:$port/"
$listener = New-Object System.Net.HttpListener
$listener.Prefixes.Add($prefix)
try {
    $listener.Start()
} catch {
    Write-Host "Failed to start local HTTP server on $prefix : $_" -ForegroundColor Red
    Pause
    exit 1
}

Write-Host "=================================================" -ForegroundColor Yellow
Write-Host "  KILL THE LIGHT running at $prefix" -ForegroundColor Green
Write-Host "  Keep this window open while playing." -ForegroundColor Gray
Write-Host "  Close this window (or press Ctrl+C) to quit." -ForegroundColor Gray
Write-Host "=================================================" -ForegroundColor Yellow

Start-Process $prefix

$mimeTypes = @{
    ".html" = "text/html; charset=utf-8"
    ".riv"  = "application/octet-stream"
    ".js"   = "application/javascript; charset=utf-8"
    ".css"  = "text/css; charset=utf-8"
    ".png"  = "image/png"
    ".json" = "application/json; charset=utf-8"
}

try {
    while ($listener.IsListening) {
        $ctx = $listener.GetContext()
        $reqPath = [Uri]::UnescapeDataString($ctx.Request.Url.AbsolutePath)
        if ($reqPath -eq "/" -or [string]::IsNullOrEmpty($reqPath)) {
            $reqPath = "/index.html"
        }
        $rel = $reqPath.TrimStart("/").Replace("/", "\")
        $fullPath = [System.IO.Path]::GetFullPath((Join-Path $webRoot $rel))
        $rootFull = [System.IO.Path]::GetFullPath($webRoot)

        $res = $ctx.Response
        $res.Headers.Add("Cache-Control", "no-store")
        if ($rel -eq "favicon.ico") {
            $res.StatusCode = 204
            $res.Close()
            continue
        }
        if (-not $fullPath.StartsWith($rootFull, [StringComparison]::OrdinalIgnoreCase) -or -not (Test-Path $fullPath -PathType Leaf)) {
            $res.StatusCode = 404
            $res.Close()
            continue
        }
        $ext = [System.IO.Path]::GetExtension($fullPath).ToLowerInvariant()
        $res.ContentType = if ($mimeTypes.ContainsKey($ext)) { $mimeTypes[$ext] } else { "application/octet-stream" }
        $bytes = [System.IO.File]::ReadAllBytes($fullPath)
        $res.ContentLength64 = $bytes.Length
        $res.OutputStream.Write($bytes, 0, $bytes.Length)
        $res.Close()
    }
} finally {
    $listener.Stop()
    $listener.Close()
}
