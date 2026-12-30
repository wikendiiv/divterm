#!/usr/bin/python3 -I
"""コードの形を見る。clippy や swift format では見られない決まりだけを、ここで見る。

  tools/lint.py <ファイル> …   そのファイルだけ
  tools/lint.py --all          全部
  tools/lint.py --deep         全部と、clippy・swift format・Lean の組み立て（コミットの前）
  tools/lint.py --hook         Claude Code が書いた直後。標準入力の JSON から、ファイルを知る
  tools/lint.py --stop         Claude Code が手を止める前。前に通った時から変わっていれば、--deep と同じ

置き場で、決まりがゆるむ：
  prim.rs・prim/   生の型を包む所。生の型を使ってよい
  edge.rs・edge/   OS・端末・通信・画面に触る所。生の型と、書き換えてよい
  step.rs・step/   状態遷移。公開の関数ごとに、Lean の証明の名前が要る
"""
import hashlib
import json
import os
import re
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SKIPPED = {".git", ".lake", "target", ".build", "build", "vendor", "node_modules"}
RUST_RAW = r"\b(?:[ui](?:8|16|32|64|128|size)|f32|f64|char|str|String)\b"
SWIFT_RAW = r"\b(?:U?Int(?:8|16|32|64)?|Double|Float|CGFloat|String|Character)\b"
MOST_OPTIONS = 2


def bare(text, is_lean=False):
    """注釈と文字列の中身を、行と桁を変えずに空白にする。"""
    marks = r"--[^\n]*|/-.*?-/" if is_lean else r"//[^\n]*|/\*.*?\*/"
    words = r'"""(?:.*?)"""|r#+".*?"#+|"(?:\\.|[^"\\])*"' + ("" if is_lean else r"|'(?:\\.|[^'\\\n])'")
    blank = lambda found: re.sub(r"[^\n]", " ", found.group())
    return re.sub(f"{words}|{marks}", blank, text, flags=re.S)


def body(text, start, pair="{}"):
    """`start` の括弧の、中身と終わり。"""
    depth = 0
    for at in range(start, len(text)):
        depth += (text[at] == pair[0]) - (text[at] == pair[1])
        if depth == 0:
            return text[start + 1 : at], at
    return text[start + 1 :], len(text)


class File:
    def __init__(self, path):
        self.path = path.resolve()
        self.name = str(self.path.relative_to(ROOT))
        self.raw = self.path.read_text(encoding="utf-8", errors="replace")
        self.text = bare(self.raw, path.suffix == ".lean")
        places = {part.lower() for part in Path(self.name).with_suffix("").parts}
        self.is_edge, self.is_prim, self.is_step = ("edge" in places, "prim" in places, "step" in places)
        self.bad = []

    def say(self, at, rule, why):
        self.bad.append((self.name, self.text.count("\n", 0, at) + 1, rule, why))

    def each(self, pattern, rule, why):
        for found in re.finditer(pattern, self.text):
            self.say(found.start(), rule, why)


