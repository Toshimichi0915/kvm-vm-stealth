@echo off
rem Build VMAAware with VMAWARE_DEBUG=1 inside the guest (needs VS2022 vcvars64).
rem Source: https://github.com/kernelwernel/VMAware (commit d1e4415 was used). Extract to C:\Windows\Temp\vmaz\VMAware-main
call "C:\Program Files\Microsoft Visual Studio\2022\Community\VC\Auxiliary\Build\vcvars64.bat" >nul 2>&1
cd /d C:\Windows\Temp
cl /nologo /O2 /EHsc /std:c++17 /utf-8 /DVMAWARE_DEBUG=1 /Fe:vmadbg.exe /I vmaz\VMAware-main\src ^
  vmaz\VMAware-main\src\cli\main.cpp vmaz\VMAware-main\src\cli\globals.cpp vmaz\VMAware-main\src\cli\output.cpp ^
  vmaz\VMAware-main\src\cli\sha256.cpp vmaz\VMAware-main\src\cli\wagner_fischer.cpp vmaz\VMAware-main\src\cli\windows_tui.cpp ^
  shell32.lib user32.lib > vmadbg.log 2>&1
echo rc=%ERRORLEVEL% >> vmadbg.log
rem run:  vmadbg.exe --detected-only --no-ansi --enums
