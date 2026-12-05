# PRD: /develop-v2 を「/develop + 任意の設計検証」に作り直す

- 状態: 承認
- 承認日: 2026-12-05
- ブランチ: feat/develop-v2-lean
- PR: https://github.com/flexphere/fude.nvim/pull/366

## 目的
/develop-v2 は、同じ課題で /develop の 3〜10 倍の時間がかかっていた（3 課題の合計: /develop 25.5 分、/develop-v2 131.8 分、v2 で TLA+・Alloy を使ったもの 272.9 分）。それでも品質で /develop を大きく上回ってはいなかった。比較の実験では、品質を上げたのは次の 4 つだった。

- 非同期の入口を洗い出すこと
- 必要なときだけ形式検証すること
- 守りを外してテストが落ちるかを確かめること
- 経緯を知らない者のレビューを 1 回受けること

/develop にこの 4 つを足した版（実験の D、合計 72.0 分）が、品質と時間の釣り合いが一番よかった。v2 の時間の多くは、次の手続きに使われていた。

- 判断役
- 実装役への受け渡し
- 受け入れ基準の点検の繰り返し
- 基準ごとの red / mutate
- 複数周のレビュー

/develop-v2 を D の流れに作り直し、形式検証は使う人が選ぶ形にする。PRD の承認と報告にページを使う形は残す。v2 で PRD の 1 文を読んだ人が意図の食い違いを直した例があり、決めたことを見える形で示す価値があるため。

うまくいったと言える状態:
- 同期だけの小さな開発は 20〜30 分で終わる（ページを作る数分を除く）。
- 非同期の開発でも、検証を 1 つ選んだ場合は 30〜40 分で終わる。

## 利用者
fude.nvim の開発者。`/develop-v2 <やりたいこと>` と打って、計画（PRD）の承認と最後の動作確認だけをする。

## 受け入れ基準

