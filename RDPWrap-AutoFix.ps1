#Requires -Version 5.1
<#
.SYNOPSIS
    RDP Wrapper 自動修復 / 更新工具（支援繁體中文 / 简体中文 / English）

.DESCRIPTION
    Windows 安裝安全性更新後 termsrv.dll 版本會改變，導致 RDP Wrapper 失效。
    本工具把「下載最新 rdpwrap.ini -> 套用 -> 必要時重新安裝 -> 重啟服務 -> 驗證」
    整合成一個步驟，不需要再手動跑 uninstall.bat / install.bat / reinstall.bat。

    介面語言會依系統語系自動選擇：
      繁體中文系統（zh-TW / zh-HK / zh-MO）→ 繁體中文
      简体中文系統（zh-CN / zh-SG）        → 简体中文
      其他語系                              → English

.PARAMETER Mode
    Menu           顯示互動選單（預設）
    Check          只顯示目前狀態，不做任何變更
    Auto           靜默自動修復：只有在目前 ini 不支援 termsrv.dll 版本時才動作
    Update         下載最新 ini；若內容相同且可用，就不重啟服務
    Force          無條件下載最新 ini、重新套用並重啟服務
    Reinstall      完整重新安裝（uninstall -> install -> 套用 ini -> 重啟）
    RegisterTask   建立登入／每日自動修復排程
    UnregisterTask 移除自動修復排程

.PARAMETER Source
    自訂 rdpwrap.ini 來源網址（省略則依序嘗試內建的多個鏡像）。

.PARAMETER Yes
    不詢問任何確認，直接執行。

.PARAMETER Lang
    介面語言：auto（預設，依系統語系判斷）、zh-TW、zh-CN、en。
    也可以用環境變數 RDPWRAP_LANG 指定，例如 set RDPWRAP_LANG=en。

.EXAMPLE
    .\RDPWrap-AutoFix.ps1 -Mode Check
    .\RDPWrap-AutoFix.ps1 -Mode Auto
    .\RDPWrap-AutoFix.ps1 -Mode Force -Yes
    .\RDPWrap-AutoFix.ps1 -Mode Check -Lang en

.NOTES
    需要系統管理員權限；未提權時會自動要求提權。
    專案首頁：https://github.com/tokyoxpa3/rdpwrap-autofix
#>
[CmdletBinding()]
param(
    [ValidateSet('Menu', 'Auto', 'Check', 'Update', 'Force', 'Reinstall', 'RegisterTask', 'UnregisterTask')]
    [string]$Mode = 'Menu',

    [string]$Source,

    [switch]$Yes,

    [string]$Lang = 'auto'
)

$ErrorActionPreference = 'Stop'

# 主控台統一走 UTF-8，三種語系都能正確輸出
try {
    & chcp.com 65001 > $null
    [Console]::OutputEncoding = [Text.Encoding]::UTF8
} catch { }

$script:ToolVersion = '1.1.1'
$script:Root        = $PSScriptRoot
$script:LogPath     = Join-Path $script:Root 'RDPWrap-AutoFix.log'
$script:BackupDir   = Join-Path $script:Root 'backup'
$script:TaskName    = 'RDPWrap AutoFix'
$script:PkgIni      = Join-Path $script:Root 'rdpwrap.ini'
$script:Installer   = Join-Path $script:Root 'RDPWInst.exe'
$script:IsRdpSession = ($env:SESSIONNAME -like 'RDP*')

# sebaxakerhtc 維護的 ini；GitHub 連不上時依序改用鏡像站
$script:IniUrls = @(
    'https://raw.githubusercontent.com/sebaxakerhtc/rdpwrap.ini/master/rdpwrap.ini',
    'https://cdn.jsdelivr.net/gh/sebaxakerhtc/rdpwrap.ini@master/rdpwrap.ini',
    'https://raw.gitmirror.com/sebaxakerhtc/rdpwrap.ini/master/rdpwrap.ini',
    'https://ghproxy.net/https://raw.githubusercontent.com/sebaxakerhtc/rdpwrap.ini/master/rdpwrap.ini',
    'https://gh-proxy.com/https://raw.githubusercontent.com/sebaxakerhtc/rdpwrap.ini/master/rdpwrap.ini'
)

# 只有在需要完整重裝時才會用到安裝程式，屆時才向官方來源索取
$script:InstallerUrls = @(
    'https://github.com/stascorp/rdpwrap/releases/download/v1.6.2/RDPWrap-v1.6.2.zip',
    'https://ghproxy.net/https://github.com/stascorp/rdpwrap/releases/download/v1.6.2/RDPWrap-v1.6.2.zip',
    'https://gh-proxy.com/https://github.com/stascorp/rdpwrap/releases/download/v1.6.2/RDPWrap-v1.6.2.zip'
)

# ---------------------------------------------------------------- 多語系

