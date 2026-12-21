#Requires AutoHotkey v2.0
;
; =============================================================================
; AutoHotkeyUX.ahk
; クリップボード履歴・定型文・テキスト変換・読み上げ・Google 翻訳などの
; AutoHotkey v2 ユーティリティ（共通本体・個人情報なし）
;
; 【個人設定ファイル】
;   住所・メールなどの定型文、ファイル操作メニュー、エディタの場所は
;   本体と同じフォルダの AutoHotkeyUX_<名前>.ini（例: AutoHotkeyUX_YourName.ini）に書きます。
;   書き方の見本は AutoHotkeyUX_ini_template.txt を参照してください。
;   ・各PCには自分の ini を1つだけ置きます（本体は AutoHotkeyUX_*.ini を自動で探します）。
;   ・ini は UTF-8 で保存してください。ini は人に渡さないでください。
;   ・ini が無いときは、ペーストメニューに案内が出るだけで、ほかの機能は動きます。
;
; 【配置先】
;   書き込み可能な任意のフォルダに、本体・ini を一緒に置いてください（例: ドキュメント配下）。
;   クリップボード履歴 clip_history.txt も同じフォルダに作られます（平文。取り扱い注意）。
;
; 【1. AutoHotkey v2 のインストール】
;   PowerShell または コマンド プロンプトで:
;     winget install --id AutoHotkey.AutoHotkey --exact
;   インストール後、本スクリプトをダブルクリックするか、
;   AutoHotkeyUX.exe / AutoHotkey64.exe から読み込んでください。
;
; 【2. NaturalVoiceSAPIAdapter（必須・読み上げ用）】
;   Windows の Natural 声（Nanami / Sonia など）を SAPI 経由で使うため必要です。
;   winget では入りません。次から入手して手動インストールしてください:
;     https://github.com/gexgd0419/NaturalVoiceSAPIAdapter
;   アダプタの DLL は一時フォルダではなく、消えない場所に置いてください。
;
; 【3. 音声 Nanami / Sonia（必須・読み上げ用）】
;   和文読上: Microsoft Nanami (Natural) — 日本語
;   英文読上: Microsoft Sonia (Natural) — 英語（英国）
;   入れ方の例:
;     設定 → アクセシビリティ → ナレーター → 自然な音声を追加
;     から Nanami（日本語）と Sonia（英語・英国）をインストール
;   ※ Online 版ではなく、ローカルの Natural 声を使います。
;
; 【その他】
;   ・日本翻訳 / 英語翻訳はネット接続が必要です（Google 翻訳の非公式エンドポイント）。
;   ・エラーは %TEMP%\AutoHotkeyUX.log（UTF-8）に記録されます。
;   ・翻訳は別プロセスで行うので、通信中もほかのホットキーは使えます。
;   ・Google 翻訳が失敗したとき、ini の [Settings] に DeepLApiKey= があれば DeepL で翻訳します。
;   ・スタートアップ起動は以下のフォルダにショートカットを配置してください。
;      %AppData%\Microsoft\Windows\Start Menu\Programs\Startup
; =============================================================================
;
; 本体と読み上げ・翻訳ワーカーが同一スクリプトを共存起動するため Off
#SingleInstance Off

; /tts ワーカー起動（Nanami / Sonia=64bit）。Speak 中のホットキー誤動作防止のため Suspend
if (A_Args.Length >= 1 && A_Args[1] = "/tts") {
    Suspend(true)
    TtsWorkerMain(A_Args.Length >= 2 ? A_Args[2] : "jp")
    ExitApp
}

; /translate ワーカー起動（翻訳の通信中も本体のホットキーが止まらないよう別プロセスで翻訳）
if (A_Args.Length >= 3 && A_Args[1] = "/translate") {
    Suspend(true)
    TranslateWorkerMain(A_Args[2], A_Args[3])
    ExitApp
}

Persistent

; 同じスクリプト（旧版 AutoHotkeyUX_OLD.ahk なども含む）が先に動いていたら終了させる
; （#SingleInstance Off は読み上げ・翻訳ワーカーのために必要なので、本体の二重起動はここで防ぐ）
CloseOtherMainInstances()

; A_PriorKey（直前に押したキー）でタップを判定するため、キーとマウスのフックを入れる
InstallKeybdHook()
InstallMouseHook()

; 設定値
logFile := A_ScriptDir "\clip_history.txt"
doubleTapThreshold := 350  ; ダブルタップ判定：1回目に離してから2回目に離すまで(ms)。ini の DoubleTapMs で変更可
tapMaxPress := 250  ; 1回の「タップ」とみなす押している時間の上限(ms)。ini の TapMaxPressMs で変更可
maxHistorySize := 30  ; 最大履歴数

; グローバル変数の初期化
modTap := Map("Ctrl", {down: false, downAt: 0, lastTapAt: 0}
    , "Shift", {down: false, downAt: 0, lastTapAt: 0})  ; Ctrl / Shift のタップ状態
menuOpen := false  ; メニュー表示中（Esc で閉じる用）
clipArray := []  ; 履歴配列
currentIndex := 0  ; 現在の履歴位置
fifoMode := false  ; FIFOモード状態
fifoIndex := 0  ; FIFOモード時の現在位置
fifoHotkey := "^v"  ; FIFOペースト用ホットキー
ttsWorkerPid := 0  ; 読み上げ用ワーカー PID
translateJob := 0  ; 実行中の翻訳ワーカー（なければ 0）
voiceGui := 0  ; 音声入力の小窓（開いていなければ 0）

; 配列を初期化
Loop maxHistorySize {
    clipArray.Push("")
}

; スクリプト起動時にファイルから履歴を復元
LoadHistoryFromFile()

; 個人設定（AutoHotkeyUX_<名前>.ini）を読み込む
personalIniPath := FindPersonalIni()
personal := LoadPersonalIni(personalIniPath)
if personal.Settings.Has("DoubleTapMs") && IsInteger(personal.Settings["DoubleTapMs"])
    doubleTapThreshold := Integer(personal.Settings["DoubleTapMs"])
if personal.Settings.Has("TapMaxPressMs") && IsInteger(personal.Settings["TapMaxPressMs"])
    tapMaxPress := Integer(personal.Settings["TapMaxPressMs"])

; クリップボード変更監視
OnClipboardChange(ClipChanged)
ClipChanged(Type) {
    if (Type = 1) {  ; テキスト形式のみ処理
        if IsClipboardPrivate()  ; パスワード管理ソフトなどのコピーは履歴に残さない
            return
        try
            AddTextToClipHistory(A_Clipboard)
    }
}

; クリップボードに「記録しないで」の印が付いているか
;   ExcludeClipboardContentFromMonitorProcessing … 付いていれば記録しない（KeePass など）
;   CanIncludeInClipboardHistory = 0             … 履歴に入れない指定（Bitwarden・1Password など）
IsClipboardPrivate() {
    static fmtExclude := DllCall("RegisterClipboardFormat", "Str", "ExcludeClipboardContentFromMonitorProcessing", "UInt")
    static fmtCanInclude := DllCall("RegisterClipboardFormat", "Str", "CanIncludeInClipboardHistory", "UInt")
    if DllCall("IsClipboardFormatAvailable", "UInt", fmtExclude)
        return true
    if !DllCall("IsClipboardFormatAvailable", "UInt", fmtCanInclude)
        return false
    ; 値が 0 なら「履歴に入れない」。開けなかったときは安全側（記録しない）にする
    opened := false
    Loop 5 {
        if DllCall("OpenClipboard", "Ptr", A_ScriptHwnd) {
            opened := true
            break
        }
        Sleep(20)
    }
    if !opened
        return true
    allow := 1
    try {
        h := DllCall("GetClipboardData", "UInt", fmtCanInclude, "Ptr")
        if h {
            ptr := DllCall("GlobalLock", "Ptr", h, "Ptr")
            if ptr {
                allow := NumGet(ptr, "UInt")
                DllCall("GlobalUnlock", "Ptr", h)
            }
        }
    }
    DllCall("CloseClipboard")
    return (allow = 0)
}

; テキストをクリップボード履歴に追加（ClipChanged 本体・手動コピー用）
AddTextToClipHistory(text) {
    global logFile, clipArray, currentIndex, maxHistorySize
    if (text == "" || StrLen(text) >= 204800)
        return
    if (currentIndex > 0 && clipArray[1] == text)
        return
    if (currentIndex > 0) {
        Loop currentIndex {
            i := currentIndex - A_Index + 1
            if (i + 1 <= maxHistorySize)
                clipArray[i + 1] := clipArray[i]
        }
    }
    clipArray[1] := text
    if (currentIndex < maxHistorySize)
        currentIndex++
    FileAppend "========================================`n", logFile
    FileAppend text "`n", logFile
}

;
; Ctrl / Shift のダブルタップ
;   ・「短く押して離す」を1回のタップとし、2回目を離した時点でメニューを出す
;   ・押しっぱなし（キーリピート）は無視する → 長押しでメニューが出ない
;   ・押している間にほかのキーやクリックがあったら（Ctrl+C、Shift+クリックなど）タップにしない
;   ・時間の調整は ini の [Settings] DoubleTapMs / TapMaxPressMs
;
~Ctrl::ModTapDown("Ctrl")
~Ctrl Up::ModTapUp("Ctrl", ShowClipHistory)
~Shift::ModTapDown("Shift")
~Shift Up::ModTapUp("Shift", ShowTemplateMenu)

ModTapDown(name) {
    global modTap
    st := modTap[name]
    if st.down  ; キーリピート（押しっぱなし）は無視
        return
    st.down := true
    st.downAt := A_TickCount
}