| # | 基準 | 種類 | 確かめる方法 | 結果 | 根拠 |
|---|---|---|---|---|---|
| AC1 | 作り直したあと、`.claude/skills/develop-v2/` の下で `判断役`・`実装役`・`check-ac-tests`・`mutate` を検索すると 1 件も当たらない | 自動 | `grep -rnE '判断役\|実装役\|check-ac-tests\|mutate' .claude/skills/develop-v2` → 出力なし（終了コード 1） | 満たした | grep の出力なし・終了コード 1（レビュー役が確認） |
| AC2 | 作り直したあと、`templates/judge-prompt.md`・`templates/implement-prompt.md`・`scripts/check-ac-tests.py`・`scripts/test_check_ac_tests.py` が無い | 自動 | `ls` の 4 ファイルがすべて「No such file」 | 満たした | 4 ファイルとも No such file（レビュー役が確認） |
| AC3 | `scripts/run-alloy.py` と `templates/alloy-example/ThreadRoot.als` があり、`run-alloy.py` のテストが通る | 自動 | `python3 -I -m unittest discover -s .claude/skills/develop-v2/scripts -p 'test_run_alloy.py'` → `OK` | 満たした | test_run_alloy.py 23 件 OK |
| AC4 | `report.json` の `verification` に TLA+ と Alloy の性質を両方書いて `build-metrics.py` を走らせると、検証に使った道具と、道具ごとの性質の数が `metrics.json` に出る | 自動 | `scripts/test_verification_metrics.py` に足すテスト「TLA+ と Alloy の性質を道具ごとに数える」 | 満たした | `test_counts_tla_and_alloy_properties_per_tool`（通過。数え分けを外すと落ちる） |
| AC5 | `red`・`mutation`・`mutateByReviewer`・`hearing.ac_checks` の無い `report.json`・`state.json` で `build-metrics.py` と `build-report.py` が終了コード 0 で終わる | 自動 | `scripts/test_verification_metrics.py` に足すテスト「red・壊しての確認・基準の点検の記録が無くても指標とページを作れる」 | 満たした | `test_builds_metrics_and_page_without_removed_steps`（通過） |
| AC6 | `scripts/` のテストがすべて通る | 自動 | `python3 -I -m unittest discover -s .claude/skills/develop-v2/scripts -p 'test_*.py'` → `OK` | 満たした | 51 件 OK |
| AC7 | `templates/report.example.json` から作ったページに、「設計の検証」の節として TLA+ の性質と Alloy の性質の両方が出る | 自動 | `scripts/test_verification_metrics.py` に足すテスト「例の報告のページに TLA+ と Alloy の性質が出る」 | 満たした | `test_example_page_shows_tla_and_alloy_properties`（通過。道具の印を外すと落ちる） |
| AC8 | SKILL.md が、計画の段階で非同期の入口ごとに「閉じた／止めた／止めて再開した／重なった／取得中に動かした」ときの振る舞いを書くよう求めている | 手動 | SKILL.md の計画の段階を読む → 5 つの場面が書かれている | 未確認 | レビュー役が SKILL.md に書かれていることを確認（手動の判定） |
| AC9 | SKILL.md が、検証の手がかりに当たったときだけ、PRD の承認と同じ `AskUserQuestion` で検証の要否を聞くよう求めている。選択肢には推奨・当たった手がかり・1 モデルの手間の目安が付き、Alloy は Alloy の手がかりに当たったときだけ出る | 手動 | SKILL.md の承認の段階を読む → 条件・選択肢・推奨の書き方が書かれている | 未確認 | レビュー役が SKILL.md に書かれていることを確認（手動の判定） |
| AC10 | SKILL.md が、守りを外してテストが落ちるかの確認を、非同期の守り（古い応答を捨てる、閉じた・止めたあとは何もしない など）に限って求めている | 手動 | SKILL.md のテストの段階を読む → 対象の守りと、壊す前の写し・`git apply`・`git apply -R`・`git diff` の手順が書かれている | 未確認 | レビュー役が SKILL.md に書かれていることを確認（手動の判定） |
| AC11 | SKILL.md が、経緯を知らないレビュー役を 1 回だけ立てるよう求めている。渡すものは PRD と差分の取り方。返った指摘のうち、普通の使い方で起きるものはすべて直す。端の場面だけのものは直すか、`unresolved` に載せる | 手動 | SKILL.md のレビューの段階を読む → 1 回だけであること、渡すもの、指摘の扱いが書かれている | 未確認 | レビュー役が SKILL.md に書かれていることを確認（手動の判定） |
| AC12 | SKILL.md が、報告のページの公開を PRD の承認を求めるとき・最後の報告・報告後の修正のあとの 3 つに限っている | 手動 | SKILL.md の報告のページの節を読む → この 3 つ以外の更新が無い | 未確認 | レビュー役が SKILL.md に書かれていることを確認（手動の判定） |
| AC13 | 作り直した `/develop-v2` で小さな開発を 1 つ行うと、聞かれるのは計画（PRD と検証の要否）の承認と、問題が起きたときだけで、PR とページができる | 手動 | 次の開発で `/develop-v2` を使う → 承認の後に止まらず PR とページの URL が返る | 未確認 | 次の開発で使って確かめる |

## 作り直した後の流れ（設計）
1. **計画**
   - 次を調べる。
     - 関係するモジュール
     - 呼び出し元
     - CLAUDE.md の設計制約
     - `review-lessons.md`
     - `pj-checklist` のエッジケース
     - 非同期の入口の一覧（入口ごとに 5 つの場面の振る舞い）
   - そのうえで `prd.md` を書く。
     - 目的・受け入れ基準・スコープ外・制約・確認方法は今の書式のまま。
     - 「影響分析」と「非同期の入口」の欄を足す。
   - 検証の手がかりを判定する。
     - TLA+: 順番で結果が変わる。
     - Alloy: ある時点のデータの形だけで決まる性質。
     - 両方に当たる性質は TLA+ に任せる。
