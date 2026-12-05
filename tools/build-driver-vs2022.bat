@echo off
rem Builds the APO DLL and v4w-render.exe with Visual Studio 2022 Build Tools.
rem Usage: tools\build-driver-vs2022.bat [VERSION_NAME] [VERSION_CODE]
setlocal
set VN=%~1
if "%VN%"=="" set VN=2.3.0
set VC=%~2
if "%VC%"=="" set VC=261201
set MSB="C:\Program Files (x86)\Microsoft Visual Studio\2022\BuildTools\MSBuild\Current\Bin\MSBuild.exe"
rem Other VS 2022 editions (e.g. GitHub Actions runners): ask vswhere.
if not exist %MSB% (
  for /f "usebackq delims=" %%i in (`"%ProgramFiles(x86)%\Microsoft Visual Studio\Installer\vswhere.exe" -latest -requires Microsoft.Component.MSBuild -find MSBuild\**\Bin\MSBuild.exe`) do set MSB="%%i"
)
cd /d "%~dp0.."
set "CL=/DVERSION_CODE=%VC% /DVERSION_NAME=\"%VN%\""
%MSB% ViPER4WindowsAPO\ViPER4WindowsAPO.vcxproj /t:Rebuild /p:Configuration=Release /p:Platform=x64 /p:PlatformToolset=v143 /m /v:minimal /nologo || exit /b 1
set "CL="
%MSB% ViPER4WindowsRender\ViPER4WindowsRender.vcxproj /t:Rebuild /p:Configuration=Release /p:Platform=x64 /p:PlatformToolset=v143 /m /v:minimal /nologo || exit /b 1