ModTapUp(name, action) {
    global modTap, doubleTapThreshold, tapMaxPress
    st := modTap[name]
    pressedMs := A_TickCount - st.downAt
    st.down := false
    ; 直前に押したキーがその修飾キー自身でなければ（Ctrl+C など）タップではない
    ownKey := (name = "Ctrl") ? "i)^[LR]Control$" : "i)^[LR]Shift$"
    if (pressedMs > tapMaxPress || !RegExMatch(A_PriorKey, ownKey)) {
        st.lastTapAt := 0
        return
    }
    if (st.lastTapAt && A_TickCount - st.lastTapAt <= doubleTapThreshold) {
        st.lastTapAt := 0
        action()
    } else {
        st.lastTapAt := A_TickCount
    }
}

; メニューを表示（表示中は Esc で閉じられる）
ShowPopupMenu(m, x, y) {
    global menuOpen
    menuOpen := true
    try m.Show(x, y)
    menuOpen := false
}

#HotIf menuOpen
Esc::DllCall("EndMenu")
#HotIf

; 先に動いている本体（AutoHotkeyUX*.ahk）を終了させる。読み上げ・翻訳ワーカーは残す
CloseOtherMainInstances() {
    prevDHW := A_DetectHiddenWindows
    DetectHiddenWindows(true)
    myPid := ProcessExist()
    for hwnd in WinGetList("ahk_class AutoHotkey") {
        try {
            title := WinGetTitle(hwnd)
            pid := WinGetPID(hwnd)
        } catch {
            continue
        }
        if (pid = myPid)
            continue
        if !RegExMatch(title, "i)\\AutoHotkeyUX[^\\]*\.ahk - AutoHotkey")
            continue
        if IsWorkerProcess(pid)
            continue
        try WinClose(hwnd)
    }
    DetectHiddenWindows(prevDHW)
}

; /tts・/translate で起動されたワーカーか
IsWorkerProcess(pid) {
    try {
        for proc in ComObjGet("winmgmts:").ExecQuery("Select CommandLine from Win32_Process where ProcessId=" pid)
            return RegExMatch(proc.CommandLine, "i)\s/(tts|translate)\b") > 0
    }
    return false
}

; 番号表示用の関数
GetDisplayNumber(index) {
    if (index <= 9) {
        return String(index)
    } else if (index == 10) {
        return "0"
    } else {
        ; 11以降はアルファベット（A, B, C...）
        return Chr(65 + (index - 11))  ; A=65, B=66, C=67...
    }
}

; 履歴表示関数（ポップアップメニュー形式）
ShowClipHistory() {
    global clipArray, currentIndex, maxHistorySize
    
    ; メインメニュー作成
    mainMenu := Menu()
    mainMenu.Delete()
    
    if (currentIndex == 0) {
        ; 履歴がない場合
        mainMenu.Add("履歴がありません", DoNothing)
        mainMenu.Disable("履歴がありません")
        mainMenu.Add()  ; 区切り線
        
        ; コマンドメニューを追加
        commandMenu := Menu()
        
        ; FIFOペーストの状態に応じてチェック表示
        fifoText := "FIFO ペースト(&F)"
        if (fifoMode) {
            fifoText := fifoText . " ✓"
        }
        commandMenu.Add(fifoText, ToggleFifo)
        commandMenu.Add("記録の閲覧(&V)", ViewHistory)
        commandMenu.Add("履歴の復元(&L)", ReloadHistoryFromFile)  ; 履歴復元メニューを追加
        commandMenu.Add("履歴のクリア(&R)", ClearHistory)
        mainMenu.Add("各種のコマンド(&U)", commandMenu)
        
        MouseGetPos(&mouseX, &mouseY)
        ShowPopupMenu(mainMenu, mouseX, mouseY)
        
        mainMenu.Delete()
        commandMenu.Delete()
        return
    }
    
    ; サブメニューを作成（10個ごとに分割）
    subMenus := []
    menuCount := Ceil(currentIndex / 10)
    
    Loop menuCount {
        subMenu := Menu()
        subMenus.Push(subMenu)
        
        ; 各サブメニューに10個の項目を追加
        startIdx := (A_Index - 1) * 10 + 1
        endIdx := Min(A_Index * 10, currentIndex)
        
        Loop (endIdx - startIdx + 1) {
            i := startIdx + A_Index - 1
            
            ; 配列のインデックスは直接使用（1が最新）
            if (i >= 1 && i <= maxHistorySize) {
                text := clipArray[i]
                if (text != "") {
                    ; 長いテキストは省略
                    if (StrLen(text) > 47) {
                        text := SubStr(text, 1, 47) . " ..."
                    }
                    ; メニュー表示用にエスケープ
                    text := StrReplace(StrReplace(StrReplace(text, "`t", "▢"), "`n", "▏"), "&", "&&")
                    
                    ; 表示番号を取得
                    displayNum := GetDisplayNumber(i)
                    subMenu.Add(displayNum . " : " . text, PasteFromMenu)
                }
            }
        }
        
        ; 最初の10個は直接メインメニューに追加、それ以降はサブメニューとして追加
        if (A_Index == 1) {
            ; 最初の10個は展開表示
            Loop (endIdx - startIdx + 1) {
                i := startIdx + A_Index - 1
                
                ; 配列のインデックスは直接使用（1が最新）
                if (i >= 1 && i <= maxHistorySize) {
                    text := clipArray[i]
                    if (text != "") {
                        ; 長いテキストは省略
                        if (StrLen(text) > 47) {
                            text := SubStr(text, 1, 47) . " ..."
                        }
                        ; メニュー表示用にエスケープ
                        text := StrReplace(StrReplace(StrReplace(text, "`t", "▢"), "`n", "▏"), "&", "&&")
                        
                        ; 表示番号を取得
                        displayNum := GetDisplayNumber(i)
                        mainMenu.Add(displayNum . " : " . text, PasteFromMenu)
                    }
                }
            }
        } else {
            ; 2番目以降は折りたたみ表示
            mainMenu.Add((startIdx) . " - " . (endIdx) . " の履歴", subMenu)
        }
    }
    
    ; コマンドメニューを追加
    mainMenu.Add()  ; 区切り線
    commandMenu := Menu()
    
    ; FIFOペーストの状態に応じてチェック表示
    fifoText := "FIFO ペースト(&F)"
    if (fifoMode) {
        fifoText := fifoText . " ✓"
    }
    commandMenu.Add(fifoText, ToggleFifo)
    commandMenu.Add("記録の閲覧(&V)", ViewHistory)
    commandMenu.Add("履歴の復元(&L)", ReloadHistoryFromFile)  ; 履歴復元メニューを追加
    commandMenu.Add("履歴のクリア(&R)", ClearHistory)
    
    mainMenu.Add("各種のコマンド(&U)", commandMenu)
    
    ; メニュー表示
    MouseGetPos(&mouseX, &mouseY)
    ShowPopupMenu(mainMenu, mouseX, mouseY)
    
    ; クリーンアップ
    mainMenu.Delete()
    commandMenu.Delete()
    for subMenu in subMenus {
        subMenu.Delete()
    }
}

; 表示番号から実際のインデックスを取得する関数
GetActualIndexFromDisplay(displayNum) {
    if (displayNum == "0") {
        return 10
    } else if (IsNumber(displayNum)) {
        return Integer(displayNum)
    } else {
        ; アルファベットの場合（A=11, B=12, C=13...）
        return 11 + (Ord(displayNum) - 65)  ; A=65なので
    }
}

; メニューから貼り付け
PasteFromMenu(itemName, itemPos, menuName) {
    global clipArray, currentIndex, maxHistorySize
    
    ; メニュー項目の表示番号を取得（"1 : " や "A : " の形式から）
    if (RegExMatch(itemName, "^([0-9A-Za-z]+)", &match)) {
        displayNum := match[1]
        itemNum := GetActualIndexFromDisplay(displayNum)
        
        ; 配列のインデックスは直接使用（1が最新）
        if (itemNum >= 1 && itemNum <= maxHistorySize) {
            text := clipArray[itemNum]
            if (text != "") {
                ; 選択された項目を履歴の先頭に移動
                MoveToTop(itemNum)
                
                ; クリップボードに設定して貼り付け
                OnClipboardChange(ClipChanged, 0)  ; 一時的に監視停止
                A_Clipboard := text
                Sleep 50
                Send "^v"
                OnClipboardChange(ClipChanged, 1)  ; 監視再開
            }
        }
    }
}

; 選択された項目を履歴の先頭に移動する関数
MoveToTop(selectedIndex) {
    global clipArray, currentIndex, maxHistorySize, logFile
    
    if (selectedIndex < 1 || selectedIndex > maxHistorySize || clipArray[selectedIndex] == "") {
        return  ; 無効なインデックスまたは空の項目の場合は何もしない
    }
    
    ; 選択された項目のテキストを保存
    selectedText := clipArray[selectedIndex]
    
    ; 配列内で項目を移動（選択された項目を先頭に）
    if (selectedIndex != 1) {
        ; 選択された項目より前の項目を1つずつ後ろにずらす
        tempArray := []
        tempArray.Push(selectedText)  ; 選択された項目を最初に配置
        
        ; 他の項目を順番に追加（選択された項目以外）
        Loop maxHistorySize {
            if (A_Index != selectedIndex && clipArray[A_Index] != "") {
                tempArray.Push(clipArray[A_Index])
            }
        }
        
        ; 配列をリセット
        Loop maxHistorySize {
            clipArray[A_Index] := ""
        }
        
        ; 新しい順序で配列を更新
        loopCount := Min(tempArray.Length, maxHistorySize)
        Loop loopCount {
            clipArray[A_Index] := tempArray[A_Index]
        }
        
        ; currentIndexを更新
        currentIndex := loopCount
        
        ; ファイルも更新（最新の順序で再保存）
        UpdateHistoryFile()
    }
}

