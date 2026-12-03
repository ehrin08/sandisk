@echo off
rem Double-click to open EJ Chat. Works from any drive letter.
start "EJ Chat" powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0EJChat\chat.ps1"
