# knocker

Adventure Board を Claude Code の入り口にする。

- ボタンを押して話すと、声が文字になって Claude Code に入る
- iTerm のタブで動いている Claude Code の様子が、LED マトリクスに出る。応答が終わると音で知らせる
- 十字キーで iTerm のタブを切り替える

PicoRubyKaigi Adventure Board Hackathon（2026-12-13）でつくった。

## しくみ

```
本人 ──ボタン──▶ app.rb（基板）──USB キーボード──▶ Mac の音声入力、Enter
本人 ──声────▶ Mac のマイク ──▶ Mac の音声入力 ──▶ Claude Code

Claude Code ──hooks──▶ notify.rb ──▶ daemon.rb ──USB シリアル──▶ app.rb ──▶ LED と音
app.rb ──USB シリアル──▶ daemon.rb ──▶ iTerm のタブを選ぶ
```

| ファイル | 動く場所 | 役目 |
| --- | --- | --- |
| `app.rb` | 基板 | ボタンでキーを送る。タブの状態を LED と音で出す |
| `notify.rb` | Mac | Claude Code の hooks から呼ばれ、タブの状態を `daemon.rb` に渡す |
| `daemon.rb` | Mac | 状態を基板に送る。Claude Code のいるタブを調べる。基板に頼まれたタブを iTerm で選ぶ |

`notify.rb` と `daemon.rb` のあいだは名前つきパイプ（`/tmp/knocker.fifo`）でつなぐ。基板のシリアルを開けるのは一度に 1 つなので、タブごとの hooks が直接開かず、`daemon.rb` がまとめて送る。

## 使い方

| ボタン | 動き |
| --- | --- |
| A | 音声入力を始める、止める。入力中は LED の右端の列が点く |
| B | Enter を送る。音声入力で入った文を Claude Code に送信する |
| 十字キー | タブを選ぶ。iTerm が手前に出て、そのタブに切り替わる |

LED マトリクスには Claude Code のいるタブの番号が 4 つずつ 2 段で出る。8 番目のタブまで扱う。

| 見え方 | タブの状態 |
| --- | --- |
| 弱く点く | 何もしていない |
| ゆっくり明滅する | 作業中 |
| 明るく点く | 応答が終わった。音が鳴る |
| 速く点滅する | 許可や答えを求めて止まっている。音が鳴る |
| 番号の下の線 | 十字キーで選んでいるタブ |
| まんなかの 3 つの点が左から右へ明滅する | Mac からの知らせを待っている |

終わったタブ、止まっているタブは、十字キーで選ぶともとの明るさに戻る。

## 用意するもの

- Adventure Board
- macOS、iTerm2、Ruby
- Docker（ファームウェアのビルドに使う）
- PicoRuby の `mrbc`（`app.rb` のコンパイルに使う）

## セットアップ

### ファームウェア

配られた状態のファームウェアには、Ruby からキーを送る `picoruby-usb-hid` が入っていない。adventure-board-firmware の `usb-mic` ブランチでビルドしたものを書き込む。

```
R2P2_USB_MIC=1 rake docker:r2p2:picoruby:pico2:prod
```

できた `.uf2` は `build/r2p2/picoruby/pico2-mic/prod/` にある。基板の BOOT を押したまま RST を押して離し、出てきた「RP2350」のドライブにコピーする。`/home` のファイルは残る。

### 基板のアプリ

`app.rb` は基板の上でコンパイルするとメモリが足りないので、Mac で `.mrb` にする。

```
mrbc -o app.mrb app.rb
```

`app.mrb` を基板の `/home/app.mrb` に置く。この名前にすると電源を入れるたびに始まる。

### hooks

`~/.claude/settings.json` の `hooks` に足す。パスは `notify.rb` を置いた場所に合わせる。

```json
{
  "hooks": {
    "UserPromptSubmit": [
      { "hooks": [{ "type": "command", "command": "ruby ~/src/github.com/makicamel/knocker/notify.rb working", "timeout": 5 }] }
    ],
    "Notification": [
      { "hooks": [{ "type": "command", "command": "ruby ~/src/github.com/makicamel/knocker/notify.rb waiting", "timeout": 5 }] }
    ],
    "Stop": [
      { "hooks": [{ "type": "command", "command": "ruby ~/src/github.com/makicamel/knocker/notify.rb done", "timeout": 5 }] }
    ]
  }
}
```

足す前から動いている Claude Code は、`/hooks` を開くか立ち上げ直すまで呼ばない。

### Mac の音声入力

システム設定の「キーボード」の「音声入力」で次のようにする。

- ショートカットを「右 Command キーを 2 回押す」にする
- マイクの入力元を Mac のマイクにする。基板も USB マイク「R2P2」として見えるが、マイクをつないでいない基板からは無音しか届かない

### 常駐プログラム

```
ruby daemon.rb
```

基板を抜き差ししたときは戻るのを待ってつなぎ直す。

## 分かっている限り

- ターミナルは iTerm2 に限る。タブの番号は iTerm に尋ねて決めるので、タブを閉じたり動かしたりしてもずれない
- A と B は手前にあるアプリにキーが入る
- バックグラウンドのジョブとして動く Claude Code は iTerm の外で動くので、自分のタブを知らない。`daemon.rb` が、Claude Code のいるタブのうち自分の番号で知らせてきたことのないタブを当てる。そういうタブが 2 つ以上あると見分けられない
- ブラウザのコンソールが基板のシリアルを開いているあいだは、`daemon.rb` がつなげない