; 履歴ファイルを最新の順序で更新する関数
UpdateHistoryFile() {
    global logFile, clipArray, currentIndex
    
    try {
        ; 既存のファイルを削除
        FileDelete(logFile)
        
        ; 新しい順序でファイルに保存
        Loop currentIndex {
            if (clipArray[A_Index] != "") {
                FileAppend "========================================`n", logFile
                FileAppend clipArray[A_Index] "`n", logFile
            }
        }
    } catch Error as e {
        ; ファイル更新に失敗してもエラーを出さない
    }
}

; 何もしない関数
DoNothing(itemName, itemPos, menuName) {
    return
}

; FIFOモード切り替え
ToggleFifo(itemName, itemPos, menuName) {
    global fifoMode, fifoIndex, currentIndex, fifoHotkey
    
    if (fifoMode) {
        ; FIFOモードを無効化
        fifoMode := false
        fifoIndex := 0
        Hotkey(fifoHotkey, FifoPaste, "Off")
        ToolTip("FIFO ペーストを無効にしました")
        SetTimer(RemoveToolTip, -1000)
    } else {
        ; FIFOモードを有効化
        if (currentIndex == 0) {
            ToolTip("履歴がありません。`n先にテキストをコピーしてください。")
            SetTimer(RemoveToolTip, -2000)
            return
        }
        fifoMode := true
        fifoIndex := currentIndex
        Hotkey(fifoHotkey, FifoPaste, "On")
        ToolTip("FIFO ペーストを有効にしました。`nCtrl+V で順次貼り付けられます。")
        SetTimer(RemoveToolTip, -2000)
    }
}

; FIFOペースト実行
FifoPaste(*) {
    global clipArray, fifoIndex, currentIndex, maxHistorySize, fifoMode
    
    if (!fifoMode || fifoIndex == 0) {
        return
    }
    
    ; 現在の位置の履歴を取得
    text := clipArray[fifoIndex]
    if (text == "") {
        ToolTip("FIFO履歴が空です。`n履歴メニューから開始点を選ぶか、`n新たにテキストをコピーしてください。")
        SetTimer(RemoveToolTip, -2000)
        return
    }
    
    ; クリップボードに設定して貼り付け
    OnClipboardChange(ClipChanged, 0)  ; 一時的に監視停止
    Hotkey(fifoHotkey, FifoPaste, "Off")  ; FIFOホットキーを一時的に無効化
    A_Clipboard := text
    Sleep 50
    Send "^v"  ; 通常のCtrl+Vを送信
    Hotkey(fifoHotkey, FifoPaste, "On")  ; FIFOホットキーを再有効化
    OnClipboardChange(ClipChanged, 1)  ; 監視再開
    
    ; 次の位置に移動
    fifoIndex := (fifoIndex <= 1) ? currentIndex : fifoIndex - 1
}

; 履歴クリア
ClearHistory(itemName, itemPos, menuName) {
    global clipArray, currentIndex, fifoMode, fifoIndex, logFile
    
    ; 配列をクリア
    Loop maxHistorySize {
        clipArray[A_Index] := ""
    }
    currentIndex := 0
    
    ; ファイルもクリア
    try {
        FileDelete(logFile)
    } catch Error as e {
        ; ファイル削除に失敗してもエラーを出さない
    }
    
    ; FIFOモードもリセット
    if (fifoMode) {
        fifoMode := false
        fifoIndex := 0
        Hotkey(fifoHotkey, FifoPaste, "Off")
    }
    
    ToolTip("クリップボード履歴をクリアしました")
    SetTimer(RemoveToolTip, -1000)
}

; ツールチップ削除
RemoveToolTip() {
    ToolTip()
}

; ファイルから履歴を復元する関数
LoadHistoryFromFile() {
    global logFile, clipArray, currentIndex, maxHistorySize
    
    try {
        if (!FileExist(logFile)) {
            return  ; ファイルが存在しない場合は何もしない
        }
        
        ; ファイルの内容を読み込み
        fileContent := FileRead(logFile)
        if (fileContent == "") {
            return  ; ファイルが空の場合は何もしない
        }
        
        ; 区切り線で分割して履歴を取得
        lines := StrSplit(fileContent, "`n")
        historyItems := []
        
        ; 区切り線の間のテキストを収集
        currentText := ""
        for line in lines {
            if (line == "========================================") {
                if (currentText != "") {
                    historyItems.Push(currentText)
                    currentText := ""
                }
            } else if (line != "") {
                if (currentText != "") {
                    currentText .= "`n"
                }
                currentText .= line
            }
        }
        
        ; 最後の項目がある場合は追加
        if (currentText != "") {
            historyItems.Push(currentText)
        }
        
        ; 配列に履歴を復元（最新の履歴が配列の先頭に）
        loopCount := Min(historyItems.Length, maxHistorySize)
        Loop loopCount {
            clipArray[A_Index] := historyItems[A_Index]
        }
        
        ; currentIndexを設定
        currentIndex := loopCount
        
    } catch Error as e {
        ; エラーが発生した場合は何もしない（既存の履歴は保持）
    }
}

; 履歴復元メニュー
ReloadHistoryFromFile(itemName, itemPos, menuName) {
    LoadHistoryFromFile()
    ToolTip("ファイルから履歴を復元しました。")
    SetTimer(RemoveToolTip, -1000)
}