$script:Msg = @{
    'zh-TW' = @{
        Downloading          = '下載中：{0}'
        DownloadInvalid      = '內容驗證失敗，略過此來源。'
        DownloadFailed       = '失敗：{0}'
        IniBackedUp          = '已備份舊 ini -> {0}'
        IniWritten           = '已寫入 ini：{0}'
        IniSynced            = '已同步更新本機 ini：{0}'
        SvcNotFound          = '找不到 Terminal Services (TermService) 服務。'
        RdpSessionWarn       = '目前是透過遠端桌面連線執行，重啟服務會中斷這條連線。'
        SvcNotRunning        = 'Terminal Services 目前不是執行中，嘗試啟動…'
        SvcStopping          = '停止 Terminal Services…'
        SvcStarting          = '啟動 Terminal Services…'
        DependentRestarted   = '已重新啟動相依服務：{0}'
        DependentFailed      = '相依服務 {0} 啟動失敗：{1}'
        SvcRestarted         = 'Terminal Services 已重新啟動。'
        SvcAbnormal          = 'Terminal Services 狀態異常：{0}'
        NoInstaller          = '本機沒有 RDPWInst.exe，改從官方來源取得…'
        InstallerDownloading = '下載安裝程式：{0}'
        InstallerReady       = '已取得 RDPWInst.exe。'
        InstallerMissingInZip = '壓縮檔裡找不到 RDPWInst.exe，換下一個來源。'
        InstallerFail        = '無法取得 RDPWInst.exe。請手動到 https://github.com/stascorp/rdpwrap/releases 下載，解壓縮後把 RDPWInst.exe 放到 {0}'
        WrapperUninstalling  = '移除現有 RDP Wrapper…'
        WrapperInstalling    = '重新安裝 RDP Wrapper…'
        WrapperReinstalled   = 'RDP Wrapper 重新安裝完成。'
        WrapperNotDetected   = '重新安裝後仍偵測不到 rdpwrap.dll，通常是防毒軟體阻擋。'
        LocalVersion         = '本機 termsrv.dll 版本：{0}'
        WrapperPath          = 'RDP Wrapper 安裝路徑：{0}'
        AllSourcesFailed     = '所有來源都下載失敗，請檢查網路或 proxy 設定。'
        DownloadOk           = '下載成功：{0}'
        RemoteVersion        = '遠端 ini 版本：{0}（{1} KB）'
        BuildMissing         = '最新 ini 尚未包含 [{0}] 區段，套用後 RDP 可能仍無法運作。'
        ConfirmContinue      = '仍要繼續套用嗎？'
        Cancelled            = '已取消。'
        AlreadyCurrent       = 'ini 已是最新且支援目前組建，不需要任何變更。'
        ConfirmRestartRdp    = '重啟 Terminal Services 會中斷目前的遠端桌面連線，要繼續嗎？'
        IncompleteInstall    = '偵測不到完整的 RDP Wrapper 安裝，改為執行完整安裝。'
        VerifyLoaded         = '驗證：rdpwrap.dll 已載入 Terminal Services。'
        VerifyNotLoaded      = '驗證：在 svchost 中找不到 rdpwrap.dll（可能被防毒阻擋，或需要重新開機）。'
        VerifySupported      = '驗證：目前 ini 支援 termsrv.dll {0}。'
        VerifyUnsupported    = '驗證：目前 ini 仍不支援 termsrv.dll {0}。'
        TaskCreated          = '已建立排程工作「{0}」：登入後 30 秒與每日 12:00 自動檢查。'
        TaskNotFound         = '沒有找到自動修復排程。'
        TaskRemoved          = '已移除自動修復排程。'
        NeedAdmin            = '需要系統管理員權限，正在請求提權…'
        AutoFixStart         = '偵測到 RDP Wrapper 失效，開始自動修復…'
        AutoFixFailed        = '自動修復失敗：{0}'
        InvalidOption        = '無效的選項。'
        RunFailed            = '執行失敗：{0}'
        Unknown              = '未知'
        LabelBuild           = 'Windows 組建'
        LabelTermsrv         = 'termsrv.dll'
        LabelWrapper         = 'Wrapper 狀態'
        LabelIniVersion      = '目前 ini 版本'
        LabelIniSupport      = 'ini 支援此組建'
        LabelService         = 'Terminal Services'
        WrapperNotInstalled  = '未安裝 / 不完整'
        WrapperInstalled     = '已安裝（{0}）'
        SupportNo            = '否（RDP 目前應該是失效的）'
        SupportYes           = '是'
        MenuTitle            = 'RDP Wrapper 一鍵修復工具'
        Menu1                = '檢查並自動修復（建議）'
        Menu2                = '強制重新下載並套用最新 ini'
        Menu3                = '完整重新安裝（移除 -> 安裝 -> 套用 ini）'
        Menu4                = '只重新啟動 Terminal Services'
        Menu5                = '建立自動修復排程（登入後 / 每日）'
        Menu6                = '移除自動修復排程'
        Menu0                = '離開'
        PromptChoice         = '請選擇'
        PromptEnter          = '按 Enter 回到選單'
        LangNote             = '介面語言'
    }

    'zh-CN' = @{
        Downloading          = '下载中：{0}'
        DownloadInvalid      = '内容校验失败，跳过此来源。'
        DownloadFailed       = '失败：{0}'
        IniBackedUp          = '已备份旧 ini -> {0}'
        IniWritten           = '已写入 ini：{0}'
        IniSynced            = '已同步更新本机 ini：{0}'
        SvcNotFound          = '找不到 Terminal Services (TermService) 服务。'
        RdpSessionWarn       = '当前是通过远程桌面连接运行，重启服务会中断这条连接。'
        SvcNotRunning        = 'Terminal Services 当前未运行，尝试启动…'
        SvcStopping          = '停止 Terminal Services…'
        SvcStarting          = '启动 Terminal Services…'
        DependentRestarted   = '已重新启动依赖服务：{0}'
        DependentFailed      = '依赖服务 {0} 启动失败：{1}'
        SvcRestarted         = 'Terminal Services 已重新启动。'
        SvcAbnormal          = 'Terminal Services 状态异常：{0}'
        NoInstaller          = '本机没有 RDPWInst.exe，改从官方来源获取…'
        InstallerDownloading = '下载安装程序：{0}'
        InstallerReady       = '已获取 RDPWInst.exe。'
        InstallerMissingInZip = '压缩包里找不到 RDPWInst.exe，换下一个来源。'
        InstallerFail        = '无法获取 RDPWInst.exe。请手动到 https://github.com/stascorp/rdpwrap/releases 下载，解压后把 RDPWInst.exe 放到 {0}'
        WrapperUninstalling  = '移除现有 RDP Wrapper…'
        WrapperInstalling    = '重新安装 RDP Wrapper…'
        WrapperReinstalled   = 'RDP Wrapper 重新安装完成。'
        WrapperNotDetected   = '重新安装后仍检测不到 rdpwrap.dll，通常是杀毒软件拦截。'
        LocalVersion         = '本机 termsrv.dll 版本：{0}'
        WrapperPath          = 'RDP Wrapper 安装路径：{0}'
        AllSourcesFailed     = '所有来源都下载失败，请检查网络或代理设置。'
        DownloadOk           = '下载成功：{0}'
        RemoteVersion        = '远端 ini 版本：{0}（{1} KB）'
        BuildMissing         = '最新 ini 尚未包含 [{0}] 区段，套用后 RDP 可能仍无法工作。'
        ConfirmContinue      = '仍要继续套用吗？'
        Cancelled            = '已取消。'
        AlreadyCurrent       = 'ini 已是最新且支持当前版本，无需任何变更。'
        ConfirmRestartRdp    = '重启 Terminal Services 会中断当前的远程桌面连接，要继续吗？'
        IncompleteInstall    = '检测不到完整的 RDP Wrapper 安装，改为执行完整安装。'
        VerifyLoaded         = '验证：rdpwrap.dll 已加载到 Terminal Services。'
        VerifyNotLoaded      = '验证：在 svchost 中找不到 rdpwrap.dll（可能被杀毒软件拦截，或需要重启）。'
        VerifySupported      = '验证：当前 ini 支持 termsrv.dll {0}。'
        VerifyUnsupported    = '验证：当前 ini 仍不支持 termsrv.dll {0}。'
        TaskCreated          = '已创建计划任务“{0}”：登录后 30 秒与每天 12:00 自动检查。'
        TaskNotFound         = '没有找到自动修复任务。'
        TaskRemoved          = '已移除自动修复任务。'
        NeedAdmin            = '需要管理员权限，正在请求提权…'
        AutoFixStart         = '检测到 RDP Wrapper 失效，开始自动修复…'
        AutoFixFailed        = '自动修复失败：{0}'
        InvalidOption        = '无效的选项。'
        RunFailed            = '执行失败：{0}'
        Unknown              = '未知'
        LabelBuild           = 'Windows 版本'
        LabelTermsrv         = 'termsrv.dll'
        LabelWrapper         = 'Wrapper 状态'
        LabelIniVersion      = '当前 ini 版本'
        LabelIniSupport      = 'ini 支持此版本'
        LabelService         = 'Terminal Services'
        WrapperNotInstalled  = '未安装 / 不完整'
        WrapperInstalled     = '已安装（{0}）'
        SupportNo            = '否（RDP 目前应该是失效的）'
        SupportYes           = '是'
        MenuTitle            = 'RDP Wrapper 一键修复工具'
        Menu1                = '检查并自动修复（建议）'
        Menu2                = '强制重新下载并套用最新 ini'
        Menu3                = '完整重新安装（移除 -> 安装 -> 套用 ini）'
        Menu4                = '只重新启动 Terminal Services'
        Menu5                = '创建自动修复任务（登录后 / 每天）'
        Menu6                = '移除自动修复任务'
        Menu0                = '退出'
        PromptChoice         = '请选择'
        PromptEnter          = '按 Enter 返回菜单'
        LangNote             = '界面语言'
    }

    'en' = @{
        Downloading          = 'Downloading: {0}'
        DownloadInvalid      = 'Content validation failed, skipping this source.'
        DownloadFailed       = 'Failed: {0}'
        IniBackedUp          = 'Backed up old ini -> {0}'
        IniWritten           = 'Wrote ini: {0}'
        IniSynced            = 'Synced local ini copy: {0}'
        SvcNotFound          = 'Terminal Services (TermService) was not found.'
        RdpSessionWarn       = 'Running inside a Remote Desktop session; restarting the service will disconnect it.'
        SvcNotRunning        = 'Terminal Services is not running, trying to start it...'
        SvcStopping          = 'Stopping Terminal Services...'
        SvcStarting          = 'Starting Terminal Services...'
        DependentRestarted   = 'Restarted dependent service: {0}'
        DependentFailed      = 'Failed to start dependent service {0}: {1}'
        SvcRestarted         = 'Terminal Services restarted.'
        SvcAbnormal          = 'Terminal Services is in an unexpected state: {0}'
        NoInstaller          = 'RDPWInst.exe is missing locally, fetching it from the official source...'
        InstallerDownloading = 'Downloading installer: {0}'
        InstallerReady       = 'RDPWInst.exe acquired.'
        InstallerMissingInZip = 'RDPWInst.exe not found in the archive, trying the next source.'
        InstallerFail        = 'Could not obtain RDPWInst.exe. Download it manually from https://github.com/stascorp/rdpwrap/releases, extract it, and place it in {0}'
        WrapperUninstalling  = 'Removing existing RDP Wrapper...'
        WrapperInstalling    = 'Reinstalling RDP Wrapper...'
        WrapperReinstalled   = 'RDP Wrapper reinstalled.'
        WrapperNotDetected   = 'rdpwrap.dll still not detected after reinstall; usually blocked by antivirus.'
        LocalVersion         = 'Local termsrv.dll version: {0}'
        WrapperPath          = 'RDP Wrapper install path: {0}'
        AllSourcesFailed     = 'All sources failed to download. Check your network or proxy settings.'
        DownloadOk           = 'Downloaded successfully: {0}'
        RemoteVersion        = 'Remote ini version: {0} ({1} KB)'
        BuildMissing         = 'The latest ini has no [{0}] section yet; RDP may still not work after applying it.'
        ConfirmContinue      = 'Continue anyway?'
        Cancelled            = 'Cancelled.'
        AlreadyCurrent       = 'ini is already current and supports this build. Nothing to do.'
        ConfirmRestartRdp    = 'Restarting Terminal Services will disconnect this Remote Desktop session. Continue?'
        IncompleteInstall    = 'A complete RDP Wrapper install was not detected; running a full install instead.'
        VerifyLoaded         = 'Verified: rdpwrap.dll is loaded by Terminal Services.'
        VerifyNotLoaded      = 'Verified: rdpwrap.dll not found in svchost (blocked by antivirus, or a reboot is required).'
        VerifySupported      = 'Verified: current ini supports termsrv.dll {0}.'
        VerifyUnsupported    = 'Verified: current ini still does not support termsrv.dll {0}.'
        TaskCreated          = 'Scheduled task "{0}" created: checks 30s after logon and daily at 12:00.'
        TaskNotFound         = 'No auto-fix task found.'
        TaskRemoved          = 'Auto-fix task removed.'
        NeedAdmin            = 'Administrator rights required, requesting elevation...'
        AutoFixStart         = 'RDP Wrapper is not working, starting auto repair...'
        AutoFixFailed        = 'Auto repair failed: {0}'
        InvalidOption        = 'Invalid option.'
        RunFailed            = 'Failed: {0}'
        Unknown              = 'unknown'
        LabelBuild           = 'Windows build'
        LabelTermsrv         = 'termsrv.dll'
        LabelWrapper         = 'Wrapper status'
        LabelIniVersion      = 'Current ini'
        LabelIniSupport      = 'Ini supports build'
        LabelService         = 'Terminal Services'
        WrapperNotInstalled  = 'not installed / incomplete'
        WrapperInstalled     = 'installed ({0})'
        SupportNo            = 'no (RDP is probably not working)'
        SupportYes           = 'yes'
        MenuTitle            = 'RDP Wrapper AutoFix'
        Menu1                = 'Check and auto-repair (recommended)'
        Menu2                = 'Force re-download and apply the latest ini'
        Menu3                = 'Full reinstall (remove -> install -> apply ini)'
        Menu4                = 'Restart Terminal Services only'
        Menu5                = 'Create auto-fix scheduled task (logon / daily)'
        Menu6                = 'Remove auto-fix scheduled task'
        Menu0                = 'Exit'
        PromptChoice         = 'Select'
        PromptEnter          = 'Press Enter to return to the menu'
        LangNote             = 'Language'
    }
}

