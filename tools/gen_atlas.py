#!/usr/bin/env python3
"""日本語グリフアトラス生成 (マルチサイズ版): JPFont*.png + JPGlyphs.lua を出力

v2.26からの変更点:
  従来は48px一枚のアトラスをGPU縮小して全サイズを描いていたため、
  高さ12〜16pxの文字は縮小率0.2〜0.3倍となり画線が潰れていた。
  本版は複数サイズを「そのサイズでネイティブにラスタライズ」して焼き、
  実行時に要求サイズへ最も近いフェイスを選ぶ。小サイズは
  FreeTypeのヒンティングが効いた状態で焼かれるため潰れない。

  さらに小サイズ(--small-max 以下)は Bold ではなく Regular ウェイトを
  使う(小さいボールド漢字は画線が融合しやすいため)。Regularフォントが
  指定されない場合は全サイズ同一フォント。

出力:
  JPFont.png            : 最大サイズのアトラス (従来互換の名前)
  JPFont_<unitH>.png    : 行高ごとのアトラス
  JPGlyphs.lua          : 全フェイスのメトリクス (faces = {...})

使い方:
  python gen_atlas.py charset.txt font.ttf outdir \
      --sizes 10,12,14,17,21,27,48 [--small-font Regular.ttf --small-max 14]
"""
import argparse
import sys
from pathlib import Path

from PIL import Image, ImageDraw, ImageFont

round = lambda v: int(v + 0.5)

PAD = 1
MAX_TEX = 4096  # テクスチャ1辺の上限


def find_jp_index(path: str, size: int) -> int:
    """TTCから日本語フェイスを探す (単一フェイスなら0)"""
    for idx in range(0, 40):
        try:
            f = ImageFont.truetype(path, size, index=idx)
        except (OSError, ValueError):
            break
        name = " ".join(f.getname())
        if "JP" in name:
            return idx
    return 0


def pow2(v: int) -> int:
    p = 1
    while p < v:
        p *= 2
    return p


