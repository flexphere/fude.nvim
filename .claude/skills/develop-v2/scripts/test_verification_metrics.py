#!/usr/bin/env python3
"""build-metrics.py・aggregate-metrics.py・build-report.py の受け入れ基準のテスト（unittest）。

使い方: python3 -I .claude/skills/develop-v2/scripts/test_verification_metrics.py

一時ディレクトリに report.json / state.json / metrics.json を置き、スクリプトをコマンドとして呼ぶ
（`-I` で走らせるのでスクリプトは import しない）。ページの中身を確かめるテストは、作ったページの
<script> を node で最小の DOM の代わりに走らせて読む（node が無ければ飛ばす）。
"""
import json
import pathlib
import shutil
import subprocess
import sys
import tempfile
import unittest

HERE = pathlib.Path(__file__).resolve().parent
BUILD_METRICS = HERE / "build-metrics.py"
AGGREGATE = HERE / "aggregate-metrics.py"
TEMPLATES = HERE.parent / "templates"
BUILD_REPORT = TEMPLATES / "build-report.py"
EXAMPLE_REPORT = TEMPLATES / "report.example.json"

# 作ったページの <script> を、最小の DOM の代わりで走らせて、節ごとの表を JSON で出す
RENDER_JS = r"""
// 報告のページの <script> を、最小の DOM の代わりで走らせ、節ごとの表の行の文字を JSON で出す
const fs = require("fs");
const vm = require("vm");
const html = fs.readFileSync(process.argv[2], "utf8");
const data = /<script type="application\/json" id="report-data">([\s\S]*?)<\/script>/.exec(html)[1];
const scripts = [...html.matchAll(/<script>([\s\S]*?)<\/script>/g)].map(m => m[1]);
class Node {}
class Text { constructor(t) { this.t = String(t); } get textContent() { return this.t; } }
class El extends Node {
  constructor(tag) { super(); this.tagName = tag.toUpperCase(); this.kids = []; this.parent = null; this.attrs = {}; this.className = ""; this.id = ""; this.dataset = {}; this.style = {}; this.hidden = false; this.open = false;
    const self = this; this.classList = { toggle() {}, add() {}, remove() {}, contains: c => self.className.split(/\s+/).includes(c) }; }
  get textContent() { return this.kids.map(k => k.textContent).join(""); }
  set textContent(v) { this.kids = [new Text(v)]; }
  get children() { return this.kids.filter(k => k instanceof El); }
  _adopt(k) { if (typeof k === "string" || typeof k === "number") return new Text(k); if (k.parent) k.parent.kids.splice(k.parent.kids.indexOf(k), 1); k.parent = this; return k; }
  append(...ks) { ks.forEach(k => this.kids.push(this._adopt(k))); }
  prepend(k) { this.kids.unshift(this._adopt(k)); }
  before(k) { const p = this.parent; const n = p._adopt(k); p.kids.splice(p.kids.indexOf(this), 0, n); }
  setAttribute(k, v) { this.attrs[k] = String(v); }
  getAttribute(k) { return k in this.attrs ? this.attrs[k] : null; }
  removeAttribute(k) { delete this.attrs[k]; }
  addEventListener() {}
  getBoundingClientRect() { return { top: 0, bottom: 0 }; }
  _all() { return this.children.flatMap(c => [c, ...c._all()]); }
  _match(sel) { return sel.startsWith(".") ? this.classList.contains(sel.slice(1)) : sel.startsWith("#") ? this.id === sel.slice(1) : this.tagName === sel.toUpperCase(); }
  querySelectorAll(sel) { return this._all().filter(e => e._match(sel)); }
  querySelector(sel) { return this.querySelectorAll(sel)[0] || null; }
}
const body = new El("body");
const mk = (tag, id, cls) => { const e = new El(tag); e.id = id || ""; e.className = cls || ""; body.append(e); return e; };
mk("header", "", "hdr"); mk("div", "hdr-title"); mk("button", "theme"); mk("nav", "toc"); mk("main", "main");
mk("script", "report-data").textContent = data;
const documentElement = new El("html");
const document = { documentElement, scrollingElement: { scrollHeight: 0 }, createElement: t => new El(t),
  getElementById: id => body._all().find(e => e.id === id) || null, querySelector: s => body.querySelector(s) };
const window = { matchMedia: () => ({ matches: false, addEventListener() {} }), addEventListener() {}, innerHeight: 0, scrollY: 0 };
const ctx = { document, window, Node, localStorage: { getItem: () => null, setItem() {}, removeItem() {} }, location: { hash: "" }, requestAnimationFrame: f => f(), console };
vm.createContext(ctx);
scripts.forEach(s => vm.runInContext(s, ctx));
// 節ごとに、節の文字と表（見出しの列名と、行ごと・欄ごとの末端の要素の文字）
const leaves = e => e.children.length ? e.children.flatMap(leaves) : [e.textContent];
const out = {};
document.getElementById("main").children.filter(e => e.tagName === "SECTION").forEach(s => {
  out[s.id] = { text: s.textContent, tables: s.querySelectorAll("table").map(t => ({
    head: t.querySelectorAll("th").map(th => th.textContent),
    rows: t.querySelector("tbody").children.map(tr => tr.children.map(td => td.children.length ? leaves(td) : [td.textContent])),
  })) };
});
process.stdout.write(JSON.stringify(out));
"""