2. **承認**
   - ページを公開する（`PRD 承認待ち`）。
   - `AskUserQuestion` で PRD の承認を求める。手がかりに当たったときは、検証の要否も同じ呼び出しで聞く。選択肢は次のとおり。
     - TLA+ だけ
     - Alloy だけ（Alloy の手がかりに当たったときだけ）
     - 両方（Alloy の手がかりに当たったときだけ）
     - しない
   - 推奨を 1 つ付け、当たった手がかりと、1 モデルにかかる時間の目安（約 6 分）を添える。
3. **設計の検証**（選ばれたときだけ）
   - モデル役を立てる（TLA+ と Alloy の両方なら 2 人を並列に）。依頼の形は今の `model-prompt.md` を使う。
   - 反例は、テストで再現する場面にする。
   - 守りを残した設計で性質が破れたら、PRD を直す。直したことは `attention` の「PRD 変更」に書く。
4. **実装・テスト・ドキュメント**
   - メインが書く。
   - 非同期の守りごとに、守りを外すとテストが落ちることを確かめる。
5. **固定のチェックとレビュー**
   - `make all` を通す。
   - 経緯を知らないレビュー役を 1 回だけ立てる。
   - 直したあとは、直した箇所だけメインが確かめる。
6. **PR**
   - draft で作り、ready にする。
   - Copilot のレビューを 1 回だけ最大 10 分待つ（今と同じ）。
7. **報告**
   - `report.json` を最終版にし、ページを公開し直す。
   - 指標を作って push する。
8. **報告後の修正**: 今と同じ。

途中で聞くのは次のときだけ。それ以外はメインが決め、`decisions` に書く（`by: "作業する側"`）。
- 承認した受け入れ基準を満たせない、または既存の機能を壊すと分かったとき。
- `make all` が 3 回続けて通らないとき。

## スコープ外
- `/develop` の変更（実験で D の 4 つを足したのは実験用の枝だけで、`/develop` はそのまま）。
- `/harness-audit` と `aggregate-metrics.py` の集計の考え方の変更（消えた項目が null になる対応だけする）。
- 報告のページの見た目の作り直し（消えた欄を出さない対応と、Alloy の性質を出す対応だけする）。
- 実験で使った PR（#351〜#365）と枝の片付け。

## 制約
- 進行の記録（`state.json` の段階の履歴・聞いた問いの数・`review_outcomes`、`metrics.json`、`/harness-audit` の集計）は今の形で残す。消えた手続きの項目は書かず、指標では null になる。
- 検証の道具は今のスクリプト（`run-tlc.py`、PR #350 の `run-alloy.py`）を使う。#350 の変更（`run-alloy.py`・テスト・例のモデル・`model-prompt.md`・ページと指標の Alloy 対応）はこの PR に取り込む。#350 の `docs/dev/` の記録は取り込まない。
- 決してしないこと（PR のマージ、`main` への push、force push、変更を捨てる操作）は今のまま残す。
- サブエージェントは `model` を指定せず、`subagent_type: "fork"` を使わずに立てる。
- `.claude/HARNESS.md`・`.claude/skills/harness-audit/SKILL.md` の /develop-v2 の説明を、新しい流れに合わせる。

## 確認方法
- 固定のテスト: `make all`（Lua 側は変えないので、通ることだけ確かめる）
- 受け入れ基準の確かめる方法のほかに: `docs/dev/` の過去の記録（red・mutate 付き）に `build-metrics.py` を走らせて、エラーにならないことを確かめる。

## 未決事項
- なし

## 変更履歴

| 日付 | 変更 | 理由 |
|---|---|---|
| 2026-12-05 | AC5 のテストの名前を「red・壊しての確認・基準の点検の記録が無くても指標とページを作れる」に変えた | D-006。元の名前の「mutate」が AC1 の検索に当たるため |