def build_face(chars, font_path: str, size: int, face_idx: int, max_width: int,
               alpha_gamma: float, force_unit_h: int = 0):
    """1サイズ分のアトラス画像とグリフ表を生成する

    force_unit_h: 行高 (unitH) を指定値に固定する。
      PoB は DrawString の height に 12/14/16/18/20/22/24 を使う。フックは
      「unitH >= height の最小フェイス」を選び height/unitH で拡縮するため、
      unitH が height と一致しないと非整数倍の縮小がかかり、小さな漢字が
      滲んで潰れる (16px 要求 → unitH 17 のフェイスを 0.94 倍、など)。
      そこで行高を要求値ぴったりに固定し、拡縮率 1.0 で等倍描画させる。
      余った行間はグリフを縦中央に寄せて吸収する (ascent を補正)。
    """
    font = ImageFont.truetype(font_path, size, index=face_idx)
    natural_h = round(size * 1.19)
    unit_h = force_unit_h if force_unit_h else natural_h

    # 1パス目: メトリクス収集
    entries = []
    for ch in chars:
        try:
            l, t, r, b = font.getbbox(ch)
        except Exception:
            continue
        w, h = r - l, b - t
        adv = font.getlength(ch)
        if w <= 0 or h <= 0:
            if adv > 0:  # 空白系: 送り幅のみ
                entries.append((ch, 0, 0, 0, 0, adv, None))
            continue
        entries.append((ch, l, t, w, h, adv, True))

    # アトラス幅: グリフ総面積からほぼ正方形になるPOT幅を選ぶ
    area = sum((e[3] + PAD) * (e[4] + PAD) for e in entries if e[6])
    width = min(max_width, max(256, pow2(round(area ** 0.5 * 1.10))))

    # 2パス目: 行詰めパッキング
    atlas = Image.new("RGBA", (width, MAX_TEX * 2), (0, 0, 0, 0))
    draw = ImageDraw.Draw(atlas)
    x, y, row_h = PAD, PAD, 0
    placed = {}
    for ch, l, t, w, h, adv, has_glyph in entries:
        if not has_glyph:
            placed[ch] = (0, 0, 0, 0, 0, 0, adv)
            continue
        if x + w + PAD > width:
            x = PAD
            y += row_h + PAD
            row_h = 0
        # グリフ原点(ペン位置)が (x - l, y - t) に来るように描く
        draw.text((x - l, y - t), ch, font=font, fill=(255, 255, 255, 255))
        placed[ch] = (x, y, w, h, l, t, adv)
        x += w + PAD
        row_h = max(row_h, h)
    used_h = y + row_h + PAD
    tex_h = pow2(used_h)
    if tex_h > MAX_TEX:
        sys.exit(f"エラー: size {size} のアトラス高 {used_h}px が上限 {MAX_TEX} を超過。"
                 f" --width を増やしてください。")
    atlas = atlas.crop((0, 0, width, tex_h))

    # 小サイズ用アルファ調整: AAで薄くなった画線をわずかに立てて視認性を上げる
    if alpha_gamma != 1.0:
        a = atlas.getchannel("A")
        lut = [min(255, round(255 * ((v / 255.0) ** alpha_gamma))) for v in range(256)]
        atlas.putalpha(a.point(lut))

    return {
        "font_name": " ".join(font.getname()),
        "size": size,
        "unitH": unit_h,
        # 行高を広げた分の余白は上下に均等配分し、ベースラインを下げる
        # (英字の描画位置と揃うようにするため)
        "ascent": font.getmetrics()[0] + max(0, (unit_h - natural_h) // 2),
        "texW": width,
        "texH": tex_h,
        "used_h": used_h,
        "atlas": atlas,
        "glyphs": placed,
    }


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("charset", type=Path)
    ap.add_argument("font", type=str, help="通常サイズ用フォント (Bold推奨)")
    ap.add_argument("outdir", type=Path)
    ap.add_argument("--sizes", type=str, default="",
                    help="焼くサイズ一覧 (カンマ区切り, 昇順推奨)")
    ap.add_argument("--width", type=int, default=4096,
                    help="アトラス横幅の上限 (default 4096)")
    ap.add_argument("--index", type=int, default=-1)
    ap.add_argument("--small-font", type=str, default=None,
                    help="このフォントを小サイズに使う (デフォルトは全サイズ同一フォント)")
    ap.add_argument("--small-max", type=int, default=0,
                    help="--small-font を適用する最大サイズ (default 0=無効)")
    ap.add_argument("--line-heights", type=str, default=None,
                    help="行高(unitH)を指定してフェイスを作る。PoBが要求する "
                         "height と一致させると等倍描画になり滲まない "
                         "(例: 12,14,16,18,20,22,24)")
    ap.add_argument("--small-alpha-gamma", type=float, default=1.0,
                    help="小サイズ(16px以下)のアルファ補正 (デフォルト 1.0=無効)")
    args = ap.parse_args()

    chars = sorted(set(args.charset.read_text(encoding="utf-8")) - {"\n", "\r"})

    # 焼くフェイスの一覧を組み立てる: (フォントpxサイズ, 固定する行高 or 0)
    # --line-heights: PoBが要求する height に unitH を一致させるフェイス。
    #   行高 H に収まる最大のフォントサイズ (自然な行高 round(s*1.19) <= H) を
    #   逆算して使う → 拡縮率 1.0 の等倍描画になり、小さな漢字が滲まない。
    # --sizes: 従来どおりフォントサイズ指定 (大見出し用の予備フェイス等)。
    plan = []
    if args.line_heights:
        for h in sorted({int(x) for x in args.line_heights.split(",")}):
            size = max(6, next((s for s in range(h, 5, -1)
                                if round(s * 1.19) <= h), 6))
            plan.append((size, h))
    for s in sorted({int(x) for x in args.sizes.split(",") if x.strip()}):
        plan.append((s, 0))

    faces = []
    for size, force_h in plan:
        use_small = args.small_font and size <= args.small_max
        font_path = args.small_font if use_small else args.font
        idx = args.index if args.index >= 0 else find_jp_index(font_path, size)
        gamma = args.small_alpha_gamma if size <= 16 else 1.0
        f = build_face(chars, font_path, size, idx, args.width, gamma, force_h)
        faces.append(f)
        print(f"size {size:3d}: {f['font_name']}, unitH {f['unitH']}"
              + (" (PoB要求高に固定)" if force_h else "")
              + f", atlas {f['texW']}x{f['texH']} (used {f['used_h']}px), "
              f"{len(f['glyphs'])} glyphs"
              + (" [small-font]" if use_small else "")
              + (f" [alpha^{gamma}]" if gamma != 1.0 else ""))

    args.outdir.mkdir(parents=True, exist_ok=True)

    # PNG出力: 最大フェイスは従来互換の JPFont.png、他は JPFont_<unitH>.png
    # (行高ベースの命名。同じフォントサイズで行高だけ違うフェイスがあり得るため)
    largest = faces[-1]
    for f in faces:
        fname = "JPFont.png" if f is largest else f"JPFont_{f['unitH']}.png"
        f["file"] = fname
        f["atlas"].save(args.outdir / fname)

    # JPGlyphs.lua 出力 (faces形式)
    #
    # ★重要: LuaJIT は 1プロトタイプ (関数) あたり 65,536 定数までしか持てない。
    # 全グリフを main チャンク直下の巨大テーブルコンストラクタで書くと、
    # フェイス数が増えた途端に
    #   "main function has more than 65536 constants"
    # でロードごと失敗し、日本語が全て [U+XXXX] 表示になる (PoBはLuaJIT)。
    # そのため gen_gamedict.py と同じく、グリフ表を無名関数のチャンクに
    # 分割して定数プールを分散させる。
    # (lua5.1 にはこの制限が無いため、検証は必ず luajit で行うこと)
    CHUNK = 3000
    lines = [
        "--[[",
        "    複数の文字高に対応する日本語フォントアトラス情報。",
        "    フェイス:",
    ]
    lines.extend(
        f"        {f['size']}px、行高{f['unitH']}、{f['font_name']}"
        for f in faces
    )
    lines.extend([
        "    グリフ表はLuaJITの定数上限を避けるため関数単位に分割する。",
        "]]--",
        "",
        "--[[",
        "    分割されたグリフ表を一つのテーブルへ統合する。",
        "]]--",
        "local function merge(dst, src)",
        "    for k, v in pairs(src) do",
        "        dst[k] = v",
        "    end",
        "    return dst",
        "end",
        "",
        "local faces = {}",
        "local g",
    ])
    for f in faces:
        chars = sorted(f["glyphs"], key=ord)
        lines.append("")
        lines.append("g = {}")
        for ci in range(0, len(chars), CHUNK):
            lines.append("merge(g, (function()")
            lines.append("    return {")
            for ch in chars[ci:ci + CHUNK]:
                x, y, w, h, ox, oy, adv = f["glyphs"][ch]
                lines.append("        [%d] = {%d, %d, %d, %d, %d, %d, %.2f},"
                             % (ord(ch), x, y, w, h, ox, oy, adv))
            lines.append("    }")
            lines.append("end)())")
        lines.extend([
            "faces[#faces + 1] = {",
            "    size = %d," % f["size"],
            '    file = "%s",' % f["file"],
            "    texW = %d," % f["texW"],
            "    texH = %d," % f["texH"],
            "    unitH = %d," % f["unitH"],
            "    ascent = %d," % f["ascent"],
            "    glyphs = g,",
            "}",
        ])
    lines.append("")
    lines.extend([
        "return {",
        "    version = 2,",
        "    faces = faces,",
        "}",
    ])
    (args.outdir / "JPGlyphs.lua").write_text("\n".join(lines) + "\n", encoding="utf-8")

    total_px = sum(f["texW"] * f["texH"] for f in faces)
    print(f"done: {len(faces)} faces, total texture {total_px / 1e6:.1f} Mpx")


if __name__ == "__main__":
    main()