# TLA+ だけの性質 3 つ: result が holds・holds・violated、guard.result が violated・holds・無し
VERIFICATION_USED = {
    "used": True,
    "runs": [],
    "properties": [
        {
            "name": "OneWriterUnlessKilled",
            "kind": "invariant",
            "text": "claude のセッションに書くプロセスは 1 つだけ",
            "result": "holds",
            "guard": {"config": "ChatDrain_unguarded.cfg", "result": "violated", "steps": 5},
            "ac": "AC3",
        },
        {
            "name": "QueueBounded",
            "kind": "invariant",
            "text": "待ち行列は 1 つまで",
            "result": "holds",
            "guard": {"config": "ChatDrain_noqueue.cfg", "result": "holds"},
            "ac": "AC4",
        },
        {
            "name": "EventuallyIdle",
            "kind": "temporal",
            "text": "いずれ止まる",
            "result": "violated",
            "handling": "制約",
        },
    ],
}

# TLA+ と Alloy の性質 3 つ: tool が tla・無し・alloy、result が holds・holds・violated、
# guard.result が violated・holds・無し
VERIFICATION_TOOLS = {
    "used": True,
    "runs": [],
    "properties": [
        {
            "name": "OneWriterUnlessKilled",
            "kind": "invariant",
            "tool": "tla",
            "text": "claude のセッションに書くプロセスは 1 つだけ",
            "result": "holds",
            "guard": {"config": "ChatDrain_unguarded.cfg", "result": "violated", "steps": 5},
            "ac": "AC3",
        },
        {
            "name": "QueueBounded",
            "kind": "invariant",
            "text": "待ち行列は 1 つまで",
            "result": "holds",
            "guard": {"config": "ChatDrain_noqueue.cfg", "result": "holds"},
            "ac": "AC4",
        },
        {
            "name": "NoSharedOwner",
            "kind": "assert",
            "tool": "alloy",
            "text": "2 つのセッションが同じ持ち主を持たない",
            "result": "violated",
            "handling": "制約",
        },
    ],
}

METRICS_USED = {"used": True, "properties": 3, "holds": 2, "violated": 1,
                "guard_violated": 1, "guard_holds": 1, "guard_missing": 1,
                "tools": {"tla": 3, "alloy": 0}}
METRICS_UNUSED = {"used": False, "properties": 0, "holds": 0, "violated": 0,
                  "guard_violated": 0, "guard_holds": 0, "guard_missing": 0,
                  "tools": {"tla": 0, "alloy": 0}}


