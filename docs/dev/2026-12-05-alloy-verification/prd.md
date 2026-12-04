# PRD: /develop-v2 で構造の制約が絡む開発を Alloy で設計検証する

- 状態: 承認
- 承認日: 2026-12-05
- ブランチ: feat/alloy-verification
- PR:

## 目的
/develop-v2 には、出来事の順番が絡む設計を TLA+ で検査する手順がある（#342）。ただ、順番に関係なく、ある時点のデータの形（親子の木、参照の解決、キーの名前空間、一意性、パスの包含）で壊れる設計は、TLA+ では書きにくい。テストでも形の組み合わせを書き切れない（例: 根が消えたスレッドの返信が別のスレッドに割れる、別のレビュー対象の draft のキーが重なる）。

/develop-v2 に、そういう設計を PRD の承認前に Alloy でモデルにし、Alloy Analyzer で決めた大きさまでの全部の形を検査する手順を**任意で**足す。TLA+ との線引きは**性質ごと**にする: 出来事の順番・時間で決まる性質は TLA+、ある時点のデータの形だけで決まる性質は Alloy。1 つの開発で両方を使うこともある。うまくいったと言える状態は次のとおり。

1. 構造の制約が絡む開発では、メインが決まった手がかりで気づき、TLA+ の手がかりと合わせて、どちらで検証するかをユーザーに 1 問で聞く。
2. 検証する開発では、モデル役が Alloy のモデルと性質（`assert`）を書き、性質ごとに守りを外した版で反例が出ること（モデルが甘くないこと）を確かめる。反例は日本語で PRD に書き戻され、確かめた性質は自動の受け入れ基準（反例の形をそのまま入れる busted のテスト）になる。
3. Alloy を手元の Docker で 1 つのコマンドで走らせ、結果を機械が読める形（JSON と終了コード）で受け取れる。
4. TLA+ と Alloy のどちらで確かめた性質かが、報告のページと指標に出る。

## 利用者
- /develop-v2 を進めるメインのエージェント（判定し、ユーザーに聞き、モデル役を立て、結果を PRD と記録に写す）。
- モデル役（TLA+ と同じ役が、Alloy のモデル・性質・守りを外した版も書き、`run-alloy.py` で検査する）。
- PRD を承認し、報告で結果を見るユーザー。
- `/harness-audit` で指標を集計する人。

## 受け入れ基準

AC1〜AC15 と AC24〜AC26 のテストは新しいファイル `.claude/skills/develop-v2/scripts/test_run_alloy.py`、AC16・AC17 のテストは既存のファイル `.claude/skills/develop-v2/scripts/test_verification_metrics.py` に書く（どちらも unittest。`python3 -I <ファイル>` で走る）。Docker と curl は、`PATH` の先頭に置いた偽のコマンドで置き換える（偽の `docker` は受け取った引数を記録し、`-o` に渡された出力のディレクトリに当たるホストのディレクトリへ、決められた `receipt.json` を書き、決められた出力と終了コードを返す）。表の「テスト」はこのファイルのテストの名前。

`receipt.json` は Alloy 6.2.0 の `exec -t json` が出力のディレクトリに書くファイル。`commands` の各コマンドは `name`・`type`（`check` / `run`）・`source`（`check Foo for 4` のようなコマンドの文。`expect` の部分は含まない）と、`expects`（`expect` を書かなければ -1、`expect 1` なら 1。`expect 0` と書くと `expects` の欄そのものが無い）を持ち、解が見つかったときだけ `solution`（`instances` を持つ配列）を持つ。`check` の解は反例、`run` の解は例。

