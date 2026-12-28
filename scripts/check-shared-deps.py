#!/usr/bin/env python3
"""Shared 层的越界依赖闸门 —— 拦住「Shared 引用了 Services 的符号」这类编译错误。

背景（Codemagic 2026-12 编译失败）：
  `Sources/Shared` 会被 **Widget target 单独编译**（project.yml: SkyAppWidget.sources =
  Sources/Widget + Sources/Shared），主 target 的 Services / Features / DesignSystem 它看不到。
  所以 Shared 里出现 `APIJSON`（定义在 Sources/Services/APIClient.swift）这种引用，
  主 target 编得过、Widget 直接炸 —— 而且 Linux 上没有编译器，只能靠文本闸门拦。

检查法：把 Shared 下每个 .swift 的类型名引用（大写开头的标识符）收集起来，
逐个确认它要么在 `Sources/Shared` 里有定义，要么是 Swift/Foundation 的标准类型。

用法：`python3 scripts/check-shared-deps.py`（全绿退出码 0）
"""
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SHARED = ROOT / "Sources" / "Shared"

# 只扫本批新增的活动日历模型（范围收窄：Shared 里既有文件的历史情况不在本闸门管辖内）
TARGETS = sorted(SHARED.glob("Models/Activity*.swift"))

# Swift / Foundation 标准类型（Shared 可以随便用）
STD = set("""
String Int Int64 Int32 Double Float Bool CGFloat Data Date URL URLRequest URLSession
URLComponents URLQueryItem URLSessionConfiguration UUID TimeZone Calendar DateComponents
Locale JSONDecoder JSONEncoder Decoder Encoder CodingKey KeyedDecodingContainer
KeyedEncodingContainer Decodable Encodable Codable Equatable Hashable Identifiable Sendable
CaseIterable Set Array Dictionary Optional Result Error Character Substring Void Never Any
Self Type Foundation Swift StaticString
""".split())

# 泛型占位符（`K` / `T` / `U` 这类单个大写字母）不算类型引用
GENERIC = {"T", "U", "K", "V", "S", "E", "A", "B"}


def strip(src: str) -> str:
    """去掉字符串字面量与注释，避免它们被当成类型引用。"""
    out = []
    i = 0
    n = len(src)
    while i < n:
        if src[i] == '"' and (i == 0 or src[i - 1] != '\\'):
            j = i + 1
            while j < n:
                if src[j] == '\\':
                    j += 2
                    continue
                if src[j] == '"':
                    break
                j += 1
            out.append('""')
            i = j + 1
            continue
        out.append(src[i])
        i += 1
    text = ''.join(out)
    text = re.sub(r'/\*.*?\*/', '', text, flags=re.S)
    text = re.sub(r'//[^\n]*', '', text)
    return text


def main() -> int:
    if not TARGETS:
        print("没找到 Sources/Shared/Models/Activity*.swift")
        return 1

    defined = set()
    for f in SHARED.rglob("*.swift"):
        src = strip(f.read_text(encoding="utf-8"))
        defined |= set(re.findall(r'\b(?:struct|enum|class|protocol|typealias|actor)\s+(\w+)', src))
        defined |= set(re.findall(r'^\s*extension\s+(\w+)', src, re.M))

    errors = []
    for f in TARGETS:
        src = strip(f.read_text(encoding="utf-8"))
        for name in sorted(set(re.findall(r'\b([A-Z][A-Za-z0-9_]*)\b', src))):
            if name in STD or name in defined or name in GENERIC:
                continue
            errors.append(f"{f.relative_to(ROOT)}: `{name}` 在 Sources/Shared 里没有定义（Widget target 看不到 Services/Features）")

    if errors:
        print(f"✗ 发现 {len(errors)} 个越界引用：")
        for e in errors:
            print("  " + e)
        return 1

    print(f"✓ 全部通过（{len(TARGETS)} 个 Shared 模型文件，无越界符号引用）")
    return 0


if __name__ == '__main__':
    sys.exit(main())
