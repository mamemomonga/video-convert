#!/usr/bin/env bash
# vcv-sns.sh - ffmpeg を使った SNS 向け動画変換スクリプト
#
#   使い方: vcv-sns.sh [オプション] <サブコマンド> <入力ファイル>
#
# 出力ファイルはカレントディレクトリに「入力と同じベース名 + 新しい拡張子」で作成する。
# (入力がカレントディレクトリにあれば入力と同じ場所、別のディレクトリにあればカレントディレクトリ)
# 出力パスが入力と同じになる場合は、ベース名に "_<サブコマンド>" を付ける。
#
# 映像・音声のビットレートやエンコーダはサブコマンドごとに cmd_<サブコマンド>
# 関数の先頭で設定している。

set -euo pipefail

PROG=$(basename "$0")

# ---- 既定値(オプションで変更) ---------------------------------------------
OVERWRITE=0
AUDIOONLY_TEXT=音声のみ          # -t, --text
AUDIOONLY_BG='#0000FF'           # -c, --bg-color
FONT='/System/Library/Fonts/ヒラギノ角ゴシック W6.ttc'  # -f, --font

usage() {
	cat <<EOF
使い方: $PROG [オプション] <サブコマンド> <入力ファイル>

サブコマンド:
  gif2gifv    SNS向けGIFV変換       入力: GIF / WebP  → 出力: MP4 (音声なし)
  video2gifv  SNS向けGIFV作成       入力: ビデオ      → 出力: MP4 (720p, 2Mbps, 音声なし)
  video2sns   SNS向けビデオ変換     入力: ビデオ      → 出力: MP4 (720p, 2Mbps, AAC 160kbps)
  audio2sns   SNS向け音声のみビデオ 入力: オーディオ  → 出力: MP4 (720p, 24fps, ブルーバック+「音声のみ」, AAC 256kbps)

共通オプション:
  -y, --overwrite            出力ファイルが既に存在する場合に上書きする
  -h, --help                 このヘルプを表示

audio2sns オプション:
  -t, --text TEXT            画面に表示する文字                 既定: $AUDIOONLY_TEXT
  -c, --bg-color COLOR       背景色 (#RRGGBB や blue など)      既定: $AUDIOONLY_BG
  -f, --font PATH            フォントファイル                   既定: $FONT

  長いオプションは --name=VALUE 形式でも指定できます。
  オプションはサブコマンドや入力ファイルの前後どちらにも置けます。

例:
  $PROG video2sns movie.mov
  $PROG audio2sns --text "Audio Only" --bg-color "#003366" voice.wav
EOF
}

die() { echo "$PROG: エラー: $*" >&2; exit 1; }
info() { echo "$PROG: $*" >&2; }

# 終了時に削除する一時ディレクトリ
TMP_DIRS=()
cleanup() { [ ${#TMP_DIRS[@]} -eq 0 ] || rm -rf "${TMP_DIRS[@]}"; }
trap cleanup EXIT

need() { command -v "$1" >/dev/null 2>&1 || die "$1 が見つかりません"; }

# 出力パスを決める: out_path <入力> <拡張子> <サブコマンド>
out_path() {
	local in=$1 ext=$2 sub=$3
	local indir dir base out
	indir=$(cd "$(dirname "$in")" && pwd -P)
	dir=$(pwd -P)   # 出力先は常にカレントディレクトリ
	base=$(basename "$in")
	base=${base%.*}
	out="$dir/$base.$ext"
	# 入力と同じファイルになる場合は上書きしないよう名前を変える
	if [ "$out" = "$indir/$(basename "$in")" ]; then
		out="$dir/${base}_${sub}.$ext"
	fi
	if [ -e "$out" ] && [ "$OVERWRITE" -ne 1 ]; then
		die "出力ファイルが既に存在します: $out  (上書きは -y)"
	fi
	echo "$out"
}

ff() {
	ffmpeg -hide_banner -nostdin -loglevel warning -stats -y "$@"
}

# 偶数サイズ化
EVEN_SCALE="scale=trunc(iw/2)*2:trunc(ih/2)*2"
# 短辺720px(拡大はしない)、偶数サイズ
SCALE_720="scale='if(gte(iw,ih),-2,min(720,iw))':'if(gte(iw,ih),min(720,ih),-2)':flags=lanczos"

# ビットレートの2倍 (VBVバッファサイズ用) 例: 2M → 4M, 2500k → 5000k
double_rate() {
	local r=$1 n unit
	n=$(echo "$r" | sed -E 's/[^0-9]+$//')
	unit=$(echo "$r" | sed -E 's/^[0-9]+//')
	echo "$((n * 2))$unit"
}

# 映像エンコーダの引数を配列 VENC に設定する
#   venc vt   <ビットレート>                  … macOS VideoToolbox (H.264, ハードウェア)
#   venc vt   q<品質>                         … VideoToolbox 品質指定 (1〜100, 例: q65)
#   venc x264 <ビットレート> [プリセット]     … libx264 ビットレート指定
#   venc x264 crf<値> [プリセット]            … libx264 品質指定 (例: crf20)
venc() {
	local enc=$1 rate=$2 preset=${3:-medium}
	case "$enc" in
		vt)   VENC=(-c:v h264_videotoolbox -profile:v high -pix_fmt yuv420p -color_range tv) ;;
		x264) VENC=(-c:v libx264 -preset "$preset" -profile:v high -pix_fmt yuv420p) ;;
		*)    die "不明なエンコーダ: $enc" ;;
	esac
	case "$rate" in
		q*)   [ "$enc" = vt ]   || die "q<品質> は vt 用です"; VENC+=(-q:v "${rate#q}") ;;
		crf*) [ "$enc" = x264 ] || die "crf<値> は x264 用です"; VENC+=(-crf "${rate#crf}") ;;
		*)    VENC+=(-b:v "$rate" -maxrate "$rate" -bufsize "$(double_rate "$rate")") ;;
	esac
}

