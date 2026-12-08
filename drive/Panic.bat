@echo off
rem Removes everything San put on this PC (your data on the drive stays). Works from any drive letter.
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0SanChat\panic.ps1"
pause
