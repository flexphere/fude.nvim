#!/usr/bin/env python3
"""run-alloy.py の受け入れ基準のテスト（unittest）。

使い方: python3 -I .claude/skills/develop-v2/scripts/test_run_alloy.py

スクリプトは import せず、コマンドとして呼ぶ（`-I` で走らせるため）。実際の Docker とネットワークは
使わない。一時ディレクトリに置いた偽の `docker` と `curl` を `PATH` の先頭にして置き換える
（`test_run_tlc.py` と同じやり方。mount の読み取りと偽の `curl` はそこから使い回す）。

- 偽の `docker` は呼ばれるたびに引数を JSON 1 行で記録ファイルへ足す。`run` では、`-v` / `--mount` の
  mount と `-o <コンテナの中のパス>` から出力のホストのディレクトリを割り出し、`FAKE_RECEIPT` の
  ファイルの中身をそこへ `receipt.json` として書く（`FAKE_RECEIPT` が無ければ書かない）。そのあと
  決められた出力（`FAKE_DOCKER_OUT` を標準出力へ、`FAKE_DOCKER_ERR` を標準エラーへ）を書き、
  `FAKE_DOCKER_RC` の終了コードで終わる。`FAKE_DOCKER_SLEEP` があれば、その前にその秒数眠る
  （時間切れの試験）。`kill <名前>` は、眠っている `run` のプロセスを止める。
- 引数に `-t text` を含む `run`（反例の本文を取る 2 回目）では `receipt.json` を書かず、`FAKE_TEXT_OUT` の
  ファイルの中身を標準出力へ、`FAKE_TEXT_ERR` を標準エラーへ書き、`FAKE_TEXT_RC` の終了コードで終わる。
- `FAKE_KILL_MISSES` があると、`kill` は何も止めずに終了コード 1 で終わる（コンテナがまだできていない）。
- jar のキャッシュは `XDG_CACHE_HOME` を一時ディレクトリにして分ける。

`receipt.json` の形は、実際の Alloy 6.2.0 の `exec -f -q -t json` が書いたものを写したもの。
"""
import importlib.util
import json
import os
import pathlib
import shutil
import signal
import subprocess
import sys
import tempfile
import time
import unittest

HERE = pathlib.Path(__file__).resolve().parent
RUN_ALLOY = HERE / "run-alloy.py"
JAR_NAME = "alloy-6.2.0.jar"


def _load_tlc_tests():
    # 読み込みで scripts/__pycache__/ を作らない（未追跡のファイルが残ると check-ac-tests.py mutate が走らない）。
    sys.dont_write_bytecode = True
    spec = importlib.util.spec_from_file_location("test_run_tlc", HERE / "test_run_tlc.py")
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


_tlc = _load_tlc_tests()
mounts = _tlc.mounts
real = _tlc.real
FAKE_CURL = _tlc.FAKE_CURL

# 引数を記録し、眠り続ける curl（ダウンロード中の Ctrl-C の試験）。
SLOW_CURL = r'''#!{python} -I
import json, os, sys, time
with open(os.environ["FAKE_CURL_LOG"], "a", encoding="utf-8") as f:
    f.write(json.dumps(sys.argv[1:]) + "\n")
time.sleep(30)
'''

