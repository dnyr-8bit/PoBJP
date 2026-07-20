#!/usr/bin/env python3
"""JPGameDict.lua 生成: PoE公式トレードAPIの言語別データから英日対訳を作る

Mod文は共通ID (explicit.stat_XXXX) で英日を突き合わせるため正確。
アイテム名/ジェム名はIDが無いためカテゴリ内の並び順で対応付ける
(英日で件数が一致しないカテゴリは安全のためスキップ)。

使い方 (オンライン: 通常はこれだけ):
    python gen_gamedict.py --fetch

使い方 (オフライン: 取得済みJSONを渡す):
    python gen_gamedict.py --files en_stats.json ja_stats.json en_items.json ja_items.json

出力: src/dictionaries/JPGameDict.lua
併せて src/assets/charset.txt に新出文字を追記し、アトラス未収録文字があれば警告します。
"""

import argparse
import datetime
import json
import re
import sys
import urllib.request
from pathlib import Path

UA = {
    "User-Agent": "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0 Safari/537.36",
    "Accept": "application/json",
}
EN_BASE = "https://www.pathofexile.com/api/trade/data"
JA_BASE = "https://jp.pathofexile.com/api/trade/data"
REPOE = "https://raw.githubusercontent.com/repoe-fork/repoe-fork.github.io/master/data"
# RePoE stat_translations/ の全ファイル (効果行の公式訳)。
# GitHub API でディレクトリ一覧を動的取得し、失敗時はこのリストを使う。
STAT_TRANSLATION_FILES = [
    "active_skill_gem.json", "advanced_mod.json", "areas.json", "atlas.json",
    "atlas_relic.json", "aura_skill.json", "banner_aura_skill.json", "beam_skill.json",
    "brand_skill.json", "buff_skill.json", "curse_skill.json", "debuff_skill.json",
    "expedition_relic.json", "graft.json", "heist_equipment.json", "leaguestone.json",
    "mercenary_support.json", "minion_attack_skill.json", "minion_skill.json",
    "minion_spell_damage_skill.json", "minion_spell_skill.json", "mirage.json",
    "monster.json", "necropolis.json", "offering_skill.json", "passive_skill.json",
    "passive_skill_aura.json", "primordial_altar.json", "sanctum_relic.json",
    "secondary_debuff_skill.json", "sentinel.json", "single_minion_spell_skill.json",
    "skill.json", "strongbox.json", "support_gem.json", "tincture.json",
    "vaal_side_area.json", "variable_duration_skill.json", "village.json",
]


def list_stat_translation_files():
    """GitHub API で stat_translations/ のファイル一覧を取得。失敗時は定数を返す。"""
    api = ("https://api.github.com/repos/repoe-fork/repoe-fork.github.io/"
           "contents/data/stat_translations")
    try:
        data = fetch(api)
        files = [e["name"] for e in data if e.get("name", "").endswith(".json")]
        if files:
            return files
    except Exception:
        pass
    return STAT_TRANSLATION_FILES

# 表示行の数値トークン: 符号付き数値 or "(a-b)" レンジ表記
NUM_TOKEN = re.compile(r"\(\s*[-+]?\d+(?:\.\d+)?\s*-\s*[-+]?\d+(?:\.\d+)?\s*\)|[-+]?\d+(?:\.\d+)?")
# トレードAPIテキストのプレースホルダ "#" (符号が付くことがある)
HASH_TOKEN = re.compile(r"[-+]?#")

SKIP_STAT_SECTIONS = {"pseudo"}  # 疑似statは表示に出ない


def normalize_display(text: str):
    """表示行を正規化キーへ。数値/レンジを#に置換し、置換した実テキストを順に返す"""
    captures = []

    def repl(m):
        captures.append(m.group(0))
        return "#"

    return NUM_TOKEN.sub(repl, text), captures


def normalize_template(text: str) -> str:
    """トレードAPIテキスト('+#% to ...')を表示行正規化と同じ形に揃える"""
    return HASH_TOKEN.sub("#", text)


def fetch(url: str):
    req = urllib.request.Request(url, headers=UA)
    with urllib.request.urlopen(req, timeout=30) as res:
        return json.loads(res.read().decode("utf-8"))


PLACE = re.compile(r"\{(\d+)(?::[^}]*)?\}")


def build_statmap_from_entries(st_en_list, st_ja_list):
    """stat_translations 形式のエントリ列から statmap を構築 (共通ロジック)"""
    return build_statmap_repoe(st_en_list, st_ja_list)