; 記録の閲覧
ViewHistory(itemName, itemPos, menuName) {
    global logFile
    
    try {
        ; デフォルトのエディタでclip_history.txtを開く
        Run("`"" . logFile . "`"")
        ToolTip("履歴ファイルを開きました。")
        SetTimer(RemoveToolTip, -1000)
    } catch Error as e {
        ToolTip("履歴ファイルの表示に失敗しました。")
        SetTimer(RemoveToolTip, -2000)
    }
}

; ファイルをエディタで開く（エディタは ini の [Settings] Editor=。未設定・見つからなければ関連付けで開く）
OpenDictFile(filePath, *) {
    global personal
    editor := personal.Settings.Has("Editor") ? personal.Settings["Editor"] : ""
    try {
        if (editor != "" && FileExist(editor))
            Run Format('"{1}" "{2}"', editor, filePath)
        else
            Run Format('"{1}"', filePath)
    } catch Error {
        ToolTip("ファイルを開けませんでした: " filePath)
        SetTimer(RemoveToolTip, -2000)
    }
}

; メモ帳で新規（空）ドキュメントを開く
OpenEmptyTextFile() {
    try {
        Run("notepad.exe")
    } catch Error {
        ToolTip("メモ帳の起動に失敗しました。")
        SetTimer(RemoveToolTip, -2000)
    }
}

; Shell ウィンドウの選択項目からパス文字列を取得（item.Path のみ・ファイル向け）
PathsFromExplorerSelection(window) {
    try {
        sel := window.Document.SelectedItems
        cnt := sel.Count
        if (cnt = 0)
            return ""
        buf := ""
        Loop cnt {
            try {
                it := sel.Item(A_Index - 1)  ; FolderItems は 0 始まり
                p := it.Path
                if (p != "")
                    buf .= p "`r`n"
            }
        }
        return Trim(buf, "`r`n")
    } catch
        return ""
}

; アクティブなエクスプローラーで選択中のファイルのフルパスをクリップボードへ（ファイルのみ）
; HWND は COM と WinGetID で型がずれることがあるため Integer で比較する
CopyExplorerSelectionPaths(*) {
    global ClipChanged
    try {
        hwndActive := Integer(WinGetID("A"))
        shellApp := ComObject("Shell.Application")
        paths := ""
        for window in shellApp.Windows {
            try {
                if (Integer(window.HWND) != hwndActive)
                    continue
                paths := PathsFromExplorerSelection(window)
                if (paths != "")
                    break
            }
        }
        ; 前面一致が取れないが、選択中のエクスプローラが1つだけのときの救済
        if (paths = "") {
            fallback := ""
            n := 0
            for window in shellApp.Windows {
                try {
                    buf := PathsFromExplorerSelection(window)
                    if (buf != "") {
                        n++
                        fallback := buf
                    }
                }
            }
            if (n = 1)
                paths := fallback
        }
        paths := Trim(paths, "`r`n")
        if (paths = "") {
            ToolTip("エクスプローラーでファイルを選択してください。")
            SetTimer(RemoveToolTip, -2000)
            return
        }
        OnClipboardChange(ClipChanged, 0)
        A_Clipboard := paths
        AddTextToClipHistory(paths)  ; 監視オフ中のため手動で履歴へ
        OnClipboardChange(ClipChanged, 1)
        ToolTip("フルパスをクリップボードにコピーしました。")
        SetTimer(RemoveToolTip, -1000)
    } catch Error {
        ToolTip("パスの取得に失敗しました。")
        SetTimer(RemoveToolTip, -2000)
    }
}

; Google 検索用に UTF-8 バイト列をパーセントエンコード（クエリ用）
EncodeUriQuery(s) {
    n := StrPut(s, "UTF-8")
    buf := Buffer(n)
    StrPut(s, buf, "UTF-8")
    result := ""
    Loop n - 1 {
        b := NumGet(buf, A_Index - 1, "UChar")
        if (b >= 0x30 && b <= 0x39) || (b >= 0x41 && b <= 0x5A) || (b >= 0x61 && b <= 0x7A) || b = 0x2D || b = 0x5F || b = 0x2E || b = 0x7E
            result .= Chr(b)
        else if (b = 0x20)
            result .= "+"
        else
            result .= "%" Format("{:02X}", b)
    }
    return result
}

; 選択テキストで Google 検索（クリップボードは元に戻す）
GoogleSearchSelection(*) {
    q := GetSelectedText(&saved)
    if (q == "") {
        ToolTip("検索するテキストが選択されていません。")
        SetTimer(RemoveToolTip, -2000)
        return
    }
    RestoreClipboard(saved)
    try {
        Run("https://www.google.com/search?q=" EncodeUriQuery(q))
    } catch Error {
        ToolTip("Google検索を開けませんでした。")
        SetTimer(RemoveToolTip, -2000)
    }
}

; JSON 文字列の簡易アンエスケープ（Google 翻訳レスポンス用）
JsonUnescape(s) {
    q := Chr(34)   ; "
    bs := Chr(92)  ; \
    while RegExMatch(s, "\\u([0-9a-fA-F]{4})", &um) {
        s := StrReplace(s, um[0], Chr(Integer("0x" um[1])), , , 1)  ; v2: 第5引数は &OutputVarCount、Limit は第6引数
    }
    s := StrReplace(s, bs "n", "`n")
    s := StrReplace(s, bs "r", "`r")
    s := StrReplace(s, bs "t", "`t")
    s := StrReplace(s, bs q, q)
    s := StrReplace(s, bs "/", "/")
    s := StrReplace(s, bs bs, bs)
    return s
}

; translate.googleapis.com (gtx) レスポンスから訳文を取り出す
; dj=1 の {"sentences":[{"trans":"..."},...]} を優先。
; 旧配列形式では各セグメント内の [[],[[["md5","doc"]]] に ]], が含まれるため
; 先頭の ]], で切ると2文目以降が落ちる → 切らず ["訳","原文" を連結し hex を除外
ParseGoogleTranslateResponse(json) {
    json := Trim(json)
    if (json = "")
        throw Error("翻訳結果が空でした。")
    out := ""
    pos := 1
    count := 0
    ; dj=1: "trans":"..."
    if InStr(json, '"sentences"') {
        while RegExMatch(json, '"trans"\s*:\s*"((?:[^"\\]|\\.)*)"', &m, pos) {
            out .= JsonUnescape(m[1])
            nextPos := m.Pos[0] + m.Len[0]
            if (nextPos <= pos)
                nextPos := pos + 1
            pos := nextPos
            if (++count > 500)
                break
        }
        if (Trim(out) != "")
            return out
    }
    ; 配列形式フォールバック（切らずに連結。32桁 hex はモデル ID なので除外）
    out := ""
    pos := 1
    count := 0
    while RegExMatch(json, '\["((?:[^"\\]|\\.)*)","((?:[^"\\]|\\.)*)"', &m, pos) {
        seg := JsonUnescape(m[1])
        if !RegExMatch(seg, "^[0-9a-fA-F]{32}$")
            out .= seg
        nextPos := m.Pos[0] + m.Len[0]
        if (nextPos <= pos)
            nextPos := pos + 1
        pos := nextPos
        if (++count > 500)
            break
    }
    if (Trim(out) = "")
        throw Error("翻訳結果を解析できませんでした。")
    return out
}

; 英文などを文単位に分割（長い段落の取りこぼし防止）
SplitIntoSentencesForTranslate(text) {
    text := Trim(text)
    if (text = "")
        return []
    chunks := []
    pos := 1
    ; 文末 .?!。．？！ のあと空白／終端で分割（引用符内の単純ケースも概ね維持）
    while RegExMatch(text, "s)([\s\S]*?[.!?。．？！]+)(?:\s+|$)", &m, pos) {
        piece := Trim(m[1])
        if (piece != "")
            chunks.Push(piece)
        nextPos := m.Pos[0] + m.Len[0]
        if (nextPos <= pos)
            break
        pos := nextPos
        if (pos > StrLen(text))
            break
    }
    rest := Trim(SubStr(text, pos))
    if (rest != "")
        chunks.Push(rest)
    if (chunks.Length = 0)
        chunks.Push(text)
    return chunks
}

; 1チャンクを POST で翻訳（GET の URL 切れ対策）。tl は "ja" / "en" など
GoogleTranslateChunk(chunk, tl := "ja") {
    chunk := Trim(chunk)
    if (chunk = "")
        return ""
    endpoint := "https://translate.googleapis.com/translate_a/single?client=gtx&sl=auto&tl=" tl "&dt=t&dj=1"
    http := ComObject("WinHttp.WinHttpRequest.5.1")
    http.Open("POST", endpoint, false)
    http.SetTimeouts(5000, 5000, 30000, 30000)
    http.SetRequestHeader("User-Agent", "Mozilla/5.0")
    http.SetRequestHeader("Content-Type", "application/x-www-form-urlencoded; charset=UTF-8")
    http.Send("q=" EncodeUriQuery(chunk))
    if (http.Status != 200)
        throw Error("翻訳リクエスト失敗 (HTTP " http.Status ")")
    return ParseGoogleTranslateResponse(ReadResponseUtf8(http))
}

; Google 翻訳 → 失敗したら DeepL（ini の [Settings] DeepLApiKey= があるときだけ）
TranslateWithFallback(text, tl) {
    try {
        return GoogleTranslateText(text, tl)
    } catch Error as eGoogle {
        key := ""
        try {
            ini := LoadPersonalIni(FindPersonalIni())
            if ini.Settings.Has("DeepLApiKey")
                key := Trim(ini.Settings["DeepLApiKey"])
        }
        if (key = "")
            throw eGoogle
        try {
            return DeepLTranslateText(text, tl, key)
        } catch Error as eDeepL {
            throw Error("Google: " eGoogle.Message " / DeepL: " eDeepL.Message)
        }
    }
}

; DeepL API で翻訳（無料版キーは末尾が :fx → api-free.deepl.com）
DeepLTranslateText(text, tl, key) {
    text := Trim(text)
    if (text = "")
        throw Error("翻訳するテキストがありません。")
    host := (SubStr(key, -3) = ":fx") ? "https://api-free.deepl.com" : "https://api.deepl.com"
    target := (tl = "en") ? "EN-US" : StrUpper(tl)
    http := ComObject("WinHttp.WinHttpRequest.5.1")
    http.Open("POST", host "/v2/translate", false)
    http.SetTimeouts(5000, 5000, 30000, 30000)
    http.SetRequestHeader("Authorization", "DeepL-Auth-Key " key)
    http.SetRequestHeader("Content-Type", "application/x-www-form-urlencoded; charset=UTF-8")
    http.Send("text=" EncodeUriQuery(text) "&target_lang=" target)
    if (http.Status != 200)
        throw Error("DeepL リクエスト失敗 (HTTP " http.Status ")")
    body := ReadResponseUtf8(http)
    out := ""
    pos := 1
    while RegExMatch(body, '"text"\s*:\s*"((?:[^"\\]|\\.)*)"', &m, pos) {
        out .= JsonUnescape(m[1])
        pos := m.Pos[0] + m.Len[0]
    }
    if (Trim(out) = "")
        throw Error("DeepL の結果を解析できませんでした。")
    return out
}

; HTTP 応答を UTF-8 として読む（ResponseText が化ける場合があるため ResponseBody を優先）
ReadResponseUtf8(http) {
    try {
        ado := ComObject("ADODB.Stream")
        ado.Type := 1
        ado.Open()
        ado.Write(http.ResponseBody)
        ado.Position := 0
        ado.Type := 2
        ado.Charset := "UTF-8"
        body := ado.ReadText()
        ado.Close()
        return body
    } catch Error {
        return http.ResponseText
    }
}

; Google 翻訳（非公式 gtx）。tl は "ja" / "en" など。AHK 単体・追加ファイル不要
GoogleTranslateText(text, tl := "ja") {
    text := Trim(text)
    if (text = "")
        throw Error("翻訳するテキストがありません。")
    if (StrLen(text) >= 204800)
        throw Error("テキストが大きすぎます。")

    ; まず全文 POST。短い結果しか返らない場合は文単位で再試行
    translated := ""
    try {
        translated := GoogleTranslateChunk(text, tl)
    } catch Error {
        translated := ""
    }

    srcSentences := SplitIntoSentencesForTranslate(text)
    needFallback := (translated = "")
    if (!needFallback && srcSentences.Length > 1) {
        ; 原文が複数文なのに訳が1文相当（句点・ピリオドが少ない）なら取りこぼしとみなす
        punct := 0
        for ch in ["。", "．", ".", "!", "?", "！", "？"]
            punct += StrLen(translated) - StrLen(StrReplace(translated, ch, ""))
        ; 2文だと「1文だけ訳＋句点1つ」が length-1 と同数になり取りこぼし判定を逃すため length 未満で判定
        if (punct < srcSentences.Length)
            needFallback := true
    }

    if (needFallback) {
        translated := ""
        for chunk in srcSentences {
            try {
                translated .= GoogleTranslateChunk(chunk, tl)
            } catch Error as e {
                throw Error("翻訳リクエスト失敗: " e.Message)
            }
        }
    }

    translated := Trim(translated)
    if (translated = "")
        throw Error("翻訳結果が空でした。")
    return translated
}

; 選択 → 翻訳（別プロセス）→ クリップボード置換 → TTS（tl / ttsMode）
TranslateSelectionAndSpeak(tl, ttsMode, okTip) {
    global translateJob
    src := GetSelectedText(&saved)
    if (src == "") {
        ToolTip("翻訳するテキストが選択されていません。")
        SetTimer(RemoveToolTip, -2000)
        return
    }
    ; 前の翻訳がまだ動いていたら止めて、新しいほうを優先する
    if IsObject(translateJob) {
        try ProcessClose(translateJob.pid)
        CleanupTranslateFiles(translateJob)
        translateJob := 0
    }
    filePrefix := A_Temp "\AutoHotkeyUX_tr_" A_TickCount
    job := {tl: tl, ttsMode: ttsMode, okTip: okTip, saved: saved, src: src
        , filePrefix: filePrefix, started: A_TickCount, pid: 0}
    try {
        CleanupTranslateFiles(job)
        FileAppend(src, filePrefix ".in.txt", "UTF-8-RAW")
        Run('"' A_AhkPath '" /script "' A_ScriptFullPath '" /translate ' tl ' "' filePrefix '"', , "Hide", &pid)
        job.pid := pid
    } catch Error as e {
        FinishTranslate(job, "", "worker start failed: " e.Message)
        return
    }
    translateJob := job
    ToolTip("翻訳中…")
    SetTimer(CheckTranslateJob, 100)
}

; 翻訳ワーカーの終了を待つ（タイマーで呼ばれる。待っている間も本体は動ける）
CheckTranslateJob() {
    global translateJob
    job := translateJob
    if !IsObject(job) {
        SetTimer(CheckTranslateJob, 0)
        return
    }
    if ProcessExist(job.pid) {
        if (A_TickCount - job.started > 90000) {
            try ProcessClose(job.pid)
            FinishTranslate(job, "", "timeout (90s)")
        }
        return
    }
    out := ""
    err := ""
    try out := FileRead(job.filePrefix ".out.txt", "UTF-8")
    try err := FileRead(job.filePrefix ".err.txt", "UTF-8")
    FinishTranslate(job, out, err != "" ? err : "no result")
}

; 翻訳の後始末（成功なら貼り替えて読み上げ、失敗ならクリップボードを戻す）
FinishTranslate(job, out, err) {
    global translateJob
    SetTimer(CheckTranslateJob, 0)
    translateJob := 0
    CleanupTranslateFiles(job)
    out := Trim(out)
    if (out != "") {
        A_Clipboard := out
        Sleep(50)  ; ワーカーが読む前にクリップボード確定
        try {
            LaunchTtsWorker(job.ttsMode)
            ToolTip(job.okTip)
            SetTimer(RemoveToolTip, -1500)
        } catch Error as e {
            ToolTip("翻訳しましたが、読み上げを開始できませんでした。")
            SetTimer(RemoveToolTip, -2000)
            LogUX("speak error: " e.Message)
        }
        return
    }
    ; 翻訳待ちの間に別のものをコピーしていたら、それは消さない
    try {
        if (A_Clipboard == job.src)
            RestoreClipboard(job.saved)
    }
    ToolTip("翻訳に失敗しました。")
    SetTimer(RemoveToolTip, -2000)
    LogUX("translate error: " err)
}

CleanupTranslateFiles(job) {
    for ext in [".in.txt", ".out.txt", ".err.txt"]
        try FileDelete(job.filePrefix ext)
}

; /translate ワーカー本体：入力ファイルを翻訳して出力ファイルに書く
;   Google 翻訳 → 失敗したら（ini に DeepLApiKey があれば）DeepL
TranslateWorkerMain(tl, filePrefix) {
    try {
        src := FileRead(filePrefix ".in.txt", "UTF-8")
        out := TranslateWithFallback(src, tl)
        FileAppend(out, filePrefix ".out.txt.tmp", "UTF-8-RAW")
        FileMove(filePrefix ".out.txt.tmp", filePrefix ".out.txt", 1)
    } catch Error as e {
        try FileAppend(e.Message, filePrefix ".err.txt", "UTF-8-RAW")
    }
}

; 日本翻訳（旧: 日本語に翻訳）→ Nanami
TranslateSelectionToJapanese(*) {
    TranslateSelectionAndSpeak("ja", "jp", "翻訳して和文読上を開始しました。")
}

; 英語翻訳 → Sonia
TranslateSelectionToEnglish(*) {
    TranslateSelectionAndSpeak("en", "en", "翻訳して英文読上を開始しました。")
}

; 定型文メニュー表示
ShowTemplateMenu() {
    ; 定型文メニュー作成
    templateMenu := Menu()
    templateMenu.Delete()
    
    global personal

    ; ペーストサブメニュー（個人の定型文は ini の [Paste]、日付は共通）
    pasteAMenu := Menu()
    if (personal.Paste.Length = 0) {
        noIniLabel := "（個人設定ファイル AutoHotkeyUX_名前.ini がありません）"
        pasteAMenu.Add(noIniLabel, DoNothing)
        pasteAMenu.Disable(noIniLabel)
    } else {
        for item in personal.Paste {
            if !IsObject(item)
                pasteAMenu.Add()  ; 区切り線
            else
                pasteAMenu.Add(item.label, PasteText.Bind(item.text))
        }
    }
    pasteAMenu.Add()  ; 区切り線
    pasteAMenu.Add("日付 4桁(&U)", (*) => PasteTemplate("日付 4桁"))
    pasteAMenu.Add("日付 6桁(&Z)", (*) => PasteTemplate("日付 6桁"))
    
    ; ファイル操作サブメニュー（個人のファイルは ini の [Files]）
    pasteBMenu := Menu()
    for item in personal.Files {
        if !IsObject(item)
            pasteBMenu.Add()  ; 区切り線
        else
            pasteBMenu.Add(item.label, OpenDictFile.Bind(item.path))
    }
    pasteBMenu.Add("空のテキスト(&T)", (*) => OpenEmptyTextFile())
    
    ; テキスト変換・修飾サブメニュー
    textConversionMenu := Menu()
    
    ; 引用・コメント関連
    textConversionMenu.Add("■> 引用記号(&A)", (*) => ApplyTextConversion("quote"))
    textConversionMenu.Add("■// コメント(&B)", (*) => ApplyTextConversion("comment_slash"))
    textConversionMenu.Add("■/* コメント */(&C)", (*) => ApplyTextConversion("comment_block"))
    textConversionMenu.Add("■<!-- HTML コメント -->(&D)", (*) => ApplyTextConversion("comment_html"))
    textConversionMenu.Add()  ; 区切り線
    
    ; 削除関連
    textConversionMenu.Add("■> 引用記号の削除(&E)", (*) => ApplyTextConversion("remove_quote"))
    textConversionMenu.Add("■// コメントの削除(&F)", (*) => ApplyTextConversion("remove_comment"))
    textConversionMenu.Add()  ; 区切り線
    
    ; 括弧関連
    textConversionMenu.Add("■(小かっこ)(&G)", (*) => ApplyTextConversion("parentheses"))
    textConversionMenu.Add("■[角かっこ](&H)", (*) => ApplyTextConversion("brackets"))
    textConversionMenu.Add()  ; 区切り線
    
    ; 文字変換関連
    textConversionMenu.Add("■大文字に変換(&I)", (*) => ApplyTextConversion("uppercase"))
    textConversionMenu.Add("■小文字に変換(&J)", (*) => ApplyTextConversion("lowercase"))
    textConversionMenu.Add("■半角に変換(&K)", (*) => ApplyTextConversion("halfwidth"))
    textConversionMenu.Add("■全角に変換(&L)", (*) => ApplyTextConversion("fullwidth"))
    textConversionMenu.Add("■カタカナ→ひらがな変換(&M)", (*) => ApplyTextConversion("katakana_to_hiragana"))
    textConversionMenu.Add("■ひらがな→カタカナ変換(&N)", (*) => ApplyTextConversion("hiragana_to_katakana"))
    textConversionMenu.Add()  ; 区切り線
    
    ; ソート・整形関連
    textConversionMenu.Add("■行ソート(&O)", (*) => ApplyTextConversion("sort"))
    textConversionMenu.Add("■行ソート(逆順)(&P)", (*) => ApplyTextConversion("sort_reverse"))
    textConversionMenu.Add("■行ソート(重複行削除)(&Q)", (*) => ApplyTextConversion("sort_unique"))
    textConversionMenu.Add("■行頭に連番追加(&R)", (*) => ApplyTextConversion("add_line_number"))
    textConversionMenu.Add("■改行整形（文字数を指定して折り返し）(&S)", (*) => ApplyTextConversion("wrap_width"))
    textConversionMenu.Add("■改行整形（文ごとに改行：。 / ピリオド）(&T)", (*) => ApplyTextConversion("split_sentences"))
    textConversionMenu.Add("■HTML エスケープ(&U)", (*) => ApplyTextConversion("html_escape"))
    textConversionMenu.Add()  ; 区切り線
    
    ; 置換関連
    textConversionMenu.Add("■任意の文字を置き換え(&V)", (*) => ApplyTextConversion("custom_replace"))
    textConversionMenu.Add("■正規表現で置換(行末に<br>追加)(&W)", (*) => ApplyTextConversion("regex_replace_br"))
    textConversionMenu.Add("■無引用元貼付(&Y)", (*) => ApplyTextConversion("strip_md_citation"))
    
    ; メインメニューに追加
    templateMenu.Add("ペースト(&D)", pasteAMenu)
    templateMenu.Add()  ; 区切り線
    templateMenu.Add("ファイル操作(&E)", pasteBMenu)
    templateMenu.Add()  ; 区切り線
    templateMenu.Add("テキスト変換・修飾(&T)", textConversionMenu)
    templateMenu.Add()  ; 区切り線
    ; その他サブメニュー
    otherMenu := Menu()
    otherMenu.Add("Google検索(&G)", (*) => GoogleSearchSelection())
    otherMenu.Add("フルパス(&P)", (*) => CopyExplorerSelectionPaths())

    templateMenu.Add("和文読上(&Z)", (*) => YomiJ())
    templateMenu.Add("英文読上(&A)", (*) => YomiE())
    templateMenu.Add("読上停止(&S)", (*) => YomiS())
    templateMenu.Add()  ; 区切り線
    templateMenu.Add("日本翻訳(&N)", (*) => TranslateSelectionToJapanese())
    templateMenu.Add("英語翻訳(&W)", (*) => TranslateSelectionToEnglish())  ; &E はファイル操作と重なるため &W
    templateMenu.Add("音声入力(&M)", (*) => VoiceInput())
    templateMenu.Add("その他(&O)", otherMenu)
    
    ; メニュー表示
    MouseGetPos(&mouseX, &mouseY)
    ShowPopupMenu(templateMenu, mouseX, mouseY)
    
    ; クリーンアップ
    templateMenu.Delete()
    pasteAMenu.Delete()
    pasteBMenu.Delete()
    textConversionMenu.Delete()
    otherMenu.Delete()
}

; エラーログ（%TEMP%\AutoHotkeyUX.log、UTF-8）
LogUX(msg) {
    try FileAppend(FormatTime(, "yyyy-MM-dd HH:mm:ss") " " msg "`n", A_Temp "\AutoHotkeyUX.log", "UTF-8")
}

; 選択中の文字列を取り出す（cut := true なら切り取り）
;   ・元のクリップボードは画像なども含めて saved に退避する
;   ・ClipWait で届くまで待つ（決め打ちの Sleep にしない）
;   ・取れなかったときはクリップボードを元に戻して "" を返す
GetSelectedText(&saved, cut := false, timeoutSec := 0.5) {
    saved := ClipboardAll()
    OnClipboardChange(ClipChanged, 0)  ; 一時的に監視停止
    A_Clipboard := ""
    Send(cut ? "^x" : "^c")
    text := ClipWait(timeoutSec) ? A_Clipboard : ""
    if (text = "") {
        A_Clipboard := saved
        Sleep(50)
    }
    OnClipboardChange(ClipChanged, 1)  ; 監視再開
    return text
}

; 退避したクリップボードを戻す（履歴には入れない）
RestoreClipboard(saved) {
    OnClipboardChange(ClipChanged, 0)
    A_Clipboard := saved
    Sleep(50)
    OnClipboardChange(ClipChanged, 1)
}

; 定型文ペースト（日付など本体側の定型文）
PasteTemplate(templateName) {
    PasteText(GetTemplateText(templateName))
}

; 文字列を貼り付け（ini の定型文もここを通る）
PasteText(text, *) {
    if (text != "") {
        ; クリップボードに設定して貼り付け
        OnClipboardChange(ClipChanged, 0)  ; 一時的に監視停止
        A_Clipboard := text
        Sleep 50
        Send "^v"
        OnClipboardChange(ClipChanged, 1)  ; 監視再開
    }
}

; 本体側の定型文（個人情報は持たない。個人の定型文は ini の [Paste]）
GetTemplateText(templateName) {
    switch templateName {
        case "日付 4桁":
            return FormatTime(A_Now, "yyMMdd")
        case "日付 6桁":
            return FormatTime(A_Now, "yyyy/MM/dd")
        default:
            return ""
    }
}

; 個人設定ファイル AutoHotkeyUX_<名前>.ini を本体と同じフォルダから探す
FindPersonalIni() {
    found := []
    Loop Files, A_ScriptDir "\AutoHotkeyUX_*.ini"
        found.Push(A_LoopFileFullPath)
    if (found.Length = 0)
        return ""
    if (found.Length > 1) {
        LogUX("personal ini: " found.Length " files found, using " found[1])
    }
    return found[1]
}

; 個人設定ファイルを読む（UTF-8）
;   [Paste]    表示名=貼り付ける文字（改行は \n）。--- の行は区切り線
;   [Files]    表示名=ファイルのパス。--- の行は区切り線
;   [Settings] Editor=ファイルを開くエディタの exe
;   ; で始まる行はコメント
LoadPersonalIni(path) {
    data := {Paste: [], Files: [], Settings: Map()}
    data.Settings.CaseSense := "Off"
    if (path = "")
        return data
    try {
        text := FileRead(path, "UTF-8")
    } catch Error as e {
        LogUX("personal ini read error: " e.Message)
        return data
    }
    section := ""
    Loop Parse, text, "`n", "`r" {
        line := Trim(A_LoopField, " `t" Chr(0xFEFF))
        if (line = "" || SubStr(line, 1, 1) = ";")
            continue
        if RegExMatch(line, "^\[(.+)\]$", &m) {
            section := Trim(m[1])
            continue
        }
        if (line = "---") {
            if (section = "Paste")
                data.Paste.Push("")
            else if (section = "Files")
                data.Files.Push("")
            continue
        }
        eq := InStr(line, "=")
        if (eq <= 1)
            continue
        key := Trim(SubStr(line, 1, eq - 1))
        val := Trim(SubStr(line, eq + 1))
        if (section = "Paste")
            data.Paste.Push({label: key, text: StrReplace(val, "\n", "`r`n")})
        else if (section = "Files")
            data.Files.Push({label: key, path: val})
        else if (section = "Settings")
            data.Settings[key] := val
    }
    return data
}

GetTtsStopFlagPath() {
    return A_Temp "\AutoHotkeyUX_tts_stop.flag"
}

; 進行中の読み上げワーカーを強制終了（停止フラグ未応答時の後始末）
StopTtsWorker() {
    global ttsWorkerPid
    if (ttsWorkerPid) {
        try Run('taskkill /F /T /PID ' ttsWorkerPid, , "Hide")
        try ProcessClose(ttsWorkerPid)
        ttsWorkerPid := 0
    }
    ; リロード後など PID を失った場合に備え、/tts ワーカーを終了
    try {
        for proc in ComObjGet("winmgmts:").ExecQuery("Select ProcessId, Name, CommandLine from Win32_Process") {
            name := proc.Name
            if (name != "AutoHotkey32.exe" && name != "AutoHotkey64.exe" && name != "AutoHotkeyUX.exe")
                continue
            cmd := proc.CommandLine
            if (cmd != "" && InStr(cmd, A_ScriptFullPath) && InStr(cmd, "/tts"))
                try Run('taskkill /F /T /PID ' Integer(proc.ProcessId), , "Hide")
        }
    }
}

; Microsoft / SAPI 仕様の停止: Purge 要求 → 短待機 → 残存ワーカー掃除
StopTtsMicrosoft() {
    flag := GetTtsStopFlagPath()
    try FileDelete(flag)
    try FileAppend("stop", flag)
    ; NaturalVoiceSAPIAdapter のキャンセル完了を少し待つ
    Sleep(300)
    StopTtsWorker()
    try FileDelete(flag)
}

; 読み上げワーカーを起動
; jp = Nanami / en = Sonia（64bit / NaturalVoiceSAPIAdapter）
LaunchTtsWorker(mode) {
    global ttsWorkerPid
    ; 新規開始時は即時切替（停止メニューは StopTtsMicrosoft で Purge）
    try FileAppend("stop", GetTtsStopFlagPath())
    Sleep(80)
    StopTtsWorker()
    try FileDelete(GetTtsStopFlagPath())
    ; Natural 声は 64bit SAPI にだけ見える
    ahk := A_AhkPath
    if (A_PtrSize != 8) {
        from32 := RegExReplace(A_AhkPath, "i)32\.exe$", "64.exe")
        if (from32 != A_AhkPath && FileExist(from32))
            ahk := from32
        else if FileExist(A_ScriptDir "\..\v2\AutoHotkey64.exe")
            ahk := A_ScriptDir "\..\v2\AutoHotkey64.exe"
    }
    Run('"' ahk '" /script "' A_ScriptFullPath '" /tts ' mode, , "Hide", &ttsWorkerPid)
}

; インストール済み音声から名前で SpVoice を選ぶ（見つからなければ false）
; NaturalVoiceSAPIAdapter 利用時、空の GetVoices フィルタが 0x80045039 を投げうるため Item 列挙で安全に探す
SelectTtsVoice(voice, voiceName) {
    try {
        tokens := voice.GetVoices()
    } catch Error {
        return false
    }
    ; 1) 説明文の完全寄りの優先マッチ（Natural を Online より優先）
    preferred := ""
    fallback := ""
    i := 0
    loop 64 {
        try
            token := tokens.Item(i)
        catch Error
            break
        try
            desc := token.GetDescription
        catch Error {
            i++
            continue
        }
        if InStr(desc, voiceName) {
            ; 「Nanami (Natural)」など、より具体的な指定を優先
            if (preferred = "" && (InStr(desc, "(Natural)") && !InStr(desc, "Online")))
                preferred := token
            if (fallback = "")
                fallback := token
        }
        i++
    }
    if (preferred != "") {
        voice.Voice := preferred
        return true
    }
    if (fallback != "") {
        voice.Voice := fallback
        return true
    }
    return false
}