class Tmp(unittest.TestCase):
    def setUp(self):
        self.tmp = pathlib.Path(tempfile.mkdtemp())
        self.addCleanup(shutil.rmtree, self.tmp, True)

    def build_metrics(self, report, state=None):
        d = self.tmp / "dev"
        d.mkdir(parents=True, exist_ok=True)
        (d / "report.json").write_text(json.dumps(report, ensure_ascii=False), encoding="utf-8")
        if state is not None:
            (d / "state.json").write_text(json.dumps(state, ensure_ascii=False), encoding="utf-8")
        r = subprocess.run([sys.executable, "-I", str(BUILD_METRICS), str(d)], capture_output=True, text=True)
        self.assertEqual(r.returncode, 0, r.stderr)
        return json.loads((d / "metrics.json").read_text(encoding="utf-8"))

    def build_report(self, report_path):
        out = self.tmp / "report.html"
        r = subprocess.run(
            [sys.executable, "-I", str(BUILD_REPORT), str(report_path), str(out)], capture_output=True, text=True
        )
        self.assertEqual(r.returncode, 0, r.stderr)
        return out

    def render(self, page, required=True):
        """ページを node で描き、節ごとの表を返す。node が無ければ、required なら飛ばし、そうでなければ None。"""
        node = shutil.which("node")
        if not node:
            if not required:
                return None
            self.skipTest("node が無いのでページの中身を確かめられない")
        js = self.tmp / "render.js"
        js.write_text(RENDER_JS, encoding="utf-8")
        r = subprocess.run([node, str(js), str(page)], capture_output=True, text=True)
        self.assertEqual(r.returncode, 0, r.stderr)
        return json.loads(r.stdout)


class BuildMetricsVerification(Tmp):
    def test_build_metrics_counts_verification(self):
        m = self.build_metrics({"slug": "x", "verification": VERIFICATION_USED})
        self.assertIn("verification", m)
        self.assertEqual(m["verification"], METRICS_USED)

    def test_build_metrics_verification_null_when_absent(self):
        m = self.build_metrics({"slug": "x"})
        self.assertIn("verification", m)
        self.assertIsNone(m["verification"])

    def test_build_metrics_verification_unused(self):
        m = self.build_metrics({"slug": "x", "verification": {"used": False, "reason": "手がかりに当たらない"}})
        self.assertIn("verification", m)
        self.assertEqual(m["verification"], METRICS_UNUSED)

    def test_build_metrics_counts_verification_tools(self):
        # tool の無い性質は tla に数える
        m = self.build_metrics({"slug": "x", "verification": VERIFICATION_TOOLS})
        self.assertIsInstance(m.get("verification"), dict)
        self.assertEqual(m["verification"].get("tools"), {"tla": 2, "alloy": 1})


class AggregateVerification(Tmp):
    def test_aggregate_metrics_shows_verification_column(self):
        # TLA+ だけ・TLA+ と Alloy の metrics.json と verification が null の metrics.json を別々のディレクトリに置く
        cases = [
            ("2026-11-01-used", "2026-11-01", METRICS_USED),
            ("2026-11-02-unused", "2026-11-02", METRICS_UNUSED),
            ("2026-11-03-null", "2026-11-03", None),
        ]
        for name, date, verification in cases:
            d = self.tmp / "docs" / "dev" / name
            d.mkdir(parents=True)
            m = {"schema": 1, "slug": name, "date": date, "verification": verification}
            (d / "metrics.json").write_text(json.dumps(m, ensure_ascii=False), encoding="utf-8")
        r = subprocess.run(
            [sys.executable, "-I", str(AGGREGATE), "--root", str(self.tmp)], capture_output=True, text=True
        )
        self.assertEqual(r.returncode, 0, r.stderr)
        rows = [
            [c.strip() for c in line.strip().strip("|").split("|")]
            for line in r.stdout.splitlines()
            if line.startswith("|") and not line.startswith("|---")
        ]
        header = rows[0]
        self.assertIn("設計の検証", header)
        col = header.index("設計の検証")
        by_slug = {}
        for row in rows[1:]:
            for name, _, _ in cases:
                if row and row[0].endswith(name):
                    by_slug[name] = row[col]
        self.assertEqual(by_slug.get("2026-11-01-used"), "性質 3・破れた 1・守り外し 1/3")
        self.assertEqual(by_slug.get("2026-11-02-unused"), "検証なし")
        self.assertEqual(by_slug.get("2026-11-03-null"), "—")


    def test_aggregate_metrics_shows_alloy_count(self):
        # TLA+ と Alloy の metrics.json を docs/dev/ の下に置いて集計する
        m = self.build_metrics({"slug": "x", "verification": VERIFICATION_TOOLS})
        name = "2026-11-04-alloy"
        m.update({"schema": 1, "slug": name, "date": "2026-11-04"})
        d = self.tmp / "docs" / "dev" / name
        d.mkdir(parents=True)
        (d / "metrics.json").write_text(json.dumps(m, ensure_ascii=False), encoding="utf-8")
        r = subprocess.run(
            [sys.executable, "-I", str(AGGREGATE), "--root", str(self.tmp)], capture_output=True, text=True
        )
        self.assertEqual(r.returncode, 0, r.stderr)
        rows = [
            [c.strip() for c in line.strip().strip("|").split("|")]
            for line in r.stdout.splitlines()
            if line.startswith("|") and not line.startswith("|---")
        ]
        header = rows[0]
        self.assertIn("設計の検証", header)
        col = header.index("設計の検証")
        cells = [row[col] for row in rows[1:] if row and row[0].endswith(name)]
        self.assertEqual(cells, ["性質 3（Alloy 1）・破れた 1・守り外し 1/3"])


