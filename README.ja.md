# Knock Board

[English](README.md) | 日本語

[Adventure Board](https://picorubykaigi.org/adventure-board/) を Claude Code の操作盤にする [PicoRuby](https://github.com/picoruby/picoruby) アプリ。ボタンで音声入力の ON/OFF とターミナルアプリのタブの切り替えを行い、処理が終わったタブを光と音で通知する。現在対応しているターミナルアプリは iTerm2 のみ。ほかのターミナルアプリにも対応予定。

- A ボタンで Mac の音声入力を ON/OFF し、B ボタンで Enter を送信する
- ターミナルアプリのタブごとに Claude Code の状態を LED マトリクスに表示し、処理が終わると音を鳴らす
- 十字キーでターミナルアプリのタブを切り替える

## 使い方

<img src="images/board.png" alt="Knock Board" width="200">

| ボタン | 動作 |
| --- | --- |
| A ボタン | 音声入力を ON/OFF する |
| B ボタン | Enter を送信する。音声入力が ON のときは先に OFF にしてから送信する |
| 十字キー | タブを選択する。ターミナルアプリがアクティブになり、そのタブに切り替わる |

LED マトリクスには Claude Code が動いているタブの番号を 4 つずつ 2 段で表示する。8 番目のタブまで表示できる。

| 表示 | 意味 |
| --- | --- |
| 番号が暗く点灯する | 待機中 |
| 番号がゆっくり明滅する | 処理中 |
| 番号が明るく点灯する | 処理が終わった。音が鳴る |
| 番号が速く点滅する | 許可や入力を待っている。音が鳴る |
| 番号の下の線 | 選択中のタブ |
| 右端の縦の線 | 音声入力中の印 |
| 中央の 3 つの点 | Mac との接続を待っている印 |

処理が終わったタブ、許可や入力を待っているタブは選択すると待機中の明るさに戻る。

## 動作環境

- macOS 14 以降
- iTerm2
- Ruby

## 用意するもの

- [Adventure Board](https://picorubykaigi.org/adventure-board/)
- Xcode、または Xcode のコマンドラインツール（`swift` コマンドを使う）
- Docker（ファームウェアのビルドに使う）

## セットアップ

### ファームウェアのビルド

Adventure Board の標準のファームウェアには Ruby からキーを送信する `picoruby-usb-hid` が含まれていない。[makicamel/adventure-board-firmware の `usb-hid` ブランチ](https://github.com/makicamel/adventure-board-firmware/tree/usb-hid)をビルドして書き込む。

```
git clone --recursive -b usb-hid https://github.com/makicamel/adventure-board-firmware.git
cd adventure-board-firmware
R2P2_USB_HID=1 rake docker:r2p2:picoruby:pico2:prod
```

ビルドした `.uf2` は `dist/picoruby-pico2-prod-hid/` にある。Adventure Board の BOOT を押したまま RST を押して離し、Mac がマウントした「RP2350」のドライブにコピーする。`/home` のファイルは消えない。

### アプリの書き込み

Adventure Board を Mac に接続して次を実行する。

```
bin/send
```

`app.rb` を Adventure Board の `/home/app.rb` に書き込んで、Adventure Board を再起動する。Adventure Board は起動時に `/home/app.rb` を自動で実行する。

- Adventure Board のポートは自動で検出する。Adventure Board を複数接続しているときは `bin/send /dev/cu.usbmodemXXXX` のように指定する
- `daemon.rb` の実行中は書き込めない。先に `bin/daemon stop` で停止する

### hooks の追加

```
bin/install
```

`~/.claude/settings.json` の `hooks` に、`notify.rb` を呼ぶ 3 つのフック（`UserPromptSubmit`、`Notification`、`Stop`）を追加する。

- 既存のフックや設定は変更しない。変更前の設定を `settings.json.before-knock_board` にバックアップする
- `bin/install --uninstall` で、追加したフックを削除する
- 追加前から起動している Claude Code は `/hooks` を開くか再起動するまでフックを呼ばない

### 音声入力の設定

システム設定の「キーボード」の「音声入力」で次のように設定する。

- ショートカットを「右 Command キーを 2 回押す」にする
- マイクの入力元が Mac のマイクであることを確認する

## 起動と停止

```
bin/daemon start
```

`daemon.rb` をバックグラウンドで起動する。`daemon.rb` の出力は `daemon.log` に追記する。

- `bin/daemon stop` で停止する。`bin/daemon status` で動いているかどうかを表示する
- ターミナルで動かしたいときは `ruby daemon.rb` で起動し、Ctrl-C で停止する

Adventure Board は起動する前に接続しておく。起動時に見つからなければ、その回は Adventure Board を探さない。使うときは接続してから `bin/daemon stop` と `bin/daemon start` で起動し直す。起動時に見つかっていれば、抜き差ししたときは自動で再接続する。Adventure Board を接続していないあいだは、処理が終わったタブ、許可や入力を待っているタブの音を Mac で鳴らし、タブの番号を macOS の通知で表示する。通知が表示されないときはスクリプトエディタで `display notification "test"` を一度実行し、通知を許可する。

はじめてタブを切り替えるときに macOS がターミナルアプリの操作の許可を求めるので許可する。

## しくみ

ボタンを押したときの流れは次のとおり。

```mermaid
flowchart LR
    subgraph board ["Adventure Board（app.rb）"]
        a["A ボタン"]
        b["B ボタン"]
        pad["十字キー"]
    end

    %% Joints that keep the labels between the two frames, flattened into a line
    toggle@{ shape: f-circ }
    enter@{ shape: f-circ }
    number@{ shape: f-circ }

    subgraph mac [Mac]
        microphone[マイク]
        dictation[macOS の音声入力]
        daemon[daemon.rb]
        terminal[ターミナルアプリ]
        claude[Claude Code]
    end

    microphone -- 音声 --> dictation
    a -- ON/OFF --- toggle
    toggle ---> dictation
    dictation -- テキスト --> terminal
    b -- Enter キー --- enter
    enter --> terminal
    pad -- タブ番号 --- number
    number --> daemon
    daemon -- タブ選択 --> terminal
    terminal -- プロンプト --> claude

    %% marker is the class of the arrowheads, for the color of the lines
    classDef joint fill:inherit,stroke:none,scale:1.3 0.35
    class toggle,enter,number joint
    class toggle,enter,number marker
```

状態を通知するときの流れは次のとおり。

```mermaid
flowchart RL
    subgraph board ["Adventure Board（app.rb）"]
        matrix[LED マトリクス]
        buzzer[ブザー]
    end

    subgraph mac [Mac]
        claude[Claude Code]
        notify[notify.rb]
        watcher[dictation.swift]
        daemon[daemon.rb]
    end

    claude -- hooks --> notify
    notify -- Claude Code の状態 --> daemon
    watcher -- 音声入力の状態 --> daemon
    daemon -- 状態表示 --> matrix
    daemon -- 通知音 --> buzzer
```

| ファイル | 実行場所 | 役割 |
| --- | --- | --- |
| `app.rb` | Adventure Board | ボタンでキーを送信する。タブの状態を LED と音で通知する |
| `notify.rb` | Mac | Claude Code の hooks が呼び出し、タブの状態を `daemon.rb` に渡す |
| `daemon.rb` | Mac | タブの状態を Adventure Board に送信する。Claude Code が動いているタブを調べる。Adventure Board が指定したタブをターミナルアプリで選択する |
| `bin/send` | Mac | アプリを Adventure Board に書き込む |
| `bin/install` | Mac | Claude Code の設定に hooks を追加する |
| `dictation.swift` | Mac | 音声入力が ON かどうかを監視する。`daemon.rb` が起動する |
| `board_port.rb` | Mac | Adventure Board の USB シリアルポートを探す。`daemon.rb` と `bin/send` が使う |
| `mac_speaker.rb` | Mac | Adventure Board の音を Mac で鳴らす。Adventure Board を接続していないあいだ `daemon.rb` が使う |
| `banner.rb` | Mac | macOS の通知を表示する。Adventure Board を接続していないあいだ `daemon.rb` が使う |

`notify.rb` と `daemon.rb` のあいだは名前つきパイプ（`/tmp/knock_board.fifo`）で接続する。タブごとの hooks がそれぞれ Adventure Board の USB シリアルポートに接続すると、Adventure Board から届く文字をどのプロセスが受け取るか分からなくなる。そのため hooks からは Adventure Board に直接送信せず、ポートに接続するのは `daemon.rb` のみとし、`daemon.rb` がまとめて送信する。

## 制限事項

- A ボタンと B ボタンはアクティブなアプリにキーを送信する。ターミナルアプリ以外がアクティブなときはそのアプリに送信する
- macOS は音声入力が自動で終了したあと、次の開始を受け付けないことがある。`daemon.rb` が macOS のログからこれを検出して開始をやり直すので、A ボタンを押してから音声入力が始まるまでが 1 秒ほど遅れる
- バックグラウンドジョブとして動く Claude Code はターミナルアプリの外で動くので、自分のタブの番号を取得できない。`daemon.rb` が、Claude Code が動いているタブのうち、まだ番号つきで状態を送信してきたことのないタブを割り当てる。そのようなタブが 2 つ以上あると区別できない
- ブラウザのコンソールなど、ほかのプログラムが Adventure Board の USB シリアルポートに接続しているあいだは `daemon.rb` が Adventure Board に接続できない
