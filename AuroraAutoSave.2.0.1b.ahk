; Aurora AutoSave 2.0.1b
; Saves Aurora by control handle with dual trigger conditions:
; 1) real elapsed minutes, or 2) in-game elapsed days.
; Includes retry logic and a live debug panel.
#SingleInstance, force
#Persistent

; Control targeting and save verification settings.
targetSaveX := 1136
targetSaveY := 55
toleranceX := 6
toleranceY := 6
expectedW := 48
expectedH := 48
sizeTolerance := 3
maxDistancePx := 10
autosave := 0
dbFilePath := A_ScriptDir "\AuroraDB.db"
saveVerifyTimeoutMs := 10000
saveVerifyPollMs := 500

; Master debug switch: 1=show debug window + tray notifications + debug hotkeys, 0=disable.
debugEnabled := 0
debugRetryNotify := debugEnabled

autosaveCheckMs := 5000
last_real_save_tick := 0
last_saved_ingame_day := 0
timeAutosave_minutes := 0
timeAutosave_days := 0
last_real_save_clock := ""
debug_save_state := "Idle"
debug_last_trigger_reason := "Startup"
debug_last_error := ""
debug_last_result := "None yet"
debug_cached_ctrl := ""
debug_last_find_ctrl := ""
debug_last_find_meta := "No find yet"
debug_last_find_details := ""


; Detect supported Aurora process and capture its window class.
if WinExist("ahk_exe AuroraPatch.exe")
{
	aurora_launched := 1
	WinGetClass, aurora_class_temp, ahk_exe AuroraPatch.exe
	aurora_class := "ahk_class " aurora_class_temp
}	

else if WinExist("ahk_exe Aurora.exe")
{
	aurora_launched := 1
	WinGetClass, aurora_class_temp, ahk_exe Aurora.exe
	aurora_class := "ahk_class " aurora_class_temp
}

else
	aurora_launched := 0



