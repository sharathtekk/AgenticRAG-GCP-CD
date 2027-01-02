@echo off
rem Story 6.5: launcher, so the script runs without changing the PowerShell execution policy.
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0gradio-forward.ps1" %*
