<div align="center">

<img src="OllamaManager.ico" width="96" alt="Ollama Manager 图标" />

# Ollama Manager

*在 Windows 上启动 Ollama、管理本地模型，并控制模型的内存与显存占用。*

[![Platform](https://img.shields.io/badge/platform-Windows-0078D4?style=flat-square)](#运行要求)
[![PowerShell](https://img.shields.io/badge/PowerShell-5.1%2B-5391FE?style=flat-square&logo=powershell&logoColor=white)](#运行要求)
[![License: MIT](https://img.shields.io/badge/License-MIT-yellow?style=flat-square)](LICENSE)

:star: 如果你喜欢这个项目，请在 GitHub 上给它一颗星——这很有帮助！

[特性](#特性) • [快速开始](#快速开始) • [使用方法](#使用方法) • [源码运行](#从源码运行) • [构建](#构建-exe) • [故障排查](#故障排查)

</div>

Ollama Manager 是一个非官方的 Windows 图形界面工具，用于管理本机 Ollama 服务和模型运行状态。它通过 PowerShell WinForms 构建界面，并调用 Ollama 本地 API 完成模型查询、加载和卸载，适合希望避免反复输入命令的 Windows 用户。

> [!NOTE]
> 本项目不是 Ollama 官方应用，也不负责下载或管理模型文件。请先安装 [Ollama](https://ollama.com/) 并至少下载一个模型。

## 特性

- **服务控制**：检测并启动本机 `ollama serve` 服务。
- **本地模型发现**：自动读取 Ollama 已下载的模型列表。
- **模型加载**：选择模型并将其加载到运行内存中，使用 `keep_alive = -1` 保持加载状态。
- **模型卸载**：将选中的运行模型从内存及其占用的显存中卸载，不删除本地模型文件。
- **运行状态查看**：显示 Ollama 当前已加载的模型。
- **进程关闭**：确认后关闭全部 `ollama*` 相关进程，包括桌面程序和模型运行进程。
- **自动状态检测**：每 3 秒检查一次 Ollama 服务是否可用。
- **独立运行**：提供无控制台窗口的 Windows EXE，也可直接运行 PowerShell 源码。

## 快速开始

### 使用 EXE

1. 安装并启动过一次 [Ollama](https://ollama.com/)。
2. 使用 Ollama 下载至少一个模型，例如：

```powershell
ollama pull qwen3:8b
```

3. 下载或打开发布包中的 `OllamaManager.exe`。
4. 点击 **Start service** 启动服务，然后从下拉列表中选择模型。

> [!IMPORTANT]
> 当前 EXE 未进行数字签名。Windows 首次运行时可能显示“未知发布者”；你可以改为检查源码后从源码运行或自行构建。

## 运行要求

| 项目 | 要求 |
|---|---|
| 操作系统 | Windows 10 或 Windows 11 |
| Ollama | 已安装，并能通过 `ollama` 命令或默认安装路径找到 |
| PowerShell | Windows PowerShell 5.1 或更高版本，仅源码运行时需要 |
| 本地 API | 默认地址 `http://127.0.0.1:11434` |
| 模型 | 至少一个已通过 Ollama 下载的本地模型 |

脚本会依次检查：

1. `PATH` 中的 `ollama.exe` 或 `ollama`；
2. `%LOCALAPPDATA%\Programs\Ollama\ollama.exe`；
3. `%LOCALAPPDATA%\Ollama\ollama.exe`；
4. `%ProgramFiles%\Ollama\ollama.exe`。

## 使用方法

### 启动服务

点击 **Start service**。如果服务已经运行，工具会直接刷新状态；否则会在后台执行 `ollama serve`，并最多等待 20 秒。

### 加载模型

1. 在 **Local models** 下拉列表中选择模型。
2. 点击 **Load model**。
3. 等待模型出现在 **Loaded models** 列表中。

加载操作通过 Ollama `/api/generate` 接口发送以下语义的请求：

```json
{
  "model": "选择的模型",
  "stream": false,
  "keep_alive": -1
}
```

这会让 Ollama 保持模型加载状态，直到你主动卸载模型或关闭服务。

### 从显存和内存中卸载模型

1. 在 **Loaded models** 列表中选择模型。
2. 点击 **Unload model**。

工具会将 `keep_alive` 设置为 `0`。这只会释放模型的运行内存和显存占用，不会删除模型文件；以后仍可重新加载。

### 关闭全部 Ollama 进程

点击 **Stop all**，然后确认操作。工具会强制结束名称匹配 `ollama*` 的全部进程。

> [!WARNING]
> 该操作会同时关闭 Ollama 桌面程序、服务和所有已加载模型。如果部分进程以更高权限运行，你可能需要以管理员身份启动 Ollama Manager。

## 从源码运行

克隆或下载仓库后，在项目目录执行：

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -STA -File ".\OllamaManager.ps1"
```

源码版会读取同目录下的 `OllamaManager.ico` 作为窗口图标。打包版会在外部图标不存在时读取 EXE 内置图标。

## 构建 EXE

项目使用 [ps2exe](https://www.powershellgallery.com/packages/ps2exe/1.0.18) `1.0.18` 构建 Windows GUI EXE。下面的步骤把模块保存到项目目录，不会安装到当前用户的 PowerShell 模块目录。

使用 PowerShell 7 下载项目本地依赖：

```powershell
$toolsPath = Join-Path $PWD 'tools'
New-Item -ItemType Directory -Path $toolsPath -Force | Out-Null
Save-PSResource -Name ps2exe -Version 1.0.18 -Path $toolsPath -TrustRepository
```

导入模块并构建：

```powershell
Import-Module .\tools\ps2exe\1.0.18\ps2exe.psd1 -Force
New-Item -ItemType Directory -Path .\dist -Force | Out-Null

Invoke-PS2EXE `
    -InputFile .\OllamaManager.ps1 `
    -OutputFile .\dist\OllamaManager.exe `
    -IconFile .\OllamaManager.ico `
    -Title 'Ollama Manager' `
    -Description 'Manage the local Ollama service and loaded models' `
    -Product 'Ollama Manager' `
    -Version '1.0.0.0' `
    -NoConsole `
    -STA `
    -DPIAware `
    -SupportOS
```

生成文件位于：

```text
dist/OllamaManager.exe
```

## 工作原理

Ollama Manager 不会直接操作显卡驱动。它使用 Ollama 提供的本地 HTTP API管理模型生命周期：

| API | 用途 |
|---|---|
| `GET /api/version` | 检查服务状态 |
| `GET /api/tags` | 读取本地模型 |
| `GET /api/ps` | 读取当前已加载模型 |
| `POST /api/generate` | 使用 `keep_alive` 加载或卸载模型 |

界面由 Windows 自带的 `.NET System.Windows.Forms` 和 `System.Drawing` 提供，不依赖 Electron、Python 或第三方 GUI 框架。

## 项目结构

```text
ollama-manager/
├── OllamaManager.ps1       # WinForms GUI 源码
├── OllamaManager.ico       # 源码窗口图标和 EXE 内置图标
├── README.md               # 项目说明
├── LICENSE                 # MIT 许可证
├── dist/                   # 构建产物，不纳入版本控制
└── tools/                  # 项目本地构建依赖，不纳入版本控制
```

## 故障排查

### 找不到 `ollama.exe`

确认 Ollama 已安装，然后运行：

```powershell
Get-Command ollama.exe
```

如果没有结果，请重新安装 Ollama，或将 Ollama 安装目录加入 `PATH`。

### 本地模型列表为空

先确认模型已经下载：

```powershell
ollama list
```

如果没有模型，执行 `ollama pull <模型名称>`，然后在工具中点击 **Refresh**。

### 无法卸载或关闭进程

部分 Ollama 进程可能以管理员权限运行。关闭工具后，右键 `OllamaManager.exe` 并选择“以管理员身份运行”。

### 服务使用了自定义地址

当前版本固定连接 `http://127.0.0.1:11434`。如果你修改了 `OLLAMA_HOST` 或端口，需要同步修改 `OllamaManager.ps1` 中的 `$script:ApiBase` 后重新构建。

### Windows 显示旧图标

这是 Windows 图标缓存导致的显示问题，通常不影响 EXE 内置图标。重启文件资源管理器或将新版本 EXE 使用不同文件名保存即可刷新显示。
