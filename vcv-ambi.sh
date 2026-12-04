#!/usr/bin/env bash
# vcv-ambi.sh - ffmpeg を使った Ambisonics 動画変換スクリプト
#
#   使い方: vcv-ambi.sh [オプション] <サブコマンド> <入力ファイル>
#
# 出力ファイルはカレントディレクトリに「入力と同じベース名 + 新しい拡張子」で作成する。
# (入力がカレントディレクトリにあれば入力と同じ場所、別のディレクトリにあればカレントディレクトリ)
# 出力パスが入力と同じになる場合は、ベース名に "_<サブコマンド>" を付ける。

set -euo pipefail

PROG=$(basename "$0")

# ---- 既定値(オプションで変更) ---------------------------------------------
OVERWRITE=0
AMBI_IN=ambix                    # -i, --ambi-in

usage() {
	cat <<EOF
使い方: $PROG [オプション] <サブコマンド> <入力ファイル>

サブコマンド:
  ambisplit   Ambisonics分離        入力: ビデオ(Mono×4ch) → 出力: MOV(映像コピー,音声なし) + WAV(32bit float, 1OA AmbiX 4ch)

共通オプション:
  -y, --overwrite            出力ファイルが既に存在する場合に上書きする
  -h, --help                 このヘルプを表示

ambisplit オプション:
  -i, --ambi-in ambix|fuma   入力チャンネル順                   既定: $AMBI_IN
                               ambix: W,Y,Z,X (ACN/SN3D) のまま
                               fuma : W,X,Y,Z (W -3dB) から AmbiX へ変換

  長いオプションは --name=VALUE 形式でも指定できます。
  オプションはサブコマンドや入力ファイルの前後どちらにも置けます。

例:
  $PROG ambisplit 360video.mov
  $PROG ambisplit --ambi-in=fuma 360video.mov
EOF
}

die() { echo "$PROG: エラー: $*" >&2; exit 1; }
info() { echo "$PROG: $*" >&2; }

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

# ---- サブコマンド ---------------------------------------------------------

# Ambisonics分離: ビデオ(Mono×4) → MOV(映像コピー) + WAV(f32, 1OA AmbiX 4ch)
cmd_ambisplit() {
	local in=$1 out_mov out_wav
	need ffprobe
	out_mov=$(out_path "$in" mov ambisplit)
	out_wav=$(out_path "$in" wav ambisplit)

	# 音声ストリームのチャンネル数一覧
	local chs nstreams
	chs=$(ffprobe -v error -select_streams a -show_entries stream=channels -of csv=p=0 "$in" | tr -d ' ' | tr '\n' ' ')
	nstreams=$(echo $chs | wc -w | tr -d ' ')

	# まず入力の4チャンネルをモノラル [m0]..[m3] に分解する
	local split
	if [ "$nstreams" -ge 4 ] && [ "$(echo $chs | cut -d' ' -f1-4)" = "1 1 1 1" ]; then
		info "音声: モノラル×4ストリーム"
		split="[0:a:0]anull[m0];[0:a:1]anull[m1];[0:a:2]anull[m2];[0:a:3]anull[m3]"
	elif [ "$nstreams" -ge 1 ] && [ "$(echo $chs | cut -d' ' -f1)" = "4" ]; then
		info "音声: 4chストリーム"
		split="[0:a:0]asplit=4[s0][s1][s2][s3]"
		split="$split;[s0]pan=mono|c0=c0[m0];[s1]pan=mono|c0=c1[m1];[s2]pan=mono|c0=c2[m2];[s3]pan=mono|c0=c3[m3]"
	else
		die "4chのAmbisonics音声が見つかりません (音声ストリームのチャンネル数: ${chs:-なし})"
	fi

	# 1OA AmbiX (ACN順 W,Y,Z,X / SN3D) にリマッピングして4chに結合
	local merge
	case "$AMBI_IN" in
		ambix) merge="[m0][m1][m2][m3]amerge=inputs=4[a]" ;;
		# FuMa (W,X,Y,Z / W -3dB) → AmbiX (W*√2, Y, Z, X)
		fuma)  merge="[m0]volume=1.41421356[w];[w][m2][m3][m1]amerge=inputs=4[a]" ;;
	esac

	info "$in → $out_mov"
	ff -i "$in" -map 0:v -c copy -an -map_metadata 0 "$out_mov"

	info "$in → $out_wav"
	ff -i "$in" -filter_complex "${split};${merge}" -map "[a]" \
		-c:a pcm_f32le -rf64 auto "$out_wav"
	clear_wav_channel_mask "$out_wav"

	echo "$out_mov"
	echo "$out_wav"
}

# ffmpeg は4chのWAVにスピーカー配置(4.0: FL,FR,FC,BC)のチャンネルマスクを書くため、
# Ambisonicsとして扱われるよう dwChannelMask を 0 (配置なし) に書き換える
clear_wav_channel_mask() {
	local wav=$1 pos
	pos=$(LC_ALL=C grep -obUa 'fmt ' "$wav" | head -1 | cut -d: -f1)
	[ -n "$pos" ] || { info "警告: fmtチャンクが見つからずチャンネルマスクを変更できません"; return 0; }
	# fmt チャンク: ID(4) size(4) + WAVEFORMATEXTENSIBLE の dwChannelMask はデータ先頭から20バイト目
	printf '\000\000\000\000' | dd of="$wav" bs=1 seek=$((pos + 8 + 20)) conv=notrunc 2>/dev/null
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
		-i|--ambi-in)   optval "$@"; AMBI_IN=$2; shift 2 ;;
		--)             shift; ARGS+=("$@"); break ;;
		-?*)            usage >&2; die "不明なオプション: $opt" ;;
		*)              ARGS+=("$opt"); shift ;;
	esac
done

case "$AMBI_IN" in ambix|fuma) ;; *) die "--ambi-in は ambix か fuma を指定してください: $AMBI_IN" ;; esac

[ ${#ARGS[@]} -ge 2 ] || { usage >&2; exit 2; }
[ ${#ARGS[@]} -le 2 ] || die "引数が多すぎます: ${ARGS[*]:2}"

need ffmpeg

SUB=${ARGS[0]}
IN=${ARGS[1]}
[ -f "$IN" ] || die "入力ファイルが見つかりません: $IN"

case "$SUB" in
	ambisplit)
		"cmd_$SUB" "$IN" ;;
	*)
		usage >&2
		die "不明なサブコマンド: $SUB" ;;
esac