; Main startup flow when Aurora is running.
if(aurora_launched = 1)
{
	aurora_title_date_text := ""
	aurora_days_since_0001 := ""
		
	; Locate the primary game window (prefer title containing "Racial Wealth").
	WinGet, WinList, List, %aurora_class%
	loop, % WinList
	{
		WinGetTitle, winTitle, % "ahk_id " WinList%A_Index%
		
		if InStr(winTitle, "Racial Wealth")
		{
			aurora_main_id := "ahk_id " WinList%A_Index%
			break
		}
	}

	if (aurora_main_id = "")
		aurora_main_id := "ahk_id " WinList1

	; Parse in-game date from title and initialize save baselines.
	WinGetTitle, currentAuroraTitle, %aurora_main_id%
	if !ParseAuroraTitleDateToDayNumber(currentAuroraTitle, aurora_days_since_0001, aurora_title_date_text)
	{
		MsgBox, 48, AuroraSaveGame, Could not parse date from Aurora title:`n%currentAuroraTitle%
		ExitApp
	}
	last_saved_ingame_day := aurora_days_since_0001
	last_real_save_tick := A_TickCount
	last_real_save_clock := A_Now

	; Resolve initial save control near configured coordinates.
	save_form := FindBestSaveControl(aurora_main_id, targetSaveX, targetSaveY, toleranceX, toleranceY, expectedW, expectedH, sizeTolerance, maxDistancePx, save_debug)
	if (save_form = "")
	{
		MsgBox, 48, AuroraSaveGame, Save control not found near (%targetSaveX%,%targetSaveY%).`n`n%save_debug%
		ExitApp
	}
	debug_cached_ctrl := save_form
	if !FileExist(dbFilePath)
	{
		MsgBox, 48, AuroraSaveGame, Could not find database file:`n%dbFilePath%
		ExitApp
	}

	; Optional live diagnostics window.
	if (debugEnabled = 1)
	{
		InitDebugWindow()
		SetTimer, DebugRefresh, 1000
	}

	MsgBox, 4, Welcome to AuroraSaveGame !, Do you want to activate AutoSave ?

	; Collect autosave thresholds from user.
	ifMsgBox Yes
	{
		autosave :=1
		done := False
		Loop
		{
		InputBox, timeAutosave, Welcome to AuroraSaveGame !, Time in minutes for autosave (min 1) :
		If ErrorLevel
			ExitApp
		If timeAutosave is integer
		{
			If (timeAutosave > 0)
				done := True
			Else MsgBox, 48, Error, Please enter an integer > 0.			
		}
		
		Else MsgBox, 48, Error, Please enter an integer.
		} Until done

		done := False
		Loop
		{
		InputBox, timeAutosaveDays, Welcome to AuroraSaveGame !, Ingame time in days for autosave (min 1) :
		If ErrorLevel
			ExitApp
		If timeAutosaveDays is integer
		{
			If (timeAutosaveDays > 0)
				done := True
			Else MsgBox, 48, Error, Please enter an integer > 0.
		}
		Else MsgBox, 48, Error, Please enter an integer.
		} Until done
		
		MsgBox, 0, Welcome to AuroraSaveGame !, You can use CTRL + Q from any Aurora screen to save. `nAutosave when either:`n- %timeAutosave% real minutes elapsed`n- %timeAutosaveDays% ingame days elapsed
		timeAutosave_minutes := timeAutosave * 60000
		timeAutosave_days := timeAutosaveDays
	}

	else
	{
		MsgBox, 0, Welcome to AuroraSaveGame !, You can use CTRL + Q from main Aurora screen to save. `nNo autosave enabled.
	}


	; Periodic condition checker: trigger save when real OR in-game threshold is met.
	if (autosave =1)
	{
		SetTimer, Autosave, %autosaveCheckMs%

		Autosave:
		{	
			if !WinExist(aurora_class)
				ExitApp

			WinGetTitle, currentAuroraTitle, %aurora_main_id%
			current_ingame_day := ""
			if !ParseAuroraTitleDateToDayNumber(currentAuroraTitle, current_ingame_day, current_date_text)
				return

			real_due := ((A_TickCount - last_real_save_tick) >= timeAutosave_minutes)
			ingame_due := ((current_ingame_day - last_saved_ingame_day) >= timeAutosave_days)
			if !(real_due || ingame_due)
				return

			if (real_due && ingame_due)
				debug_last_trigger_reason := "Autosave: real+ingame due"
			else if (real_due)
				debug_last_trigger_reason := "Autosave: real-time due"
			else
				debug_last_trigger_reason := "Autosave: ingame-days due"

			if !TryClickSave(aurora_main_id, save_form, targetSaveX, targetSaveY, toleranceX, toleranceY, expectedW, expectedH, sizeTolerance, maxDistancePx)
				MsgBox, 48, AuroraSaveGame, Autosave click failed and rescan did not find save control.
			else
			{
				last_real_save_tick := A_TickCount
				last_saved_ingame_day := current_ingame_day
				last_real_save_clock := A_Now
			}
			return			
		}						
	}	

	; Manual save hotkey.
	^q::
	{
		if !WinExist(aurora_class)
			ExitApp		
			
		debug_last_trigger_reason := "Manual (Ctrl+Q)"
		if !TryClickSave(aurora_main_id, save_form, targetSaveX, targetSaveY, toleranceX, toleranceY, expectedW, expectedH, sizeTolerance, maxDistancePx)
			MsgBox, 48, AuroraSaveGame, Save click failed and rescan did not find save control.
		else
		{
			WinGetTitle, currentAuroraTitle, %aurora_main_id%
			if ParseAuroraTitleDateToDayNumber(currentAuroraTitle, current_ingame_day, current_date_text)
				last_saved_ingame_day := current_ingame_day
			last_real_save_tick := A_TickCount
			last_real_save_clock := A_Now
		}
		
		return
	}

	; Debug hotkey: force timeout-based retry path.
	^+f::
	{
		if (debugEnabled != 1)
			return
		save_form := FindWrongButtonForDebug(aurora_main_id, targetSaveX, targetSaveY, expectedW, expectedH, sizeTolerance)
		if (save_form = "")
		{
			MsgBox, 48, AuroraSaveGame, Could not find an alternate valid button for timeout test.
			return
		}
		MsgBox, 64, AuroraSaveGame, Debug timeout test injected.`nCached control set to wrong valid button:`n%save_form%`n`nNext save should wait up to timeout, then rescan/retry.
		debug_last_trigger_reason := "Debug: timeout path injected"
		return
	}

	; Debug hotkey: force immediate retry path.
	^+g::
	{
		if (debugEnabled != 1)
			return
		save_form := "WindowsForms10.BUTTON.force_fail"
		MsgBox, 64, AuroraSaveGame, Debug immediate retry injected.`nNext save should fail first click and immediately rescan/retry.
		debug_last_trigger_reason := "Debug: immediate retry path injected"
		return
	}

	DebugRefresh:
	{
		UpdateDebugWindow(aurora_main_id)
		return
	}
}

else
{
	MsgBox, 0, Welcome to AuroraSaveGame !, Game is not running.
	ExitApp
}

; Save attempt engine: click, verify DB change, then re-find+retry once on failure.
TryClickSave(winId, ByRef ctrl, tx, ty, tolX, tolY, ew, eh, st, maxDist)
{
	global dbFilePath, saveVerifyTimeoutMs, saveVerifyPollMs, debugRetryNotify
	global debug_save_state, debug_last_error, debug_last_result
	global debug_cached_ctrl

	debug_save_state := "Saving (attempt 1)"
	debug_last_error := ""
	debug_cached_ctrl := ctrl
	beforeSig := GetSaveFilesSignature(dbFilePath)

	ControlClick, %ctrl%, %winId%,,,, NA
	if !ErrorLevel
	{
		if WaitForSaveFilesUpdate(dbFilePath, beforeSig, saveVerifyTimeoutMs, saveVerifyPollMs)
		{
			debug_save_state := "Idle"
			debug_last_result := "Save success (attempt 1)"
			return true
		}
		debug_last_error := "No DB change after attempt 1 timeout."
		if (debugRetryNotify = 1)
			TrayTip, AuroraSaveGame, First click made no DB change before timeout. Re-finding control and retrying., 3, 1
	}
	else
	{
		debug_last_error := "ControlClick failed on attempt 1."
		if (debugRetryNotify = 1)
			TrayTip, AuroraSaveGame, First click failed immediately. Re-finding control and retrying., 3, 1
	}

	debug_save_state := "Re-finding control"
	ctrl := FindBestSaveControl(winId, tx, ty, tolX, tolY, ew, eh, st, maxDist, tmp_debug)
	if (ctrl = "")
	{
		debug_save_state := "Idle"
		debug_last_result := "Save failed"
		debug_last_error := "Rescan failed: " tmp_debug
		return false
	}

	debug_save_state := "Saving (attempt 2)"
	debug_cached_ctrl := ctrl
	beforeSig := GetSaveFilesSignature(dbFilePath)
	ControlClick, %ctrl%, %winId%,,,, NA
	if ErrorLevel
	{
		debug_save_state := "Idle"
		debug_last_result := "Save failed"
		debug_last_error := "ControlClick failed on attempt 2."
		return false
	}

	if WaitForSaveFilesUpdate(dbFilePath, beforeSig, saveVerifyTimeoutMs, saveVerifyPollMs)
	{
		debug_save_state := "Idle"
		debug_last_result := "Save success (attempt 2)"
		return true
	}

	debug_save_state := "Idle"
	debug_last_result := "Save failed"
	debug_last_error := "No DB change after attempt 2 timeout."
	if (debugRetryNotify = 1)
		TrayTip, AuroraSaveGame, Retry click also produced no DB change before timeout., 3, 1
	return false
}

; Debug GUI construction and refresh helpers.
InitDebugWindow()
{
	global
	Gui, Debug:New, +AlwaysOnTop +ToolWindow +Resize, AuroraAutoSave Debug
	Gui, Debug:Font, s9, Consolas
	Gui, Debug:Add, Text,, Game Window:
	Gui, Debug:Add, Text, vDbgGameTitle w760, -
	Gui, Debug:Add, Text,, Save State:
	Gui, Debug:Add, Text, vDbgSaveState w760, -
	Gui, Debug:Add, Text,, Last Trigger Reason:
	Gui, Debug:Add, Text, vDbgTriggerReason w760, -
	Gui, Debug:Add, Text,, Last Result:
	Gui, Debug:Add, Text, vDbgLastResult w760, -
	Gui, Debug:Add, Text,, Last Error:
	Gui, Debug:Add, Text, vDbgLastError w760, -
	Gui, Debug:Add, Text,, Cached Save Control:
	Gui, Debug:Add, Text, vDbgCachedCtrl w760, -
	Gui, Debug:Add, Text,, Cached Control Live Info:
	Gui, Debug:Add, Text, vDbgCachedCtrlInfo w760, -
	Gui, Debug:Add, Text,, Last Find Mode:
	Gui, Debug:Add, Text, vDbgFindMode w760, -
	Gui, Debug:Add, Text,, Last Find Control:
	Gui, Debug:Add, Text, vDbgFindCtrl w760, -
	Gui, Debug:Add, Text,, Last Find Details:
	Gui, Debug:Add, Text, vDbgFindDetails w760, -
	Gui, Debug:Add, Text,, Last Save Wall Clock:
	Gui, Debug:Add, Text, vDbgLastSaveClock w760, -
	Gui, Debug:Add, Text,, Last Saved Ingame Day:
	Gui, Debug:Add, Text, vDbgLastSaveIngame w760, -
	Gui, Debug:Add, Text,, Current Ingame Day:
	Gui, Debug:Add, Text, vDbgCurrentIngame w760, -
	Gui, Debug:Add, Text,, Next Real Trigger In:
	Gui, Debug:Add, Text, vDbgRealCountdown w760, -
	Gui, Debug:Add, Text,, Next Ingame Trigger In:
	Gui, Debug:Add, Text, vDbgIngameCountdown w760, -
	Gui, Debug:Add, Text,, Config:
	Gui, Debug:Add, Text, vDbgConfig w760, -
	Gui, Debug:Show, x10 y10 AutoSize
}

UpdateDebugWindow(winId)
{
	global aurora_class, autosave, timeAutosave_minutes, timeAutosave_days
	global last_real_save_tick, last_saved_ingame_day, last_real_save_clock
	global debug_save_state, debug_last_trigger_reason, debug_last_error, debug_last_result
	global saveVerifyTimeoutMs, dbFilePath
	global save_form, debug_cached_ctrl, debug_last_find_ctrl, debug_last_find_meta, debug_last_find_details

	title := ""
	if WinExist(winId)
		WinGetTitle, title, %winId%
	else
		title := "(window not found)"

	current_ingame_day := ""
	current_date_text := ""
	if ParseAuroraTitleDateToDayNumber(title, current_ingame_day, current_date_text)
		currentText := current_ingame_day " (" current_date_text ")"
	else
		currentText := "n/a"

	realCountdown := "Disabled"
	ingameCountdown := "Disabled"
	if (autosave = 1 && timeAutosave_minutes > 0)
	{
		remainingMs := timeAutosave_minutes - (A_TickCount - last_real_save_tick)
		if (remainingMs < 0)
			remainingMs := 0
		realCountdown := FormatDurationMs(remainingMs)
	}
	if (autosave = 1 && timeAutosave_days > 0)
	{
		if (current_ingame_day = "")
			ingameCountdown := "n/a (title parse failed)"
		else
		{
			remainingDays := timeAutosave_days - (current_ingame_day - last_saved_ingame_day)
			if (remainingDays < 0)
				remainingDays := 0
			ingameCountdown := remainingDays " day(s)"
		}
	}

	config := "autosave=" autosave ", realMin=" Round(timeAutosave_minutes / 60000, 2) ", ingameDays=" timeAutosave_days ", verifyTimeoutMs=" saveVerifyTimeoutMs ", db=" dbFilePath
	cachedCtrlInfo := GetControlSummary(winId, debug_cached_ctrl)

	GuiControl, Debug:, DbgGameTitle, %title%
	GuiControl, Debug:, DbgSaveState, %debug_save_state%
	GuiControl, Debug:, DbgTriggerReason, %debug_last_trigger_reason%
	GuiControl, Debug:, DbgLastResult, %debug_last_result%
	GuiControl, Debug:, DbgLastError, %debug_last_error%
	GuiControl, Debug:, DbgCachedCtrl, %debug_cached_ctrl%
	GuiControl, Debug:, DbgCachedCtrlInfo, %cachedCtrlInfo%
	GuiControl, Debug:, DbgFindMode, %debug_last_find_meta%
	GuiControl, Debug:, DbgFindCtrl, %debug_last_find_ctrl%
	GuiControl, Debug:, DbgFindDetails, %debug_last_find_details%
	GuiControl, Debug:, DbgLastSaveClock, %last_real_save_clock%
	GuiControl, Debug:, DbgLastSaveIngame, %last_saved_ingame_day%
	GuiControl, Debug:, DbgCurrentIngame, %currentText%
	GuiControl, Debug:, DbgRealCountdown, %realCountdown%
	GuiControl, Debug:, DbgIngameCountdown, %ingameCountdown%
	GuiControl, Debug:, DbgConfig, %config%
}

FormatDurationMs(ms)
{
	totalSec := Floor(ms / 1000)
	h := Floor(totalSec / 3600)
	m := Floor(Mod(totalSec, 3600) / 60)
	s := Mod(totalSec, 60)
	return h "h " m "m " s "s"
}

GetControlSummary(winId, ctrl)
{
	if (ctrl = "")
		return "(none)"

	ControlGet, isVisible, Visible,, %ctrl%, %winId%
	ControlGet, isEnabled, Enabled,, %ctrl%, %winId%
	ControlGetPos, cx, cy, cw, ch, %ctrl%, %winId%
	if (cw = "" || ch = "")
		return ctrl " | pos unavailable"

	ccx := cx + (cw // 2)
	ccy := cy + (ch // 2)
	return ctrl " | x=" cx " y=" cy " w=" cw " h=" ch " center=(" ccx "," ccy ") vis=" isVisible " en=" isEnabled
}

; Control discovery helpers.
FindBestSaveControl(winId, tx, ty, tolX, tolY, expectedW, expectedH, sizeTol, maxDist, ByRef debugOut)
{
	global debug_last_find_ctrl, debug_last_find_meta, debug_last_find_details
	debugOut := ""
	WinGet, ctrlList, ControlList, %winId%
	if (!ctrlList)
	{
		debugOut := "No controls returned."
		debug_last_find_ctrl := ""
		debug_last_find_meta := "none"
		debug_last_find_details := debugOut
		return ""
	}

	strictBestCtrl := ""
	strictBestDist := 999999
	fallbackBestCtrl := ""
	fallbackBestDist := 999999

	Loop, Parse, ctrlList, `n, `r
	{
		ctrl := A_LoopField
		if (!ctrl)
			continue
		if !InStr(ctrl, "WindowsForms10.BUTTON")
			continue

		ControlGet, isVisible, Visible,, %ctrl%, %winId%
		if (isVisible != 1)
			continue
		ControlGet, isEnabled, Enabled,, %ctrl%, %winId%
		if (isEnabled != 1)
			continue

		ControlGetPos, cx, cy, cw, ch, %ctrl%, %winId%
		if (cw <= 0 || ch <= 0)
			continue

		ccx := cx + (cw // 2)
		ccy := cy + (ch // 2)
		ddx := ccx - tx
		ddy := ccy - ty
		dist := Sqrt((ddx * ddx) + (ddy * ddy))
		dx := Abs(ddx)
		dy := Abs(ddy)

		sizeOk := true
		if (expectedW > 0 && Abs(cw - expectedW) > sizeTol)
			sizeOk := false
		if (expectedH > 0 && Abs(ch - expectedH) > sizeTol)
			sizeOk := false
		if !sizeOk
			continue

		if (dx <= tolX && dy <= tolY)
		{
			if (dist < strictBestDist)
			{
				strictBestDist := dist
				strictBestCtrl := ctrl
			}
			continue
		}

		if (dist <= maxDist && dist < fallbackBestDist)
		{
			fallbackBestDist := dist
			fallbackBestCtrl := ctrl
		}
	}

	if (strictBestCtrl != "")
	{
		ctrlSummary := GetControlSummary(winId, strictBestCtrl)
		debugOut := "Strict match d=" Round(strictBestDist, 2) " | " ctrlSummary
		debug_last_find_ctrl := strictBestCtrl
		debug_last_find_meta := "strict"
		debug_last_find_details := debugOut
		return strictBestCtrl
	}

	if (fallbackBestCtrl != "")
	{
		ctrlSummary := GetControlSummary(winId, fallbackBestCtrl)
		debugOut := "Fallback match d=" Round(fallbackBestDist, 2) " | " ctrlSummary
		debug_last_find_ctrl := fallbackBestCtrl
		debug_last_find_meta := "fallback"
		debug_last_find_details := debugOut
		return fallbackBestCtrl
	}

	debugOut := "No matching visible+enabled button near target."
	debug_last_find_ctrl := ""
	debug_last_find_meta := "none"
	debug_last_find_details := debugOut
	return ""
}

FindWrongButtonForDebug(winId, tx, ty, expectedW, expectedH, sizeTol)
{
	WinGet, ctrlList, ControlList, %winId%
	if (!ctrlList)
		return ""

	bestCtrl := ""
	bestDist := -1

	Loop, Parse, ctrlList, `n, `r
	{
		ctrl := A_LoopField
		if (!ctrl)
			continue
		if !InStr(ctrl, "WindowsForms10.BUTTON")
			continue

		ControlGet, isVisible, Visible,, %ctrl%, %winId%
		if (isVisible != 1)
			continue
		ControlGet, isEnabled, Enabled,, %ctrl%, %winId%
		if (isEnabled != 1)
			continue

		ControlGetPos, cx, cy, cw, ch, %ctrl%, %winId%
		if (cw <= 0 || ch <= 0)
			continue

		sizeOk := true
		if (expectedW > 0 && Abs(cw - expectedW) > sizeTol)
			sizeOk := false
		if (expectedH > 0 && Abs(ch - expectedH) > sizeTol)
			sizeOk := false
		if !sizeOk
			continue

		ccx := cx + (cw // 2)
		ccy := cy + (ch // 2)
		ddx := ccx - tx
		ddy := ccy - ty
		dist := Sqrt((ddx * ddx) + (ddy * ddy))

		if (dist > bestDist)
		{
			bestDist := dist
			bestCtrl := ctrl
		}
	}

	return bestCtrl
}

; Save verification signature across DB + WAL/JOURNAL files.
GetSaveFilesSignature(dbPath)
{
	sig := ""
	sig .= GetOneFileSignature(dbPath) "|"
	sig .= GetOneFileSignature(dbPath "-wal") "|"
	sig .= GetOneFileSignature(dbPath "-journal")
	return sig
}

GetOneFileSignature(path)
{
	if !FileExist(path)
		return path ":missing"

	FileGetTime, t, %path%, M
	FileGetSize, s, %path%
	return path ":" t ":" s
}

WaitForSaveFilesUpdate(dbPath, beforeSig, timeoutMs, pollMs)
{
	if (beforeSig = "")
		return false

	start := A_TickCount
	Loop
	{
		nowSig := GetSaveFilesSignature(dbPath)
		if (nowSig != "" && nowSig != beforeSig)
			return true

		if ((A_TickCount - start) >= timeoutMs)
			return false

		Sleep, %pollMs%
	}
}

; In-game date parsing and calendar math helpers.
ParseAuroraTitleDateToDayNumber(title, ByRef dayNumber, ByRef dateText)
{
	if !RegExMatch(title, "i)(\d{1,2})\s+(January|February|March|April|May|June|July|August|September|October|November|December)\s+(\d{4})", m)
		return false

	day := m1 + 0
	monthName := m2
	year := m3 + 0
	dateText := m1 " " m2 " " m3

	month := MonthNameToNumber(monthName)
	if (month = 0)
		return false
	if (year < 1 || day < 1)
		return false

	maxDay := DaysInMonth(year, month)
	if (day > maxDay)
		return false

	dayNumber := DaysSince00010101(year, month, day)
	return true
}

MonthNameToNumber(name)
{
	StringLower, n, name
	if (n = "january")
		return 1
	if (n = "february")
		return 2
	if (n = "march")
		return 3
	if (n = "april")
		return 4
	if (n = "may")
		return 5
	if (n = "june")
		return 6
	if (n = "july")
		return 7
	if (n = "august")
		return 8
	if (n = "september")
		return 9
	if (n = "october")
		return 10
	if (n = "november")
		return 11
	if (n = "december")
		return 12
	return 0
}

IsLeapYear(year)
{
	if (Mod(year, 400) = 0)
		return true
	if (Mod(year, 100) = 0)
		return false
	return (Mod(year, 4) = 0)
}

DaysInMonth(year, month)
{
	static monthDays := "31,28,31,30,31,30,31,31,30,31,30,31"
	StringSplit, md, monthDays, `,
	days := md%month%
	if (month = 2 && IsLeapYear(year))
		days := 29
	return days
}

DaysSince00010101(year, month, day)
{
	y := year - 1
	total := (y * 365) + Floor(y / 4) - Floor(y / 100) + Floor(y / 400)

	Loop, 12
	{
		i := A_Index
		if (i >= month)
			break
		total += DaysInMonth(year, i)
	}

	total += (day - 1)
	return total
}
