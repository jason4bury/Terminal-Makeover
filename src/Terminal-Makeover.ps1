<#
.SYNOPSIS
    Terminal Makeover - Gives Windows Terminal a makeover in one go: PowerShell 7, Starship, icons, a Nerd Font and tidy settings.

.DESCRIPTION
    PowerShell/WPF tool that gives Windows Terminal a makeover in one go: PowerShell 7, the Starship prompt,
    file icons, a Nerd Font and tidy settings, with backups and undo.

    Shows the eleven usual setup steps, each with a tick box and whether it's done on this PC: install
    PowerShell 7, update Windows Terminal and winget, install Starship, make .config, save a Starship look,
    install Terminal-Icons, make Documents\PowerShell, add Starship and the icons to the profile, install a
    Nerd Font, set up Terminal's settings.json, and restart Terminal. Installs use winget. Before any change
    it backs up settings.json, the profile and starship.toml, and Undo / restore puts any backup back.

    Project layout (house style):
        <project>\Source\               the git repo (this script is in Source\src\)
        <project>\Source\assets\        icon (.ico) and logo (.png)
        <project>\Builds\               "Terminal Makeover v<version>\" release folders, their zips and
                                        "Terminal Makeover.lnk", made by Build.cmd (no exe)
    Settings, backups and log: %APPDATA%\Terminal Makeover

.NOTES
    Author:    Jason Rhodes
    Copyright: (c) 2026 Jason Rhodes - MIT licence (see LICENSE)
    Version:   see $script:AppVersion below and CHANGELOG.md
    Runs in Windows PowerShell 5.1 on an STA thread (WPF needs it).
#>