def _text_lines(value) -> list[str]:
    """ツリーJSONの文字列/行配列を正規化する。"""
    if isinstance(value, str):
        return [line.strip() for line in value.replace("\r\n", "\n").split("\n")]
    if isinstance(value, list):
        return [str(line).strip() for line in value]
    return []


def _add_localized_text(exact: dict, en_value, ja_value) -> None:
    """同じノードIDの英日テキストを全文と描画行の両方で登録する。"""
    en_lines = _text_lines(en_value)
    ja_lines = _text_lines(ja_value)
    if not en_lines or not ja_lines:
        return
    en_full, ja_full = "\n".join(en_lines), "\n".join(ja_lines)
    if en_full and ja_full and en_full != ja_full:
        exact.setdefault(en_full, ja_full)
    # PoBは flavourText を行ごとに DrawString する版がある。公式の
    # ローカライズ済みツリーは通常同じ行数だが、異なる場合は
    # 最終行に残りを連結し、別ノードの文章と混ぜない。
    for i, en_line in enumerate(en_lines):
        if not en_line:
            continue
        if i < len(en_lines) - 1:
            ja_line = ja_lines[i] if i < len(ja_lines) else ""
        else:
            ja_line = "".join(ja_lines[i:]) if i < len(ja_lines) else ""
        if ja_line and en_line != ja_line:
            exact.setdefault(en_line, ja_line)


def build_passive_nodes(tree_en: dict, tree_ja: dict) -> dict:
    """パッシブノード名とフレーバーの対訳を作る。
    名前だけでなく flavourText も hash キーで英日を直接結合する。
    これにより、他のアイテムやノードの同じ文章片と取り違えない。"""
    exact = {}
    p_en = tree_en.get("passives", {})
    p_ja = tree_ja.get("passives", {})
    for k, nd in p_en.items():
        jn = p_ja.get(k)
        if not isinstance(nd, dict) or not isinstance(jn, dict):
            continue
        en_name, ja_name = nd.get("name"), jn.get("name")
        if en_name and ja_name and en_name != ja_name:
            exact.setdefault(en_name, ja_name)
        for field in ("flavourText", "flavour_text"):
            if nd.get(field) and jn.get(field):
                _add_localized_text(exact, nd[field], jn[field])
                break
    return exact


def build_oil_names(base_en: dict, base_ja: dict) -> dict:
    """ブライトオイルの短縮表示名 (PoBは "GoldenOil"→"Golden" と表示) の対訳。
    base_items の "金色のオイル" から "のオイル"/"オイル" を除いた色名を使う。"""
    exact = {}
    colors = ["Amber", "Azure", "Black", "Clear", "Crimson", "Golden", "Indigo",
              "Opalescent", "Prismatic", "Sepia", "Silver", "Teal", "Verdant", "Violet"]
    # 英語名→日本語フル名 を base_items から引く
    ja_full = {}
    for mid, e in base_en.items():
        if isinstance(e, dict) and e.get("name", "").endswith(" Oil"):
            j = base_ja.get(mid)
            if j:
                ja_full[e["name"]] = j.get("name")
    for c in colors:
        full = ja_full.get(c + " Oil")
        if not full:
            continue
        short = full.replace("のオイル", "").replace("オイル", "")
        if short and short != c:
            exact.setdefault(c, short)
    return exact


def build_flavour(fl_en: dict, fl_ja: dict) -> dict:
    """ユニーク等のフレーバーテキスト (公式日本語訳) を行単位の exact 辞書にする。
    PoBはフレーバーを行ごとに描画し、その行割りはゲームデータ由来 =
    RePoE英語の \r\n 分割と一致するため、行ペアで登録すればそのまま当たる。

    行数不一致時は、共通部分を行ペアにし、日本語が余れば最後の英語行へ結合、
    英語が余れば空文字を割り当てる (行ずれで英語が残るのを防ぐ)。"""
    exact = {}
    for fid, en_text in fl_en.items():
        ja_text = fl_ja.get(fid)
        if not en_text or not ja_text or en_text == ja_text:
            continue
        en_lines = [l.strip() for l in en_text.replace("\r\n", "\n").split("\n")]
        ja_lines = [l.strip() for l in ja_text.replace("\r\n", "\n").split("\n")]
        n_en, n_ja = len(en_lines), len(ja_lines)
        if n_en == n_ja:
            pairs = zip(en_lines, ja_lines)
        elif n_ja < n_en:
            # 日本語が少ない: 前から割り当て、余った英語行は空に
            pairs = [(en_lines[i], ja_lines[i] if i < n_ja else "") for i in range(n_en)]
        else:
            # 日本語が多い: 前から割り当て、最後の英語行に残りを結合
            head = list(zip(en_lines[:-1], ja_lines[: n_en - 1]))
            tail_ja = "".join(ja_lines[n_en - 1:])
            pairs = head + [(en_lines[-1], tail_ja)]
        for el, jl in pairs:
            if el and el != jl:
                exact.setdefault(el, jl)
    return exact


