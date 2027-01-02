@echo off
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0gradio-forward.ps1" %*