FAKE_DOCKER = r'''#!{python} -I
import json, os, pathlib, signal, sys, time
args = sys.argv[1:]
with open(os.environ["FAKE_DOCKER_LOG"], "a", encoding="utf-8") as f:
    f.write(json.dumps(args) + "\n")
pidfile = pathlib.Path(os.environ["FAKE_DOCKER_LOG"] + ".runpid")


def parse_mounts(args):
    found = []
    i = 0
    while i < len(args):
        a = args[i]
        if a in ("-v", "--volume") and i + 1 < len(args):
            parts = args[i + 1].split(":")
            found.append((parts[0], parts[1] if len(parts) > 1 else ""))
            i += 1
        elif a.startswith("--volume="):
            parts = a[len("--volume="):].split(":")
            found.append((parts[0], parts[1] if len(parts) > 1 else ""))
        elif a == "--mount" or a.startswith("--mount="):
            value = args[i + 1] if a == "--mount" else a[len("--mount="):]
            if a == "--mount":
                i += 1
            kv = {}
            for part in value.split(","):
                k, _, v = part.partition("=")
                kv[k] = v
            src = kv.get("source") or kv.get("src") or ""
            dst = kv.get("target") or kv.get("destination") or kv.get("dst") or ""
            found.append((src, dst))
        i += 1
    return found


if args and args[0] == "run":
    pidfile.write_text(str(os.getpid()))
    sleep = float(os.environ.get("FAKE_DOCKER_SLEEP") or 0)
    if sleep:
        time.sleep(sleep)
    if any(a == "-t" and b == "text" for a, b in zip(args, args[1:])):
        for env, stream in (("FAKE_TEXT_OUT", sys.stdout), ("FAKE_TEXT_ERR", sys.stderr)):
            if os.environ.get(env):
                stream.write(pathlib.Path(os.environ[env]).read_text(encoding="utf-8"))
        sys.stdout.flush()
        sys.stderr.flush()
        sys.exit(int(os.environ.get("FAKE_TEXT_RC") or 0))
    receipt = os.environ.get("FAKE_RECEIPT")
    if receipt and "-o" in args:
        out = args[args.index("-o") + 1].rstrip("/")
        for src, dst in parse_mounts(args):
            dst = dst.rstrip("/")
            if dst and (out == dst or out.startswith(dst + "/")):
                host = pathlib.Path(src + out[len(dst):])
                host.mkdir(parents=True, exist_ok=True)
                (host / "receipt.json").write_text(
                    pathlib.Path(receipt).read_text(encoding="utf-8"), encoding="utf-8"
                )
                break
    out = os.environ.get("FAKE_DOCKER_OUT")
    if out:
        sys.stdout.write(pathlib.Path(out).read_text(encoding="utf-8"))
    err = os.environ.get("FAKE_DOCKER_ERR")
    if err:
        sys.stderr.write(pathlib.Path(err).read_text(encoding="utf-8"))
    sys.stdout.flush()
    sys.stderr.flush()
    sys.exit(int(os.environ.get("FAKE_DOCKER_RC") or 0))
if args and args[0] == "kill":
    if os.environ.get("FAKE_KILL_MISSES"):
        # コンテナがまだできていない（イメージの pull 中など）: 何も止めずに失敗する。
        sys.stderr.write("Error response from daemon: No such container: " + args[-1] + "\n")
        sys.exit(1)
    if pidfile.exists():
        try:
            os.kill(int(pidfile.read_text()), signal.SIGKILL)
        except (OSError, ValueError):
            pass
    print(args[-1])
    sys.exit(0)
sys.exit(0)
'''

# 実際の Alloy 6.2.0 の receipt.json から写した解（反例・例）の instance。
COUNTEREXAMPLE_INSTANCE = {
    "skolems": {"$BadClaim_c": {"arity": 1, "data": [["Comment$1"]]}},
    "values": {
        "0": {},
        "1": {},
        "2": {},
        "3": {},
        "Comment$1": {"parent": [["Comment$0"]], "root": [["Comment$0"]]},
        "Comment$2": {"parent": [], "root": []},
    },
}
RUN_INSTANCE = {"values": {"0": {}, "1": {}, "2": {}}}
OTHER_INSTANCE = {"values": {"Comment$0": {"parent": [], "root": [["Comment$0"]]}}}

# arm64 のコンテナで実際に出る行（結果は正しい）。
ARM64_STDERR = "[main] ERROR kodkod.solvers.api.NativeCode - findPlatform unknown Linux aarch64\n"