# TLA+ の性質 2 つ（tool が tla と、tool の無い性質）と Alloy の性質 2 つ
VERIFICATION_BOTH = {
    "used": True,
    "runs": [
        {"tool": "tla", "config": "Chat.cfg", "result": "ok"},
        {"tool": "alloy", "command": "*", "scope": "for 4", "result": "ok"},
    ],
    "properties": [
        {"name": "OneWriter", "kind": "invariant", "tool": "tla", "text": "書くのは 1 つ", "result": "holds",
         "guard": {"config": "Chat_unguarded.cfg", "result": "violated", "steps": 3}},
        {"name": "NoLateWrite", "kind": "invariant", "text": "止めたあとに書かない", "result": "holds",
         "guard": {"config": "Chat_nostop.cfg", "result": "violated", "steps": 4}},
        {"name": "RootExists", "kind": "assert", "tool": "alloy", "text": "どの返信にも根がある", "result": "holds",
         "guard": {"command": "RootExists_unguarded", "result": "violated"}},
        {"name": "NoCycle", "kind": "assert", "tool": "alloy", "text": "返信が輪にならない", "result": "violated",
         "handling": "制約"},
    ],
}

# 今の流れの記録: acceptance[].red・mutation、reviews[] のレビュー役が壊した結果、基準の点検、決める役のエージェントの記録が無い
REPORT_WITHOUT_REMOVED = {
    "slug": "lean",
    "title": "今の流れの記録",
    "acceptance": [
        {"id": "AC1", "text": "a", "verify": "auto", "result": "met", "evidence": "`t`「a」（通過）"},
        {"id": "AC2", "text": "b", "verify": "manual", "result": "unverified", "evidence": ""},
    ],
    "reviews": [{"round": 1, "revision": 1, "must": 1, "should": 0, "may": 2, "reviewer": "レビュー役"}],
    "decisions": [{"id": "D-001", "title": "x", "severity": "中", "by": "作業する側"}],
    "tasks": [{"id": "T1", "title": "x", "status": "完了", "owner": "メイン"}],
    "verification": {"used": False, "reason": "手がかりに当たらない"},
}
STATE_WITHOUT_REMOVED = {
    "slug": "lean",
    "hearing": {"questions_asked": 1, "prd_drafts": 1},
    "review_outcomes": [{"revision": 1, "ended": "must0", "rounds": 1}],
}