| # | 基準 | 種類 | 確かめる方法 | 結果 | 根拠 |
|---|---|---|---|---|---|
| AC1 | `receipt.json` の `check` がすべて `solution` を持たず、`run` がすべて `solution` を持つとき、`run-alloy.py` の出力の JSON が `"result": "ok"` を持ち、終了コードが 0 になる | 自動 | テスト `test_all_checks_hold_reports_ok` | 満たした | test_all_checks_hold_reports_ok（通過、mutate killed。レビュー役 1・2 周目） |
| AC2 | AC1 のとき、出力の JSON の `commands` が `receipt.json` のコマンドごとに 1 件ずつ、`name`・`type` と、`check` なら `"result": "holds"`、`run` なら `"result": "instance"` を持つ | 自動 | テスト `test_commands_list_each_outcome` | 満たした | test_commands_list_each_outcome（通過、mutate killed。レビュー役 1・2 周目） |
| AC3 | `expects` が -1 の `check` が `solution` を持つとき、出力の JSON が `"result": "violation"`、`violation.kind` が `"counterexample"`、`violation.command` がその `check` の `name` を持ち、終了コードが 1 になる | 自動 | テスト `test_counterexample_reports_violation` | 満たした | test_counterexample_reports_violation（通過、mutate killed。レビュー役 1・2 周目） |
| AC4 | AC3 のとき、出力の JSON の `violation.instance` が、その `check` の `solution` の最初の `instances` の最初の要素（`receipt.json` の値そのまま）になる | 自動 | テスト `test_counterexample_includes_instance` | 満たした | test_counterexample_includes_instance（通過、mutate killed。レビュー役 1・2 周目） |
| AC5 | `expects` が -1 の `run` が `solution` を持たないとき、出力の JSON が `"result": "violation"`、`violation.kind` が `"no_instance"`、`violation.command` がその `run` の `name` を持ち、終了コードが 1 になる | 自動 | テスト `test_run_without_instance_reports_no_instance` | 満たした | test_run_without_instance_reports_no_instance（通過、mutate killed。レビュー役 1・2 周目） |
| AC6 | `expects` が 1 の `check` が `solution` を持ち、ほかのコマンドが AC1 の条件を満たすとき、出力の JSON が `"result": "ok"` を持ち、`commands` のその `check` が `"result": "counterexample"` と `"expected": true` を持ち、終了コードが 0 になる | 自動 | テスト `test_expected_counterexample_is_ok` | 満たした | test_expected_counterexample_is_ok（通過、mutate killed。レビュー役 1・2 周目） |
| AC7 | `expects` が 1 の `check` が `solution` を持たないとき、出力の JSON が `"result": "violation"`、`violation.kind` が `"expectation"`、`violation.command` がその `check` の `name` を持ち、終了コードが 1 になる | 自動 | テスト `test_unmet_expectation_reports_violation` | 満たした | test_unmet_expectation_reports_violation（通過、mutate killed。レビュー役 1・2 周目） |
| AC8 | `expects` を持たない `check`（`expect 0` と書いたもの）が `solution` を持つとき、出力の JSON が `"result": "violation"`、`violation.kind` が `"expectation"`、`violation.command` がその `check` の `name` を持ち、終了コードが 1 になる | 自動 | テスト `test_expect_zero_with_solution_reports_violation` | 満たした | test_expect_zero_with_solution_reports_violation（通過、mutate killed。レビュー役 1・2 周目） |
| AC9 | `<dir>/Spec.als` を渡したとき、偽の `docker` が受け取る引数が、`run`・`--rm`・`--name <名前>`・`<dir>` の読み取り専用の mount・jar の読み取り専用の mount・`<dir>` の外のホストの一時ディレクトリの書き込める mount・イメージ `eclipse-temurin:21-jre`・`java`・`-jar`・`exec`・`-f`・`-q`・`-t json`・`-o <その書き込める mount の中のパス>`・`-c *`・`Spec.als` を含む | 自動 | テスト `test_docker_args_run_all_commands` | 満たした | test_docker_args_run_all_commands（通過、mutate killed。レビュー役 1・2 周目） |
| AC10 | `--command Foo` を渡したとき、偽の `docker` が受け取る引数に `-c Foo` が含まれ、`-c *` が含まれない | 自動 | テスト `test_command_option_selects_command` | 満たした | test_command_option_selects_command（通過、mutate killed。レビュー役 1・2 周目） |
| AC11 | Alloy が `--timeout <秒>` を過ぎても終わらないとき、出力の JSON が `"result": "timeout"` を持ち、終了コードが 2 になり、偽の `docker` が、`run` に渡したのと同じ名前で `kill <名前>` を受け取る | 自動 | テスト `test_timeout_reports_timeout_and_kills` | 満たした | test_timeout_reports_timeout_and_kills（通過、mutate killed。レビュー役 1・2 周目） |
| AC12 | `docker` が `PATH` に無いとき、出力の JSON が `"result": "error"` と空でない文字列の `error` を持ち、終了コードが 2 になる | 自動 | テスト `test_missing_docker_reports_error` | 満たした | test_missing_docker_reports_error（通過、mutate killed。レビュー役 1・2 周目） |
| AC13 | `receipt.json` が書かれずに `docker` が終わったとき（構文エラー、Docker のデーモンが止まっているなど）、出力の JSON が `"result": "error"` と、`docker` の標準エラーの最後の空でない行を含む `detail` を持ち、終了コードが 2 になる（テストの偽の `docker` は、標準出力に 1 行、標準エラーに 3 行を書き、終了コード 1 で終わる） | 自動 | テスト `test_missing_receipt_reports_error_with_detail` | 満たした | test_missing_receipt_reports_error_with_detail（通過、mutate killed。レビュー役 1・2 周目） |
| AC14 | jar がキャッシュに無く、ダウンロードした jar の SHA-256 が決めた値と違うとき、終了コードが 2 になり、キャッシュのディレクトリに jar が残らない | 自動 | テスト `test_checksum_mismatch_removes_download` | 満たした | test_checksum_mismatch_removes_download（通過、mutate killed。レビュー役 1・2 周目） |
| AC15 | `--jar <path>` を渡したとき、ダウンロードせず（偽の `curl` が呼ばれず）、偽の `docker` が受け取る mount に `<path>` が含まれる | 自動 | テスト `test_jar_option_skips_download` | 満たした | test_jar_option_skips_download（通過、mutate killed。レビュー役 1・2 周目） |
| AC24 | `expects` が -1 の `check` が `solution` を持つとき、偽の `docker` が 2 回目に `-t text` と `-c <その check の name>` を含み `-t json` を含まない引数で呼ばれ、その標準出力に書いた本文が出力の JSON の `violation.text` になる | 自動 | テスト `test_counterexample_includes_text` | 満たした | test_counterexample_includes_text（通過、mutate killed。レビュー役 1・2 周目） |
| AC25 | 違反が `no_instance` のとき、偽の `docker` の `run` が 1 回だけ呼ばれ、出力の JSON の `violation.text` が null になる | 自動 | テスト `test_no_instance_runs_docker_once` | 満たした | test_no_instance_runs_docker_once（通過、mutate killed。レビュー役 1・2 周目） |
| AC26 | AC24 の 2 回目の `docker` が終了コード 1 で終わったとき、出力の JSON の `violation.text` が null で、`result` が `"violation"`、`violation.kind` が `"counterexample"`、終了コードが 1 になる | 自動 | テスト `test_text_failure_keeps_result` | 満たした | test_text_failure_keeps_result（通過、mutate killed。レビュー役 1・2 周目） |
| AC16 | 性質 3 つ（1 つ目は `tool: "tla"`・`result: "holds"`・`guard.result: "violated"`、2 つ目は `tool` 無し・`result: "holds"`・`guard.result: "holds"`、3 つ目は `tool: "alloy"`・`result: "violated"`・`guard` 無し）を持つ `verification`（`used: true`）を含む `report.json` から `build-metrics.py` で作った `metrics.json` の `verification.tools` が `{"tla": 2, "alloy": 1}` になる（`tool` の無い性質は `tla` に数える） | 自動 | テスト `test_build_metrics_counts_verification_tools` | 満たした | test_build_metrics_counts_verification_tools（通過、mutate killed。レビュー役 1・2 周目） |
| AC17 | AC16 の `metrics.json` を `docs/dev/` の下に置いて `aggregate-metrics.py --root <そのルート>` を走らせたとき、開発ごとの表の「設計の検証」の列が、`性質 3（Alloy 1）・破れた 1・守り外し 1/3` になる | 自動 | テスト `test_aggregate_metrics_shows_alloy_count` | 満たした | test_aggregate_metrics_shows_alloy_count（通過、mutate killed。レビュー役 1・2 周目） |
| AC18 | 下の対応表の値をすべて含む `verification`（`used: true`、TLA+ と Alloy の性質と実行を含む）を持つ `templates/report.example.json` から `build-report.py` で作ったページの「設計の検証」の節に、性質ごと・実行ごとの行が対応表どおりに表示される | 手動 | `python3 -I .claude/skills/develop-v2/templates/build-report.py .claude/skills/develop-v2/templates/report.example.json <scratchpad>/report.html` → ブラウザで開く → 「設計の検証」の節の各行に対応表どおりの文言が見える | 未確認 |  |
| AC19 | `verification` を `{"used": false, "reason": "<理由>"}` にした JSON で作ったページの「設計の検証」の節に、「TLA+・Alloy による検証はしていません」と `<理由>` が表示される | 手動 | 例の JSON の `verification` をその値に変えたものを scratchpad に作り、ページを作ってブラウザで開く → 節にその文言と理由が見える | 未確認 |  |
| AC20 | jar のキャッシュが空の状態で、`templates/alloy-example/ThreadRoot.als`（スレッドの根の決め方の例のモデル）を実際の Docker で走らせたとき、出力が `"result": "ok"` で終了コードが 0 になり、`commands` に `"expected": true` の `"counterexample"` の `check`（守りを外した版）が 1 つ以上ある | 手動 | `export XDG_CACHE_HOME=<scratchpad の空のディレクトリ>` → `python3 -I .claude/skills/develop-v2/scripts/run-alloy.py .claude/skills/develop-v2/templates/alloy-example/ThreadRoot.als; echo $?` → JSON に `"result": "ok"` と `"expected": true` の `check`、最後の行に `0` | 未確認 |  |
| AC21 | 例のモデルの守りを外した版の `check` を 1 つ `--command` で選び、`expect 1` を外したコピーを scratchpad に作って実際の Docker で走らせたとき、出力が `"result": "violation"` と `violation.kind` が `"counterexample"` と、`in_reply_to` と `Deleted` の値を含む `violation.text` を持ち、終了コードが 1 になる | 手動 | 例のモデルを scratchpad にコピーして、守りを外した版の `check` の `expect 1` を消す → `python3 -I .claude/skills/develop-v2/scripts/run-alloy.py <コピー> --command <その check の名前>; echo $?` → JSON に `"result": "violation"`・`"kind": "counterexample"`・`in_reply_to` と `Deleted` を含む `"text"`、最後の行に `1` | 未確認 |  |
| AC22 | AC20 を走らせたあと、`$XDG_CACHE_HOME/develop-v2/alloy-6.2.0.jar` ができていて、その SHA-256 が制約に書いた値になる | 手動 | AC20 のあとに `shasum -a 256 "$XDG_CACHE_HOME/develop-v2/alloy-6.2.0.jar"` → 制約の値と同じ | 未確認 |  |
| AC23 | `SKILL.md`・`templates/model-prompt.md`・`templates/prd.md`・`templates/implement-prompt.md` を読んだとき、下の「手順のチェックリスト」の項目がすべて書かれている | 手動 | 4 つのファイルを開き、チェックリストの項目ごとに書かれている箇所を探す → すべての項目に該当する箇所がある | 未確認 |  |

