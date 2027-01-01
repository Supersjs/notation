#!/usr/bin/env bash
# Notation 简体中文汉化版 iOS 构建脚本（需在 macOS + Xcode 环境运行）
# 用法：先将本补丁包内的文件覆盖到 nfa04/notation 仓库根目录，然后执行：
#   bash build_chinese_ios.sh
set -euo pipefail

cd "$(dirname "$0")"

echo "[1/4] 检查中文词条表..."
dart analyze lib/l10n/chinese.dart
dart run tool/translation_todo.dart zh --check

echo "[2/4] 获取 Flutter 依赖..."
flutter pub get

echo "[3/4] 校验语言表一致性..."
flutter test test/l10n_languages_test.dart

echo "[4/4] 构建未签名 IPA..."
flutter build ios --release --no-codesign

echo "完成。IPA 位于 build/ios/iphoneos/Runner.app，"
echo "可用 Impactor / iloader / SideStore 对该 .app 打包并签名，"
echo "安装后在 Notation「设置 → 语言」中选择「简体中文」。"
