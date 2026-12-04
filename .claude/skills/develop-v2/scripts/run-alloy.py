#!/usr/bin/env python3
"""Alloy の仕様を Alloy 6.2.0 で、手元の Docker で検査する。

使い方:
  python3 -I run-alloy.py <spec.als> [--command <名前>] [--timeout <秒>] [--jar <path>]

- `--command` を省くと、すべてのコマンドを走らせる（Alloy の `-c *`）。`--timeout` の既定は DEFAULT_TIMEOUT 秒。
- `--jar`: 使う Alloy の jar（ダウンロードしない）。省くと JAR_URL から curl で一時ファイルに取り、
  SHA-256 が JAR_SHA256 と合うときだけ `${XDG_CACHE_HOME:-~/.cache}/develop-v2/alloy-6.2.0.jar` に置く。

Alloy は Docker のイメージ IMAGE で `java -jar <jar> exec -f -q -t json -o <out> -c <コマンド> <spec>` として
走らせる。仕様のディレクトリと jar は読み取り専用で mount し、Alloy の出力（`receipt.json` と解のファイル）は
仕様のディレクトリの外のホストの一時ディレクトリに書かせ、読んだら消す。時間切れでは
`docker kill <名前>` でコンテナを止める（`docker run` のプロセスを止めるだけではコンテナが残るため）。

`exec` は反例があっても終了コード 0 で終わるので、結果は `receipt.json` から読む。`receipt.json` の
`commands` は名前をキーにした object で、各コマンドは `name`・`type`（check / run）・`source`
（`check Foo for 4`。`expect` は含まない）と、`expects`（`expect` 無しで -1、`expect 1` で 1、`expect 0` では
欄そのものが無い）を持ち、解があるときだけ `solution`（各要素に `instances`）を持つ。構文エラーでは
`receipt.json` が書かれず、Java の例外が標準エラーに出る。arm64 のコンテナで出る
`ERROR kodkod.solvers.api.NativeCode - findPlatform unknown Linux aarch64` は、SAT4J で解けるので無視する。

出力は標準出力への JSON 1 つ: { module, at, result, commands, violation, seconds, detail, error }。
result は ok / violation / timeout / error。commands は各コマンドの { name, type, result（holds /
counterexample / instance / no_instance）, expected（expect を書いたコマンドだけ。結果が expect と合えば true）,
scope（source の `for` から後。読めなければ null）}。violation（最初の違反だけ）は { kind（counterexample /
no_instance / expectation）, command, instance（解の最初の instance。無ければ null）, text }。
text は、違反に解があるとき、同じ jar・同じ mount で `-t text -o - -c <violation.command>` に変えてもう一度
走らせた標準出力（取れなければ null、理由は detail。result・kind・終了コードは 1 回目のまま）。解の無い違反
では走らせず null。2 回目の時間の上限は残りの持ち時間（全体の上限は延ばさない）。Alloy 6.2.0 の
`receipt.json` の `instances[].values` はアトムがずれることがある（`skolems` は正しい）ので、反例は text で読む。
判定: expect の無い check は反例が無ければよく、run は例があればよい。expect 1 は解があればよく、
expect 0 は解が無ければよい。
終了コード: 0 = 違反なし、1 = 違反あり、2 = 走らせられない・時間切れ・読めない出力。
"""
import argparse
import datetime
import hashlib
import json
import os
import pathlib
import re
import shutil
import subprocess
import sys
import tempfile
import time
import uuid

DEFAULT_TIMEOUT = 600
IMAGE = "eclipse-temurin:21-jre"
JAR_VERSION = "6.2.0"
JAR_NAME = f"alloy-{JAR_VERSION}.jar"
JAR_URL = (
    f"https://github.com/AlloyTools/org.alloytools.alloy/releases/download/v{JAR_VERSION}/"
    "org.alloytools.alloy.dist.jar"
)
JAR_SHA256 = "6b8c1cb5bc93bedfc7c61435c4e1ab6e688a242dc702a394628d9a9801edb78d"
CONTAINER_JAR = "/opt/alloy.jar"
CONTAINER_SPEC = "/spec"
CONTAINER_OUT = "/out"
DOWNLOAD_TIMEOUT = 300
KILL_TIMEOUT = 30
DETAIL_LINES = 20
SCOPE_RE = re.compile(r"\bfor\b.*$", re.S)
COMMENT_RE = re.compile(r"/\*.*?\*/|--[^\n]*|//[^\n]*", re.S)


