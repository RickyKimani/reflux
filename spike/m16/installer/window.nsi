; M16 step 0: can NSIS draw reflux's own installer window (D22)? One window of
; our own size, Windows' controls, the logo at the screen's scale, light or
; dark as Windows is. It installs nothing and writes nothing but to its own
; temporary folder. LOGOS is the folder logo.py wrote.
;     makensis -DLOGOS=... -DICON=... -DOUT=... window.nsi
Unicode true
ManifestDPIAware true
ManifestSupportedOS all
XPStyle on
RequestExecutionLevel user
Name "reflux"
Caption "reflux setup"
SubCaption 3 " "
SubCaption 4 " "
SetFont "Segoe UI" 9
OutFile "${OUT}"
Icon "${ICON}"
BrandingText " "
ShowInstDetails nevershow
AutoCloseWindow true
!include nsDialogs.nsh
!include LogicLib.nsh
!include WinMessages.nsh
!include FileFunc.nsh

Page custom ready
Page instfiles "" atwork
Page custom done

Var dpi
Var dark
Var logo
Var logos
Var page
Var x
Var y
Var w
Var h

; Pixels at 100%, to pixels here.
!macro at OUTVAR PX
  System::Int64Op ${PX} * $dpi
  Pop ${OUTVAR}
  System::Int64Op ${OUTVAR} / 96
  Pop ${OUTVAR}
!macroend
!macro place HWND X Y W H
  !insertmacro at $x ${X}
  !insertmacro at $y ${Y}
  !insertmacro at $w ${W}
  !insertmacro at $h ${H}
  System::Call 'user32::SetWindowPos(p ${HWND}, p 0, i $x, i $y, i $w, i $h, i 0x14)'
!macroend
; Colours by theme. SetCtlColors takes constants alone: a variable is read as black.
!macro coloured HWND ROLE
  ${If} $dark == 1
    SetCtlColors ${HWND} ${${ROLE}_dark_ink} ${${ROLE}_dark_ground}
  ${Else}
    SetCtlColors ${HWND} ${${ROLE}_light_ink} ${${ROLE}_light_ground}
  ${EndIf}
!macroend
!define words_light_ink 0x1B1B1B
!define words_light_ground 0xFFFFFF
!define words_dark_ink 0xF2F2F2
!define words_dark_ground 0x202020
!define dim_light_ink 0x5D5D5D
!define dim_light_ground 0xFFFFFF
!define dim_dark_ink 0xB8B8B8
!define dim_dark_ground 0x202020
!define link_light_ink 0x0F5EA8
!define link_light_ground 0xFFFFFF
!define link_dark_ink 0x7CB8EC
!define link_dark_ground 0x202020
!define foot_light_ink 0x1B1B1B
!define foot_light_ground 0xF3F3F3
!define foot_dark_ink 0xF2F2F2
!define foot_dark_ground 0x2B2B2B
!macro themed HWND
  ${If} $dark == 1
    System::Call 'uxtheme::SetWindowTheme(p ${HWND}, w "DarkMode_Explorer", p 0)'
  ${EndIf}
!macroend

Function .onGUIInit
  InitPluginsDir
  SetOutPath $PLUGINSDIR
  File "${LOGOS}\*.bmp"
  System::Call 'user32::GetDpiForWindow(p $HWNDPARENT) i .s'
  Pop $dpi
  ReadRegDWORD $0 HKCU "Software\Microsoft\Windows\CurrentVersion\Themes\Personalize" AppsUseLightTheme
  StrCpy $dark 0
  StrCpy $logos light
  ${GetOptions} $CMDLINE "/dark" $1
  ${IfNot} ${Errors}
    StrCpy $0 0
  ${EndIf}
  ${GetOptions} $CMDLINE "/light" $1
  ${IfNot} ${Errors}
    StrCpy $0 1
  ${EndIf}
  ${If} $0 == 0
    StrCpy $dark 1
    StrCpy $logos dark
    System::Call 'dwmapi::DwmSetWindowAttribute(p $HWNDPARENT, i 20, *i 1, i 4)'
  ${EndIf}
  ; Our size, in the middle of the screen: 460 by 340 inside at 100%.
  !insertmacro at $w 460
  !insertmacro at $h 340
  System::Call '*(i 0, i 0, i $w, i $h) p .r0'
  System::Call 'user32::AdjustWindowRectExForDpi(p r0, i 0x10CA0000, i 0, i 0x10101, i $dpi)'
  System::Call '*$0(i .r1, i .r2, i .r3, i .r4)'
  System::Free $0
  IntOp $w $3 - $1
  IntOp $h $4 - $2
  System::Call 'user32::GetSystemMetrics(i 0) i .r5'
  System::Call 'user32::GetSystemMetrics(i 1) i .r6'
  IntOp $x $5 - $w
  IntOp $x $x / 2
  IntOp $y $6 - $h
  IntOp $y $y / 2
  System::Call 'user32::SetWindowPos(p $HWNDPARENT, p 0, i $x, i $y, i $w, i $h, i 0x14)'
  !insertmacro coloured $HWNDPARENT foot
  ; What the wizard has and we don't: its lines, its Back, its branding.
  ${ForEach} $0 1028 1256 + 228
    GetDlgItem $1 $HWNDPARENT $0
    ShowWindow $1 0
  ${Next}
  GetDlgItem $1 $HWNDPARENT 1035
  ShowWindow $1 0
  ; NSIS shows its Back again on every page after the first, so it goes out of sight.
  GetDlgItem $1 $HWNDPARENT 3
  !insertmacro place $1 -400 0 88 28
  GetDlgItem $1 $HWNDPARENT 1
  !insertmacro place $1 356 298 88 28
  !insertmacro themed $1
  !insertmacro coloured $1 foot
  GetDlgItem $1 $HWNDPARENT 2
  !insertmacro place $1 260 298 88 28
  !insertmacro themed $1
  !insertmacro coloured $1 foot
  GetDlgItem $1 $HWNDPARENT 1018
  !insertmacro place $1 0 0 460 284