def build_skill_descriptions(gems_en, gems_ja) -> dict:
    """RePoE gems.json から active_skill.description の英日対訳を作る。
    PoBの grantedEffect.description と完全一致するので exact 辞書に入れる。"""
    exact = {}
    for k, e in gems_en.items():
        j = gems_ja.get(k)
        if not j:
            continue
        for field in ("description", "secondary_description"):
            ed = (e.get("active_skill") or {}).get(field)
            jd = (j.get("active_skill") or {}).get(field)
            if ed and jd and ed != jd:
                exact.setdefault(ed, jd)
        # サポートジェムの説明文
        est = (e.get("support_gem") or {}).get("support_text")
        jst = (j.get("support_gem") or {}).get("support_text")
        if est and jst and est != jst:
            exact.setdefault(est, jst)
    return exact


def build_statmap_repoe(st_en: list, st_ja: list) -> dict:
    """RePoE stat_translations から statmap を構築 (stat ID結合・語順入替対応)

    JAテンプレートのプレースホルダは #N (N=英語表示での出現順, 1始まり) で
    エンコードし、フック側で表示行から捕捉した数値を正しい位置へ代入する。
    """
    ja_by_ids = {tuple(e["ids"]): e.get("Japanese") for e in st_ja if e.get("Japanese")}
    statmap = {}
    for e in st_en:
        en_vars = e.get("English")
        ja_vars = ja_by_ids.get(tuple(e["ids"]))
        if not en_vars or not ja_vars:
            continue
        for en_v, ja_v in zip(en_vars, ja_vars):
            en_s, ja_s = en_v.get("string"), ja_v.get("string")
            if not en_s or not ja_s or en_v.get("is_markup") or ja_v.get("is_markup"):
                continue
            order = []

            def cap(m):
                order.append(int(m.group(1)))
                return "#"

            key = PLACE.sub(cap, en_s)
            key = re.sub(r"[-+]#", "#", key)
            pos_of = {}
            for i, stat_idx in enumerate(order):
                pos_of.setdefault(stat_idx, i + 1)

            bad = False

            def rep_ja(m):
                nonlocal bad
                idx = int(m.group(1))
                if idx not in pos_of:
                    bad = True
                    return "#"
                return "#" + str(pos_of[idx])

            val = PLACE.sub(rep_ja, ja_s)
            val = re.sub(r"[-+](#\d)", r"\1", val)
            key_raw = key  # 改行分割用に保持
            val_flat = val.replace("\r", "").replace("\n", "")
            if not bad and key.replace("\r", "").replace("\n", "") != val_flat:
                key_lines = key_raw.replace("\r", "").split("\n")
                val_lines = val.replace("\r", "").split("\n")
                if len(key_lines) > 1 and len(key_lines) == len(val_lines):
                    # 英日とも同数の行: 行ごとに登録。
                    # キーは裸の "#" (フック実行時の正規化と同形式)、
                    # 値は "#N" 連番 (フックが出現順に数値を代入)。
                    for kl, vl in zip(key_lines, val_lines):
                        kl, vl = kl.strip(), vl.strip()
                        if not (kl and vl and kl != vl):
                            continue
                        n_en = len(re.findall(r"#\d|#", kl))
                        # 値の #N を、この行内での出現順に 1..n へ振り直す
                        # (元は全体通し番号なので、2行目の #2 等が単独行では
                        #  範囲外になる。行内番号へ正規化する)
                        seen = {}
                        def _ja_renumber(m):
                            old = m.group(1)
                            if old not in seen:
                                seen[old] = str(len(seen) + 1)
                            return "#" + seen[old]
                        vl_renum = re.sub(r"#(\d)", _ja_renumber, vl)
                        # 振り直し後、値で参照する最大番号がキーのプレースホルダ数を
                        # 超えるならスキップ (整合しない)
                        vnums = [int(x) for x in re.findall(r"#(\d)", vl_renum)]
                        if vnums and max(vnums) > max(n_en, 1):
                            continue
                        # キー: プレースホルダを全て裸の "#" に
                        kl2 = re.sub(r"#\d", "#", kl)
                        # 値: 裸 "#" しかない場合は #1,#2,.. へ連番化、
                        #     #N があれば振り直し済みの vl_renum を使う
                        if "#" in vl and not re.search(r"#\d", vl):
                            jc = [0]
                            def ja_repl(m):
                                jc[0] += 1
                                return "#" + str(jc[0])
                            vl2 = re.sub(r"#", ja_repl, vl)
                        else:
                            vl2 = vl_renum
                        statmap.setdefault(kl2, vl2)
                elif len(key_lines) > 1 and len(val_lines) == 1:
                    # 英語が複数行・日本語が1行 (語順再構成で1文化された訳):
                    # 数値プレースホルダを含む英語行に日本語全文を割り当て、
                    # 他の英語行は空文字にする (PoBは行ごとに描画するため、
                    # 数値行の位置に訳文がまとまって出る)。
                    num_line_idx = next((i for i, kl in enumerate(key_lines) if "#" in kl), 0)
                    for i, kl in enumerate(key_lines):
                        kl = kl.strip()
                        if not kl:
                            continue
                        if i == num_line_idx:
                            statmap.setdefault(kl, val_lines[0].strip())
                        else:
                            statmap.setdefault(kl, "")
            val = val_flat
            if bad or key == val:
                continue
            key = key.replace("\r", "").replace("\n", "")
            statmap.setdefault(key, val)
    return statmap


