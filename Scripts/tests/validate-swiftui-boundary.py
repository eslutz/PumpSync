#!/usr/bin/env python3
"""Reject UIKit presentation dependencies in the PumpSync app target."""
import re
from pathlib import Path

root = Path(__file__).resolve().parents[2] / "PumpSync" / "Sources"
system_services = root / "App" / "AppSystemServices.swift"
uikit_import = re.compile(r"^\s*(?:@\S+\s+)*import\s+(?:(?:class|enum|func|struct|protocol|typealias|var)\s+)?UIKit\b")
ui_bridge = re.compile(r"\b(?:UIViewRepresentable|UIViewControllerRepresentable|UIHostingController)\b|\bColor\s*\(\s*uiColor\s*:")
system_call = re.compile(r"\b(?:UIApplication|UIDevice|UIPasteboard|UIAccessibility|UIColor|UIFont|UILabel|UIButton)\b")
violations = []
for source in sorted(root.rglob("*.swift")):
    for number, line in enumerate(source.read_text().splitlines(), 1):
        if line.lstrip().startswith("//"):
            continue
        if ui_bridge.search(line) or source != system_services and (uikit_import.search(line) or system_call.search(line)):
            violations.append(f"{source.relative_to(root)}:{number}: {line.strip()}")

if violations:
    raise SystemExit("\n".join(violations))
print("SwiftUI app boundary verified.")
