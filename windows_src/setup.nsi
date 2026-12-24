; 喵载电脑版安装包。在 Linux 上用 makensis 做（build.yml 的 installer 那一步）：
;   makensis -DVER=1.7.2 -DAPP=/解开的程序文件夹 -DOUT=/要生成的.exe windows_src/setup.nsi
; 只装给当前用户，不要管理员权限。存档在 %APPDATA%\com.xiuzhu\bili_helper，安装、卸载都不碰它
Unicode true
!include "MUI2.nsh"
!include "LogicLib.nsh"
!include "FileFunc.nsh"

!define NAME "喵载"
!define EXE "bili_helper.exe"
!define UNKEY "Software\Microsoft\Windows\CurrentVersion\Uninstall\MiaoZai"
!define MUTEX "Local\com.xiuzhu.miaozai.single"

Name "${NAME}"
OutFile "${OUT}"
InstallDir "$LOCALAPPDATA\Programs\MiaoZai"
InstallDirRegKey HKCU "Software\MiaoZai" "InstallDir"
RequestExecutionLevel user
ManifestDPIAware true
!ifdef QUICK ; 只在自己试的时候用，省一分钟
SetCompressor zlib
!else
SetCompressor /SOLID lzma
!endif
BrandingText "喵载 ${VER}"
VIProductVersion "${VER}.0"
VIAddVersionKey /LANG=2052 "ProductName" "${NAME}"
VIAddVersionKey /LANG=2052 "FileDescription" "喵载安装程序"
VIAddVersionKey /LANG=2052 "FileVersion" "${VER}"
VIAddVersionKey /LANG=2052 "LegalCopyright" "GPL-3.0"

!define MUI_ICON "../branding/windows/app_icon.ico"
!define MUI_UNICON "../branding/windows/app_icon.ico"
!define MUI_ABORTWARNING
!define MUI_WELCOMEFINISHPAGE_BITMAP "../branding/windows/setup_side.bmp"
!define MUI_WELCOMEFINISHPAGE_BITMAP_STRETCH FitControl
!define MUI_UNWELCOMEFINISHPAGE_BITMAP "../branding/windows/setup_side.bmp"
!define MUI_WELCOMEPAGE_TITLE "装喵载 ${VER}"
!define MUI_WELCOMEPAGE_TEXT "只装给你自己用，不需要管理员权限。$\r$\n$\r$\n以前用压缩包版的，存档会接着用，不用搬。$\r$\n$\r$\n喵载正开着的话，会先帮你存好再关掉。"
!define MUI_FINISHPAGE_RUN "$INSTDIR\${EXE}"
!define MUI_FINISHPAGE_RUN_TEXT "现在就打开喵载"

!insertmacro MUI_PAGE_WELCOME
!insertmacro MUI_PAGE_DIRECTORY
!insertmacro MUI_PAGE_COMPONENTS
!insertmacro MUI_PAGE_INSTFILES
!insertmacro MUI_PAGE_FINISH
!insertmacro MUI_UNPAGE_CONFIRM
!insertmacro MUI_UNPAGE_INSTFILES
!insertmacro MUI_LANGUAGE "SimpChinese"

; 喵载还开着就请它自己存好退出；叫不动就让人手动关，不硬杀
!macro CloseApp UN
Function ${UN}CloseApp
  ; 只叫安装包装出来的：更早的压缩包版不认 --quit，会真的打开一个
  ${If} ${FileExists} "$INSTDIR\uninstall.exe"
    ExecWait '"$INSTDIR\${EXE}" --quit'
  ${EndIf}
  StrCpy $R1 0
  ${Do}
    System::Call 'kernel32::OpenMutexW(i 0x100000, i 0, w "${MUTEX}") p .R0'
    ${If} $R0 P= 0
      ${ExitDo}
    ${EndIf}
    System::Call 'kernel32::CloseHandle(p R0)'
    Sleep 300
    IntOp $R1 $R1 + 1
    ${If} $R1 > 30
      StrCpy $R1 0
      MessageBox MB_RETRYCANCEL|MB_ICONEXCLAMATION "喵载还开着。$\r$\n$\r$\n右键右下角「^」里那只猫，点「退出」，再点「重试」。" /SD IDCANCEL IDRETRY +2
      Abort
    ${EndIf}
  ${Loop}
FunctionEnd
!macroend
!insertmacro CloseApp ""
!insertmacro CloseApp "un."

Section "喵载" SecMain
  SectionIn RO
  Call CloseApp
  SetOutPath "$INSTDIR"
  ; 旧版的资源先清掉，免得新旧混在一起。只清自己放进去的
  RMDir /r "$INSTDIR\data"
  Delete "$INSTDIR\*.dll"
  File /r "${APP}/*"
  WriteUninstaller "$INSTDIR\uninstall.exe"
  CreateShortcut "$SMPROGRAMS\${NAME}.lnk" "$INSTDIR\${EXE}"
  WriteRegStr HKCU "Software\MiaoZai" "InstallDir" "$INSTDIR"
  WriteRegStr HKCU "${UNKEY}" "DisplayName" "${NAME}"
  WriteRegStr HKCU "${UNKEY}" "DisplayVersion" "${VER}"
  WriteRegStr HKCU "${UNKEY}" "DisplayIcon" "$INSTDIR\${EXE}"
  WriteRegStr HKCU "${UNKEY}" "Publisher" "秀猪"
  WriteRegStr HKCU "${UNKEY}" "URLInfoAbout" "https://github.com/xiuzhua/bili-helper"
  WriteRegStr HKCU "${UNKEY}" "InstallLocation" "$INSTDIR"
  WriteRegStr HKCU "${UNKEY}" "UninstallString" '"$INSTDIR\uninstall.exe"'
  WriteRegStr HKCU "${UNKEY}" "QuietUninstallString" '"$INSTDIR\uninstall.exe" /S'
  WriteRegDWORD HKCU "${UNKEY}" "NoModify" 1
  WriteRegDWORD HKCU "${UNKEY}" "NoRepair" 1
  ${GetSize} "$INSTDIR" "/S=0K" $0 $1 $2
  IntFmt $0 "0x%08X" $0
  WriteRegDWORD HKCU "${UNKEY}" "EstimatedSize" "$0"
SectionEnd

Section "桌面放一个图标" SecDesk
  CreateShortcut "$DESKTOP\${NAME}.lnk" "$INSTDIR\${EXE}"
SectionEnd

Section "Uninstall"
  Call un.CloseApp
  ; 一样一样删自己放的，不整个删文件夹：万一装在了放着别的东西的地方
  RMDir /r "$INSTDIR\data"
  RMDir /r "$INSTDIR\ffmpeg"
  Delete "$INSTDIR\*.dll"
  Delete "$INSTDIR\${EXE}"
  Delete "$INSTDIR\uninstall.exe"
  RMDir "$INSTDIR"
  Delete "$SMPROGRAMS\${NAME}.lnk"
  Delete "$DESKTOP\${NAME}.lnk"
  DeleteRegKey HKCU "${UNKEY}"
  DeleteRegKey HKCU "Software\MiaoZai"
  DeleteRegValue HKCU "Software\Microsoft\Windows\CurrentVersion\Run" "MiaoZai"
SectionEnd

Function un.onUninstSuccess
  MessageBox MB_OK "喵载卸掉了。$\r$\n$\r$\n单词、歌单、下载好的视频都还在。以后再装，接着用。" /SD IDOK
FunctionEnd