def derive_pob_variants(statmap: dict) -> int:
    """既存訳から PoB 特有の言い回しを機械的に派生させる。
    例: "This Attack and Minions Convert..." の訳を流用して
        "This Spell and Minions Convert..." を作る (アタック→スペル)。
    確実な語句対応のみ扱い、曖昧な変換はしない。"""
    added = 0
    # (英語の置換ペア, 日本語の置換ペア) — 語句が確実に対応するもののみ
    rules = [
        (("This Attack and Minions", "This Spell and Minions"), ("このアタック", "このスペル")),
        (("Attacks Convert", "Spells Convert"), ("アタックは", "スペルは")),
    ]
    for (en_from, en_to), (ja_from, ja_to) in rules:
        for k in list(statmap):
            if en_from in k:
                nk = k.replace(en_from, en_to)
                if nk not in statmap:
                    nv = statmap[k].replace(ja_from, ja_to)
                    statmap[nk] = nv
                    added += 1
    return added


def build_statmap(en_stats: dict, ja_stats: dict) -> dict:
    ja_by_id = {}
    for section in ja_stats["result"]:
        for e in section.get("entries", []):
            ja_by_id[e["id"]] = e.get("text", "")
    statmap = {}
    skipped = 0
    for section in en_stats["result"]:
        if section.get("id") in SKIP_STAT_SECTIONS:
            continue
        for e in section.get("entries", []):
            en_text = e.get("text", "")
            ja_text = ja_by_id.get(e["id"])
            if not en_text or not ja_text or en_text == ja_text:
                continue
            key = normalize_template(en_text)
            val = normalize_template(ja_text)
            if key.count("#") != val.count("#"):
                skipped += 1
                continue  # プレースホルダ数不一致は代入不能
            statmap.setdefault(key, val)
    if skipped:
        print(f"  (プレースホルダ数不一致でスキップ: {skipped}件)")
    return statmap


def build_repoe_names(gems_en, gems_ja, base_en, base_ja, uniq_en=None, uniq_ja=None) -> dict:
    """RePoEデータからジェム名・ベースアイテム名をメタデータIDで結合 (順序非依存で正確)"""
    exact = {}

    def gem_key(e):
        bi = e.get("base_item") or {}
        return (bi.get("id"), e.get("discriminator"))

    ja_gems = {gem_key(e): e for e in gems_ja}
    for e in gems_en:
        j = ja_gems.get(gem_key(e))
        en_v = e.get("display_name")
        ja_v = j.get("display_name") if j else None
        if en_v and ja_v and en_v != ja_v:
            exact.setdefault(en_v, ja_v)

    for mid, e in base_en.items():
        j = base_ja.get(mid)
        en_v = e.get("name")
        ja_v = j.get("name") if j else None
        if en_v and ja_v and en_v != ja_v:
            exact.setdefault(en_v, ja_v)

    # ユニークアイテム名: id(英語名)で英日結合
    if uniq_en and uniq_ja:
        ja_by_id = {e.get("id"): e.get("name") for e in uniq_ja.values() if e.get("id")}
        for e in uniq_en.values():
            en_v = e.get("id") or e.get("name")
            ja_v = ja_by_id.get(en_v)
            if en_v and ja_v and en_v != ja_v:
                exact.setdefault(en_v, ja_v)
    return exact


