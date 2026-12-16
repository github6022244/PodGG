# podgg

一个简化 CocoaPods 库创建与管理的命令行工具，专为 iOS 开发者设计，简化 Pod 库的创建、版本管理和上传流程。

## 介绍

`podgg` 是一个实用的命令行工具，旨在简化 iOS/macOS 开发者使用 CocoaPods 的工作流程。它提供了直观的命令集，帮助你快速创建 Pod 库、管理版本并上传到私有 Spec 仓库，减少重复操作和配置工作。

> **重要提示**：CocoaPods 官方 Trunk 源已于 2026 年 12 月 2 日永久转为只读模式，不再接受新的 Pod 或版本提交。因此，`podgg` 目前已**不支持向官方源 push**，仅支持上传到**私有 Spec 仓库**。现有已发布的 Pod 仍可正常安装，但无法再通过 Trunk 发布新版本。

主要功能：
- 一键创建符合规范的 Pod 库结构
- 简化版本管理和 Git 配置
- 智能处理上传过程中的常见问题（如 CDN 错误、网络超时）
- 支持私有 Spec 仓库的添加、选择与上传

## 安装

使用以下命令一键安装：
```
curl -fsSL https://gitee.com/6022463/PodGG/raw/master/install.sh | bash
```

## 使用方法

### 创建新 Pod 库
```
podgg create
```
按照提示输入 Pod 名称和仓库地址，工具会自动创建完整的 Pod 库结构、配置 Git 并自动进入项目目录。

### 上传 Pod 库
```
podgg upload
```
在 Pod 库目录（或其父目录）执行，工具会自动检测项目、验证配置并上传到**私有 Spec 仓库**。脚本会引导你选择或新增私有 Spec 源，并可选配置额外的依赖解析源。

> 注意：`upload` 命令不再支持向 CocoaPods 官方 Trunk 源推送。如果你需要发布到官方源，请使用 `pod trunk push`（但官方源已停止接受新提交）。

### 查看帮助
```
podgg help
```
显示所有可用命令和使用说明。

### 安装为系统命令
```
podgg install
```
将工具安装为系统全局命令（通常无需手动执行，安装脚本会自动处理）。

### 卸载
```
podgg uninstall
```
从系统中移除工具。

## 更新

如需更新到最新版本，只需重新执行安装命令即可：
```
curl -fsSL https://gitee.com/6022463/PodGG/raw/master/install.sh | bash
```