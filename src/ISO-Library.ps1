<#
.SYNOPSIS
    ISO Library - Keep track of your ISO and disc image files: labels, fingerprints, duplicates, mount, write to USB.

.DESCRIPTION
    PowerShell/WPF tool for cataloguing ISO and disc image files.

    Project layout (house style):
        <project>\Source\               the git repo (this script is in Source\src\)
        <project>\Source\assets\        icon (.ico) and logo (.png)
        <project>\Builds\               "ISO Library v<version>\" release folders, their zips and
                                        "ISO Library.lnk", made by Build.cmd (no exe)
    Settings and data: %APPDATA%\ISO Library

.NOTES
    Author:    Jason Rhodes
    Copyright: (c) 2026 Jason Rhodes - MIT licence (see LICENSE)
    Version:   see $script:AppVersion below and CHANGELOG.md
    Runs in Windows PowerShell 5.1 on an STA thread (WPF needs it).
#>

#Requires -Version 5.1

$ErrorActionPreference = 'Stop'

# The version lives here and in CHANGELOG.md; Build.cmd stops if they disagree.
# Two-digit minor: 1.00, 1.01 ... 1.10. The release folder is "ISO Library v<version>".
$script:AppName     = 'ISO Library'
$script:AppVersion  = '1.07'
$script:Description = 'PowerShell/WPF tool for cataloguing ISO and disc image files'
$script:Copyright   = 'Copyright (c) 2026 Jason Rhodes'
$script:RepoUrl     = 'https://github.com/jason4bury/ISO-Library'
$script:IsPrivate   = $false   # private tools keep their data in <project>\Data, inside the vault
$script:AppId       = 'jason4bury.ISO-Library'   # taskbar ID; the shortcut made by New-ISOLibraryShortcut.ps1 uses the same one

# ---------------------------------------------------------------------------
#  Where is everything? No exe: this script runs from Source\src\ (while
#  developing) or from a release folder, Builds\ISO Library v<version>\ (or
#  wherever the release zip was unpacked), with assets\ beside it.
# ---------------------------------------------------------------------------
# WPF needs an STA thread. Started any other way, restart in Windows PowerShell with -STA.
if ([Threading.Thread]::CurrentThread.GetApartmentState() -ne 'STA') {
    $ps = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    Start-Process -FilePath $ps -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-STA', '-WindowStyle', 'Hidden', '-File', "`"$PSCommandPath`"")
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
    <# Public tools: %APPDATA%\<App Name>. Private tools: <project>\Data, beside Source\ and
       Builds\, so nothing is written to the unencrypted drive. Never inside Source\ (keeps
       personal data out of git) or a release folder (each version has its own, so data kept
       there would be left behind by the next version). #>
    if (-not $script:IsPrivate) { return (Join-Path $env:APPDATA $script:AppName) }
    $up = Split-Path -Parent $script:ProgramDir
    # Source\src\<script> or Builds\<App> v<x.yy>\<script>: <project> is two levels up.
    if (@('Source', 'Builds') -contains (Split-Path -Leaf $up)) { return (Join-Path (Split-Path -Parent $up) 'Data') }
    return (Join-Path $script:ProgramDir 'Data')   # an unpacked release zip somewhere else
}
$script:DataDir      = Get-DataDir
$script:SettingsPath = Join-Path $script:DataDir 'settings.json'
$script:LogPath      = Join-Path $script:DataDir "$($script:AppName).log"
if (-not (Test-Path -LiteralPath $script:DataDir)) { New-Item -ItemType Directory -Path $script:DataDir -Force | Out-Null }


Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase, System.Windows.Forms, Microsoft.VisualBasic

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
    <# A frozen BitmapImage for a WPF Image or window Icon, or $null if the asset is missing. #>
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
        Look = 'Light'
        Folders = @()            # folders of disc images
        RufusPath = ''           # rufus.exe, once found or picked
        Window = ''              # where the window was last: left,top,width,height,maximised
    }
    if (Test-Path -LiteralPath $script:SettingsPath) {
        try {
            $j = Get-Content -LiteralPath $script:SettingsPath -Raw -Encoding UTF8 | ConvertFrom-Json
            foreach ($p in $j.PSObject.Properties) {
                if (-not $s.Contains($p.Name)) { continue }
                if ($p.Name -eq 'Folders') { $s.Folders = @($p.Value | ForEach-Object { $_ } | Where-Object { $_ } | ForEach-Object { [string]$_ }) }
                else { $s[$p.Name] = [string]$p.Value }
            }
        } catch { Write-AppLog "settings.json couldn't be read: $($_.Exception.Message)" }
    }
    return $s
}