# 構文エラーのとき: receipt.json は書かれず、Java の例外が標準エラーに出て終了コード 1。
SYNTAX_STDOUT = "Alloy 6.2.0\n"
SYNTAX_STDERR = (
    "Exception in thread \"main\" Syntax error in /w/Spec.als at line 3 column 9:\n"
    "There are 1 possible tokens that can appear here:\n"
    "edu.mit.csail.sdg.alloy4.ErrorSyntax: Syntax error at line 3 column 9\n"
)
SYNTAX_LAST_LINE = "edu.mit.csail.sdg.alloy4.ErrorSyntax: Syntax error at line 3 column 9"

# 実際の Alloy 6.2.0 の `exec -f -q -t text -o -` が標準出力に書いた反例の本文（例のモデルの守りを外した版）。
TEXT_SOLUTION = """---Trace---
------State 0 (loop)-------
univ={Comment$0, Comment$1, Comment$2, -8, -7, -6, -5, -4, -3, -2, -1, 0, 1, 2, 3, 4, 5, 6, 7}
Int={-8, -7, -6, -5, -4, -3, -2, -1, 0, 1, 2, 3, 4, 5, 6, 7}
seq/Int={0, 1, 2, 3}
String={}
none={}
this/Comment={Comment$0, Comment$1, Comment$2}
this/Comment<:in_reply_to={Comment$1->Comment$0, Comment$2->Comment$0}
this/Deleted={Comment$0}
skolem $SameRootSameKey_unguarded_c1={Comment$2}
skolem $SameRootSameKey_unguarded_c2={Comment$1}

"""

_UNSET = object()


def command(name, kind, scope="for 4", expects=-1, instances=_UNSET, source=None):
    """receipt.json の 1 コマンド。expects=None は欄そのものが無い（`expect 0`）。instances は解の instances。"""
    c = {
        "bitwidth": 4,
        "maxprefix": -1,
        "maxseq": -1,
        "minprefix": -1,
        "name": name,
        "overall": 4,
        "source": source
        or (f"{kind} {name} {scope}" if kind == "check" else f"run {{}} {scope}"),
        "type": kind,
    }
    if expects is not None:
        c["expects"] = expects
    if instances is not _UNSET:
        c["solution"] = [
            {
                "duration": 8,
                "incremental": True,
                "instances": instances,
                "localtime": "2026-12-04T15:41:08.134681473",
                "timezone": "Etc/UTC",
                "utctime": 1796398868134,
            }
        ]
    return c


def receipt(*commands):
    return {
        "commands": {c["name"]: c for c in commands},
        "coreMinimization": 2,
        "inferPartialInstance": True,
        "repeat": 1,
        "sigs": {},
        "solver": "sat4j",
        "symmetry": 20,
        "timestamp": 1796398868030,
        "unrolls": -1,
    }


def ok_receipt():
    return receipt(
        command("RootIsTop", "check"),
        command("SameRootSameKey", "check"),
        command("run$3", "run", scope="for 3", instances=[RUN_INSTANCE]),
    )


