SHELL     = cmd.exe
MSBUILD  ?= MSBuild
FLUTTER  ?= flutter
ISCC     ?= ISCC
APO_PROJ  = ViPER4WindowsAPO\ViPER4WindowsAPO.vcxproj
RENDER_PROJ = ViPER4WindowsRender\ViPER4WindowsRender.vcxproj
# e.g. MSBUILD_FLAGS=/p:PlatformToolset=v143 to build with Visual Studio 2022
ISS_FILE  = Installer\ViPER4Windows.iss
UI_DIR    = ViPER4Windows

VERSION_NAME ?= 2.4.0
VERSION_CODE ?= 261201

.PHONY: all app driver installer clean l10n assets ffmpeg onnxruntime

all: installer

driver:
	set "CL=/DVERSION_CODE=$(VERSION_CODE) /DVERSION_NAME=\"$(VERSION_NAME)\"" && $(MSBUILD) $(APO_PROJ) /p:Configuration=Release /p:Platform=x64 /m /v:minimal $(MSBUILD_FLAGS)
	$(MSBUILD) $(RENDER_PROJ) /p:Configuration=Release /p:Platform=x64 /m /v:minimal $(MSBUILD_FLAGS)

ffmpeg:
	powershell -NoProfile -ExecutionPolicy Bypass -File tools\fetch-ffmpeg.ps1

onnxruntime:
	powershell -NoProfile -ExecutionPolicy Bypass -File tools\fetch-onnxruntime.ps1

l10n:
	cd $(UI_DIR) && $(FLUTTER) gen-l10n

assets:
	copy /y $(UI_DIR)\assets\app_icon.ico $(UI_DIR)\windows\runner\resources\app_icon.ico

app: l10n assets onnxruntime
	@powershell -NoProfile -Command "(Get-Content '$(UI_DIR)\pubspec.yaml') -replace '^version: .*', 'version: $(VERSION_NAME)' | Set-Content '$(UI_DIR)\pubspec.yaml'"
	cd $(UI_DIR) && $(FLUTTER) clean && $(FLUTTER) pub get && $(FLUTTER) build windows --release

installer: driver app ffmpeg
	@powershell -NoProfile -Command "(Get-Content '$(ISS_FILE)') -replace '#define MyAppVersion \".*\"', '#define MyAppVersion \"$(VERSION_NAME)\"' | Set-Content '$(ISS_FILE)'"
	$(ISCC) $(ISS_FILE)

clean:
	cd $(UI_DIR) && $(FLUTTER) clean
	if exist ViPER4WindowsAPO\build rmdir /s /q ViPER4WindowsAPO\build
	if exist build\installer rmdir /s /q build\installer