; /tts で起動された読み上げワーカー本体
TtsWorkerMain(mode) {
    try {
        text := A_Clipboard
    } catch Error {
        return
    }
    text := Trim(text)
    if (text = "")
        return
    ; [表示名](URL) は根拠・出典用のため読み上げから除外
    text := Trim(RegExReplace(text, "i)\[[^\]]*\]\([^)]*\)", ""))
    text := RegExReplace(text, "[ \t]{2,}", " ")
    if (text = "")
        return

    try {
        voice := ComObject("SAPI.SpVoice")
        if (mode = "jp" || mode = "jp-nanami") {
            ; 和文読上: NaturalVoiceSAPIAdapter 経由の Nanami（64bit SAPI）
            if (A_PtrSize != 8) {
                LogUX("Nanami requires 64-bit SAPI (" A_AhkPath ")")
                return
            }
            ; Online ではなくローカル Natural を明示指定
            voiceName := "Nanami (Natural)"
            ; SAPI Rate は概ね +1 ≒ +10%。1.2 倍 ≈ Rate 2
            rate := 2
        } else if (mode = "en") {
            ; 英文読上: NaturalVoiceSAPIAdapter 経由の Sonia（64bit SAPI）
            if (A_PtrSize != 8) {
                LogUX("Sonia requires 64-bit SAPI (" A_AhkPath ")")
                return
            }
            voiceName := "Sonia (Natural)"
            rate := 0  ; 通常速度（Nanami の 1.2 倍とは別）
        } else {
            LogUX("unknown TTS mode: " mode)
            return
        }
        if !SelectTtsVoice(voice, voiceName) {
            LogUX("voice not found: " voiceName)
            return
        }
        voice.Rate := rate
        ; 非同期 Speak + 停止フラグ監視（Microsoft: Speak("", SVSFPurgeBeforeSpeak|SVSFlagsAsync)）
        ; SVSFlagsAsync=1, SVSFPurgeBeforeSpeak=2 → 合成 3
        ; 注意: Speak 直後は RunningState が暫く 0 のままなので、開始前に終了判定しない
        stopFlag := GetTtsStopFlagPath()
        try FileDelete(stopFlag)
        voice.Speak(text, 1)
        started := false
        startWait := A_TickCount
        loop {
            if FileExist(stopFlag) {
                try voice.Speak("", 3)
                break
            }
            try {
                rs := voice.Status.RunningState
            } catch Error {
                break
            }
            ; RunningState: 0=準備中, 1=完了, 2=読み上げ中
            if (rs = 2) {
                started := true
            } else if (started && rs != 2) {
                break
            } else if (!started && (A_TickCount - startWait > 8000)) {
                ; 開始しないままタイムアウト
                break
            }
            Sleep(50)
        }
    } catch Error as e {
        LogUX("TTS error: " e.Message)
    }
}