AC18 の対応表（「設計の検証」の節の表示）:

| 値 | 表示 |
|---|---|
| 性質の `tool: "alloy"` | 性質の行に「Alloy」 |
| 性質の `tool: "tla"` または `tool` が無い | 性質の行に「TLA+」 |
| Alloy の性質の `guard.result: "violated"` | 「守りを外すと反例が出る」（手数は出さない） |
| TLA+ の性質の `guard.result: "violated"` | 今のまま「守りを外すと破れる（<steps> 手）」 |
| 実行の `tool: "alloy"` | 実行の行に「Alloy」と、`command`（コマンドの名前）・`scope`（例 `for 4`）・`result`・`seconds` |
| 実行の `tool: "tla"` または `tool` が無い | 今のままの行（設定のファイル名・状態数など）に「TLA+」 |

AC23 の手順のチェックリスト:

1. `SKILL.md` の 1. ヒアリングに、Alloy の判定の手がかりの一覧（親子・木の参照、ID からの参照の解決と消えた参照、複合キー・名前空間・接頭辞、一意性・1 対 1 の対応、パスの包含・持ち主、グループ分け・重複の除去）がある。
2. TLA+ と Alloy の線引きが性質ごと（順番・時間で決まる性質は TLA+、ある時点のデータの形だけで決まる性質は Alloy、両方に当たる性質は TLA+）であり、Alloy 6 の時間の機能（`var`・`always` など）を使わないと書かれている。
3. どちらかの手がかりに 1 つでも当たったら、`AskUserQuestion` の 1 問で、当たった手がかりと選べる検証を聞く、と書かれている。選択肢は、TLA+ の手がかりだけに当たったら「TLA+ / しない」、Alloy の手がかりだけに当たったら「Alloy / しない」、両方に当たったら「TLA+ / Alloy / 両方 / しない」。どちらにも当たらなければ聞かない。
4. `model-prompt.md` に、Alloy のモデルの渡すもの（置き場所 `docs/dev/<dir>/alloy/`、`run-alloy.py` の場所、例のモデル `templates/alloy-example/`）と返す形（性質ごとの日本語の説明、守りを外した版と結果、実行の一覧、反例の日本語訳）が書かれている。
5. 大きさ（`for <n>`）は小さく（3〜4）始め、1 回の上限は 10 分（`run-alloy.py` の既定）、時間切れなら大きさを小さくして使った大きさを記録する、と書かれている。
6. 性質ごとに守りを外した版の `check` を同じファイルに `<性質>_unguarded` の名前と `expect 1` で書き、反例が出ることを確かめる（出なければモデルが甘いので直す）と書かれている。
7. 守りを残した設計で反例が出たら、反例を日本語に直して PRD に書き、意図した妥協なら「制約」に、直すべきものなら設計を変えて検査し直す、と書かれている。
8. Alloy で確かめた性質は自動の受け入れ基準にし、確かめる方法は busted のテスト（守りを外した版の反例の形をそのまま実際のコードに入れ、性質を照らす）にする、と書かれている（`SKILL.md` と `implement-prompt.md`）。
9. 仕様（`.als`）と `run-alloy.py` の出力（`alloy/results/<仕様の名前>.json`）を `docs/dev/<dir>/alloy/` に置いて PR に含める、と「記録」の表に書かれている。
10. `report.json` の `verification` の性質と実行に `tool`（`"tla"` / `"alloy"`）を書くことと、Alloy の実行の欄（`command`・`scope`・`result`・`seconds`）が書かれている。
11. `templates/prd.md` の「設計の検証」の欄の性質の表に、性質ごとに `TLA+` / `Alloy` を書く列がある。

