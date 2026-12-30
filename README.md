# Knock Board

English | [日本語](README.ja.md)

A [PicoRuby](https://github.com/picoruby/picoruby) app that turns an [Adventure Board](https://picorubykaigi.org/adventure-board/) into a control panel for Claude Code. Its buttons turn dictation on and off and switch tabs in a terminal app, and it tells you with light and sound when a tab has finished. The only terminal app supported at the moment is iTerm2. Support for others is planned.

- The A button turns dictation on the Mac on and off, and the B button sends Enter
- The LED matrix shows the state of Claude Code in each tab of the terminal app, and a sound plays when a tab finishes
- The D-pad switches tabs in the terminal app

## Usage

<img src="images/board.png" alt="Knock Board" width="200">

| Button | Action |
| --- | --- |
| A button | Turns dictation on and off |
| B button | Sends Enter. When dictation is on, turns it off first |
| D-pad | Selects a tab. The terminal app becomes active and switches to that tab |

The LED matrix shows the numbers of the tabs where Claude Code is running, four to a row in two rows. It can show up to the eighth tab.

| Display | Meaning |
| --- | --- |
| A number lit dimly | Idle |
| A number glowing slowly | Working |
| A number lit brightly | Finished. A sound plays |
| A number blinking fast | Waiting for permission or input. A sound plays |
| A line under a number | The selected tab |
| A vertical line at the right edge | Dictation is on |
| Three dots in the middle | Waiting to connect to the Mac |

A tab that has finished or is waiting for permission or input goes back to the idle brightness when you select it.

## Environment

- macOS 14 or later
- iTerm2
- Ruby

## Requirements

- [Adventure Board](https://picorubykaigi.org/adventure-board/)
- Xcode or the Xcode Command Line Tools (for the `swift` command)
- Docker (to build the firmware)

## Setup

### Build the firmware

The standard firmware of Adventure Board does not include `picoruby-usb-hid`, which sends keys from Ruby. Build [the `usb-hid` branch of makicamel/adventure-board-firmware](https://github.com/makicamel/adventure-board-firmware/tree/usb-hid) and write it to the board.

```
git clone --recursive -b usb-hid https://github.com/makicamel/adventure-board-firmware.git
cd adventure-board-firmware
R2P2_USB_HID=1 rake docker:r2p2:picoruby:pico2:prod
```

The built `.uf2` is in `dist/picoruby-pico2-prod-hid/`. Hold BOOT on the Adventure Board, press and release RST, and copy the file to the "RP2350" drive that the Mac mounts. The files in `/home` are kept.

### Write the app

Connect the Adventure Board to the Mac and run:

```
bin/send
```

It writes `app.rb` to `/home/app.rb` on the Adventure Board and restarts the board. The Adventure Board runs `/home/app.rb` automatically when it starts.

- The port of the Adventure Board is detected automatically. When more than one board is connected, give the port, as in `bin/send /dev/cu.usbmodemXXXX`
- It cannot write while `daemon.rb` is running. Stop it first with `bin/daemon stop`

### Add the hooks

```
bin/install
```

It adds three hooks that call `notify.rb` (`UserPromptSubmit`, `Notification` and `Stop`) to `hooks` in `~/.claude/settings.json`.

- It does not change existing hooks or settings. It backs up the settings as they were to `settings.json.before-knock_board`
- `bin/install --uninstall` removes the hooks it added
- A Claude Code that was already running does not call the hooks until you open `/hooks` or restart it

### Set up dictation

In System Settings, under Keyboard > Dictation:

- Set the shortcut to "Press Right Command Key Twice"
- Check that the microphone source is the Mac's microphone

## Start and stop

```
bin/daemon start
```

It starts `daemon.rb` in the background and appends what `daemon.rb` prints to `daemon.log`.

- `bin/daemon stop` stops it. `bin/daemon status` shows whether it is running
- To run it in the terminal instead, start it with `ruby daemon.rb` and stop it with Ctrl-C

Connect the Adventure Board before starting it. If the Adventure Board is not found at the start, that run does not look for it again; to use it, connect it, then run `bin/daemon stop` and `bin/daemon start`. Once it has been found, it reconnects automatically when the Adventure Board is unplugged and plugged in again. While the Adventure Board is not connected, the Mac plays the sounds for a tab that has finished or is waiting, and shows the number of the tab in a macOS notification. If no notification appears, run `display notification "test"` once in Script Editor and allow its notifications.

The first time you switch tabs, macOS asks for permission to control the terminal app. Allow it.

## How it works

When a button is pressed:

```mermaid
flowchart LR
    subgraph board ["Adventure Board (app.rb)"]
        a["A button"]
        b["B button"]
        pad["D-pad"]
    end

    %% Joints that keep the labels between the two frames, flattened into a line
    toggle@{ shape: f-circ }
    enter@{ shape: f-circ }
    number@{ shape: f-circ }

    subgraph mac [Mac]
        microphone[Microphone]
        dictation[macOS Dictation]
        daemon[daemon.rb]
        terminal[Terminal app]
        claude[Claude Code]
    end

    microphone -- voice --> dictation
    a -- turn on/off --- toggle
    toggle ---> dictation
    dictation -- text --> terminal
    b -- Enter key --- enter
    enter --> terminal
    pad -- number of a tab --- number
    number --> daemon
    daemon -- selects the tab --> terminal
    terminal -- prompt --> claude

    %% marker is the class of the arrowheads, for the color of the lines
    classDef joint fill:inherit,stroke:none,scale:1.3 0.35
    class toggle,enter,number joint
    class toggle,enter,number marker
```

When the state is shown on the Adventure Board:

```mermaid
flowchart RL
    subgraph board ["Adventure Board (app.rb)"]
        matrix[LED matrix]
        buzzer[Buzzer]
    end

    subgraph mac [Mac]
        claude[Claude Code]
        notify[notify.rb]
        watcher[dictation.swift]
        daemon[daemon.rb]
    end

    claude -- hooks --> notify
    notify -- state of Claude Code --> daemon
    watcher -- state of dictation --> daemon
    daemon -- show the state --> matrix
    daemon -- notification sound --> buzzer
```

| File | Runs on | Role |
| --- | --- | --- |
| `app.rb` | Adventure Board | Sends keys when buttons are pressed. Shows the state of the tabs with the LEDs and sound |
| `notify.rb` | Mac | Called by the hooks of Claude Code. Passes the state of a tab to `daemon.rb` |
| `daemon.rb` | Mac | Sends the state of the tabs to the Adventure Board. Finds the tabs where Claude Code is running. Selects the tab the Adventure Board asks for in the terminal app |
| `bin/send` | Mac | Writes the app to the Adventure Board |
| `bin/install` | Mac | Adds the hooks to the settings of Claude Code |
| `dictation.swift` | Mac | Watches whether dictation is on. Started by `daemon.rb` |
| `board_port.rb` | Mac | Finds the USB serial port of the Adventure Board. Used by `daemon.rb` and `bin/send` |
| `mac_speaker.rb` | Mac | Plays the sounds of the Adventure Board on the Mac. Used by `daemon.rb` while the Adventure Board is not connected |
| `banner.rb` | Mac | Shows the macOS notifications. Used by `daemon.rb` while the Adventure Board is not connected |

`notify.rb` and `daemon.rb` are connected by a named pipe (`/tmp/knock_board.fifo`). If the hooks of each tab opened the USB serial port of the Adventure Board themselves, what the board sends would go to whichever of them happened to read it. So the hooks do not send to the board directly; `daemon.rb` alone opens the port and sends for all of them.

## Limitations

- The A and B buttons send keys to the active app. When an app other than the terminal app is active, the keys go to that app
- macOS sometimes does not accept the start of dictation after dictation has ended automatically. `daemon.rb` detects this in the macOS log and starts it again, so dictation starts about a second after the A button is pressed
- A Claude Code running as a background job runs outside the terminal app and cannot get the number of its tab. `daemon.rb` assigns it a tab where Claude Code is running and which has never sent its state with a number. When there are two or more such tabs, they cannot be told apart
- While another program, such as a console in a browser, is connected to the USB serial port of the Adventure Board, `daemon.rb` cannot connect to it