; 選択文字を読み上げる（読み上げワーカーはクリップボードの文字を読む）
SpeakSelection(mode, okTip, failTip) {
    text := GetSelectedText(&saved)
    if (text == "") {
        ToolTip("テキストが選択されていません。")
        SetTimer(RemoveToolTip, -2000)
        return
    }
    try {
        LaunchTtsWorker(mode)
        ToolTip(okTip)
        SetTimer(RemoveToolTip, -1000)
    } catch Error as e {
        ToolTip(failTip)
        SetTimer(RemoveToolTip, -2000)
        LogUX("speak error: " e.Message)
    }
}

; 和文読上（Nanami）
YomiJ() {
    SpeakSelection("jp", "和文読上を開始しました。", "和文読上の開始に失敗しました。")
}

; 英文読上（Sonia）
YomiE() {
    SpeakSelection("en", "英文読上を開始しました。", "英文読上の開始に失敗しました。")
}

; 読上停止（Microsoft / SAPI Purge 仕様）
YomiS() {
    try {
        StopTtsMicrosoft()
        ToolTip("読上を停止しました。")
        SetTimer(RemoveToolTip, -1000)
    } catch Error as e {
        ToolTip("読上停止に失敗しました。")
        SetTimer(RemoveToolTip, -2000)
    }
}

