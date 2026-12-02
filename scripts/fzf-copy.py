#!/usr/bin/env python3
"""fzf-copy: 跨平台交互式检索项目或文件并将路径复制到系统剪贴板。

工作流：
  1. 确定搜索根目录（当前目录 / -p 指定目录 / -g 从 ghq 选择 / -z 从 zoxide 选择）
  2. ghq 模式下支持在阶段 1 按 Tab 直接复制项目根目录退出，按 Enter 进入阶段 2
  3. 阶段 2 使用 fd 检索根目录下所有文件（含隐藏文件，排除 .git），选中后复制路径
"""

import base64
import getopt
import locale
import os
import shutil
import subprocess
import sys
import time
from pathlib import Path

USAGE = """Usage:
  fcf              current dir, copy relative path
  fcf -a           current dir, copy absolute path
  fcf -g           choose root from ghq (Tab copies dir, Enter searches files)
  fcf -ga keyword  choose root from ghq, copy absolute path
  fcf -z           choose root from zoxide
  fcf -za keyword  choose root from zoxide, copy absolute path
  fcf -p ~/Code    search under specified path

Options:
  -a    copy absolute path
  -g    choose root from ghq
  -z    choose root from zoxide
  -p    specify search path
  -h    show help"""


def wait_if_tty() -> None:
    if sys.stdin.isatty() and sys.stdout.isatty():
        try:
            input("Press Enter to close...")
        except EOFError:
            pass


def die(msg: str) -> None:
    print(msg, file=sys.stderr)
    wait_if_tty()
    sys.exit(1)


def need(cmd: str) -> str:
    path = shutil.which(cmd)
    if not path:
        die(f"fcf: command not found: {cmd}")
    return path


def osc52_copy(text: str) -> bool:
    payload = base64.b64encode(text.encode("utf-8")).decode("ascii")
    seq = f"\033]52;c;{payload}\007"
    wrote = False
    if sys.platform != "win32":
        try:
            with open("/dev/tty", "w", encoding="utf-8") as tty:
                tty.write(seq)
                tty.flush()
            wrote = True
        except OSError:
            pass
    if not wrote:
        try:
            sys.stdout.write(seq)
            sys.stdout.flush()
            wrote = True
        except OSError:
            return False
    # 留出短暂缓冲，避免浮窗随进程退出立即关闭时截断 OSC 52 序列
    time.sleep(0.05)
    return True


def _write_local_clipboard(text: str) -> bool:
    try:
        if sys.platform == "darwin" and shutil.which("pbcopy"):
            subprocess.run(["pbcopy"], input=text.encode("utf-8"), check=True)
            return True

        if sys.platform == "win32":
            if shutil.which("clip.exe"):
                enc = locale.getpreferredencoding(False) or "utf-8"
                subprocess.run(["clip.exe"], input=text.encode(enc, errors="replace"), check=True)
                return True
            if shutil.which("powershell"):
                subprocess.run(
                    ["powershell", "-NoProfile", "-Command", "$input | Set-Clipboard"],
                    input=text.encode("utf-8"),
                    check=True,
                )
                return True
            return False

        if os.environ.get("WAYLAND_DISPLAY") and shutil.which("wl-copy"):
            subprocess.run(["wl-copy"], input=text.encode("utf-8"), check=True)
            return True

        if os.environ.get("DISPLAY"):
            if shutil.which("xclip"):
                subprocess.run(["xclip", "-selection", "clipboard"], input=text.encode("utf-8"), check=True)
                return True
            if shutil.which("xsel"):
                subprocess.run(["xsel", "--clipboard", "--input"], input=text.encode("utf-8"), check=True)
                return True
    except (OSError, subprocess.SubprocessError):
        return False
    return False


def copy_to_clipboard(text: str) -> None:
    local_ok = _write_local_clipboard(text)
    in_rex = bool(os.environ.get("REX_BLOCK"))
    osc_ok = osc52_copy(text) if (in_rex or not local_ok) else False
    if not local_ok and not osc_ok:
        die("fcf: failed to copy to clipboard")


def short_path(p: Path) -> str:
    home = Path.home().resolve()
    try:
        resolved = p.resolve()
    except OSError:
        resolved = p

    if resolved == home:
        return "~"

    try:
        rel = resolved.relative_to(home)
        parts = rel.parts
        if len(parts) > 2:
            return f"~/.../{parts[-2]}/{parts[-1]}"
        return "~/" + "/".join(parts)
    except ValueError:
        parts = resolved.parts
        if len(parts) > 4:
            return f".../{parts[-2]}/{parts[-1]}"
        return str(resolved)