class Failure(Exception):
    """走らせられない（終了コード 2、result: error）。"""


def cache_dir():
    base = os.environ.get("XDG_CACHE_HOME") or os.path.join(os.path.expanduser("~"), ".cache")
    return pathlib.Path(base) / "develop-v2"


def sha256(path):
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


def ensure_jar():
    """キャッシュの jar を返す。無ければ（または中身が違えば）ダウンロードして確かめてから置く。"""
    target = cache_dir() / JAR_NAME
    if target.is_file() and sha256(target) == JAR_SHA256:
        return target
    curl = shutil.which("curl")
    if not curl:
        raise Failure("curl が見つかりません（Alloy の jar をダウンロードできません。--jar で渡せます）")
    target.parent.mkdir(parents=True, exist_ok=True)
    fd, tmp = tempfile.mkstemp(prefix=".alloy-", suffix=".part", dir=str(target.parent))
    os.close(fd)
    try:
        try:
            r = subprocess.run(
                [curl, "-fsSL", "--retry", "2", "-o", tmp, JAR_URL],
                capture_output=True,
                text=True,
                timeout=DOWNLOAD_TIMEOUT,
            )
        except subprocess.TimeoutExpired:
            raise Failure(f"Alloy の jar のダウンロードが {DOWNLOAD_TIMEOUT} 秒で終わりませんでした")
        if r.returncode != 0:
            raise Failure(f"Alloy の jar のダウンロードに失敗しました: {r.stderr.strip() or r.returncode}")
        got = sha256(tmp)
        if got != JAR_SHA256:
            raise Failure(f"ダウンロードした Alloy の jar の SHA-256 が違います: {got}（期待: {JAR_SHA256}）")
        os.replace(tmp, target)
        return target
    finally:
        if os.path.exists(tmp):
            os.unlink(tmp)


def build_docker_args(name, spec, jar, out_dir, command, fmt="json", output=CONTAINER_OUT):
    """docker run の引数。fmt は Alloy の `-t`、output は `-o`（`-` で標準出力）。"""
    spec_dir = spec.parent
    for p in (spec_dir, jar, out_dir):
        if ":" in str(p):
            raise Failure(f"パスに ':' を含むものは mount できません: {p}")
    return [
        "run",
        "--rm",
        "--name",
        name,
        "-v",
        f"{spec_dir}:{CONTAINER_SPEC}:ro",
        "-v",
        f"{jar}:{CONTAINER_JAR}:ro",
        "-v",
        f"{out_dir}:{CONTAINER_OUT}",
        "-w",
        CONTAINER_SPEC,
        IMAGE,
        "java",
        "-jar",
        CONTAINER_JAR,
        "exec",
        "-f",
        "-q",
        "-t",
        fmt,
        "-o",
        output,
        "-c",
        command or "*",
        spec.name,
    ]


class Timeout(Exception):
    """コンテナが時間内に終わらなかった（コンテナは止めた）。args: (stdout, stderr)。"""


def run_container(docker, name, args, timeout):
    """docker run を走らせ、(stdout, stderr, returncode) を返す。時間切れでは `docker kill <名前>` で止めて Timeout。"""
    proc = subprocess.Popen(
        [docker, *args], stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True, errors="replace"
    )
    try:
        stdout, stderr = proc.communicate(timeout=timeout)
    except (subprocess.TimeoutExpired, KeyboardInterrupt) as e:
        try:
            killed = subprocess.run([docker, "kill", name], capture_output=True, timeout=KILL_TIMEOUT).returncode == 0
        except subprocess.TimeoutExpired:
            killed = False
        if not killed:
            # コンテナがまだできていない（イメージの pull 中など）: docker run のプロセスを止め、
            # 後からできたコンテナを下の rm -f で消す。
            proc.kill()
        try:
            stdout, stderr = proc.communicate(timeout=KILL_TIMEOUT)
        except subprocess.TimeoutExpired:
            proc.kill()
            stdout, stderr = proc.communicate()
        try:
            subprocess.run([docker, "rm", "-f", name], capture_output=True, timeout=KILL_TIMEOUT)
        except subprocess.TimeoutExpired:
            pass
        if isinstance(e, KeyboardInterrupt):
            raise Failure("中断されました（コンテナを止めました）")
        raise Timeout(stdout or "", stderr or "")
    return stdout or "", stderr or "", proc.returncode