def rust(file, proofs):
    file.each(r"#\[(?:\w+::)?test\]|#\[cfg\(test\)\]", "試験", "試験は Lean に書く")
    if file.is_prim:
        file.each(r"\bstruct\s+\w+(?:<[^>]*>)?\s*\(\s*pub\b", "生の型", "包んだ中身を公開しない。作る関数で確かめる")
    if not file.is_edge and not file.is_prim:
        file.each(r"#!?\[(?:allow|expect)\(", "抜け道", "lint を外さない。OS や通信に触るなら edge/、生の型を包むなら prim.rs へ")
        rust_raw(file)
    if not file.is_edge:
        file.each(r"\bstatic\s+mut\b|\b(?:Ref)?Cell\s*<|\b(?:Mutex|RwLock|OnceCell|OnceLock|LazyLock)\s*<|\bAtomic[A-Z]\w+",
                  "書き換え", "隠れた状態を持たない。状態は受け取って、次の状態を返す")
        for found in re.finditer(r"\bfn\s+\w+[^;{]*", file.text):
            if re.search(r"&\s*(?:'\w+\s+)?mut\b", found.group()) and "Formatter" not in found.group():
                file.say(found.start(), "書き換え", "&mut を取らない。`fn step(self, …) -> Self` の形にする")
    if file.is_step:
        for found in re.finditer(r"\bpub\s+(?:const\s+)?fn\s+(\w+)", file.text):
            above = []
            for line in reversed(file.raw[: file.raw.rfind("\n", 0, found.start()) + 1].splitlines()):
                if not re.match(r"\s*(///|#\[)", line):
                    break
                above.append(line)
            told = re.search(r"証明：([\w.、, ]+)", "\n".join(above))
            names = re.findall(r"[\w.]+", told.group(1)) if told else []
            if not names:
                file.say(found.start(), "証明", f"遷移 {found.group(1)} の上に `/// 証明：<Lean の定理の名前>` を書く")
            for name in names:
                if name.split(".")[-1] not in proofs:
                    file.say(found.start(), "証明", f"定理 {name} が Proofs/ にない")


def rust_raw(file):
    why = "生の型を使わない。prim.rs で意味のある型に包む"
    is_bool = "真偽でなく、名前のある直和型にする"
    for found in re.finditer(r"\bfn\s+\w+[^;{]*", file.text):
        head, _, gives = found.group().partition("->")
        if re.search(RUST_RAW, found.group()):
            file.say(found.start(), "生の型", why)
        if re.search(r"\bbool\b", head):
            file.say(found.start(), "真偽", is_bool)
    for found in re.finditer(r"\b(struct|enum)\s+(\w+)[^;{(]*([{(])", file.text):
        inside, _ = body(file.text, found.end() - 1, "{}" if found.group(3) == "{" else "()")
        if re.search(RUST_RAW, inside):
            file.say(found.start(), "生の型", f"{found.group(2)}：{why}")
        if re.search(r"\bbool\b", inside):
            file.say(found.start(), "真偽", f"{found.group(2)}：{is_bool}")
        if found.group(1) == "struct" and len(re.findall(r":\s*Option\s*<", inside)) > MOST_OPTIONS:
            file.say(found.start(), "ありえない状態", f"{found.group(2)}：Option が {MOST_OPTIONS} 個を超える。同時に起きる組だけを、直和型にする")


def swift(file, _):
    file.each(r"@Test\b|\bXCTestCase\b", "試験", "試験は Lean に書く")
    if file.is_edge:
        return
    file.each(r"\bmutating\s+func\b|\binout\b", "書き換え", "状態は受け取って、次の状態を返す")
    file.each(r"\b(?:final\s+)?class\s+[A-Z]\w*", "書き換え", "状態を持つ class は Edge/ に置く")
    file.each(r"(?<!@unknown )\bdefault\s*:", "その他", "switch で全部の場合を書く")
    if file.is_prim:
        return
    for found in re.finditer(r"\bfunc\s+\w+[^{\n]*(?:\n[^{\n]*)*?(?=\{|\n\s*\n|$)", file.text):
        head, _, _ = found.group().partition("->")
        if re.search(SWIFT_RAW, found.group()):
            file.say(found.start(), "生の型", "Prim.swift で意味のある型に包む")
        if re.search(r"\bBool\b", head):
            file.say(found.start(), "真偽", "真偽でなく、名前のある直和型にする")
    for found in re.finditer(r"\b(let|var)\s+\w+\s*:\s*([^={\n]+)(.*)", file.text):
        if re.search(SWIFT_RAW + r"|\bBool\b", found.group(2)):
            file.say(found.start(), "生の型", "Prim.swift か、直和型にする")
        if found.group(1) == "var" and "{" not in found.group(3):
            file.say(found.start(), "書き換え", "let にして、替えた写しを返す")