## スコープ外
- 検証を必須にすること（任意のまま。聞いて、ユーザーが選んだときだけ行う）。
- Alloy 6 の時間の機能（`var`・`always` など）。順番が絡む性質は TLA+ に任せる。
- モデルとコードのずれを機械的に見つけること（モデルは手で写すもの。ずれは受け入れ基準のテストで補う）。
- Docker の無い環境で Alloy を走らせること（Java を直接使う経路）。
- 新しい段階（`phase`）や新しい役を足すこと。Alloy のモデルも TLA+ と同じモデル役が書き、ヒアリングの段階の中で行う。
- この開発そのものを Alloy・TLA+ で検証すること（`run-alloy.py` は逐次の処理で、データの形の制約も無い）。
- 例のモデルの性質を fude.nvim の Lua のテストにすること（例は手順の見本。プラグインのコードには触らない）。
- 実際の Docker を使うテストを `test_run_alloy.py` に入れること（AC20〜AC22 で手で確かめる）。
- 過去の開発の記録（`docs/dev/` の下）を書き直すこと。

## 制約
- 対象は `.claude/skills/develop-v2/`（`SKILL.md`、`templates/`、`scripts/`）と `.claude/HARNESS.md`。プラグインの Lua のコードには触らない。`make all` が通ること。
- 既存の手順・スクリプトの挙動は、Alloy を使わない開発では変わらない。`scripts/test_check_ac_tests.py`・`test_run_tlc.py`・`test_verification_metrics.py` の既存のテストが通ること。`tool` の無い `verification` の性質・実行は TLA+ のものとして今までどおり表示し、数える。`verification` 全体を比べる既存の 2 件（`test_build_metrics_counts_verification`・`test_build_metrics_verification_unused`）は、期待値に `tools`（`{"tla": 3, "alloy": 0}` / `{"tla": 0, "alloy": 0}`）を足して通す。それ以外の既存の欄の値と、既存のテストの比べ方は変えない。
- `run-alloy.py` は Python 3 の標準ライブラリだけで書き、`python3 -I` で走る（`run-tlc.py` に合わせる）。
  - 使い方: `python3 -I run-alloy.py <spec.als> [--command <名前>] [--timeout <秒>] [--jar <path>]`。`--command` を省くとすべてのコマンドを走らせる（`-c *`）。`--timeout` の既定は 600 秒。
  - 出力は標準出力への JSON 1 つ（`module`、`at`、`result`（`ok` / `violation` / `timeout` / `error`）、`commands`（`name`・`type`・`result`（`holds` / `counterexample` / `instance` / `no_instance`）・`expected`（`expect` を書いたコマンドだけ。結果が `expect` と合えば true）・`scope`（`receipt.json` の `source` から読んだ `for` の部分。読めなければ null））、`violation`（`kind`（`counterexample` / `no_instance` / `expectation`）・`command`・`instance`・`text`。最初の違反だけ）、`seconds`、`detail`、`error`）。終了コードは 0 = 違反なし、1 = 違反あり、2 = 走らせられない・時間切れ・読めない出力。
  - `text` は、違反に解があるとき、同じ jar・同じ mount で、`-t text` と `-c <violation.command>`（その違反のコマンドだけ）に変えて走らせた本文（取れなければ null、理由は `detail`。結果・終了コードは 1 回目のまま）。解の無い違反では走らせず null。2 回目の時間の上限は残りの持ち時間から取り、全体の上限を延ばさない。Alloy 6.2.0 の `receipt.json` の `instances[].values` はアトムがずれることがある（試作と例のモデルで確かめた。`skolems` は正しい）ため、反例を読むとき・テストの入力にするときは `text` を使い、`instance` の `values` は使わない。
  - コマンドの結果の判定: `expect` を書いていない `check` は反例が無ければよく、`run` は例があればよい。`expect 1`（`expects` が 1）は解があればよく、`expect 0`（`expects` の欄が無い）は解が無ければよい。
  - Docker で `eclipse-temurin:21-jre` を使い、Alloy は v6.2.0（`org.alloytools.alloy.dist.jar`、2025-01-09 の安定版）を SHA-256 `6b8c1cb5bc93bedfc7c61435c4e1ab6e688a242dc702a394628d9a9801edb78d` で確かめて、`${XDG_CACHE_HOME:-~/.cache}/develop-v2/alloy-6.2.0.jar` にキャッシュする。ダウンロードは `curl` で一時ファイルに取り、確かめてから置き場所へ移す。
  - Alloy の出力（`receipt.json` と解のファイル）は、仕様のディレクトリの外のホストの一時ディレクトリに書かせ、読んだら消す。仕様のディレクトリは読み取り専用で mount する。
  - 時間切れでは `docker kill <名前>` でコンテナを止める（`run-tlc.py` と同じ理由）。
  - 試作で分かったこと: arm64 の Linux のコンテナでは、ネイティブの SAT ソルバが無いという `ERROR kodkod.solvers.api.NativeCode - findPlatform unknown Linux aarch64` が出るが、Java の SAT4J で解けて結果は正しい。この行だけでは error にしない。`exec` は反例があっても終了コード 0 で終わるので、結果は `receipt.json` から読む。