def new_name():
    return f"run-alloy-{uuid.uuid4().hex[:12]}"


def add_text(out, docker, spec, jar, out_dir, remaining):
    """解のある違反に、`-t text -c <違反のコマンド>` で走らせた本文を violation.text として付ける。
    取れなければ null のまま、理由を detail に書く。result・kind・終了コードは変えない。"""
    violation = out["violation"]
    violation["text"] = None
    if violation["instance"] is None:
        return
    if remaining <= 0:
        out["detail"] = "反例の本文（-t text）を取る時間が残っていませんでした"
        return
    name = new_name()
    args = build_docker_args(name, spec, jar, out_dir, violation["command"], fmt="text", output="-")
    try:
        stdout, stderr, rc = run_container(docker, name, args, remaining)
    except Timeout as e:
        out["detail"] = f"反例の本文（-t text）が時間内に終わりませんでした（コンテナ {name} を止めました）"
        last = tail(e.args[1]) or tail(e.args[0])
        if last:
            out["detail"] += "\n" + last
        return
    # `expect 0` の違反（解あり）では、Alloy は本文を出したうえで「satisfied against expectation」で
    # 終了コード 1 になる。そのときは本文を採る。
    if rc != 0 and not (violation["kind"] == "expectation" and stdout.strip()):
        out["detail"] = (
            f"反例の本文（-t text）を取れませんでした（docker の終了コード {rc}）\n" + (tail(stderr) or tail(stdout))
        ).rstrip()
        return
    if not stdout.strip():
        out["detail"] = "反例の本文（-t text）が空でした\n" + tail(stderr)
        out["detail"] = out["detail"].rstrip()
        return
    violation["text"] = stdout


def is_under(path, root):
    return path == root or root in path.parents


def make_out_dir(spec_dir):
    """Alloy の出力を書かせるホストの一時ディレクトリを、仕様のディレクトリの外に作る。
    既定の一時ディレクトリ（TMPDIR）が仕様のディレクトリの中なら、キャッシュのディレクトリに作る。"""
    spec_dir = spec_dir.resolve()
    for base in (None, cache_dir()):
        if base is not None:
            base.mkdir(parents=True, exist_ok=True)
            base = str(base)
        candidate = pathlib.Path(tempfile.mkdtemp(prefix="run-alloy-", dir=base)).resolve()
        if not is_under(candidate, spec_dir):
            return candidate
        shutil.rmtree(candidate, ignore_errors=True)
    raise Failure(f"出力の一時ディレクトリを仕様のディレクトリ（{spec_dir}）の外に作れません（TMPDIR と XDG_CACHE_HOME）")


def tail(text, n=DETAIL_LINES):
    lines = [line for line in text.splitlines() if line.strip()]
    return "\n".join(lines[-n:])


def first_instance(cmd):
    """解の最初の instances の最初の要素。解が無ければ None。"""
    solution = cmd.get("solution")
    if not isinstance(solution, list) or not solution:
        return None
    first = solution[0]
    instances = first.get("instances") if isinstance(first, dict) else None
    if isinstance(instances, list) and instances:
        return instances[0]
    return None


def has_solution(cmd):
    solution = cmd.get("solution")
    return isinstance(solution, list) and len(solution) > 0


def parse_scope(source):
    if not isinstance(source, str):
        return None
    # コマンドのブロック（`{ ... }`）やコメントの中の `for` を拾わない。
    body = COMMENT_RE.sub(" ", source)
    body = body[body.rfind("}") + 1:]
    m = SCOPE_RE.search(body)
    return m.group(0).strip() if m else None


