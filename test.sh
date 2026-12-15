#!/bin/bash
# 解析器单元测试：不需要网络，不需要真实 Canvas 账号
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p .build
echo "编译测试…"
swiftc -O -swift-version 5 Sources/ICSParser.swift Tests/main.swift -o .build/parser-tests
echo "运行测试…"
.build/parser-tests