function ConvertTo-LanguageTag {
    param([string]$Name)
    if ([string]::IsNullOrWhiteSpace($Name)) { return $null }
    $n = $Name.ToLowerInvariant()
    if ($n -like 'zh*') {
        if ($n -match 'hant|tw|hk|mo|cht') { return 'zh-TW' }
        return 'zh-CN'
    }
    if ($n -like 'en*') { return 'en' }
    return $null
}

function Get-PreferredUiLanguageNames {
    $names = New-Object System.Collections.Generic.List[string]

    # HKCU 的 PreferredUILanguages 是使用者層級覆寫；MuiCached 是機器層級的顯示語言。
    # 兩者都在登錄檔裡，不會像 .NET culture 那樣被主控台代碼頁影響。
    foreach ($entry in @(
            @('HKCU:\Control Panel\Desktop', 'PreferredUILanguages'),
            @('HKCU:\Control Panel\Desktop\MuiCached', 'MachinePreferredUILanguages')
        )) {
        try {
            $value = (Get-ItemProperty -LiteralPath $entry[0] -Name $entry[1] -ErrorAction Stop).($entry[1])
            foreach ($item in @($value)) {
                if (-not [string]::IsNullOrWhiteSpace($item)) { $names.Add([string]$item) }
            }
        } catch { }
    }

    return $names
}