; 音声入力
;   小窓を開いて Windows の音声入力（Win+H）を始める → 話した文字が小窓に入る
;   → Enter で簡易清書してクリップボードへ。Esc で取り消し。Ctrl+Enter で改行
VoiceInput(*) {
    global voiceGui
    if IsObject(voiceGui) {  ; すでに開いていれば前に出すだけ
        try WinActivate("ahk_id " voiceGui.Hwnd)
        return
    }
    g := Gui("+AlwaysOnTop +ToolWindow", "音声入力")
    g.SetFont("s10", "Meiryo UI")
    g.AddText("w520", "話し終わったら Enter で清書してクリップボードに入れます。`nEsc で取り消し。Ctrl+Enter で改行。")
    g.SetFont("s12")
    ed := g.AddEdit("w520 r6 -WantReturn")
    g.SetFont("s10")
    g.AddButton("Default w140", "確定 (Enter)").OnEvent("Click", (*) => VoiceInputFinish(g, ed))
    g.AddButton("x+10 yp w140", "取り消し (Esc)").OnEvent("Click", (*) => VoiceInputClose(g))
    g.OnEvent("Escape", (*) => VoiceInputClose(g))
    g.OnEvent("Close", (*) => VoiceInputClose(g))
    voiceGui := g
    g.Show("AutoSize")
    ed.Focus()
    Sleep(300)  ; 小窓に入力先が移ってから音声入力を始める
    try {
        Send("#h")  ; Windows の音声入力
    } catch Error as e {
        ToolTip("音声入力を開始できませんでした。キーボードで入力もできます。")
        SetTimer(RemoveToolTip, -2500)
        LogUX("voice input error: " e.Message)
    }
}

VoiceInputFinish(g, ed) {
    text := CleanupDictation(ed.Value)
    VoiceInputClose(g)
    if (text = "") {
        ToolTip("文字が入っていません。")
        SetTimer(RemoveToolTip, -1500)
        return
    }
    A_Clipboard := text  ; 履歴にも残る
    ToolTip("清書してクリップボードに入れました。")
    SetTimer(RemoveToolTip, -1500)
}

VoiceInputClose(g) {
    global voiceGui
    voiceGui := 0
    try g.Destroy()
}

; 音声入力の簡易清書（言い回しは変えない）
;   ・つなぎ言葉（えーと・あのー など）を消す
;   ・日本語の間に入った空白を消す
;   ・句読点の重なり、行頭の句読点、余分な空行を整える
;   ・最後が日本語で終わっていて句点がなければ「。」を付ける
CleanupDictation(text) {
    text := StrReplace(text, "`r`n", "`n")
    text := RegExReplace(text, "(えーっと|えーと|ええと|えっと|えー+|あー+|あのー+|そのー+|うーん+|んー+)[、,]?[ 　]*")
    text := RegExReplace(text, "(?<=[^\x00-\x7F])[ 　]+(?=[^\x00-\x7F])")
    text := RegExReplace(text, "、+", "、")
    text := RegExReplace(text, "。+", "。")
    text := StrReplace(text, "、。", "。")
    text := RegExReplace(text, "m)^[ 　、。]+")
    text := RegExReplace(text, "m)[ 　]+$")
    text := RegExReplace(text, "\n{3,}", "`n`n")
    text := Trim(text, " `t`n　")
    if (text != "" && RegExMatch(text, "[^\x00-\x7F]$") && !RegExMatch(text, "[。！？!?」』）)]$"))
        text .= "。"
    return StrReplace(text, "`n", "`r`n")
}

; テキスト変換・修飾の適用
ApplyTextConversion(conversionType) {
    ; 追加の入力が要る変換は、切り取る前に聞く（キャンセルしたら何もしない）
    arg := ""
    if (conversionType = "wrap_width") {
        arg := AskWrapWidth()
        if (arg = 0)
            return
    }

    ; 選択された文字列を切り取って取得
    text := GetSelectedText(&saved, true)
    if (text == "") {
        ToolTip("テキストが選択されていません。")
        SetTimer(RemoveToolTip, -2000)
        return
    }
    
    ; テキスト変換を適用
    convertedText := ConvertText(text, conversionType, arg)
    if (convertedText != "") {
        PasteText(convertedText)  ; 変換結果を貼り付け（クリップボードには変換結果が残る）
    } else {
        ; 変換に失敗したら、切り取った文字を貼り戻してからクリップボードを元に戻す
        PasteText(text)
        Sleep(150)
        RestoreClipboard(saved)
        ToolTip("テキスト変換に失敗しました。")
        SetTimer(RemoveToolTip, -2000)
    }
}

; テキスト変換処理
ConvertText(text, conversionType, arg := "") {
    try {
        switch conversionType {
            case "quote":
                return RegExReplace(text, "m)^", "> ")
            case "comment_slash":
                return RegExReplace(text, "m)^", "// ")
            case "comment_block":
                return RegExReplace(text, "s).+", "/* $0 */")
            case "comment_html":
                return RegExReplace(text, "s).+", "<!-- $0 -->")
            case "remove_quote":
                return RegExReplace(text, "m)^> |^>")
            case "remove_comment":
                return RegExReplace(text, "m)^// |^//")
            case "parentheses":
                return RegExReplace(text, "s).+", "($0)")
            case "brackets":
                return RegExReplace(text, "s).+", "[$0]")
            case "uppercase":
                return StrUpper(text)
            case "lowercase":
                return StrLower(text)
            case "halfwidth":
                return ConvertToHalfWidth(text)
            case "fullwidth":
                return ConvertToFullWidth(text)
            case "katakana_to_hiragana":
                return ConvertKatakanaToHiragana(text)
            case "hiragana_to_katakana":
                return ConvertHiraganaToKatakana(text)
            case "sort":
                return SortLines(text)
            case "sort_reverse":
                return SortLines(text, "R")
            case "sort_unique":
                return SortLines(text, "U")
            case "add_line_number":
                return AddLineNumbers(text)
            case "wrap_width":
                return FormatLines(text, arg)
            case "split_sentences":
                return SplitSentencesToLines(text)
            case "html_escape":
                return HtmlEscape(text)
            case "custom_replace":
                return CustomReplace(text)
            case "regex_replace_br":
                return RegExReplace(text, "m)$", "<br>")
            case "strip_md_citation":
                ; [ラベル](URL) 形式の Markdown リンク（引用元）をまとめて削除
                return RegExReplace(text, "\[[^\]\r\n]*\]\([^\)\r\n]*\)", "")
            default:
                return text
        }
    } catch Error as e {
        return ""
    }
}

; 半角変換
ConvertToHalfWidth(text) {
    ; 全角文字を半角に変換
    result := text
    result := StrReplace(result, "０", "0")
    result := StrReplace(result, "１", "1")
    result := StrReplace(result, "２", "2")
    result := StrReplace(result, "３", "3")
    result := StrReplace(result, "４", "4")
    result := StrReplace(result, "５", "5")
    result := StrReplace(result, "６", "6")
    result := StrReplace(result, "７", "7")
    result := StrReplace(result, "８", "8")
    result := StrReplace(result, "９", "9")
    result := StrReplace(result, "　", " ")
    result := StrReplace(result, "！", "!")
    result := StrReplace(result, "？", "?")
    result := StrReplace(result, "，", ",")
    result := StrReplace(result, "。", ".")
    result := StrReplace(result, "（", "(")
    result := StrReplace(result, "）", ")")
    result := StrReplace(result, "「", "[")
    result := StrReplace(result, "」", "]")
    result := StrReplace(result, "『", "[")
    result := StrReplace(result, "』", "]")
    return result
}