class RunAlloy(unittest.TestCase):
    def setUp(self):
        self.tmp = pathlib.Path(tempfile.mkdtemp())
        self.addCleanup(shutil.rmtree, self.tmp, True)
        self.bin = self.tmp / "bin"
        self.bin.mkdir()
        self.cache = self.tmp / "cache"
        self.cache.mkdir()
        self.spec_dir = self.tmp / "model"
        self.spec_dir.mkdir()
        self.spec = self.spec_dir / "Spec.als"
        self.spec.write_text("sig A {}\nrun {} for 3\n", encoding="utf-8")
        self.jar = self.tmp / "given" / "alloy.jar"
        self.jar.parent.mkdir()
        self.jar.write_bytes(b"jar")
        self.docker_log = self.tmp / "docker.log"
        self.curl_log = self.tmp / "curl.log"
        self.env = {
            "PATH": f"{self.bin}{os.pathsep}/usr/bin{os.pathsep}/bin",
            "HOME": str(self.tmp / "home"),
            "XDG_CACHE_HOME": str(self.cache),
            "FAKE_DOCKER_LOG": str(self.docker_log),
            "FAKE_CURL_LOG": str(self.curl_log),
        }

    # --- helpers -------------------------------------------------------------------

    def fake(self, name, template):
        p = self.bin / name
        p.write_text(template.replace("{python}", sys.executable), encoding="utf-8")
        p.chmod(0o755)

    def fake_docker(self, receipt_data=None, output="", stderr=ARM64_STDERR, rc=0, sleep=0):
        self.fake("docker", FAKE_DOCKER)
        if receipt_data is not None:
            rp = self.tmp / "receipt.src.json"
            rp.write_text(json.dumps(receipt_data), encoding="utf-8")
            self.env["FAKE_RECEIPT"] = str(rp)
        else:
            self.env.pop("FAKE_RECEIPT", None)
        out = self.tmp / "docker.out"
        out.write_text(output, encoding="utf-8")
        self.env["FAKE_DOCKER_OUT"] = str(out)
        if stderr:
            err = self.tmp / "docker.err"
            err.write_text(stderr, encoding="utf-8")
            self.env["FAKE_DOCKER_ERR"] = str(err)
        else:
            self.env.pop("FAKE_DOCKER_ERR", None)
        self.env["FAKE_DOCKER_RC"] = str(rc)
        if sleep:
            self.env["FAKE_DOCKER_SLEEP"] = str(sleep)

    def fake_text(self, output=TEXT_SOLUTION, stderr=ARM64_STDERR, rc=0):
        """2 回目（`-t text`）の docker run が返す標準出力・標準エラー・終了コード。"""
        out = self.tmp / "text.out"
        out.write_text(output, encoding="utf-8")
        self.env["FAKE_TEXT_OUT"] = str(out)
        err = self.tmp / "text.err"
        err.write_text(stderr, encoding="utf-8")
        self.env["FAKE_TEXT_ERR"] = str(err)
        self.env["FAKE_TEXT_RC"] = str(rc)

    def docker_runs(self):
        return [c for c in self.calls(self.docker_log) if c and c[0] == "run"]

    def has_pair(self, args, flag, value):
        return any(a == flag and b == value for a, b in zip(args, args[1:]))

    def fake_curl(self, body="not the real jar"):
        self.fake("curl", FAKE_CURL)
        self.env["FAKE_CURL_BODY"] = body

    def run_alloy(self, *extra, jar=True, timeout=60):
        argv = [sys.executable, "-I", str(RUN_ALLOY), str(self.spec), *extra]
        if jar:
            argv += ["--jar", str(self.jar)]
        r = subprocess.run(
            argv, cwd=self.tmp, env=self.env, capture_output=True, text=True, timeout=timeout
        )
        out = None
        try:
            out = json.loads(r.stdout)
        except ValueError:
            pass
        return r.returncode, out, r

    def calls(self, path):
        if not path.exists():
            return []
        return [json.loads(line) for line in path.read_text(encoding="utf-8").splitlines()]

    def docker_run_args(self):
        runs = [c for c in self.calls(self.docker_log) if c and c[0] == "run"]
        self.assertEqual(len(runs), 1, f"docker run の呼び出し: {self.calls(self.docker_log)}")
        return runs[0]

    def assert_json(self, out, r):
        self.assertIsNotNone(out, f"標準出力が JSON ではありません: {r.stdout!r} / {r.stderr!r}")

    def assert_contains_pair(self, args, flag, value):
        for i, a in enumerate(args[:-1]):
            if a == flag and args[i + 1] == value:
                return
        self.fail(f"{flag} {value} がありません: {args}")

    def by_name(self, out):
        self.assertIsInstance(out.get("commands"), list, out)
        return {c["name"]: c for c in out["commands"]}

    def assert_violation(self, out, r, code, kind, name):
        self.assert_json(out, r)
        self.assertEqual(out["result"], "violation", out)
        self.assertEqual(out["violation"]["kind"], kind, out)
        self.assertEqual(out["violation"]["command"], name, out)
        self.assertEqual(code, 1)

    # --- AC1 -----------------------------------------------------------------------

    def test_all_checks_hold_reports_ok(self):
        self.fake_docker(ok_receipt())
        code, out, r = self.run_alloy()
        self.assert_json(out, r)
        self.assertEqual(out["result"], "ok", out)
        self.assertEqual(code, 0)

    # --- AC2 -----------------------------------------------------------------------

    def test_commands_list_each_outcome(self):
        self.fake_docker(ok_receipt())
        code, out, r = self.run_alloy()
        self.assert_json(out, r)
        self.assertEqual(len(out.get("commands") or []), 3, out)
        cmds = self.by_name(out)
        self.assertEqual(set(cmds), {"RootIsTop", "SameRootSameKey", "run$3"})
        for name in ("RootIsTop", "SameRootSameKey"):
            self.assertEqual(cmds[name]["type"], "check")
            self.assertEqual(cmds[name]["result"], "holds")
        self.assertEqual(cmds["run$3"]["type"], "run")
        self.assertEqual(cmds["run$3"]["result"], "instance")

    # --- AC3 -----------------------------------------------------------------------

    def test_counterexample_reports_violation(self):
        self.fake_docker(
            receipt(
                command("RootIsTop", "check"),
                command("BadClaim", "check", instances=[COUNTEREXAMPLE_INSTANCE]),
                command("run$3", "run", scope="for 3", instances=[RUN_INSTANCE]),
            )
        )
        code, out, r = self.run_alloy()
        self.assert_violation(out, r, code, "counterexample", "BadClaim")

    # --- AC4 -----------------------------------------------------------------------

    def test_counterexample_includes_instance(self):
        self.fake_docker(
            receipt(
                command("RootIsTop", "check"),
                command("BadClaim", "check", instances=[COUNTEREXAMPLE_INSTANCE, OTHER_INSTANCE]),
            )
        )
        code, out, r = self.run_alloy()
        self.assert_json(out, r)
        self.assertEqual(out["result"], "violation", out)
        self.assertEqual(out["violation"]["instance"], COUNTEREXAMPLE_INSTANCE)

    # --- AC5 -----------------------------------------------------------------------

    def test_run_without_instance_reports_no_instance(self):
        self.fake_docker(
            receipt(
                command("RootIsTop", "check"),
                command("Possible", "run", scope="for 3"),
            )
        )
        code, out, r = self.run_alloy()
        self.assert_violation(out, r, code, "no_instance", "Possible")

    # --- AC6 -----------------------------------------------------------------------

    def test_expected_counterexample_is_ok(self):
        self.fake_docker(
            receipt(
                command("SameRootSameKey", "check"),
                command("SameRootSameKey_unguarded", "check", expects=1, instances=[COUNTEREXAMPLE_INSTANCE]),
                command("run$3", "run", scope="for 3", instances=[RUN_INSTANCE]),
            )
        )
        code, out, r = self.run_alloy()
        self.assert_json(out, r)
        self.assertEqual(out["result"], "ok", out)
        cmd = self.by_name(out)["SameRootSameKey_unguarded"]
        self.assertEqual(cmd["result"], "counterexample")
        self.assertIs(cmd["expected"], True)
        self.assertEqual(code, 0)

    # --- AC7 -----------------------------------------------------------------------

    def test_unmet_expectation_reports_violation(self):
        self.fake_docker(
            receipt(
                command("SameRootSameKey", "check"),
                command("SameRootSameKey_unguarded", "check", expects=1),
            )
        )
        code, out, r = self.run_alloy()
        self.assert_violation(out, r, code, "expectation", "SameRootSameKey_unguarded")

    # --- AC8 -----------------------------------------------------------------------

    def test_expect_zero_with_solution_reports_violation(self):
        self.fake_docker(
            receipt(
                command("RootIsTop", "check"),
                command("NeverBroken", "check", expects=None, instances=[COUNTEREXAMPLE_INSTANCE]),
            )
        )
        code, out, r = self.run_alloy()
        self.assert_violation(out, r, code, "expectation", "NeverBroken")

    # --- AC9 -----------------------------------------------------------------------

    def test_docker_args_run_all_commands(self):
        self.fake_docker(ok_receipt())
        code, out, r = self.run_alloy()
        self.assertEqual(code, 0, f"{r.stdout} / {r.stderr}")
        args = self.docker_run_args()
        self.assertEqual(args[0], "run")
        self.assertIn("--rm", args)
        self.assertIn("--name", args)
        name = args[args.index("--name") + 1]
        self.assertTrue(name and not name.startswith("-"), f"--name の値: {name!r}")
        ms = mounts(args)
        self.assertTrue(
            any(real(src) == real(self.spec_dir) and ro for src, _, ro in ms),
            f"仕様のディレクトリの読み取り専用の mount がありません: {ms}",
        )
        self.assertTrue(
            any(real(src) == real(self.jar) and ro for src, _, ro in ms),
            f"jar の読み取り専用の mount がありません: {ms}",
        )
        spec_root = real(self.spec_dir)
        writable = [
            (src, dst)
            for src, dst, ro in ms
            if not ro
            and real(src) != spec_root
            and not real(src).startswith(spec_root + os.sep)
            and os.path.isabs(src)
        ]
        self.assertTrue(writable, f"仕様のディレクトリの外の書き込める mount がありません: {ms}")
        self.assertIn("eclipse-temurin:21-jre", args)
        self.assertIn("java", args)
        self.assertIn("-jar", args)
        self.assertIn("exec", args)
        self.assertIn("-f", args)
        self.assertIn("-q", args)
        self.assert_contains_pair(args, "-t", "json")
        self.assert_contains_pair(args, "-c", "*")
        self.assertIn("-o", args)
        o = args[args.index("-o") + 1].rstrip("/")
        self.assertTrue(
            any(o == dst.rstrip("/") or o.startswith(dst.rstrip("/") + "/") for _, dst in writable),
            f"-o {o} が書き込める mount の中にありません: {writable}",
        )
        self.assertIn("Spec.als", args)

    # --- AC10 ----------------------------------------------------------------------

    def test_command_option_selects_command(self):
        self.fake_docker(receipt(command("Foo", "check")))
        code, out, r = self.run_alloy("--command", "Foo")
        self.assertEqual(code, 0, f"{r.stdout} / {r.stderr}")
        args = self.docker_run_args()
        self.assert_contains_pair(args, "-c", "Foo")
        for i, a in enumerate(args[:-1]):
            self.assertFalse(a == "-c" and args[i + 1] == "*", f"-c * が含まれています: {args}")

    # --- AC11 ----------------------------------------------------------------------

    def test_timeout_reports_timeout_and_kills(self):
        self.fake_docker(ok_receipt(), sleep=30)
        started = time.monotonic()
        code, out, r = self.run_alloy("--timeout", "1", timeout=25)
        self.assertLess(time.monotonic() - started, 20)
        self.assert_json(out, r)
        self.assertEqual(out["result"], "timeout", out)
        self.assertEqual(code, 2)
        args = self.docker_run_args()
        self.assertIn("--name", args)
        name = args[args.index("--name") + 1]
        kills = [c for c in self.calls(self.docker_log) if c and c[0] == "kill"]
        self.assertIn(["kill", name], kills)

    # --- AC12 ----------------------------------------------------------------------

    def test_missing_docker_reports_error(self):
        self.env["PATH"] = str(self.bin)  # 空のディレクトリだけ: docker が無い
        code, out, r = self.run_alloy()
        self.assert_json(out, r)
        self.assertEqual(out["result"], "error", out)
        self.assertIsInstance(out.get("error"), str)
        self.assertTrue(out["error"].strip())
        self.assertEqual(code, 2)

    # --- AC13 ----------------------------------------------------------------------

    def test_missing_receipt_reports_error_with_detail(self):
        self.fake_docker(None, output=SYNTAX_STDOUT, stderr=SYNTAX_STDERR, rc=1)
        code, out, r = self.run_alloy()
        self.assert_json(out, r)
        self.assertEqual(out["result"], "error", out)
        self.assertIsInstance(out.get("detail"), str)
        self.assertIn(SYNTAX_LAST_LINE, out["detail"])
        self.assertEqual(code, 2)

    # --- AC14 ----------------------------------------------------------------------

    def test_checksum_mismatch_removes_download(self):
        self.fake_docker(ok_receipt())
        self.fake_curl("this is not alloy 6.2.0")
        code, out, r = self.run_alloy(jar=False)
        self.assertTrue(self.calls(self.curl_log), "curl が呼ばれていません")
        self.assertEqual(code, 2)
        cache_dir = self.cache / "develop-v2"
        self.assertFalse((cache_dir / JAR_NAME).exists())
        left = [p for p in self.cache.rglob("*") if p.is_file()]
        self.assertEqual(left, [], f"キャッシュに残ったファイル: {left}")
        self.assertEqual([c for c in self.calls(self.docker_log) if c and c[0] == "run"], [])

    # --- AC15 ----------------------------------------------------------------------

    def test_jar_option_skips_download(self):
        self.fake_docker(ok_receipt())
        self.fake_curl()
        code, out, r = self.run_alloy(jar=True)
        self.assertEqual(code, 0, f"{r.stdout} / {r.stderr}")
        self.assertEqual(self.calls(self.curl_log), [])
        ms = mounts(self.docker_run_args())
        self.assertTrue(
            any(real(src) == real(self.jar) for src, _, _ in ms), f"--jar の mount がありません: {ms}"
        )

    # --- AC24 ----------------------------------------------------------------------

    def test_counterexample_includes_text(self):
        self.fake_docker(
            receipt(
                command("SameRootSameKey", "check"),
                command("SameRootSameKey_unguarded", "check", instances=[COUNTEREXAMPLE_INSTANCE]),
            )
        )
        self.fake_text(TEXT_SOLUTION)
        code, out, r = self.run_alloy()
        self.assert_violation(out, r, code, "counterexample", "SameRootSameKey_unguarded")
        runs = self.docker_runs()
        self.assertEqual(len(runs), 2, f"docker run の呼び出し: {runs}")
        self.assertTrue(self.has_pair(runs[0], "-t", "json"), runs[0])
        self.assertTrue(self.has_pair(runs[1], "-t", "text"), runs[1])
        self.assertFalse(self.has_pair(runs[1], "-t", "json"), runs[1])
        self.assertTrue(self.has_pair(runs[0], "-c", "*"), runs[0])
        self.assertTrue(self.has_pair(runs[1], "-c", "SameRootSameKey_unguarded"), runs[1])
        self.assertEqual(out["violation"].get("text"), TEXT_SOLUTION)

    # --- AC25 ----------------------------------------------------------------------

    def test_no_instance_runs_docker_once(self):
        self.fake_docker(
            receipt(
                command("RootIsTop", "check"),
                command("Possible", "run", scope="for 3"),
            )
        )
        self.fake_text(TEXT_SOLUTION)
        code, out, r = self.run_alloy()
        self.assert_violation(out, r, code, "no_instance", "Possible")
        self.assertEqual(len(self.docker_runs()), 1, f"docker run の呼び出し: {self.docker_runs()}")
        self.assertIn("text", out["violation"])
        self.assertIsNone(out["violation"]["text"])

    # --- AC26 ----------------------------------------------------------------------

    def test_text_failure_keeps_result(self):
        self.fake_docker(
            receipt(
                command("SameRootSameKey", "check"),
                command("SameRootSameKey_unguarded", "check", instances=[COUNTEREXAMPLE_INSTANCE]),
            )
        )
        self.fake_text("---Trace---\n", stderr=SYNTAX_STDERR, rc=1)
        code, out, r = self.run_alloy()
        self.assert_violation(out, r, code, "counterexample", "SameRootSameKey_unguarded")
        self.assertEqual(len(self.docker_runs()), 2, f"docker run の呼び出し: {self.docker_runs()}")
        self.assertIn("text", out["violation"])
        self.assertIsNone(out["violation"]["text"])

    # --- レビュー 1 周目の指摘 -------------------------------------------------------------

    def test_expectation_text_kept_on_exit_1(self):
        # `expect 0` の check に解があると、Alloy の -t text は本文を出したうえで終了コード 1 で終わる。
        self.fake_docker(
            receipt(
                command("RootIsTop", "check"),
                command("NeverBroken", "check", expects=None, instances=[COUNTEREXAMPLE_INSTANCE]),
            )
        )
        self.fake_text(TEXT_SOLUTION, stderr="NeverBroken: satisfied against expectation\n", rc=1)
        code, out, r = self.run_alloy()
        self.assert_violation(out, r, code, "expectation", "NeverBroken")
        self.assertEqual(out["violation"].get("text"), TEXT_SOLUTION)

    def test_timeout_before_container_exists_removes_it(self):
        # コンテナができる前（pull 中）の時間切れでは docker kill が空振りする。
        self.fake_docker(ok_receipt(), sleep=30)
        self.env["FAKE_KILL_MISSES"] = "1"
        started = time.monotonic()
        code, out, r = self.run_alloy("--timeout", "1", timeout=25)
        self.assertLess(time.monotonic() - started, 20)
        self.assert_json(out, r)
        self.assertEqual(out["result"], "timeout", out)
        self.assertEqual(code, 2)
        args = self.docker_run_args()
        name = args[args.index("--name") + 1]
        calls = self.calls(self.docker_log)
        self.assertIn(["kill", name], calls)
        self.assertIn(["rm", "-f", name], calls)

    def test_interrupt_during_download_reports_error(self):
        self.fake_docker(ok_receipt())
        self.fake("curl", SLOW_CURL)
        argv = [sys.executable, "-I", str(RUN_ALLOY), str(self.spec)]
        proc = subprocess.Popen(
            argv, cwd=self.tmp, env=self.env, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True
        )
        try:
            deadline = time.monotonic() + 15
            while not self.calls(self.curl_log) and time.monotonic() < deadline:
                time.sleep(0.05)
            self.assertTrue(self.calls(self.curl_log), "curl が呼ばれていません")
            proc.send_signal(signal.SIGINT)
            stdout, stderr = proc.communicate(timeout=20)
        finally:
            if proc.poll() is None:
                proc.kill()
                proc.communicate()
        self.assertNotIn("Traceback", stderr)
        try:
            out = json.loads(stdout)
        except ValueError:
            self.fail(f"標準出力が JSON 1 つではありません: {stdout!r} / {stderr!r}")
        self.assertEqual(out["result"], "error", out)
        self.assertTrue((out.get("error") or "").strip())
        self.assertEqual(proc.returncode, 2)
        left = [p for p in self.cache.rglob("*") if p.is_file()]
        self.assertEqual(left, [], f"キャッシュに残ったファイル: {left}")

    def test_tmpdir_inside_spec_dir_uses_outside_dir(self):
        self.env["TMPDIR"] = str(self.spec_dir)
        self.fake_docker(ok_receipt())
        code, out, r = self.run_alloy()
        self.assert_json(out, r)
        self.assertEqual(out["result"], "ok", out)
        self.assertEqual(code, 0)
        spec_root = real(self.spec_dir)
        writable = [src for src, _, ro in mounts(self.docker_run_args()) if not ro]
        self.assertTrue(writable)
        for src in writable:
            self.assertFalse(
                real(src) == spec_root or real(src).startswith(spec_root + os.sep),
                f"書き込める mount が仕様のディレクトリの中にあります: {src}",
            )
        self.assertEqual(sorted(p.name for p in self.spec_dir.iterdir()), ["Spec.als"])

    def test_scope_ignores_for_inside_block(self):
        source = "check {\n  all c: Comment | c = c -- holds for every comment\n} for 4 but 3 Comment"
        self.fake_docker(receipt(command("check$1", "check", source=source)))
        code, out, r = self.run_alloy()
        self.assert_json(out, r)
        self.assertEqual(self.by_name(out)["check$1"]["scope"], "for 4 but 3 Comment")


if __name__ == "__main__":
    unittest.main()