def build_affix_names(mods_en: dict, mods_ja: dict) -> dict:
    """RePoEのmod定義から接頭辞/接尾辞の表示名を英日対応させる。

    mods.json の ``name`` は、例えば ``Chemist's`` や ``of Staunching``
    のようなアイテム名に組み込まれる表示文字列。stat_translations には
    効果文しかないため、フラスコ名の翻訳にはこのデータが必要になる。
    同じ英語名に複数の日本語がある場合は安全側に倒して登録しない。
    """
    variants = {}
    for mid, en in mods_en.items():
        ja = mods_ja.get(mid)
        en_v = en.get("name") if isinstance(en, dict) else None
        ja_v = ja.get("name") if isinstance(ja, dict) else None
        if en_v and ja_v and en_v != ja_v:
            variants.setdefault(en_v, set()).add(ja_v)
    return {en: next(iter(values)) for en, values in variants.items() if len(values) == 1}


def build_items(en_items: dict, ja_items: dict) -> dict:
    exact = {}
    ja_sections = {s["id"]: s for s in ja_items["result"]}
    for sec in en_items["result"]:
        ja_sec = ja_sections.get(sec["id"])
        if not ja_sec:
            continue
        en_entries = sec.get("entries", [])
        ja_entries = ja_sec.get("entries", [])
        if len(en_entries) != len(ja_entries):
            print(f"  カテゴリ {sec['id']}: 件数不一致 ({len(en_entries)} vs {len(ja_entries)}) → スキップ")
            continue
        for en_e, ja_e in zip(en_entries, ja_entries):
            for field in ("name", "type"):
                en_v, ja_v = en_e.get(field), ja_e.get(field)
                if en_v and ja_v and en_v != ja_v:
                    exact.setdefault(en_v, ja_v)
    return exact


def lua_quote(s: str) -> str:
    s = s.replace("\\", "\\\\").replace('"', '\\"').replace("\n", "\\n").replace("\r", "")
    return '"' + s + '"'


CHUNK = 6000  # LuaJITの1プロトタイプ65,536定数制限を回避


def add_fully_normalized_variants(statmap: dict) -> int:
    """各キーについて、固定数値 (小数含む) も # 化したバリアントを追加登録する。
    フック実行時の正規化 (表示行の固定文言の数字も # にしてしまう) と一致させる。

    例: "... per 0.1 metre ..." (0.1は固定) → "... per # metre ..." も登録。
        "Consumes # Charge ... from 1 Flask ..." → "... from # Flask ..." も登録。

    キーは「プレースホルダ (#/#N) と固定数値をすべて # にし、出現順に #1,#2,..
    と番号付けし直したフォーム」。値も、フックが表示行の数値を出現順に拾う前提で
    その番号に合わせて #N を振り直す。フックは #N があれば番号で、無ければ順番で
    代入するので、固定数値の位置にも元の数字が復元される。
    """
    import re as _re
    added = 0
    # プレースホルダ (#N / 裸#) と固定数値 (整数・小数) を出現順に拾うパターン
    TOKEN = _re.compile(r"#\d+|#|\d+\.\d+|\d+")
    for k in list(statmap):
        if "#" not in k:
            continue
        # キー内のトークンを順に見て、固定数値が1つでもあるか判定しつつ
        # 各トークンが「プレースホルダか固定数値か」を記録
        toks = []  # (is_placeholder, original_number_or_None)
        has_literal = False
        for m in TOKEN.finditer(k):
            t = m.group(0)
            if t.startswith("#"):
                num = t[1:] if len(t) > 1 else None  # #N の N、裸#はNone
                toks.append((True, num))
            else:
                has_literal = True
                toks.append((False, None))
        if not has_literal:
            continue  # 固定数値なし → バリアント不要
        # fk: 全トークンを # に置換 (位置は保つ)
        fk = TOKEN.sub("#", k)
        if fk == k or fk in statmap:
            continue
        # 出現順の通し番号 (1始まり) を各トークンへ割り当て、
        # 元のプレースホルダ番号 → 通し番号 のマップを作る
        ph_map = {}  # 元#N の N (or 裸#の出現順) → fk上の通し番号
        bare_seq = 0
        for idx, (is_ph, num) in enumerate(toks, start=1):
            if is_ph:
                if num is not None:
                    ph_map[num] = idx
                else:
                    bare_seq += 1
                    ph_map[("bare", bare_seq)] = idx
        val = statmap[k]
        if _re.search(r"#\d", val):
            # 値が #N 形式: 元番号 → 通し番号へ
            def _remap(m):
                return "#" + str(ph_map.get(m.group(1), m.group(1)))
            nv = _re.sub(r"#(\d+)", _remap, val)
        else:
            # 値が裸 # 形式: 出現順に、対応する裸プレースホルダの通し番号へ
            seq = [0]
            def _seqrepl(m):
                seq[0] += 1
                return "#" + str(ph_map.get(("bare", seq[0]), seq[0]))
            nv = _re.sub(r"#", _seqrepl, val)
        statmap.setdefault(fk, nv)
        added += 1
    return added


