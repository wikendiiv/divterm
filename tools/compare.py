#!/usr/bin/python3 -I
"""Rust の本物と、Lean の写しを比べる。決まりの関数に、全部の入力を流し、答えを字のまま突き合わせる。"""
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent


def said(*command):
    done = subprocess.run(command, cwd=ROOT, capture_output=True, text=True)
    if done.returncode != 0:
        sys.exit(f"{command[0]} が動きません：{done.stderr.strip()[-400:]}")
    return done.stdout.splitlines()


def main():
    rust = said("cargo", "run", "--quiet", "-p", "divterm-host", "--", "table")
    lean = said("lake", "env", "lean", "--run", "Compare.lean")
    if rust == lean and rust:
        return 0
    differing = [f"  Rust：{a}\n  Lean：{b}" for a, b in zip(rust, lean) if a != b]
    print(f"Rust と Lean の答えが違います（Rust {len(rust)} 行、Lean {len(lean)} 行）")
    print("\n".join(differing[:10]))
    return 1


if __name__ == "__main__":
    sys.exit(main())