function Resolve-Language {
    param([string]$Requested)

    # 1) 參數 / 環境變數 明確指定
    foreach ($explicit in @($Requested, $env:RDPWRAP_LANG)) {
        if ([string]::IsNullOrWhiteSpace($explicit)) { continue }
        if ($explicit -eq 'auto') { continue }
        $tag = ConvertTo-LanguageTag $explicit
        if ($tag) { return $tag }
        if ($explicit -match '^(tw|hant|zh-tw)$') { return 'zh-TW' }
        if ($explicit -match '^(cn|hans|zh-cn)$') { return 'zh-CN' }
        if ($explicit -match '^en') { return 'en' }
    }

    # 2) 系統顯示語言：優先讀登錄檔
    #    為什麼不用 CurrentUICulture？因為「先 chcp 65001 再啟動 PowerShell」時，
    #    .NET 會把 UI culture 誤報成 en-US（實測可重現），登錄檔不會有這問題。
    foreach ($name in (Get-PreferredUiLanguageNames)) {
        $tag = ConvertTo-LanguageTag $name
        if ($tag) { return $tag }
        return 'en'     # 有明確偏好但非中英文 → 英文
    }

    # 3) 系統地區設定（Get-WinSystemLocale 也不受 chcp 影響）
    try {
        $tag = ConvertTo-LanguageTag ([string](Get-WinSystemLocale).Name)
        if ($tag) { return $tag }
    } catch { }

    # 4) .NET UI culture：前面都取不到時才參考（chcp 65001 下可能不準，所以排後面）
    $uiName = ''
    try { $uiName = [string][Globalization.CultureInfo]::CurrentUICulture.Name } catch { }
    if ([string]::IsNullOrWhiteSpace($uiName)) {
        try { $uiName = [string](Get-UICulture).Name } catch { }
    }
    if (-not [string]::IsNullOrWhiteSpace($uiName) -and $uiName -notmatch '^invariant') {
        $tag = ConvertTo-LanguageTag $uiName
        if ($tag) { return $tag }
        return 'en'
    }

    # 5) 登錄檔兜底：0404 = zh-TW、0c04 = zh-HK、0804/1004 = zh-CN
    try {
        $id = [string](Get-ItemProperty -LiteralPath 'HKLM:\SYSTEM\CurrentControlSet\Control\Nls\Language' `
                                        -Name 'InstallLanguage' -ErrorAction Stop).InstallLanguage
        switch ($id.ToLower()) {
            '0404' { return 'zh-TW' }
            '0c04' { return 'zh-TW' }
            '0804' { return 'zh-CN' }
            '1004' { return 'zh-CN' }
        }
    } catch { }

    return 'en'
}

$script:Lang = Resolve-Language -Requested $Lang

function T {
    param(
        [Parameter(Mandatory, Position = 0)][string]$Key,
        [Parameter(Position = 1, ValueFromRemainingArguments = $true)][object[]]$FormatArgs
    )

    $text = $script:Msg[$script:Lang][$Key]
    if (-not $text) { $text = $script:Msg['en'][$Key] }
    if (-not $text) { $text = $Key }

    if ($FormatArgs -and $FormatArgs.Count -gt 0) {
        try { $text = [string]::Format($text, $FormatArgs) } catch { }
    }
    return $text
}

# 中日韓字元佔兩欄，這樣三種語系的狀態列才會對齊
function Get-DisplayWidth {
    param([string]$Text)
    $width = 0
    foreach ($ch in $Text.ToCharArray()) {
        $code = [int]$ch
        if (($code -ge 0x1100 -and $code -le 0x115F) -or
            ($code -ge 0x2E80 -and $code -le 0xA4CF) -or
            ($code -ge 0xAC00 -and $code -le 0xD7A3) -or
            ($code -ge 0xF900 -and $code -le 0xFAFF) -or
            ($code -ge 0xFE30 -and $code -le 0xFE6F) -or
            ($code -ge 0xFF00 -and $code -le 0xFF60) -or
            ($code -ge 0xFFE0 -and $code -le 0xFFE6)) { $width += 2 }
        else { $width += 1 }
    }
    return $width
}

function Format-Row {
    param([string]$Label, [string]$Value, [int]$Width = 20)
    $pad = $Width - (Get-DisplayWidth $Label)
    if ($pad -lt 0) { $pad = 0 }
    return (' ' + $Label + (' ' * $pad) + ': ' + $Value)
}

# ---------------------------------------------------------------- 輸出 / 記錄

function Write-Log {
    param(
        [Parameter(Mandatory)][string]$Message,
        [ValidateSet('INFO', 'OK', 'WARN', 'ERROR', 'STEP')][string]$Level = 'INFO'
    )
    $stamp = Get-Date -Format 'yyyy-MM-dd HH:mm:ss'
    $line  = "[$stamp][$Level] $Message"
    switch ($Level) {
        'OK'    { Write-Host $line -ForegroundColor Green }
        'WARN'  { Write-Host $line -ForegroundColor Yellow }
        'ERROR' { Write-Host $line -ForegroundColor Red }
        'STEP'  { Write-Host $line -ForegroundColor Cyan }
        default { Write-Host $line }
    }
    try { Add-Content -LiteralPath $script:LogPath -Value $line -Encoding UTF8 } catch { }
}

function Confirm-Action {
    param([Parameter(Mandatory)][string]$Message)
    if ($Yes -or $Mode -eq 'Auto') { return $true }
    $answer = Read-Host "$Message [Y/N]"
    return ($answer -match '^(y|yes)$')
}

function Initialize-Tls {
    try {
        [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
    } catch { }
}

# -------------------------------------------------------------------- 環境偵測

function Test-Admin {
    $identity  = [Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = New-Object Security.Principal.WindowsPrincipal($identity)
    return $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Invoke-SelfElevate {
    $arguments = @(
        '-NoProfile', '-ExecutionPolicy', 'Bypass',
        '-File', "`"$PSCommandPath`"",
        '-Mode', $Mode
    )
    if ($Source) { $arguments += @('-Source', "`"$Source`"") }
    if ($Yes)    { $arguments += '-Yes' }
    # 傳入已解析好的語言，提權後的視窗才會用同一個語系
    $arguments += @('-Lang', $script:Lang)
    Start-Process -FilePath 'powershell.exe' -ArgumentList $arguments -Verb RunAs | Out-Null
}

function Get-WindowsBuild {
    try {
        $key   = Get-ItemProperty -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion' -ErrorAction Stop
        $build = [string]$key.CurrentBuildNumber
        if ($key.UBR) { $build = "$build.$($key.UBR)" }
        return $build
    } catch {
        return (T 'Unknown')
    }
}

function Get-TermsrvVersion {
    $file = Join-Path $env:SystemRoot 'System32\termsrv.dll'
    if (-not (Test-Path -LiteralPath $file)) { return $null }
    $vi = (Get-Item -LiteralPath $file).VersionInfo
    return "$($vi.FileMajorPart).$($vi.FileMinorPart).$($vi.FileBuildPart).$($vi.FilePrivatePart)"
}

function Get-WrapperInstall {
    $regPath = 'HKLM:\SYSTEM\CurrentControlSet\Services\TermService\Parameters'

    $dll = $null
    try {
        $dll = (Get-ItemProperty -LiteralPath $regPath -Name 'ServiceDll' -ErrorAction Stop).ServiceDll
    } catch {
        $dll = $null
    }

    $expanded = $null
    if ($dll) { $expanded = [Environment]::ExpandEnvironmentVariables($dll) }

    $dir = Join-Path ${env:ProgramFiles} 'RDP Wrapper'
    if ($expanded) { $dir = Split-Path -Parent $expanded }

    $isInstalled = $false
    if ($dll -and $dll -match 'rdpwrap\.dll' -and $expanded -and (Test-Path -LiteralPath $expanded)) {
        $isInstalled = $true
    }

    return [pscustomobject]@{
        ServiceDll  = $dll
        DllFile     = $expanded
        Dir         = $dir
        IniPath     = Join-Path $dir 'rdpwrap.ini'
        IsInstalled = $isInstalled
    }
}

function Get-IniInfo {
    param([Parameter(Mandatory)][string]$Path)

    $info = [pscustomobject]@{
        Exists  = $false
        Path    = $Path
        Updated = ''
        Builds  = @()
        Size    = 0
        Text    = ''
    }

    if (-not (Test-Path -LiteralPath $Path)) { return $info }

    $bytes = [IO.File]::ReadAllBytes($Path)
    $text  = [Text.Encoding]::UTF8.GetString($bytes)

    $info.Exists = $true
    $info.Size   = $bytes.Length
    $info.Text   = $text

    $m = [regex]::Match($text, '(?m)^\s*Updated\s*=\s*(\S+)')
    if ($m.Success) { $info.Updated = $m.Groups[1].Value }

    $info.Builds = @(
        [regex]::Matches($text, '(?m)^\[(\d+\.\d+\.\d+\.\d+)\]') |
            ForEach-Object { $_.Groups[1].Value } |
            Sort-Object -Unique
    )

    return $info
}

function Get-Status {
    $version   = Get-TermsrvVersion
    $wrapper   = Get-WrapperInstall
    $installed = Get-IniInfo -Path $wrapper.IniPath

    $svc = Get-Service -Name TermService -ErrorAction SilentlyContinue
    $svcStatus = $null
    if ($svc) { $svcStatus = $svc.Status }

    $supports = $false
    if ($version -and $installed.Builds -contains $version) { $supports = $true }

    return [pscustomobject]@{
        Build         = Get-WindowsBuild
        Termsrv       = $version
        WrapperDir    = $wrapper.Dir
        WrapperOk     = $wrapper.IsInstalled
        IniPath       = $wrapper.IniPath
        IniExists     = $installed.Exists
        IniUpdated    = $installed.Updated
        IniSupports   = $supports
        ServiceStatus = $svcStatus
    }
}

function Show-Status {
    $s = Get-Status

    $wrapperText = (T 'WrapperNotInstalled')
    if ($s.WrapperOk) { $wrapperText = (T 'WrapperInstalled' $s.WrapperDir) }

    $supportText = (T 'SupportNo')
    if ($s.IniSupports) { $supportText = (T 'SupportYes') }

    Write-Host ''
    Write-Host '------------------------------------------------------------' -ForegroundColor DarkGray
    Write-Host (Format-Row (T 'LabelBuild')      $s.Build)
    Write-Host (Format-Row (T 'LabelTermsrv')    $s.Termsrv)
    Write-Host (Format-Row (T 'LabelWrapper')    $wrapperText)
    Write-Host (Format-Row (T 'LabelIniVersion') $s.IniUpdated)
    Write-Host (Format-Row (T 'LabelIniSupport') $supportText)
    Write-Host (Format-Row (T 'LabelService')    $s.ServiceStatus)
    Write-Host '------------------------------------------------------------' -ForegroundColor DarkGray
    Write-Host ''
    return $s
}

# ------------------------------------------------------------------ ini 下載

function Test-IniText {
    param([string]$Text)
    if ([string]::IsNullOrWhiteSpace($Text)) { return $false }
    if ($Text.Length -lt 100000) { return $false }
    if ($Text -notmatch '(?m)^\[Main\]') { return $false }
    if ($Text -notmatch '(?m)^\[PatchCodes\]') { return $false }
    if ($Text -notmatch '(?m)^\s*Updated\s*=') { return $false }
    return $true
}

function Get-NormalizedIni {
    param([string]$Text)
    if ([string]::IsNullOrEmpty($Text)) { return '' }
    if ($Text[0] -eq [char]0xFEFF) { $Text = $Text.Substring(1) }
    return ($Text -replace "`r`n", "`n").TrimEnd()
}

function Get-RemoteIni {
    param([Parameter(Mandatory)][string[]]$Urls)

    Initialize-Tls

    foreach ($url in $Urls) {
        try {
            Write-Log (T 'Downloading' $url) 'STEP'
            $response = Invoke-WebRequest -Uri $url -UseBasicParsing -TimeoutSec 45 `
                                          -Headers @{ 'User-Agent' = "RDPWrap-AutoFix/$($script:ToolVersion)" } `
                                          -ErrorAction Stop
            $text = [Text.Encoding]::UTF8.GetString($response.RawContentStream.ToArray())

            if (-not (Test-IniText -Text $text)) {
                Write-Log (T 'DownloadInvalid') 'WARN'
                continue
            }

            $updated = ''
            $m = [regex]::Match($text, '(?m)^\s*Updated\s*=\s*(\S+)')
            if ($m.Success) { $updated = $m.Groups[1].Value }

            $builds = @(
                [regex]::Matches($text, '(?m)^\[(\d+\.\d+\.\d+\.\d+)\]') |
                    ForEach-Object { $_.Groups[1].Value } |
                    Sort-Object -Unique
            )

            return [pscustomobject]@{
                Url     = $url
                Text    = $text
                Updated = $updated
                Builds  = $builds
                Size    = $text.Length
            }
        } catch {
            Write-Log (T 'DownloadFailed' $_.Exception.Message) 'WARN'
        }
    }

    return $null
}

# ------------------------------------------------------------------ ini 套用

function Remove-OldBackups {
    param([int]$Keep = 10)
    if (-not (Test-Path -LiteralPath $script:BackupDir)) { return }
    Get-ChildItem -LiteralPath $script:BackupDir -Filter 'rdpwrap.ini.*.bak' |
        Sort-Object LastWriteTime -Descending |
        Select-Object -Skip $Keep |
        ForEach-Object { Remove-Item -LiteralPath $_.FullName -Force -ErrorAction SilentlyContinue }
}

function Save-IniText {
    param(
        [Parameter(Mandatory)][string]$Text,
        [Parameter(Mandatory)][string]$InstallDir
    )

    if (-not (Test-Path -LiteralPath $script:BackupDir)) {
        New-Item -ItemType Directory -Path $script:BackupDir -Force | Out-Null
    }

    $target = Join-Path $InstallDir 'rdpwrap.ini'

    if (Test-Path -LiteralPath $target) {
        $stamp  = Get-Date -Format 'yyyyMMdd-HHmmss'
        $backup = Join-Path $script:BackupDir "rdpwrap.ini.$stamp.bak"
        Copy-Item -LiteralPath $target -Destination $backup -Force
        Write-Log (T 'IniBackedUp' $backup)
    }

    if (-not (Test-Path -LiteralPath $InstallDir)) {
        New-Item -ItemType Directory -Path $InstallDir -Force | Out-Null
    }

    $utf8NoBom = New-Object Text.UTF8Encoding($false)
    [IO.File]::WriteAllText($target, $Text, $utf8NoBom)
    Write-Log (T 'IniWritten' $target) 'OK'

    if (-not [string]::Equals($target, $script:PkgIni, 'OrdinalIgnoreCase')) {
        [IO.File]::WriteAllText($script:PkgIni, $Text, $utf8NoBom)
        Write-Log (T 'IniSynced' $script:PkgIni)
    }

    Remove-OldBackups
    return $target
}

# -------------------------------------------------------------- 服務 / 安裝

function Restart-TermService {
    $service = Get-Service -Name TermService -ErrorAction SilentlyContinue
    if (-not $service) { throw (T 'SvcNotFound') }

    $dependents = @(
        $service.DependentServices |
            Where-Object { $_.Status -eq 'Running' } |
            Select-Object -ExpandProperty Name
    )

    if ($script:IsRdpSession) {
        Write-Log (T 'RdpSessionWarn') 'WARN'
    }

    if ($service.Status -ne 'Running') {
        Write-Log (T 'SvcNotRunning') 'WARN'
        Start-Service -Name TermService
    } else {
        Write-Log (T 'SvcStopping') 'STEP'
        Stop-Service -Name TermService -Force -ErrorAction Stop

        $deadline = (Get-Date).AddSeconds(60)
        while ((Get-Service -Name TermService).Status -ne 'Stopped' -and (Get-Date) -lt $deadline) {
            Start-Sleep -Milliseconds 500
        }

        Write-Log (T 'SvcStarting') 'STEP'
        Start-Service -Name TermService
    }

    $deadline = (Get-Date).AddSeconds(60)
    while ((Get-Service -Name TermService).Status -ne 'Running' -and (Get-Date) -lt $deadline) {
        Start-Sleep -Milliseconds 500
    }

    foreach ($name in $dependents) {
        $dep = Get-Service -Name $name -ErrorAction SilentlyContinue
        if ($dep -and $dep.Status -ne 'Running') {
            try {
                Start-Service -Name $name
                Write-Log (T 'DependentRestarted' $name)
            } catch {
                Write-Log (T 'DependentFailed' $name $_.Exception.Message) 'WARN'
            }
        }
    }

    $final = (Get-Service -Name TermService).Status
    if ($final -eq 'Running') {
        Write-Log (T 'SvcRestarted') 'OK'
    } else {
        Write-Log (T 'SvcAbnormal' $final) 'ERROR'
    }
    return $final
}

function Get-Installer {
    if (Test-Path -LiteralPath $script:Installer) { return $script:Installer }

    Write-Log (T 'NoInstaller') 'WARN'
    Initialize-Tls

    $tmp = Join-Path $env:TEMP ("rdpwrap-autofix-" + [Guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Path $tmp -Force | Out-Null

    try {
        foreach ($url in $script:InstallerUrls) {
            try {
                Write-Log (T 'InstallerDownloading' $url) 'STEP'
                $zip = Join-Path $tmp 'rdpwrap.zip'
                Invoke-WebRequest -Uri $url -OutFile $zip -UseBasicParsing -TimeoutSec 90 `
                                  -Headers @{ 'User-Agent' = "RDPWrap-AutoFix/$($script:ToolVersion)" } `
                                  -ErrorAction Stop

                Expand-Archive -LiteralPath $zip -DestinationPath $tmp -Force

                $found = Get-ChildItem -LiteralPath $tmp -Recurse -Filter 'RDPWInst.exe' -ErrorAction SilentlyContinue |
                         Select-Object -First 1
                if ($found) {
                    Copy-Item -LiteralPath $found.FullName -Destination $script:Installer -Force
                    Write-Log (T 'InstallerReady') 'OK'
                    return $script:Installer
                }

                Write-Log (T 'InstallerMissingInZip') 'WARN'
            } catch {
                Write-Log (T 'DownloadFailed' $_.Exception.Message) 'WARN'
            }
        }
    } finally {
        Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
    }

    throw (T 'InstallerFail' $script:Root)
}

function Invoke-WrapperReinstall {
    $installer = Get-Installer

    Write-Log (T 'WrapperUninstalling') 'STEP'
    & $installer -u | Out-Null
    Start-Sleep -Seconds 2

    Write-Log (T 'WrapperInstalling') 'STEP'
    & $installer -i | Out-Null
    Start-Sleep -Seconds 2

    $wrapper = Get-WrapperInstall
    if ($wrapper.IsInstalled) {
        Write-Log (T 'WrapperReinstalled') 'OK'
    } else {
        Write-Log (T 'WrapperNotDetected') 'WARN'
    }
    return $wrapper
}

function Test-WrapperLoaded {
    try {
        foreach ($process in (Get-Process -Name svchost -ErrorAction SilentlyContinue)) {
            try {
                $hit = $process.Modules | Where-Object { $_.ModuleName -ieq 'rdpwrap.dll' }
                if ($hit) { return $true }
            } catch { }
        }
    } catch { }
    return $false
}

# ------------------------------------------------------------------ 主流程

function Invoke-UpdateFlow {
    param(
        [switch]$Reinstall,
        [switch]$SkipIfCurrent,
        [switch]$AllowMissingBuild
    )

    $version = Get-TermsrvVersion
    Write-Log (T 'LocalVersion' $version) 'STEP'

    $wrapper = Get-WrapperInstall
    Write-Log (T 'WrapperPath' $wrapper.Dir)

    $installed = Get-IniInfo -Path $wrapper.IniPath

    $urls = $script:IniUrls
    if ($Source) { $urls = @($Source) }

    $remote = Get-RemoteIni -Urls $urls
    if (-not $remote) {
        Write-Log (T 'AllSourcesFailed') 'ERROR'
        return $false
    }
    Write-Log (T 'DownloadOk' $remote.Url) 'OK'
    Write-Log (T 'RemoteVersion' $remote.Updated ([math]::Round($remote.Size / 1KB)))

    $supports = $false
    if ($remote.Builds -contains $version) { $supports = $true }

    if (-not $supports) {
        Write-Log (T 'BuildMissing' $version) 'WARN'
        if (-not $AllowMissingBuild) {
            if (-not (Confirm-Action (T 'ConfirmContinue'))) {
                Write-Log (T 'Cancelled') 'WARN'
                return $false
            }
        }
    }

    $sameContent = $false
    if ($installed.Exists -and ((Get-NormalizedIni $installed.Text) -eq (Get-NormalizedIni $remote.Text))) {
        $sameContent = $true
    }

    $alreadyGood = ($wrapper.IsInstalled -and ($installed.Builds -contains $version))

    if ($SkipIfCurrent -and $sameContent -and $alreadyGood) {
        Write-Log (T 'AlreadyCurrent') 'OK'
        return $true
    }

    if ($script:IsRdpSession) {
        if (-not (Confirm-Action (T 'ConfirmRestartRdp'))) {
            Write-Log (T 'Cancelled') 'WARN'
            return $false
        }
    }

    # 先讓本機 ini 就緒，重新安裝時安裝程式會從這裡複製
    $utf8NoBom = New-Object Text.UTF8Encoding($false)
    [IO.File]::WriteAllText($script:PkgIni, $remote.Text, $utf8NoBom)

    if ($Reinstall) {
        $wrapper = Invoke-WrapperReinstall
    } elseif (-not $wrapper.IsInstalled) {
        Write-Log (T 'IncompleteInstall') 'WARN'
        $wrapper = Invoke-WrapperReinstall
    }

    Save-IniText -Text $remote.Text -InstallDir $wrapper.Dir | Out-Null
    Restart-TermService | Out-Null

    Start-Sleep -Seconds 2
    $after = Get-Status

    Write-Host ''
    if (Test-WrapperLoaded) {
        Write-Log (T 'VerifyLoaded') 'OK'
    } else {
        Write-Log (T 'VerifyNotLoaded') 'WARN'
    }

    if ($after.IniSupports) {
        Write-Log (T 'VerifySupported' $after.Termsrv) 'OK'
    } else {
        Write-Log (T 'VerifyUnsupported' $after.Termsrv) 'WARN'
    }

    return $true
}

# ------------------------------------------------------------------ 排程工作

function Register-AutoFixTask {
    $argument = "-NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File `"$PSCommandPath`" -Mode Auto -Lang $($script:Lang)"

    $action = New-ScheduledTaskAction -Execute 'powershell.exe' -Argument $argument -WorkingDirectory $script:Root

    $logonTrigger = New-ScheduledTaskTrigger -AtLogOn
    $logonTrigger.Delay = 'PT30S'
    $dailyTrigger = New-ScheduledTaskTrigger -Daily -At '12:00'

    $settings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries `
        -StartWhenAvailable -RunOnlyIfNetworkAvailable -ExecutionTimeLimit (New-TimeSpan -Minutes 15)

    $principal = New-ScheduledTaskPrincipal -UserId 'SYSTEM' -LogonType ServiceAccount -RunLevel Highest

    Register-ScheduledTask -TaskName $script:TaskName -Action $action `
        -Trigger @($logonTrigger, $dailyTrigger) -Settings $settings -Principal $principal -Force | Out-Null

    Write-Log (T 'TaskCreated' $script:TaskName) 'OK'
}

function Unregister-AutoFixTask {
    $task = Get-ScheduledTask -TaskName $script:TaskName -ErrorAction SilentlyContinue
    if (-not $task) {
        Write-Log (T 'TaskNotFound') 'WARN'
        return
    }
    Unregister-ScheduledTask -TaskName $script:TaskName -Confirm:$false
    Write-Log (T 'TaskRemoved') 'OK'
}

# ------------------------------------------------------------------ 進入點

if (-not (Test-Admin)) {
    Write-Host (T 'NeedAdmin') -ForegroundColor Yellow
    Invoke-SelfElevate
    exit
}

switch ($Mode) {
    'Check' {
        Show-Status | Out-Null
    }

    'Auto' {
        $status = Get-Status
        if ($status.WrapperOk -and $status.IniSupports) { exit 0 }
        Write-Log (T 'AutoFixStart') 'WARN'
        try {
            Invoke-UpdateFlow -SkipIfCurrent -AllowMissingBuild | Out-Null
        } catch {
            Write-Log (T 'AutoFixFailed' $_.Exception.Message) 'ERROR'
            exit 1
        }
    }

    'Update' {
        Show-Status | Out-Null
        Invoke-UpdateFlow -SkipIfCurrent | Out-Null
    }

    'Force' {
        Show-Status | Out-Null
        Invoke-UpdateFlow -AllowMissingBuild | Out-Null
    }

    'Reinstall' {
        Show-Status | Out-Null
        Invoke-UpdateFlow -Reinstall -AllowMissingBuild | Out-Null
    }

    'RegisterTask' {
        Register-AutoFixTask
    }

    'UnregisterTask' {
        Unregister-AutoFixTask
    }

    default {
        $menuItems = @(
            @('1', 'Menu1'),
            @('2', 'Menu2'),
            @('3', 'Menu3'),
            @('4', 'Menu4'),
            @('5', 'Menu5'),
            @('6', 'Menu6'),
            @('0', 'Menu0')
        )

        while ($true) {
            Clear-Host
            Write-Host '============================================================' -ForegroundColor Cyan
            Write-Host ("  {0}  v{1}" -f (T 'MenuTitle'), $script:ToolVersion) -ForegroundColor Cyan
            Write-Host '============================================================' -ForegroundColor Cyan
            Show-Status | Out-Null

            foreach ($item in $menuItems) {
                Write-Host (" {0}. {1}" -f $item[0], (T -Key $item[1]))
            }
            Write-Host ''

            $choice = Read-Host (T 'PromptChoice')
            try {
                switch ($choice) {
                    '1' { Invoke-UpdateFlow -SkipIfCurrent | Out-Null }
                    '2' { Invoke-UpdateFlow -AllowMissingBuild | Out-Null }
                    '3' { Invoke-UpdateFlow -Reinstall -AllowMissingBuild | Out-Null }
                    '4' { Restart-TermService | Out-Null }
                    '5' { Register-AutoFixTask }
                    '6' { Unregister-AutoFixTask }
                    '0' { return }
                    default { Write-Log (T 'InvalidOption') 'WARN' }
                }
            } catch {
                Write-Log (T 'RunFailed' $_.Exception.Message) 'ERROR'
            }

            Write-Host ''
            Read-Host (T 'PromptEnter') | Out-Null
        }
    }
}
