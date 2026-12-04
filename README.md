# vcv

ffmpeg を使った動画変換シェルスクリプト集です。用途ごとにスクリプトを分けています。

| スクリプト | 用途 | サブコマンド |
|---|---|---|
| `vcv-sns.sh` | SNS 投稿向けの変換 | `gif2gifv`, `video2gifv`, `video2sns`, `audio2sns` |
| `vcv-ambi.sh` | Ambisonics 音声の処理 | `ambisplit` |

各スクリプトは単体で動作します(他のファイルに依存しません)。

## 必要なもの

- macOS(映像エンコードに VideoToolbox を使用)
- [ffmpeg](https://ffmpeg.org/) / ffprobe
- [ImageMagick](https://imagemagick.org/)(`magick` コマンド)
  - `vcv-sns.sh audio2sns` で、ffmpeg に `drawtext` フィルタが無い場合のみ使用します(Homebrew の ffmpeg には含まれていません)

```sh
brew install ffmpeg imagemagick
```

## インストール

```sh
make install                    # ~/bin/ にインストール
make install BINDIR=/usr/local/bin   # インストール先を変更
make uninstall                  # ~/bin/ から削除
```

`vcv-*.sh` がすべてインストールされます。`~/bin` に PATH が通っていない場合は、シェルの設定に `export PATH="$HOME/bin:$PATH"` を追加してください。

## 使い方

```sh
./vcv-sns.sh  [オプション] <サブコマンド> <入力ファイル>
./vcv-ambi.sh [オプション] <サブコマンド> <入力ファイル>
```

出力ファイルは**カレントディレクトリ**に、入力ファイルと同じベース名で拡張子だけ変えて作成します。入力ファイルが別のディレクトリにある場合も、出力はカレントディレクトリになります。

- 出力が入力と同じファイル名になる場合(例: `movie.mp4` → `.mp4`)は、`movie_video2sns.mp4` のように `_<サブコマンド名>` を付けます。
- 出力ファイルが既に存在する場合はエラーで止まります。上書きするには `-y` を指定します。
- 作成したファイルのパスを標準出力に出力します(進捗やメッセージは標準エラー出力)。

## vcv-sns.sh — SNS向け

| サブコマンド | 内容 | 入力 | 出力 |
|---|---|---|---|
| `gif2gifv` | SNS向けGIFV変換 | GIF / アニメーションWebP | MP4(音声なし) |
| `video2gifv` | SNS向けGIFV作成 | ビデオ | MP4(720p, 2Mbps, 音声なし) |
| `video2sns` | SNS向けビデオ変換 | ビデオ | MP4(720p, 2Mbps / AAC 160kbps) |
| `audio2sns` | SNS向け音声のみビデオ | オーディオ | MP4(720p, 24fps, ブルーバックに「音声のみ」 / AAC 256kbps) |

### gif2gifv

GIF やアニメーション WebP を、SNS で GIF として扱われる MP4(GIFV)に変換します。

- 解像度とフレームレートは元のまま(幅・高さは偶数に切り捨て)
- 透過部分は白背景に合成
- 映像: H.264(VideoToolbox, 品質指定 q65)

```sh
./vcv-sns.sh gif2gifv anime.gif      # → anime.mp4
./vcv-sns.sh gif2gifv sticker.webp   # → sticker.mp4
```

### video2gifv

ビデオから音声を除いた GIFV 用の MP4 を作成します。

- 映像: H.264(VideoToolbox), 720p, 2Mbps
- 音声: なし

```sh
./vcv-sns.sh video2gifv clip.mov     # → clip.mp4
```

### video2sns

SNS 投稿向けのビデオに変換します。

- 映像: H.264(VideoToolbox), 720p, 2Mbps
- 音声: AAC 160kbps ステレオ(入力に音声が無ければ音声なし)

```sh
./vcv-sns.sh video2sns movie.mov     # → movie.mp4
./vcv-sns.sh video2sns movie.mp4     # → movie_video2sns.mp4
```

### audio2sns

音声ファイルから、ブルーバックの画面中央に「音声のみ」と表示したビデオを作成します。音声しか投稿できない SNS 向けです。

- 映像: H.264(VideoToolbox), 1280x720, 24fps, 500kbps
- 音声: AAC 256kbps ステレオ
- 長さは音声に合わせます

```sh
./vcv-sns.sh audio2sns voice.wav                                       # → voice.mp4
./vcv-sns.sh audio2sns --text "Audio Only" --bg-color "#003366" voice.wav
```

| オプション | 内容 | 既定値 |
|---|---|---|
| `-t`, `--text TEXT` | 画面に表示する文字 | `音声のみ` |
| `-c`, `--bg-color COLOR` | 背景色(`#RRGGBB` や `blue` など) | `#0000FF` |
| `-f`, `--font PATH` | フォントファイル | `/System/Library/Fonts/ヒラギノ角ゴシック W6.ttc` |

## vcv-ambi.sh — Ambisonics向け

| サブコマンド | 内容 | 入力 | 出力 |
|---|---|---|---|
| `ambisplit` | Ambisonics分離 | ビデオ(4ch音声) | MOV(映像のみコピー)+ WAV(32bit float, 1OA AmbiX, 4ch) |

### ambisplit

4ch の Ambisonics 音声を持つビデオ(360度カメラなどの映像)を、映像と音声の2ファイルに分離します。

- MOV: 映像ストリームを再エンコードせずにコピー、音声なし
- WAV: PCM 32bit float, 4ch, 1次 Ambisonics(1OA)AmbiX 形式(ACN順 W, Y, Z, X / SN3D)

入力の音声は次のどちらにも対応します。

- モノラル音声トラック × 4
- 4ch 音声トラック × 1

```sh
./vcv-ambi.sh ambisplit 360video.mov              # → 360video_ambisplit.mov + 360video.wav
./vcv-ambi.sh ambisplit --ambi-in=fuma 360video.mp4
```

| オプション | 内容 | 既定値 |
|---|---|---|
| `-i`, `--ambi-in ambix\|fuma` | 入力のチャンネル順 | `ambix` |

- `ambix`: 入力が既に AmbiX(W, Y, Z, X)の場合。チャンネル順はそのまま
- `fuma`: 入力が FuMa(W, X, Y, Z / W は -3dB)の場合。AmbiX に並べ替え、W を +3dB

WAV のチャンネルマスクは「配置なし」に設定します(ffmpeg が既定で書き込む 4.0 サラウンドの配置情報を消し、スピーカー配置として誤解釈されないようにするため)。

## 共通オプション

| オプション | 内容 |
|---|---|
| `-y`, `--overwrite` | 出力ファイルが既に存在する場合に上書きする |
| `-h`, `--help` | ヘルプを表示する |

- 長いオプションは `--name=VALUE` の形式でも指定できます。
- オプションはサブコマンドや入力ファイルの前後どちらにも置けます。

## 映像の共通仕様(vcv-sns.sh)

- **720p**: 短辺を 720px にします(横長なら 1280x720、縦長なら 720x1280)。元が 720px 未満の場合は拡大しません。
- **エンコーダ**: 映像を再エンコードするサブコマンドは、すべて macOS の VideoToolbox(`h264_videotoolbox`, High プロファイル, yuv420p)を使います。
- 出力 MP4 は `+faststart`(Web 再生向けに先頭に情報を配置)で作成します。

## サブコマンドの設定を変更・追加する

ビットレートやエンコーダは、各スクリプト内のサブコマンドの関数(`cmd_<サブコマンド名>`)の先頭で設定しています。

```bash
cmd_video2sns() {
	venc vt 2M          # 映像エンコーダとビットレート
	local abitrate=160k # 音声ビットレート
	...
```

`venc` の指定方法:

| 書き方 | 意味 |
|---|---|
| `venc vt 2M` | VideoToolbox、ビットレート指定 |
| `venc vt q65` | VideoToolbox、品質指定(1〜100) |
| `venc x264 2M medium` | libx264、ビットレート+プリセット指定 |
| `venc x264 crf20 slow` | libx264、品質(CRF)+プリセット指定 |

`venc` は `vcv-sns.sh` にあります。

サブコマンドを追加する場合は、該当するスクリプトに `cmd_<名前>` 関数を作成し、スクリプト末尾の `case "$SUB"` とヘルプ(`usage`)に追記してください。新しい用途のスクリプトを作る場合は `vcv-<用途>.sh` という名前にします(この名前のファイルは `make install` の対象になります)。