function Save-AppSetting {
    # Folders is always written as a list (one folder must not turn into a plain string).
    $o = [pscustomobject]@{ Look = $script:Settings.Look; Folders = [object[]]@($script:Settings.Folders | Where-Object { $_ }); RufusPath = $script:Settings.RufusPath; Window = $script:Settings.Window }
    try { ConvertTo-Json -InputObject $o -Depth 4 | Set-Content -LiteralPath $script:SettingsPath -Encoding UTF8 }
    catch { Write-AppLog "settings.json couldn't be saved: $($_.Exception.Message)" }
}
# ---------------------------------------------------------------------------
#  Look: Light, Dark or System (follow Windows). Used from the next start.
# ---------------------------------------------------------------------------
$script:Settings = Get-AppSetting
function Test-DarkLook {
    switch ($script:Settings.Look) {
        'Dark' { return $true }
        'System' {
            try { return ([int](Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize' -Name AppsUseLightTheme -ErrorAction Stop).AppsUseLightTheme -eq 0) }
            catch { return $false }  # no Windows look setting saved: use the light look
        }
        default { return $false }
    }
}
$script:Dark = Test-DarkLook
$script:Palette = if ($script:Dark) {
    @{ Page = '#111619'; Card = '#182024'; Line = '#2A363C'; ScrollThumb = '#2A363C'; Ink = '#E4ECEF'; Soft = '#97A7AE'; Accent = '#3B8FD1'; AccentInk = '#FFFFFF'
       Field = '#0F1416'; Hover = '#202B30'; Select = '#1D3A52'; Good = '#4CC38A'; Warn = '#E8A93E'; Bad = '#F07178'; Gold = '#F2B33D'; Band = '#151C1F' }
} else {
    @{ Page = '#F3F6F8'; Card = '#FFFFFF'; Line = '#D7DFE4'; ScrollThumb = '#818D95'; Ink = '#1A2329'; Soft = '#56656E'; Accent = '#1F68A8'; AccentInk = '#FFFFFF'
       Field = '#FFFFFF'; Hover = '#ECF3F8'; Select = '#D6E6F4'; Good = '#1E8A57'; Warn = '#9A5B00'; Bad = '#B3261E'; Gold = '#B7791F'; Band = '#E9EFF3' }
}
$script:BrushConv = New-Object Windows.Media.BrushConverter
function Get-Brush([string]$Key) { return $script:BrushConv.ConvertFromString($script:Palette[$Key]) }

function Set-TitleBar([Windows.Window]$Window) {
    <# A dark title bar in the dark look (Windows 10 20H1 and later; older Windows ignores it). #>
    if (-not $script:Dark) { return }
    try {
        if (-not ('IsoDwm' -as [type])) { Add-Type -Namespace '' -Name 'IsoDwm' -MemberDefinition '[DllImport("dwmapi.dll")] public static extern int DwmSetWindowAttribute(System.IntPtr h, int a, ref int v, int s);' }
        $h = (New-Object Windows.Interop.WindowInteropHelper $Window).EnsureHandle()
        $on = 1; [void][IsoDwm]::DwmSetWindowAttribute($h, 20, [ref]$on, 4)
    } catch { Write-Verbose 'no dark title bar' }
}

function Expand-Xaml([string]$Xaml) {
    <# Puts the look's colours into a window's XAML ({Page}, {Ink} ...). #>
    foreach ($k in $script:Palette.Keys) { $Xaml = $Xaml.Replace("{$k}", $script:Palette[$k]) }
    return $Xaml
}

function New-XamlWindow {
    param([Parameter(Mandatory)][string]$Xaml, [Windows.Window]$Owner)
    $w = [Windows.Markup.XamlReader]::Load((New-Object System.Xml.XmlNodeReader ([xml](Expand-Xaml $Xaml))))
    if ($Owner) { $w.Owner = $Owner; $w.Icon = $Owner.Icon }
    $w.Add_SourceInitialized({ Set-TitleBar $this })
    return $w
}

# Shared styles: rounded buttons (normal and accent), slim scroll bars, text boxes, tick boxes,
# drop-down lists and list rows.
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
    <TextBox x:Name="MsgInput" Height="34" Margin="0,12,0,0" Visibility="Collapsed"/>
    <StackPanel Orientation="Horizontal" HorizontalAlignment="Right" Margin="0,18,0,0">
      <Button x:Name="MsgYes" Style="{StaticResource Accent}" MinWidth="84" IsDefault="True"/>
      <Button x:Name="MsgNo" MinWidth="84" Margin="0" IsCancel="True"/>
    </StackPanel>
  </StackPanel>
</Window>
'@.Replace('STYLES', $script:Styles)

function Show-AppMessage {
    <# A message, or a question (with -NoText: $true for the first button). #>
    param([Parameter(Mandatory)][string]$Text, [string]$Title = $script:AppName, [string]$YesText = 'OK', [string]$NoText,
          [Windows.Window]$Owner = $script:Window)
    $w = New-XamlWindow $script:MessageXaml $Owner
    $w.Title = $Title
    $w.FindName('MsgText').Text = $Text
    $yes = $w.FindName('MsgYes'); $no = $w.FindName('MsgNo')
    $yes.Content = $YesText
    if ($NoText) { $no.Content = $NoText } else { $no.Visibility = 'Collapsed'; $yes.Margin = '0'; $yes.IsCancel = $true }
    $script:MsgAnswer = $false
    $yes.Add_Click({ $script:MsgAnswer = $true; $w.Close() })
    $no.Add_Click({ $w.Close() })
    [void]$w.ShowDialog()
    return $script:MsgAnswer
}

function Read-AppText {
    <# Asks for a line of text. Returns it, or $null when cancelled. #>
    param([string]$Text, [string]$Title = $script:AppName, [string]$Value = '', [string]$YesText = 'OK', [Windows.Window]$Owner = $script:Window)
    $w = New-XamlWindow $script:MessageXaml $Owner
    $w.Title = $Title
    $w.FindName('MsgText').Text = $Text
    $box = $w.FindName('MsgInput'); $box.Visibility = 'Visible'; $box.Text = $Value
    $yes = $w.FindName('MsgYes'); $no = $w.FindName('MsgNo')
    $yes.Content = $YesText; $no.Content = 'Cancel'
    $script:MsgAnswer = $null
    $yes.Add_Click({ $script:MsgAnswer = $box.Text; $w.Close() })
    $no.Add_Click({ $w.Close() })
    $w.Add_ContentRendered({ $box.Focus(); $box.SelectAll() })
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
        <TextBlock x:Name="AboutName" FontSize="20" FontWeight="SemiBold"/>
        <TextBlock x:Name="AboutVersion" Foreground="{Soft}"/>
      </StackPanel>
    </StackPanel>
    <TextBlock x:Name="AboutDescription" TextWrapping="Wrap" Margin="0,14,0,0"/>
    <TextBlock x:Name="AboutData" TextWrapping="Wrap" Margin="0,10,0,0" Foreground="{Soft}"/>
    <TextBlock Margin="0,10,0,0"><Hyperlink x:Name="AboutRepo" Foreground="{Accent}"><Run x:Name="AboutRepoText"/></Hyperlink></TextBlock>
    <TextBlock x:Name="AboutCopyright" Margin="0,4,0,0" Foreground="{Soft}"/>
    <Button x:Name="AboutClose" Content="Close" HorizontalAlignment="Right" MinWidth="80" Margin="0,16,0,0" IsDefault="True" IsCancel="True"/>
  </StackPanel>
</Window>
'@.Replace('STYLES', $script:Styles)

function Show-About {
    param([Windows.Window]$Owner)
    $w = New-XamlWindow $script:AboutXaml $Owner
    $w.Title = "About $script:AppName"
    $w.FindName('AboutLogo').Source       = Get-AssetImage 'ISO-Library.png'
    $w.FindName('AboutName').Text         = $script:AppName
    $w.FindName('AboutVersion').Text      = "Version $script:AppVersion"
    $w.FindName('AboutDescription').Text  = $script:Description
    $w.FindName('AboutData').Text         = "Settings and data: $script:DataDir"
    $w.FindName('AboutRepoText').Text     = $script:RepoUrl
    $w.FindName('AboutRepo').NavigateUri  = [Uri]$script:RepoUrl
    $w.FindName('AboutRepo').Add_RequestNavigate({ param($s, $e) Start-Process $e.Uri.AbsoluteUri; $e.Handled = $true })
    $w.FindName('AboutCopyright').Text    = "$script:Copyright  ·  MIT licence"
    $w.FindName('AboutClose').Add_Click({ [Windows.Window]::GetWindow($this).Close() })
    [void]$w.ShowDialog()
}
#endregion ABOUT-BOX


# ---------------------------------------------------------------------------
#  Help
# ---------------------------------------------------------------------------
$script:HelpText = @'
=== Getting started
## What it does
ISO Library keeps track of your ISO files and other disc images: Windows and Linux installers, rescue discs, copies of old CDs and DVDs, virtual hard disks. It lists them all in one place with their size, date and disc label, checks they aren't damaged, finds copies you have twice, and opens them: mounted as a drive, or written to a USB stick with Rufus.
## Folders
- Add folder... adds a folder of disc images (its folders inside are looked through too); Remove folder takes it off the list (the files aren't touched). A NAS share or a USB drive is fine.
- Look again reads the folders again after you've added or removed files.
- Found: .iso, .img, .vhd, .vhdx, .bin, .nrg, .mdf and .dmg files.

=== The list
## Tabs and sections
Each folder of images has a tab of its own, named after the folder (D:\ISO\Linux gives a Linux tab, with the folders inside Linux included). Inside a tab, each folder under the tab's folder gets a heading of its own (the Linux tab shows Arch, Debian, Fedora and so on), with any images straight in the tab's folder listed first, with no heading. All shows every image, under each tab's name and then its sections.
## Each image
Each image shows its name, size, date and the label written on the disc (such as CCCOMA_X64FRE_EN-GB_DV9 for a Windows 11 disc).
- Find shows only the images with all the words you type, in the name, label, folder or your note. Clear (or Esc) empties it.
- Sort puts them in order of name, size, date or folder.
- Pick an image to see everything about it on the right, and to write a note of your own (what it is, which PC it's for, a licence key's whereabouts). Notes are kept with the image.

=== Fingerprints
## Fingerprints
A fingerprint (SHA-256) is worked out from every byte of the file: if even one byte is damaged, the fingerprint is different.
- Fingerprint works it out for the picked image (Copy SHA-256 puts it on the clipboard).
- Fingerprint all does every image that hasn't got one yet (a bar shows how far it has got, and Stop ends it).
Big files take a while: a 5 GB image takes a minute or so from a fast drive, longer from a NAS.
## Checking a download
Websites that offer downloads usually give the fingerprint (SHA-256, SHA-1 or MD5). Check against... compares yours with one you paste in. If a checksum file sits beside the image (such as SHA256SUMS, or name.iso.sha256), it's checked against that automatically:
- "Matches" (green) means the file is exactly as it was published.
- "Doesn't match" (red) means it's damaged or not the same file.
## Copies
Two images with the same fingerprint are the same file twice, and are marked as copies, so you can delete one.

=== Opening
## Mounting
- Mount opens an image as a drive (ISO and IMG files; VHD and VHDX need administrator rights, so Windows may refuse).
- Open drive shows it in Explorer, and Eject puts it away again.
- Show in folder opens the folder the image is in.
## Write to USB
Write to USB opens Rufus with the image already picked, to make a bootable USB stick (if an older Rufus doesn't pick it, press SELECT and paste: the image's path is put on the clipboard). If Rufus isn't found, Find Rufus... picks rufus.exe, or Get Rufus opens its website (it's free).

=== More
## Look
The Look button switches between Light, Dark and the same as Windows, from the next start.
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
'@.Replace('STYLES', $script:Styles)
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

#region CORE
# ---------------------------------------------------------------------------
#  Disc images: the list rows, disc labels and fingerprints (C#)
# ---------------------------------------------------------------------------
if (-not ('IsoCore.Image' -as [type])) {
    Add-Type -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.ComponentModel;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Security.Cryptography;
using System.Text;
using System.Text.RegularExpressions;
using System.Threading;

namespace IsoCore {

public class Image : INotifyPropertyChanged {
    public event PropertyChangedEventHandler PropertyChanged;
    public void Raise(string n) { PropertyChangedEventHandler h = PropertyChanged; if (h != null) h(this, new PropertyChangedEventArgs(n)); }

    public string Path { get; set; }
    public string Name { get { return System.IO.Path.GetFileName(Path); } }
    public string Folder { get { return System.IO.Path.GetDirectoryName(Path); } }
    public string Kind { get { return System.IO.Path.GetExtension(Path).TrimStart('.').ToUpperInvariant(); } }
    /// <summary>The folder it's shown under: the added folder's name, then the folders inside it ("ISO \ Linux").</summary>
    public string Group { get; set; }
    /// <summary>Its heading inside the tab: the folder under the tab's folder ("" = straight in the tab's folder).</summary>
    public string Section { get; set; }
    public long Size { get; set; }
    public DateTime Modified { get; set; }
    public string Label { get; set; }
    public string SizeText { get { return Images.SizeText(Size); } }
    public string Info {
        get {
            string s = SizeText + "  ·  " + Modified.ToString("d MMM yyyy", CultureInfo.CurrentCulture) + "  ·  " + Kind;
            if (!string.IsNullOrEmpty(Label)) s += "  ·  " + Label;
            return s;
        }
    }

    string sha256, sha1, md5, note, check, checkTone, copyOf, mounted;
    public string Sha256 { get { return sha256; } set { sha256 = value; Raise("Sha256"); Raise("HashShort"); Raise("HasHash"); } }
    public string Sha1 { get { return sha1; } set { sha1 = value; Raise("Sha1"); } }
    public string Md5 { get { return md5; } set { md5 = value; Raise("Md5"); } }
    public bool HasHash { get { return !string.IsNullOrEmpty(sha256); } }
    public string HashShort { get { return HasHash ? "SHA-256 " + sha256.Substring(0, 12) + "..." : ""; } }
    public string Note { get { return note ?? ""; } set { note = value; Raise("Note"); Raise("HasNote"); } }
    public bool HasNote { get { return !string.IsNullOrWhiteSpace(note); } }
    /// <summary>What a checksum check said, and its colour (Good, Bad or Soft).</summary>
    public string Check { get { return check ?? ""; } set { check = value; Raise("Check"); Raise("Status"); } }
    public string CheckTone { get { return checkTone; } set { checkTone = value; Raise("CheckTone"); } }
    public string CopyOf { get { return copyOf ?? ""; } set { copyOf = value; Raise("CopyOf"); Raise("Status"); } }
    public string Mounted { get { return mounted ?? ""; } set { mounted = value; Raise("Mounted"); Raise("Status"); } }
    object statusBrush;
    public object StatusBrush { get { return statusBrush; } set { statusBrush = value; Raise("StatusBrush"); } }
    /// <summary>The short line on the right of the list.</summary>
    public string Status {
        get {
            List<string> p = new List<string>();
            if (!string.IsNullOrEmpty(mounted)) p.Add("Mounted as " + mounted);
            if (!string.IsNullOrEmpty(check)) p.Add(check);
            if (!string.IsNullOrEmpty(copyOf)) p.Add(copyOf);
            return string.Join("  ·  ", p);
        }
    }
}

public static class Images {
    public static readonly string[] Extensions = { ".iso", ".img", ".vhd", ".vhdx", ".bin", ".nrg", ".mdf", ".dmg" };

    public static string SizeText(long b) {
        if (b >= 1L << 30) return (b / (double)(1L << 30)).ToString("0.0", CultureInfo.CurrentCulture) + " GB";
        if (b >= 1L << 20) return (b / (double)(1L << 20)).ToString("0", CultureInfo.CurrentCulture) + " MB";
        return Math.Max(1, b / 1024).ToString(CultureInfo.CurrentCulture) + " KB";
    }

    /// <summary>The label written on an ISO 9660 disc (Joliet's when there is one), or "".</summary>
    public static string ReadLabel(string path) {
        try {
            using (FileStream fs = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite)) {
                string plain = "", joliet = "";
                byte[] d = new byte[2048];
                for (int sector = 16; sector < 32; sector++) {
                    fs.Position = (long)sector * 2048;
                    if (fs.Read(d, 0, 2048) < 2048) break;
                    if (Encoding.ASCII.GetString(d, 1, 5) != "CD001") break;
                    if (d[0] == 255) break;
                    if (d[0] == 1) plain = Encoding.ASCII.GetString(d, 40, 32).Trim(' ', '\0');
                    if (d[0] == 2 && d[88] == 0x25 && d[89] == 0x2F) joliet = Encoding.BigEndianUnicode.GetString(d, 40, 32).Trim(' ', '\0');
                }
                if (joliet.Length > 0) return joliet;
                if (plain.Length > 0) return plain;
                return UdfLabel(fs);
            }
        } catch { return ""; }
    }

    /// <summary>The label of a UDF-only disc: the Anchor at sector 256 points to the volume descriptors,
    /// whose Primary Volume Descriptor (tag 1) holds the volume name.</summary>
    static string UdfLabel(FileStream fs) {
        byte[] d = new byte[2048];
        fs.Position = 256L * 2048;
        if (fs.Read(d, 0, 2048) < 2048 || BitConverter.ToUInt16(d, 0) != 2) return "";
        uint len = BitConverter.ToUInt32(d, 16), loc = BitConverter.ToUInt32(d, 20);
        for (uint i = 0; i < Math.Min(len / 2048, 64); i++) {
            fs.Position = ((long)loc + i) * 2048;
            if (fs.Read(d, 0, 2048) < 2048) break;
            ushort tag = BitConverter.ToUInt16(d, 0);
            if (tag == 8) break;   // end of the descriptors
            if (tag != 1) continue;
            int comp = d[24], n = d[24 + 31];
            if (n <= 1 || n > 31) return "";
            if (comp == 8) return Encoding.GetEncoding(28591).GetString(d, 25, n - 1).Trim();
            if (comp == 16) return Encoding.BigEndianUnicode.GetString(d, 25, (n - 1) / 2 * 2).Trim();
            return "";
        }
        return "";
    }

    /// <summary>SHA-256, SHA-1 and MD5 of a file in one read. Progress (0 to 1) goes to the callback;
    /// returns null when stopped.</summary>
    public static string[] Fingerprint(string path, Action<double> progress, Func<bool> stop) {
        using (SHA256 s256 = SHA256.Create())
        using (SHA1 s1 = SHA1.Create())
        using (MD5 m5 = MD5.Create())
        using (FileStream fs = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite, 1 << 20, FileOptions.SequentialScan)) {
            byte[] buf = new byte[4 << 20];
            long total = Math.Max(1, fs.Length), done = 0;
            int n;
            DateTime last = DateTime.MinValue;
            while ((n = fs.Read(buf, 0, buf.Length)) > 0) {
                if (stop != null && stop()) return null;
                s256.TransformBlock(buf, 0, n, null, 0); s1.TransformBlock(buf, 0, n, null, 0); m5.TransformBlock(buf, 0, n, null, 0);
                done += n;
                if (progress != null && (DateTime.Now - last).TotalMilliseconds > 150) { progress(done / (double)total); last = DateTime.Now; }
            }
            s256.TransformFinalBlock(buf, 0, 0); s1.TransformFinalBlock(buf, 0, 0); m5.TransformFinalBlock(buf, 0, 0);
            if (progress != null) progress(1.0);
            return new[] { Hex(s256.Hash), Hex(s1.Hash), Hex(m5.Hash) };
        }
    }

    static string Hex(byte[] b) { return BitConverter.ToString(b).Replace("-", "").ToLowerInvariant(); }

    /// <summary>Fingerprints for this file from checksum files beside it (SHA256SUMS, name.iso.sha256, MD5SUMS ...).
    /// Returns pairs of (algorithm, hash, the checksum file's name).</summary>
    public static List<string[]> SidecarHashes(string path) {
        List<string[]> found = new List<string[]>();
        string dir = System.IO.Path.GetDirectoryName(path), name = System.IO.Path.GetFileName(path);
        if (dir == null || !Directory.Exists(dir)) return found;
        foreach (string f in Directory.GetFiles(dir)) {
            string fn = System.IO.Path.GetFileName(f), lower = fn.ToLowerInvariant();
            bool own = lower.StartsWith(name.ToLowerInvariant() + ".") || lower.StartsWith(System.IO.Path.GetFileNameWithoutExtension(name).ToLowerInvariant() + ".");
            bool list = Regex.IsMatch(lower, @"(sha256|sha1|md5)(sums?)?(\.txt)?$|checksums?(\.txt)?$|\.(sha256|sha1|md5)$");
            if (!list || (lower.EndsWith(".iso") || lower.EndsWith(".img"))) continue;
            if (new FileInfo(f).Length > 1 << 20) continue;
            string text;
            try { text = File.ReadAllText(f); } catch { continue; }
            foreach (string raw in text.Split('\n')) {
                string line = raw.Trim();
                Match m = Regex.Match(line, @"\b([0-9a-fA-F]{64}|[0-9a-fA-F]{40}|[0-9a-fA-F]{32})\b");
                if (!m.Success) continue;
                // The line must name this file, unless the checksum file is this image's own (name.iso.sha256).
                if (!own && line.IndexOf(name, StringComparison.OrdinalIgnoreCase) < 0) continue;
                string h = m.Groups[1].Value.ToLowerInvariant();
                found.Add(new[] { h.Length == 64 ? "SHA-256" : h.Length == 40 ? "SHA-1" : "MD5", h, fn });
            }
        }
        return found;
    }
}
}
'@
}
#endregion CORE

#region LIBRARY
# ---------------------------------------------------------------------------
#  Folders, the list of images, and what's remembered about each one
# ---------------------------------------------------------------------------
$script:CachePath = Join-Path $script:DataDir 'images.json'
$script:Images = New-Object 'System.Collections.ObjectModel.ObservableCollection[IsoCore.Image]'
$script:Tab = ''   # the folder tab showing ('' = All)
$script:Cache = @{}

function Read-Cache {
    $script:Cache = @{}
    if (-not (Test-Path -LiteralPath $script:CachePath)) { return }
    try {
        foreach ($c in @(Get-Content -LiteralPath $script:CachePath -Raw -Encoding UTF8 | ConvertFrom-Json | ForEach-Object { $_ })) {
            if ($c.Path) { $script:Cache[$c.Path.ToLowerInvariant()] = $c }
        }
    } catch { Write-AppLog "images.json couldn't be read: $($_.Exception.Message)" }
}

function Save-Cache {
    <# Labels, fingerprints and notes, so they aren't worked out again. Notes of images not found this time are kept too. #>
    foreach ($i in $script:Images) {
        $script:Cache[$i.Path.ToLowerInvariant()] = [pscustomobject]@{
            Path = $i.Path; Size = $i.Size; Modified = $i.Modified.ToString('o'); Label = $i.Label
            Sha256 = $i.Sha256; Sha1 = $i.Sha1; Md5 = $i.Md5; Note = $i.Note
        }
    }
    try { ConvertTo-Json -InputObject @($script:Cache.Values) -Depth 3 | Set-Content -LiteralPath $script:CachePath -Encoding UTF8 }
    catch { Write-AppLog "images.json couldn't be saved: $($_.Exception.Message)" }
}

function Get-Folders { return @($script:Settings.Folders | Where-Object { $_ }) }

function Read-Library {
    <# Looks through the folders for disc images (in the background, so the window keeps going). #>
    if ($script:ScanJob) { return }
    $folders = Get-Folders
    $ui = $script:UI
    Show-Folders
    if (-not $folders.Count) { $script:Images.Clear(); Update-Summary; Set-Status 'Add a folder of disc images to start (Add folder...).'; return }
    $ps = [PowerShell]::Create()
    [void]$ps.AddScript({
        param($Folders, $Exts)
        foreach ($f in $Folders) {
            if (-not (Test-Path -LiteralPath $f)) { [pscustomobject]@{ Missing = $f }; continue }
            Get-ChildItem -LiteralPath $f -Recurse -File -Force -ErrorAction SilentlyContinue |
                Where-Object { $Exts -contains $_.Extension.ToLowerInvariant() } |
                ForEach-Object { [pscustomobject]@{ Path = $_.FullName; Size = $_.Length; Modified = $_.LastWriteTime } }
        }
    }).AddArgument($folders).AddArgument([IsoCore.Images]::Extensions)
    $script:ScanJob = @{ PS = $ps; Async = $ps.BeginInvoke() }
    $ui.ScanPanel.Visibility = 'Visible'
    $ui.ScanLabel.Text = "Looking through $($folders.Count) folder$(if ($folders.Count -ne 1) { 's' })..."
    $script:ScanTimer.Start()
}

function Update-Scan {
    $j = $script:ScanJob
    if (-not $j -or -not $j.Async.IsCompleted) { return }
    $script:ScanTimer.Stop()
    $script:ScanJob = $null
    $found = @()
    try { $found = @($j.PS.EndInvoke($j.Async)) } catch { Write-AppLog "Reading folders: $($_.Exception.Message)" } finally { $j.PS.Dispose() }
    $missing = @($found | Where-Object { $_.Missing } | ForEach-Object { $_.Missing })
    $folders = Get-Folders
    $keep = $script:UI.LstImages.SelectedItem
    $script:Images.Clear()
    $new = 0
    foreach ($f in @($found | Where-Object { $_.Path })) {
        $img = New-Object IsoCore.Image
        $img.Path = $f.Path; $img.Size = $f.Size; $img.Modified = $f.Modified
        $c = $script:Cache[$f.Path.ToLowerInvariant()]
        $same = $c -and [long]$c.Size -eq $f.Size -and ([datetime]$c.Modified).ToUniversalTime().ToString('s') -eq $f.Modified.ToUniversalTime().ToString('s')
        if ($same) {
            $img.Label = $c.Label
            if ($c.Sha256) { $img.Sha256 = $c.Sha256; $img.Sha1 = $c.Sha1; $img.Md5 = $c.Md5 }
        } else {
            $img.Label = [IsoCore.Images]::ReadLabel($f.Path); $new++
        }
        if ($c -and $c.Note) { $img.Note = $c.Note }   # a note stays with the file even when it's changed
        $parts = Get-GroupName $f.Path $folders
        $img.Group = $parts[0]; $img.Section = $parts[1]
        $script:Images.Add($img)
    }
    $script:UI.ScanPanel.Visibility = 'Collapsed'
    Update-Copies
    foreach ($i in $script:Images) { Update-SidecarCheck $i }
    Save-Cache
    Update-Tabs
    Show-Images
    if ($keep) { $again = @($script:Images | Where-Object { $_.Path -eq $keep.Path })[0]; if ($again) { $script:UI.LstImages.SelectedItem = $again } }
    $msg = "Found $($script:Images.Count) disc image$(if ($script:Images.Count -ne 1) { 's' })."
    if ($missing.Count) { $msg += " Not found: $($missing -join ', ') (a NAS or drive that's off?)" }
    Set-Status $msg $(if ($missing.Count) { 'Warn' } else { 'Soft' })
}

function Get-GroupName([string]$Path, $Folders) {
    <# The image's tab and its heading in the tab, from the folders it's in under an added folder: with D:\ISO added,
       D:\ISO\Linux\Kubuntu\26.04\x.iso is tab "Linux", heading "Kubuntu". Images straight in a tab's folder have no
       heading (""), and images straight in an added folder go under that folder's own name. #>
    $dir = Split-Path -Parent $Path
    $root = @($Folders | Where-Object { $dir -eq $_.TrimEnd('\') -or $dir.StartsWith($_.TrimEnd('\') + '\', [StringComparison]::OrdinalIgnoreCase) -or $dir -eq $_ } | Sort-Object Length -Descending)[0]
    if (-not $root) { return @((Split-Path -Leaf $dir), '') }
    $name = Split-Path -Leaf $root.TrimEnd('\'); if (-not $name) { $name = $root.TrimEnd('\') }
    $rest = $dir.Substring([Math]::Min($dir.Length, $root.TrimEnd('\').Length)).Trim('\')
    if (-not $rest) { return @($name, '') }
    $bits = @($rest -split '\\')
    return @($bits[0], $(if ($bits.Count -gt 1) { $bits[1] } else { '' }))
}

function Show-Folders {
    $ui = $script:UI
    $items = @(Get-Folders | ForEach-Object { [pscustomobject]@{ Path = $_; Name = (Split-Path -Leaf $_); There = (Test-Path -LiteralPath $_) } } |
        ForEach-Object { $_ | Add-Member Info $(if ($_.There) { $_.Path } else { "Not found: $($_.Path)" }) -PassThru | Add-Member InfoBrush (Get-Brush $(if ($_.There) { 'Soft' } else { 'Warn' })) -PassThru })
    $ui.LstFolders.ItemsSource = $items
    $ui.TxtNoFolders.Visibility = if ($items.Count) { 'Collapsed' } else { 'Visible' }
    $ui.BtnRemoveFolder.IsEnabled = [bool]$ui.LstFolders.SelectedItem
}

function Add-Folder {
    $dlg = New-Object HomeTools.FolderDialog
    $dlg.Description = 'Choose a folder of disc images (ISO and so on). Folders inside it are looked through too.'
    if ($dlg.ShowDialog() -ne 'OK') { return }
    $f = $dlg.SelectedPath.TrimEnd('\')
    if ($f.Length -eq 2) { $f += '\' }   # a whole drive
    if (@(Get-Folders) -contains $f) { Set-Status 'That folder is on the list already.'; return }
    $script:Settings.Folders = @(Get-Folders) + $f
    Save-AppSetting
    Read-Library
}

function Remove-Folder {
    $sel = $script:UI.LstFolders.SelectedItem
    if (-not $sel) { return }
    if (-not (Show-AppMessage "Take $($sel.Path) off the list? The files in it aren't touched." 'Remove folder' 'Remove folder' 'Cancel')) { return }
    $script:Settings.Folders = @(Get-Folders | Where-Object { $_ -ne $sel.Path })
    Save-AppSetting
    Read-Library
}

function Update-Tabs {
    <# One tab for each folder the images are in, after All. #>
    $ui = $script:UI
    $tabs = @([pscustomobject]@{ Key = ''; Name = 'All'; Count = $script:Images.Count })
    foreach ($g in @($script:Images | Group-Object Group | Sort-Object Name)) { $tabs += [pscustomobject]@{ Key = $g.Name; Name = $g.Name; Count = $g.Count } }
    $script:TabsLoading = $true
    $ui.LstTabs.ItemsSource = $tabs
    $again = @($tabs | Where-Object { $_.Key -eq $script:Tab })[0]
    if (-not $again) { $script:Tab = ''; $again = $tabs[0] }
    $ui.LstTabs.SelectedItem = $again
    $script:TabsLoading = $false
}

function Show-Images {
    <# The list, filtered by Find and in the order chosen. #>
    $ui = $script:UI
    $view = [Windows.Data.CollectionViewSource]::GetDefaultView($script:Images)
    $view.SortDescriptions.Clear()
    $view.GroupDescriptions.Clear()
    $grouped = -not $script:Tab
    if ($grouped) {
        # All: under a heading for each folder, folders in order of their names.
        $view.GroupDescriptions.Add((New-Object Windows.Data.PropertyGroupDescription 'Group'))
        $view.SortDescriptions.Add((New-Object ComponentModel.SortDescription 'Group', 'Ascending'))
    }
    # A heading for each kind of image inside the tab (the folder under the tab's folder); loose images first, with no heading.
    $view.GroupDescriptions.Add((New-Object Windows.Data.PropertyGroupDescription 'Section'))
    $view.SortDescriptions.Add((New-Object ComponentModel.SortDescription 'Section', 'Ascending'))
    switch ($ui.CmbSort.SelectedIndex) {
        1 { $view.SortDescriptions.Add((New-Object ComponentModel.SortDescription 'Size', 'Descending')) }
        2 { $view.SortDescriptions.Add((New-Object ComponentModel.SortDescription 'Modified', 'Descending')) }
        3 { $view.SortDescriptions.Add((New-Object ComponentModel.SortDescription 'Folder', 'Ascending')); $view.SortDescriptions.Add((New-Object ComponentModel.SortDescription 'Name', 'Ascending')) }
        default { $view.SortDescriptions.Add((New-Object ComponentModel.SortDescription 'Name', 'Ascending')) }
    }
    $view.Refresh()
    Update-Summary
}

function Update-Summary {
    $ui = $script:UI
    $all = @($script:Images)
    $shown = @([Windows.Data.CollectionViewSource]::GetDefaultView($script:Images)).Count
    $total = [long]0; foreach ($i in $all) { $total += $i.Size }
    $hashed = @($all | Where-Object { $_.HasHash }).Count
    $copies = @($all | Where-Object { $_.CopyOf -like 'Same file as*' }).Count
    $bad = @($all | Where-Object { $_.CheckTone -eq 'Bad' }).Count
    $parts = @("$($all.Count) image$(if ($all.Count -ne 1) { 's' }), $([IsoCore.Images]::SizeText($total))")
    if ($ui.TxtFind.Text.Trim()) { $parts += "$shown match" } elseif ($script:Tab) { $parts += "$shown in $($script:Tab)" }
    $parts += "$hashed fingerprinted"
    if ($copies) { $parts += "$copies copies" }
    if ($bad) { $parts += "$bad $(if ($bad -eq 1) { "doesn't match its" } else { "don't match their" }) checksum" }
    $ui.TxtSummary.Text = $parts -join '  ·  '
    $ui.TxtSummary.Foreground = Get-Brush $(if ($bad) { 'Bad' } elseif ($copies) { 'Warn' } else { 'Soft' })
    $ui.TxtNoImages.Visibility = if ($all.Count) { 'Collapsed' } else { 'Visible' }
    $ui.TxtNoImages.Text = if (Get-Folders) { 'No disc images in these folders.' } else { 'No folders yet. Add folder... picks a folder of ISO files.' }
    $ui.BtnHashAll.IsEnabled = [bool]@($all | Where-Object { -not $_.HasHash }).Count -and -not $script:HashJob
}

function Update-Copies {
    <# Same fingerprint: the same file twice. Same size without fingerprints: maybe. #>
    foreach ($i in $script:Images) { $i.CopyOf = '' }
    foreach ($g in @($script:Images | Where-Object { $_.HasHash } | Group-Object Sha256 | Where-Object { $_.Count -gt 1 })) {
        foreach ($i in $g.Group) { $other = @($g.Group | Where-Object { $_ -ne $i })[0]; $i.CopyOf = "Same file as $($other.Name)$(if ($other.Folder -ne $i.Folder) { " in $(Split-Path -Leaf $other.Folder)" })" }
    }
    foreach ($g in @($script:Images | Group-Object Size | Where-Object { $_.Count -gt 1 })) {
        foreach ($i in $g.Group) {
            if ($i.CopyOf) { continue }
            $other = @($g.Group | Where-Object { $_ -ne $i -and -not ($_.HasHash -and $i.HasHash) })[0]
            if ($other) { $i.CopyOf = "Same size as $($other.Name): fingerprint both to see if it's a copy" }
        }
    }
    foreach ($i in $script:Images) { Set-StatusBrush $i }
}

function Set-StatusBrush([IsoCore.Image]$Image) {
    $tone = if ($Image.CheckTone -eq 'Bad') { 'Bad' } elseif ($Image.CopyOf -like 'Same file as*') { 'Warn' } elseif ($Image.CheckTone -eq 'Good') { 'Good' } elseif ($Image.Mounted) { 'Accent' } else { 'Soft' }
    $Image.StatusBrush = Get-Brush $tone
}

function Update-SidecarCheck([IsoCore.Image]$Image) {
    <# Compares the fingerprint with a checksum file beside the image, when there is one. #>
    $side = @([IsoCore.Images]::SidecarHashes($Image.Path))
    if (-not $side.Count) { if ($Image.CheckTone -ne 'Pasted') { $Image.Check = ''; $Image.CheckTone = $null }; Set-StatusBrush $Image; return }
    if (-not $Image.HasHash) { $Image.Check = "Checksum in $($side[0][2]): fingerprint to check it"; $Image.CheckTone = 'Soft'; Set-StatusBrush $Image; return }
    $mine = @{ 'SHA-256' = $Image.Sha256; 'SHA-1' = $Image.Sha1; 'MD5' = $Image.Md5 }
    $ok = @($side | Where-Object { $mine[$_[0]] -eq $_[1] })
    if ($ok.Count) { $Image.Check = "Matches $($ok[0][2]) ($($ok[0][0]))"; $Image.CheckTone = 'Good' }
    else { $Image.Check = "Doesn't match $($side[0][2]): damaged or a different file"; $Image.CheckTone = 'Bad' }
    Set-StatusBrush $Image
}
#endregion LIBRARY

#region FINGERPRINTS
# ---------------------------------------------------------------------------
#  Working out fingerprints in the background, with a progress bar
# ---------------------------------------------------------------------------
function Start-Fingerprint([IsoCore.Image[]]$List) {
    if ($script:HashJob -or -not $List.Count) { return }
    $sync = [hashtable]::Synchronized(@{ Index = 0; Part = 0.0; Stop = $false; Results = [Collections.ArrayList]::Synchronized((New-Object Collections.ArrayList)) })
    $ps = [PowerShell]::Create()
    [void]$ps.AddScript({
        param($Paths, $Sync)
        for ($i = 0; $i -lt $Paths.Count; $i++) {
            if ($Sync.Stop) { break }
            $Sync.Index = $i; $Sync.Part = 0.0
            $r = $null
            try {
                $r = [IsoCore.Images]::Fingerprint($Paths[$i], [Action[double]]{ param($p) $Sync.Part = $p }, [Func[bool]]{ $Sync.Stop })
                if ($r) { [void]$Sync.Results.Add([pscustomobject]@{ Path = $Paths[$i]; Sha256 = $r[0]; Sha1 = $r[1]; Md5 = $r[2]; Error = '' }) }
            } catch { [void]$Sync.Results.Add([pscustomobject]@{ Path = $Paths[$i]; Error = $_.Exception.Message }) }
        }
    }).AddArgument(@($List | ForEach-Object { $_.Path })).AddArgument($sync)
    $total = [long]0; foreach ($i in $List) { $total += $i.Size }
    $script:HashJob = @{ PS = $ps; Async = $ps.BeginInvoke(); List = @($List); Sync = $sync; Shown = 0; Total = [Math]::Max([double]1, [double]$total); Started = Get-Date }
    $ui = $script:UI
    $ui.HashPanel.Visibility = 'Visible'; $ui.HashBar.Value = 0
    $ui.BtnHash.IsEnabled = $false; $ui.BtnHashAll.IsEnabled = $false
    $script:HashTimer.Start()
}

function Update-Fingerprint {
    $j = $script:HashJob
    if (-not $j) { return }
    $ui = $script:UI
    while ($j.Shown -lt $j.Sync.Results.Count) {
        $r = $j.Sync.Results[$j.Shown]; $j.Shown++
        $img = @($j.List | Where-Object { $_.Path -eq $r.Path })[0]
        if (-not $img) { continue }
        if ($r.Error) { $img.Check = "Couldn't read it: $($r.Error)"; $img.CheckTone = 'Bad'; Set-StatusBrush $img; continue }
        $img.Sha256 = $r.Sha256; $img.Sha1 = $r.Sha1; $img.Md5 = $r.Md5
        Update-SidecarCheck $img
    }
    # How far through, by bytes (big files count for more).
    $done = [long]0
    for ($k = 0; $k -lt [Math]::Min($j.Sync.Index, $j.List.Count); $k++) { $done += $j.List[$k].Size }
    $cur = if ($j.Sync.Index -lt $j.List.Count) { $j.List[$j.Sync.Index] } else { $null }
    if ($cur) { $done += [long]([double]$cur.Size * [double]$j.Sync.Part) }
    $ui.HashBar.Value = 100.0 * $done / $j.Total
    if ($cur -and -not $j.Async.IsCompleted) {
        $secs = ((Get-Date) - $j.Started).TotalSeconds
        $left = if ($done -gt 0 -and $secs -gt 3) { $rest = ($j.Total - $done) * $secs / $done; if ($rest -ge 90) { " · about $([Math]::Ceiling($rest / 60)) min left" } else { " · under 2 min left" } } else { '' }
        $ui.HashLabel.Text = "Fingerprinting $($j.Sync.Index + 1) of $($j.List.Count): $($cur.Name) ($([int]($j.Sync.Part * 100))%)$left"
    }
    if (-not $j.Async.IsCompleted) { return }
    $script:HashTimer.Stop()
    $script:HashJob = $null
    try { [void]$j.PS.EndInvoke($j.Async) } catch { Write-AppLog "Fingerprints: $($_.Exception.Message)" } finally { $j.PS.Dispose() }
    $ui.HashPanel.Visibility = 'Collapsed'
    $ui.BtnHash.IsEnabled = $true
    Update-Copies
    Save-Cache
    Update-Summary
    Show-Detail
    $n = $j.Shown
    $copies = @($j.List | Where-Object { $_.CopyOf -like 'Same file as*' }).Count
    $bad = @($j.List | Where-Object { $_.CheckTone -eq 'Bad' }).Count
    $msg = if ($j.Sync.Stop) { "Stopped: $n of $($j.List.Count) fingerprinted." } else { "$n fingerprinted." }
    if ($bad) { $msg += " $bad $(if ($bad -eq 1) { "doesn't match its" } else { "don't match their" }) checksum." }
    if ($copies) { $msg += " $copies $(if ($copies -eq 1) { 'is a copy' } else { 'are copies' }) of another image." }
    Set-Status $msg $(if ($bad) { 'Bad' } elseif ($copies) { 'Warn' } else { 'Good' })
    Write-AppLog "Fingerprinted $n image(s)"
}

function Test-PastedFingerprint {
    $img = $script:UI.LstImages.SelectedItem
    if (-not $img) { return }
    $text = Read-AppText "Paste the fingerprint (checksum) the website gives for $($img.Name). SHA-256, SHA-1 and MD5 all work." 'Check against...'
    if ($null -eq $text) { return }
    $h = ([regex]::Match($text, '[0-9a-fA-F]{64}|[0-9a-fA-F]{40}|[0-9a-fA-F]{32}')).Value.ToLowerInvariant()
    if (-not $h) { [void](Show-AppMessage "That doesn't look like a fingerprint: it's a long string of 0-9 and a-f (32, 40 or 64 of them)."); return }
    if (-not $img.HasHash) {
        # Work it out first, then compare.
        $script:PendingCheck = @{ Image = $img; Hash = $h }
        Start-Fingerprint @($img)
        Set-Status 'Working out the fingerprint first; the check follows.'
        return
    }
    Complete-PastedCheck $img $h
}

function Complete-PastedCheck([IsoCore.Image]$Image, [string]$Hash) {
    $algo = switch ($Hash.Length) { 64 { 'SHA-256' } 40 { 'SHA-1' } default { 'MD5' } }
    $mine = switch ($Hash.Length) { 64 { $Image.Sha256 } 40 { $Image.Sha1 } default { $Image.Md5 } }
    if ($mine -eq $Hash) { $Image.Check = "Matches the fingerprint you pasted ($algo)"; $Image.CheckTone = 'Good'; Set-Status "$($Image.Name) is exactly the published file." 'Good' }
    else { $Image.Check = "Doesn't match the fingerprint you pasted ($algo)"; $Image.CheckTone = 'Bad'; Set-Status "$($Image.Name) doesn't match: it's damaged, or not the file that fingerprint is for." 'Bad' }
    Set-StatusBrush $Image
    Update-Summary
    Show-Detail
}
#endregion FINGERPRINTS

#region OPENING
# ---------------------------------------------------------------------------
#  Mounting, ejecting and writing to USB with Rufus
# ---------------------------------------------------------------------------
function Get-MountedDrive([IsoCore.Image]$Image) {
    <# The drive letter an image is mounted as, or ''. #>
    if ($Image.Kind -notin 'ISO', 'IMG', 'VHD', 'VHDX') { return '' }
    try {
        $di = Get-DiskImage -ImagePath $Image.Path -ErrorAction Stop
        if (-not $di.Attached) { return '' }
        $letter = @($di | Get-Volume -ErrorAction SilentlyContinue | Where-Object { $_.DriveLetter } | ForEach-Object { "$($_.DriveLetter):" })[0]
        if ($letter) { return $letter } else { return '(no letter)' }
    } catch { return '' }   # not mounted, or Windows cannot say: no drive letter
}

function Mount-Image {
    $img = $script:UI.LstImages.SelectedItem
    if (-not $img) { return }
    if ($img.Kind -notin 'ISO', 'IMG', 'VHD', 'VHDX') { [void](Show-AppMessage "Windows can't mount $($img.Kind) files by itself; only ISO, IMG, VHD and VHDX. A program such as 7-Zip can open many of the others."); return }
    try {
        Mount-DiskImage -ImagePath $img.Path -Access ReadOnly -StorageType $(switch ($img.Kind) { 'VHD' { 'VHD' } 'VHDX' { 'VHDX' } default { 'ISO' } }) -ErrorAction Stop | Out-Null
    } catch {
        $why = if ($img.Kind -like 'VHD*') { "`n`nVirtual hard disks need administrator rights to mount: right-click it in Explorer and choose Mount." } else { '' }
        [void](Show-AppMessage "$($img.Name) couldn't be mounted:`n`n$($_.Exception.Message)$why"); return
    }
    Start-Sleep -Milliseconds 400
    $img.Mounted = Get-MountedDrive $img
    Set-StatusBrush $img
    Write-AppLog "Mounted $($img.Path) as $($img.Mounted)"
    Set-Status "Mounted as $($img.Mounted). Open drive shows it; Eject puts it away." 'Good'
    Show-Detail
}

function Dismount-Image {
    $img = $script:UI.LstImages.SelectedItem
    if (-not $img) { return }
    try { Dismount-DiskImage -ImagePath $img.Path -ErrorAction Stop | Out-Null }
    catch { [void](Show-AppMessage "$($img.Name) couldn't be ejected:`n`n$($_.Exception.Message)`n`nClose any windows or programs using the drive, then try again."); return }
    $img.Mounted = ''
    Set-StatusBrush $img
    Set-Status "$($img.Name) ejected."
    Show-Detail
}

function Find-Rufus {
    <# rufus.exe: the one chosen before, one on the PATH, or one installed or downloaded in the usual places. #>
    if ($script:Settings.RufusPath -and (Test-Path -LiteralPath $script:Settings.RufusPath)) { return $script:Settings.RufusPath }
    $cmd = Get-Command 'rufus*.exe' -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($cmd) { return $cmd.Source }
    $places = @("$env:ProgramFiles\Rufus", "${env:ProgramFiles(x86)}\Rufus", "$env:LOCALAPPDATA\Microsoft\WinGet\Packages", "$env:LOCALAPPDATA\Programs\Rufus",
                (Join-Path $env:USERPROFILE 'Downloads'), (Join-Path $env:USERPROFILE 'Desktop'))
    foreach ($p in $places) {
        if (-not $p -or -not (Test-Path -LiteralPath $p)) { continue }
        $hit = Get-ChildItem -LiteralPath $p -Filter 'rufus*.exe' -Recurse -Depth 3 -File -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending | Select-Object -First 1
        if ($hit) { return $hit.FullName }
    }
    return $null
}

function Start-Rufus {
    $img = $script:UI.LstImages.SelectedItem
    if (-not $img) { return }
    $rufus = Find-Rufus
    if (-not $rufus) {
        $pick = Show-AppMessage "Rufus (the free program that writes disc images to USB sticks) wasn't found on this PC.`n`nFind Rufus... picks rufus.exe if you have it; Get Rufus opens its website." 'Write to USB' 'Find Rufus...' 'Get Rufus'
        if ($pick) {
            $dlg = New-Object Microsoft.Win32.OpenFileDialog
            $dlg.Title = 'Find rufus.exe'; $dlg.Filter = 'Rufus (rufus*.exe)|rufus*.exe|Programs (*.exe)|*.exe'
            if (-not $dlg.ShowDialog($script:Window)) { return }
            $rufus = $dlg.FileName
            $script:Settings.RufusPath = $rufus; Save-AppSetting
        } else { Start-Process 'https://rufus.ie'; return }
    }
    # Rufus asks for administrator rights itself; -i picks the image.
    try { Start-Process -FilePath $rufus -ArgumentList '-i', "`"$($img.Path)`"" -ErrorAction Stop }
    catch { [void](Show-AppMessage "Rufus couldn't be started:`n`n$($_.Exception.Message)"); return }
    Write-AppLog "Rufus started for $($img.Path)"
    # In case this Rufus doesn't take -i: the image's path is on the clipboard, ready to paste after SELECT.
    try { [Windows.Clipboard]::SetText($img.Path) } catch { Write-Verbose 'clipboard busy' }
    Set-Status 'Rufus is opening with the image picked (if not, press SELECT there and paste: the path is on the clipboard). Choose the USB stick and press Start; everything on the stick is wiped.'
}
#endregion OPENING

#region DETAIL
function Show-Detail {
    <# Everything about the picked image, on the right. #>
    $ui = $script:UI
    $img = $ui.LstImages.SelectedItem
    $ui.DetailPanel.Visibility = if ($img) { 'Visible' } else { 'Collapsed' }
    $ui.TxtPickImage.Visibility = if ($img) { 'Collapsed' } else { 'Visible' }
    if (-not $img) { return }
    $ui.DetailPanel.DataContext = $null; $ui.DetailPanel.DataContext = $img
    $ui.TxtDetailFacts.Text = "$($img.SizeText) ($('{0:N0}' -f $img.Size) bytes)`n$($img.Modified.ToString('dddd d MMMM yyyy, HH:mm'))`n$($img.Kind) file" +
        $(if ($img.Label) { "`nDisc label: $($img.Label)" } else { '' })
    $ui.TxtHashes.Text = if ($img.HasHash) { "SHA-256`n$($img.Sha256)`n`nSHA-1`n$($img.Sha1)`n`nMD5`n$($img.Md5)" } else { 'No fingerprint yet. Fingerprint works it out.' }
    $ui.BtnCopyHash.IsEnabled = $img.HasHash
    $mountable = $img.Kind -in 'ISO', 'IMG', 'VHD', 'VHDX'
    $ui.BtnMount.Visibility = if ($img.Mounted) { 'Collapsed' } else { 'Visible' }
    $ui.BtnMount.IsEnabled = $mountable
    $ui.BtnEject.Visibility = if ($img.Mounted) { 'Visible' } else { 'Collapsed' }
    $ui.BtnOpenDrive.IsEnabled = $img.Mounted -match '^[A-Z]:$'
    $ui.BtnHash.Content = if ($img.HasHash) { 'Fingerprint again' } else { 'Fingerprint' }
    $ui.BtnHash.IsEnabled = -not $script:HashJob
    $script:NoteLoading = $true; $ui.TxtNote.Text = $img.Note; $script:NoteLoading = $false
}
#endregion DETAIL

# ---------------------------------------------------------------------------
#  Main window
# ---------------------------------------------------------------------------
$mainXaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Width="1280" Height="780" MinWidth="980" MinHeight="560" WindowStartupLocation="CenterScreen"
        FontFamily="Segoe UI" FontSize="14" Background="{Page}" Foreground="{Ink}">
  <Window.Resources>
STYLES
  </Window.Resources>
  <DockPanel x:Name="Root">
    <Border DockPanel.Dock="Top" Background="{Card}" BorderBrush="{Line}" BorderThickness="0,0,0,1" Padding="18,12">
      <DockPanel>
        <StackPanel DockPanel.Dock="Right" Orientation="Horizontal" VerticalAlignment="Center">
          <Button x:Name="BtnHashAll" Content="Fingerprint all" ToolTip="Work out a fingerprint for every image that hasn't got one"/>
          <Button x:Name="BtnRescan" Content="Look again" Margin="0" ToolTip="Read the folders again"/>
        </StackPanel>
        <StackPanel Orientation="Horizontal">
          <Image x:Name="ImgLogo" Width="34" Height="34" Margin="0,0,12,0" RenderOptions.BitmapScalingMode="HighQuality"/>
          <StackPanel VerticalAlignment="Center">
            <TextBlock Text="ISO Library" FontSize="20" FontWeight="SemiBold"/>
            <TextBlock x:Name="TxtSummary" Foreground="{Soft}" FontSize="12"/>
          </StackPanel>
        </StackPanel>
      </DockPanel>
    </Border>
    <Border DockPanel.Dock="Bottom" Background="{Card}" BorderBrush="{Line}" BorderThickness="0,1,0,0" Padding="18,10">
      <DockPanel VerticalAlignment="Center">
        <StackPanel DockPanel.Dock="Right" Orientation="Horizontal" VerticalAlignment="Center">
          <Button x:Name="BtnLook" Style="{StaticResource Small}"/>
          <Button x:Name="BtnHelp" Content="Help" Style="{StaticResource Small}"/>
          <Button x:Name="BtnAbout" Content="About" Style="{StaticResource Small}" Margin="0"/>
        </StackPanel>
        <TextBlock x:Name="TxtStatus" VerticalAlignment="Center" TextWrapping="Wrap" Foreground="{Soft}" Margin="0,0,16,0"/>
      </DockPanel>
    </Border>
    <Grid Margin="16,14,16,14">
      <Grid.ColumnDefinitions><ColumnDefinition Width="250"/><ColumnDefinition Width="14"/><ColumnDefinition Width="*"/><ColumnDefinition Width="14"/><ColumnDefinition Width="380"/></Grid.ColumnDefinitions>

      <!-- Folders -->
      <Border Style="{StaticResource Card}">
        <DockPanel Margin="12">
          <TextBlock DockPanel.Dock="Top" Text="Folders" Style="{StaticResource Head}" Margin="4,2,0,8"/>
          <WrapPanel DockPanel.Dock="Bottom" Margin="0,8,0,0">
            <Button x:Name="BtnAddFolder" Content="Add folder..." Style="{StaticResource Small}" Margin="0,0,6,6"/>
            <Button x:Name="BtnRemoveFolder" Content="Remove folder" Style="{StaticResource Small}" Margin="0,0,0,6"/>
          </WrapPanel>
          <Grid>
            <TextBlock x:Name="TxtNoFolders" Text="No folders yet." Foreground="{Soft}" Margin="6,6"/>
            <ListBox x:Name="LstFolders" BorderThickness="0" Background="Transparent" ScrollViewer.HorizontalScrollBarVisibility="Disabled">
              <ListBox.ItemTemplate><DataTemplate>
                <StackPanel ToolTip="{Binding Path}">
                  <TextBlock Text="{Binding Name}" FontWeight="SemiBold" TextTrimming="CharacterEllipsis"/>
                  <TextBlock Text="{Binding Info}" Foreground="{Binding InfoBrush}" FontSize="12" TextTrimming="CharacterEllipsis"/>
                </StackPanel>
              </DataTemplate></ListBox.ItemTemplate>
            </ListBox>
          </Grid>
        </DockPanel>
      </Border>

      <!-- Images -->
      <DockPanel Grid.Column="2">
        <ListBox x:Name="LstTabs" DockPanel.Dock="Top" BorderThickness="0" Background="Transparent" Margin="0,0,0,8" ScrollViewer.HorizontalScrollBarVisibility="Disabled">
          <ListBox.ItemsPanel><ItemsPanelTemplate><WrapPanel/></ItemsPanelTemplate></ListBox.ItemsPanel>
          <ListBox.ItemContainerStyle>
            <Style TargetType="ListBoxItem">
              <Setter Property="Cursor" Value="Hand"/><Setter Property="Foreground" Value="{Ink}"/><Setter Property="FontSize" Value="15"/>
              <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ListBoxItem">
                <Border x:Name="P" Background="Transparent" CornerRadius="6" Padding="10,5,10,3" Margin="0,0,6,4">
                  <StackPanel>
                    <ContentPresenter Margin="0,0,0,4"/>
                    <Border x:Name="U" Height="3" CornerRadius="2" Background="Transparent"/>
                  </StackPanel>
                </Border>
                <ControlTemplate.Triggers>
                  <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="P" Property="Background" Value="{Hover}"/></Trigger>
                  <Trigger Property="IsSelected" Value="True"><Setter Property="FontWeight" Value="SemiBold"/><Setter TargetName="U" Property="Background" Value="{Accent}"/><Setter TargetName="P" Property="Background" Value="{Card}"/></Trigger>
                </ControlTemplate.Triggers>
              </ControlTemplate></Setter.Value></Setter>
            </Style>
          </ListBox.ItemContainerStyle>
          <ListBox.ItemTemplate><DataTemplate>
            <StackPanel Orientation="Horizontal">
              <TextBlock Text="{Binding Name}"/>
              <TextBlock Text="{Binding Count}" FontSize="12" FontWeight="Normal" Foreground="{Ink}" Opacity="0.7" VerticalAlignment="Center" Margin="6,1,0,0"/>
            </StackPanel>
          </DataTemplate></ListBox.ItemTemplate>
        </ListBox>
        <DockPanel DockPanel.Dock="Top" Margin="0,0,0,10">
          <StackPanel DockPanel.Dock="Right" Orientation="Horizontal" VerticalAlignment="Center">
            <TextBlock Text="Sort" Foreground="{Soft}" VerticalAlignment="Center" Margin="12,0,8,0"/>
            <ComboBox x:Name="CmbSort" Width="130" Margin="0" SelectedIndex="0">
              <ComboBoxItem Content="Name"/><ComboBoxItem Content="Biggest first"/><ComboBoxItem Content="Newest first"/><ComboBoxItem Content="Folder"/>
            </ComboBox>
          </StackPanel>
          <Button x:Name="BtnClearFind" DockPanel.Dock="Right" Content="Clear" Style="{StaticResource Small}" Height="32" Margin="8,0,0,0" IsEnabled="False" ToolTip="Empty the Find box"/>
          <Grid>
            <TextBox x:Name="TxtFind" Height="32" ToolTip="Show only images with these words (name, disc label, folder or note)"/>
            <StackPanel x:Name="TxtFindHint" Orientation="Horizontal" Margin="11,0,0,0" VerticalAlignment="Center" IsHitTestVisible="False">
              <TextBlock Text="&#xE721;" FontFamily="Segoe MDL2 Assets" FontSize="12" Foreground="{Soft}" VerticalAlignment="Center" Margin="0,1,8,0"/>
              <TextBlock Text="Find an image" Foreground="{Soft}" VerticalAlignment="Center"/>
            </StackPanel>
          </Grid>
        </DockPanel>
        <Border x:Name="ScanPanel" DockPanel.Dock="Top" Style="{StaticResource Card}" Padding="14,10" Margin="0,0,0,10" Visibility="Collapsed">
          <StackPanel>
            <TextBlock x:Name="ScanLabel" FontWeight="SemiBold"/>
            <ProgressBar IsIndeterminate="True" Height="6" Margin="0,8,0,0" Foreground="{Accent}" Background="{Band}" BorderThickness="0"/>
          </StackPanel>
        </Border>
        <Border x:Name="HashPanel" DockPanel.Dock="Top" Style="{StaticResource Card}" Padding="14,10" Margin="0,0,0,10" Visibility="Collapsed">
          <DockPanel>
            <Button x:Name="BtnStopHash" DockPanel.Dock="Right" Content="Stop" Style="{StaticResource Small}" Margin="14,0,0,0" VerticalAlignment="Center"/>
            <StackPanel VerticalAlignment="Center">
              <TextBlock x:Name="HashLabel" FontWeight="SemiBold" TextTrimming="CharacterEllipsis"/>
              <ProgressBar x:Name="HashBar" Maximum="100" Height="8" Margin="0,8,0,0" Foreground="{Accent}" Background="{Band}" BorderThickness="0"/>
            </StackPanel>
          </DockPanel>
        </Border>
        <Border Style="{StaticResource Card}" Padding="6">
          <Grid>
            <TextBlock x:Name="TxtNoImages" Foreground="{Soft}" TextWrapping="Wrap" Margin="10,8"/>
            <ListBox x:Name="LstImages" BorderThickness="0" Background="Transparent" ScrollViewer.HorizontalScrollBarVisibility="Disabled"
                     VirtualizingPanel.IsVirtualizing="True" VirtualizingPanel.VirtualizationMode="Recycling" VirtualizingPanel.IsVirtualizingWhenGrouping="True">
              <ListBox.GroupStyle>
                <GroupStyle>
                  <GroupStyle.HeaderTemplate>
                    <DataTemplate>
                      <Border BorderBrush="{Line}" BorderThickness="0,0,0,1" Margin="4,12,4,6" Padding="2,0,0,6">
                        <Border.Style><Style TargetType="Border"><Style.Triggers><DataTrigger Binding="{Binding Name}" Value=""><Setter Property="Visibility" Value="Collapsed"/></DataTrigger></Style.Triggers></Style></Border.Style>
                        <StackPanel Orientation="Horizontal">
                          <TextBlock Text="&#xE8B7;" FontFamily="Segoe MDL2 Assets" FontSize="14" Foreground="{Gold}" VerticalAlignment="Center" Margin="0,0,8,0"/>
                          <TextBlock Text="{Binding Name}" Foreground="{Ink}" FontWeight="SemiBold" FontSize="15" VerticalAlignment="Center"/>
                          <TextBlock Text="{Binding ItemCount, StringFormat='({0})'}" Foreground="{Ink}" Opacity="0.7" FontSize="12" VerticalAlignment="Center" Margin="6,1,0,0"/>
                        </StackPanel>
                      </Border>
                    </DataTemplate>
                  </GroupStyle.HeaderTemplate>
                </GroupStyle>
                <GroupStyle>
                  <GroupStyle.HeaderTemplate>
                    <DataTemplate>
                      <Border Margin="14,8,4,2">
                        <Border.Style><Style TargetType="Border"><Style.Triggers><DataTrigger Binding="{Binding Name}" Value=""><Setter Property="Visibility" Value="Collapsed"/></DataTrigger></Style.Triggers></Style></Border.Style>
                        <StackPanel Orientation="Horizontal">
                          <TextBlock Text="{Binding Name}" Foreground="{Accent}" FontWeight="SemiBold" FontSize="13.5" VerticalAlignment="Center"/>
                          <TextBlock Text="{Binding ItemCount, StringFormat='({0})'}" Foreground="{Ink}" Opacity="0.7" FontSize="12" VerticalAlignment="Center" Margin="6,1,0,0"/>
                        </StackPanel>
                      </Border>
                    </DataTemplate>
                  </GroupStyle.HeaderTemplate>
                </GroupStyle>
              </ListBox.GroupStyle>
              <ListBox.ItemTemplate><DataTemplate>
                <DockPanel>
                  <TextBlock DockPanel.Dock="Left" Text="&#xE958;" FontFamily="Segoe MDL2 Assets" FontSize="20" Foreground="{Accent}" VerticalAlignment="Center" Margin="2,0,12,0"/>
                  <StackPanel>
                    <TextBlock Text="{Binding Name}" FontWeight="SemiBold" TextTrimming="CharacterEllipsis"/>
                    <TextBlock Text="{Binding Info}" Foreground="{Soft}" FontSize="12" TextTrimming="CharacterEllipsis" Margin="0,2,0,0"/>
                    <TextBlock x:Name="StatusLine" Text="{Binding Status}" Foreground="{Binding StatusBrush}" FontSize="12" FontWeight="SemiBold" TextTrimming="CharacterEllipsis" Margin="0,2,0,0"/>
                    <TextBlock x:Name="NoteLine" Text="{Binding Note}" Foreground="{Soft}" FontSize="12" FontStyle="Italic" TextTrimming="CharacterEllipsis" Margin="0,2,0,0"/>
                  </StackPanel>
                </DockPanel>
                <DataTemplate.Triggers>
                  <DataTrigger Binding="{Binding Status}" Value=""><Setter TargetName="StatusLine" Property="Visibility" Value="Collapsed"/></DataTrigger>
                  <DataTrigger Binding="{Binding HasNote}" Value="False"><Setter TargetName="NoteLine" Property="Visibility" Value="Collapsed"/></DataTrigger>
                </DataTemplate.Triggers>
              </DataTemplate></ListBox.ItemTemplate>
            </ListBox>
          </Grid>
        </Border>
      </DockPanel>

      <!-- Details -->
      <Border Grid.Column="4" Style="{StaticResource Card}">
        <Grid Margin="16,14">
          <TextBlock x:Name="TxtPickImage" Text="Pick an image to see everything about it." Foreground="{Soft}" TextWrapping="Wrap"/>
          <ScrollViewer x:Name="DetailPanel" VerticalScrollBarVisibility="Auto" Visibility="Collapsed">
            <StackPanel Margin="0,0,6,0">
              <TextBlock Text="{Binding Name}" FontSize="16" FontWeight="SemiBold" TextWrapping="Wrap"/>
              <TextBlock Text="{Binding Folder}" Foreground="{Soft}" FontSize="12" TextWrapping="Wrap" Margin="0,4,0,0"/>
              <TextBlock x:Name="TxtDetailFacts" TextWrapping="Wrap" LineHeight="20" Margin="0,10,0,0"/>
              <TextBlock Text="{Binding Status}" Foreground="{Binding StatusBrush}" FontWeight="SemiBold" TextWrapping="Wrap" Margin="0,8,0,0"/>
              <WrapPanel Margin="0,12,0,0">
                <Button x:Name="BtnMount" Content="Mount" Style="{StaticResource Small}" Margin="0,0,6,6" ToolTip="Open the image as a drive"/>
                <Button x:Name="BtnEject" Content="Eject" Style="{StaticResource Small}" Margin="0,0,6,6"/>
                <Button x:Name="BtnOpenDrive" Content="Open drive" Style="{StaticResource Small}" Margin="0,0,6,6"/>
                <Button x:Name="BtnShowFile" Content="Show in folder" Style="{StaticResource Small}" Margin="0,0,6,6"/>
                <Button x:Name="BtnRufus" Content="Write to USB" Style="{StaticResource Small}" Margin="0,0,6,6" ToolTip="Opens Rufus with this image picked"/>
              </WrapPanel>
              <TextBlock Text="Fingerprint" Style="{StaticResource Label}" Margin="0,14,0,4"/>
              <TextBox x:Name="TxtHashes" IsReadOnly="True" FontFamily="Consolas" FontSize="11.5" TextWrapping="Wrap" Padding="8,6" VerticalContentAlignment="Top" BorderThickness="1"/>
              <WrapPanel Margin="0,8,0,0">
                <Button x:Name="BtnHash" Style="{StaticResource Small}" Margin="0,0,6,6"/>
                <Button x:Name="BtnCheckHash" Content="Check against..." Style="{StaticResource Small}" Margin="0,0,6,6" ToolTip="Compare with the fingerprint a website gives"/>
                <Button x:Name="BtnCopyHash" Content="Copy SHA-256" Style="{StaticResource Small}" Margin="0,0,0,6"/>
              </WrapPanel>
              <TextBlock Text="Your note" Style="{StaticResource Label}" Margin="0,14,0,4"/>
              <TextBox x:Name="TxtNote" Height="90" AcceptsReturn="True" TextWrapping="Wrap" VerticalContentAlignment="Top" Padding="8,6"
                       ToolTip="What it is, which PC it's for, where its licence key is..."/>
            </StackPanel>
          </ScrollViewer>
        </Grid>
      </Border>
    </Grid>
  </DockPanel>
</Window>
'@.Replace('STYLES', $script:Styles)

function Set-Status([string]$Text, [string]$Tone = 'Soft') {
    $ui = $script:UI
    if (-not $ui) { return }
    $ui.TxtStatus.Text = $Text
    $ui.TxtStatus.Foreground = Get-Brush $Tone
}

function Invoke-Safely([scriptblock]$Action) {
    try { & $Action }
    catch {
        Write-AppLog "Error: $($_.Exception.Message) $($_.InvocationInfo.PositionMessage)"
        [void](Show-AppMessage "Something went wrong:`n`n$($_.Exception.Message)")
    }
}

# ---------------------------------------------------------------------------
#  Start
# ---------------------------------------------------------------------------
try {
    $window = New-XamlWindow $mainXaml
    $script:Window = $window
    $window.Title = "$script:AppName v$script:AppVersion"
    $area = [Windows.SystemParameters]::WorkArea
    # First time: about three-quarters of the screen's width and four-fifths of its height. After that, as you left it.
    $window.Width  = [Math]::Min($area.Width, [Math]::Max(1280, $area.Width * 0.74))
    $window.Height = [Math]::Min($area.Height, [Math]::Max(780, $area.Height * 0.8))
    $saved = @("$($script:Settings.Window)" -split ',' | Where-Object { $_ -ne '' })
    if ($saved.Count -ge 4) {
        $l = [double]$saved[0]; $tp = [double]$saved[1]; $wd = [double]$saved[2]; $ht = [double]$saved[3]
        $vs = [Windows.SystemParameters]::VirtualScreenWidth; $vh = [Windows.SystemParameters]::VirtualScreenHeight
        $vl = [Windows.SystemParameters]::VirtualScreenLeft; $vt = [Windows.SystemParameters]::VirtualScreenTop
        # Only where it can still be seen (a screen that's gone, say, puts it back in the middle).
        if ($wd -ge 900 -and $ht -ge 500 -and $l -ge $vl - 50 -and $tp -ge $vt - 50 -and $l + 200 -le $vl + $vs -and $tp + 100 -le $vt + $vh) {
            $window.WindowStartupLocation = 'Manual'; $window.Left = $l; $window.Top = $tp; $window.Width = $wd; $window.Height = $ht
            if ($saved.Count -ge 5 -and $saved[4] -eq '1') { $window.WindowState = 'Maximized' }
        }
    }
    $zoom = [Math]::Max(1.0, [Math]::Min(1.3, $area.Width / 1900.0))
    if ($zoom -gt 1.01) { $window.FindName('Root').LayoutTransform = New-Object Windows.Media.ScaleTransform $zoom, $zoom }
    $icon = Get-AssetImage 'ISO-Library.ico'
    if ($icon) { $window.Icon = $icon }
    $ui = @{}
    foreach ($n in 'ImgLogo', 'TxtSummary', 'BtnHashAll', 'BtnRescan', 'BtnLook', 'BtnHelp', 'BtnAbout', 'TxtStatus', 'BtnAddFolder', 'BtnRemoveFolder', 'TxtNoFolders', 'LstFolders',
                   'CmbSort', 'LstTabs', 'TxtFind', 'TxtFindHint', 'BtnClearFind', 'ScanPanel', 'ScanLabel', 'HashPanel', 'BtnStopHash', 'HashLabel', 'HashBar', 'TxtNoImages', 'LstImages',
                   'TxtPickImage', 'DetailPanel', 'TxtDetailFacts', 'BtnMount', 'BtnEject', 'BtnOpenDrive', 'BtnShowFile', 'BtnRufus', 'TxtHashes', 'BtnHash',
                   'BtnCheckHash', 'BtnCopyHash', 'TxtNote') { $ui[$n] = $window.FindName($n) }
    $script:UI = $ui
    $ui.ImgLogo.Source = Get-AssetImage 'ISO-Library.png'

    foreach ($t in 'ScanTimer', 'HashTimer') { Set-Variable -Scope Script -Name $t -Value (New-Object Windows.Threading.DispatcherTimer) }
    $script:ScanTimer.Interval = [TimeSpan]::FromMilliseconds(300); $script:ScanTimer.Add_Tick({ Invoke-Safely { Update-Scan } })
    $script:HashTimer.Interval = [TimeSpan]::FromMilliseconds(250)
    $script:HashTimer.Add_Tick({
        Invoke-Safely {
            Update-Fingerprint
            if (-not $script:HashJob -and $script:PendingCheck) { $p = $script:PendingCheck; $script:PendingCheck = $null; if ($p.Image.HasHash) { Complete-PastedCheck $p.Image $p.Hash } }
        }
    })

    $ui.LstImages.ItemsSource = $script:Images
    $view = [Windows.Data.CollectionViewSource]::GetDefaultView($script:Images)
    $view.Filter = [Predicate[object]]{
        param($i)
        if ($script:Tab -and $i.Group -ne $script:Tab) { return $false }
        $q = $script:UI.TxtFind.Text.Trim().ToLowerInvariant()
        if (-not $q) { return $true }
        $all = "$($i.Name) $($i.Label) $($i.Folder) $($i.Note)".ToLowerInvariant()
        foreach ($w in ($q -split '\s+')) { if (-not $all.Contains($w)) { return $false } }
        return $true
    }

    $setLook = { $ui.BtnLook.Content = switch ($script:Settings.Look) { 'Dark' { 'Look: Dark' } 'System' { 'Look: Auto' } default { 'Look: Light' } } }
    & $setLook
    $ui.BtnLook.ToolTip = 'Light, dark, or the same as Windows. Used the next time the app starts.'
    $ui.BtnLook.Add_Click({
        $script:Settings.Look = switch ($script:Settings.Look) { 'Light' { 'Dark' } 'Dark' { 'System' } default { 'Light' } }
        Save-AppSetting; & $setLook
        Set-Status 'Look saved. It is used the next time the app starts.'
    })
    $ui.BtnHelp.Add_Click({ Show-Help })
    $ui.BtnAbout.Add_Click({ Show-About -Owner $window })

    $ui.BtnAddFolder.Add_Click({ Invoke-Safely { Add-Folder } })
    $ui.BtnRemoveFolder.Add_Click({ Invoke-Safely { Remove-Folder } })
    $ui.LstFolders.Add_SelectionChanged({ $ui.BtnRemoveFolder.IsEnabled = [bool]$ui.LstFolders.SelectedItem })
    $ui.BtnRescan.Add_Click({ Invoke-Safely { Read-Library } })
    $ui.BtnHashAll.Add_Click({ Invoke-Safely { Start-Fingerprint @($script:Images | Where-Object { -not $_.HasHash } | Sort-Object Size) } })
    $ui.BtnStopHash.Add_Click({ if ($script:HashJob) { $script:HashJob.Sync.Stop = $true; $ui.HashLabel.Text = 'Stopping...' } })
    $ui.TxtFind.Add_TextChanged({ $ui.TxtFindHint.Visibility = if ($ui.TxtFind.Text) { 'Collapsed' } else { 'Visible' }; $ui.BtnClearFind.IsEnabled = [bool]$ui.TxtFind.Text; [Windows.Data.CollectionViewSource]::GetDefaultView($script:Images).Refresh(); Update-Summary })
    $ui.BtnClearFind.Add_Click({ $ui.TxtFind.Clear(); [void]$ui.TxtFind.Focus() })
    $ui.TxtFind.Add_PreviewKeyDown({ param($s, $e) if ($e.Key -eq 'Escape' -and $ui.TxtFind.Text) { $e.Handled = $true; $ui.TxtFind.Clear() } })
    $ui.CmbSort.Add_SelectionChanged({ if ($script:UI) { Show-Images } })
    $ui.LstTabs.Add_SelectionChanged({ if ($script:TabsLoading -or -not $ui.LstTabs.SelectedItem) { return }; $script:Tab = $ui.LstTabs.SelectedItem.Key; Show-Images })
    $ui.LstImages.Add_SelectionChanged({
        Invoke-Safely {
            $img = $ui.LstImages.SelectedItem
            if ($img -and -not $img.Mounted) { $m = Get-MountedDrive $img; if ($m) { $img.Mounted = $m; Set-StatusBrush $img } }
            Show-Detail
        }
    })
    $ui.LstImages.Add_MouseDoubleClick({ Invoke-Safely { if ($ui.LstImages.SelectedItem) { if ($ui.LstImages.SelectedItem.Mounted -match '^[A-Z]:$') { Start-Process explorer.exe "$($ui.LstImages.SelectedItem.Mounted)\" } else { Mount-Image } } } })

    $ui.BtnMount.Add_Click({ Invoke-Safely { Mount-Image } })
    $ui.BtnEject.Add_Click({ Invoke-Safely { Dismount-Image } })
    $ui.BtnOpenDrive.Add_Click({ $img = $ui.LstImages.SelectedItem; if ($img -and $img.Mounted -match '^[A-Z]:$') { Start-Process explorer.exe "$($img.Mounted)\" } })
    $ui.BtnShowFile.Add_Click({ $img = $ui.LstImages.SelectedItem; if ($img) { Start-Process explorer.exe "/select,`"$($img.Path)`"" } })
    $ui.BtnRufus.Add_Click({ Invoke-Safely { Start-Rufus } })
    $ui.BtnHash.Add_Click({ Invoke-Safely { $img = $ui.LstImages.SelectedItem; if ($img) { Start-Fingerprint @($img) } } })
    $ui.BtnCheckHash.Add_Click({ Invoke-Safely { Test-PastedFingerprint } })
    $ui.BtnCopyHash.Add_Click({ $img = $ui.LstImages.SelectedItem; if ($img -and $img.HasHash) { [Windows.Clipboard]::SetText($img.Sha256); Set-Status 'SHA-256 fingerprint copied.' } })
    # Notes are kept a moment after you stop typing.
    $script:NoteTimer = New-Object Windows.Threading.DispatcherTimer
    $script:NoteTimer.Interval = [TimeSpan]::FromMilliseconds(800)
    $script:NoteTimer.Add_Tick({ $this.Stop(); Save-Cache })
    $ui.TxtNote.Add_TextChanged({
        if ($script:NoteLoading) { return }
        $img = $ui.LstImages.SelectedItem
        if ($img) { $img.Note = $ui.TxtNote.Text; $script:NoteTimer.Stop(); $script:NoteTimer.Start() }
    })

    $window.Add_ContentRendered({ Invoke-Safely { Read-Cache; Read-Library } })
    $window.Add_Closing({ param($s, $e)
        if ($script:HashJob) {
            if (-not (Show-AppMessage 'Fingerprints are still being worked out. Stop and close?' 'Close' 'Stop and close' 'Keep going')) { $e.Cancel = $true; return }
            $script:HashJob.Sync.Stop = $true
        }
        $script:NoteTimer.Stop(); Save-Cache
        # Remember the window as it is (its normal size when maximised).
        $b = $window.RestoreBounds
        if ($b.Width -gt 0 -and $b.Height -gt 0) {
            $script:Settings.Window = '{0},{1},{2},{3},{4}' -f [int]$b.Left, [int]$b.Top, [int]$b.Width, [int]$b.Height, $(if ($window.WindowState -eq 'Maximized') { 1 } else { 0 })
            Save-AppSetting
        }
    })
    Write-AppLog "Started v$script:AppVersion from $script:ProgramDir"
    [void]$window.ShowDialog()
} catch {
    $inner = $_.Exception.InnerException
    $where = if ($inner -and $inner.ErrorRecord) { $inner.ErrorRecord.InvocationInfo.PositionMessage + ' ' + $inner.ErrorRecord.ScriptStackTrace } else { $_.InvocationInfo.PositionMessage }
    Write-AppLog "Error: $($_.Exception.Message) $where"
    [void][Windows.MessageBox]::Show("$script:AppName couldn't start:`n`n$($_.Exception.Message)`n`nDetails are in $script:LogPath", $script:AppName, 'OK', 'Error')
    exit 1
}
