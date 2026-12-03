@echo off
rem Double-click to open San Chat. Works from any drive letter.
start "San Chat" powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0SanChat\chat.ps1"