; 全角変換
ConvertToFullWidth(text) {
    ; 半角文字を全角に変換
    result := text
    result := StrReplace(result, "0", "０")
    result := StrReplace(result, "1", "１")
    result := StrReplace(result, "2", "２")
    result := StrReplace(result, "3", "３")
    result := StrReplace(result, "4", "４")
    result := StrReplace(result, "5", "５")
    result := StrReplace(result, "6", "６")
    result := StrReplace(result, "7", "７")
    result := StrReplace(result, "8", "８")
    result := StrReplace(result, "9", "９")
    result := StrReplace(result, " ", "　")
    result := StrReplace(result, "!", "！")
    result := StrReplace(result, "?", "？")
    result := StrReplace(result, ",", "，")
    result := StrReplace(result, ".", "。")
    result := StrReplace(result, "(", "（")
    result := StrReplace(result, ")", "）")
    result := StrReplace(result, "[", "「")
    result := StrReplace(result, "]", "」")
    return result
}

; カタカナ→ひらがな変換
ConvertKatakanaToHiragana(text) {
    result := text
    ; 基本的なカタカナ→ひらがな変換
    Loop 46 {
        i := A_Index + 0x30A1 - 1  ; ァから始まる
        katakana := Chr(i)
        hiragana := Chr(i - 0x30A1 + 0x3041)
        result := StrReplace(result, katakana, hiragana)
    }
    result := StrReplace(result, "ー", "ー")  ; 長音符はそのまま
    return result
}

; ひらがな→カタカナ変換
ConvertHiraganaToKatakana(text) {
    result := text
    ; 基本的なひらがな→カタカナ変換
    Loop 46 {
        i := A_Index + 0x3041 - 1  ; ぁから始まる
        hiragana := Chr(i)
        katakana := Chr(i - 0x3041 + 0x30A1)
        result := StrReplace(result, hiragana, katakana)
    }
    return result
}

; 行ソート
SortLines(text, options := "") {
    lines := StrSplit(text, "`n")
    if (options = "R") {
        ; 逆順ソート
        lines.Sort(, (a, b) => a < b)
    } else if (options = "U") {
        ; 重複行削除
        uniqueLines := []
        for line in lines {
            if (line != "" && !InStr(Join(uniqueLines, "`n"), line)) {
                uniqueLines.Push(line)
            }
        }
        uniqueLines.Sort()
        return Join(uniqueLines, "`n")
    } else {
        ; 通常ソート
        lines.Sort()
    }
    return Join(lines, "`n")
}

; 行頭に連番追加
AddLineNumbers(text) {
    lines := StrSplit(text, "`n")
    numberedLines := []
    for i, line in lines {
        numberedLines.Push(i . ": " . line)
    }
    return Join(numberedLines, "`n")
}

; 折り返し文字数を聞く（前回の値を初期値にする）。キャンセル・不正な値は 0
AskWrapWidth() {
    static last := 80
    ib := InputBox("1行の文字数を入力してください（折り返す文字数）。", "改行整形", "w320 h130", last)
    if (ib.Result != "OK")
        return 0
    v := Trim(ib.Value)
    ; 全角数字も受け付ける
    v := ConvertToHalfWidth(v)
    if !RegExMatch(v, "^\d+$") || Integer(v) < 1 || Integer(v) > 1000 {
        ToolTip("1〜1000 の整数を入力してください。")
        SetTimer(RemoveToolTip, -2000)
        return 0
    }
    last := Integer(v)
    return last
}

; 改行整形（指定した文字数で折り返す。もとの改行はそのまま残す）
FormatLines(text, width) {
    lines := StrSplit(StrReplace(text, "`r`n", "`n"), "`n", "`r")
    formattedLines := []
    for line in lines {
        if (StrLen(line) <= width) {
            formattedLines.Push(line)
        } else {
            ; 指定文字数で改行
            pos := 1
            while (pos <= StrLen(line)) {
                formattedLines.Push(SubStr(line, pos, width))
                pos += width
            }
        }
    }
    return Join(formattedLines, "`r`n")
}

; 改行整形（文ごと）
;   1) 改行をすべて詰める（英字どうしがつながるときだけ空白を1つ入れる）
;   2) 「。」「！」「？」のあと、および英文のピリオド（. ! ?）のあとで改行する
;   ・英文のピリオドは「後ろが空白または文末」のときだけ区切りとみなす
;     → 3.14 や v1.2 のように数字の途中の点では改行しない
;   ・Mr. Dr. e.g. i.e. などの略語、J. Smith のようなイニシャル、
;     ピリオドのあとが小文字で続くとき（etc. and ...）も区切らない
;   ・区切り記号のあとに閉じかっこ・閉じ引用符（」』）)"' など）が続くときは、それも同じ行に含める
SplitSentencesToLines(text) {
    ; --- 1) 改行を詰める ---
    lines := StrSplit(StrReplace(text, "`r`n", "`n"), "`n", "`r")
    joined := ""
    for line in lines {
        line := Trim(line, " `t　")
        if (line = "")
            continue
        if (joined != "" && RegExMatch(SubStr(joined, -1), "^[\x21-\x7E]$") && RegExMatch(line, "^[\x21-\x7E]"))
            joined .= " "  ; 英語どうしの行が連続するときは空白でつなぐ
        joined .= line
    }
    if (joined = "")
        return ""

    ; --- 2) 文の区切りで分ける ---
    closers := "[」』）)\]`"'”’]*"
    pattern := "(?:[。！？]+" closers "|[.!?]+" closers "(?=\s|$))"
    abbrevs := Map("mr", 1, "mrs", 1, "ms", 1, "dr", 1, "prof", 1, "sr", 1, "jr", 1
        , "st", 1, "vs", 1, "e.g", 1, "i.e", 1, "cf", 1)
    numberLabels := Map("no", 1, "fig", 1, "vol", 1, "p", 1, "pp", 1, "ch", 1, "sec", 1)

    sentences := []
    start := 1
    pos := 1
    while RegExMatch(joined, pattern, &m, pos) {
        endPos := m.Pos + m.Len
        mark := m[0]
        pos := endPos
        ; 英文のピリオド（. 1つだけ）は略語などを除外
        if (RegExMatch(mark, "^\.[^.!?]*$") && IsNotSentenceEnd(joined, m.Pos, endPos, abbrevs, numberLabels))
            continue
        ; 「行く。」と言った。のように、閉じかっこの直後に文が続くときは区切らない
        if (RegExMatch(mark, "[」』）]$")
            && RegExMatch(SubStr(joined, endPos, 4), "^(と(言|思|い|し|も|は|か|の|す)|って|という|など|[のをにはが、，])"))
            continue
        piece := Trim(SubStr(joined, start, endPos - start), " `t　")
        if (piece != "")
            sentences.Push(piece)
        start := endPos
        while (SubStr(joined, start, 1) = " " || SubStr(joined, start, 1) = "`t" || SubStr(joined, start, 1) = "　")
            start++
        pos := start
    }
    rest := Trim(SubStr(joined, start), " `t　")
    if (rest != "")
        sentences.Push(rest)
    return Join(sentences, "`r`n")
}

; ピリオドが「文末ではない」と判断できるか（略語・イニシャル・数字ラベル・後ろが小文字）
IsNotSentenceEnd(s, dotPos, endPos, abbrevs, numberLabels) {
    prev := SubStr(s, 1, dotPos - 1)
    next := Trim(SubStr(s, endPos, 3), " `t")
    nextCh := SubStr(next, 1, 1)
    ; ピリオドの後ろが小文字で続くなら文は続いている
    if RegExMatch(nextCh, "^[a-z]$")
        return true
    if RegExMatch(prev, "([A-Za-z][A-Za-z.]*)$", &w) {
        word := StrLower(w[1])
        if abbrevs.Has(word)
            return true
        ; J. Smith のような 1 文字のイニシャル
        if (StrLen(w[1]) = 1 && RegExMatch(w[1], "^[A-Z]$") && RegExMatch(nextCh, "^[A-Z]$"))
            return true
        ; No. 5 / Fig. 3 のように番号が続くもの
        if numberLabels.Has(word) && RegExMatch(nextCh, "^\d$")
            return true
    }
    return false
}

; HTML エスケープ
HtmlEscape(text) {
    result := text
    result := StrReplace(result, "&", "&amp;")
    result := StrReplace(result, "<", "&lt;")
    result := StrReplace(result, ">", "&gt;")
    result := StrReplace(result, '"', "&quot;")
    return result
}

; 任意の文字置換
CustomReplace(text) {
    ; 簡易実装：ユーザー入力が必要な場合は別途実装
    return text
}

; 配列結合ヘルパー関数
Join(array, delimiter) {
    result := ""
    for i, item in array {
        if (i > 1) {
            result .= delimiter
        }
        result .= item
    }
    return result
}


; F1キーでWin + Shift + S（範囲選択スクリーンショット）を呼び出す
F1:: {
    try {
        Send("#+s")  ; #=Win, +=Shift, s=S キーを送信
        ToolTip("範囲選択スクリーンショットを起動しました")
        SetTimer(RemoveToolTip, -1500)
    } catch Error as e {
        ToolTip("スクリーンショットの起動に失敗しました")
        SetTimer(RemoveToolTip, -2000)
    }
}