def write_lua(out: Path, exact: dict, statmap: dict) -> None:
    lines = [
        "--[[",
        "    RePoEとPoE公式トレードAPIから生成したゲームデータ辞書。",
        "    スキーマ2ではパッシブノードのフレーバーテキストを収録する。",
        "]]--",
        "-- スキーマ: 2 (パッシブノードフレーバー)",
        "local exact = {}",
        "local statmap = {}",
        "",
        "--[[",
        "    分割して出力された辞書を一つのテーブルへ統合する。",
        "]]--",
        "local function merge(dst, src)",
        "    for k, v in pairs(src) do",
        "        dst[k] = v",
        "    end",
        "end",
    ]

    def emit(name: str, d: dict) -> None:
        keys = sorted(d)
        for ci in range(0, len(keys), CHUNK):
            lines.append("merge(%s, (function()" % name)
            lines.append("    return {")
            for k in keys[ci : ci + CHUNK]:
                lines.append(f"        [{lua_quote(k)}] = {lua_quote(d[k])},")
            lines.append("    }")
            lines.append("end)())")

    emit("exact", exact)
    emit("statmap", statmap)
    lines.extend([
        "return {",
        "    exact = exact,",
        "    statmap = statmap,",
        "}",
    ])
    out.write_text("\n".join(lines), encoding="utf-8", newline="\n")


def write_json(out: Path, exact: dict, statmap: dict) -> None:
    """実行コードを含まない、オンライン更新用の辞書JSONを出力する。"""
    payload = {
        "schema": 2,
        "generatedAt": datetime.datetime.now(datetime.timezone.utc).isoformat(),
        "source": "RePoE and Path of Exile trade API",
        "exact": exact,
        "statmap": statmap,
    }
    out.parent.mkdir(parents=True, exist_ok=True)
    out.write_text(
        json.dumps(payload, ensure_ascii=False, sort_keys=True, separators=(",", ":")),
        encoding="utf-8",
        newline="\n",
    )


def update_charset(base: Path, texts) -> int:
    charset_path = base / "charset.txt"
    chars = set(charset_path.read_text(encoding="utf-8")) if charset_path.is_file() else set()
    before = len(chars)
    for t in texts:
        for ch in t:
            if ord(ch) >= 0x80:
                chars.add(ch)
    chars.discard("\n")
    chars.discard("\r")
    charset_path.write_text("".join(sorted(chars)), encoding="utf-8", newline="\n")
    return len(chars) - before


def check_glyph_coverage(base: Path, texts) -> None:
    glyphs_path = base / "JPGlyphs.lua"
    if not glyphs_path.is_file():
        return
    # グリフ表のコードポイントを拾う。
    # gen_atlas の出力形式は変わり得るため (LuaJIT対策のチャンク分割で
    # 先頭タブが無くなった等)、行頭の空白は任意にして緩くマッチさせる。
    # ここが噛み合わないと「全文字が未収録」という誤警告が出る。
    have = set(int(m) for m in re.findall(
        r"^[ \t]*\[(\d+)\]\s*=\s*\{",
        glyphs_path.read_text(encoding="utf-8"), re.M))
    if not have:
        print("注意: JPGlyphs.lua からグリフを1つも読めませんでした "
              "(形式変更の可能性)。網羅チェックをスキップします。")
        return
    missing = set()
    for t in texts:
        for ch in t:
            if ord(ch) >= 0x80 and ord(ch) not in have:
                missing.add(ch)
    if missing:
        print(f"\n警告: アトラス未収録文字 {len(missing)} 種: {''.join(sorted(missing))[:80]}")
        print("charset.txt は更新済みなので、gen_atlas.py でアトラスを再生成してください。")
    else:
        print("グリフ網羅性: OK (アトラス再生成は不要)")