def run_fzf(input_text: str, extra_args: list[str], cwd: str | None = None) -> tuple[int, str]:
    proc = subprocess.run(
        ["fzf", *extra_args],
        input=input_text,
        stdout=subprocess.PIPE,
        text=True,
        encoding="utf-8",
        errors="replace",
        cwd=cwd,
    )
    return proc.returncode, proc.stdout


def main() -> int:
    try:
        opts, pos_args = getopt.getopt(sys.argv[1:], "azgp:h")
    except getopt.GetoptError as exc:
        print(f"fcf: {exc}", file=sys.stderr)
        print(USAGE, file=sys.stderr)
        return 1

    use_abs = False
    use_zoxide = False
    use_ghq = False
    copy_root = False
    root = os.getcwd()

    for opt, val in opts:
        if opt == "-a":
            use_abs = True
        elif opt == "-z":
            use_zoxide = True
        elif opt == "-g":
            use_ghq = True
        elif opt == "-p":
            root = val
        elif opt == "-h":
            print(USAGE)
            return 0

    need("fzf")
    need("fd")

    if use_ghq:
        if shutil.which("ghq"):
            ghq_res = subprocess.run(
                ["ghq", "list"],
                stdout=subprocess.PIPE,
                stderr=subprocess.PIPE,
                text=True,
                encoding="utf-8",
                errors="replace",
                check=True,
            )
            code, out = run_fzf(
                ghq_res.stdout,
                [
                    f"--query={' '.join(pos_args)}",
                    "--style=full",
                    "--border=none",
                    "--layout=reverse",
                    "--padding=1,2",
                    "--input-label", " fzf-copy ",
                    "--input-label-pos", "3",
                    "--list-label", " ghq ",
                    "--list-label-pos", "3",
                    "--footer-border=none",
                    "--footer", "Enter: search files   Tab: copy dir   Esc: quit",
                    "--delimiter=/",
                    "--nth=-2,-1",
                    "--prompt", "> ",
                    "--expect=tab",
                ],
            )
            if code in (1, 130):
                return 0
            if code != 0:
                die(f"fcf: fzf failed with exit code {code}")

            lines = out.splitlines()
            key = lines[0] if len(lines) > 0 else ""
            selected = lines[1] if len(lines) > 1 else ""
            if not selected:
                return 0

            root = subprocess.check_output(
                ["ghq", "list", "-p", "--exact", selected],
                text=True,
                encoding="utf-8",
                errors="replace",
            ).strip()
            if key == "tab":
                copy_root = True
        else:
            print("fcf: ghq not found, falling back to current directory", file=sys.stderr)
    elif use_zoxide:
        need("zoxide")
        zox_res = subprocess.run(
            ["zoxide", "query", "-l", *pos_args],
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            text=True,
            encoding="utf-8",
            errors="replace",
        )
        code, out = run_fzf(
            zox_res.stdout,
            [
                "--style=full",
                "--border=none",
                "--layout=reverse",
                "--padding=1,2",
                "--input-label", " fzf-copy ",
                "--input-label-pos", "3",
                "--list-label", " zoxide ",
                "--list-label-pos", "3",
                "--footer-border=none",
                "--footer", "Enter: search files   Esc: quit",
                "--prompt", "> ",
            ],
        )
        if code in (1, 130):
            return 0
        if code != 0:
            die(f"fcf: fzf failed with exit code {code}")
        root = out.strip()
        if not root:
            return 0

    root_path = Path(os.path.expanduser(root))
    if not root_path.is_dir():
        die(f"fcf: not a directory: {root}")
    root_real = str(root_path.resolve())

    if copy_root:
        copy_to_clipboard(root_real)
        print(f"Copied: {root_real}")
        return 0

    fd_res = subprocess.run(
        ["fd", "-t", "f", "-H", "-E", ".git"],
        cwd=root_real,
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
        text=True,
        encoding="utf-8",
        errors="replace",
        check=True,
    )

    code, out = run_fzf(
        fd_res.stdout,
        [
            "--style=full",
            "--border=none",
            "--layout=reverse",
            "--padding=1,2",
            "--input-label", " fzf-copy ",
            "--input-label-pos", "3",
            "--list-label", f" {short_path(Path(root_real))} ",
            "--list-label-pos", "3",
            "--footer-border=none",
            "--footer", "Enter: copy path   Esc: quit",
            "--prompt", "> ",
        ],
        cwd=root_real,
    )
    if code in (1, 130):
        return 0
    if code != 0:
        die(f"fcf: fzf failed with exit code {code}")

    selected_file = out.strip()
    if not selected_file:
        return 0

    result = os.path.join(root_real, selected_file) if use_abs else selected_file
    copy_to_clipboard(result)
    print(f"Copied: {result}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