- 例のモデル `templates/alloy-example/ThreadRoot.als` は `lua/fude/comments/data.lua` の `resolve_thread_key`（`build_comment_browser_entries` が使う、`in_reply_to_id` をたどって根を決め、親が見つからなければその親の ID をキーにする）を写す。性質は少なくとも「同じ根（消えた根を含む）から出た返信は同じキーになる」を持ち、守り「親が見つからなければその親の ID をキーにする」を外した版の `check`（`expect 1`）を同じファイルに置く。
- 報告のページの並びは今のまま。
- CLAUDE.md の規則（コミットの書き方、PR は日本語）に従う。

## 確認方法
- 固定のテスト: `make all`
- 受け入れ基準の「確かめる方法」のほかに、この開発で足すテスト・手で確かめること:
  - `python3 -I .claude/skills/develop-v2/scripts/test_run_alloy.py`（新規）と、`test_check_ac_tests.py`・`test_run_tlc.py`・`test_verification_metrics.py`（既存）が通る。

## 未決事項
なし

## 変更履歴
承認後に変わった点。日付・何を・なぜ（判断の記録の番号）。

| 日付 | 変更 | 理由 |
|---|---|---|
| 2026-12-05 | 制約: `verification` 全体を比べる既存のテスト 2 件は、期待値に `tools` を足して通すことを明記 | D-007 |
| 2026-12-05 | AC24〜AC26 を追加、AC21 に `violation.text` の確認を追加、制約の出力に `violation.text` と `instance` の `values` の注意を追加 | D-010 |
| 2026-12-05 | 制約と AC24: 2 回目の `-c` を違反のコマンドだけにする | D-011 |