# ---- サブコマンド ---------------------------------------------------------

# SNS向けGIFV変換: GIF/WebP → MP4
cmd_gif2gifv() {
	venc vt q65
	local in=$1 out
	out=$(out_path "$in" mp4 gif2gifv)
	local dec=()
	case "$(echo "${in##*.}" | tr '[:upper:]' '[:lower:]')" in
		webp) dec=(-c:v webp_anim) ;;
	esac
	info "$in → $out"
	# 透過部分は白背景に合成してから yuv420p へ
	ff ${dec[@]+"${dec[@]}"} -i "$in" \
		-filter_complex "[0:v]format=rgba,${EVEN_SCALE},split[fg][t];[t]drawbox=c=white@1:replace=1:t=fill[bg];[bg][fg]overlay=format=auto,format=yuv420p[v]" \
		-map "[v]" -an "${VENC[@]}" \
		-movflags +faststart "$out"
	echo "$out"
}

# SNS向けGIFV作成: ビデオ → MP4 720p 2Mbps 音声なし
cmd_video2gifv() {
	venc vt 2M
	local in=$1 out
	out=$(out_path "$in" mp4 video2gifv)
	info "$in → $out"
	ff -i "$in" -map 0:v:0 -an -sn -dn \
		-vf "$SCALE_720" "${VENC[@]}" \
		-movflags +faststart "$out"
	echo "$out"
}

# SNS向けビデオ変換: ビデオ → MP4 720p 2Mbps / AAC 160kbps
cmd_video2sns() {
	venc vt 2M
	local abitrate=160k
	local in=$1 out
	out=$(out_path "$in" mp4 video2sns)
	info "$in → $out"
	ff -i "$in" -map 0:v:0 -map '0:a:0?' -sn -dn \
		-vf "$SCALE_720" "${VENC[@]}" \
		-c:a aac -b:a "$abitrate" -ac 2 \
		-movflags +faststart "$out"
	echo "$out"
}

# SNS向け音声のみビデオ: オーディオ → MP4 720p 24fps ブルーバック「音声のみ」 / AAC 256kbps
cmd_audio2sns() {
	venc vt 500k
	local abitrate=256k
	local in=$1 out
	out=$(out_path "$in" mp4 audio2sns)
	[ -f "$FONT" ] || die "フォントが見つかりません: $FONT (--font で指定)"
	info "$in → $out"

	local tmp
	tmp=$(mktemp -d "${TMPDIR:-/tmp}/vcv-sns.XXXXXX")
	TMP_DIRS+=("$tmp")

	local vin vf
	if ffmpeg -hide_banner -filters 2>/dev/null | grep -q ' drawtext '; then
		printf '%s' "$AUDIOONLY_TEXT" >"$tmp/text.txt"
		vin=(-f lavfi -i "color=c=${AUDIOONLY_BG/#\#/0x}:s=1280x720:r=24")
		vf="drawtext=fontfile='$FONT':textfile='$tmp/text.txt':fontsize=120:fontcolor=white:x=(w-text_w)/2:y=(h-text_h)/2"
	else
		# drawtext が無い ffmpeg の場合は ImageMagick で画像を作って使う
		need magick
		magick -size 1280x720 "xc:$AUDIOONLY_BG" -font "$FONT" -pointsize 120 \
			-fill white -gravity center -annotate +0+0 "$AUDIOONLY_TEXT" "$tmp/frame.png"
		vin=(-loop 1 -framerate 24 -i "$tmp/frame.png")
		vf="null"
	fi

	ff "${vin[@]}" -i "$in" \
		-map 0:v -map 1:a:0 -shortest \
		-vf "$vf" "${VENC[@]}" -r 24 \
		-c:a aac -b:a "$abitrate" -ac 2 \
		-movflags +faststart "$out"
	echo "$out"
}

# ---- メイン ---------------------------------------------------------------

# オプションの値を取り出す: 値が無ければエラー
optval() {
	[ $# -ge 2 ] && [ -n "$2" ] || die "オプション $1 には値が必要です"
}

ARGS=()
while [ $# -gt 0 ]; do
	opt=$1
	# --name=value 形式を分解
	case "$opt" in
		--*=*) set -- "${opt%%=*}" "${opt#*=}" "${@:2}"; opt=$1 ;;
	esac
	case "$opt" in
		-y|--overwrite) OVERWRITE=1; shift ;;
		-h|--help)      usage; exit 0 ;;
		-t|--text)      optval "$@"; AUDIOONLY_TEXT=$2; shift 2 ;;
		-c|--bg-color)  optval "$@"; AUDIOONLY_BG=$2; shift 2 ;;
		-f|--font)      optval "$@"; FONT=$2; shift 2 ;;
		--)             shift; ARGS+=("$@"); break ;;
		-?*)            usage >&2; die "不明なオプション: $opt" ;;
		*)              ARGS+=("$opt"); shift ;;
	esac
done

[ ${#ARGS[@]} -ge 2 ] || { usage >&2; exit 2; }
[ ${#ARGS[@]} -le 2 ] || die "引数が多すぎます: ${ARGS[*]:2}"

need ffmpeg

SUB=${ARGS[0]}
IN=${ARGS[1]}
[ -f "$IN" ] || die "入力ファイルが見つかりません: $IN"

case "$SUB" in
	gif2gifv|video2gifv|video2sns|audio2sns)
		"cmd_$SUB" "$IN" ;;
	*)
		usage >&2
		die "不明なサブコマンド: $SUB" ;;
esac