def lean(file, _):
    file.each(r"\bsorry\b|\badmit\b|\bnative_decide\b|(?m:^\s*(?:private\s+)?axiom\b)|\bimplemented_by\b|\bunsafe\b",
              "証明", "証明を飛ばさない")


KINDS = {".rs": rust, ".swift": swift, ".lean": lean}


def every():
    for folder, inner, names in os.walk(ROOT):
        inner[:] = sorted(name for name in inner if name not in SKIPPED)
        yield from (Path(folder) / name for name in sorted(names) if Path(name).suffix in KINDS)


def look(paths):
    proofs = set()
    for path in (ROOT / "Proofs").rglob("*.lean"):
        proofs |= set(re.findall(r"\btheorem\s+(?:[\w.]+\.)?(\w+)", bare(path.read_text(encoding="utf-8"), True)))
    bad = []
    for path in paths:
        file = File(path)
        KINDS[path.suffix](file, proofs)
        bad += file.bad
    return [f"{name}:{line}：[{rule}] {why}" for name, line, rule, why in sorted(set(bad))]


def run(*words):
    path = os.pathsep.join([str(Path.home() / ".cargo/bin"), str(Path.home() / ".elan/bin"), "/opt/homebrew/bin", "/usr/bin:/bin:/usr/sbin:/sbin"])
    done = subprocess.run(words, cwd=ROOT, capture_output=True, text=True, env={**os.environ, "PATH": path})
    return [] if done.returncode == 0 else [f"$ {' '.join(words)}", (done.stdout + done.stderr).strip()[-6000:]]


def deep():
    files = list(every())
    bad = look(files)
    if bad:
        return bad
    kinds = {path.suffix for path in files}
    if ".rs" in kinds:
        bad += run("cargo", "fmt", "--all", "--check")
        bad += run("cargo", "clippy", "--quiet", "--workspace", "--all-targets", "--", "-D", "warnings")
    if ".swift" in kinds:
        bad += run("swift", "format", "lint", "--strict", "--parallel", *(str(path) for path in files if path.suffix == ".swift"))
    if ".lean" in kinds:
        bad += run("lake", "build")
    if not bad and {".lean", ".rs"} <= kinds:
        # 証明は Lean の写しについてのもの。本物の Rust が、同じ答えを出すかを比べる
        bad += run(str(ROOT / "tools" / "compare.py"))
    return bad


def shape():
    """今のコードの指紋。"""
    mark = hashlib.sha256()
    extra = [ROOT / name for name in ("Cargo.toml", "Cargo.lock", "clippy.toml", "lakefile.toml", "tools/lint.py")]
    for path in [*every(), *extra]:
        if path.is_file():
            mark.update(f"{path}\0".encode() + path.read_bytes())
    return mark.hexdigest()


def main(words):
    order = words[0] if words else "--all"
    if order in ("--hook", "--stop"):
        told = json.load(sys.stdin)
    if order == "--hook":
        name = told.get("tool_input", {}).get("file_path") or ""
        path = Path(name).resolve() if name else ROOT
        if path.suffix not in KINDS or not path.is_file() or ROOT not in path.parents or SKIPPED & set(path.relative_to(ROOT).parts):
            return 0
        bad = look([path])
    elif order == "--stop":
        # 2 度続けて止めると、直せない時に終われない。コミットの所で、もう一度止まる
        stamp = ROOT / ".git" / "lint-passed"
        now = shape()
        if told.get("stop_hook_active") or (stamp.is_file() and stamp.read_text() == now):
            return 0
        bad = deep()
        if not bad and stamp.parent.is_dir():
            stamp.write_text(now)
    elif order == "--deep":
        bad = deep()
    elif order == "--all":
        bad = look(every())
    else:
        bad = look([Path(word).resolve() for word in words])
    if not bad:
        return 0
    print("コードの形の決まりに合いません。直してください（決まりは tools/lint.py の頭）\n" + "\n".join(bad), file=sys.stderr)
    return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