def parse_receipt(receipt, out):
    """receipt.json を読み、out に result・commands・violation を書く。"""
    commands = receipt.get("commands") if isinstance(receipt, dict) else None
    if not isinstance(commands, dict) or not commands:
        raise Failure("receipt.json にコマンドがありません")
    results = []
    violation = None
    for key, cmd in commands.items():
        if not isinstance(cmd, dict):
            raise Failure(f"receipt.json のコマンド {key} を読めません")
        name = cmd.get("name") if isinstance(cmd.get("name"), str) else key
        kind = cmd.get("type")
        if kind not in ("check", "run"):
            raise Failure(f"receipt.json のコマンド {name} の type を読めません: {kind!r}")
        solved = has_solution(cmd)
        if kind == "check":
            result = "counterexample" if solved else "holds"
        else:
            result = "instance" if solved else "no_instance"
        entry = {"name": name, "type": kind, "result": result, "scope": parse_scope(cmd.get("source"))}
        # `expect 0` では expects の欄そのものが無い。
        expects = cmd.get("expects", 0)
        bad = None
        if expects == -1:
            if kind == "check" and solved:
                bad = "counterexample"
            elif kind == "run" and not solved:
                bad = "no_instance"
        else:
            entry["expected"] = solved == (expects == 1)
            if not entry["expected"]:
                bad = "expectation"
        results.append(entry)
        if bad and violation is None:
            violation = {"kind": bad, "command": name, "instance": first_instance(cmd), "text": None}
    out["commands"] = results
    out["violation"] = violation
    out["result"] = "violation" if violation else "ok"


def run(argv):
    p = argparse.ArgumentParser(description="Alloy の仕様を Alloy Analyzer で Docker の中で検査する")
    p.add_argument("spec")
    p.add_argument("--command")
    p.add_argument("--timeout", type=float, default=DEFAULT_TIMEOUT)
    p.add_argument("--jar")
    a = p.parse_args(argv)

    spec = pathlib.Path(a.spec).resolve()
    out = {
        "module": spec.stem,
        "at": datetime.datetime.now(datetime.timezone.utc).isoformat(timespec="seconds"),
        "result": None,
        "commands": [],
        "violation": None,
        "seconds": None,
        "detail": None,
        "error": None,
    }
    started = time.monotonic()
    out_dir = None
    try:
        if a.timeout <= 0:
            raise Failure("--timeout は正の数で指定してください")
        if spec.suffix != ".als" or not spec.is_file():
            raise Failure(f"仕様のファイルがありません: {a.spec}")
        docker = shutil.which("docker")
        if not docker:
            raise Failure("docker が見つかりません（PATH に docker がありません）")
        if a.jar:
            jar = pathlib.Path(a.jar).resolve()
            if not jar.is_file():
                raise Failure(f"--jar のファイルがありません: {a.jar}")
        else:
            jar = ensure_jar()

        out_dir = make_out_dir(spec.parent)
        name = new_name()
        args = build_docker_args(name, spec, jar, out_dir, a.command)
        try:
            stdout, stderr, rc = run_container(docker, name, args, a.timeout)
        except Timeout as e:
            out["result"] = "timeout"
            out["error"] = f"Alloy が {a.timeout:g} 秒で終わりませんでした（コンテナ {name} を止めました）"
            out["detail"] = tail(e.args[0] + "\n" + e.args[1]) or None
        else:
            receipt_path = out_dir / "receipt.json"
            if not receipt_path.is_file():
                out["result"] = "error"
                out["error"] = (
                    f"Alloy が receipt.json を書きませんでした（docker の終了コード {rc}。"
                    "構文エラーか、Docker が動いていない可能性があります）"
                )
                out["detail"] = tail(stderr or "") or tail(stdout or "") or f"docker の終了コード {rc}（出力なし）"
            else:
                try:
                    receipt = json.loads(receipt_path.read_text(encoding="utf-8"))
                except ValueError as e:
                    raise Failure(f"receipt.json を読めません: {e}")
                parse_receipt(receipt, out)
                if out["violation"] is not None:
                    add_text(out, docker, spec, jar, out_dir, a.timeout - (time.monotonic() - started))
    except Failure as e:
        out["result"] = "error"
        out["error"] = str(e)
    except KeyboardInterrupt:
        out["result"] = "error"
        out["error"] = "中断されました"
    except Exception as e:  # noqa: BLE001 — 書けないキャッシュ、走らない docker など。1（違反あり）と読ませない
        out["result"] = "error"
        out["error"] = f"{type(e).__name__}: {e}"
    finally:
        if out_dir is not None:
            shutil.rmtree(out_dir, ignore_errors=True)
    out["seconds"] = round(time.monotonic() - started, 1)
    print(json.dumps(out, ensure_ascii=False, indent=2))
    return {"ok": 0, "violation": 1}.get(out["result"], 2)


if __name__ == "__main__":
    sys.exit(run(sys.argv[1:]))