#Requires -Version 5.1
[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'

# The version lives here and in CHANGELOG.md; Build.cmd stops if they disagree.
# Two-digit minor: 1.00, 1.01 ... 1.10. The release folder is "Terminal Makeover v<version>".
$script:AppName     = 'Terminal Makeover'
$script:AppVersion  = '1.05'
$script:Description = 'PowerShell/WPF tool for giving Windows Terminal a makeover in one go: PowerShell 7, the Starship prompt, file icons, a Nerd Font and tidy settings, with backups and undo'
$script:Copyright   = 'Copyright (c) 2026 Jason Rhodes'
$script:RepoUrl     = 'https://github.com/jason4bury/Terminal-Makeover'
$script:IsPrivate   = $false   # private tools keep their data in <project>\Data, inside the vault
$script:AppId       = 'jason4bury.Terminal-Makeover'   # taskbar ID; the shortcut made by New-TerminalMakeoverShortcut.ps1 uses the same one

# ---------------------------------------------------------------------------
#  Where is everything? No exe: this script runs from Source\src\ (while
#  developing) or from a release folder, Builds\Terminal Makeover v<version>\ (or
#  wherever the release zip was unpacked), with assets\ beside it.
# ---------------------------------------------------------------------------
# WPF needs an STA thread. Started any other way, restart in Windows PowerShell with -STA.
if ([Threading.Thread]::CurrentThread.GetApartmentState() -ne 'STA') {
    $ps = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    Start-Process -FilePath $ps -ArgumentList (@('-NoProfile', '-ExecutionPolicy', 'Bypass', '-STA', '-WindowStyle', 'Hidden', '-File', "`"$PSCommandPath`""))
    return
}

# One taskbar button with the tool's own icon (not PowerShell's), and pinning it pins the tool.
try {
    Add-Type -Namespace 'HomeTool' -Name 'Shell' -MemberDefinition '[DllImport("shell32.dll", CharSet = CharSet.Unicode)] public static extern int SetCurrentProcessExplicitAppUserModelID(string appId);'
    [void][HomeTool.Shell]::SetCurrentProcessExplicitAppUserModelID($script:AppId)
} catch { Write-Verbose "No taskbar ID: $($_.Exception.Message)" }

$script:ProgramDir = Split-Path -Parent $PSCommandPath
$script:AssetsDir  = @((Join-Path $script:ProgramDir 'assets'), (Join-Path (Split-Path -Parent $script:ProgramDir) 'assets')) |
    Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
if (-not $script:AssetsDir) { $script:AssetsDir = Join-Path $script:ProgramDir 'assets' }

function Get-DataDir {
    <# Public tools: %APPDATA%\<App Name>. Never inside Source\ (keeps personal data out of git) or a
       release folder (each version has its own, so data kept there would be left behind by the next
       version). TM_DATA_DIR overrides it (for tests). #>
    if ($env:TM_DATA_DIR) { return $env:TM_DATA_DIR }
    if (-not $script:IsPrivate) { return (Join-Path $env:APPDATA $script:AppName) }
    $up = Split-Path -Parent $script:ProgramDir
    if (@('Source', 'Builds') -contains (Split-Path -Leaf $up)) { return (Join-Path (Split-Path -Parent $up) 'Data') }
    return (Join-Path $script:ProgramDir 'Data')
}
$script:DataDir      = Get-DataDir
$script:SettingsPath = Join-Path $script:DataDir 'settings.json'
$script:LogPath      = Join-Path $script:DataDir "$($script:AppName).log"
if (-not (Test-Path -LiteralPath $script:DataDir)) { New-Item -ItemType Directory -Path $script:DataDir -Force | Out-Null }

Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase, System.Xaml, System.IO.Compression, System.IO.Compression.FileSystem

# ---------------------------------------------------------------------------
#  Home Tools folder picker (shared helper, v1.00)
#
#  Windows' own Explorer-style "Select Folder" box (IFileOpenDialog with
#  FOS_PICKFOLDERS) in place of the old "Browse For Folder" tree.
#
#  HomeTools.FolderDialog has the same members as
#  System.Windows.Forms.FolderBrowserDialog, so a tool swaps
#      New-Object System.Windows.Forms.FolderBrowserDialog
#  for
#      New-Object HomeTools.FolderDialog
#  and keeps the rest of its code (Description, SelectedPath, ShowDialog,
#  Dispose, the "-eq 'OK'" checks).
#
#  - Description becomes the box's title; SelectedPath is where it opens
#    (or the nearest folder above it that still exists).
#  - ShowDialog() / ShowDialog($owner): $owner can be a WinForms form, a WPF
#    window, a window handle or nothing (then the active window owns it).
#  - Returns [System.Windows.Forms.DialogResult] OK / Cancel when WinForms is
#    loaded, or the text 'OK' / 'Cancel' when it isn't (compares the same).
#  - No generic collections, so it compiles in Windows PowerShell 5.1 and
#    PowerShell 7 alike.
#
#  Canonical copy: E:\Created\_shared\Folder-Picker\Folder-Picker.ps1.
#  Tools are single-file builds, so each tool carries its own copy of this block.
# ---------------------------------------------------------------------------
if (-not ('HomeTools.FolderDialog' -as [type])) {
    Add-Type -TypeDefinition @'
using System;
using System.IO;
using System.Reflection;
using System.Runtime.InteropServices;
namespace HomeTools {
    [ComImport, Guid("DC1C5A9C-E88A-4dde-A5A1-60F82A20AEF7")] internal class FileOpenDialogCom { }
    [ComImport, Guid("43826D1E-E718-42EE-BC55-A1E261C37BFE"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    internal interface IShellItem {
        void BindToHandler(IntPtr pbc, ref Guid bhid, ref Guid riid, out IntPtr ppv);
        void GetParent(out IShellItem ppsi);
        void GetDisplayName(uint sigdnName, [MarshalAs(UnmanagedType.LPWStr)] out string ppszName);
        void GetAttributes(uint sfgaoMask, out uint psfgaoAttribs);
        void Compare(IShellItem psi, uint hint, out int piOrder);
    }
    [ComImport, Guid("42f85136-db7e-439c-85f1-e4075d135fc8"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    internal interface IFileOpenDialog {
        [PreserveSig] int Show(IntPtr parent);
        void SetFileTypes(uint cFileTypes, IntPtr rgFilterSpec);
        void SetFileTypeIndex(uint iFileType);
        void GetFileTypeIndex(out uint piFileType);
        void Advise(IntPtr pfde, out uint pdwCookie);
        void Unadvise(uint dwCookie);
        void SetOptions(uint fos);
        void GetOptions(out uint pfos);
        void SetDefaultFolder(IShellItem psi);
        void SetFolder(IShellItem psi);
        void GetFolder(out IShellItem ppsi);
        void GetCurrentSelection(out IShellItem ppsi);
        void SetFileName([MarshalAs(UnmanagedType.LPWStr)] string pszName);
        void GetFileName([MarshalAs(UnmanagedType.LPWStr)] out string pszName);
        void SetTitle([MarshalAs(UnmanagedType.LPWStr)] string pszTitle);
        void SetOkButtonLabel([MarshalAs(UnmanagedType.LPWStr)] string pszText);
        void SetFileNameLabel([MarshalAs(UnmanagedType.LPWStr)] string pszLabel);
        void GetResult(out IShellItem ppsi);
    }
    public class FolderDialog : IDisposable {
        [DllImport("shell32.dll", CharSet = CharSet.Unicode, PreserveSig = false)]
        private static extern void SHCreateItemFromParsingName(string pszPath, IntPtr pbc, ref Guid riid, out IShellItem ppv);
        [DllImport("user32.dll")] private static extern IntPtr GetActiveWindow();

        public string Description = "";
        public string SelectedPath = "";
        public string InitialDirectory = "";
        public string OkButtonLabel = "";
        public bool ShowNewFolderButton = true;      // kept for FolderBrowserDialog code; the new box always has New folder
        public bool UseDescriptionForTitle = true;
        public bool AutoUpgradeEnabled = true;      // kept for FolderBrowserDialog code; always the new box
        public object RootFolder;                    // kept for FolderBrowserDialog code; not used
        public object Tag;

        public object ShowDialog() { return ShowDialog(null); }

        public object ShowDialog(object owner) {
            IFileOpenDialog dlg = (IFileOpenDialog)new FileOpenDialogCom();
            try {
                uint options;
                dlg.GetOptions(out options);
                dlg.SetOptions(options | 0x20 | 0x40 | 0x800);   // pick folders, file system only, must exist
                if (!string.IsNullOrEmpty(Description)) { dlg.SetTitle(Description.Replace("\r", " ").Replace("\n", " ")); }
                if (!string.IsNullOrEmpty(OkButtonLabel)) { dlg.SetOkButtonLabel(OkButtonLabel); }
                string start = NearestFolder(string.IsNullOrEmpty(SelectedPath) ? InitialDirectory : SelectedPath);
                if (start != null) {
                    try { Guid g = typeof(IShellItem).GUID; IShellItem item; SHCreateItemFromParsingName(start, IntPtr.Zero, ref g, out item); dlg.SetFolder(item); }
                    catch (Exception) { }
                }
                if (dlg.Show(OwnerHandle(owner)) != 0) { return Result("Cancel"); }
                IShellItem result;
                dlg.GetResult(out result);
                string path;
                result.GetDisplayName(0x80058000, out path);   // SIGDN_FILESYSPATH
                SelectedPath = path;
                return Result("OK");
            } finally { Marshal.ReleaseComObject(dlg); }
        }

        public void Reset() { Description = ""; SelectedPath = ""; InitialDirectory = ""; OkButtonLabel = ""; }
        public void Dispose() { }

        private static string NearestFolder(string path) {
            try {
                string p = string.IsNullOrEmpty(path) ? null : path.Trim().Trim('"');
                while (!string.IsNullOrEmpty(p)) {
                    if (Directory.Exists(p)) { return p; }
                    p = Path.GetDirectoryName(p);
                }
            } catch (Exception) { }
            return null;
        }

        private static IntPtr OwnerHandle(object owner) {
            try {
                if (owner is IntPtr) { return (IntPtr)owner; }
                if (owner != null) {
                    PropertyInfo h = owner.GetType().GetProperty("Handle");
                    if (h != null && h.PropertyType == typeof(IntPtr)) { return (IntPtr)h.GetValue(owner, null); }
                    Type helper = FindType("System.Windows.Interop.WindowInteropHelper");   // WPF window
                    if (helper != null) {
                        object w = Activator.CreateInstance(helper, new object[] { owner });
                        return (IntPtr)helper.GetProperty("Handle").GetValue(w, null);
                    }
                }
            } catch (Exception) { }
            return GetActiveWindow();
        }

        private static object Result(string name) {
            Type t = FindType("System.Windows.Forms.DialogResult");
            if (t != null) { return Enum.Parse(t, name); }
            return name;
        }

        private static Type FindType(string fullName) {
            foreach (Assembly a in AppDomain.CurrentDomain.GetAssemblies()) {
                Type t = a.GetType(fullName, false);
                if (t != null) { return t; }
            }
            return null;
        }
    }
}
'@
}

# ---------------------------------------------------------------------------
#  Small helpers
# ---------------------------------------------------------------------------
function Write-AppLog {
    param([string]$Message)
    try { Add-Content -LiteralPath $script:LogPath -Value ('{0}  {1}' -f (Get-Date).ToString('yyyy-MM-dd HH:mm:ss'), $Message) -Encoding UTF8 }
    catch { Write-Verbose "Couldn't write the log: $($_.Exception.Message)" }
}

function Get-AssetImage {
    <# A frozen image for a WPF Image or window Icon, or $null if the asset is missing. #>
    param([string]$Name)
    $path = Join-Path $script:AssetsDir $Name
    if (-not (Test-Path -LiteralPath $path)) { return $null }
    if ($Name -like '*.ico') { return [Windows.Media.Imaging.BitmapFrame]::Create((New-Object IO.MemoryStream (, [IO.File]::ReadAllBytes($path))), 'None', 'OnLoad') }   # every size of the .ico, so the taskbar and title bar get a sharp, full-size icon
    $img = New-Object Windows.Media.Imaging.BitmapImage
    $img.BeginInit()
    $img.StreamSource = New-Object IO.MemoryStream (, [IO.File]::ReadAllBytes($path))
    $img.CacheOption = 'OnLoad'
    $img.EndInit(); $img.Freeze()
    return $img
}

function Get-AppSetting {
    <# Settings from settings.json in the data folder, with the defaults for anything unset. #>
    $s = [ordered]@{
        Look             = 'System'   # Light, Dark or System (the same as Windows)
        Preset           = ''         # step 5: the Starship preset (gruvbox-rainbow to start with)
        CustomToml       = ''         # step 5: your own starship.toml instead
        Font             = ''         # step 9: the Nerd Font to download
        FontFolder       = ''         # step 9: a folder of your own font files instead
        FontFolderFamily = ''         # ... and the font name in it, for step 10
        CustomSettings   = ''         # step 10: your own settings.json instead
        SetFace          = ''         # step 10 ticks: 1 or 0
        SetOpacity       = ''
        SetDefault       = ''
        SetCopy          = ''
        SetHide          = ''
        LastChange       = ''         # yyyy-MM-dd HH:mm:ss, when the app last changed anything (for step 11)
    }
    if (Test-Path -LiteralPath $script:SettingsPath) {
        try {
            $j = Get-Content -LiteralPath $script:SettingsPath -Raw -Encoding UTF8 | ConvertFrom-Json
            foreach ($p in $j.PSObject.Properties) { if ($s.Contains($p.Name)) { $s[$p.Name] = [string]$p.Value } }
        } catch { Write-AppLog "settings.json couldn't be read: $($_.Exception.Message)" }
    }
    return $s
}

function Save-AppSetting {
    try { ConvertTo-Json -InputObject ([pscustomobject]$script:Settings) -Depth 3 | Set-Content -LiteralPath $script:SettingsPath -Encoding UTF8 }
    catch { Write-AppLog "settings.json couldn't be saved: $($_.Exception.Message)" }
}

# ---------------------------------------------------------------------------
#  Look: Light, Dark or System (follow Windows), used from the next start.
#  The colour is fixed: it's chosen when the app is built, not in Settings.
#  The light and dark shades are worked out from it. (TM_PREVIEW_ACCENT is only for making colour previews.)
# ---------------------------------------------------------------------------
$script:Settings = Get-AppSetting
function Test-DarkLook {
    switch ($script:Settings.Look) {
        'Dark' { return $true }
        'System' {
            try { return ([int](Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize' -Name AppsUseLightTheme -ErrorAction Stop).AppsUseLightTheme -eq 0) }
            catch { return $false }  # no theme setting in the registry: use the light look
        }
        default { return $false }
    }
}
$script:Dark = Test-DarkLook
$script:AccentColour = '#C8601A'   # Gruvbox orange, picked by Jason 2026-12-16
if ($env:TM_PREVIEW_ACCENT -match '^#[0-9A-Fa-f]{6}$') { $script:AccentColour = $env:TM_PREVIEW_ACCENT }
function Get-Mix([string]$A, [string]$B, [double]$Part) {
    <# Colour A mixed with colour B: Part 0 is all B, 1 is all A. #>
    $ca = [Windows.Media.ColorConverter]::ConvertFromString($A); $cb = [Windows.Media.ColorConverter]::ConvertFromString($B)
    $m = { param($x, $y) [byte][Math]::Round($x * $Part + $y * (1 - $Part)) }
    return '#{0:X2}{1:X2}{2:X2}' -f (& $m $ca.R $cb.R), (& $m $ca.G $cb.G), (& $m $ca.B $cb.B)
}
$tint = if ($script:Dark) {
    @{ Accent = (Get-Mix $script:AccentColour '#FFFFFF' 0.55); Select = (Get-Mix $script:AccentColour '#121418' 0.45); Hover = (Get-Mix $script:AccentColour '#121418' 0.22); Band = (Get-Mix $script:AccentColour '#121418' 0.16) }
} else {
    @{ Accent = $script:AccentColour; Select = (Get-Mix $script:AccentColour '#FFFFFF' 0.16); Hover = (Get-Mix $script:AccentColour '#FFFFFF' 0.07); Band = (Get-Mix $script:AccentColour '#FFFFFF' 0.12) }
}
$script:Palette = if ($script:Dark) {
    @{ Page = '#121418'; Card = '#1A1D23'; Line = '#2C313A'; ScrollThumb = '#2C313A'; Ink = '#E6E9EF'; Soft = '#9AA2B1'; AccentInk = '#FFFFFF'
       Field = '#101216'; Good = '#4CC38A'; Warn = '#E8A93E'; Bad = '#F07178'; Gold = '#F2B33D' }
} else {
    @{ Page = '#F4F5F8'; Card = '#FFFFFF'; Line = '#D9DCE4'; ScrollThumb = '#868C99'; Ink = '#1B1F27'; Soft = '#5A6170'; AccentInk = '#FFFFFF'
       Field = '#FFFFFF'; Good = '#1E8A57'; Warn = '#9A5B00'; Bad = '#B3261E'; Gold = '#B7791F' }
}
foreach ($k in $tint.Keys) { $script:Palette[$k] = $tint[$k] }
$script:BrushConv = New-Object Windows.Media.BrushConverter
function Get-Brush([string]$Key) { return $script:BrushConv.ConvertFromString($script:Palette[$Key]) }

function Set-TitleBar([Windows.Window]$Window) {
    <# A dark title bar in the dark look (Windows 10 20H1 and later; older Windows ignores it). #>
    if (-not $script:Dark) { return }
    try {
        if (-not ('TmDwm' -as [type])) { Add-Type -Namespace '' -Name 'TmDwm' -MemberDefinition '[DllImport("dwmapi.dll")] public static extern int DwmSetWindowAttribute(System.IntPtr h, int a, ref int v, int s);' }
        $h = (New-Object Windows.Interop.WindowInteropHelper $Window).EnsureHandle()
        $on = 1; [void][TmDwm]::DwmSetWindowAttribute($h, 20, [ref]$on, 4)
    } catch { Write-Verbose 'no dark title bar' }
}

function Expand-Xaml([string]$Xaml) {
    <# Puts the look's colours into a window's XAML ({Page}, {Ink} ...) and the shared styles in place of STYLES. #>
    $Xaml = $Xaml.Replace('STYLES', $script:Styles)
    foreach ($k in $script:Palette.Keys) { $Xaml = $Xaml.Replace("{$k}", $script:Palette[$k]) }
    return $Xaml
}

function New-XamlWindow {
    param([Parameter(Mandatory)][string]$Xaml, [Windows.Window]$Owner)
    $w = [Windows.Markup.XamlReader]::Load((New-Object System.Xml.XmlNodeReader ([xml](Expand-Xaml $Xaml))))
    if ($Owner) { $w.Owner = $Owner; $w.Icon = $Owner.Icon }
    elseif ($script:AppIcon) { $w.Icon = $script:AppIcon }
    $w.Add_SourceInitialized({ Set-TitleBar $this })
    return $w
}
$script:AppIcon = Get-AssetImage 'Terminal-Makeover.ico'

# The little x inside a type-in box empties it (any TextBox using the ClearBox style).
[Windows.EventManager]::RegisterClassHandler([Windows.Controls.TextBox], [Windows.Controls.Primitives.ButtonBase]::ClickEvent, [Windows.RoutedEventHandler]{
        param($s, $e)
        if ($e.OriginalSource -is [Windows.Controls.Button] -and $e.OriginalSource.Name -eq 'ClearX') { $s.Clear(); [void]$s.Focus(); $e.Handled = $true }
    })

# Shared styles: rounded buttons (normal and accent), slim scroll bars, text boxes (ClearBox has
# its own clear button), tick boxes, round choice buttons, drop-down lists, list rows, menus and the calendar.
$script:Styles = @'
    <Style TargetType="Button">
      <Setter Property="Foreground" Value="{Ink}"/><Setter Property="Background" Value="{Card}"/><Setter Property="BorderBrush" Value="{Line}"/>
      <Setter Property="Padding" Value="14,6"/><Setter Property="Margin" Value="0,0,8,0"/><Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Button">
        <Border x:Name="B" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="1" CornerRadius="6" Padding="{TemplateBinding Padding}" RenderTransformOrigin="0.5,0.5">
          <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="Background" Value="{Hover}"/></Trigger>
          <Trigger Property="IsPressed" Value="True">
            <Setter TargetName="B" Property="Background" Value="{Select}"/><Setter TargetName="B" Property="BorderBrush" Value="{Accent}"/>
            <Setter TargetName="B" Property="RenderTransform"><Setter.Value><ScaleTransform ScaleX="0.96" ScaleY="0.96"/></Setter.Value></Setter>
          </Trigger>
          <Trigger Property="IsEnabled" Value="False"><Setter TargetName="B" Property="Opacity" Value="0.5"/></Trigger>
        </ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="Accent" TargetType="Button" BasedOn="{StaticResource {x:Type Button}}">
      <Setter Property="Background" Value="{Accent}"/><Setter Property="Foreground" Value="{AccentInk}"/><Setter Property="BorderBrush" Value="{Accent}"/><Setter Property="FontWeight" Value="SemiBold"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Button">
        <Border x:Name="B" Background="{TemplateBinding Background}" BorderThickness="0" CornerRadius="6" Padding="{TemplateBinding Padding}" RenderTransformOrigin="0.5,0.5">
          <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="Opacity" Value="0.88"/></Trigger>
          <Trigger Property="IsPressed" Value="True">
            <Setter TargetName="B" Property="Opacity" Value="0.7"/>
            <Setter TargetName="B" Property="RenderTransform"><Setter.Value><ScaleTransform ScaleX="0.96" ScaleY="0.96"/></Setter.Value></Setter>
          </Trigger>
          <Trigger Property="IsEnabled" Value="False"><Setter TargetName="B" Property="Opacity" Value="0.45"/></Trigger>
        </ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="Small" TargetType="Button" BasedOn="{StaticResource {x:Type Button}}">
      <Setter Property="Padding" Value="9,4"/><Setter Property="Margin" Value="0,0,6,0"/><Setter Property="FontSize" Value="13"/>
    </Style>
    <Style x:Key="Icon" TargetType="Button" BasedOn="{StaticResource {x:Type Button}}">
      <Setter Property="Padding" Value="8,5"/><Setter Property="Margin" Value="0,0,4,0"/><Setter Property="FontFamily" Value="Segoe MDL2 Assets"/><Setter Property="FontSize" Value="13"/>
    </Style>
    <Style x:Key="BuThumb" TargetType="Thumb">
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Thumb">
        <Border x:Name="T" CornerRadius="4" Background="{ScrollThumb}"/>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="T" Property="Background" Value="{Soft}"/></Trigger>
          <Trigger Property="IsDragging" Value="True"><Setter TargetName="T" Property="Background" Value="{Accent}"/></Trigger>
        </ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="BuPage" TargetType="RepeatButton">
      <Setter Property="Focusable" Value="False"/><Setter Property="IsTabStop" Value="False"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="RepeatButton"><Border Background="Transparent"/></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="ScrollBar">
      <Setter Property="Background" Value="Transparent"/>
      <Style.Triggers>
        <Trigger Property="Orientation" Value="Vertical">
          <Setter Property="Width" Value="12"/><Setter Property="MinWidth" Value="12"/>
          <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ScrollBar">
            <Grid Background="Transparent">
              <Track x:Name="PART_Track" IsDirectionReversed="True" Width="6" HorizontalAlignment="Center" Margin="0,3">
                <Track.DecreaseRepeatButton><RepeatButton Style="{StaticResource BuPage}" Command="ScrollBar.PageUpCommand"/></Track.DecreaseRepeatButton>
                <Track.Thumb><Thumb Style="{StaticResource BuThumb}"/></Track.Thumb>
                <Track.IncreaseRepeatButton><RepeatButton Style="{StaticResource BuPage}" Command="ScrollBar.PageDownCommand"/></Track.IncreaseRepeatButton>
              </Track>
            </Grid>
            <ControlTemplate.Triggers><Trigger Property="IsMouseOver" Value="True"><Setter TargetName="PART_Track" Property="Width" Value="9"/></Trigger></ControlTemplate.Triggers>
          </ControlTemplate></Setter.Value></Setter>
        </Trigger>
        <Trigger Property="Orientation" Value="Horizontal">
          <Setter Property="Height" Value="12"/><Setter Property="MinHeight" Value="12"/>
          <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ScrollBar">
            <Grid Background="Transparent">
              <Track x:Name="PART_Track" Height="6" VerticalAlignment="Center" Margin="3,0">
                <Track.DecreaseRepeatButton><RepeatButton Style="{StaticResource BuPage}" Command="ScrollBar.PageLeftCommand"/></Track.DecreaseRepeatButton>
                <Track.Thumb><Thumb Style="{StaticResource BuThumb}"/></Track.Thumb>
                <Track.IncreaseRepeatButton><RepeatButton Style="{StaticResource BuPage}" Command="ScrollBar.PageRightCommand"/></Track.IncreaseRepeatButton>
              </Track>
            </Grid>
            <ControlTemplate.Triggers><Trigger Property="IsMouseOver" Value="True"><Setter TargetName="PART_Track" Property="Height" Value="9"/></Trigger></ControlTemplate.Triggers>
          </ControlTemplate></Setter.Value></Setter>
        </Trigger>
      </Style.Triggers>
    </Style>
    <Style TargetType="TextBox">
      <Setter Property="Background" Value="{Field}"/><Setter Property="Foreground" Value="{Ink}"/><Setter Property="BorderBrush" Value="{Line}"/>
      <Setter Property="CaretBrush" Value="{Ink}"/><Setter Property="Padding" Value="8,0"/><Setter Property="VerticalContentAlignment" Value="Center"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="TextBox">
        <Border x:Name="B" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="1" CornerRadius="6">
          <ScrollViewer x:Name="PART_ContentHost" Margin="{TemplateBinding Padding}" VerticalAlignment="{TemplateBinding VerticalContentAlignment}"/></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsKeyboardFocused" Value="True"><Setter TargetName="B" Property="BorderBrush" Value="{Accent}"/></Trigger>
          <Trigger Property="IsEnabled" Value="False"><Setter TargetName="B" Property="Opacity" Value="0.5"/></Trigger>
        </ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="CheckBox">
      <Setter Property="Foreground" Value="{Ink}"/><Setter Property="Margin" Value="0,8,0,0"/><Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="CheckBox">
        <StackPanel Orientation="Horizontal" Background="Transparent">
          <Border x:Name="Box" Width="18" Height="18" CornerRadius="4" Background="{Field}" BorderBrush="{Line}" BorderThickness="1" VerticalAlignment="Center">
            <TextBlock x:Name="Tick" Text="&#xE73E;" FontFamily="Segoe MDL2 Assets" FontSize="11" Foreground="{AccentInk}" HorizontalAlignment="Center" VerticalAlignment="Center" Visibility="Collapsed"/>
          </Border>
          <ContentPresenter Margin="10,0,0,0" VerticalAlignment="Center"/>
        </StackPanel>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Box" Property="BorderBrush" Value="{Accent}"/></Trigger>
          <Trigger Property="IsChecked" Value="True">
            <Setter TargetName="Box" Property="Background" Value="{Accent}"/><Setter TargetName="Box" Property="BorderBrush" Value="{Accent}"/>
            <Setter TargetName="Tick" Property="Visibility" Value="Visible"/>
          </Trigger>
          <Trigger Property="IsEnabled" Value="False"><Setter Property="Opacity" Value="0.5"/></Trigger>
        </ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="ComboToggle" TargetType="ToggleButton">
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ToggleButton">
        <Border x:Name="B" Background="{Field}" BorderBrush="{Line}" BorderThickness="1" CornerRadius="6">
          <TextBlock Text="&#xE70D;" FontFamily="Segoe MDL2 Assets" FontSize="10" Foreground="{Soft}" HorizontalAlignment="Right" VerticalAlignment="Center" Margin="0,0,12,0"/>
        </Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="BorderBrush" Value="{Accent}"/></Trigger>
        </ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="ComboBox">
      <Setter Property="Foreground" Value="{Ink}"/><Setter Property="Height" Value="32"/><Setter Property="Cursor" Value="Hand"/><Setter Property="Margin" Value="0,4,0,0"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ComboBox">
        <Grid>
          <ToggleButton Style="{StaticResource ComboToggle}" Focusable="False" ClickMode="Press"
                        IsChecked="{Binding IsDropDownOpen, Mode=TwoWay, RelativeSource={RelativeSource TemplatedParent}}"/>
          <ContentPresenter Content="{TemplateBinding SelectionBoxItem}" Margin="10,0,32,0" VerticalAlignment="Center" IsHitTestVisible="False"/>
          <Popup IsOpen="{TemplateBinding IsDropDownOpen}" Placement="Bottom" AllowsTransparency="True" Focusable="False" PopupAnimation="Fade">
            <Border Background="{Card}" BorderBrush="{Line}" BorderThickness="1" CornerRadius="6" Padding="4" Margin="0,4,0,0"
                    MinWidth="{Binding ActualWidth, RelativeSource={RelativeSource TemplatedParent}}">
              <ScrollViewer MaxHeight="360" VerticalScrollBarVisibility="Auto"><ItemsPresenter/></ScrollViewer>
            </Border>
          </Popup>
        </Grid>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="ComboBoxItem">
      <Setter Property="Foreground" Value="{Ink}"/><Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ComboBoxItem">
        <Border x:Name="B" Background="Transparent" Padding="10,7" CornerRadius="4"><ContentPresenter/></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsHighlighted" Value="True"><Setter TargetName="B" Property="Background" Value="{Hover}"/></Trigger>
          <Trigger Property="IsSelected" Value="True"><Setter TargetName="B" Property="Background" Value="{Select}"/></Trigger>
        </ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="ListBoxItem">
      <Setter Property="Padding" Value="0"/><Setter Property="HorizontalContentAlignment" Value="Stretch"/><Setter Property="Foreground" Value="{Ink}"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ListBoxItem">
        <Border x:Name="B" Background="Transparent" Padding="10,7" CornerRadius="6" Margin="0,0,0,2"><ContentPresenter/></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="Background" Value="{Hover}"/></Trigger>
          <Trigger Property="IsSelected" Value="True"><Setter TargetName="B" Property="Background" Value="{Select}"/></Trigger>
        </ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="ContextMenu">
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ContextMenu">
        <Border Background="{Card}" BorderBrush="{Line}" BorderThickness="1" CornerRadius="6" Padding="4"><StackPanel IsItemsHost="True"/></Border>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="MenuItem">
      <Setter Property="Foreground" Value="{Ink}"/><Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="MenuItem">
        <Border x:Name="B" Background="Transparent" Padding="12,7" CornerRadius="4"><ContentPresenter ContentSource="Header"/></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsHighlighted" Value="True"><Setter TargetName="B" Property="Background" Value="{Hover}"/></Trigger>
          <Trigger Property="IsEnabled" Value="False"><Setter Property="Opacity" Value="0.5"/></Trigger>
        </ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="Head" TargetType="TextBlock">
      <Setter Property="FontSize" Value="15"/><Setter Property="FontWeight" Value="SemiBold"/>
    </Style>
    <Style x:Key="Label" TargetType="TextBlock">
      <Setter Property="Foreground" Value="{Soft}"/><Setter Property="Margin" Value="0,10,0,4"/>
    </Style>
    <Style x:Key="Card" TargetType="Border">
      <Setter Property="Background" Value="{Card}"/><Setter Property="BorderBrush" Value="{Line}"/><Setter Property="BorderThickness" Value="1"/><Setter Property="CornerRadius" Value="8"/>
    </Style>
    <!-- The date calendar, in the app's own look (Windows' one stays light in the dark look) -->
    <Style x:Key="CalNav" TargetType="Button">
      <Setter Property="Foreground" Value="{Ink}"/><Setter Property="Cursor" Value="Hand"/><Setter Property="Focusable" Value="False"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Button">
        <Border x:Name="B" Background="Transparent" CornerRadius="4" Padding="8,5"><ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="Background" Value="{Hover}"/></Trigger>
          <Trigger Property="IsEnabled" Value="False"><Setter TargetName="B" Property="Opacity" Value="0.4"/></Trigger>
        </ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="CalDay" TargetType="CalendarDayButton">
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="CalendarDayButton">
        <Border x:Name="B" Background="Transparent" BorderBrush="Transparent" BorderThickness="1" CornerRadius="4" Margin="1" MinWidth="32" MinHeight="30">
          <TextBlock x:Name="T" Text="{TemplateBinding Content}" Foreground="{Ink}" HorizontalAlignment="Center" VerticalAlignment="Center"/>
        </Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsInactive" Value="True"><Setter TargetName="T" Property="Foreground" Value="{Soft}"/><Setter TargetName="T" Property="Opacity" Value="0.55"/></Trigger>
          <Trigger Property="IsToday" Value="True"><Setter TargetName="B" Property="BorderBrush" Value="{Accent}"/></Trigger>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="Background" Value="{Hover}"/></Trigger>
          <Trigger Property="IsSelected" Value="True"><Setter TargetName="B" Property="Background" Value="{Accent}"/><Setter TargetName="T" Property="Foreground" Value="{AccentInk}"/><Setter TargetName="T" Property="Opacity" Value="1"/></Trigger>
          <Trigger Property="IsBlackedOut" Value="True"><Setter TargetName="T" Property="Opacity" Value="0.3"/></Trigger>
        </ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="CalMonth" TargetType="CalendarButton">
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="CalendarButton">
        <Border x:Name="B" Background="Transparent" CornerRadius="4" Margin="2" MinWidth="54" MinHeight="44">
          <TextBlock x:Name="T" Text="{TemplateBinding Content}" Foreground="{Ink}" HorizontalAlignment="Center" VerticalAlignment="Center"/>
        </Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsInactive" Value="True"><Setter TargetName="T" Property="Foreground" Value="{Soft}"/></Trigger>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="Background" Value="{Hover}"/></Trigger>
          <Trigger Property="HasSelectedDays" Value="True"><Setter TargetName="B" Property="Background" Value="{Select}"/></Trigger>
        </ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="CalItem" TargetType="CalendarItem">
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="CalendarItem">
        <ControlTemplate.Resources>
          <DataTemplate x:Key="{x:Static CalendarItem.DayTitleTemplateResourceKey}">
            <TextBlock Text="{Binding}" Foreground="{Soft}" FontSize="12" HorizontalAlignment="Center" Margin="0,4,0,4"/>
          </DataTemplate>
        </ControlTemplate.Resources>
        <Grid x:Name="PART_Root">
          <StackPanel>
            <DockPanel Margin="0,0,0,4">
              <Button x:Name="PART_PreviousButton" DockPanel.Dock="Left" Style="{StaticResource CalNav}" Content="&#xE76B;" FontFamily="Segoe MDL2 Assets" FontSize="11"/>
              <Button x:Name="PART_NextButton" DockPanel.Dock="Right" Style="{StaticResource CalNav}" Content="&#xE76C;" FontFamily="Segoe MDL2 Assets" FontSize="11"/>
              <Button x:Name="PART_HeaderButton" Style="{StaticResource CalNav}" FontWeight="SemiBold"/>
            </DockPanel>
            <Grid>
            <Grid x:Name="PART_MonthView" Visibility="Visible">
              <Grid.RowDefinitions><RowDefinition/><RowDefinition/><RowDefinition/><RowDefinition/><RowDefinition/><RowDefinition/><RowDefinition/></Grid.RowDefinitions>
              <Grid.ColumnDefinitions><ColumnDefinition/><ColumnDefinition/><ColumnDefinition/><ColumnDefinition/><ColumnDefinition/><ColumnDefinition/><ColumnDefinition/></Grid.ColumnDefinitions>
            </Grid>
            <Grid x:Name="PART_YearView" Visibility="Hidden">
              <Grid.RowDefinitions><RowDefinition/><RowDefinition/><RowDefinition/></Grid.RowDefinitions>
              <Grid.ColumnDefinitions><ColumnDefinition/><ColumnDefinition/><ColumnDefinition/><ColumnDefinition/></Grid.ColumnDefinitions>
            </Grid>
            </Grid>
          </StackPanel>
          <Rectangle x:Name="PART_DisabledVisual" Visibility="Collapsed"/>
        </Grid>
        <ControlTemplate.Triggers>
          <DataTrigger Binding="{Binding DisplayMode, RelativeSource={RelativeSource FindAncestor, AncestorType={x:Type Calendar}}}" Value="Year">
            <Setter TargetName="PART_MonthView" Property="Visibility" Value="Collapsed"/><Setter TargetName="PART_YearView" Property="Visibility" Value="Visible"/>
          </DataTrigger>
          <DataTrigger Binding="{Binding DisplayMode, RelativeSource={RelativeSource FindAncestor, AncestorType={x:Type Calendar}}}" Value="Decade">
            <Setter TargetName="PART_MonthView" Property="Visibility" Value="Collapsed"/><Setter TargetName="PART_YearView" Property="Visibility" Value="Visible"/>
          </DataTrigger>
        </ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="Calendar">
      <Setter Property="CalendarItemStyle" Value="{StaticResource CalItem}"/>
      <Setter Property="CalendarDayButtonStyle" Value="{StaticResource CalDay}"/>
      <Setter Property="CalendarButtonStyle" Value="{StaticResource CalMonth}"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Calendar">
        <StackPanel x:Name="PART_Root" Margin="4"><CalendarItem x:Name="PART_CalendarItem" Style="{TemplateBinding CalendarItemStyle}"/></StackPanel>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="ClearBox" TargetType="TextBox" BasedOn="{StaticResource {x:Type TextBox}}">
      <Setter Property="Height" Value="32"/><Setter Property="Padding" Value="8,0,30,0"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="TextBox">
        <Border x:Name="B" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="1" CornerRadius="6">
          <Grid>
            <ScrollViewer x:Name="PART_ContentHost" Margin="{TemplateBinding Padding}" VerticalAlignment="{TemplateBinding VerticalContentAlignment}"/>
            <Button x:Name="ClearX" Content="&#xE711;" FontFamily="Segoe MDL2 Assets" FontSize="10" Foreground="{Soft}" HorizontalAlignment="Right" VerticalAlignment="Top"
                    Margin="0,4,4,0" Width="22" Height="22" Padding="0" Cursor="Hand" ToolTip="Clear" Focusable="False">
              <Button.Template><ControlTemplate TargetType="Button">
                <Border x:Name="C" Background="Transparent" CornerRadius="4"><ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/></Border>
                <ControlTemplate.Triggers><Trigger Property="IsMouseOver" Value="True"><Setter TargetName="C" Property="Background" Value="{Hover}"/></Trigger></ControlTemplate.Triggers>
              </ControlTemplate></Button.Template>
            </Button>
          </Grid>
        </Border>
        <ControlTemplate.Triggers>
          <Trigger Property="Text" Value=""><Setter TargetName="ClearX" Property="Visibility" Value="Collapsed"/></Trigger>
          <Trigger Property="IsReadOnly" Value="True"><Setter TargetName="ClearX" Property="Visibility" Value="Collapsed"/></Trigger>
          <Trigger Property="IsKeyboardFocused" Value="True"><Setter TargetName="B" Property="BorderBrush" Value="{Accent}"/></Trigger>
          <Trigger Property="IsEnabled" Value="False"><Setter TargetName="B" Property="Opacity" Value="0.5"/><Setter TargetName="ClearX" Property="Visibility" Value="Collapsed"/></Trigger>
        </ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="RadioButton">
      <Setter Property="Foreground" Value="{Ink}"/><Setter Property="Margin" Value="0,8,0,0"/><Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="RadioButton">
        <StackPanel Orientation="Horizontal" Background="Transparent">
          <Border x:Name="Ring" Width="18" Height="18" CornerRadius="9" Background="{Field}" BorderBrush="{Line}" BorderThickness="1" VerticalAlignment="Center">
            <Ellipse x:Name="Dot" Width="8" Height="8" Fill="{AccentInk}" Visibility="Collapsed"/>
          </Border>
          <ContentPresenter Margin="10,0,0,0" VerticalAlignment="Center"/>
        </StackPanel>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Ring" Property="BorderBrush" Value="{Accent}"/></Trigger>
          <Trigger Property="IsChecked" Value="True">
            <Setter TargetName="Ring" Property="Background" Value="{Accent}"/><Setter TargetName="Ring" Property="BorderBrush" Value="{Accent}"/>
            <Setter TargetName="Dot" Property="Visibility" Value="Visible"/>
          </Trigger>
        </ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="Section" TargetType="TextBlock">
      <Setter Property="FontSize" Value="13"/><Setter Property="FontWeight" Value="SemiBold"/><Setter Property="Foreground" Value="{Accent}"/><Setter Property="Margin" Value="0,18,0,6"/>
    </Style>
    <Style x:Key="MiniList" TargetType="ListBox">
      <Setter Property="BorderThickness" Value="1"/><Setter Property="BorderBrush" Value="{Line}"/><Setter Property="Background" Value="{Field}"/><Setter Property="Padding" Value="3"/>
      <Setter Property="ScrollViewer.HorizontalScrollBarVisibility" Value="Disabled"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ListBox">
        <Border Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="{TemplateBinding BorderThickness}" CornerRadius="6" Padding="{TemplateBinding Padding}">
          <ScrollViewer Focusable="False" VerticalScrollBarVisibility="Auto"><ItemsPresenter/></ScrollViewer>
        </Border>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
'@

#region MESSAGES
# ---------------------------------------------------------------------------
#  Messages and questions in the app's own look (not Windows' grey MessageBox)
# ---------------------------------------------------------------------------
$script:MessageXaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        SizeToContent="Height" Width="500" ResizeMode="NoResize" ShowInTaskbar="False" WindowStartupLocation="CenterOwner"
        FontFamily="Segoe UI" FontSize="14" Background="{Card}" Foreground="{Ink}">
  <Window.Resources>
STYLES
  </Window.Resources>
  <StackPanel Margin="22,18,22,16">
    <TextBlock x:Name="MsgText" TextWrapping="Wrap" LineHeight="21"/>
    <StackPanel Orientation="Horizontal" HorizontalAlignment="Right" Margin="0,18,0,0">
      <Button x:Name="MsgYes" Style="{StaticResource Accent}" MinWidth="84" IsDefault="True"/>
      <Button x:Name="MsgNo" MinWidth="84" Margin="0" IsCancel="True"/>
    </StackPanel>
  </StackPanel>
</Window>
'@

function Show-AppMessage {
    <# A message, or a question (with -NoText: $true for the first button). #>
    param([Parameter(Mandatory)][string]$Text, [string]$Title = $script:AppName, [string]$YesText = 'OK', [string]$NoText,
          [Windows.Window]$Owner = $script:Window)
    $w = New-XamlWindow $script:MessageXaml $Owner
    if (-not $Owner) { $w.WindowStartupLocation = 'CenterScreen' }
    $w.Title = $Title
    $w.FindName('MsgText').Text = $Text
    $yes = $w.FindName('MsgYes'); $no = $w.FindName('MsgNo')
    $yes.Content = $YesText
    if ($NoText) { $no.Content = $NoText } else { $no.Visibility = 'Collapsed'; $yes.Margin = '0'; $yes.IsCancel = $true }
    $script:MsgAnswer = $false
    $yes.Add_Click({ $script:MsgAnswer = $true; [Windows.Window]::GetWindow($this).Close() })
    $no.Add_Click({ [Windows.Window]::GetWindow($this).Close() })
    [void]$w.ShowDialog()
    return $script:MsgAnswer
}
#endregion MESSAGES

#region ABOUT-BOX
# ---------------------------------------------------------------------------
#  About box (house style): logo, name, version, the one-line description,
#  the copyright and MIT licence, the repo link and where settings live.
# ---------------------------------------------------------------------------
$script:AboutXaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        SizeToContent="WidthAndHeight" ResizeMode="NoResize" ShowInTaskbar="False" WindowStartupLocation="CenterOwner"
        FontFamily="Segoe UI" FontSize="13" Background="{Card}" Foreground="{Ink}">
  <Window.Resources>
STYLES
  </Window.Resources>
  <StackPanel Margin="22" MaxWidth="440">
    <StackPanel Orientation="Horizontal">
      <Image x:Name="AboutLogo" Width="64" Height="64" Margin="0,0,16,0" RenderOptions.BitmapScalingMode="HighQuality"/>
      <StackPanel VerticalAlignment="Center">
        <TextBlock x:Name="AboutName" FontSize="20" FontWeight="SemiBold" TextWrapping="Wrap"/>
        <TextBlock x:Name="AboutVersion" Foreground="{Soft}"/>
      </StackPanel>
    </StackPanel>
    <TextBlock x:Name="AboutDescription" TextWrapping="Wrap" Margin="0,14,0,0"/>
    <TextBlock x:Name="AboutData" TextWrapping="Wrap" Margin="0,10,0,0" Foreground="{Soft}"/>
    <TextBlock Margin="0,10,0,0"><Hyperlink x:Name="AboutRepo" Foreground="{Accent}"><Run x:Name="AboutRepoText"/></Hyperlink></TextBlock>
    <TextBlock x:Name="AboutCopyright" Margin="0,4,0,0" Foreground="{Soft}"/>
    <TextBlock Margin="0,10,0,0" TextWrapping="Wrap" Foreground="{Soft}">Not made by or linked to Microsoft, Starship or Nerd Fonts. Their programs and fonts are free, under their own licences.</TextBlock>
    <Button x:Name="AboutClose" Content="Close" HorizontalAlignment="Right" MinWidth="80" Margin="0,16,0,0" IsDefault="True" IsCancel="True"/>
  </StackPanel>
</Window>
'@

function Show-About {
    param([Windows.Window]$Owner)
    $w = New-XamlWindow $script:AboutXaml $Owner
    $w.Title = "About $script:AppName"
    $w.FindName('AboutLogo').Source       = Get-AssetImage 'Terminal-Makeover.png'
    $w.FindName('AboutName').Text         = $script:AppName
    $w.FindName('AboutVersion').Text      = "Version $script:AppVersion"
    $w.FindName('AboutDescription').Text  = $script:Description
    $w.FindName('AboutData').Text         = "Settings, backups and log: $script:DataDir"
    $w.FindName('AboutRepoText').Text     = $script:RepoUrl
    $w.FindName('AboutRepo').NavigateUri  = [Uri]$script:RepoUrl
    $w.FindName('AboutRepo').Add_RequestNavigate({ param($s, $e) Start-Process $e.Uri.AbsoluteUri; $e.Handled = $true })
    $w.FindName('AboutCopyright').Text    = "$script:Copyright  ·  MIT licence"
    $w.FindName('AboutClose').Add_Click({ [Windows.Window]::GetWindow($this).Close() })
    [void]$w.ShowDialog()
}
#endregion ABOUT-BOX

#  Help
# ---------------------------------------------------------------------------
$script:HelpText = @'
=== Getting started
## What it does
Terminal Makeover does the usual Windows Terminal setup in one go: PowerShell 7, the Starship prompt, little file icons, a Nerd Font and tidy Terminal settings. Each of the eleven steps shows whether it's already done.
- Tick the ones you want and press Apply ticked, or press Apply all to do everything that isn't done yet.
- Check again (or F5) looks again.
- Tick all and Untick all, at the bottom, tick or untick every step at once.
## Installs
Steps 1 to 3 use winget, the installer that comes with Windows. PowerShell and Starship may show a Windows permission prompt while they install. The box at the bottom shows what's happening. Show what happened, at the bottom, opens that box again later, and Hide puts it away. Programs the app installs stay installed: to remove one, use Settings > Apps in Windows.

=== The eleven steps
## The eleven steps
1. Install PowerShell 7, the newest PowerShell from Microsoft (Windows only comes with the older 5.1).
2. Update Windows Terminal and winget, or install Terminal if it's missing.
3. Install Starship, a free prompt that shows your folder, git branch and more in colour.
4. Make the .config folder in your user folder, where Starship looks for its settings.
5. Give Starship its look: starship.toml, from one of Starship's own presets (Gruvbox Rainbow to start with) or a file of your own.
6. Install Terminal-Icons from the PowerShell Gallery, just for you, so no admin is needed.
7. Make the PowerShell folder in Documents, where PowerShell 7 keeps your profile.
8. Add the two lines that start Starship and load Terminal-Icons to your profile. Anything else in it stays.
9. Install a Nerd Font (CaskaydiaCove to start with), free from the Nerd Fonts project, just for you. Or install fonts from a folder of your own.
10. Set up Windows Terminal: only the settings ticked in that step are changed, or a settings.json of your own is used.
11. Restart Windows Terminal so it picks everything up. It asks first, because anything running in Terminal stops.
## Your own files
Steps 5, 9 and 10 can use your own files instead: a starship.toml, a folder of font files, or a whole settings.json. Press Choose, and the x in the box goes back to the app's own choice.

=== Backups and undo
## Backups and undo
Before it changes anything, the app copies your Terminal settings.json, your PowerShell profile and your starship.toml into a dated backup folder.
- Undo / restore lists the backups: pick one and press Put this back.
- Open backups folder shows the backup folders in File Explorer.
- The files as they are now get backed up first, so you can change your mind again.
- A file that didn't exist before is sent to the Recycle Bin.
Note: settings.json is saved without any // notes that were in it. The backup still has them.

=== More
## Look
Light, Dark or the same as Windows, at the bottom right. The new look is used the next time the app starts.
## Where your settings are kept
On this PC in %APPDATA%\Terminal Makeover: settings.json (the look and your choices), the Backups folder and a log. About shows the full path. Nothing is sent anywhere. The app only downloads: winget installs, the Terminal-Icons module, the Nerd Font zip from GitHub, and a Starship preset if Starship can't make one itself.
If the Starship website doesn't answer within 15 seconds, the app stops waiting and says so. The Nerd Font download carries on however slow it is, and only stops (and says so) if nothing comes for 60 seconds.
'@

function Show-Help {
    <# Help, one page per topic (buttons along the top). -Topic opens a page, such as More. #>
    param([string]$Topic = 'Getting started', $Owner = $script:Window)
    $x = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Width="1100" Height="880" ShowInTaskbar="False" WindowStartupLocation="CenterOwner"
        FontFamily="Segoe UI" FontSize="14.5" Background="{Card}" Foreground="{Ink}">
  <Window.Resources>
STYLES
  </Window.Resources>
  <DockPanel Margin="24,18,24,16">
    <WrapPanel x:Name="HelpTabs" DockPanel.Dock="Top" Margin="0,0,0,14"/>
    <Button x:Name="HelpClose" DockPanel.Dock="Bottom" Content="Close" HorizontalAlignment="Right" MinWidth="80" Margin="0,14,0,0" IsCancel="True" IsDefault="True"/>
    <Border BorderBrush="{Line}" BorderThickness="0,1,0,0" Padding="0,10,0,0">
      <ScrollViewer x:Name="HelpScroll" VerticalScrollBarVisibility="Auto"><StackPanel x:Name="HelpHost" Margin="0,0,14,0" MaxWidth="880" HorizontalAlignment="Left"/></ScrollViewer>
    </Border>
  </DockPanel>
</Window>
'@
    $w = New-XamlWindow $x $Owner
    $w.Title = "$script:AppName Help"
    $pages = [ordered]@{}
    $name = ''
    foreach ($line in ($script:HelpText -split "`r?`n")) {
        if ($line -match '^=== (.+)$') { $name = $Matches[1]; $pages[$name] = New-Object System.Collections.Generic.List[string]; continue }
        if ($name) { $pages[$name].Add($line) }
    }
    $state = @{ Window = $w; Pages = $pages; Host = $w.FindName('HelpHost'); Scroll = $w.FindName('HelpScroll'); Tabs = $w.FindName('HelpTabs'); Buttons = @{} }
    $state.Show = {
        param($st, [string]$Page)
        $hostPanel = $st.Host
        $hostPanel.Children.Clear()
        foreach ($k in $st.Buttons.Keys) {
            $b = $st.Buttons[$k]
            if ($k -eq $Page) { $b.Style = $st.Window.FindResource('Accent') } else { $b.ClearValue([Windows.FrameworkElement]::StyleProperty) }
        }
        $title = New-Object Windows.Controls.TextBlock
        $title.Text = $Page; $title.FontSize = 22; $title.FontWeight = 'SemiBold'; $title.Margin = '0,0,0,4'
        [void]$hostPanel.Children.Add($title)
        foreach ($line in $st.Pages[$Page]) {
            if (-not $line.Trim()) { continue }
            $tb = New-Object Windows.Controls.TextBlock
            $tb.TextWrapping = 'Wrap'; $tb.LineHeight = 22
            if ($line -match '^## (.+)$') {
                $tb.Text = $Matches[1]; $tb.FontWeight = 'SemiBold'; $tb.FontSize = 16; $tb.Foreground = Get-Brush 'Accent'; $tb.Margin = '0,16,0,6'
                [void]$hostPanel.Children.Add($tb); continue
            }
            $mark = ''
            if ($line -match '^(\d+)\. (.+)$') { $mark = "$($Matches[1])."; $line = $Matches[2] }
            elseif ($line -match '^- (.+)$') { $mark = [string][char]0x2022; $line = $Matches[1] }
            if ($mark) {
                $row = New-Object Windows.Controls.DockPanel
                $row.Margin = '6,2,0,4'
                $m = New-Object Windows.Controls.TextBlock
                $m.Text = $mark; $m.Width = 26; $m.Foreground = Get-Brush 'Accent'; $m.FontWeight = 'SemiBold'; $m.LineHeight = 22
                [Windows.Controls.DockPanel]::SetDock($m, 'Left')
                $tb.Text = $line
                [void]$row.Children.Add($m); [void]$row.Children.Add($tb)
                [void]$hostPanel.Children.Add($row); continue
            }
            $tb.Text = $line; $tb.Margin = '0,0,0,6'
            [void]$hostPanel.Children.Add($tb)
        }
        $st.Scroll.ScrollToTop()
    }
    foreach ($p in $pages.Keys) {
        $b = New-Object Windows.Controls.Button
        $b.Content = $p; $b.Margin = '0,0,8,8'; $b.MinWidth = 90; $b.Tag = @{ St = $state; Page = $p }
        $b.Add_Click({ & $this.Tag.St.Show $this.Tag.St $this.Tag.Page })
        $state.Buttons[$p] = $b
        [void]$state.Tabs.Children.Add($b)
    }
    if (-not $pages.Contains($Topic)) { $Topic = @($pages.Keys)[0] }
    & $state.Show $state $Topic
    $w.FindName('HelpClose').Add_Click({ [Windows.Window]::GetWindow($this).Close() })
    [void]$w.ShowDialog()
}

#region ENGINE
# ---------------------------------------------------------------------------
#  The steps themselves. These functions are also copied into the second
#  PowerShell that does the slow work (winget, downloads), so they only use
#  their parameters and TM_ settings, never the window. TM_ settings are for
#  tests: they point the app at made-up folders and stand-in tools.
# ---------------------------------------------------------------------------
$script:Inv = [Globalization.CultureInfo]::InvariantCulture
$script:UK  = [Globalization.CultureInfo]::GetCultureInfo('en-GB')

$script:Steps = @(
    @{ Id = 'pwsh';       Title = 'Install PowerShell 7';                       What = 'The newest PowerShell, from Microsoft. Windows only comes with the older Windows PowerShell 5.1. Installed with winget.' }
    @{ Id = 'terminal';   Title = 'Update Windows Terminal and winget';         What = "Gets the newest Windows Terminal and winget (Microsoft's App Installer), or installs Terminal if it's missing." }
    @{ Id = 'starship';   Title = 'Install Starship';                           What = 'A free prompt that shows your folder, git branch and more in colour at the start of each line. Installed with winget.' }
    @{ Id = 'config';     Title = 'Make the .config folder';                    What = 'Starship looks for its settings in a .config folder in your user folder.' }
    @{ Id = 'look';       Title = 'Give Starship its look';                     What = "Saves starship.toml in the .config folder, from one of Starship's own presets or a file of yours." }
    @{ Id = 'icons';      Title = 'Install Terminal-Icons';                     What = 'Adds little file and folder icons to folder listings in PowerShell 7. From the PowerShell Gallery, just for you (no admin needed).' }
    @{ Id = 'profiledir'; Title = 'Make the PowerShell folder in Documents';    What = 'PowerShell 7 keeps your profile (the script it runs each time it opens) in Documents\PowerShell.' }
    @{ Id = 'profile';    Title = 'Add Starship and the icons to your profile'; What = 'Adds the two lines that start Starship and load Terminal-Icons each time PowerShell 7 opens. Anything else in your profile stays.' }
    @{ Id = 'font';       Title = 'Install a Nerd Font';                        What = 'Starship and Terminal-Icons draw their symbols with a Nerd Font. Downloaded free from the Nerd Fonts project and installed just for you.' }
    @{ Id = 'settings';   Title = 'Set up Windows Terminal';                    What = "Changes only the settings ticked below in Terminal's settings.json, or uses a settings.json of yours." }
    @{ Id = 'restart';    Title = 'Restart Windows Terminal';                   What = 'Closes Terminal and opens it again, so it picks up everything. It asks first.' }
)

# Starship's own presets (starship preset --list), with plainer names.
$script:Presets = [ordered]@{
    'gruvbox-rainbow' = 'Gruvbox Rainbow'; 'tokyo-night' = 'Tokyo Night'; 'pastel-powerline' = 'Pastel Powerline'
    'catppuccin-powerline' = 'Catppuccin Powerline'; 'jetpack' = 'Jetpack'; 'nerd-font-symbols' = 'Nerd Font Symbols'
    'bracketed-segments' = 'Bracketed Segments'; 'pure-preset' = 'Pure'; 'plain-text-symbols' = 'Plain Text Symbols'
    'no-runtime-versions' = 'No Runtime Versions'; 'no-empty-icons' = 'No Empty Icons'; 'no-nerd-font' = 'No Nerd Font'
}

# Nerd Fonts: the zip on the Nerd Fonts GitHub releases, and the start of the file names to install from it
# (only the plain "NerdFont-" ones, not the Mono and Propo copies).
$script:NerdFonts = @(
    @{ Name = 'CaskaydiaCove Nerd Font';  Zip = 'CascadiaCode.zip';  Prefix = 'CaskaydiaCoveNerdFont-' }
    @{ Name = 'JetBrainsMono Nerd Font';  Zip = 'JetBrainsMono.zip'; Prefix = 'JetBrainsMonoNerdFont-' }
    @{ Name = 'MesloLGS Nerd Font';       Zip = 'Meslo.zip';         Prefix = 'MesloLGSNerdFont-' }
    @{ Name = 'FiraCode Nerd Font';       Zip = 'FiraCode.zip';      Prefix = 'FiraCodeNerdFont-' }
    @{ Name = 'Hack Nerd Font';           Zip = 'Hack.zip';          Prefix = 'HackNerdFont-' }
)

$script:EngineFunctions = @(
    'Get-TmPlace', 'Find-TmTool', 'Update-TmPath', 'Invoke-TmTool', 'Get-TmWingetInfo', 'Invoke-TmWinget',
    'ConvertFrom-TmJsonc', 'ConvertTo-TmJson', 'Read-TmTerminalSettings', 'Write-TmTextFile', 'Get-TmProp', 'Set-TmProp',
    'Get-TmFontFile', 'Test-TmFontInstalled', 'Install-TmFontFile', 'Get-TmSettingsGap', 'Get-TmStatus', 'Invoke-TmStep',
    'Get-TmFileHash', 'Get-TmModuleFolder', 'Test-TmTimedOut', 'Get-TmWebText', 'Save-TmDownload'
)

function Get-TmPlace {
    <# Where everything lives for this user (TM_HOME, TM_DOCS, TM_WT_SETTINGS, TM_FONT_DIR and TM_FONT_REG are for tests). #>
    $homeDir = if ($env:TM_HOME) { $env:TM_HOME } else { $env:USERPROFILE }
    $docs = if ($env:TM_DOCS) { $env:TM_DOCS } else { [Environment]::GetFolderPath('MyDocuments') }
    $wt = $env:TM_WT_SETTINGS
    if (-not $wt) {
        $la = $env:LOCALAPPDATA
        $stable = Join-Path $la 'Packages\Microsoft.WindowsTerminal_8wekyb3d8bbwe\LocalState\settings.json'
        $all = @($stable, (Join-Path $la 'Packages\Microsoft.WindowsTerminalPreview_8wekyb3d8bbwe\LocalState\settings.json'), (Join-Path $la 'Microsoft\Windows Terminal\settings.json'))
        $wt = $all | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
        if (-not $wt) { $wt = $stable }
    }
    $configDir = Join-Path $homeDir '.config'
    $profileDir = Join-Path $docs 'PowerShell'
    return [pscustomobject]@{
        Home       = $homeDir
        ConfigDir  = $configDir
        Toml       = Join-Path $configDir 'starship.toml'
        Docs       = $docs
        ProfileDir = $profileDir
        Profile    = Join-Path $profileDir 'Microsoft.PowerShell_profile.ps1'
        WtSettings = $wt
        FontDir    = if ($env:TM_FONT_DIR) { $env:TM_FONT_DIR } else { Join-Path $env:LOCALAPPDATA 'Microsoft\Windows\Fonts' }
        FontReg    = if ($env:TM_FONT_REG) { $env:TM_FONT_REG } else { 'HKCU:\Software\Microsoft\Windows NT\CurrentVersion\Fonts' }
        Fake       = [bool]$env:TM_FAKE_TOOLS
    }
}

function Find-TmTool([string]$Name) {
    <# The full path of pwsh, starship, wt or winget, or $null. With TM_FAKE_TOOLS only stand-ins (<name>.cmd) there count. #>
    if ($env:TM_FAKE_TOOLS) {
        $f = Join-Path $env:TM_FAKE_TOOLS "$Name.cmd"
        if (Test-Path -LiteralPath $f) { return $f } else { return $null }
    }
    $c = Get-Command "$Name.exe" -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($c) { return $c.Source }
    $known = switch ($Name) {
        'pwsh' { @((Join-Path $env:ProgramFiles 'PowerShell\7\pwsh.exe'), (Join-Path $env:ProgramFiles 'PowerShell\7-preview\pwsh.exe')) }
        'starship' { @((Join-Path $env:ProgramFiles 'starship\bin\starship.exe'), (Join-Path $env:LOCALAPPDATA 'Programs\starship\bin\starship.exe')) }
        default { @(Join-Path $env:LOCALAPPDATA "Microsoft\WindowsApps\$Name.exe") }
    }
    foreach ($k in $known) { if (Test-Path -LiteralPath $k) { return $k } }
    return $null
}

function Update-TmPath {
    <# After an install: this PowerShell's PATH gets what Windows now has, so new programs are found. #>
    $parts = New-Object Collections.Generic.List[string]
    foreach ($p in @([Environment]::GetEnvironmentVariable('Path', 'Machine'), [Environment]::GetEnvironmentVariable('Path', 'User'), $env:Path)) {
        foreach ($one in "$p" -split ';') { if ($one -and -not $parts.Contains($one)) { $parts.Add($one) } }
    }
    $env:Path = $parts -join ';'
}

function Invoke-TmTool {
    <# Runs a program with no window and returns its exit code and output. Each useful line also goes to $Sync.Log. #>
    param([string]$Path, [string[]]$Arguments, $Sync)
    $quoted = foreach ($a in $Arguments) { if ($a -match '[\s"]') { '"' + ($a -replace '"', '\"') + '"' } else { $a } }
    $info = New-Object Diagnostics.ProcessStartInfo
    if ($Path -like '*.cmd') { $info.FileName = $env:ComSpec; $info.Arguments = '/d /s /c ""' + $Path + '" ' + ($quoted -join ' ') + '"' }
    else { $info.FileName = $Path; $info.Arguments = $quoted -join ' ' }
    $info.UseShellExecute = $false; $info.CreateNoWindow = $true
    $info.RedirectStandardOutput = $true; $info.RedirectStandardError = $true
    $info.StandardOutputEncoding = [Text.Encoding]::UTF8; $info.StandardErrorEncoding = [Text.Encoding]::UTF8
    $p = [Diagnostics.Process]::Start($info)
    $errTask = $p.StandardError.ReadToEndAsync()
    $out = New-Object Collections.Generic.List[string]
    while ($null -ne ($line = $p.StandardOutput.ReadLine())) {
        $t = $line.Trim()
        # Skip winget's spinner and progress bars.
        if (-not $t -or $t -match '^[-\\|/\s]+$' -or $t -match '[─-▟]') { continue }
        if (($t -replace '[^\p{L}\p{N}]', '').Length -lt $t.Length * 0.35) { continue }   # progress bars in other code pages
        $out.Add($t)
        if ($Sync) { [void]$Sync.Log.Add("   $t") }
    }
    $p.WaitForExit()
    $err = $errTask.Result
    if ($Sync -and $err.Trim()) { foreach ($e in ($err.Trim() -split "`r?`n")) { if ($e.Trim()) { [void]$Sync.Log.Add("   $($e.Trim())") } } }
    return [pscustomobject]@{ Code = $p.ExitCode; Out = ($out -join "`n"); Err = $err }
}

function Get-TmWingetInfo([string]$Id) {
    <# Asks winget whether a package is installed and whether a newer version is out. $null when winget is missing. #>
    $w = Find-TmTool 'winget'
    if (-not $w) { return $null }
    $r = Invoke-TmTool $w @('list', '--id', $Id, '--exact', '--accept-source-agreements', '--disable-interactivity')
    $lines = $r.Out -split "`n"
    $head = $lines | Where-Object { $_ -match '\bId\b' -and $_ -match '\bVersion\b' } | Select-Object -First 1
    $row = $lines | Where-Object { $_ -match ('(^|\s)' + [regex]::Escape($Id) + '(\s|$)') } | Select-Object -First 1
    $info = [pscustomobject]@{ Installed = [bool]$row; Version = ''; Available = '' }
    if ($row -and $head) {
        $at = $row.IndexOf($Id, [StringComparison]::OrdinalIgnoreCase) + $Id.Length
        $rest = @($row.Substring($at).Trim() -split '\s+' | Where-Object { $_ })
        if ($rest.Count) { $info.Version = $rest[0] }
        # The Available column, by its place under the heading (packages winget didn't install have no Source).
        $ai = $head.IndexOf('Available'); $si = $head.IndexOf('Source')
        if ($ai -gt 0 -and $row.Length -gt $ai) {
            $len = if ($si -gt $ai) { [Math]::Min($si, $row.Length) - $ai } else { $row.Length - $ai }
            $info.Available = $row.Substring($ai, $len).Trim()
        } elseif ($ai -gt 0 -and $rest.Count -ge 3) { $info.Available = $rest[1] }
    }
    return $info
}

function Invoke-TmWinget([string]$Id, [string]$Verb, $Sync) {
    <# winget install or upgrade, quietly. Throws with winget's words if it fails. #>
    $w = Find-TmTool 'winget'
    if (-not $w) { throw "winget isn't on this PC. Get 'App Installer' from the Microsoft Store, then try again." }
    [void]$Sync.Log.Add("winget $Verb $Id")
    $r = Invoke-TmTool $w @($Verb, '--id', $Id, '--exact', '--source', 'winget', '--silent', '--accept-package-agreements', '--accept-source-agreements', '--disable-interactivity') $Sync
    # 0 = worked; 0x8A15002B = nothing newer; 0x8A150061 = already installed.
    if ($r.Code -ne 0 -and $r.Code -ne -1978335189 -and $r.Code -ne -1978335135) {
        $last = @($r.Out -split "`n" | Where-Object { $_ }) | Select-Object -Last 1
        throw ("winget couldn't $Verb $Id (code 0x{0:X8}). {1}" -f $r.Code, $last)
    }
    Update-TmPath
}

function ConvertFrom-TmJsonc([string]$Text) {
    <# Reads JSON that may have // and /* */ notes and trailing commas (as Windows Terminal allows). #>
    $sb = New-Object Text.StringBuilder
    $i = 0; $n = $Text.Length; $inStr = $false
    while ($i -lt $n) {
        $c = $Text[$i]
        if ($inStr) {
            [void]$sb.Append($c)
            if ($c -eq '\' -and $i + 1 -lt $n) { [void]$sb.Append($Text[$i + 1]); $i += 2; continue }
            if ($c -eq '"') { $inStr = $false }
            $i++; continue
        }
        if ($c -eq '"') { $inStr = $true; [void]$sb.Append($c); $i++; continue }
        if ($c -eq '/' -and $i + 1 -lt $n -and $Text[$i + 1] -eq '/') { while ($i -lt $n -and $Text[$i] -ne "`n") { $i++ }; continue }
        if ($c -eq '/' -and $i + 1 -lt $n -and $Text[$i + 1] -eq '*') { $end = $Text.IndexOf('*/', $i + 2); $i = if ($end -lt 0) { $n } else { $end + 2 }; continue }
        [void]$sb.Append($c); $i++
    }
    $clean = [regex]::Replace($sb.ToString(), ',(\s*[}\]])', '$1')
    if (-not $clean.Trim()) { return [pscustomobject]@{} }
    return ($clean | ConvertFrom-Json)
}

function ConvertTo-TmJson($Value, [int]$Depth = 0) {
    <# Tidy JSON with four-space indents (Windows PowerShell's own ConvertTo-Json indents oddly). #>
    $pad = '    ' * ($Depth + 1); $close = '    ' * $Depth
    if ($null -eq $Value) { return 'null' }
    if ($Value -is [bool]) { if ($Value) { return 'true' } else { return 'false' } }
    if ($Value -is [string] -or $Value -is [char] -or $Value -is [guid] -or $Value -is [datetime]) {
        $s = [string]$Value
        $sb = New-Object Text.StringBuilder '"'
        foreach ($ch in $s.ToCharArray()) {
            switch ($ch) {
                '"' { [void]$sb.Append('\"') } '\' { [void]$sb.Append('\\') }
                "`n" { [void]$sb.Append('\n') } "`r" { [void]$sb.Append('\r') } "`t" { [void]$sb.Append('\t') }
                default { if ([int]$ch -lt 32) { [void]$sb.Append(('\u{0:x4}' -f [int]$ch)) } else { [void]$sb.Append($ch) } }
            }
        }
        return $sb.Append('"').ToString()
    }
    if ($Value -is [int] -or $Value -is [long] -or $Value -is [decimal] -or $Value -is [byte] -or $Value -is [int16]) { return ([string]::Format([Globalization.CultureInfo]::InvariantCulture, '{0}', $Value)) }
    if ($Value -is [double] -or $Value -is [single]) { return ([double]$Value).ToString('R', [Globalization.CultureInfo]::InvariantCulture) }
    if ($Value -is [Collections.IDictionary]) {
        if (-not $Value.Count) { return '{}' }
        $items = foreach ($k in $Value.Keys) { $pad + (ConvertTo-TmJson ([string]$k)) + ': ' + (ConvertTo-TmJson $Value[$k] ($Depth + 1)) }
        return "{`n" + ($items -join ",`n") + "`n$close}"
    }
    if ($Value -is [Management.Automation.PSCustomObject]) {
        $props = @($Value.PSObject.Properties)
        if (-not $props.Count) { return '{}' }
        $items = foreach ($p in $props) { $pad + (ConvertTo-TmJson $p.Name) + ': ' + (ConvertTo-TmJson $p.Value ($Depth + 1)) }
        return "{`n" + ($items -join ",`n") + "`n$close}"
    }
    if ($Value -is [Collections.IEnumerable]) {
        $arr = @($Value)
        if (-not $arr.Count) { return '[]' }
        $items = foreach ($v in $arr) { $pad + (ConvertTo-TmJson $v ($Depth + 1)) }
        return "[`n" + ($items -join ",`n") + "`n$close]"
    }
    return (ConvertTo-TmJson ([string]$Value))
}

function Get-TmProp($Object, [string]$Name) {
    if ($null -eq $Object -or $Object -isnot [Management.Automation.PSCustomObject]) { return $null }
    $p = $Object.PSObject.Properties[$Name]
    if ($p) { return $p.Value } else { return $null }
}

function Set-TmProp($Object, [string]$Name, $Value) {
    if ($Object.PSObject.Properties[$Name]) { $Object.$Name = $Value }
    else { $Object | Add-Member -NotePropertyName $Name -NotePropertyValue $Value }
}

function Read-TmTerminalSettings([string]$Path) {
    <# Terminal's settings.json as an object, or a new, nearly empty one when Terminal hasn't made it yet. #>
    if (Test-Path -LiteralPath $Path) {
        $text = [IO.File]::ReadAllText($Path)
        try { $j = ConvertFrom-TmJsonc $text }
        catch { throw "Windows Terminal's settings.json can't be read (it may have a typing mistake in it): $($_.Exception.Message)" }
    } else {
        $j = [pscustomobject]@{ '$help' = 'https://aka.ms/terminal-documentation'; '$schema' = 'https://aka.ms/terminal-profiles-schema' }
    }
    $profiles = Get-TmProp $j 'profiles'
    if ($null -eq $profiles) { $profiles = [pscustomobject]@{}; Set-TmProp $j 'profiles' $profiles }
    elseif ($profiles -isnot [Management.Automation.PSCustomObject]) {
        # The oldest layout: "profiles" was just the list.
        $profiles = [pscustomobject]@{ defaults = [pscustomobject]@{}; list = @($profiles) }
        Set-TmProp $j 'profiles' $profiles
    }
    if ($null -eq (Get-TmProp $profiles 'defaults')) { Set-TmProp $profiles 'defaults' ([pscustomobject]@{}) }
    if ($null -eq (Get-TmProp $profiles 'list')) { Set-TmProp $profiles 'list' @() }
    return $j
}

function Write-TmTextFile([string]$Path, [string]$Text, [bool]$Bom = $false) {
    $dir = Split-Path -Parent $Path
    if ($dir -and -not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    [IO.File]::WriteAllText($Path, $Text, (New-Object Text.UTF8Encoding $Bom))
}

function Test-TmTimedOut($Err) {
    <# True when an exception (or one inside it) is a web or network time-out. #>
    for ($e = $Err; $e; $e = $e.InnerException) {
        if ($e -is [Net.WebException] -and $e.Status -eq [Net.WebExceptionStatus]::Timeout) { return $true }
        if ($e -is [Net.Sockets.SocketException] -and $e.SocketErrorCode -eq [Net.Sockets.SocketError]::TimedOut) { return $true }
    }
    return $false
}

function Get-TmWebText([string]$Url, [int]$Seconds = 15) {
    <# A small web page as text. Gives up if the website doesn't answer within $Seconds (throws a WebException time-out). #>
    [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
    $rq = [Net.WebRequest]::Create($Url)
    $rq.Timeout = $Seconds * 1000
    if ($rq -is [Net.HttpWebRequest]) { $rq.ReadWriteTimeout = $Seconds * 1000 }
    $rs = $rq.GetResponse()
    try {
        $rd = New-Object IO.StreamReader($rs.GetResponseStream(), [Text.Encoding]::UTF8)
        try { return $rd.ReadToEnd() } finally { $rd.Dispose() }
    } finally { $rs.Close() }
}

function Save-TmDownload([string]$Url, [string]$Path, [int]$StallSeconds = 60) {
    <# Downloads a file however long it takes, but gives up if no data comes for $StallSeconds
       (the server not answering, or the download stalling part-way). #>
    [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
    $rq = [Net.WebRequest]::Create($Url)
    $rq.Timeout = $StallSeconds * 1000   # waiting for the server to start answering
    if ($rq -is [Net.HttpWebRequest]) { $rq.ReadWriteTimeout = $StallSeconds * 1000 }   # each read: only a stall this long ends it, not a slow download
    $rs = $rq.GetResponse()
    try {
        $in = $rs.GetResponseStream()
        $out = [IO.File]::Create($Path)
        try {
            $buf = New-Object byte[] 65536
            while (($n = $in.Read($buf, 0, $buf.Length)) -gt 0) { $out.Write($buf, 0, $n) }
        } finally { $out.Dispose(); $in.Dispose() }
    } finally { $rs.Close() }
}

function Get-TmFileHash([string]$Path) {
    if (-not (Test-Path -LiteralPath $Path)) { return '' }
    $sha = [Security.Cryptography.SHA256]::Create()
    try { return [BitConverter]::ToString($sha.ComputeHash([IO.File]::ReadAllBytes($Path))) } finally { $sha.Dispose() }
}

function Get-TmModuleFolder($Place) {
    <# Where Terminal-Icons is, if PowerShell 7 can find it. #>
    $dirs = @(Join-Path $Place.ProfileDir 'Modules\Terminal-Icons')
    # Installed from an admin prompt it's for everyone, in Program Files (PowerShell 7 reads Windows PowerShell's folder too).
    if (-not $Place.Fake) { $dirs += @((Join-Path $env:ProgramFiles 'PowerShell\Modules\Terminal-Icons'), (Join-Path $env:ProgramFiles 'WindowsPowerShell\Modules\Terminal-Icons')) }
    return ($dirs | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1)
}

function Get-TmFontFile([string]$Folder) {
    return @(Get-ChildItem -LiteralPath $Folder -File -ErrorAction SilentlyContinue | Where-Object { $_.Extension -match '^\.(ttf|otf)$' })
}

function Test-TmFontInstalled($Place, $Opt) {
    <# True when the font picked in step 9 is installed, for you or for everyone. #>
    $places = @($Place.FontDir); if (-not $Place.Fake) { $places += Join-Path $env:windir 'Fonts' }
    if ($Opt.FontFolder) {
        $files = Get-TmFontFile $Opt.FontFolder
        if (-not $files.Count) { return $false }
        foreach ($f in $files) { if (-not @($places | Where-Object { Test-Path -LiteralPath (Join-Path $_ $f.Name) }).Count) { return $false } }
        return $true
    }
    $prefix = $Opt.FontPrefix
    foreach ($d in $places) { if (@(Get-ChildItem -LiteralPath $d -Filter "$prefix*" -File -ErrorAction SilentlyContinue).Count) { return $true } }
    $regs = @($Place.FontReg); if (-not $Place.Fake) { $regs += 'HKLM:\Software\Microsoft\Windows NT\CurrentVersion\Fonts' }
    foreach ($r in $regs) {
        $k = Get-ItemProperty -LiteralPath $r -ErrorAction SilentlyContinue
        if ($k) { foreach ($p in $k.PSObject.Properties) { if ("$($p.Value)" -match ('(^|\\)' + [regex]::Escape($prefix))) { return $true } } }
    }
    return $false
}

function Install-TmFontFile([string]$File, $Place, $Sync) {
    <# Installs one font file just for this user: copied to the per-user fonts folder and listed in the registry. #>
    if (-not (Test-Path -LiteralPath $Place.FontDir)) { New-Item -ItemType Directory -Path $Place.FontDir -Force | Out-Null }
    $name = Split-Path -Leaf $File
    $dest = Join-Path $Place.FontDir $name
    if (-not (Test-Path -LiteralPath $dest)) { Copy-Item -LiteralPath $File -Destination $dest }
    $face = [IO.Path]::GetFileNameWithoutExtension($name)
    try {
        Add-Type -AssemblyName PresentationCore
        # Read the name from the file we copied from: WPF can't open a font file that has only just been
        # added to a folder it has already read a font from, so the copy gives no name.
        $gt = New-Object Windows.Media.GlyphTypeface ([Uri]$File)
        $fam = $gt.Win32FamilyNames[[Globalization.CultureInfo]::GetCultureInfo('en-US')]
        $sub = $gt.Win32FaceNames[[Globalization.CultureInfo]::GetCultureInfo('en-US')]
        if ($fam) { $face = "$fam $sub".Trim() }
    } catch { Write-Verbose "No font name in $name" }
    $kind = if ($name -like '*.otf') { 'OpenType' } else { 'TrueType' }
    if (-not (Test-Path -LiteralPath $Place.FontReg)) { New-Item -Path $Place.FontReg -Force | Out-Null }
    $valueName = "$face ($kind)"
    $already = (Get-ItemProperty -LiteralPath $Place.FontReg -Name $valueName -ErrorAction SilentlyContinue).$valueName
    if ($already -and $already -ne $dest) { $valueName = "$([IO.Path]::GetFileNameWithoutExtension($name)) ($kind)" }   # two files with the same name inside
    Set-ItemProperty -LiteralPath $Place.FontReg -Name $valueName -Value $dest
    if (-not $env:TM_NO_FONTCHANGE) {
        if (-not ('TmFont.Native' -as [type])) {
            Add-Type -Namespace 'TmFont' -Name 'Native' -MemberDefinition @'
[DllImport("gdi32.dll", CharSet = CharSet.Unicode)] public static extern int AddFontResource(string file);
[DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern System.IntPtr SendMessageTimeout(System.IntPtr h, uint msg, System.IntPtr w, System.IntPtr l, uint flags, uint timeout, out System.IntPtr result);
'@
        }
        [void][TmFont.Native]::AddFontResource($dest)
        $res = [IntPtr]::Zero
        [void][TmFont.Native]::SendMessageTimeout([IntPtr]0xffff, 0x001D, [IntPtr]::Zero, [IntPtr]::Zero, 2, 1000, [ref]$res)
    }
    if ($Sync) { [void]$Sync.Log.Add("   installed $face") }
}

function Get-TmSettingsGap($Json, $Opt, [bool]$HasPwsh) {
    <# What still differs from the Terminal settings ticked in step 10, in plain words. #>
    $gap = New-Object Collections.Generic.List[string]
    $profiles = Get-TmProp $Json 'profiles'
    $defaults = Get-TmProp $profiles 'defaults'
    $list = @(Get-TmProp $profiles 'list')
    if ($Opt.SetFace) {
        $face = Get-TmProp (Get-TmProp $defaults 'font') 'face'
        if (-not $face) { $face = Get-TmProp $defaults 'fontFace' }
        if ("$face" -ne $Opt.FontFamily) { $gap.Add("the font ($($Opt.FontFamily))") }
    }
    if ($Opt.SetOpacity -and "$(Get-TmProp $defaults 'opacity')" -ne '70') { $gap.Add('the see-through background') }
    if ($Opt.SetDefault -and $HasPwsh) {
        $pw = $list | Where-Object { (Get-TmProp $_ 'source') -eq 'Windows.Terminal.PowershellCore' } | Select-Object -First 1
        $guid = if ($pw) { Get-TmProp $pw 'guid' } else { '{574e775e-4f2a-5b96-ac1e-a2962a402336}' }
        if ("$(Get-TmProp $Json 'defaultProfile')" -ne "$guid") { $gap.Add('PowerShell 7 as the default') }
    }
    if ($Opt.SetCopy) {
        $keys = @(@(Get-TmProp $Json 'keybindings') + @(Get-TmProp $Json 'actions') | Where-Object { $_ } | ForEach-Object { "$(Get-TmProp $_ 'keys')".ToLowerInvariant() })
        if (-not ($keys -contains 'ctrl+c' -and $keys -contains 'ctrl+v')) { $gap.Add('Ctrl+C and Ctrl+V') }
    }
    if ($Opt.SetHide -and $HasPwsh) {
        $old = $list | Where-Object { (Get-TmProp $_ 'guid') -eq '{61c54bbd-c2c6-5271-96e7-009a87ff44bf}' } | Select-Object -First 1
        $az = $list | Where-Object { (Get-TmProp $_ 'source') -eq 'Windows.Terminal.Azure' } | Select-Object -First 1
        if (-not ($old -and (Get-TmProp $old 'hidden') -eq $true -and $az -and (Get-TmProp $az 'hidden') -eq $true)) { $gap.Add('hiding the old tabs') }
    }
    return , $gap
}

function Get-TmStatus([string]$Id, $Opt, [switch]$Online) {
    <# One step's status: State is Done, NotDone or Update, with a note in plain words. #>
    $pl = Get-TmPlace
    $st = { param($s, $n) [pscustomobject]@{ State = $s; Note = $n } }
    switch ($Id) {
        'pwsh' {
            $p = Find-TmTool 'pwsh'
            if (-not $p) { return (& $st 'NotDone' "PowerShell 7 isn't installed yet.") }
            $v = try { (Get-Item -LiteralPath $p).VersionInfo.ProductVersion } catch { '' }  # no version details: it just says it's installed
            $v = ("$v" -split '\s')[0]
            $have = if ($v) { "PowerShell $v is installed." } else { 'PowerShell 7 is installed.' }
            if ($Online) {
                $wi = Get-TmWingetInfo 'Microsoft.PowerShell'
                if ($wi -and $wi.Version -and -not $v) { $have = "PowerShell $($wi.Version) is installed." }
                if ($wi -and $wi.Available) { return (& $st 'Update' "$have $($wi.Available) is out.") }
            }
            return (& $st 'Done' $have)
        }
        'terminal' {
            $wt = Find-TmTool 'wt'; $wg = Find-TmTool 'winget'
            if (-not $wg) { return (& $st 'NotDone' "winget isn't on this PC. Get 'App Installer' from the Microsoft Store first.") }
            if (-not $wt) { return (& $st 'NotDone' "Windows Terminal isn't installed.") }
            if ($Online) {
                $new = @()
                foreach ($pair in @(@('Microsoft.WindowsTerminal', 'Windows Terminal'), @('Microsoft.AppInstaller', 'winget'))) {
                    $wi = Get-TmWingetInfo $pair[0]
                    if ($wi -and $wi.Available) { $new += "$($pair[1]) $($wi.Available)" }
                }
                if ($new.Count) { return (& $st 'Update' "Newer: $($new -join ' and ').") }
                return (& $st 'Done' 'Windows Terminal and winget are up to date.')
            }
            return (& $st 'Done' 'Windows Terminal and winget are installed.')
        }
        'starship' {
            $p = Find-TmTool 'starship'
            if (-not $p) { return (& $st 'NotDone' "Starship isn't installed yet.") }
            if ($Online) {
                $wi = Get-TmWingetInfo 'Starship.Starship'
                if ($wi -and $wi.Available) { return (& $st 'Update' "Starship $($wi.Version) is installed. $($wi.Available) is out.") }
            }
            return (& $st 'Done' 'Starship is installed.')
        }
        'config' {
            if (Test-Path -LiteralPath $pl.ConfigDir) { return (& $st 'Done' "$($pl.ConfigDir) is there.") }
            return (& $st 'NotDone' "There's no .config folder in $($pl.Home) yet.")
        }
        'look' {
            if (-not (Test-Path -LiteralPath $pl.Toml)) { return (& $st 'NotDone' 'No starship.toml yet, so Starship would use its plain look.') }
            if ($Opt.CustomToml) {
                if ((Get-TmFileHash $Opt.CustomToml) -eq (Get-TmFileHash $pl.Toml)) { return (& $st 'Done' 'starship.toml is your own file.') }
                return (& $st 'NotDone' "starship.toml isn't the same as your own file yet.")
            }
            return (& $st 'Done' 'You have a starship.toml. Tick this step to swap it for the look picked below.')
        }
        'icons' {
            if (Get-TmModuleFolder $pl) { return (& $st 'Done' 'Terminal-Icons is installed for PowerShell 7.') }
            return (& $st 'NotDone' "Terminal-Icons isn't installed for PowerShell 7 yet.")
        }
        'profiledir' {
            if (Test-Path -LiteralPath $pl.ProfileDir) { return (& $st 'Done' "$($pl.ProfileDir) is there.") }
            return (& $st 'NotDone' "There's no PowerShell folder in Documents yet.")
        }
        'profile' {
            $text = if (Test-Path -LiteralPath $pl.Profile) { [IO.File]::ReadAllText($pl.Profile) } else { '' }
            $miss = @()
            if ($text -notmatch 'starship\s+init\s+powershell') { $miss += 'Starship' }
            if ($text -notmatch 'Import-Module\s+(-Name\s+)?Terminal-Icons') { $miss += 'Terminal-Icons' }
            if (-not $miss.Count) { return (& $st 'Done' 'Your profile starts Starship and loads Terminal-Icons.') }
            if (-not $text) { return (& $st 'NotDone' "You don't have a PowerShell 7 profile yet.") }
            return (& $st 'NotDone' "Your profile doesn't have the line for $($miss -join ' or ') yet.")
        }
        'font' {
            $what = if ($Opt.FontFolder) { 'The fonts from your folder are' } else { "$($Opt.FontName) is" }
            if (Test-TmFontInstalled $pl $Opt) { return (& $st 'Done' "$what installed.") }
            return (& $st 'NotDone' "$what not installed yet.")
        }
        'settings' {
            if ($Opt.CustomSettings) {
                if ((Get-TmFileHash $Opt.CustomSettings) -eq (Get-TmFileHash $pl.WtSettings)) { return (& $st 'Done' "Terminal is using your own settings.json.") }
                return (& $st 'NotDone' "Terminal's settings.json isn't the same as your own file yet.")
            }
            if (-not ($Opt.SetFace -or $Opt.SetOpacity -or $Opt.SetDefault -or $Opt.SetCopy -or $Opt.SetHide)) { return (& $st 'Done' 'Nothing is ticked below, so nothing to change.') }
            try { $j = Read-TmTerminalSettings $pl.WtSettings } catch { return (& $st 'NotDone' $_.Exception.Message) }
            $gap = Get-TmSettingsGap $j $Opt ([bool](Find-TmTool 'pwsh'))
            if (-not $gap.Count) { return (& $st 'Done' 'Terminal has the settings ticked below.') }
            return (& $st 'NotDone' "Still to set: $($gap -join ', ').")
        }
        'restart' {
            $name = if ($env:TM_WT_PROCESS) { $env:TM_WT_PROCESS } else { 'WindowsTerminal' }
            $open = @(Get-Process -Name $name -ErrorAction SilentlyContinue)
            if (-not $open.Count) { return (& $st 'Done' "Terminal isn't open, so it'll pick everything up when it next opens.") }
            $since = [datetime]::MinValue
            if ($Opt.LastChange -and [datetime]::TryParseExact($Opt.LastChange, 'yyyy-MM-dd HH:mm:ss', [Globalization.CultureInfo]::InvariantCulture, 'None', [ref]$since)) {
                $old = @($open | Where-Object { try { $_.StartTime -lt $since } catch { $false <# a process we can't read is left out #> } })
                if ($old.Count) { return (& $st 'NotDone' "Terminal has been open since before the last changes, so it hasn't picked them all up.") }
            }
            return (& $st 'Done' 'Terminal is open and up to date with the changes.')
        }
    }
}

function Invoke-TmStep([string]$Id, $Opt, $Sync) {
    <# Does one step. Throws with a plain-words message when it can't. #>
    $pl = Get-TmPlace
    switch ($Id) {
        'pwsh' { Invoke-TmWinget 'Microsoft.PowerShell' $(if (Find-TmTool 'pwsh') { 'upgrade' } else { 'install' }) $Sync; if (-not (Find-TmTool 'pwsh')) { throw "PowerShell 7 still can't be found after installing it." } }
        'terminal' {
            if (-not (Find-TmTool 'winget')) { throw "winget isn't on this PC. Get 'App Installer' from the Microsoft Store, then try again." }
            Invoke-TmWinget 'Microsoft.WindowsTerminal' $(if (Find-TmTool 'wt') { 'upgrade' } else { 'install' }) $Sync
            $ai = Get-TmWingetInfo 'Microsoft.AppInstaller'
            if ($ai -and $ai.Available) { Invoke-TmWinget 'Microsoft.AppInstaller' 'upgrade' $Sync } else { [void]$Sync.Log.Add('   winget is up to date.') }
        }
        'starship' { Invoke-TmWinget 'Starship.Starship' $(if (Find-TmTool 'starship') { 'upgrade' } else { 'install' }) $Sync; if (-not (Find-TmTool 'starship')) { throw "Starship still can't be found after installing it." } }
        'config' { New-Item -ItemType Directory -Path $pl.ConfigDir -Force | Out-Null; [void]$Sync.Log.Add("   made $($pl.ConfigDir)") }
        'look' {
            New-Item -ItemType Directory -Path $pl.ConfigDir -Force | Out-Null
            if ($Opt.CustomToml) {
                if (-not (Test-Path -LiteralPath $Opt.CustomToml)) { throw "Your starship.toml isn't there any more: $($Opt.CustomToml)" }
                Copy-Item -LiteralPath $Opt.CustomToml -Destination $pl.Toml -Force
                [void]$Sync.Log.Add("   copied your own file to $($pl.Toml)"); return
            }
            $preset = $Opt.Preset
            $s = Find-TmTool 'starship'
            if ($s) {
                $r = Invoke-TmTool $s @('preset', $preset, '-o', $pl.Toml) $Sync
                if ($r.Code -eq 0 -and (Test-Path -LiteralPath $pl.Toml)) { [void]$Sync.Log.Add("   saved the $preset preset"); return }
            }
            # No Starship yet (or it didn't know the preset): the same file from the Starship website.
            $base = if ($env:TM_PRESET_URL) { $env:TM_PRESET_URL } else { 'https://starship.rs/presets/toml' }
            try { $text = Get-TmWebText "$base/$preset.toml" 15 }
            catch {
                $e = $_.Exception
                if (Test-TmTimedOut $e) { [void]$Sync.Log.Add("   no answer in 15 seconds: $($e.Message)"); throw "The Starship website didn't answer within 15 seconds. Check your connection, then try again." }
                while ($e.InnerException) { $e = $e.InnerException }; throw "Couldn't get the $preset look from the Starship website: $($e.Message)"
            }
            Write-TmTextFile $pl.Toml $text
            [void]$Sync.Log.Add("   saved the $preset preset from starship.rs")
        }
        'icons' {
            $pw = Find-TmTool 'pwsh'
            if (-not $pw) { throw 'Terminal-Icons is for PowerShell 7: install it first (step 1).' }
            [void]$Sync.Log.Add('Install-Module Terminal-Icons (just for you)')
            $r = Invoke-TmTool $pw @('-NoProfile', '-NonInteractive', '-Command', 'Install-Module -Name Terminal-Icons -Repository PSGallery -Scope CurrentUser -Force -AllowClobber -ErrorAction Stop') $Sync
            if ($r.Code -ne 0) { throw "Terminal-Icons didn't install. $(@($r.Err -split "`n" | Where-Object { $_.Trim() }) | Select-Object -First 1)" }
        }
        'profiledir' { New-Item -ItemType Directory -Path $pl.ProfileDir -Force | Out-Null; [void]$Sync.Log.Add("   made $($pl.ProfileDir)") }
        'profile' {
            $had = Test-Path -LiteralPath $pl.Profile
            $bytes = if ($had) { [IO.File]::ReadAllBytes($pl.Profile) } else { [byte[]]@() }
            $bom = $bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF
            $text = if ($had) { [IO.File]::ReadAllText($pl.Profile) } else { '' }
            $add = @()
            if ($text -notmatch 'starship\s+init\s+powershell') { $add += 'Invoke-Expression (&starship init powershell)' }
            if ($text -notmatch 'Import-Module\s+(-Name\s+)?Terminal-Icons') { $add += 'Import-Module -Name Terminal-Icons' }
            if (-not $add.Count) { [void]$Sync.Log.Add('   the profile already has both lines'); return }
            $nl = if ($text -match "`r`n" -or -not $text) { "`r`n" } else { "`n" }
            if ($text -and -not $text.EndsWith("`n")) { $text += $nl }
            $text += ($add -join $nl) + $nl
            Write-TmTextFile $pl.Profile $text $bom
            foreach ($a in $add) { [void]$Sync.Log.Add("   added: $a") }
        }
        'font' {
            if ($Opt.FontFolder) {
                $files = Get-TmFontFile $Opt.FontFolder
                if (-not $files.Count) { throw "There are no .ttf or .otf font files in $($Opt.FontFolder)." }
                foreach ($f in $files) { Install-TmFontFile $f.FullName $pl $Sync }
                return
            }
            $tmp = Join-Path ([IO.Path]::GetTempPath()) ('TerminalMakeover-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
            New-Item -ItemType Directory -Path $tmp -Force | Out-Null
            try {
                $zip = Join-Path $tmp $Opt.FontZip
                if ($env:TM_FONT_ZIP) { Copy-Item -LiteralPath $env:TM_FONT_ZIP -Destination $zip }
                else {
                    $fontBase = if ($env:TM_FONT_URL) { $env:TM_FONT_URL } else { 'https://github.com/ryanoasis/nerd-fonts/releases/latest/download' }
                    $url = "$fontBase/$($Opt.FontZip)"
                    [void]$Sync.Log.Add("Downloading $url")
                    try { Save-TmDownload $url $zip 60 }
                    catch {
                        $e = $_.Exception
                        if (Test-TmTimedOut $e) { [void]$Sync.Log.Add("   no data for 60 seconds: $($e.Message)"); throw "The $($Opt.FontName) download stopped: nothing came for 60 seconds. Check your connection, then try again." }
                        while ($e.InnerException) { $e = $e.InnerException }; throw "Couldn't download $($Opt.FontName): $($e.Message)"
                    }
                }
                $out = Join-Path $tmp 'fonts'
                Add-Type -AssemblyName System.IO.Compression.FileSystem
                [IO.Compression.ZipFile]::ExtractToDirectory($zip, $out)
                $files = @(Get-ChildItem -LiteralPath $out -Recurse -File | Where-Object { $_.Name -like "$($Opt.FontPrefix)*" -and $_.Extension -match '^\.(ttf|otf)$' })
                if (-not $files.Count) { throw "The $($Opt.FontName) download had no font files in it." }
                foreach ($f in $files) { Install-TmFontFile $f.FullName $pl $Sync }
            } finally { Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue }
        }
        'settings' {
            if ($Opt.CustomSettings) {
                if (-not (Test-Path -LiteralPath $Opt.CustomSettings)) { throw "Your settings.json isn't there any more: $($Opt.CustomSettings)" }
                try { [void](ConvertFrom-TmJsonc ([IO.File]::ReadAllText($Opt.CustomSettings))) } catch { throw "Your settings.json can't be read, so it wasn't used: $($_.Exception.Message)" }
                $dir = Split-Path -Parent $pl.WtSettings
                if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
                Copy-Item -LiteralPath $Opt.CustomSettings -Destination $pl.WtSettings -Force
                [void]$Sync.Log.Add("   copied your own settings.json to $($pl.WtSettings)"); return
            }
            $j = Read-TmTerminalSettings $pl.WtSettings
            $profiles = $j.profiles; $defaults = $profiles.defaults
            $hasPwsh = [bool](Find-TmTool 'pwsh')
            if ($Opt.SetFace) {
                if ($defaults.PSObject.Properties['fontFace']) { $defaults.PSObject.Properties.Remove('fontFace') }
                $font = Get-TmProp $defaults 'font'
                if ($font -isnot [Management.Automation.PSCustomObject]) { $font = [pscustomobject]@{}; Set-TmProp $defaults 'font' $font }
                Set-TmProp $font 'face' $Opt.FontFamily
                [void]$Sync.Log.Add("   font: $($Opt.FontFamily)")
            }
            if ($Opt.SetOpacity) { Set-TmProp $defaults 'opacity' 70; [void]$Sync.Log.Add('   see-through background: 70%') }
            $list = @($profiles.list)
            if ($Opt.SetDefault) {
                if ($hasPwsh) {
                    $pw = $list | Where-Object { (Get-TmProp $_ 'source') -eq 'Windows.Terminal.PowershellCore' } | Select-Object -First 1
                    $guid = if ($pw) { Get-TmProp $pw 'guid' } else { '{574e775e-4f2a-5b96-ac1e-a2962a402336}' }
                    Set-TmProp $j 'defaultProfile' $guid
                    [void]$Sync.Log.Add('   PowerShell 7 opens in new tabs')
                } else { [void]$Sync.Log.Add('   PowerShell 7 as the default: left for now, as PowerShell 7 isn''t installed') }
            }
            if ($Opt.SetCopy) {
                $kb = Get-TmProp $j 'keybindings'; $acts = @(Get-TmProp $j 'actions' | Where-Object { $_ })
                $oldStyle = ($null -eq $kb) -and @($acts | Where-Object { Get-TmProp $_ 'keys' }).Count -gt 0
                $keys = @(@($kb) + $acts | Where-Object { $_ } | ForEach-Object { "$(Get-TmProp $_ 'keys')".ToLowerInvariant() })
                $want = @(@('ctrl+c', 'Terminal.CopyToClipboard', 'copy'), @('ctrl+v', 'Terminal.PasteFromClipboard', 'paste'))
                foreach ($w in $want) {
                    if ($keys -contains $w[0]) { continue }
                    if ($oldStyle) {
                        $cmd = if ($w[2] -eq 'copy') { [pscustomobject]@{ action = 'copy'; singleLine = $false } } else { 'paste' }
                        $acts += [pscustomobject]@{ command = $cmd; keys = $w[0] }
                        Set-TmProp $j 'actions' @($acts)
                    } else {
                        $kb = @(@($kb | Where-Object { $_ }) + [pscustomobject]@{ id = $w[1]; keys = $w[0] })
                        Set-TmProp $j 'keybindings' $kb
                    }
                }
                [void]$Sync.Log.Add('   Ctrl+C copies and Ctrl+V pastes')
            }
            if ($Opt.SetHide) {
                if ($hasPwsh) {
                    $old = $list | Where-Object { (Get-TmProp $_ 'guid') -eq '{61c54bbd-c2c6-5271-96e7-009a87ff44bf}' } | Select-Object -First 1
                    if (-not $old) { $old = [pscustomobject]@{ guid = '{61c54bbd-c2c6-5271-96e7-009a87ff44bf}'; name = 'Windows PowerShell' }; $list += $old }
                    Set-TmProp $old 'hidden' $true
                    $az = $list | Where-Object { (Get-TmProp $_ 'source') -eq 'Windows.Terminal.Azure' } | Select-Object -First 1
                    if (-not $az) { $az = [pscustomobject]@{ guid = '{b453ae62-4e3d-5e58-b989-0a998ec441b8}'; name = 'Azure Cloud Shell'; source = 'Windows.Terminal.Azure' }; $list += $az }
                    Set-TmProp $az 'hidden' $true
                    $profiles.list = @($list)
                    [void]$Sync.Log.Add('   hid Windows PowerShell 5.1 and Azure Cloud Shell from the tab menu')
                } else { [void]$Sync.Log.Add('   hiding the old tabs: left for now, as PowerShell 7 isn''t installed') }
            }
            Write-TmTextFile $pl.WtSettings ((ConvertTo-TmJson $j) + "`n")
            [void]$Sync.Log.Add("   saved $($pl.WtSettings)")
        }
    }
}
#endregion ENGINE

#region BACKUPS
# ---------------------------------------------------------------------------
#  Backups: before each change, the three files the app can change are copied
#  into Backups\<date and time>\ with a list of where they came from.
# ---------------------------------------------------------------------------
$script:BackupDir = Join-Path $script:DataDir 'Backups'

function New-Backup([string]$Reason) {
    $pl = Get-TmPlace
    $stamp = (Get-Date).ToString('yyyy-MM-dd HHmmss', $script:Inv)
    $dir = Join-Path $script:BackupDir $stamp
    $n = 1; while (Test-Path -LiteralPath $dir) { $n++; $dir = Join-Path $script:BackupDir "$stamp ($n)" }
    New-Item -ItemType Directory -Path $dir -Force | Out-Null
    $files = foreach ($f in @(@('settings.json', $pl.WtSettings, 'Windows Terminal settings'), @('Microsoft.PowerShell_profile.ps1', $pl.Profile, 'PowerShell 7 profile'), @('starship.toml', $pl.Toml, 'Starship look'))) {
        $had = Test-Path -LiteralPath $f[1]
        if ($had) { Copy-Item -LiteralPath $f[1] -Destination (Join-Path $dir $f[0]) }
        [pscustomobject]@{ Name = $f[0]; Path = $f[1]; What = $f[2]; Existed = $had }
    }
    $manifest = [pscustomobject]@{ When = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss', $script:Inv); Reason = $Reason; Files = @($files) }
    Write-TmTextFile (Join-Path $dir 'backup.json') (ConvertTo-TmJson $manifest)
    Write-AppLog "Backed up to $dir ($Reason)"
    return $dir
}

function Get-Backup {
    if (-not (Test-Path -LiteralPath $script:BackupDir)) { return @() }
    $list = foreach ($d in (Get-ChildItem -LiteralPath $script:BackupDir -Directory | Sort-Object Name -Descending)) {
        $mf = Join-Path $d.FullName 'backup.json'
        if (-not (Test-Path -LiteralPath $mf)) { continue }
        try { $m = Get-Content -LiteralPath $mf -Raw -Encoding UTF8 | ConvertFrom-Json } catch { Write-AppLog "Couldn't read the backup notes in $($d.Name): $($_.Exception.Message)"; continue }
        $when = [datetime]::MinValue
        [void][datetime]::TryParseExact("$($m.When)", 'yyyy-MM-dd HH:mm:ss', $script:Inv, 'None', [ref]$when)
        [pscustomobject]@{ Folder = $d.FullName; When = $when; Reason = "$($m.Reason)"; Files = @($m.Files) }
    }
    return @($list)
}

function Remove-ToRecycleBin([string]$Path) {
    if ($env:TM_TEST_RECYCLE_DIR) {
        if (-not (Test-Path -LiteralPath $env:TM_TEST_RECYCLE_DIR)) { New-Item -ItemType Directory -Path $env:TM_TEST_RECYCLE_DIR -Force | Out-Null }
        Move-Item -LiteralPath $Path -Destination (Join-Path $env:TM_TEST_RECYCLE_DIR ([guid]::NewGuid().ToString('N') + '-' + (Split-Path -Leaf $Path)))
        return
    }
    Add-Type -AssemblyName Microsoft.VisualBasic
    [Microsoft.VisualBasic.FileIO.FileSystem]::DeleteFile($Path, 'OnlyErrorDialogs', 'SendToRecycleBin')
}

function Restore-Backup($Backup) {
    <# Puts a backup's files back where they came from. A file that wasn't there then goes to the Recycle Bin. #>
    $done = @()
    foreach ($f in $Backup.Files) {
        $src = Join-Path $Backup.Folder $f.Name
        if ($f.Existed -and (Test-Path -LiteralPath $src)) {
            $dir = Split-Path -Parent $f.Path
            if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
            Copy-Item -LiteralPath $src -Destination $f.Path -Force
            $done += "$($f.What): put back"
        } elseif (-not $f.Existed -and (Test-Path -LiteralPath $f.Path)) {
            Remove-ToRecycleBin $f.Path
            $done += "$($f.What): wasn't there then, so it went to the Recycle Bin"
        } else { $done += "$($f.What): no change needed" }
    }
    Write-AppLog "Put back $($Backup.Folder)"
    return $done
}

function Format-When([datetime]$When) {
    if ($When -eq [datetime]::MinValue) { return 'an unknown time' }
    return "$($When.ToString('dddd d MMMM yyyy', $script:UK)) at $($When.ToString('HH:mm', $script:Inv))"
}

function Show-Undo {
    $x = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Width="700" Height="520" MinWidth="560" MinHeight="380" ShowInTaskbar="False" WindowStartupLocation="CenterOwner"
        FontFamily="Segoe UI" FontSize="14" Background="{Card}" Foreground="{Ink}">
  <Window.Resources>
STYLES
  </Window.Resources>
  <DockPanel Margin="22,18,22,16">
    <TextBlock DockPanel.Dock="Top" FontSize="18" FontWeight="SemiBold" Text="Undo / restore"/>
    <TextBlock DockPanel.Dock="Top" Foreground="{Soft}" TextWrapping="Wrap" Margin="0,4,0,12" Text="A backup is made before every change. Pick one and press Put this back: your Terminal settings, PowerShell profile and Starship look go back to how they were then. The files as they are now are backed up first."/>
    <DockPanel DockPanel.Dock="Bottom" Margin="0,14,0,0">
      <Button x:Name="UndoClose" DockPanel.Dock="Right" Content="Close" MinWidth="80" Margin="0" IsCancel="True"/>
      <StackPanel Orientation="Horizontal">
        <Button x:Name="UndoPut" Style="{StaticResource Accent}" Content="Put this back" MinWidth="120"/>
        <Button x:Name="UndoOpen" Content="Open backups folder"/>
      </StackPanel>
    </DockPanel>
    <TextBlock x:Name="UndoFiles" DockPanel.Dock="Bottom" Foreground="{Soft}" TextWrapping="Wrap" Margin="2,10,0,0"/>
    <ListBox x:Name="UndoList" Style="{StaticResource MiniList}"/>
  </DockPanel>
</Window>
'@
    $w = New-XamlWindow $x $script:Window
    $w.Title = "$script:AppName - Undo / restore"
    $list = $w.FindName('UndoList'); $files = $w.FindName('UndoFiles'); $put = $w.FindName('UndoPut')
    $fill = {
        $list.Items.Clear()
        foreach ($b in (Get-Backup)) {
            $item = New-Object Windows.Controls.ListBoxItem
            $sp = New-Object Windows.Controls.StackPanel; $sp.Margin = '4,3'
            [void](Add-Line $sp (Format-When $b.When) 'Ink' 14 'SemiBold' '0')
            [void](Add-Line $sp $b.Reason 'Soft' 13 'Normal' '0,1,0,0')
            $item.Content = $sp; $item.Tag = $b
            [void]$list.Items.Add($item)
        }
        if ($list.Items.Count) { $list.SelectedIndex = 0 } else { $files.Text = 'No backups yet: one is made the first time the app changes anything.' }
        $put.IsEnabled = [bool]$list.Items.Count
    }
    $list.Add_SelectionChanged({
            $b = if ($list.SelectedItem) { $list.SelectedItem.Tag } else { $null }
            if (-not $b) { return }
            $files.Text = 'In this backup: ' + (($b.Files | ForEach-Object { if ($_.Existed) { $_.What } else { "$($_.What) (it wasn't there yet)" } }) -join ', ') + '.'
        })
    $put.Add_Click({
            Invoke-Safely {
                $b = $list.SelectedItem.Tag
                if (-not (Show-AppMessage "Put back the backup from $(Format-When $b.When)?`n`nYour Terminal settings, PowerShell profile and Starship look go back to how they were then. They're backed up as they are now first." -YesText 'Put it back' -NoText 'Cancel' -Owner $w)) { return }
                [void](New-Backup "Before putting back the backup from $(Format-When $b.When)")
                $done = Restore-Backup $b
                $script:Settings.LastChange = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss', $script:Inv); Save-AppSetting
                & $fill
                Update-LocalStatus
                [void](Show-AppMessage ("Done.`n`n" + ($done -join "`n") + "`n`nRestart Windows Terminal (step 11) if it's open.") -Owner $w)
            }
        })
    $w.FindName('UndoOpen').Add_Click({ Invoke-Safely { if (-not (Test-Path -LiteralPath $script:BackupDir)) { New-Item -ItemType Directory -Path $script:BackupDir -Force | Out-Null }; Start-Process explorer.exe "`"$script:BackupDir`"" } })
    $w.FindName('UndoClose').Add_Click({ [Windows.Window]::GetWindow($this).Close() })
    & $fill
    [void]$w.ShowDialog()
}
#endregion BACKUPS

#region WINDOW
# ---------------------------------------------------------------------------
#  The main window: the eleven steps, each with a tick, its status and (for
#  steps 5, 9 and 10) its choices.
# ---------------------------------------------------------------------------
$mainXaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Width="1080" Height="820" MinWidth="860" MinHeight="560" WindowStartupLocation="CenterScreen"
        FontFamily="Segoe UI" FontSize="14" Background="{Page}" Foreground="{Ink}">
  <Window.Resources>
STYLES
    <Style TargetType="ProgressBar">
      <Setter Property="Height" Value="4"/><Setter Property="Foreground" Value="{Accent}"/><Setter Property="Background" Value="{Line}"/><Setter Property="BorderThickness" Value="0"/>
    </Style>
  </Window.Resources>
  <DockPanel Background="{Page}">
    <Border DockPanel.Dock="Top" Background="{Card}" BorderBrush="{Line}" BorderThickness="0,0,0,1" Padding="22,16">
      <DockPanel>
        <Image x:Name="Logo" Width="44" Height="44" Margin="0,0,14,0" RenderOptions.BitmapScalingMode="HighQuality"/>
        <StackPanel DockPanel.Dock="Right" Orientation="Horizontal" VerticalAlignment="Center">
          <Button x:Name="BtnApply" Style="{StaticResource Accent}" Content="Apply ticked" MinWidth="110"/>
          <Button x:Name="BtnApplyAll" Content="Apply all" ToolTip="Does every step that isn't done yet"/>
          <Button x:Name="BtnCheck" Content="Check again" ToolTip="Looks at every step again (F5)"/>
          <Button x:Name="BtnUndo" Content="Undo / restore"/>
          <Button x:Name="BtnHelp" Content="Help" MinWidth="64"/>
          <Button x:Name="BtnAbout" Content="About" MinWidth="64" Margin="0"/>
        </StackPanel>
        <StackPanel VerticalAlignment="Center">
          <TextBlock x:Name="TxtSummary" FontSize="19" FontWeight="SemiBold" TextWrapping="Wrap"/>
          <TextBlock x:Name="TxtSub" Foreground="{Soft}" Margin="0,2,0,0" TextWrapping="Wrap"/>
        </StackPanel>
      </DockPanel>
    </Border>
    <Border DockPanel.Dock="Bottom" Background="{Card}" BorderBrush="{Line}" BorderThickness="0,1,0,0" Padding="22,10">
      <DockPanel>
        <StackPanel DockPanel.Dock="Right" Orientation="Horizontal" VerticalAlignment="Center">
          <TextBlock Text="Look" VerticalAlignment="Center" Foreground="{Soft}" Margin="0,0,8,0"/>
          <ComboBox x:Name="CmbLook" Width="190">
            <ComboBoxItem Content="Light"/>
            <ComboBoxItem Content="Dark"/>
            <ComboBoxItem Content="The same as Windows"/>
          </ComboBox>
        </StackPanel>
        <StackPanel Orientation="Horizontal" VerticalAlignment="Center">
          <Button x:Name="BtnTickAll" Style="{StaticResource Small}" Content="Tick all"/>
          <Button x:Name="BtnTickNone" Style="{StaticResource Small}" Content="Untick all"/>
          <Button x:Name="BtnLog" Style="{StaticResource Small}" Content="Show what happened"/>
        </StackPanel>
      </DockPanel>
    </Border>
    <Border x:Name="WorkArea" DockPanel.Dock="Bottom" Background="{Card}" BorderBrush="{Line}" BorderThickness="0,1,0,0" Padding="22,10,22,12" Visibility="Collapsed">
      <DockPanel>
        <DockPanel DockPanel.Dock="Top">
          <Button x:Name="BtnHideLog" DockPanel.Dock="Right" Style="{StaticResource Small}" Content="Hide" Margin="0"/>
          <TextBlock x:Name="TxtWork" FontWeight="SemiBold" VerticalAlignment="Center" TextTrimming="CharacterEllipsis"/>
        </DockPanel>
        <ProgressBar x:Name="Bar" DockPanel.Dock="Top" Margin="0,8,0,8" IsIndeterminate="True"/>
        <TextBox x:Name="TxtLog" Height="150" IsReadOnly="True" FontFamily="Cascadia Mono, Consolas" FontSize="12.5" TextWrapping="NoWrap"
                 VerticalScrollBarVisibility="Auto" HorizontalScrollBarVisibility="Auto" VerticalContentAlignment="Top" Padding="6"/>
      </DockPanel>
    </Border>
    <ScrollViewer x:Name="Scroller" VerticalScrollBarVisibility="Auto" Padding="22,16,22,8">
      <StackPanel>
        <StackPanel x:Name="StepList"/>
        <TextBlock x:Name="TxtFooter" Foreground="{Soft}" TextWrapping="Wrap" Margin="2,2,2,10" FontSize="12.5"/>
      </StackPanel>
    </ScrollViewer>
  </DockPanel>
</Window>
'@

function Add-Line([Windows.Controls.Panel]$Panel, [string]$Text, [string]$Tone = 'Ink', [double]$Size = 14, [string]$Weight = 'Normal', [string]$Margin = '0,3,0,0') {
    $t = New-Object Windows.Controls.TextBlock
    $t.Text = $Text; $t.Foreground = Get-Brush $Tone; $t.FontSize = $Size; $t.FontWeight = $Weight; $t.Margin = $Margin; $t.TextWrapping = 'Wrap'
    [void]$Panel.Children.Add($t)
    return $t
}

function Invoke-Safely([scriptblock]$Action) {
    try { & $Action }
    catch { Write-AppLog "Error: $($_.Exception.Message) $($_.InvocationInfo.PositionMessage)"; [void](Show-AppMessage "Something went wrong:`n`n$($_.Exception.Message)") }
}

function Get-Option {
    <# The choices in steps 5, 9 and 10, and when the app last changed anything, for the engine. #>
    $s = $script:Settings
    $font = $script:NerdFonts | Where-Object { $_.Name -eq $s.Font } | Select-Object -First 1
    if (-not $font) { $font = $script:NerdFonts[0] }
    $family = if ($s.FontFolder -and $s.FontFolderFamily) { $s.FontFolderFamily } else { $font.Name }
    return @{
        Preset = $(if ($script:Presets.Contains($s.Preset)) { $s.Preset } else { 'gruvbox-rainbow' })
        CustomToml = $s.CustomToml
        FontName = $font.Name; FontZip = $font.Zip; FontPrefix = $font.Prefix
        FontFolder = $s.FontFolder; FontFamily = $family
        CustomSettings = $s.CustomSettings
        SetFace = $s.SetFace -eq '1'; SetOpacity = $s.SetOpacity -eq '1'; SetDefault = $s.SetDefault -eq '1'; SetCopy = $s.SetCopy -eq '1'; SetHide = $s.SetHide -eq '1'
        LastChange = $s.LastChange
    }
}

function New-Pill {
    $b = New-Object Windows.Controls.Border
    $b.CornerRadius = '11'; $b.Padding = '11,3'; $b.VerticalAlignment = 'Top'; $b.Margin = '14,2,0,0'; $b.MinWidth = 96
    $t = New-Object Windows.Controls.TextBlock; $t.FontSize = 12.5; $t.FontWeight = 'SemiBold'; $t.HorizontalAlignment = 'Center'
    $b.Child = $t
    return $b
}

function New-FileChooser([string]$Label, [string]$Key, [string]$Button, [scriptblock]$Choose) {
    <# "or use my own ...": a read-only box showing the file or folder, its x to go back, and a Choose button. #>
    $row = New-Object Windows.Controls.DockPanel; $row.Margin = '0,8,0,0'
    $lab = New-Object Windows.Controls.TextBlock; $lab.Text = $Label; $lab.Foreground = Get-Brush 'Soft'; $lab.VerticalAlignment = 'Center'; $lab.Margin = '0,0,10,0'; $lab.Width = 190
    [Windows.Controls.DockPanel]::SetDock($lab, 'Left'); [void]$row.Children.Add($lab)
    $btn = New-Object Windows.Controls.Button; $btn.Content = $Button; $btn.Margin = '8,0,0,0'
    [Windows.Controls.DockPanel]::SetDock($btn, 'Right'); [void]$row.Children.Add($btn)
    $box = New-Object Windows.Controls.TextBox; $box.Style = $script:Window.FindResource('ClearBox'); $box.Text = $script:Settings[$Key]; $box.Tag = $Key
    $box.ToolTip = 'Press Choose to pick one. The x goes back to the app''s own choice.'
    $box.Add_PreviewKeyDown({ param($s, $e) if ($e.Key -ne 'Tab') { $e.Handled = $true } })   # pick with Choose; the x clears it
    [Windows.Controls.ContextMenuService]::SetIsEnabled($box, $false); $box.AllowDrop = $false
    $box.Add_TextChanged({ param($s, $e) if ($script:Settings[$s.Tag] -ne $s.Text) { $script:Settings[$s.Tag] = $s.Text; Save-AppSetting; Update-OptionState; Update-LocalStatus } })
    [void]$row.Children.Add($box)
    $btn.Tag = $box
    $btn.Add_Click($Choose)
    return $row
}

function Select-File([string]$Title, [string]$Filter) {
    $d = New-Object Microsoft.Win32.OpenFileDialog
    $d.Title = $Title; $d.Filter = $Filter; $d.CheckFileExists = $true
    if ($d.ShowDialog($script:Window)) { return $d.FileName }
    return $null
}

function Get-FontFamilyName([string]$Folder) {
    <# The family name of the first font in a folder, as Windows Terminal wants it in "font face":
       the typographic family (the same for every weight, such as "CaskaydiaCove Nerd Font"), not the
       Win32 family, which carries the weight for light or semi-bold files ("CaskaydiaCove NF ExtraLight"). #>
    $us = [Globalization.CultureInfo]::GetCultureInfo('en-US')
    foreach ($f in (Get-TmFontFile $Folder)) {
        try {
            $gt = New-Object Windows.Media.GlyphTypeface ([Uri]$f.FullName)
            $fam = $gt.FamilyNames[$us]
            if (-not $fam) { $fam = @($gt.FamilyNames.Values)[0] }
            if (-not $fam) { $fam = $gt.Win32FamilyNames[$us] }
            if ($fam) { return $fam }
        } catch { Write-Verbose "Not a font: $($f.Name)" }
    }
    return ''
}

function Build-Steps {
    $ui = $script:UI
    $ui.StepList.Children.Clear()
    $script:Cards = @{}
    $num = 0
    foreach ($step in $script:Steps) {
        $num++
        $card = New-Object Windows.Controls.Border; $card.Style = $script:Window.FindResource('Card'); $card.Margin = '0,0,0,10'; $card.Padding = '16,14'
        $dock = New-Object Windows.Controls.DockPanel; $card.Child = $dock
        $tick = New-Object Windows.Controls.CheckBox; $tick.VerticalAlignment = 'Top'; $tick.Margin = '0,5,12,0'; $tick.ToolTip = 'Tick to include this step in Apply ticked'
        $tick.Add_Click({ Update-Summary })
        [Windows.Controls.DockPanel]::SetDock($tick, 'Left'); [void]$dock.Children.Add($tick)
        $circle = New-Object Windows.Controls.Border; $circle.Width = 30; $circle.Height = 30; $circle.CornerRadius = '15'; $circle.Background = Get-Brush 'Band'; $circle.VerticalAlignment = 'Top'; $circle.Margin = '0,0,14,0'
        $nt = New-Object Windows.Controls.TextBlock; $nt.Text = "$num"; $nt.FontWeight = 'SemiBold'; $nt.Foreground = Get-Brush 'Accent'; $nt.HorizontalAlignment = 'Center'; $nt.VerticalAlignment = 'Center'
        $circle.Child = $nt
        [Windows.Controls.DockPanel]::SetDock($circle, 'Left'); [void]$dock.Children.Add($circle)
        $pill = New-Pill
        [Windows.Controls.DockPanel]::SetDock($pill, 'Right'); [void]$dock.Children.Add($pill)
        $p = New-Object Windows.Controls.StackPanel; [void]$dock.Children.Add($p)
        [void](Add-Line $p $step.Title 'Ink' 16 'SemiBold' '0,3,0,0')
        [void](Add-Line $p $step.What 'Soft' 13.5)
        $note = Add-Line $p '' 'Ink' 13.5 'SemiBold' '0,6,0,0'
        switch ($step.Id) {
            'look' {
                $row = New-Object Windows.Controls.DockPanel; $row.Margin = '0,10,0,0'
                $lab = New-Object Windows.Controls.TextBlock; $lab.Text = 'Starship preset'; $lab.Foreground = Get-Brush 'Soft'; $lab.VerticalAlignment = 'Center'; $lab.Width = 190; $lab.Margin = '0,0,10,0'
                [Windows.Controls.DockPanel]::SetDock($lab, 'Left'); [void]$row.Children.Add($lab)
                $cmb = New-Object Windows.Controls.ComboBox; $cmb.Width = 260; $cmb.HorizontalAlignment = 'Left'
                foreach ($k in $script:Presets.Keys) { $it = New-Object Windows.Controls.ComboBoxItem; $it.Content = $script:Presets[$k]; $it.Tag = $k; [void]$cmb.Items.Add($it) }
                $cmb.SelectedIndex = [Math]::Max(0, @($script:Presets.Keys).IndexOf((Get-Option).Preset))
                $cmb.Add_SelectionChanged({ param($s, $e) $script:Settings.Preset = $s.SelectedItem.Tag; Save-AppSetting })
                [void]$row.Children.Add($cmb); [void]$p.Children.Add($row)
                $ui.CmbPreset = $cmb
                $link = New-Object Windows.Controls.TextBlock; $link.Margin = '200,4,0,0'; $link.FontSize = 12.5
                $h = New-Object Windows.Documents.Hyperlink (New-Object Windows.Documents.Run 'See what the presets look like'); $h.Foreground = Get-Brush 'Accent'
                $h.NavigateUri = [Uri]'https://starship.rs/presets/'
                $h.Add_RequestNavigate({ param($s, $e) Start-Process $e.Uri.AbsoluteUri; $e.Handled = $true })
                [void]$link.Inlines.Add($h); [void]$p.Children.Add($link)
                [void]$p.Children.Add((New-FileChooser 'or use my own starship.toml' 'CustomToml' 'Choose...' {
                            $f = Select-File 'Choose your starship.toml' 'Starship settings (*.toml)|*.toml|All files (*.*)|*.*'
                            if ($f) { $this.Tag.Text = $f }
                        }))
            }
            'font' {
                $row = New-Object Windows.Controls.DockPanel; $row.Margin = '0,10,0,0'
                $lab = New-Object Windows.Controls.TextBlock; $lab.Text = 'Nerd Font'; $lab.Foreground = Get-Brush 'Soft'; $lab.VerticalAlignment = 'Center'; $lab.Width = 190; $lab.Margin = '0,0,10,0'
                [Windows.Controls.DockPanel]::SetDock($lab, 'Left'); [void]$row.Children.Add($lab)
                $cmb = New-Object Windows.Controls.ComboBox; $cmb.Width = 260; $cmb.HorizontalAlignment = 'Left'
                foreach ($f in $script:NerdFonts) { $it = New-Object Windows.Controls.ComboBoxItem; $it.Content = $f.Name; $it.Tag = $f.Name; [void]$cmb.Items.Add($it) }
                $cmb.SelectedIndex = [Math]::Max(0, @($script:NerdFonts | ForEach-Object { $_.Name }).IndexOf((Get-Option).FontName))
                $cmb.Add_SelectionChanged({ param($s, $e) $script:Settings.Font = $s.SelectedItem.Tag; Save-AppSetting; Update-LocalStatus })
                [void]$row.Children.Add($cmb); [void]$p.Children.Add($row)
                $ui.CmbFont = $cmb
                [void]$p.Children.Add((New-FileChooser 'or install fonts from a folder' 'FontFolder' 'Choose folder...' {
                            $d = New-Object HomeTools.FolderDialog
                            $d.Description = 'Choose the folder with your font files (.ttf or .otf)'
                            if ($this.Tag.Text) { $d.SelectedPath = $this.Tag.Text }
                            if ($d.ShowDialog($script:Window) -eq 'OK') {
                                $fam = Get-FontFamilyName $d.SelectedPath
                                if (-not $fam) { [void](Show-AppMessage "There are no .ttf or .otf font files in that folder."); return }
                                $script:Settings.FontFolderFamily = $fam; Save-AppSetting
                                $this.Tag.Text = $d.SelectedPath
                            }
                            $d.Dispose()
                        }))
            }
            'settings' {
                $opts = New-Object Windows.Controls.WrapPanel; $opts.Margin = '0,8,0,0'
                $ui.SetChecks = @{}
                foreach ($o in @(@('SetFace', 'Use the Nerd Font from step 9'), @('SetOpacity', 'See-through background (70%)'), @('SetDefault', 'Open PowerShell 7 in new tabs'),
                        @('SetCopy', 'Ctrl+C copies and Ctrl+V pastes'), @('SetHide', 'Hide Windows PowerShell 5.1 and Azure Cloud Shell from the tab menu'))) {
                    $c = New-Object Windows.Controls.CheckBox; $c.Content = $o[1]; $c.Tag = $o[0]; $c.Margin = '0,6,22,0'; $c.IsChecked = $script:Settings[$o[0]] -eq '1'
                    $c.Add_Click({ param($s, $e) $script:Settings[$s.Tag] = $(if ($s.IsChecked) { '1' } else { '0' }); Save-AppSetting; Update-LocalStatus })
                    [void]$opts.Children.Add($c); $ui.SetChecks[$o[0]] = $c
                }
                [void]$p.Children.Add($opts)
                [void]$p.Children.Add((New-FileChooser 'or use my own settings.json' 'CustomSettings' 'Choose...' {
                            $f = Select-File 'Choose your Windows Terminal settings.json' 'Terminal settings (*.json)|*.json|All files (*.*)|*.*'
                            if ($f) { $this.Tag.Text = $f }
                        }))
                $where = Add-Line $p '' 'Soft' 12.5 'Normal' '0,8,0,0'
                $ui.TxtWtPath = $where
            }
        }
        [void]$ui.StepList.Children.Add($card)
        $script:Cards[$step.Id] = @{ Tick = $tick; Pill = $pill; Note = $note; Num = $num; Step = $step; State = '' }
    }
    Update-OptionState
}

function Update-OptionState {
    <# A file of your own takes over from the app's choices in that step, so those are greyed out. #>
    $ui = $script:UI
    if ($ui.CmbPreset) { $ui.CmbPreset.IsEnabled = -not $script:Settings.CustomToml }
    if ($ui.CmbFont) { $ui.CmbFont.IsEnabled = -not $script:Settings.FontFolder }
    if ($ui.SetChecks) { foreach ($c in $ui.SetChecks.Values) { $c.IsEnabled = -not $script:Settings.CustomSettings } }
    if ($ui.TxtWtPath) { $ui.TxtWtPath.Text = "Terminal's settings file: $((Get-TmPlace).WtSettings)" }
}

function Set-StepStatus([string]$Id, $Status, [bool]$Checking = $false) {
    $c = $script:Cards[$Id]; if (-not $c) { return }
    $c.State = $Status.State
    $tone = switch ($Status.State) { 'Done' { 'Good' } 'Update' { 'Warn' } default { 'Warn' } }
    $text = switch ($Status.State) { 'Done' { 'Done' } 'Update' { 'Needs update' } default { 'Not done' } }
    if ($Checking) { $tone = 'Soft'; $text = 'Checking...' }
    $c.Pill.Background = Get-Brush 'Band'
    $c.Pill.Child.Text = $text; $c.Pill.Child.Foreground = Get-Brush $tone
    $c.Note.Text = $Status.Note
    $c.Note.Foreground = Get-Brush $(if ($Status.State -eq 'Done') { 'Soft' } else { 'Ink' })
    $c.Note.FontWeight = $(if ($Status.State -eq 'Done') { 'Normal' } else { 'SemiBold' })
}

function Update-LocalStatus([switch]$SetTicks) {
    <# Every step's status from what's on this PC (quick: no winget). #>
    if (-not $script:Cards) { return }
    $opt = Get-Option
    foreach ($s in $script:Steps) {
        try { $st = Get-TmStatus $s.Id $opt } catch { $st = [pscustomobject]@{ State = 'NotDone'; Note = "Couldn't check: $($_.Exception.Message)" } }
        Set-StepStatus $s.Id $st
        if ($SetTicks) { $script:Cards[$s.Id].Tick.IsChecked = $st.State -ne 'Done' }
    }
    Update-OptionState
    Update-Summary
}

function Update-Summary {
    $cards = @($script:Steps | ForEach-Object { $script:Cards[$_.Id] })
    $done = @($cards | Where-Object { $_.State -eq 'Done' }).Count
    $ticked = @($cards | Where-Object { $_.Tick.IsChecked }).Count
    $ui = $script:UI
    $ui.TxtSummary.Text = if ($done -eq $cards.Count) { 'All 11 steps are done' } else { "$done of 11 steps done" }
    if (-not $script:Sync.Busy) {
        $ui.TxtSub.Text = if ($ticked) { "$ticked ticked. Apply ticked does them, after backing up your Terminal settings, profile and Starship look." } else { 'Tick the steps you want, or press Apply all to do everything that isn''t done.' }
        $ui.BtnApply.IsEnabled = [bool]$ticked
    }
}

#region WORK
# ---------------------------------------------------------------------------
#  Slow work (winget, downloads) runs in a second PowerShell, so the window keeps
#  working. It reports through $script:Sync; a timer shows the progress.
# ---------------------------------------------------------------------------
$script:Sync = [hashtable]::Synchronized(@{ Busy = $false })
$script:LogShown = 0

function Start-Work([scriptblock]$Work, [object[]]$Arguments, [scriptblock]$Finished) {
    $s = $script:Sync
    $s.Busy = $true; $s.Text = 'Starting...'; $s.Error = $null
    if (-not $s.Log) { $s.Log = [Collections.ArrayList]::Synchronized((New-Object Collections.ArrayList)) }
    $s.Results = [hashtable]::Synchronized(@{})
    $iss = [Management.Automation.Runspaces.InitialSessionState]::CreateDefault()
    foreach ($fn in $script:EngineFunctions) {
        $iss.Commands.Add((New-Object Management.Automation.Runspaces.SessionStateFunctionEntry $fn, (Get-Command $fn -CommandType Function).Definition))
    }
    $rs = [runspacefactory]::CreateRunspace($iss); $rs.ApartmentState = 'STA'; $rs.Open()
    $ps = [powershell]::Create(); $ps.Runspace = $rs
    [void]$ps.AddScript($Work)
    [void]$ps.AddArgument($s)
    foreach ($a in $Arguments) { [void]$ps.AddArgument($a) }
    $script:Job = @{ PS = $ps; RS = $rs; Handle = $ps.BeginInvoke(); Finished = $Finished }
    Set-Busy $true
    $script:WorkTimer.Start()
}

function Watch-Work {
    $s = $script:Sync; $ui = $script:UI
    $ui.TxtWork.Text = [string]$s.Text
    Show-NewLog
    $j = $script:Job; if (-not $j) { $script:WorkTimer.Stop(); return }
    if (-not $j.Handle.IsCompleted) { return }
    $script:WorkTimer.Stop()
    try { [void]$j.PS.EndInvoke($j.Handle) } catch { $s.Error = $_.Exception.Message }
    if ($j.PS.Streams.Error.Count -and -not $s.Error) { $s.Error = [string]$j.PS.Streams.Error[0] }
    if ($s.Error) { [void]$s.Log.Add("Problem: $($s.Error)"); Write-AppLog "Work error: $($s.Error)" }
    $j.PS.Dispose(); $j.RS.Dispose()
    $script:Job = $null
    $s.Busy = $false
    Show-NewLog
    Set-Busy $false
    Invoke-Safely { & $j.Finished }
}

function Show-NewLog {
    $s = $script:Sync; if (-not $s.Log) { return }
    $n = $s.Log.Count
    if ($n -le $script:LogShown) { return }
    $new = for ($i = $script:LogShown; $i -lt $n; $i++) { [string]$s.Log[$i] }
    $script:LogShown = $n
    $box = $script:UI.TxtLog
    $box.AppendText((($new -join "`r`n") + "`r`n"))
    $box.ScrollToEnd()
    foreach ($l in $new) { Write-AppLog $l }
}

function Set-Busy([bool]$On) {
    $ui = $script:UI
    if ($On) { $ui.WorkArea.Visibility = 'Visible'; $ui.Bar.Visibility = 'Visible' } else { $ui.Bar.Visibility = 'Collapsed' }
    foreach ($n in 'BtnApply', 'BtnApplyAll', 'BtnCheck', 'BtnUndo', 'BtnTickAll', 'BtnTickNone') { $ui[$n].IsEnabled = -not $On }
    $ui.StepList.IsEnabled = -not $On
    if (-not $On) { Update-Summary }
}

function Start-OnlineCheck {
    <# Asks winget whether PowerShell, Terminal, winget and Starship have newer versions (steps 1 to 3). #>
    if ($script:Sync.Busy) { return }
    $ids = @('pwsh', 'terminal', 'starship') | Where-Object { $script:Cards[$_].State -eq 'Done' }
    if (-not $ids.Count -or -not (Find-TmTool 'winget')) { return }
    foreach ($id in $ids) { Set-StepStatus $id ([pscustomobject]@{ State = 'Done'; Note = $script:Cards[$id].Note.Text }) $true }
    $script:UI.TxtSub.Text = 'Asking winget whether there are newer versions...'
    $work = {
        param($Sync, [string[]]$Ids, $Opt)
        $Sync.Text = 'Asking winget whether there are newer versions...'
        foreach ($id in $Ids) { $Sync.Results[$id] = Get-TmStatus $id $Opt -Online }
    }
    Start-Work $work @([string[]]$ids, (Get-Option)) {
        foreach ($id in $script:Sync.Results.Keys) {
            $st = $script:Sync.Results[$id]
            Set-StepStatus $id $st
            if ($st.State -eq 'Update') { $script:Cards[$id].Tick.IsChecked = $true }
        }
        $script:UI.WorkArea.Visibility = $(if ($script:KeepLog) { 'Visible' } else { 'Collapsed' })
        Update-Summary
    }
}

function Start-Check {
    if ($script:Sync.Busy) { return }
    Update-LocalStatus -SetTicks
    Start-OnlineCheck
}

function Start-Apply([string[]]$Ids, [switch]$All) {
    if ($script:Sync.Busy) { return }
    $Ids = @($script:Steps | ForEach-Object { $_.Id } | Where-Object { $Ids -contains $_ })
    if (-not $Ids.Count) { [void](Show-AppMessage $(if ($All) { 'Every step is done already. To do one again, tick it and press Apply ticked.' } else { 'Tick at least one step first.' })); return }
    $names = $Ids | ForEach-Object { "   $($script:Cards[$_].Num). $($script:Cards[$_].Step.Title)" }
    $q = "Do $(if ($Ids.Count -eq 1) { 'this step' } else { "these $($Ids.Count) steps" })?`n`n$($names -join "`n")"
    if (@($Ids | Where-Object { $_ -ne 'restart' }).Count) { $q += "`n`nYour Terminal settings, PowerShell profile and Starship look are backed up first." } else { $q += "`n`nNothing is changed except restarting Terminal." }
    if (@($Ids | Where-Object { @('pwsh', 'terminal', 'starship') -contains $_ }).Count) { $q += ' Installing may show a Windows permission prompt.' }
    if (-not (Show-AppMessage $q -YesText 'Go ahead' -NoText 'Cancel')) { return }
    $script:KeepLog = $true
    $ui = $script:UI
    $ui.TxtLog.Clear(); $script:LogShown = 0
    if ($script:Sync.Log) { $script:Sync.Log.Clear() }
    $work = @($Ids | Where-Object { $_ -ne 'restart' })
    $script:RestartAfter = $Ids -contains 'restart'
    if (-not $work.Count) { Complete-Apply @(); return }
    $backup = New-Backup ("Before: " + (($work | ForEach-Object { $script:Cards[$_].Step.Title }) -join ', '))
    $titles = @{}; foreach ($id in $work) { $titles[$id] = "Step $($script:Cards[$id].Num): $($script:Cards[$id].Step.Title)" }
    $job = {
        param($Sync, [string[]]$Ids, $Titles, $Opt, [string]$Backup)
        [void]$Sync.Log.Add("Backed up to $Backup")
        $n = 0
        foreach ($id in $Ids) {
            $n++
            $Sync.Text = "$($Titles[$id])  ($n of $($Ids.Count))"
            [void]$Sync.Log.Add('')
            [void]$Sync.Log.Add($Titles[$id])
            try { Invoke-TmStep $id $Opt $Sync; $Sync.Results[$id] = 'ok'; [void]$Sync.Log.Add('   done') }
            catch { $Sync.Results[$id] = $_.Exception.Message; [void]$Sync.Log.Add("   didn't work: $($_.Exception.Message)") }
        }
        $Sync.Text = 'Finished.'
    }
    Start-Work $job @([string[]]$work, $titles, (Get-Option), $backup) { Complete-Apply $script:Sync.Results }
}

function Complete-Apply($Results) {
    $ok = @(); $bad = @()
    if ($Results) { foreach ($id in ($script:Steps | ForEach-Object { $_.Id })) { if ($Results.ContainsKey($id)) { if ($Results[$id] -eq 'ok') { $ok += $id } else { $bad += $id } } } }
    if ($ok.Count) { $script:Settings.LastChange = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss', $script:Inv); Save-AppSetting }
    Update-LocalStatus -SetTicks
    $restarted = ''
    if ($script:RestartAfter) { $restarted = Invoke-Restart; Update-LocalStatus -SetTicks }
    $msg = @()
    if ($ok.Count) { $msg += "Done: $($ok.Count) step$(if ($ok.Count -ne 1) { 's' })." }
    foreach ($id in $bad) { $msg += "Step $($script:Cards[$id].Num), $($script:Cards[$id].Step.Title), didn't work: $($Results[$id])" }
    if ($restarted) { $msg += $restarted }
    if ($ok.Count -and -not $script:RestartAfter -and $script:Cards['restart'].State -ne 'Done') { $msg += 'Restart Windows Terminal (step 11) so it picks up the changes.' }
    $script:UI.TxtWork.Text = if ($bad.Count) { 'Finished, with problems: see below.' } else { 'Finished.' }
    if ($msg.Count) { [void](Show-AppMessage ($msg -join "`n`n")) }
    Start-OnlineCheck
}

function Invoke-Restart {
    <# Step 11: closes Windows Terminal (after asking) and opens it again. Returns what happened, in words. #>
    $name = if ($env:TM_WT_PROCESS) { $env:TM_WT_PROCESS } else { 'WindowsTerminal' }
    $wt = Find-TmTool 'wt'
    if (-not $wt) { return "Windows Terminal can't be found, so it wasn't restarted." }
    $open = @(Get-Process -Name $name -ErrorAction SilentlyContinue)
    if ($open.Count) {
        if (-not (Show-AppMessage "Close Windows Terminal and open it again?`n`nAnything running in Terminal stops, so finish what you're doing in it first." -YesText 'Restart it' -NoText 'Not now')) { return 'Windows Terminal was left open: restart it yourself when you''re ready.' }
        foreach ($p in $open) { try { [void]$p.CloseMainWindow() } catch { Write-AppLog "Couldn't close Terminal: $($_.Exception.Message)" } }
        $until = (Get-Date).AddSeconds(10)
        while ((Get-Date) -lt $until -and @(Get-Process -Name $name -ErrorAction SilentlyContinue).Count) {
            [void]$script:Window.Dispatcher.Invoke([Action] {}, [Windows.Threading.DispatcherPriority]::Background)
            Start-Sleep -Milliseconds 200
        }
        if (@(Get-Process -Name $name -ErrorAction SilentlyContinue).Count) { return 'Windows Terminal is still open (it may be asking you something). Close it, then open it again.' }
    }
    if ($wt -like '*.cmd') { Start-Process -FilePath $env:ComSpec -ArgumentList @('/d', '/c', "`"$wt`"") -WindowStyle Hidden } else { Start-Process -FilePath $wt }
    Write-AppLog 'Restarted Windows Terminal'
    return 'Windows Terminal was restarted.'
}
#endregion WORK
#endregion WINDOW

# ---------------------------------------------------------------------------
#  Start
# ---------------------------------------------------------------------------
try {
    foreach ($k in @{ Preset = 'gruvbox-rainbow'; Font = $script:NerdFonts[0].Name; SetFace = '1'; SetOpacity = '1'; SetDefault = '1'; SetCopy = '1'; SetHide = '1' }.GetEnumerator()) {
        if (-not $script:Settings[$k.Key]) { $script:Settings[$k.Key] = $k.Value }
    }
    $window = New-XamlWindow $mainXaml
    $script:Window = $window
    $window.Title = "$script:AppName v$script:AppVersion"
    $window.Icon = Get-AssetImage 'Terminal-Makeover.ico'
    Set-TitleBar $window
    $ui = @{}
    foreach ($n in 'Logo', 'BtnApply', 'BtnApplyAll', 'BtnCheck', 'BtnUndo', 'BtnHelp', 'BtnAbout', 'TxtSummary', 'TxtSub', 'CmbLook', 'BtnTickAll', 'BtnTickNone', 'BtnLog',
        'WorkArea', 'BtnHideLog', 'TxtWork', 'Bar', 'TxtLog', 'Scroller', 'StepList', 'TxtFooter') { $ui[$n] = $window.FindName($n) }
    $script:UI = $ui
    $ui.Logo.Source = Get-AssetImage 'Terminal-Makeover.png'
    $ui.TxtFooter.Text = 'Everything here is free: winget comes with Windows, Starship and the Nerd Fonts are open source, and Terminal-Icons comes from the PowerShell Gallery. Not made by or linked to Microsoft, Starship or Nerd Fonts.'
    Build-Steps
    $ui.CmbLook.SelectedIndex = switch ($script:Settings.Look) { 'Light' { 0 } 'Dark' { 1 } default { 2 } }
    $ui.CmbLook.Add_SelectionChanged({
            $script:Settings.Look = @('Light', 'Dark', 'System')[$ui.CmbLook.SelectedIndex]; Save-AppSetting
            $ui.TxtSub.Text = 'The new look is used the next time the app starts.'
        })
    $script:WorkTimer = New-Object Windows.Threading.DispatcherTimer
    $script:WorkTimer.Interval = [TimeSpan]::FromMilliseconds(300)
    $script:WorkTimer.Add_Tick({ Watch-Work })
    $ui.BtnApply.Add_Click({ Invoke-Safely { Start-Apply @($script:Steps | Where-Object { $script:Cards[$_.Id].Tick.IsChecked } | ForEach-Object { $_.Id }) } })
    $ui.BtnApplyAll.Add_Click({ Invoke-Safely { Start-Apply @($script:Steps | Where-Object { $script:Cards[$_.Id].State -ne 'Done' } | ForEach-Object { $_.Id }) -All } })
    $ui.BtnCheck.Add_Click({ Invoke-Safely { Start-Check } })
    $ui.BtnUndo.Add_Click({ Invoke-Safely { Show-Undo } })
    $ui.BtnTickAll.Add_Click({ foreach ($c in $script:Cards.Values) { $c.Tick.IsChecked = $true }; Update-Summary })
    $ui.BtnTickNone.Add_Click({ foreach ($c in $script:Cards.Values) { $c.Tick.IsChecked = $false }; Update-Summary })
    $ui.BtnLog.Add_Click({ $script:KeepLog = $true; $ui.WorkArea.Visibility = 'Visible'; if (-not $script:Sync.Busy -and -not $ui.TxtWork.Text) { $ui.TxtWork.Text = 'Nothing has been done yet.' } })
    $ui.BtnHideLog.Add_Click({ $script:KeepLog = $false; if (-not $script:Sync.Busy) { $ui.WorkArea.Visibility = 'Collapsed' } })
    $ui.BtnHelp.Add_Click({ Show-Help })
    $ui.BtnAbout.Add_Click({ Show-About $window })
    $window.Add_PreviewKeyDown({ param($s, $e) if ($e.Key -eq 'F1') { $e.Handled = $true; Show-Help } elseif ($e.Key -eq 'F5') { $e.Handled = $true; Invoke-Safely { Start-Check } } })
    $window.Add_Closing({ param($s, $e)
            if ($script:Sync.Busy -and $script:Job -and -not (Show-AppMessage 'Still working. Close anyway? The step that is running may be left half done.' -YesText 'Close' -NoText 'Keep working')) { $e.Cancel = $true }
        })
    $window.Add_ContentRendered({
            Invoke-Safely { Start-Check }
            if ($env:TM_TEST_HOOK) { Invoke-Safely { . $env:TM_TEST_HOOK } }
        })
    Write-AppLog "Started v$script:AppVersion from $script:ProgramDir"
    [void]$window.ShowDialog()
    # Closed while a step was still running: end here, rather than wait for it (winget carries on by itself).
    if ($script:Job) { Write-AppLog 'Closed while working'; [Environment]::Exit(0) }
} catch {
    $inner = $_.Exception.InnerException
    $where = if ($inner -and $inner.ErrorRecord) { $inner.ErrorRecord.InvocationInfo.PositionMessage + ' ' + $inner.ErrorRecord.ScriptStackTrace } else { $_.InvocationInfo.PositionMessage }
    Write-AppLog "Error: $($_.Exception.Message) $where"
    [void][Windows.MessageBox]::Show("$script:AppName couldn't start:`n`n$($_.Exception.Message)`n`nDetails are in $script:LogPath", $script:AppName, 'OK', 'Error')
    exit 1
}