def main() -> None:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    g = ap.add_mutually_exclusive_group(required=True)
    g.add_argument("--fetch", action="store_true", help="公式トレードAPIから取得")
    g.add_argument("--files", nargs=4, metavar=("EN_STATS", "JA_STATS", "EN_ITEMS", "JA_ITEMS"))
    ap.add_argument("--no-trade", action="store_true", help="トレードAPI(ユニーク名)をスキップ")
    ap.add_argument("--skill-desc-files", nargs=2, metavar=("GEMS_EN", "GEMS_JA"), help="RePoE gems.json (スキル説明用, オフライン)")
    ap.add_argument("--repoe-files", nargs=6, metavar=("GEMS_EN", "GEMS_JA", "BASE_EN", "BASE_JA", "UNIQ_EN", "UNIQ_JA"), help="RePoEのjson (オフライン用)")
    default_out = Path(__file__).resolve().parent.parent / "src" / "dictionaries" / "JPGameDict.lua"
    ap.add_argument("--out", type=Path, default=default_out)
    ap.add_argument("--json-out", type=Path,
                    help="オンライン更新用のデータ専用JSONも出力")
    args = ap.parse_args()

    repoe_exact = {}
    repoe_statmap = {}
    en_stats = ja_stats = en_items = ja_items = {"result": []}
    if args.fetch:
        print("RePoEから取得中 (ジェム名/ベース名/Mod文, ID結合)...")
        gems_en = fetch(f"{REPOE}/gems_minimal.json")
        gems_ja = fetch(f"{REPOE}/Japanese/gems_minimal.json")
        base_en = fetch(f"{REPOE}/base_items.json")
        base_ja = fetch(f"{REPOE}/Japanese/base_items.json")
        uniq_en = fetch(f"{REPOE}/uniques.json")
        uniq_ja = fetch(f"{REPOE}/Japanese/uniques.json")
        repoe_exact = build_repoe_names(gems_en, gems_ja, base_en, base_ja, uniq_en, uniq_ja)
        print(f"  名前(ジェム/ベース/ユニーク): {len(repoe_exact)} 件")
        mods_en = fetch(f"{REPOE}/mods.json")
        mods_ja = fetch(f"{REPOE}/Japanese/mods.json")
        affix_names = build_affix_names(mods_en, mods_ja)
        for kk, vv in affix_names.items():
            repoe_exact.setdefault(kk, vv)
        print(f"  接頭辞/接尾辞名 (フラスコmod等): {len(affix_names)} 件")
        # スキル説明文 (散文)
        gems_full_en = fetch(f"{REPOE}/gems.json")
        gems_full_ja = fetch(f"{REPOE}/Japanese/gems.json")
        fl_en = fetch(f"{REPOE}/flavour.json")
        fl_ja = fetch(f"{REPOE}/Japanese/flavour.json")
        flavour = build_flavour(fl_en, fl_ja)
        for kk, vv in flavour.items():
            repoe_exact.setdefault(kk, vv)
        print(f"  フレーバーテキスト: {len(flavour)} 件")
        tree_en = fetch(f"{REPOE}/passive_skill_trees/Default.json")
        tree_ja = fetch(f"{REPOE}/Japanese/passive_skill_trees/Default.json")
        nodes = build_passive_nodes(tree_en, tree_ja)
        p_en, p_ja = tree_en.get("passives", {}), tree_ja.get("passives", {})
        flavour_node_count = sum(
            1 for key, nd in p_en.items()
            if isinstance(nd, dict) and isinstance(p_ja.get(key), dict)
            and any(nd.get(field) and p_ja[key].get(field)
                    for field in ("flavourText", "flavour_text"))
        )
        # ノードIDで直接対応付けた訳は、汎用 flavour.json よりも
        # 文脈が確実なため必ず優先する。
        repoe_exact.update(nodes)
        print(f"  パッシブノード名/フレーバー: {len(nodes)} 件"
              f" (フレーバー付きノード: {flavour_node_count} 件)")
        oils = build_oil_names(base_en, base_ja)
        for kk, vv in oils.items():
            repoe_exact.setdefault(kk, vv)
        print(f"  オイル名: {len(oils)} 件")
        skill_desc = build_skill_descriptions(gems_full_en, gems_full_ja)
        for kk, vv in skill_desc.items():
            repoe_exact.setdefault(kk, vv)
        print(f"  スキル説明文: {len(skill_desc)} 件")
        st_en = fetch(f"{REPOE}/stat_translations.json")
        st_ja = fetch(f"{REPOE}/Japanese/stat_translations.json")
        repoe_statmap = build_statmap_repoe(st_en, st_ja)
        print(f"  Mod文: {len(repoe_statmap)} 件")
        skill_stat_count = 0
        for fname in list_stat_translation_files():
            try:
                se = fetch(f"{REPOE}/stat_translations/{fname}")
                sj = fetch(f"{REPOE}/Japanese/stat_translations/{fname}")
            except Exception:
                continue
            for kk, vv in build_statmap_from_entries(se, sj).items():
                if kk not in repoe_statmap:
                    repoe_statmap[kk] = vv
                    skill_stat_count += 1
        print(f"  スキル効果ステータス: +{skill_stat_count} 件")
        variant_count = derive_pob_variants(repoe_statmap)
        print(f"  PoB特有表現の派生: +{variant_count} 件")
        if not args.no_trade:
            print("公式トレードAPIから取得中 (ユニーク名, 失敗しても続行)...")
            try:
                en_items = fetch(f"{EN_BASE}/items")
                ja_items = fetch(f"{JA_BASE}/items")
                en_stats = fetch(f"{EN_BASE}/stats")
                ja_stats = fetch(f"{JA_BASE}/stats")
            except Exception as exc:
                print(f"  トレードAPI取得失敗 (ユニーク名なしで続行): {exc}")
    else:
        en_stats, ja_stats, en_items, ja_items = (json.loads(Path(p).read_text(encoding="utf-8")) for p in args.files)
        if args.repoe_files:
            gems_en, gems_ja, base_en, base_ja, uniq_en, uniq_ja = (json.loads(Path(p).read_text(encoding="utf-8")) for p in args.repoe_files)
            repoe_exact = build_repoe_names(gems_en, gems_ja, base_en, base_ja, uniq_en, uniq_ja)
            print(f"RePoE: {len(repoe_exact)} 件")

    print("Mod文 (statmap) を構築...")
    statmap = dict(repoe_statmap)
    trade_statmap = build_statmap(en_stats, ja_stats)
    for k, v in trade_statmap.items():
        statmap.setdefault(k, v)
    print(f"  計 {len(statmap)} 件")
    print("アイテム/ジェム名 (exact) を構築...")
    exact = dict(repoe_exact)  # ID結合のRePoEを優先
    trade_exact = build_items(en_items, ja_items)
    added = 0
    for k, v in trade_exact.items():
        if k not in exact:
            exact[k] = v
            added += 1
    print(f"  RePoE {len(repoe_exact)} + トレードAPI補完 {added} = 計 {len(exact)} 件")

    # PoBはサポートジェムを "Support" 抜きの名前で表示するため、
    # "X Support"/"Yサポート" ペアからサフィックス抜き版も登録する
    support_added = 0
    for k in list(exact):
        if k.endswith(" Support"):
            stripped = k[: -len(" Support")]
            v = exact[k]
            v2 = v[: -len("サポート")] if v.endswith("サポート") else v
            if stripped not in exact:
                exact[stripped] = v2
                support_added += 1
    print(f"  サポートジェム名 (Supportサフィックス抜き): +{support_added} 件")

    fnv = add_fully_normalized_variants(statmap)
    print(f"固定数値バリアント: +{fnv} 件")
    write_lua(args.out, exact, statmap)
    if args.json_out:
        write_json(args.json_out, exact, statmap)
        print(f"JSON出力: {args.json_out}")
    gem_ok = "Barrage" in exact
    print(f"出力: {args.out} (ジェム名: {'あり' if gem_ok else 'なし!'})")

    base = args.out.parent
    if base.name == "dictionaries" and base.parent.name == "src":
        base = base.parent / "assets"
    texts = list(statmap.values()) + list(exact.values())
    added = update_charset(base, texts)
    print(f"charset.txt: 新出文字 {added} 件を追記")
    check_glyph_coverage(base, texts)


if __name__ == "__main__":
    main()