FunctionEnd

!macro picture KIND X Y W H
  StrCpy $0 100
  ${ForEach} $1 100 300 + 25
    IntOp $2 $1 * 96
    IntOp $2 $2 / 100
    ${If} $2 <= $dpi
    ${AndIf} ${FileExists} "$PLUGINSDIR\${KIND}-$logos-$1.bmp"
      StrCpy $0 $1
    ${EndIf}
  ${Next}
  ${NSD_CreateBitmap} 0 0 0 0 ""
  Pop $logo
  !insertmacro place $logo ${X} ${Y} ${W} ${H}
  ${NSD_SetBitmap} $logo "$PLUGINSDIR\${KIND}-$logos-$0.bmp" $3
!macroend
!macro words TEXT X Y W H COLOUR
  ${NSD_CreateLabel} 0 0 0 0 "${TEXT}"
  Pop $0
  !insertmacro place $0 ${X} ${Y} ${W} ${H}
  !insertmacro coloured $0 ${COLOUR}
!macroend
!macro begin
  nsDialogs::Create 1018
  Pop $page
  !insertmacro place $page 0 0 460 284
  !insertmacro coloured $page words
!macroend

Function ready
  !insertmacro begin
  !insertmacro picture stacked 182 62 96 116
  !insertmacro words "Version 0.14.0, needs 24 MB" 0 196 460 18 dim
  ${NSD_AddStyle} $0 ${SS_CENTER}
  ${NSD_CreateLink} 0 0 0 0 "Options"
  Pop $0
  !insertmacro place $0 32 250 60 18
  !insertmacro coloured $0 link
  GetDlgItem $0 $HWNDPARENT 1
  SendMessage $0 ${WM_SETTEXT} 0 "STR:Install"
  GetDlgItem $0 $HWNDPARENT 2
  ShowWindow $0 0
  nsDialogs::Show
FunctionEnd

Function atwork
  FindWindow $page "#32770" "" $HWNDPARENT
  !insertmacro place $page 0 0 460 284
  !insertmacro coloured $page words
  GetDlgItem $0 $page 1031
  ShowWindow $0 0
  GetDlgItem $0 $page 1006
  !insertmacro place $0 32 124 396 18
  !insertmacro coloured $0 dim
  GetDlgItem $0 $page 1004
  !insertmacro place $0 32 104 396 6
  ; Windows' theme makes a bar green and thick: ours is the logo's teal, flat.
  System::Call 'uxtheme::SetWindowTheme(p $0, w " ", w " ")'
  ${If} $dark == 1
    SendMessage $0 ${PBM_SETBARCOLOR} 0 0xCFC34C
    SendMessage $0 ${PBM_SETBKCOLOR} 0 0x454545
  ${Else}
    SendMessage $0 ${PBM_SETBARCOLOR} 0 0x786E0E
    SendMessage $0 ${PBM_SETBKCOLOR} 0 0xE6E6E6
  ${EndIf}
  System::Call 'user32::SetWindowLong(p $0, i -20, i 0)'
  GetDlgItem $0 $HWNDPARENT 1
  ShowWindow $0 0
FunctionEnd

Section
  SetDetailsPrint textonly
  DetailPrint "Copying the compounds' data"
  Sleep 2500
  DetailPrint "Putting reflux in the Start menu"
  Sleep 300
SectionEnd

Function done
  !insertmacro begin
  !insertmacro picture horizontal 32 24 130 48
  !insertmacro words "reflux is ready" 32 88 396 24 words
  CreateFont $1 "Segoe UI Semibold" 12 600
  SendMessage $0 ${WM_SETFONT} $1 1
  ${NSD_CreateCheckbox} 0 0 0 0 "Put it on the desktop"
  Pop $0
  !insertmacro place $0 32 128 200 20
  !insertmacro themed $0
  !insertmacro coloured $0 words
  GetDlgItem $0 $HWNDPARENT 1
  SendMessage $0 ${WM_SETTEXT} 0 "STR:Open reflux"
  ShowWindow $0 5
  GetDlgItem $0 $HWNDPARENT 2
  SendMessage $0 ${WM_SETTEXT} 0 "STR:Close"
  EnableWindow $0 1
  ShowWindow $0 5
  nsDialogs::Show
FunctionEnd
