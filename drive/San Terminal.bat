@echo off
rem Double-click to open San in the classic terminal instead of the window.
start "San Chat" powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0SanChat\chat.ps1" -Terminal