class ToolsAndRemovedSteps(Tmp):
    def test_counts_tla_and_alloy_properties_per_tool(self):
        """TLA+ と Alloy の性質を道具ごとに数える（AC4）"""
        m = self.build_metrics({"slug": "x", "verification": VERIFICATION_BOTH})
        v = m.get("verification")
        self.assertIsInstance(v, dict)
        self.assertEqual(v.get("properties"), 4)
        # tool の無い性質は TLA+ に数える。どちらの道具も 1 つ以上あるので、両方を使ったことが分かる
        self.assertEqual(v.get("tools"), {"tla": 2, "alloy": 2})
        self.assertEqual((v.get("holds"), v.get("violated")), (3, 1))

    def test_keeps_counting_past_judge_decisions(self):
        """過去の記録の、ユーザーでも作業する側でもない役が決めた判断は数え続ける"""
        past = dict(REPORT_WITHOUT_REMOVED)
        past["decisions"] = [
            {"id": "D-001", "title": "x", "by": "ユーザー"},
            {"id": "D-002", "title": "y", "by": "\u5224\u65ad\u5f79"},
            {"id": "D-003", "title": "z", "by": "\u5224\u65ad\u5f79"},
        ]
        m = self.build_metrics(past, STATE_WITHOUT_REMOVED)
        self.assertEqual(m["decisions"]["by_judge"], 2)

    def test_builds_metrics_and_page_without_removed_steps(self):
        """red・壊しての確認・基準の点検の記録が無くても指標とページを作れる（AC5）"""
        m = self.build_metrics(REPORT_WITHOUT_REMOVED, STATE_WITHOUT_REMOVED)
        # 無くなった手続きの指標は、形を変えずに null
        self.assertIn("ac_checks", m["hearing"])
        self.assertIsNone(m["hearing"]["ac_checks"])
        self.assertIsNone(m["hearing"]["ac_check_findings"])
        acc = m["implementation"]["acceptance"]
        for k in ("red_fail", "red_skipped", "mutation_killed", "mutation_survived", "auto_without_mutation"):
            self.assertIn(k, acc)
            self.assertIsNone(acc[k], k)
        self.assertIsNone(m["decisions"]["by_judge"])
        self.assertIsNone(m["decisions"]["escalated_to_user"])
        # 残る指標は今までどおり数える
        self.assertEqual(m["hearing"]["questions_asked"], 1)
        self.assertEqual((acc["total"], acc["met"], acc["unverified"]), (2, 1, 1))
        self.assertEqual(m["implementation"]["must_by_round"], [1])
        self.assertEqual(m["decisions"]["total"], 1)
        self.assertEqual(m["verification"]["used"], False)

        path = self.tmp / "lean.json"
        path.write_text(json.dumps(REPORT_WITHOUT_REMOVED, ensure_ascii=False), encoding="utf-8")
        page = self.build_report(path)
        self.assertIn("今の流れの記録", page.read_text(encoding="utf-8"))
        # 描けるなら、ページの script が途中で止まらず最後の節まで作ることも確かめる
        sections = self.render(page, required=False)
        if sections is not None:
            self.assertIn("tasks", sections)
            self.assertEqual(len(sections["acceptance"]["tables"][0]["rows"]), 2)

    def test_example_page_shows_tla_and_alloy_properties(self):
        """例の報告のページに TLA+ と Alloy の性質が出る（AC7）"""
        page = self.build_report(EXAMPLE_REPORT)
        sections = self.render(page)
        self.assertIn("verification", sections)
        self.assertIn("設計の検証", sections["verification"]["text"])
        props = [t for t in sections["verification"]["tables"] if t["head"][:1] == ["性質"]]
        self.assertEqual(len(props), 1, "性質の表が 1 つある")
        # 性質の欄は [名前, 道具, 種類]。例の report.json の性質がすべて、道具の印とともに出る
        shown = {row[0][0]: row[0][1] for row in props[0]["rows"]}
        expected = {}
        for p in json.loads(EXAMPLE_REPORT.read_text(encoding="utf-8"))["verification"]["properties"]:
            expected[p["name"]] = "Alloy" if p.get("tool") == "alloy" else "TLA+"
        self.assertEqual(shown, expected)
        self.assertIn("TLA+", shown.values())
        self.assertIn("Alloy", shown.values())


if __name__ == "__main__":
    unittest.main()
